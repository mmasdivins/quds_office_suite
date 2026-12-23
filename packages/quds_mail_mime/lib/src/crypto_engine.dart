import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:crypto/crypto.dart' as dart_crypto;
import 'package:pointycastle/export.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

// ---------------------------------------------------------------------------
// Keyring & Identity Models
// ---------------------------------------------------------------------------

/// Parsed X.509 certificate with its verified ASN.1 fields and RSA public key.
final class MailX509Certificate {
  MailX509Certificate({
    required this.der,
    required this.subjectCommonName,
    this.subjectEmail,
    required this.issuerCommonName,
    required this.serialNumber,
    required this.notBefore,
    required this.notAfter,
    required this.publicKey,
    required this.tbsBytes,
    required this.signatureBytes,
    required this.sha256Fingerprint,
  });

  final Uint8List der;
  final String subjectCommonName;
  final String? subjectEmail;
  final String issuerCommonName;
  final BigInt serialNumber;
  final DateTime notBefore;
  final DateTime notAfter;
  final RSAPublicKey publicKey;
  final Uint8List tbsBytes;
  final Uint8List signatureBytes;
  final String sha256Fingerprint;

  String get identity =>
      (subjectEmail != null && subjectEmail!.isNotEmpty)
          ? subjectEmail!
          : subjectCommonName;

  String toPem() => _encodePem('CERTIFICATE', der);

  bool isValidAt(DateTime now) =>
      !now.toUtc().isBefore(notBefore.toUtc()) &&
      !now.toUtc().isAfter(notAfter.toUtc());
}

/// Owned S/MIME signing & decryption identity (X.509 cert + RSA private key).
final class MailSmimeIdentity {
  const MailSmimeIdentity({
    required this.certificate,
    required this.privateKey,
  });

  final MailX509Certificate certificate;
  final RSAPrivateKey privateKey;
}

/// RFC 4880 v4 RSA OpenPGP public key.
final class MailPgpPublicKey {
  MailPgpPublicKey({
    required this.publicKey,
    required this.createdUtc,
    required this.userId,
    required this.packetBody,
    required this.fingerprintHex,
    required this.keyIdHex,
  });

  final RSAPublicKey publicKey;
  final DateTime createdUtc;
  final String userId;

  /// Raw v4 Tag 6 Public-Key packet body (version + timestamp + alg + MPIs).
  final Uint8List packetBody;

  /// Full 40-hex-character RFC 4880 v4 SHA-1 fingerprint.
  final String fingerprintHex;

  /// Lower 16-hex-character (64-bit) OpenPGP Key ID.
  final String keyIdHex;

  String toArmoredPublicKey() {
    final out = BytesBuilder(copy: false)
      ..add(_pgpPacket(6, packetBody))
      ..add(_pgpPacket(13, Uint8List.fromList(utf8.encode(userId))));
    return _armorPgp('PGP PUBLIC KEY BLOCK', out.toBytes());
  }
}

/// Owned RFC 4880 OpenPGP RSA key pair (public key + RSA private key).
final class MailPgpKeyPair {
  const MailPgpKeyPair({required this.publicKey, required this.privateKey});

  final MailPgpPublicKey publicKey;
  final RSAPrivateKey privateKey;
}

/// Explicit keyring holding trusted X.509 anchor/peer certificates, owned
/// S/MIME private identities, trusted OpenPGP public keys, and owned OpenPGP
/// private keys. Verification never trusts keys outside this keyring.
final class MailCryptoKeyring {
  MailCryptoKeyring({
    List<MailX509Certificate> trustedCertificates = const [],
    List<MailSmimeIdentity> smimeIdentities = const [],
    List<MailPgpPublicKey> pgpPublicKeys = const [],
    List<MailPgpKeyPair> pgpIdentities = const [],
  }) : trustedCertificates = List.unmodifiable(trustedCertificates),
       smimeIdentities = List.unmodifiable(smimeIdentities),
       pgpPublicKeys = List.unmodifiable(pgpPublicKeys),
       pgpIdentities = List.unmodifiable(pgpIdentities);

  final List<MailX509Certificate> trustedCertificates;
  final List<MailSmimeIdentity> smimeIdentities;
  final List<MailPgpPublicKey> pgpPublicKeys;
  final List<MailPgpKeyPair> pgpIdentities;

  bool get isEmpty =>
      trustedCertificates.isEmpty &&
      smimeIdentities.isEmpty &&
      pgpPublicKeys.isEmpty &&
      pgpIdentities.isEmpty;
}

/// Outcome of verifying and/or decrypting a raw MIME message.
final class MailCryptoOperationResult {
  const MailCryptoOperationResult({
    required this.status,
    this.decryptedMime,
  });

  final MailCryptoStatus status;
  final Uint8List? decryptedMime;
}

// ---------------------------------------------------------------------------
// RSA Key Generation, X.509 Certificate Creation & Parsing
// ---------------------------------------------------------------------------

SecureRandom _secureRandom() {
  final random = Random.secure();
  final seed = Uint8List(32);
  for (var i = 0; i < seed.length; i++) {
    seed[i] = random.nextInt(256);
  }
  return FortunaRandom()..seed(KeyParameter(seed));
}

/// Generates a cryptographically strong RSA key pair (`bitLength` defaults to 2048).
AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> generateMailRsaKeyPair({
  int bitLength = 2048,
}) {
  final gen = RSAKeyGenerator()
    ..init(
      ParametersWithRandom(
        RSAKeyGeneratorParameters(BigInt.from(65537), bitLength, 64),
        _secureRandom(),
      ),
    );
  final pair = gen.generateKeyPair();
  return AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey>(
    pair.publicKey,
    pair.privateKey,
  );
}

/// Encodes an RSA private key as PKCS#1 PEM (`-----BEGIN RSA PRIVATE KEY-----`).
String encodeRsaPrivateKeyPem(RSAPrivateKey key) {
  final p = key.p!;
  final q = key.q!;
  final d = key.privateExponent!;
  final dP = d % (p - BigInt.one);
  final dQ = d % (q - BigInt.one);
  final qInv = q.modInverse(p);
  final seq = ASN1Sequence()
    ..add(ASN1Integer(BigInt.zero))
    ..add(ASN1Integer(key.modulus!))
    ..add(ASN1Integer(key.publicExponent!))
    ..add(ASN1Integer(d))
    ..add(ASN1Integer(p))
    ..add(ASN1Integer(q))
    ..add(ASN1Integer(dP))
    ..add(ASN1Integer(dQ))
    ..add(ASN1Integer(qInv));
  return _encodePem('RSA PRIVATE KEY', seq.encodedBytes);
}

/// Parses a PKCS#1 (`RSA PRIVATE KEY`) PEM private key.
RSAPrivateKey parseRsaPrivateKeyPem(String pem) {
  final der = _decodePem(pem, 'RSA PRIVATE KEY');
  final seq = ASN1Parser(der).nextObject() as ASN1Sequence;
  final elems = seq.elements;
  if (elems.length < 6) {
    throw const FormatException('Invalid PKCS#1 RSA private key.');
  }
  final n = (elems[1] as ASN1Integer).valueAsBigInteger;
  final d = (elems[3] as ASN1Integer).valueAsBigInteger;
  final p = (elems[4] as ASN1Integer).valueAsBigInteger;
  final q = (elems[5] as ASN1Integer).valueAsBigInteger;
  return RSAPrivateKey(n, d, p, q);
}

