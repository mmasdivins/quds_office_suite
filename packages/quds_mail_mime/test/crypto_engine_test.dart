import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:test/test.dart';

void main() {
  // Use 1024-bit RSA in unit tests for sub-second execution; production defaults
  // to 2048-bit RSA.
  late final aliceRsa = generateMailRsaKeyPair(bitLength: 1024);
  late final bobRsa = generateMailRsaKeyPair(bitLength: 1024);

  late final aliceCert = buildSelfSignedX509Certificate(
    publicKey: aliceRsa.publicKey,
    privateKey: aliceRsa.privateKey,
    commonName: 'Alice Example',
    email: 'alice@example.com',
  );
  late final bobCert = buildSelfSignedX509Certificate(
    publicKey: bobRsa.publicKey,
    privateKey: bobRsa.privateKey,
    commonName: 'Bob Example',
    email: 'bob@example.com',
  );

  late final alicePgp = createOpenPgpKeyPair(
    rsaPair: aliceRsa,
    userId: 'Alice Example <alice@example.com>',
  );
  late final bobPgp = createOpenPgpKeyPair(
    rsaPair: bobRsa,
    userId: 'Bob Example <bob@example.com>',
  );

  test('X.509 certificate and RSA private key PEM round-trip', () {
    final pemCert = aliceCert.toPem();
    final reparsedCert = parseX509CertificatePem(pemCert);
    expect(reparsedCert.subjectCommonName, 'Alice Example');
    expect(reparsedCert.subjectEmail, 'alice@example.com');
    expect(reparsedCert.sha256Fingerprint, aliceCert.sha256Fingerprint);
    expect(
      verifyX509Certificate(reparsedCert, trustedAnchors: [aliceCert]),
      isTrue,
    );
    expect(
      verifyX509Certificate(reparsedCert, trustedAnchors: [bobCert]),
      isFalse,
    );

    final pemKey = encodeRsaPrivateKeyPem(aliceRsa.privateKey);
    final reparsedKey = parseRsaPrivateKeyPem(pemKey);
    expect(reparsedKey.modulus, aliceRsa.privateKey.modulus);
    expect(reparsedKey.privateExponent, aliceRsa.privateKey.privateExponent);
  });

  test('S/MIME sign -> verify succeeds, rejects tampered body and untrusted cert', () {
    final entity = Uint8List.fromList(
      utf8.encode(
        'Content-Type: text/plain; charset=UTF-8\r\n\r\nConfidential board approval.',
      ),
    );
    final signedMime = signSmimeMime(
      entity,
      identity: MailSmimeIdentity(
        certificate: aliceCert,
        privateKey: aliceRsa.privateKey,
      ),
      from: 'alice@example.com',
      to: 'bob@example.com',
      subject: 'Board Approval',
    );

    // 1. Trusted keyring verifies cleanly
    final trustedRing = MailCryptoKeyring(trustedCertificates: [aliceCert]);
    final ok = verifyAndDecryptMailMime(signedMime, trustedRing);
    expect(ok.status.kind, MailCryptoKind.smimeSigned);
    expect(ok.status.verified, isTrue);
    expect(ok.status.signerIdentity, 'alice@example.com');

    // 2. Empty/untrusted keyring MUST NOT mark verified
    final untrusted = verifySmimeMime(
      signedMime,
      keyring: MailCryptoKeyring(),
    );
    expect(untrusted.verified, isFalse);

    // 3. Single-byte body tampering fails cryptographic verification
    final tamperedText = latin1
        .decode(signedMime)
        .replaceFirst('Confidential board approval.', 'Confidential board REJECTED.');
    final tampered = verifySmimeMime(
      Uint8List.fromList(latin1.encode(tamperedText)),
      keyring: trustedRing,
    );
    expect(tampered.verified, isFalse);
  });

  test('S/MIME encrypt -> decrypt round-trip and wrong-key rejection', () {
    final plain = Uint8List.fromList(
      utf8.encode(
        'Content-Type: text/plain; charset=UTF-8\r\n\r\nTop secret merger memo.',
      ),
    );
    final encrypted = encryptSmimeMime(
      plain,
      recipientCert: bobCert,
      from: 'alice@example.com',
      to: 'bob@example.com',
      subject: 'Secret',
    );
    expect(latin1.decode(encrypted), isNot(contains('Top secret merger memo')));

    // Wrong key (Alice) cannot decrypt
    final wrongRing = MailCryptoKeyring(
      smimeIdentities: [
        MailSmimeIdentity(
          certificate: aliceCert,
          privateKey: aliceRsa.privateKey,
        ),
      ],
    );
    expect(decryptSmimeMime(encrypted, keyring: wrongRing), isNull);

    // Recipient key (Bob) decrypts exact bytes
    final bobRing = MailCryptoKeyring(
      smimeIdentities: [
        MailSmimeIdentity(
          certificate: bobCert,
          privateKey: bobRsa.privateKey,
        ),
      ],
    );
    final result = verifyAndDecryptMailMime(encrypted, bobRing);
    expect(result.status.kind, MailCryptoKind.smimeEncrypted);
    expect(result.status.verified, isTrue);
    expect(utf8.decode(result.decryptedMime!), contains('Top secret merger memo.'));
  });

  test('OpenPGP armored public key round-trip, sign -> verify, tamper & unknown key rejection', () {
    final armoredPub = alicePgp.publicKey.toArmoredPublicKey();
    final reparsedPub = parseOpenPgpPublicKeyArmor(armoredPub);
    expect(reparsedPub.fingerprintHex, alicePgp.publicKey.fingerprintHex);
    expect(reparsedPub.keyIdHex, alicePgp.publicKey.keyIdHex);
    expect(reparsedPub.userId, 'Alice Example <alice@example.com>');

    final entity = Uint8List.fromList(
      utf8.encode(
        'Content-Type: text/plain; charset=UTF-8\r\n\r\nSigned OpenPGP payload.',
      ),
    );
    final signed = signOpenPgpMime(
      entity,
      identity: alicePgp,
      from: 'alice@example.com',
      to: 'bob@example.com',
      subject: 'PGP Signed',
    );

    final trustedRing = MailCryptoKeyring(pgpPublicKeys: [reparsedPub]);
    final ok = verifyAndDecryptMailMime(signed, trustedRing);
    expect(ok.status.kind, MailCryptoKind.pgpMimeSigned);
    expect(ok.status.verified, isTrue);
    expect(ok.status.keyId, alicePgp.publicKey.keyIdHex);

    // Unknown keyring fails verification
    final unknown = verifyOpenPgpMime(signed, keyring: MailCryptoKeyring());
    expect(unknown.verified, isFalse);

    // Tampered body fails verification
    final tamperedText = latin1
        .decode(signed)
        .replaceFirst('Signed OpenPGP payload.', 'Signed OpenPGP TAMPERED.');
    final tampered = verifyOpenPgpMime(
      Uint8List.fromList(latin1.encode(tamperedText)),
      keyring: trustedRing,
    );
    expect(tampered.verified, isFalse);
  });

  test('OpenPGP sign + encrypt -> decrypt + verify round-trip with MDC check', () {
    final entity = Uint8List.fromList(
      utf8.encode(
        'Content-Type: text/plain; charset=UTF-8\r\n\r\nSigned and encrypted secret.',
      ),
    );
    final signed = signOpenPgpMime(entity, identity: alicePgp);
    final encrypted = encryptOpenPgpMime(
      signed,
      recipientKey: bobPgp.publicKey,
      from: 'alice@example.com',
      to: 'bob@example.com',
      subject: 'PGP Sign+Encrypt',
    );
    expect(
      latin1.decode(encrypted),
      isNot(contains('Signed and encrypted secret')),
    );

    // Wrong recipient key fails
    final wrongRing = MailCryptoKeyring(pgpIdentities: [alicePgp]);
    expect(decryptOpenPgpMime(encrypted, keyring: wrongRing), isNull);

    // Bob decrypts AND verifies Alice's nested signature in one call
    final bobRing = MailCryptoKeyring(
      pgpIdentities: [bobPgp],
      pgpPublicKeys: [alicePgp.publicKey],
    );
    final res = verifyAndDecryptMailMime(encrypted, bobRing);
    expect(res.decryptedMime, isNotNull);
    expect(res.status.kind, MailCryptoKind.pgpMimeSigned);
    expect(res.status.verified, isTrue);
    expect(
      utf8.decode(res.decryptedMime!),
      contains('Signed and encrypted secret.'),
    );
  });
}
