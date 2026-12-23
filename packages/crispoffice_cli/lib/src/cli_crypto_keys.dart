part of 'cli.dart';

const _cryptoKeyringStoreKey = 'crispoffice.mail.crypto.keyring.v1';

final class _StoredCryptoKeyring {
  _StoredCryptoKeyring({
    List<Map<String, Object?>> smimeIdentities = const [],
    List<Map<String, Object?>> trustedCerts = const [],
    List<Map<String, Object?>> pgpIdentities = const [],
    List<Map<String, Object?>> pgpPublicKeys = const [],
  }) : smimeIdentities = List.of(smimeIdentities),
       trustedCerts = List.of(trustedCerts),
       pgpIdentities = List.of(pgpIdentities),
       pgpPublicKeys = List.of(pgpPublicKeys);

  final List<Map<String, Object?>> smimeIdentities;
  final List<Map<String, Object?>> trustedCerts;
  final List<Map<String, Object?>> pgpIdentities;
  final List<Map<String, Object?>> pgpPublicKeys;

  static Future<_StoredCryptoKeyring> load(SecretStore store) async {
    final raw = await store.read(_cryptoKeyringStoreKey);
    if (raw == null || raw.trim().isEmpty) return _StoredCryptoKeyring();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) return _StoredCryptoKeyring();
    List<Map<String, Object?>> listOf(String k) {
      final v = decoded[k];
      if (v is! List) return [];
      return [
        for (final item in v)
          if (item is Map) Map<String, Object?>.from(item),
      ];
    }

    return _StoredCryptoKeyring(
      smimeIdentities: listOf('smimeIdentities'),
      trustedCerts: listOf('trustedCerts'),
      pgpIdentities: listOf('pgpIdentities'),
      pgpPublicKeys: listOf('pgpPublicKeys'),
    );
  }

  Future<void> save(SecretStore store) => store.update({
    _cryptoKeyringStoreKey: jsonEncode({
      'version': 1,
      'smimeIdentities': smimeIdentities,
      'trustedCerts': trustedCerts,
      'pgpIdentities': pgpIdentities,
      'pgpPublicKeys': pgpPublicKeys,
    }),
  });

  MailCryptoKeyring toCryptoKeyring() {
    final certs = <MailX509Certificate>[];
    final smimeIds = <MailSmimeIdentity>[];
    for (final row in trustedCerts) {
      final pem = row['certPem'] as String?;
      if (pem != null) {
        try {
          certs.add(parseX509CertificatePem(pem));
        } on Object {/* skip invalid */}
      }
    }
    for (final row in smimeIdentities) {
      final certPem = row['certPem'] as String?;
      final keyPem = row['privateKeyPem'] as String?;
      if (certPem != null && keyPem != null) {
        try {
          final cert = parseX509CertificatePem(certPem);
          final key = parseRsaPrivateKeyPem(keyPem);
          smimeIds.add(MailSmimeIdentity(certificate: cert, privateKey: key));
          certs.add(cert);
        } on Object {/* skip invalid */}
      }
    }
    final pgpPubs = <MailPgpPublicKey>[];
    final pgpIds = <MailPgpKeyPair>[];
    for (final row in pgpPublicKeys) {
      final armor = row['publicArmor'] as String?;
      if (armor != null) {
        try {
          pgpPubs.add(parseOpenPgpPublicKeyArmor(armor));
        } on Object {/* skip invalid */}
      }
    }
    for (final row in pgpIdentities) {
      final armor = row['publicArmor'] as String?;
      final keyPem = row['privateKeyPem'] as String?;
      if (armor != null && keyPem != null) {
        try {
          final pub = parseOpenPgpPublicKeyArmor(armor);
          final key = parseRsaPrivateKeyPem(keyPem);
          pgpIds.add(MailPgpKeyPair(publicKey: pub, privateKey: key));
          pgpPubs.add(pub);
        } on Object {/* skip invalid */}
      }
    }
    return MailCryptoKeyring(
      trustedCertificates: certs,
      smimeIdentities: smimeIds,
      pgpPublicKeys: pgpPubs,
      pgpIdentities: pgpIds,
    );
  }
}