/// Builds a self-signed X.509 v3 certificate signed with `sha256WithRSAEncryption`.
MailX509Certificate buildSelfSignedX509Certificate({
  required RSAPublicKey publicKey,
  required RSAPrivateKey privateKey,
  required String commonName,
  required String email,
  DateTime? now,
  Duration validity = const Duration(days: 365),
}) {
  final start = (now ?? DateTime.now()).toUtc();
  final end = start.add(validity);
  final rand = Random.secure();
  final serialBytes = Uint8List(8);
  for (var i = 0; i < 8; i++) {
    serialBytes[i] = rand.nextInt(256);
  }
  serialBytes[0] &= 0x7f; // positive ASN.1 integer
  if (serialBytes[0] == 0) serialBytes[0] = 1;
  final serial = _bytesToBigInt(serialBytes);

  final sigAlg = _algId([1, 2, 840, 113549, 1, 1, 11]); // sha256WithRSA
  final name = _buildX509Name(commonName: commonName, email: email);

  final validitySeq = ASN1Sequence()
    ..add(ASN1UtcTime(start))
    ..add(ASN1UtcTime(end));

  final rsaPubSeq = ASN1Sequence()
    ..add(ASN1Integer(publicKey.modulus!))
    ..add(ASN1Integer(publicKey.publicExponent!));
  final spki = ASN1Sequence()
    ..add(_algId([1, 2, 840, 113549, 1, 1, 1])) // rsaEncryption
    ..add(ASN1BitString(rsaPubSeq.encodedBytes));

  // Explicit [0] v3 (2)
  final v3 = ASN1Object.preEncoded(0xA0, ASN1Integer(BigInt.two).encodedBytes);

  final tbs = ASN1Sequence()
    ..add(v3)
    ..add(ASN1Integer(serial))
    ..add(sigAlg)
    ..add(name)
    ..add(validitySeq)
    ..add(name)
    ..add(spki);

  final tbsBytes = tbs.encodedBytes;
  final signature = _rsaSha256Sign(tbsBytes, privateKey);

  final cert = ASN1Sequence()
    ..add(tbs)
    ..add(sigAlg)
    ..add(ASN1BitString(signature));

  return parseX509CertificateDer(cert.encodedBytes);
}

/// Parses a PEM-encoded X.509 certificate.
MailX509Certificate parseX509CertificatePem(String pem) =>
    parseX509CertificateDer(_decodePem(pem, 'CERTIFICATE'));

/// Parses a DER-encoded X.509 certificate and extracts its RSA public key and
/// subject/issuer/validity metadata.
MailX509Certificate parseX509CertificateDer(Uint8List der) {
  final root = ASN1Parser(der).nextObject();
  if (root is! ASN1Sequence || root.elements.length < 3) {
    throw const FormatException('Invalid X.509 certificate.');
  }
  final tbs = root.elements[0];
  if (tbs is! ASN1Sequence) {
    throw const FormatException('Invalid X.509 TBSCertificate.');
  }
  final sigBit = root.elements[2];
  if (sigBit is! ASN1BitString) {
    throw const FormatException('Invalid X.509 signature.');
  }
  final elems = tbs.elements;
  var idx = 0;
  if (elems.isNotEmpty && elems[0].tag == 0xA0) {
    idx = 1; // optional version [0]
  }
  if (elems.length < idx + 6) {
    throw const FormatException('Incomplete X.509 TBSCertificate.');
  }
  final serial = (elems[idx] as ASN1Integer).valueAsBigInteger;
  final issuer = _parseX509Name(elems[idx + 2] as ASN1Sequence);
  final validity = elems[idx + 3] as ASN1Sequence;
  final notBefore = _parseAsn1Time(validity.elements[0]);
  final notAfter = _parseAsn1Time(validity.elements[1]);
  final subject = _parseX509Name(elems[idx + 4] as ASN1Sequence);
  final spki = elems[idx + 5] as ASN1Sequence;
  final spkiBits = spki.elements[1] as ASN1BitString;
  final pubBytes = _bitStringContent(spkiBits);
  final pubSeq = ASN1Parser(pubBytes).nextObject() as ASN1Sequence;
  final n = (pubSeq.elements[0] as ASN1Integer).valueAsBigInteger;
  final e = (pubSeq.elements[1] as ASN1Integer).valueAsBigInteger;

  final fp = dart_crypto.sha256.convert(der).toString().toUpperCase();
  return MailX509Certificate(
    der: Uint8List.fromList(der),
    subjectCommonName: subject.cn ?? '',
    subjectEmail: subject.email,
    issuerCommonName: issuer.cn ?? '',
    serialNumber: serial,
    notBefore: notBefore,
    notAfter: notAfter,
    publicKey: RSAPublicKey(n, e),
    tbsBytes: Uint8List.fromList(tbs.encodedBytes),
    signatureBytes: _bitStringContent(sigBit),
    sha256Fingerprint: fp,
  );
}

