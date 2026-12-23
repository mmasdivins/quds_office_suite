part of 'codec.dart';

extension _CryptoInspector on _Reader {
  /// Classifies S/MIME and OpenPGP envelopes from the scanned MIME structure,
  /// decoded attachments, and optional plain-text body, extracting ASN.1 DER
  /// PKCS#7 / RFC 4880 OpenPGP metadata when available. Never fabricates
  /// cryptographic trust (`verified` is always `false`).
  MailCryptoStatus inspectCrypto(_Part root, {String? plainText}) {
    final mimeResult = _inspectPart(root);
    if (mimeResult != null) return mimeResult;
    if (plainText != null && plainText.isNotEmpty) {
      return _inspectInlinePgp(plainText, root.path);
    }
    return MailCryptoStatus.none;
  }

  Uint8List? _attachmentBytes(String partPath) {
    for (final a in attachments) {
      if (a.partPath == partPath) return a.content.bytes;
    }
    return null;
  }

  MailCryptoStatus? _inspectPart(_Part part) {
    final ct = part.headers.getHeaderContentType();
    final media = part.mediaType;
    final params = ct?.parameters ?? const <String, String>{};
    final protocol = params['protocol']?.trim().toLowerCase();
    final micalg = params['micalg']?.trim();
    final smimeType = params['smime-type']?.trim().toLowerCase();

    if (media == 'multipart/signed') {
      final smimeChild = part.children
          .where(
            (c) =>
                c.mediaType == 'application/pkcs7-signature' ||
                c.mediaType == 'application/x-pkcs7-signature',
          )
          .firstOrNull;
      final hasSmimeSig =
          protocol == 'application/pkcs7-signature' ||
          protocol == 'application/x-pkcs7-signature' ||
          smimeChild != null;
      if (hasSmimeSig && part.children.length >= 2) {
        final sigBytes = smimeChild == null
            ? null
            : _attachmentBytes(smimeChild.path);
        final meta = sigBytes == null ? null : _parseCmsMetadata(sigBytes);
        return MailCryptoStatus(
          kind: MailCryptoKind.smimeSigned,
          verified: false,
          protocol: protocol ?? 'application/pkcs7-signature',
          micalg: micalg,
          partPath: part.path,
          signerIdentity: meta?.signer,
          algorithm: meta?.algorithm,
        );
      }
      final pgpChild = part.children
          .where((c) => c.mediaType == 'application/pgp-signature')
          .firstOrNull;
      final hasPgpSig =
          protocol == 'application/pgp-signature' || pgpChild != null;
      if (hasPgpSig && part.children.length >= 2) {
        final sigBytes = pgpChild == null
            ? null
            : _attachmentBytes(pgpChild.path);
        final meta = sigBytes == null
            ? null
            : _parseOpenPgpMetadata(
                utf8.decode(sigBytes, allowMalformed: true),
              );
        return MailCryptoStatus(
          kind: MailCryptoKind.pgpMimeSigned,
          verified: false,
          protocol: protocol ?? 'application/pgp-signature',
          micalg: micalg,
          partPath: part.path,
          keyId: meta?.keyId,
          algorithm: meta?.algorithm,
        );
      }
    }

    if (media == 'multipart/encrypted') {
      final hasPgpEnc =
          protocol == 'application/pgp-encrypted' ||
          part.children.any((c) => c.mediaType == 'application/pgp-encrypted');
      if (hasPgpEnc && part.children.length >= 2) {
        final payloadPart = part.children
            .where((c) => c.mediaType != 'application/pgp-encrypted')
            .firstOrNull;
        final payloadBytes = payloadPart == null
            ? null
            : _attachmentBytes(payloadPart.path);
        final meta = payloadBytes == null
            ? null
            : _parseOpenPgpMetadata(
                utf8.decode(payloadBytes, allowMalformed: true),
              );
        return MailCryptoStatus(
          kind: MailCryptoKind.pgpMimeEncrypted,
          verified: false,
          protocol: protocol ?? 'application/pgp-encrypted',
          partPath: part.path,
          keyId: meta?.keyId,
          algorithm: meta?.algorithm,
        );
      }
    }

    if (media == 'application/pkcs7-mime' ||
        media == 'application/x-pkcs7-mime') {
      final isSigned = smimeType == 'signed-data';
      final rawDer = _attachmentBytes(part.path);
      final meta = rawDer == null ? null : _parseCmsMetadata(rawDer);
      return MailCryptoStatus(
        kind: isSigned
            ? MailCryptoKind.smimeSigned
            : MailCryptoKind.smimeEncrypted,
        verified: false,
        protocol: media,
        partPath: part.path,
        signerIdentity: meta?.signer,
        algorithm: meta?.algorithm,
      );
    }

    for (final child in part.children) {
      final nested = _inspectPart(child);
      if (nested != null) return nested;
    }
    return null;
  }