final class _MailKeysList extends _Command {
  _MailKeysList(super.context);
  @override
  final name = 'list';
  @override
  final description = 'List stored S/MIME certificates and OpenPGP keys.';

  @override
  Future<void> run() async {
    final store = await context.store;
    final ring = await _StoredCryptoKeyring.load(store);
    final summary = {
      'smimeIdentities': [
        for (final r in ring.smimeIdentities)
          {
            'id': r['id'],
            'email': r['email'],
            'name': r['name'],
            'fingerprint': r['fingerprint'],
          },
      ],
      'trustedCerts': [
        for (final r in ring.trustedCerts)
          {
            'id': r['id'],
            'email': r['email'],
            'name': r['name'],
            'fingerprint': r['fingerprint'],
          },
      ],
      'pgpIdentities': [
        for (final r in ring.pgpIdentities)
          {
            'id': r['id'],
            'userId': r['userId'],
            'keyId': r['keyId'],
            'fingerprint': r['fingerprint'],
          },
      ],
      'pgpPublicKeys': [
        for (final r in ring.pgpPublicKeys)
          {
            'id': r['id'],
            'userId': r['userId'],
            'keyId': r['keyId'],
            'fingerprint': r['fingerprint'],
          },
      ],
    };
    if (asJson) return context.json(summary);
    for (final r in ring.smimeIdentities) {
      context.out.writeln('smime-id   ${r['id']}  ${r['email']}');
    }
    for (final r in ring.trustedCerts) {
      context.out.writeln('smime-cert ${r['id']}  ${r['email']}');
    }
    for (final r in ring.pgpIdentities) {
      context.out.writeln('pgp-id     ${r['id']}  ${r['userId']}  [${r['keyId']}]');
    }
    for (final r in ring.pgpPublicKeys) {
      context.out.writeln('pgp-pub    ${r['id']}  ${r['userId']}  [${r['keyId']}]');
    }
  }
}

final class _MailKeysGenerate extends _Command {
  _MailKeysGenerate(super.context) {
    argParser
      ..addOption(
        'type',
        mandatory: true,
        allowed: const ['smime', 'pgp'],
        help: 'Key type: smime or pgp.',
      )
      ..addOption('email', mandatory: true, help: 'Identity email address.')
      ..addOption('name', defaultsTo: '', help: 'Display / Common Name.')
      ..addOption('bits', defaultsTo: '2048', help: 'RSA key size (1024-4096).');
  }
  @override
  final name = 'generate';
  @override
  final description = 'Generate a local S/MIME or OpenPGP RSA identity.';

  @override
  Future<void> run() async {
    final type = option('type')!;
    final email = option('email')!.trim();
    final displayName = option('name')!.trim().isEmpty
        ? email
        : option('name')!.trim();
    final bits = int.tryParse(option('bits') ?? '2048');
    if (bits == null || bits < 1024 || bits > 4096) {
      usageException('--bits must be between 1024 and 4096.');
    }
    final pair = generateMailRsaKeyPair(bitLength: bits);
    final store = await context.store;
    final ring = await _StoredCryptoKeyring.load(store);
    if (type == 'smime') {
      final cert = buildSelfSignedX509Certificate(
        publicKey: pair.publicKey,
        privateKey: pair.privateKey,
        commonName: displayName,
        email: email,
      );
      final id = 'smime-${cert.sha256Fingerprint.substring(0, 12).toLowerCase()}';
      ring.smimeIdentities.add({
        'id': id,
        'email': email,
        'name': displayName,
        'fingerprint': cert.sha256Fingerprint,
        'certPem': cert.toPem(),
        'privateKeyPem': encodeRsaPrivateKeyPem(pair.privateKey),
      });
      await ring.save(store);
      if (asJson) {
        return context.json({
          'id': id,
          'type': 'smime',
          'email': email,
          'fingerprint': cert.sha256Fingerprint,
        });
      }
      context.out.writeln('Generated S/MIME identity $id ($email).');
      return;
    }
    final userId = '$displayName <$email>';
    final pgp = createOpenPgpKeyPair(rsaPair: pair, userId: userId);
    final id = 'pgp-${pgp.publicKey.keyIdHex.toLowerCase()}';
    ring.pgpIdentities.add({
      'id': id,
      'userId': userId,
      'keyId': pgp.publicKey.keyIdHex,
      'fingerprint': pgp.publicKey.fingerprintHex,
      'publicArmor': pgp.publicKey.toArmoredPublicKey(),
      'privateKeyPem': encodeRsaPrivateKeyPem(pair.privateKey),
    });
    await ring.save(store);
    if (asJson) {
      return context.json({
        'id': id,
        'type': 'pgp',
        'userId': userId,
        'keyId': pgp.publicKey.keyIdHex,
        'fingerprint': pgp.publicKey.fingerprintHex,
      });
    }
    context.out.writeln('Generated OpenPGP identity $id (${pgp.publicKey.keyIdHex}).');
  }
}