/// Verifies [cert] against explicit [trustedAnchors] (exact match or valid
/// issuer RSA-SHA256 signature) and validity window at [now].
bool verifyX509Certificate(
  MailX509Certificate cert, {
  required List<MailX509Certificate> trustedAnchors,
  DateTime? now,
}) {
  final checkTime = (now ?? DateTime.now()).toUtc();
  if (!cert.isValidAt(checkTime)) return false;
  for (final anchor in trustedAnchors) {
    if (!anchor.isValidAt(checkTime)) continue;
    if (anchor.sha256Fingerprint == cert.sha256Fingerprint) {
      return _rsaSha256Verify(cert.tbsBytes, cert.signatureBytes, anchor.publicKey);
    }
    if (anchor.subjectCommonName == cert.issuerCommonName &&
        _rsaSha256Verify(cert.tbsBytes, cert.signatureBytes, anchor.publicKey)) {
      return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// S/MIME Sign, Verify, Encrypt, Decrypt (CMS / PKCS#7 RFC 5652 & RFC 8551)
// ---------------------------------------------------------------------------

/// Creates a real S/MIME `multipart/signed` MIME message with a detached
/// DER-encoded CMS `SignedData` (`application/pkcs7-signature`) signed using
/// RSA-SHA256 over [entityBytes].
Uint8List signSmimeMime(
  Uint8List entityBytes, {
  required MailSmimeIdentity identity,
  String? from,
  String? to,
  String? subject,
  String boundary = 'crispoffice-smime-signed-v1',
}) {
  final canonicalEntity = _canonicalizeCrlf(entityBytes);
  final sigDer = _buildCmsSignedData(canonicalEntity, identity);
  final sigB64 = _wrapBase64(sigDer);

  final out = BytesBuilder(copy: false);
  if (from != null && from.isNotEmpty) {
    out.add(utf8.encode('From: ${_cleanHeader(from)}\r\n'));
  }
  if (to != null && to.isNotEmpty) {
    out.add(utf8.encode('To: ${_cleanHeader(to)}\r\n'));
  }
  if (subject != null && subject.isNotEmpty) {
    out.add(utf8.encode('Subject: ${_cleanHeader(subject)}\r\n'));
  }
  out
    ..add(utf8.encode('MIME-Version: 1.0\r\n'))
    ..add(
      utf8.encode(
        'Content-Type: multipart/signed; protocol="application/pkcs7-signature"; '
        'micalg=sha-256; boundary="$boundary"\r\n\r\n',
      ),
    )
    ..add(utf8.encode('--$boundary\r\n'))
    ..add(canonicalEntity)
    ..add(utf8.encode('\r\n--$boundary\r\n'))
    ..add(
      utf8.encode(
        'Content-Type: application/pkcs7-signature; name="smime.p7s"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        'Content-Disposition: attachment; filename="smime.p7s"\r\n\r\n',
      ),
    )
    ..add(utf8.encode(sigB64))
    ..add(utf8.encode('\r\n--$boundary--\r\n'));
  return out.toBytes();
}

/// Cryptographically verifies a `multipart/signed` S/MIME message against
/// [keyring.trustedCertificates]. Never returns `verified: true` unless the
/// RSA-SHA256 signature matches the exact signed MIME entity bytes AND the
/// signer certificate is valid and trusted by [keyring].
MailCryptoStatus verifySmimeMime(
  Uint8List rawMime, {
  required MailCryptoKeyring keyring,
  DateTime? now,
}) {
  final split = _extractMultipartSignedParts(rawMime);
  if (split == null) {
    return const MailCryptoStatus(
      kind: MailCryptoKind.smimeSigned,
      verified: false,
      details: 'Malformed multipart/signed S/MIME structure.',
    );
  }
  try {
    final sigDer = _decodeMimePartBytes(split.signaturePart);
    final parsed = _parseCmsSignedData(sigDer);
    final cert = parsed.certificate;
    final signerId = cert?.identity;
    if (cert == null) {
      return const MailCryptoStatus(
        kind: MailCryptoKind.smimeSigned,
        verified: false,
        details: 'No signer certificate embedded in CMS SignedData.',
      );
    }
    final sigOk = _rsaSha256Verify(
      split.signedEntityBytes,
      parsed.signature,
      cert.publicKey,
    );
    if (!sigOk) {
      return MailCryptoStatus(
        kind: MailCryptoKind.smimeSigned,
        verified: false,
        protocol: 'application/pkcs7-signature',
        signerIdentity: signerId,
        algorithm: 'RSA-SHA256',
        details: 'Cryptographic signature verification failed (tampered or mismatched).',
      );
    }
    final trusted = verifyX509Certificate(
      cert,
      trustedAnchors: keyring.trustedCertificates,
      now: now,
    );
    return MailCryptoStatus(
      kind: MailCryptoKind.smimeSigned,
      verified: trusted,
      protocol: 'application/pkcs7-signature',
      signerIdentity: signerId,
      algorithm: 'RSA-SHA256',
      details: trusted
          ? 'Verified S/MIME RSA-SHA256 signature (trusted certificate).'
          : 'Signature matches body, but certificate is not in trusted keyring.',
    );
  } on Object {
    return const MailCryptoStatus(
      kind: MailCryptoKind.smimeSigned,
      verified: false,
      protocol: 'application/pkcs7-signature',
      details: 'Unable to parse CMS SignedData payload.',
    );
  }
}

/// Encrypts [plainMime] for [recipientCert] using AES-256-CBC + RSAES-PKCS1-v1_5
/// wrapped inside a DER-encoded CMS `EnvelopedData` (`application/pkcs7-mime`).
Uint8List encryptSmimeMime(
  Uint8List plainMime, {
  required MailX509Certificate recipientCert,
  String? from,
  String? to,
  String? subject,
}) {
  final rand = Random.secure();
  final aesKey = Uint8List(32);
  final iv = Uint8List(16);
  for (var i = 0; i < 32; i++) {
    aesKey[i] = rand.nextInt(256);
  }
  for (var i = 0; i < 16; i++) {
    iv[i] = rand.nextInt(256);
  }
  final ciphertext = _aes256CbcEncrypt(plainMime, aesKey, iv);
  final encryptedKey = _rsaEncrypt(aesKey, recipientCert.publicKey);
  final cmsDer = _buildCmsEnvelopedData(
    recipientCert: recipientCert,
    encryptedKey: encryptedKey,
    iv: iv,
    ciphertext: ciphertext,
  );
  final out = StringBuffer();
  if (from != null && from.isNotEmpty) {
    out.write('From: ${_cleanHeader(from)}\r\n');
  }
  if (to != null && to.isNotEmpty) {
    out.write('To: ${_cleanHeader(to)}\r\n');
  }
  if (subject != null && subject.isNotEmpty) {
    out.write('Subject: ${_cleanHeader(subject)}\r\n');
  }
  out
    ..write('MIME-Version: 1.0\r\n')
    ..write(
      'Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name="smime.p7m"\r\n',
    )
    ..write('Content-Transfer-Encoding: base64\r\n')
    ..write('Content-Disposition: attachment; filename="smime.p7m"\r\n\r\n')
    ..write(_wrapBase64(cmsDer))
    ..write('\r\n');
  return Uint8List.fromList(utf8.encode(out.toString()));
}

/// Decrypts an `application/pkcs7-mime` CMS `EnvelopedData` message using
/// matching private keys in [keyring.smimeIdentities]. Returns `null` if no
/// matching key can decrypt the message.
Uint8List? decryptSmimeMime(
  Uint8List rawMime, {
  required MailCryptoKeyring keyring,
}) {
  if (keyring.smimeIdentities.isEmpty) return null;
  try {
    final der = _decodeMimePartBytes(rawMime);
    final env = _parseCmsEnvelopedData(der);
    for (final identity in keyring.smimeIdentities) {
      try {
        final aesKey = _rsaDecrypt(env.encryptedKey, identity.privateKey);
        if (aesKey.length != 32) continue;
        return _aes256CbcDecrypt(env.ciphertext, aesKey, env.iv);
      } on Object {
        continue;
      }
    }
    return null;
  } on Object {
    return null;
  }
}

// ---------------------------------------------------------------------------
// OpenPGP Key Building, Sign, Verify, Encrypt, Decrypt (RFC 4880 / RFC 3156)
// ---------------------------------------------------------------------------

/// Wraps an RSA key pair into an RFC 4880 v4 OpenPGP key pair with real
/// SHA-1 v4 fingerprint & 64-bit Key ID.
MailPgpKeyPair createOpenPgpKeyPair({
  required AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> rsaPair,
  required String userId,
  DateTime? createdUtc,
}) {
  final ts = (createdUtc ?? DateTime.now()).toUtc();
  final epochSec = ts.millisecondsSinceEpoch ~/ 1000;
  final body = BytesBuilder(copy: false)
    ..addByte(4) // v4
    ..add(_uint32be(epochSec))
    ..addByte(1) // RSA (Encrypt or Sign)
    ..add(_encodeMpi(rsaPair.publicKey.modulus!))
    ..add(_encodeMpi(rsaPair.publicKey.publicExponent!));
  final packetBody = body.toBytes();

  // RFC 4880 §12.2 v4 fingerprint: SHA-1(0x99 || len_hi || len_lo || packetBody)
  final fpInput = BytesBuilder(copy: false)
    ..addByte(0x99)
    ..addByte((packetBody.length >> 8) & 0xff)
    ..addByte(packetBody.length & 0xff)
    ..add(packetBody);
  final fpHex = dart_crypto.sha1
      .convert(fpInput.toBytes())
      .toString()
      .toUpperCase();
  final keyIdHex = fpHex.substring(fpHex.length - 16);

  return MailPgpKeyPair(
    publicKey: MailPgpPublicKey(
      publicKey: rsaPair.publicKey,
      createdUtc: ts,
      userId: userId,
      packetBody: packetBody,
      fingerprintHex: fpHex,
      keyIdHex: keyIdHex,
    ),
    privateKey: rsaPair.privateKey,
  );
}

/// Parses an ASCII-armored RFC 4880 v4 RSA Public Key block.
MailPgpPublicKey parseOpenPgpPublicKeyArmor(String armored) {
  final bytes = _dearmorPgp(armored);
  final packets = _parsePgpPackets(bytes);
  Uint8List? pubBody;
  var userId = '';
  for (final pkt in packets) {
    if (pkt.tag == 6 && pubBody == null) pubBody = pkt.body;
    if (pkt.tag == 13 && userId.isEmpty) {
      userId = utf8.decode(pkt.body, allowMalformed: true);
    }
  }
  if (pubBody == null || pubBody.length < 10 || pubBody[0] != 4 || pubBody[5] != 1) {
    throw const FormatException('Unsupported or invalid OpenPGP v4 RSA public key.');
  }
  final epochSec =
      (pubBody[1] << 24) | (pubBody[2] << 16) | (pubBody[3] << 8) | pubBody[4];
  final nRes = _decodeMpi(pubBody, 6);
  final eRes = _decodeMpi(pubBody, nRes.nextOffset);

  final fpInput = BytesBuilder(copy: false)
    ..addByte(0x99)
    ..addByte((pubBody.length >> 8) & 0xff)
    ..addByte(pubBody.length & 0xff)
    ..add(pubBody);
  final fpHex = dart_crypto.sha1
      .convert(fpInput.toBytes())
      .toString()
      .toUpperCase();
  return MailPgpPublicKey(
    publicKey: RSAPublicKey(nRes.value, eRes.value),
    createdUtc: DateTime.fromMillisecondsSinceEpoch(epochSec * 1000, isUtc: true),
    userId: userId,
    packetBody: Uint8List.fromList(pubBody),
    fingerprintHex: fpHex,
    keyIdHex: fpHex.substring(fpHex.length - 16),
  );
}

/// Creates a real RFC 3156 PGP/MIME `multipart/signed` message with an
/// RFC 4880 v4 RSA-SHA256 Tag 2 signature packet (ASCII-armored with CRC-24).
Uint8List signOpenPgpMime(
  Uint8List entityBytes, {
  required MailPgpKeyPair identity,
  String? from,
  String? to,
  String? subject,
  DateTime? timestamp,
  String boundary = 'crispoffice-pgp-signed-v1',
}) {
  final canonicalEntity = _canonicalizeCrlf(entityBytes);
  final epochSec = (timestamp ?? DateTime.now()).toUtc().millisecondsSinceEpoch ~/ 1000;

  // Hashed subpackets: Signature Creation Time (type 2) + Issuer Key ID (type 16)
  final hashedSub = BytesBuilder(copy: false)
    ..add([5, 2, ..._uint32be(epochSec)])
    ..add([9, 16, ..._hexToBytes(identity.publicKey.keyIdHex)]);
  final hashedSubBytes = hashedSub.toBytes();

  // RFC 4880 §5.2.4 v4 signature header
  final sigHeader = BytesBuilder(copy: false)
    ..addByte(4) // v4
    ..addByte(0x00) // binary document
    ..addByte(1) // RSA
    ..addByte(8) // SHA-256
    ..addByte((hashedSubBytes.length >> 8) & 0xff)
    ..addByte(hashedSubBytes.length & 0xff)
    ..add(hashedSubBytes);
  final sigHeaderBytes = sigHeader.toBytes();

  // Hash input = canonicalEntity || sigHeaderBytes || 0x04 0xFF || uint32(sigHeaderBytes.length)
  final hashInput = BytesBuilder(copy: false)
    ..add(canonicalEntity)
    ..add(sigHeaderBytes)
    ..addByte(0x04)
    ..addByte(0xFF)
    ..add(_uint32be(sigHeaderBytes.length));
  final hashInputBytes = hashInput.toBytes();
  final digest = dart_crypto.sha256.convert(hashInputBytes).bytes;
  final rsaSig = _rsaSha256Sign(hashInputBytes, identity.privateKey);

  final sigPacketBody = BytesBuilder(copy: false)
    ..add(sigHeaderBytes)
    ..add([0, 0]) // unhashed subpacket len = 0
    ..add([digest[0], digest[1]]) // left 16 bits of hash
    ..add(_encodeMpi(_bytesToBigInt(rsaSig)));
  final armoredSig = _armorPgp(
    'PGP SIGNATURE',
    _pgpPacket(2, sigPacketBody.toBytes()),
  );

  final out = BytesBuilder(copy: false);
  if (from != null && from.isNotEmpty) {
    out.add(utf8.encode('From: ${_cleanHeader(from)}\r\n'));
  }
  if (to != null && to.isNotEmpty) {
    out.add(utf8.encode('To: ${_cleanHeader(to)}\r\n'));
  }
  if (subject != null && subject.isNotEmpty) {
    out.add(utf8.encode('Subject: ${_cleanHeader(subject)}\r\n'));
  }
  out
    ..add(utf8.encode('MIME-Version: 1.0\r\n'))
    ..add(
      utf8.encode(
        'Content-Type: multipart/signed; protocol="application/pgp-signature"; '
        'micalg=pgp-sha256; boundary="$boundary"\r\n\r\n',
      ),
    )
    ..add(utf8.encode('--$boundary\r\n'))
    ..add(canonicalEntity)
    ..add(utf8.encode('\r\n--$boundary\r\n'))
    ..add(
      utf8.encode(
        'Content-Type: application/pgp-signature; name="signature.asc"\r\n'
        'Content-Description: OpenPGP digital signature\r\n\r\n',
      ),
    )
    ..add(utf8.encode(armoredSig))
    ..add(utf8.encode('\r\n--$boundary--\r\n'));
  return out.toBytes();
}

/// Cryptographically verifies a PGP/MIME `multipart/signed` message against
/// [keyring.pgpPublicKeys].
MailCryptoStatus verifyOpenPgpMime(
  Uint8List rawMime, {
  required MailCryptoKeyring keyring,
}) {
  final split = _extractMultipartSignedParts(rawMime);
  if (split == null) {
    return const MailCryptoStatus(
      kind: MailCryptoKind.pgpMimeSigned,
      verified: false,
      protocol: 'application/pgp-signature',
      details: 'Malformed PGP/MIME multipart/signed structure.',
    );
  }
  try {
    final sigText = utf8.decode(
      _decodeMimePartBytes(split.signaturePart),
      allowMalformed: true,
    );
    final rawPkt = _dearmorPgp(sigText);
    final packets = _parsePgpPackets(rawPkt);
    final sigPkt = packets.where((p) => p.tag == 2).firstOrNull;
    if (sigPkt == null || sigPkt.body.length < 10) {
      return const MailCryptoStatus(
        kind: MailCryptoKind.pgpMimeSigned,
        verified: false,
        protocol: 'application/pgp-signature',
        details: 'No OpenPGP Signature packet found.',
      );
    }
    final b = sigPkt.body;
    if (b[0] != 4 || b[2] != 1 || b[3] != 8) {
      return const MailCryptoStatus(
        kind: MailCryptoKind.pgpMimeSigned,
        verified: false,
        protocol: 'application/pgp-signature',
        details: 'Only OpenPGP v4 RSA-SHA256 signatures are supported for verification.',
      );
    }
    final hashedLen = (b[4] << 8) | b[5];
    final sigHeaderEnd = 6 + hashedLen;
    if (sigHeaderEnd + 4 > b.length) {
      throw const FormatException('Truncated OpenPGP signature.');
    }
    final sigHeaderBytes = b.sublist(0, sigHeaderEnd);
    final unhashedLen = (b[sigHeaderEnd] << 8) | b[sigHeaderEnd + 1];
    final unhashedStart = sigHeaderEnd + 2;
    final hashPrefixOffset = unhashedStart + unhashedLen;
    if (hashPrefixOffset + 2 >= b.length) {
      throw const FormatException('Truncated OpenPGP signature.');
    }
    final issuerKeyId =
        _extractPgpIssuerKeyId(b.sublist(6, sigHeaderEnd)) ??
        _extractPgpIssuerKeyId(b.sublist(unhashedStart, hashPrefixOffset));
    final sigMpi = _decodeMpi(b, hashPrefixOffset + 2);
    final sigBytes = _bigIntToBytes(sigMpi.value);

    final hashInput = BytesBuilder(copy: false)
      ..add(split.signedEntityBytes)
      ..add(sigHeaderBytes)
      ..addByte(0x04)
      ..addByte(0xFF)
      ..add(_uint32be(sigHeaderBytes.length));
    final hashInputBytes = hashInput.toBytes();

    final matchingKey = issuerKeyId == null
        ? null
        : keyring.pgpPublicKeys
            .where((k) => k.keyIdHex.toUpperCase() == issuerKeyId.toUpperCase())
            .firstOrNull;
    if (matchingKey == null) {
      return MailCryptoStatus(
        kind: MailCryptoKind.pgpMimeSigned,
        verified: false,
        protocol: 'application/pgp-signature',
        keyId: issuerKeyId,
        algorithm: 'RSA / SHA-256',
        details: 'Signer OpenPGP key $issuerKeyId is not in trusted keyring.',
      );
    }
    final verified = _rsaSha256Verify(
      hashInputBytes,
      sigBytes,
      matchingKey.publicKey,
    );
    return MailCryptoStatus(
      kind: MailCryptoKind.pgpMimeSigned,
      verified: verified,
      protocol: 'application/pgp-signature',
      signerIdentity: matchingKey.userId,
      keyId: matchingKey.keyIdHex,
      algorithm: 'RSA / SHA-256',
      details: verified
          ? 'Verified OpenPGP RSA-SHA256 signature.'
          : 'OpenPGP signature verification failed (body tampered or invalid).',
    );
  } on Object {
    return const MailCryptoStatus(
      kind: MailCryptoKind.pgpMimeSigned,
      verified: false,
      protocol: 'application/pgp-signature',
      details: 'Unable to parse OpenPGP signature packet.',
    );
  }
}

/// Encrypts [plainMime] for [recipientKey] as RFC 3156 `multipart/encrypted`
/// carrying RFC 4880 Tag 1 PKESK (RSA-wrapped AES-256 session key) + Tag 18
/// SEIPD (AES-256-CFB + Tag 11 Literal Data + Tag 19 SHA-1 MDC).
Uint8List encryptOpenPgpMime(
  Uint8List plainMime, {
  required MailPgpPublicKey recipientKey,
  String? from,
  String? to,
  String? subject,
  String boundary = 'crispoffice-pgp-enc-v1',
}) {
  final rand = Random.secure();
  final sessionKey = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    sessionKey[i] = rand.nextInt(256);
  }
  // RFC 4880 §5.1: 1-byte sym alg (9 = AES256) || sessionKey || 2-byte checksum
  var checksum = 0;
  for (final byte in sessionKey) {
    checksum = (checksum + byte) & 0xffff;
  }
  final keyFrame = Uint8List(1 + 32 + 2)
    ..[0] = 9 // AES-256
    ..setRange(1, 33, sessionKey)
    ..[33] = (checksum >> 8) & 0xff
    ..[34] = checksum & 0xff;
  final rsaWrapped = _rsaEncrypt(keyFrame, recipientKey.publicKey);

  // Tag 1 PKESK packet body: version(3) || keyId(8) || pubAlg(1=RSA) || MPI(m^e mod n)
  final pkeskBody = BytesBuilder(copy: false)
    ..addByte(3)
    ..add(_hexToBytes(recipientKey.keyIdHex))
    ..addByte(1)
    ..add(_encodeMpi(_bytesToBigInt(rsaWrapped)));

  // Literal Data Packet (Tag 11): 'b', fnLen=0, date=0, data
  final litBody = BytesBuilder(copy: false)
    ..addByte(0x62) // 'b'
    ..addByte(0)
    ..add([0, 0, 0, 0])
    ..add(plainMime);
  final litPacket = _pgpPacket(11, litBody.toBytes());

  // RFC 4880 §5.13 SEIPD plaintext: 16 random prefix + 2 quick-check + litPacket + MDC (0xD3 0x14 || SHA1)
  final prefix = Uint8List(18);
  for (var i = 0; i < 16; i++) {
    prefix[i] = rand.nextInt(256);
  }
  prefix[16] = prefix[14];
  prefix[17] = prefix[15];

  final mdcInput = BytesBuilder(copy: false)
    ..add(prefix)
    ..add(litPacket)
    ..add([0xD3, 0x14]);
  final mdcHash = dart_crypto.sha1.convert(mdcInput.toBytes()).bytes;
  final seipdPlain = BytesBuilder(copy: false)
    ..add(prefix)
    ..add(litPacket)
    ..add([0xD3, 0x14])
    ..add(mdcHash);

  final encryptedPayload = _aes256CfbOpenPgpEncrypt(
    seipdPlain.toBytes(),
    sessionKey,
  );
  final seipdBody = BytesBuilder(copy: false)
    ..addByte(1) // SEIPD version 1
    ..add(encryptedPayload);

  final messageBytes = BytesBuilder(copy: false)
    ..add(_pgpPacket(1, pkeskBody.toBytes()))
    ..add(_pgpPacket(18, seipdBody.toBytes()));
  final armored = _armorPgp('PGP MESSAGE', messageBytes.toBytes());

  final out = StringBuffer();
  if (from != null && from.isNotEmpty) {
    out.write('From: ${_cleanHeader(from)}\r\n');
  }
  if (to != null && to.isNotEmpty) {
    out.write('To: ${_cleanHeader(to)}\r\n');
  }
  if (subject != null && subject.isNotEmpty) {
    out.write('Subject: ${_cleanHeader(subject)}\r\n');
  }
  out
    ..write('MIME-Version: 1.0\r\n')
    ..write(
      'Content-Type: multipart/encrypted; protocol="application/pgp-encrypted"; '
      'boundary="$boundary"\r\n\r\n',
    )
    ..write('--$boundary\r\n')
    ..write('Content-Type: application/pgp-encrypted\r\n\r\n')
    ..write('Version: 1\r\n')
    ..write('--$boundary\r\n')
    ..write('Content-Type: application/octet-stream; name="encrypted.asc"\r\n\r\n')
    ..write(armored)
    ..write('\r\n--$boundary--\r\n');
  return Uint8List.fromList(utf8.encode(out.toString()));
}

/// Decrypts an RFC 3156 `multipart/encrypted` OpenPGP message using matching
/// private keys in [keyring.pgpIdentities], verifying the RFC 4880 §5.13
/// SHA-1 MDC integrity packet before returning plaintext.
Uint8List? decryptOpenPgpMime(
  Uint8List rawMime, {
  required MailCryptoKeyring keyring,
}) {
  if (keyring.pgpIdentities.isEmpty) return null;
  try {
    final text = utf8.decode(rawMime, allowMalformed: true);
    final rawPkts = _dearmorPgp(text);
    final packets = _parsePgpPackets(rawPkts);
    final pkesks = packets.where((p) => p.tag == 1).toList();
    final seipd = packets.where((p) => p.tag == 18).firstOrNull;
    if (pkesks.isEmpty || seipd == null || seipd.body.length < 2 || seipd.body[0] != 1) {
      return null;
    }
    final ciphertext = seipd.body.sublist(1);
    for (final pkesk in pkesks) {
      final b = pkesk.body;
      if (b.length < 12 || b[0] != 3 || b[9] != 1) continue;
      final mpi = _decodeMpi(b, 10);
      final wrappedBytes = _bigIntToBytes(mpi.value);
      for (final identity in keyring.pgpIdentities) {
        try {
          final frame = _rsaDecrypt(wrappedBytes, identity.privateKey);
          if (frame.length != 35 || frame[0] != 9) continue;
          final sessionKey = frame.sublist(1, 33);
          var sum = 0;
          for (final byte in sessionKey) {
            sum = (sum + byte) & 0xffff;
          }
          final expectedSum = (frame[33] << 8) | frame[34];
          if (sum != expectedSum) continue;

          final plain = _aes256CfbOpenPgpDecrypt(ciphertext, sessionKey);
          if (plain.length < 18 + 22) continue;
          if (plain[16] != plain[14] || plain[17] != plain[15]) continue;

          // Verify trailing RFC 4880 Tag 19 MDC packet (0xD3 0x14 + 20-byte SHA-1)
          final mdcStart = plain.length - 22;
          if (plain[mdcStart] != 0xD3 || plain[mdcStart + 1] != 0x14) continue;
          final expectedMdc = dart_crypto.sha1
              .convert(plain.sublist(0, mdcStart + 2))
              .bytes;
          var mdcMatch = true;
          for (var i = 0; i < 20; i++) {
            if (plain[mdcStart + 2 + i] != expectedMdc[i]) {
              mdcMatch = false;
              break;
            }
          }
          if (!mdcMatch) continue;

          final innerPackets = _parsePgpPackets(plain.sublist(18, mdcStart));
          final lit = innerPackets.where((p) => p.tag == 11).firstOrNull;
          if (lit == null || lit.body.length < 6) continue;
          final fnLen = lit.body[1];
          final dataOffset = 2 + fnLen + 4;
          if (dataOffset > lit.body.length) continue;
          return Uint8List.fromList(lit.body.sublist(dataOffset));
        } on Object {
          continue;
        }
      }
    }
    return null;
  } on Object {
    return null;
  }
}

/// High-level helper that inspects [rawMime], decrypts S/MIME or OpenPGP
/// encrypted payloads using [keyring], and cryptographically verifies any
/// outer or decrypted inner S/MIME / OpenPGP signature.
MailCryptoOperationResult verifyAndDecryptMailMime(
  Uint8List rawMime,
  MailCryptoKeyring keyring, {
  DateTime? now,
}) {
  final head = utf8.decode(
    rawMime.length > 4096 ? rawMime.sublist(0, 4096) : rawMime,
    allowMalformed: true,
  ).toLowerCase();

  // 1. S/MIME Encrypted
  if (head.contains('application/pkcs7-mime') ||
      head.contains('application/x-pkcs7-mime')) {
    final decrypted = decryptSmimeMime(rawMime, keyring: keyring);
    if (decrypted == null) {
      return const MailCryptoOperationResult(
        status: MailCryptoStatus(
          kind: MailCryptoKind.smimeEncrypted,
          verified: false,
          protocol: 'application/pkcs7-mime',
          details: 'No matching private key in keyring to decrypt S/MIME message.',
        ),
      );
    }
    final innerHead = utf8.decode(
      decrypted.length > 2048 ? decrypted.sublist(0, 2048) : decrypted,
      allowMalformed: true,
    ).toLowerCase();
    if (innerHead.contains('multipart/signed') &&
        innerHead.contains('pkcs7-signature')) {
      final innerSig = verifySmimeMime(decrypted, keyring: keyring, now: now);
      return MailCryptoOperationResult(
        status: innerSig,
        decryptedMime: decrypted,
      );
    }
    return MailCryptoOperationResult(
      status: const MailCryptoStatus(
        kind: MailCryptoKind.smimeEncrypted,
        verified: true,
        protocol: 'application/pkcs7-mime',
        algorithm: 'RSA / AES-256-CBC',
        details: 'Decrypted S/MIME CMS EnvelopedData.',
      ),
      decryptedMime: decrypted,
    );
  }

  // 2. OpenPGP Encrypted
  if (head.contains('multipart/encrypted') &&
      head.contains('application/pgp-encrypted')) {
    final decrypted = decryptOpenPgpMime(rawMime, keyring: keyring);
    if (decrypted == null) {
      return const MailCryptoOperationResult(
        status: MailCryptoStatus(
          kind: MailCryptoKind.pgpMimeEncrypted,
          verified: false,
          protocol: 'application/pgp-encrypted',
          details: 'No matching OpenPGP private key in keyring to decrypt message.',
        ),
      );
    }
    final innerHead = utf8.decode(
      decrypted.length > 2048 ? decrypted.sublist(0, 2048) : decrypted,
      allowMalformed: true,
    ).toLowerCase();
    if (innerHead.contains('multipart/signed') &&
        innerHead.contains('pgp-signature')) {
      final innerSig = verifyOpenPgpMime(decrypted, keyring: keyring);
      return MailCryptoOperationResult(
        status: innerSig,
        decryptedMime: decrypted,
      );
    }
    return MailCryptoOperationResult(
      status: const MailCryptoStatus(
        kind: MailCryptoKind.pgpMimeEncrypted,
        verified: true,
        protocol: 'application/pgp-encrypted',
        algorithm: 'RSA / AES-256-CFB + MDC',
        details: 'Decrypted OpenPGP SEIPD message (MDC integrity verified).',
      ),
      decryptedMime: decrypted,
    );
  }

  // 3. S/MIME Signed
  if (head.contains('multipart/signed') &&
      head.contains('pkcs7-signature')) {
    return MailCryptoOperationResult(
      status: verifySmimeMime(rawMime, keyring: keyring, now: now),
    );
  }

  // 4. OpenPGP Signed
  if (head.contains('multipart/signed') &&
      head.contains('pgp-signature')) {
    return MailCryptoOperationResult(
      status: verifyOpenPgpMime(rawMime, keyring: keyring),
    );
  }

  return const MailCryptoOperationResult(status: MailCryptoStatus.none);
}

// ---------------------------------------------------------------------------
// Internal Cryptographic & ASN.1 / RFC 4880 Helpers
// ---------------------------------------------------------------------------

Uint8List _rsaSha256Sign(Uint8List data, RSAPrivateKey privateKey) {
  final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(privateKey));
  return signer.generateSignature(data).bytes;
}

bool _rsaSha256Verify(
  Uint8List data,
  Uint8List signature,
  RSAPublicKey publicKey,
) {
  try {
    final verifier = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(false, PublicKeyParameter<RSAPublicKey>(publicKey));
    return verifier.verifySignature(data, RSASignature(signature));
  } on Object {
    return false;
  }
}

Uint8List _rsaEncrypt(Uint8List plain, RSAPublicKey publicKey) {
  final enc = PKCS1Encoding(RSAEngine())
    ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));
  return enc.process(plain);
}