  static MailCryptoStatus _inspectInlinePgp(String text, String partPath) {
    final encBegin = text.indexOf('-----BEGIN PGP MESSAGE-----');
    final encEnd = text.indexOf('-----END PGP MESSAGE-----');
    if (encBegin >= 0 && encEnd > encBegin) {
      final meta = _parseOpenPgpMetadata(
        text.substring(encBegin, encEnd + '-----END PGP MESSAGE-----'.length),
      );
      return MailCryptoStatus(
        kind: MailCryptoKind.pgpInlineEncrypted,
        verified: false,
        protocol: 'application/pgp',
        partPath: partPath,
        keyId: meta?.keyId,
        algorithm: meta?.algorithm,
      );
    }
    final sigHead = text.indexOf('-----BEGIN PGP SIGNED MESSAGE-----');
    final sigBegin = text.indexOf('-----BEGIN PGP SIGNATURE-----');
    final sigEnd = text.indexOf('-----END PGP SIGNATURE-----');
    if (sigHead >= 0 && sigBegin > sigHead && sigEnd > sigBegin) {
      final meta = _parseOpenPgpMetadata(
        text.substring(sigBegin, sigEnd + '-----END PGP SIGNATURE-----'.length),
      );
      return MailCryptoStatus(
        kind: MailCryptoKind.pgpInlineSigned,
        verified: false,
        protocol: 'application/pgp',
        partPath: partPath,
        keyId: meta?.keyId,
        algorithm: meta?.algorithm,
      );
    }
    return MailCryptoStatus.none;
  }
}

