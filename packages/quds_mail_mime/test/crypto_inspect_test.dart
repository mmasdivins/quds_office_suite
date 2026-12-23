import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:test/test.dart';

Uint8List _eml(String raw) => Uint8List.fromList(utf8.encode(raw));

void main() {
  const codec = QudsMimeCodec();

  test('classifies S/MIME multipart/signed without fabricating verification', () {
    final result = codec.parse(
      _eml(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: Signed\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: multipart/signed; protocol="application/pkcs7-signature"; micalg="sha-256"; boundary="sig1"\r\n'
        '\r\n'
        '--sig1\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        'Hello signed world.\r\n'
        '--sig1\r\n'
        'Content-Type: application/pkcs7-signature; name="smime.p7s"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        '\r\n'
        'MIIB\r\n'
        '--sig1--\r\n',
      ),
    );
    expect(result.message, isNotNull);
    final crypto = result.message!.cryptoStatus;
    expect(crypto.kind, MailCryptoKind.smimeSigned);
    expect(crypto.isSigned, isTrue);
    expect(crypto.isEncrypted, isFalse);
    expect(crypto.verified, isFalse);
    expect(crypto.micalg, 'sha-256');
  });

  test('classifies S/MIME application/pkcs7-mime encrypted vs signed-data', () {
    final enc = codec.parse(
      _eml(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: Encrypted\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name="smime.p7m"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        '\r\n'
        'MIIB\r\n',
      ),
    );
    expect(enc.message!.cryptoStatus.kind, MailCryptoKind.smimeEncrypted);
    expect(enc.message!.cryptoStatus.isEncrypted, isTrue);
    expect(enc.message!.cryptoStatus.verified, isFalse);

    final opaqueSigned = codec.parse(
      _eml(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: Opaque Signed\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: application/pkcs7-mime; smime-type=signed-data; name="smime.p7m"\r\n'
        'Content-Transfer-Encoding: base64\r\n'
        '\r\n'
        'MIIB\r\n',
      ),
    );
    expect(opaqueSigned.message!.cryptoStatus.kind, MailCryptoKind.smimeSigned);
    expect(opaqueSigned.message!.cryptoStatus.verified, isFalse);
  });

  test('classifies PGP/MIME signed and encrypted envelopes', () {
    final signed = codec.parse(
      _eml(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: PGP Signed\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: multipart/signed; protocol="application/pgp-signature"; micalg="pgp-sha256"; boundary="pgp1"\r\n'
        '\r\n'
        '--pgp1\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        'PGP signed text.\r\n'
        '--pgp1\r\n'
        'Content-Type: application/pgp-signature; name="signature.asc"\r\n'
        '\r\n'
        '-----BEGIN PGP SIGNATURE-----\r\n'
        'AAAA\r\n'
        '-----END PGP SIGNATURE-----\r\n'
        '--pgp1--\r\n',
      ),
    );
    expect(signed.message!.cryptoStatus.kind, MailCryptoKind.pgpMimeSigned);
    expect(signed.message!.cryptoStatus.verified, isFalse);

    final encrypted = codec.parse(
      _eml(
        'From: alice@example.test\r\n'
        'To: bob@example.test\r\n'
        'Subject: PGP Encrypted\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: multipart/encrypted; protocol="application/pgp-encrypted"; boundary="pgp2"\r\n'
        '\r\n'
        '--pgp2\r\n'
        'Content-Type: application/pgp-encrypted\r\n'
        '\r\n'
        'Version: 1\r\n'
        '--pgp2\r\n'
        'Content-Type: application/octet-stream; name="encrypted.asc"\r\n'
        '\r\n'
        '-----BEGIN PGP MESSAGE-----\r\n'
        'BBBB\r\n'
        '-----END PGP MESSAGE-----\r\n'
        '--pgp2--\r\n',
      ),
    );
    expect(
      encrypted.message!.cryptoStatus.kind,
      MailCryptoKind.pgpMimeEncrypted,
    );
    expect(encrypted.message!.cryptoStatus.verified, isFalse);
  });

  test(
    'classifies inline OpenPGP blocks and ignores malformed/plain messages',
    () {
      final inlineSigned = codec.parse(
        _eml(
          'From: alice@example.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: Inline Signed\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          '\r\n'
          '-----BEGIN PGP SIGNED MESSAGE-----\r\n'
          'Hash: SHA256\r\n'
          '\r\n'
          'Hello\r\n'
          '-----BEGIN PGP SIGNATURE-----\r\n'
          'CCCC\r\n'
          '-----END PGP SIGNATURE-----\r\n',
        ),
      );
      expect(
        inlineSigned.message!.cryptoStatus.kind,
        MailCryptoKind.pgpInlineSigned,
      );
      expect(inlineSigned.message!.cryptoStatus.verified, isFalse);

      final inlineEncrypted = codec.parse(
        _eml(
          'From: alice@example.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: Inline Encrypted\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          '\r\n'
          '-----BEGIN PGP MESSAGE-----\r\n'
          'DDDD\r\n'
          '-----END PGP MESSAGE-----\r\n',
        ),
      );
      expect(
        inlineEncrypted.message!.cryptoStatus.kind,
        MailCryptoKind.pgpInlineEncrypted,
      );

      final truncated = codec.parse(
        _eml(
          'From: alice@example.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: Truncated\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          '\r\n'
          '-----BEGIN PGP MESSAGE-----\r\n'
          'missing end block\r\n',
        ),
      );
      expect(truncated.message!.cryptoStatus.kind, MailCryptoKind.none);
    },
  );

  test(
    'extracts ASN.1 DER CMS signer email/algorithm and RFC 4880 OpenPGP key ID/algorithm',
    () {
      final emailBytes = utf8.encode('signer@corp.test');
      final atv = <int>[
        0x30,
        2 + 9 + 2 + emailBytes.length,
        0x06,
        0x09,
        0x2a,
        0x86,
        0x48,
        0x86,
        0xf7,
        0x0d,
        0x01,
        0x09,
        0x01,
        0x16,
        emailBytes.length,
        ...emailBytes,
      ];
      final sha256Oid = <int>[
        0x06,
        0x09,
        0x60,
        0x86,
        0x48,
        0x01,
        0x65,
        0x03,
        0x04,
        0x02,
        0x01,
      ];
      final der = <int>[
        0x30,
        sha256Oid.length + atv.length,
        ...sha256Oid,
        ...atv,
      ];
      final smime = codec.parse(
        _eml(
          'From: signer@corp.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: CMS Metadata\r\n'
          'MIME-Version: 1.0\r\n'
          'Content-Type: multipart/signed; protocol="application/pkcs7-signature"; boundary="c1"\r\n'
          '\r\n'
          '--c1\r\n'
          'Content-Type: text/plain\r\n'
          '\r\n'
          'Body\r\n'
          '--c1\r\n'
          'Content-Type: application/pkcs7-signature; name="smime.p7s"\r\n'
          'Content-Transfer-Encoding: base64\r\n'
          '\r\n'
          '${base64Encode(der)}\r\n'
          '--c1--\r\n',
        ),
      );
      final sCrypto = smime.message!.cryptoStatus;
      expect(sCrypto.kind, MailCryptoKind.smimeSigned);
      expect(sCrypto.verified, isFalse);
      expect(sCrypto.signerIdentity, 'signer@corp.test');
      expect(sCrypto.algorithm, 'SHA-256');

      final pgpBody = <int>[
        4,
        0,
        22,
        8,
        0,
        10,
        9,
        16,
        0xDE,
        0xAD,
        0xBE,
        0xEF,
        0x01,
        0x23,
        0x45,
        0x67,
        0,
        0,
      ];
      final pgpPacket = <int>[0xC2, pgpBody.length, ...pgpBody];
      final pgp = codec.parse(
        _eml(
          'From: alice@example.test\r\n'
          'To: bob@example.test\r\n'
          'Subject: PGP Metadata\r\n'
          'MIME-Version: 1.0\r\n'
          'Content-Type: multipart/signed; protocol="application/pgp-signature"; boundary="p1"\r\n'
          '\r\n'
          '--p1\r\n'
          'Content-Type: text/plain\r\n'
          '\r\n'
          'Signed body\r\n'
          '--p1\r\n'
          'Content-Type: application/pgp-signature; name="signature.asc"\r\n'
          '\r\n'
          '-----BEGIN PGP SIGNATURE-----\r\n'
          '\r\n'
          '${base64Encode(pgpPacket)}\r\n'
          '-----END PGP SIGNATURE-----\r\n'
          '--p1--\r\n',
        ),
      );
      final pCrypto = pgp.message!.cryptoStatus;
      expect(pCrypto.kind, MailCryptoKind.pgpMimeSigned);
      expect(pCrypto.verified, isFalse);
      expect(pCrypto.keyId, 'DEADBEEF01234567');
      expect(pCrypto.algorithm, 'EdDSA/SHA-256');
    },
  );
}