Uint8List _rsaDecrypt(Uint8List cipher, RSAPrivateKey privateKey) {
  final dec = PKCS1Encoding(RSAEngine())
    ..init(false, PrivateKeyParameter<RSAPrivateKey>(privateKey));
  return dec.process(cipher);
}

Uint8List _aes256CbcEncrypt(Uint8List plain, Uint8List key, Uint8List iv) {
  final padLen = 16 - (plain.length % 16);
  final padded = Uint8List(plain.length + padLen)
    ..setRange(0, plain.length, plain)
    ..fillRange(plain.length, plain.length + padLen, padLen);
  final cipher = CBCBlockCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), iv));
  final out = Uint8List(padded.length);
  for (var offset = 0; offset < padded.length; offset += 16) {
    cipher.processBlock(padded, offset, out, offset);
  }
  return out;
}

Uint8List _aes256CbcDecrypt(Uint8List cipherBytes, Uint8List key, Uint8List iv) {
  if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
    throw const FormatException('Invalid AES-CBC block length.');
  }
  final cipher = CBCBlockCipher(AESEngine())
    ..init(false, ParametersWithIV(KeyParameter(key), iv));
  final out = Uint8List(cipherBytes.length);
  for (var offset = 0; offset < cipherBytes.length; offset += 16) {
    cipher.processBlock(cipherBytes, offset, out, offset);
  }
  final pad = out.last;
  if (pad < 1 || pad > 16 || pad > out.length) {
    throw const FormatException('Invalid PKCS#7 padding.');
  }
  for (var i = out.length - pad; i < out.length; i++) {
    if (out[i] != pad) throw const FormatException('Invalid PKCS#7 padding.');
  }
  return Uint8List.fromList(out.sublist(0, out.length - pad));
}