final class _MailKeysImport extends _Command {
  _MailKeysImport(super.context) {
    argParser.addOption(
      'type',
      mandatory: true,
      allowed: const ['smime', 'pgp'],
      help: 'Import type: smime (PEM cert) or pgp (armored public key).',
    );
  }
  @override
  final name = 'import';
  @override
  final description = 'Import a trusted S/MIME PEM certificate or OpenPGP public key.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one file path to import.');
    final content = await File(rest.single).readAsString();
    final store = await context.store;
    final ring = await _StoredCryptoKeyring.load(store);
    if (option('type') == 'smime') {
      final cert = parseX509CertificatePem(content);
      final id = 'cert-${cert.sha256Fingerprint.substring(0, 12).toLowerCase()}';
      ring.trustedCerts.add({
        'id': id,
        'email': cert.subjectEmail ?? '',
        'name': cert.subjectCommonName,
        'fingerprint': cert.sha256Fingerprint,
        'certPem': cert.toPem(),
      });
      await ring.save(store);
      if (asJson) {
        return context.json({'id': id, 'fingerprint': cert.sha256Fingerprint});
      }
      context.out.writeln('Imported S/MIME certificate $id.');
      return;
    }
    final pub = parseOpenPgpPublicKeyArmor(content);
    final id = 'pgppub-${pub.keyIdHex.toLowerCase()}';
    ring.pgpPublicKeys.add({
      'id': id,
      'userId': pub.userId,
      'keyId': pub.keyIdHex,
      'fingerprint': pub.fingerprintHex,
      'publicArmor': pub.toArmoredPublicKey(),
    });
    await ring.save(store);
    if (asJson) {
      return context.json({'id': id, 'keyId': pub.keyIdHex});
    }
    context.out.writeln('Imported OpenPGP public key $id (${pub.keyIdHex}).');
  }
}

final class _MailKeysDelete extends _Command {
  _MailKeysDelete(super.context);
  @override
  final name = 'delete';
  @override
  final description = 'Delete a stored key or certificate by ID.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one key ID to delete.');
    final id = rest.single;
    final store = await context.store;
    final ring = await _StoredCryptoKeyring.load(store);
    final before =
        ring.smimeIdentities.length +
        ring.trustedCerts.length +
        ring.pgpIdentities.length +
        ring.pgpPublicKeys.length;
    ring.smimeIdentities.removeWhere((r) => r['id'] == id);
    ring.trustedCerts.removeWhere((r) => r['id'] == id);
    ring.pgpIdentities.removeWhere((r) => r['id'] == id);
    ring.pgpPublicKeys.removeWhere((r) => r['id'] == id);
    final after =
        ring.smimeIdentities.length +
        ring.trustedCerts.length +
        ring.pgpIdentities.length +
        ring.pgpPublicKeys.length;
    if (before == after) throw CliException('No key found with ID "$id".');
    await ring.save(store);
    if (asJson) return context.json({'deleted': id});
    context.out.writeln('Deleted key $id.');
  }
}