/// Bounded ASN.1 DER walker extracting common digest OIDs and X.509 CN / email
/// attributes from CMS / PKCS#7 payloads without asserting trust.
({String? signer, String? algorithm})? _parseCmsMetadata(Uint8List der) {
  if (der.length < 4 || der.length > 2 * 1024 * 1024) return null;
  String? email;
  String? cn;
  String? digestAlg;
  var visited = 0;
  const maxNodes = 4096;

  void walk(int start, int end, int depth) {
    if (depth > 24 || visited >= maxNodes) return;
    var i = start;
    while (i + 2 <= end && visited < maxNodes) {
      visited++;
      final tag = der[i++];
      if (i >= end) break;
      var len = der[i++];
      if (len & 0x80 != 0) {
        final numBytes = len & 0x7f;
        if (numBytes == 0 || numBytes > 4 || i + numBytes > end) break;
        len = 0;
        for (var k = 0; k < numBytes; k++) {
          len = (len << 8) | der[i++];
        }
      }
      if (len < 0 || i + len > end) break;
      final contentStart = i;
      final contentEnd = i + len;
      i = contentEnd;

      final constructed = (tag & 0x20) != 0;
      if (tag == 0x06) {
        // OBJECT IDENTIFIER
        final oid = _decodeOid(der, contentStart, contentEnd);
        digestAlg ??= switch (oid) {
          '2.16.840.1.101.3.4.2.1' => 'SHA-256',
          '2.16.840.1.101.3.4.2.2' => 'SHA-384',
          '2.16.840.1.101.3.4.2.3' => 'SHA-512',
          '1.3.14.3.2.26' => 'SHA-1',
          _ => null,
        };
        if ((oid == '1.2.840.113549.1.9.1' || oid == '2.5.4.3') &&
            i + 2 <= end) {
          // AttributeTypeAndValue SEQUENCE: OID followed immediately by string value.
          final vTag = der[i];
          if (vTag == 0x0c || vTag == 0x13 || vTag == 0x16) {
            var p = i + 1;
            var vLen = der[p++];
            if (vLen & 0x80 != 0) {
              final nb = vLen & 0x7f;
              if (nb >= 1 && nb <= 2 && p + nb <= end) {
                vLen = 0;
                for (var k = 0; k < nb; k++) {
                  vLen = (vLen << 8) | der[p++];
                }
              } else {
                continue;
              }
            }
            if (p + vLen <= end) {
              final str = utf8
                  .decode(der.sublist(p, p + vLen), allowMalformed: true)
                  .trim();
              if (str.isNotEmpty) {
                if (oid == '1.2.840.113549.1.9.1') {
                  email ??= str;
                } else {
                  cn ??= str;
                }
              }
            }
          }
        }
      } else if (constructed) {
        walk(contentStart, contentEnd, depth + 1);
      }
    }
  }

  walk(0, der.length, 0);
  final signer = email ?? cn;
  if (signer == null && digestAlg == null) return null;
  return (signer: signer, algorithm: digestAlg);
}

String _decodeOid(Uint8List der, int start, int end) {
  if (start >= end) return '';
  final first = der[start];
  final parts = <int>[first ~/ 40, first % 40];
  var value = 0;
  for (var i = start + 1; i < end; i++) {
    final b = der[i];
    value = (value << 7) | (b & 0x7f);
    if ((b & 0x80) == 0) {
      parts.add(value);
      value = 0;
    }
  }
  return parts.join('.');
}

/// Bounded RFC 4880 OpenPGP ASCII-armor + packet header parser extracting
/// Key ID / fingerprint and public-key/hash algorithms.
({String? keyId, String? algorithm})? _parseOpenPgpMetadata(String armored) {
  final bytes = _dearmorPgp(armored);
  if (bytes == null || bytes.length < 4) return null;

  var i = 0;
  while (i < bytes.length) {
    final header = bytes[i++];
    if ((header & 0x80) == 0) break;
    final bool newFormat = (header & 0x40) != 0;
    final int tag;
    int bodyLen;
    if (newFormat) {
      tag = header & 0x3f;
      if (i >= bytes.length) break;
      final first = bytes[i++];
      if (first < 192) {
        bodyLen = first;
      } else if (first < 224) {
        if (i >= bytes.length) break;
        bodyLen = ((first - 192) << 8) + bytes[i++] + 192;
      } else if (first == 255) {
        if (i + 4 > bytes.length) break;
        bodyLen =
            (bytes[i] << 24) |
            (bytes[i + 1] << 16) |
            (bytes[i + 2] << 8) |
            bytes[i + 3];
        i += 4;
      } else {
        break;
      }
    } else {
      tag = (header >> 2) & 0x0f;
      final lenType = header & 0x03;
      if (lenType == 0 && i < bytes.length) {
        bodyLen = bytes[i++];
      } else if (lenType == 1 && i + 2 <= bytes.length) {
        bodyLen = (bytes[i] << 8) | bytes[i + 1];
        i += 2;
      } else if (lenType == 2 && i + 4 <= bytes.length) {
        bodyLen =
            (bytes[i] << 24) |
            (bytes[i + 1] << 16) |
            (bytes[i + 2] << 8) |
            bytes[i + 3];
        i += 4;
      } else {
        bodyLen = bytes.length - i;
      }
    }
    if (bodyLen < 0 || i + bodyLen > bytes.length) break;
    final start = i;
    final end = i + bodyLen;
    i = end;

    if (tag == 2 && bodyLen >= 6 && bytes[start] == 4) {
      // RFC 4880 §5.2.3 Version 4 Signature Packet.
      final pubAlg = _pgpPubKeyAlgo(bytes[start + 2]);
      final hashAlg = _pgpHashAlgo(bytes[start + 3]);
      final hashedLen = (bytes[start + 4] << 8) | bytes[start + 5];
      var p = start + 6;
      String? keyId;
      if (p + hashedLen <= end) {
        keyId = _findPgpIssuerKeyId(bytes, p, p + hashedLen);
        p += hashedLen;
      }
      if (keyId == null && p + 2 <= end) {
        final unhashedLen = (bytes[p] << 8) | bytes[p + 1];
        p += 2;
        if (p + unhashedLen <= end) {
          keyId = _findPgpIssuerKeyId(bytes, p, p + unhashedLen);
        }
      }
      final alg = [pubAlg, hashAlg].nonNulls.join('/');
      return (keyId: keyId, algorithm: alg.isEmpty ? null : alg);
    }

    if (tag == 1 && bodyLen >= 10 && bytes[start] == 3) {
      // RFC 4880 §5.1 Public-Key Encrypted Session Key Packet (v3).
      final keyId = _cryptoHex(bytes, start + 1, start + 9);
      final pubAlg = _pgpPubKeyAlgo(bytes[start + 9]);
      return (keyId: keyId, algorithm: pubAlg);
    }
  }
  return null;
}