/// Standard CFB-128 (without resync, per RFC 4880 §5.13 SEIPD) over AES-256.
Uint8List _aes256CfbOpenPgpEncrypt(Uint8List plain, Uint8List key) {
  final aes = AESEngine()..init(true, KeyParameter(key));
  final fr = Uint8List(16); // all-zero IV per RFC 4880 §13.9
  final fre = Uint8List(16);
  final out = Uint8List(plain.length);
  for (var pos = 0; pos < plain.length; pos += 16) {
    aes.processBlock(fr, 0, fre, 0);
    final chunk = (plain.length - pos).clamp(0, 16);
    for (var i = 0; i < chunk; i++) {
      final c = plain[pos + i] ^ fre[i];
      out[pos + i] = c;
      fr[i] = c;
    }
  }
  return out;
}

Uint8List _aes256CfbOpenPgpDecrypt(Uint8List cipher, Uint8List key) {
  final aes = AESEngine()..init(true, KeyParameter(key));
  final fr = Uint8List(16);
  final fre = Uint8List(16);
  final out = Uint8List(cipher.length);
  for (var pos = 0; pos < cipher.length; pos += 16) {
    aes.processBlock(fr, 0, fre, 0);
    final chunk = (cipher.length - pos).clamp(0, 16);
    for (var i = 0; i < chunk; i++) {
      final c = cipher[pos + i];
      out[pos + i] = c ^ fre[i];
      fr[i] = c;
    }
  }
  return out;
}

ASN1Sequence _algId(List<int> oid, {ASN1Object? params}) => ASN1Sequence()
  ..add(ASN1ObjectIdentifier(oid))
  ..add(params ?? ASN1Null());

ASN1Sequence _buildX509Name({
  required String commonName,
  required String email,
}) {
  final seq = ASN1Sequence();
  if (commonName.isNotEmpty) {
    final atv = ASN1Sequence()
      ..add(ASN1ObjectIdentifier([2, 5, 4, 3])) // CN
      ..add(ASN1UTF8String(commonName));
    seq.add(ASN1Set()..add(atv));
  }
  if (email.isNotEmpty) {
    final atv = ASN1Sequence()
      ..add(ASN1ObjectIdentifier([1, 2, 840, 113549, 1, 9, 1])) // emailAddress
      ..add(ASN1IA5String(email));
    seq.add(ASN1Set()..add(atv));
  }
  return seq;
}

({String? cn, String? email}) _parseX509Name(ASN1Sequence name) {
  String? cn;
  String? email;
  for (final rdn in name.elements) {
    if (rdn is! ASN1Set) continue;
    for (final atv in rdn.elements) {
      if (atv is! ASN1Sequence || atv.elements.length < 2) continue;
      final oidObj = atv.elements[0];
      if (oidObj is! ASN1ObjectIdentifier) continue;
      final oid = oidObj.identifier;
      final valObj = atv.elements[1];
      final val = utf8.decode(valObj.valueBytes(), allowMalformed: true).trim();
      if (oid == '2.5.4.3') cn ??= val;
      if (oid == '1.2.840.113549.1.9.1') email ??= val;
    }
  }
  return (cn: cn, email: email);
}