String? _findPgpIssuerKeyId(Uint8List bytes, int start, int end) {
  var i = start;
  while (i < end) {
    final first = bytes[i++];
    int len;
    if (first < 192) {
      len = first;
    } else if (first < 255 && i < end) {
      len = ((first - 192) << 8) + bytes[i++] + 192;
    } else {
      break;
    }
    if (len < 1 || i + len > end) break;
    final subType = bytes[i] & 0x7f;
    if (subType == 16 && len == 9) {
      return _cryptoHex(bytes, i + 1, i + 9);
    }
    if (subType == 33 && len >= 22) {
      // v4/v5 Issuer Fingerprint: 1-byte version + 20/32-byte fingerprint -> last 8 bytes = key ID.
      return _cryptoHex(bytes, i + len - 8, i + len);
    }
    i += len;
  }
  return null;
}

Uint8List? _dearmorPgp(String armored) {
  final lines = armored
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  var inBody = false;
  final b64 = StringBuffer();
  for (final line in lines) {
    final trimmed = line.trim();
    if (!inBody) {
      if (trimmed.isEmpty) inBody = true;
      continue;
    }
    if (trimmed.startsWith('=') || trimmed.startsWith('-----END ')) break;
    if (trimmed.isNotEmpty) b64.write(trimmed);
  }
  if (b64.isEmpty) return null;
  try {
    return base64Decode(b64.toString());
  } on FormatException {
    return null;
  }
}

String _cryptoHex(Uint8List bytes, int start, int end) {
  final buf = StringBuffer();
  for (var i = start; i < end; i++) {
    buf.write(bytes[i].toRadixString(16).padLeft(2, '0').toUpperCase());
  }
  return buf.toString();
}

String? _pgpPubKeyAlgo(int code) => switch (code) {
  1 || 2 || 3 => 'RSA',
  16 => 'ElGamal',
  17 => 'DSA',
  18 => 'ECDH',
  19 => 'ECDSA',
  22 => 'EdDSA',
  _ => null,
};

String? _pgpHashAlgo(int code) => switch (code) {
  2 => 'SHA-1',
  8 => 'SHA-256',
  9 => 'SHA-384',
  10 => 'SHA-512',
  11 => 'SHA-224',
  _ => null,
};