DateTime _parseAsn1Time(ASN1Object obj) {
  if (obj is ASN1UtcTime) return obj.dateTimeValue.toUtc();
  if (obj is ASN1GeneralizedTime) return obj.dateTimeValue.toUtc();
  final raw = utf8.decode(obj.valueBytes(), allowMalformed: true);
  return DateTime.tryParse(raw)?.toUtc() ?? DateTime.utc(1970);
}

Uint8List _bitStringContent(ASN1BitString bs) {
  final vb = bs.valueBytes();
  if (vb.isEmpty) return Uint8List(0);
  // First byte of ASN.1 BIT STRING value is number of unused bits.
  return Uint8List.fromList(vb.sublist(1));
}

Uint8List _buildCmsSignedData(
  Uint8List canonicalEntity,
  MailSmimeIdentity identity,
) {
  final sha256Alg = _algId([2, 16, 840, 1, 101, 3, 4, 2, 1]);
  final rsaAlg = _algId([1, 2, 840, 113549, 1, 1, 1]);
  final signature = _rsaSha256Sign(canonicalEntity, identity.privateKey);

  final issuerAndSerial = ASN1Sequence()
    ..add(
      _buildX509Name(
        commonName: identity.certificate.issuerCommonName,
        email: identity.certificate.subjectEmail ?? '',
      ),
    )
    ..add(ASN1Integer(identity.certificate.serialNumber));

  final signerInfo = ASN1Sequence()
    ..add(ASN1Integer(BigInt.one))
    ..add(issuerAndSerial)
    ..add(sha256Alg)
    ..add(rsaAlg)
    ..add(ASN1OctetString(signature));

  final encapContentInfo = ASN1Sequence()
    ..add(ASN1ObjectIdentifier([1, 2, 840, 113549, 1, 7, 1])); // id-data (detached)

  final certsTagged = ASN1Object.preEncoded(0xA0, identity.certificate.der);

  final signedData = ASN1Sequence()
    ..add(ASN1Integer(BigInt.one))
    ..add(ASN1Set()..add(sha256Alg))
    ..add(encapContentInfo)
    ..add(certsTagged)
    ..add(ASN1Set()..add(signerInfo));

  final contentInfo = ASN1Sequence()
    ..add(ASN1ObjectIdentifier([1, 2, 840, 113549, 1, 7, 2])) // id-signedData
    ..add(ASN1Object.preEncoded(0xA0, signedData.encodedBytes));

  return contentInfo.encodedBytes;
}

({MailX509Certificate? certificate, Uint8List signature}) _parseCmsSignedData(
  Uint8List der,
) {
  final contentInfo = ASN1Parser(der).nextObject() as ASN1Sequence;
  final explicitSigned = contentInfo.elements[1];
  final signedData =
      ASN1Parser(explicitSigned.valueBytes()).nextObject() as ASN1Sequence;

  MailX509Certificate? cert;
  Uint8List? sig;
  for (final el in signedData.elements) {
    if (el.tag == 0xA0) {
      final innerCert = ASN1Parser(el.valueBytes()).nextObject();
      cert = parseX509CertificateDer(innerCert.encodedBytes);
    } else if (el is ASN1Set && el.elements.isNotEmpty) {
      final first = el.elements.first;
      if (first is ASN1Sequence &&
          first.elements.length >= 5 &&
          first.elements.last is ASN1OctetString) {
        sig = Uint8List.fromList(
          (first.elements.last as ASN1OctetString).octets,
        );
      }
    }
  }
  if (sig == null) {
    throw const FormatException('Missing SignerInfo signature in CMS SignedData.');
  }
  return (certificate: cert, signature: sig);
}

Uint8List _buildCmsEnvelopedData({
  required MailX509Certificate recipientCert,
  required Uint8List encryptedKey,
  required Uint8List iv,
  required Uint8List ciphertext,
}) {
  final issuerAndSerial = ASN1Sequence()
    ..add(
      _buildX509Name(
        commonName: recipientCert.issuerCommonName,
        email: recipientCert.subjectEmail ?? '',
      ),
    )
    ..add(ASN1Integer(recipientCert.serialNumber));

  final ktri = ASN1Sequence()
    ..add(ASN1Integer(BigInt.zero))
    ..add(issuerAndSerial)
    ..add(_algId([1, 2, 840, 113549, 1, 1, 1])) // rsaEncryption
    ..add(ASN1OctetString(encryptedKey));

  final encContentInfo = ASN1Sequence()
    ..add(ASN1ObjectIdentifier([1, 2, 840, 113549, 1, 7, 1])) // id-data
    ..add(
      _algId(
        [2, 16, 840, 1, 101, 3, 4, 1, 42], // aes256-CBC
        params: ASN1OctetString(iv),
      ),
    )
    ..add(ASN1Object.preEncoded(0x80, ciphertext));

  final envelopedData = ASN1Sequence()
    ..add(ASN1Integer(BigInt.zero))
    ..add(ASN1Set()..add(ktri))
    ..add(encContentInfo);

  final contentInfo = ASN1Sequence()
    ..add(ASN1ObjectIdentifier([1, 2, 840, 113549, 1, 7, 3])) // id-envelopedData
    ..add(ASN1Object.preEncoded(0xA0, envelopedData.encodedBytes));

  return contentInfo.encodedBytes;
}

({Uint8List encryptedKey, Uint8List iv, Uint8List ciphertext})
_parseCmsEnvelopedData(Uint8List der) {
  final contentInfo = ASN1Parser(der).nextObject() as ASN1Sequence;
  final env = ASN1Parser(
    contentInfo.elements[1].valueBytes(),
  ).nextObject() as ASN1Sequence;
  final recipientSet = env.elements[1] as ASN1Set;
  final ktri = recipientSet.elements.first as ASN1Sequence;
  final encryptedKey = Uint8List.fromList(
    (ktri.elements.last as ASN1OctetString).octets,
  );
  final eci = env.elements[2] as ASN1Sequence;
  final algSeq = eci.elements[1] as ASN1Sequence;
  final iv = Uint8List.fromList((algSeq.elements[1] as ASN1OctetString).octets);
  final ciphertext = Uint8List.fromList(eci.elements[2].valueBytes());
  return (encryptedKey: encryptedKey, iv: iv, ciphertext: ciphertext);
}

// ---------------------------------------------------------------------------
// MIME Multipart & PEM / OpenPGP Armor Helpers
// ---------------------------------------------------------------------------

({Uint8List signedEntityBytes, Uint8List signaturePart})?
_extractMultipartSignedParts(Uint8List rawMime) {
  final text = latin1.decode(rawMime);
  final boundaryMatch = RegExp(
    r'boundary\s*=\s*"?([^"\r\n;]+)"?',
    caseSensitive: false,
  ).firstMatch(text);
  if (boundaryMatch == null) return null;
  final boundary = boundaryMatch.group(1)!.trim();
  final delim = '--$boundary';
  final firstIdx = text.indexOf('$delim\r\n');
  final firstLfIdx = firstIdx >= 0 ? firstIdx : text.indexOf('$delim\n');
  if (firstLfIdx < 0) return null;
  final part1Start = text.indexOf('\n', firstLfIdx) + 1;

  final secondCrlf = text.indexOf('\r\n$delim', part1Start);
  final secondLf = secondCrlf >= 0 ? secondCrlf : text.indexOf('\n$delim', part1Start);
  if (secondLf < 0) return null;
  final signedEntityBytes = rawMime.sublist(part1Start, secondLf);

  final part2HeaderStart = text.indexOf('\n', secondLf + 1) + 1;
  final closeIdx = text.indexOf('$delim--', part2HeaderStart);
  if (closeIdx < 0) return null;
  final signaturePart = rawMime.sublist(part2HeaderStart, closeIdx);
  return (
    signedEntityBytes: Uint8List.fromList(signedEntityBytes),
    signaturePart: Uint8List.fromList(signaturePart),
  );
}

Uint8List _decodeMimePartBytes(Uint8List part) {
  final text = latin1.decode(part);
  final crlfSplit = text.indexOf('\r\n\r\n');
  final lfSplit = crlfSplit >= 0 ? crlfSplit : text.indexOf('\n\n');
  final headers = lfSplit >= 0 ? text.substring(0, lfSplit).toLowerCase() : '';
  final bodyStart = crlfSplit >= 0
      ? crlfSplit + 4
      : lfSplit >= 0
      ? lfSplit + 2
      : 0;
  final body = text.substring(bodyStart).trim();
  if (headers.contains('base64')) {
    return Uint8List.fromList(base64.decode(body.replaceAll(RegExp(r'\s+'), '')));
  }
  return Uint8List.fromList(part.sublist(bodyStart));
}

Uint8List _canonicalizeCrlf(Uint8List bytes) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < bytes.length; i++) {
    final b = bytes[i];
    if (b == 0x0A && (i == 0 || bytes[i - 1] != 0x0D)) {
      out.addByte(0x0D);
    }
    out.addByte(b);
  }
  return out.toBytes();
}

String _cleanHeader(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

String _wrapBase64(Uint8List bytes) {
  final b64 = base64.encode(bytes);
  final buf = StringBuffer();
  for (var i = 0; i < b64.length; i += 64) {
    if (i > 0) buf.write('\r\n');
    final end = (i + 64 < b64.length) ? i + 64 : b64.length;
    buf.write(b64.substring(i, end));
  }
  return buf.toString();
}

String _encodePem(String label, Uint8List der) =>
    '-----BEGIN $label-----\r\n${_wrapBase64(der)}\r\n-----END $label-----';

Uint8List _decodePem(String pem, String label) {
  final re = RegExp(
    '-----BEGIN $label-----([\\s\\S]*?)-----END $label-----',
  );
  final m = re.firstMatch(pem);
  if (m == null) {
    throw FormatException('Missing PEM $label block.');
  }
  return Uint8List.fromList(
    base64.decode(m.group(1)!.replaceAll(RegExp(r'\s+'), '')),
  );
}

// RFC 4880 packet & armor primitives

Uint8List _pgpPacket(int tag, Uint8List body) {
  final out = BytesBuilder(copy: false)..addByte(0xC0 | (tag & 0x3F));
  final len = body.length;
  if (len < 192) {
    out.addByte(len);
  } else if (len < 8384) {
    final adj = len - 192;
    out
      ..addByte(((adj >> 8) & 0xFF) + 192)
      ..addByte(adj & 0xFF);
  } else {
    out
      ..addByte(255)
      ..add(_uint32be(len));
  }
  out.add(body);
  return out.toBytes();
}

List<({int tag, Uint8List body})> _parsePgpPackets(Uint8List data) {
  final out = <({int tag, Uint8List body})>[];
  var offset = 0;
  while (offset < data.length) {
    final header = data[offset++];
    if ((header & 0x80) == 0) break;
    final isNew = (header & 0x40) != 0;
    int tag;
    int len;
    if (isNew) {
      tag = header & 0x3F;
      if (offset >= data.length) break;
      final first = data[offset++];
      if (first < 192) {
        len = first;
      } else if (first < 224) {
        if (offset >= data.length) break;
        len = ((first - 192) << 8) + data[offset++] + 192;
      } else if (first == 255) {
        if (offset + 4 > data.length) break;
        len =
            (data[offset] << 24) |
            (data[offset + 1] << 16) |
            (data[offset + 2] << 8) |
            data[offset + 3];
        offset += 4;
      } else {
        break;
      }
    } else {
      tag = (header >> 2) & 0x0F;
      final lenType = header & 0x03;
      if (lenType == 0) {
        len = data[offset++];
      } else if (lenType == 1) {
        len = (data[offset] << 8) | data[offset + 1];
        offset += 2;
      } else if (lenType == 2) {
        len =
            (data[offset] << 24) |
            (data[offset + 1] << 16) |
            (data[offset + 2] << 8) |
            data[offset + 3];
        offset += 4;
      } else {
        len = data.length - offset;
      }
    }
    if (offset + len > data.length) break;
    out.add((tag: tag, body: Uint8List.fromList(data.sublist(offset, offset + len))));
    offset += len;
  }
  return out;
}

String? _extractPgpIssuerKeyId(Uint8List subpackets) {
  var pos = 0;
  while (pos < subpackets.length) {
    final first = subpackets[pos++];
    int len;
    if (first < 192) {
      len = first;
    } else if (first < 255 && pos < subpackets.length) {
      len = ((first - 192) << 8) + subpackets[pos++] + 192;
    } else {
      break;
    }
    if (len < 1 || pos + len > subpackets.length) break;
    final type = subpackets[pos] & 0x7F;
    if (type == 16 && len == 9) {
      final idBytes = subpackets.sublist(pos + 1, pos + 9);
      return [
        for (final b in idBytes) b.toRadixString(16).padLeft(2, '0'),
      ].join().toUpperCase();
    }
    pos += len;
  }
  return null;
}

int _crc24(Uint8List data) {
  var crc = 0xB704CE;
  for (final b in data) {
    crc ^= (b & 0xFF) << 16;
    for (var i = 0; i < 8; i++) {
      crc <<= 1;
      if ((crc & 0x1000000) != 0) crc ^= 0x1864CFB;
    }
  }
  return crc & 0xFFFFFF;
}

String _armorPgp(String label, Uint8List bytes) {
  final crc = _crc24(bytes);
  final crcBytes = Uint8List.fromList([
    (crc >> 16) & 0xFF,
    (crc >> 8) & 0xFF,
    crc & 0xFF,
  ]);
  return '-----BEGIN $label-----\r\n\r\n'
      '${_wrapBase64(bytes)}\r\n'
      '=${base64.encode(crcBytes)}\r\n'
      '-----END $label-----';
}

Uint8List _dearmorPgp(String armored) {
  final m = RegExp(
    r'-----BEGIN PGP [A-Z ]+-----\r?\n([\s\S]*?)-----END PGP [A-Z ]+-----',
  ).firstMatch(armored);
  if (m == null) {
    throw const FormatException('Missing OpenPGP ASCII armor block.');
  }
  final lines = m.group(1)!.replaceAll('\r\n', '\n').split('\n');
  final bodyBuf = StringBuffer();
  var inBody = false;
  for (final line in lines) {
    final trimmed = line.trim();
    if (!inBody) {
      if (trimmed.isEmpty) {
        inBody = true;
      }
      continue;
    }
    if (trimmed.startsWith('=')) break; // CRC24 line
    bodyBuf.write(trimmed);
  }
  return Uint8List.fromList(base64.decode(bodyBuf.toString()));
}

Uint8List _encodeMpi(BigInt value) {
  final bytes = _bigIntToBytes(value);
  final bitLength = value.bitLength;
  final out = Uint8List(2 + bytes.length)
    ..[0] = (bitLength >> 8) & 0xFF
    ..[1] = bitLength & 0xFF
    ..setRange(2, 2 + bytes.length, bytes);
  return out;
}

({BigInt value, int nextOffset}) _decodeMpi(Uint8List data, int offset) {
  if (offset + 2 > data.length) {
    throw const FormatException('Truncated OpenPGP MPI.');
  }
  final bitLen = (data[offset] << 8) | data[offset + 1];
  final byteLen = (bitLen + 7) ~/ 8;
  final end = offset + 2 + byteLen;
  if (end > data.length) {
    throw const FormatException('Truncated OpenPGP MPI body.');
  }
  return (value: _bytesToBigInt(data.sublist(offset + 2, end)), nextOffset: end);
}

Uint8List _uint32be(int v) => Uint8List.fromList([
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
]);

BigInt _bytesToBigInt(Uint8List bytes) {
  var result = BigInt.zero;
  for (final b in bytes) {
    result = (result << 8) | BigInt.from(b & 0xFF);
  }
  return result;
}

Uint8List _bigIntToBytes(BigInt value) {
  if (value == BigInt.zero) return Uint8List.fromList([0]);
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return _hexToBytes(hex);
}

Uint8List _hexToBytes(String hex) {
  final clean = hex.trim();
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
