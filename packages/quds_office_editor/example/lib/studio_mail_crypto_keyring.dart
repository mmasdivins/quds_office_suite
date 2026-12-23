import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import 'credentials/secure_storage_service.dart' show SecureStorage;

/// Shared credential-vault key matching `crispoffice_cli` (`cli_crypto_keys.dart`)
/// so keys created or imported in Studio GUI work seamlessly in the CLI too.
const studioMailCryptoKeyringStorageKey = 'crispoffice.mail.crypto.keyring.v1';

/// Outbound signing or encryption protocol choice in Studio Mail compose.
enum StudioMailCryptoMode { none, smime, pgp }

/// Non-secret metadata entry for displaying a stored key or certificate in UI.
final class StudioMailCryptoEntry {
  const StudioMailCryptoEntry({
    required this.id,
    required this.category,
    required this.label,
    required this.fingerprint,
    this.publicMaterial,
  });

  final String id;

  /// One of `smime-id`, `smime-cert`, `pgp-id`, `pgp-pub`.
  final String category;
  final String label;
  final String fingerprint;
  final String? publicMaterial;
}

/// Manages local S/MIME X.509 certificates/identities and OpenPGP RSA keys
/// persisted in [SecureStorage] (or an in-memory map for tests).
final class StudioMailCryptoKeyringStore {
  StudioMailCryptoKeyringStore({this.storage});

  final SecureStorage? storage;
  String? _memoryJson;

  final List<Map<String, Object?>> _smimeIdentities = [];
  final List<Map<String, Object?>> _trustedCerts = [];
  final List<Map<String, Object?>> _pgpIdentities = [];
  final List<Map<String, Object?>> _pgpPublicKeys = [];

  Future<void> load() async {
    final raw = storage != null
        ? await storage!.read(studioMailCryptoKeyringStorageKey)
        : _memoryJson;
    _smimeIdentities.clear();
    _trustedCerts.clear();
    _pgpIdentities.clear();
    _pgpPublicKeys.clear();
    if (raw == null || raw.trim().isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) return;
    List<Map<String, Object?>> listOf(String k) {
      final v = decoded[k];
      if (v is! List) return const [];
      return [
        for (final item in v)
          if (item is Map) Map<String, Object?>.from(item),
      ];
    }

    _smimeIdentities.addAll(listOf('smimeIdentities'));
    _trustedCerts.addAll(listOf('trustedCerts'));
    _pgpIdentities.addAll(listOf('pgpIdentities'));
    _pgpPublicKeys.addAll(listOf('pgpPublicKeys'));
  }

  Future<void> _save() async {
    final encoded = jsonEncode({
      'version': 1,
      'smimeIdentities': _smimeIdentities,
      'trustedCerts': _trustedCerts,
      'pgpIdentities': _pgpIdentities,
      'pgpPublicKeys': _pgpPublicKeys,
    });
    if (storage != null) {
      await storage!.write(studioMailCryptoKeyringStorageKey, encoded);
    } else {
      _memoryJson = encoded;
    }
  }

  List<StudioMailCryptoEntry> get entries => List.unmodifiable([
    for (final r in _smimeIdentities)
      StudioMailCryptoEntry(
        id: r['id'] as String? ?? '',
        category: 'smime-id',
        label: '${r['name'] ?? ''} <${r['email'] ?? ''}>',
        fingerprint: r['fingerprint'] as String? ?? '',
        publicMaterial: r['certPem'] as String?,
      ),
    for (final r in _trustedCerts)
      StudioMailCryptoEntry(
        id: r['id'] as String? ?? '',
        category: 'smime-cert',
        label: '${r['name'] ?? ''} <${r['email'] ?? ''}>',
        fingerprint: r['fingerprint'] as String? ?? '',
        publicMaterial: r['certPem'] as String?,
      ),
    for (final r in _pgpIdentities)
      StudioMailCryptoEntry(
        id: r['id'] as String? ?? '',
        category: 'pgp-id',
        label: '${r['userId'] ?? ''} [${r['keyId'] ?? ''}]',
        fingerprint: r['fingerprint'] as String? ?? '',
        publicMaterial: r['publicArmor'] as String?,
      ),
    for (final r in _pgpPublicKeys)
      StudioMailCryptoEntry(
        id: r['id'] as String? ?? '',
        category: 'pgp-pub',
        label: '${r['userId'] ?? ''} [${r['keyId'] ?? ''}]',
        fingerprint: r['fingerprint'] as String? ?? '',
        publicMaterial: r['publicArmor'] as String?,
      ),
  ]);

  MailCryptoKeyring toCryptoKeyring() {
    final certs = <MailX509Certificate>[];
    final smimeIds = <MailSmimeIdentity>[];
    for (final row in _trustedCerts) {
      final pem = row['certPem'] as String?;
      if (pem != null) {
        try {
          certs.add(parseX509CertificatePem(pem));
        } on Object {/* skip malformed */}
      }
    }
    for (final row in _smimeIdentities) {
      final certPem = row['certPem'] as String?;
      final keyPem = row['privateKeyPem'] as String?;
      if (certPem != null && keyPem != null) {
        try {
          final cert = parseX509CertificatePem(certPem);
          final key = parseRsaPrivateKeyPem(keyPem);
          smimeIds.add(MailSmimeIdentity(certificate: cert, privateKey: key));
          certs.add(cert);
        } on Object {/* skip malformed */}
      }
    }
    final pgpPubs = <MailPgpPublicKey>[];
    final pgpIds = <MailPgpKeyPair>[];
    for (final row in _pgpPublicKeys) {
      final armor = row['publicArmor'] as String?;
      if (armor != null) {
        try {
          pgpPubs.add(parseOpenPgpPublicKeyArmor(armor));
        } on Object {/* skip malformed */}
      }
    }
    for (final row in _pgpIdentities) {
      final armor = row['publicArmor'] as String?;
      final keyPem = row['privateKeyPem'] as String?;
      if (armor != null && keyPem != null) {
        try {
          final pub = parseOpenPgpPublicKeyArmor(armor);
          final key = parseRsaPrivateKeyPem(keyPem);
          pgpIds.add(MailPgpKeyPair(publicKey: pub, privateKey: key));
          pgpPubs.add(pub);
        } on Object {/* skip malformed */}
      }
    }
    return MailCryptoKeyring(
      trustedCertificates: certs,
      smimeIdentities: smimeIds,
      pgpPublicKeys: pgpPubs,
      pgpIdentities: pgpIds,
    );
  }

  Future<StudioMailCryptoEntry> generateIdentity({
    required StudioMailCryptoMode mode,
    required String email,
    required String displayName,
    int bitLength = 2048,
  }) async {
    if (mode == StudioMailCryptoMode.none) {
      throw ArgumentError('Choose smime or pgp.');
    }
    final cleanEmail = email.trim();
    final cleanName = displayName.trim().isEmpty
        ? cleanEmail
        : displayName.trim();
    final pair = generateMailRsaKeyPair(bitLength: bitLength);
    if (mode == StudioMailCryptoMode.smime) {
      final cert = buildSelfSignedX509Certificate(
        publicKey: pair.publicKey,
        privateKey: pair.privateKey,
        commonName: cleanName,
        email: cleanEmail,
      );
      final id =
          'smime-${cert.sha256Fingerprint.substring(0, 12).toLowerCase()}';
      _smimeIdentities.add({
        'id': id,
        'email': cleanEmail,
        'name': cleanName,
        'fingerprint': cert.sha256Fingerprint,
        'certPem': cert.toPem(),
        'privateKeyPem': encodeRsaPrivateKeyPem(pair.privateKey),
      });
      await _save();
      return StudioMailCryptoEntry(
        id: id,
        category: 'smime-id',
        label: '$cleanName <$cleanEmail>',
        fingerprint: cert.sha256Fingerprint,
        publicMaterial: cert.toPem(),
      );
    }
    final userId = '$cleanName <$cleanEmail>';
    final pgp = createOpenPgpKeyPair(rsaPair: pair, userId: userId);
    final id = 'pgp-${pgp.publicKey.keyIdHex.toLowerCase()}';
    _pgpIdentities.add({
      'id': id,
      'userId': userId,
      'keyId': pgp.publicKey.keyIdHex,
      'fingerprint': pgp.publicKey.fingerprintHex,
      'publicArmor': pgp.publicKey.toArmoredPublicKey(),
      'privateKeyPem': encodeRsaPrivateKeyPem(pair.privateKey),
    });
    await _save();
    return StudioMailCryptoEntry(
      id: id,
      category: 'pgp-id',
      label: '$userId [${pgp.publicKey.keyIdHex}]',
      fingerprint: pgp.publicKey.fingerprintHex,
      publicMaterial: pgp.publicKey.toArmoredPublicKey(),
    );
  }

  Future<StudioMailCryptoEntry> importPublicMaterial(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.contains('BEGIN CERTIFICATE')) {
      final cert = parseX509CertificatePem(trimmed);
      final id =
          'cert-${cert.sha256Fingerprint.substring(0, 12).toLowerCase()}';
      _trustedCerts.add({
        'id': id,
        'email': cert.subjectEmail ?? '',
        'name': cert.subjectCommonName,
        'fingerprint': cert.sha256Fingerprint,
        'certPem': cert.toPem(),
      });
      await _save();
      return StudioMailCryptoEntry(
        id: id,
        category: 'smime-cert',
        label: '${cert.subjectCommonName} <${cert.subjectEmail ?? ''}>',
        fingerprint: cert.sha256Fingerprint,
        publicMaterial: cert.toPem(),
      );
    }
    if (trimmed.contains('BEGIN PGP PUBLIC KEY BLOCK')) {
      final pub = parseOpenPgpPublicKeyArmor(trimmed);
      final id = 'pgppub-${pub.keyIdHex.toLowerCase()}';
      _pgpPublicKeys.add({
        'id': id,
        'userId': pub.userId,
        'keyId': pub.keyIdHex,
        'fingerprint': pub.fingerprintHex,
        'publicArmor': pub.toArmoredPublicKey(),
      });
      await _save();
      return StudioMailCryptoEntry(
        id: id,
        category: 'pgp-pub',
        label: '${pub.userId} [${pub.keyIdHex}]',
        fingerprint: pub.fingerprintHex,
        publicMaterial: pub.toArmoredPublicKey(),
      );
    }
    throw const FormatException(
      'Paste a PEM X.509 CERTIFICATE or an ASCII-armored PGP PUBLIC KEY BLOCK.',
    );
  }

  Future<void> deleteEntry(String id) async {
    _smimeIdentities.removeWhere((r) => r['id'] == id);
    _trustedCerts.removeWhere((r) => r['id'] == id);
    _pgpIdentities.removeWhere((r) => r['id'] == id);
    _pgpPublicKeys.removeWhere((r) => r['id'] == id);
    await _save();
  }
}

/// Applies real S/MIME or OpenPGP signing and/or encryption to an outbound
/// MIME payload using [keyring].
Uint8List applyStudioOutboundCrypto({
  required Uint8List plainMime,
  required MailCryptoKeyring keyring,
  required String sender,
  required List<String> recipients,
  required String subject,
  StudioMailCryptoMode signMode = StudioMailCryptoMode.none,
  StudioMailCryptoMode encryptMode = StudioMailCryptoMode.none,
}) {
  if (signMode == StudioMailCryptoMode.none &&
      encryptMode == StudioMailCryptoMode.none) {
    return plainMime;
  }
  var payload = plainMime;
  final toHeader = recipients.join(', ');
  if (signMode == StudioMailCryptoMode.smime) {
    final id =
        keyring.smimeIdentities
            .where(
              (i) =>
                  i.certificate.identity.toLowerCase() == sender.toLowerCase(),
            )
            .firstOrNull ??
        keyring.smimeIdentities.firstOrNull;
    if (id == null) {
      throw StateError('No S/MIME signing identity configured in keyring.');
    }
    payload = signSmimeMime(
      payload,
      identity: id,
      from: encryptMode == StudioMailCryptoMode.none ? sender : null,
      to: encryptMode == StudioMailCryptoMode.none ? toHeader : null,
      subject: encryptMode == StudioMailCryptoMode.none ? subject : null,
    );
  } else if (signMode == StudioMailCryptoMode.pgp) {
    final id =
        keyring.pgpIdentities
            .where(
              (i) =>
                  i.publicKey.userId.toLowerCase().contains(sender.toLowerCase()),
            )
            .firstOrNull ??
        keyring.pgpIdentities.firstOrNull;
    if (id == null) {
      throw StateError('No OpenPGP signing identity configured in keyring.');
    }
    payload = signOpenPgpMime(
      payload,
      identity: id,
      from: encryptMode == StudioMailCryptoMode.none ? sender : null,
      to: encryptMode == StudioMailCryptoMode.none ? toHeader : null,
      subject: encryptMode == StudioMailCryptoMode.none ? subject : null,
    );
  }
  if (encryptMode == StudioMailCryptoMode.smime) {
    final target = recipients.firstOrNull?.toLowerCase() ?? '';
    final cert = keyring.trustedCertificates
        .where((c) => c.identity.toLowerCase() == target)
        .firstOrNull;
    if (cert == null) {
      throw StateError('No trusted S/MIME certificate found for $target.');
    }
    payload = encryptSmimeMime(
      payload,
      recipientCert: cert,
      from: sender,
      to: toHeader,
      subject: subject,
    );
  } else if (encryptMode == StudioMailCryptoMode.pgp) {
    final target = recipients.firstOrNull?.toLowerCase() ?? '';
    final pub = keyring.pgpPublicKeys
        .where((k) => k.userId.toLowerCase().contains(target))
        .firstOrNull;
    if (pub == null) {
      throw StateError('No trusted OpenPGP public key found for $target.');
    }
    payload = encryptOpenPgpMime(
      payload,
      recipientKey: pub,
      from: sender,
      to: toHeader,
      subject: subject,
    );
  }
  return payload;
}

/// Verifies S/MIME or OpenPGP signatures and decrypts encrypted messages using
/// [keyring], returning an updated [MailMessage] when verification/decryption
/// produced a richer status or decrypted body.
MailMessage verifyOrDecryptStudioMessage(
  MailMessage message,
  MailCryptoKeyring keyring, {
  MailCodec codec = const QudsMimeCodec(),
}) {
  if (keyring.isEmpty || message.raw.bytes.isEmpty) return message;
  final result = verifyAndDecryptMailMime(message.raw.bytes, keyring);
  if (result.status.kind == MailCryptoKind.none) return message;
  var body = message.body;
  var attachments = message.attachments;
  if (result.decryptedMime case final decrypted?) {
    final parsed = codec.parse(decrypted, budget: const MailReadBudget());
    if (parsed.message case final inner?) {
      body = inner.body;
      if (inner.attachments.isNotEmpty) attachments = inner.attachments;
    } else {
      body = MailBody(plainText: utf8.decode(decrypted, allowMalformed: true));
    }
  }
  return MailMessage(
    localId: message.localId,
    remoteIdentity: message.remoteIdentity,
    envelope: message.envelope,
    body: body,
    attachments: attachments,
    cryptoStatus: result.status,
    raw: message.raw,
  );
}

/// Opens the Studio Mail S/MIME & OpenPGP Keyring Manager dialog.
Future<void> showStudioMailKeyringDialog(
  BuildContext context, {
  required StudioMailCryptoKeyringStore store,
  String initialEmail = '',
  int generateBitLength = 2048,
}) => showDialog<void>(
  context: context,
  builder: (_) => _StudioMailKeyringDialog(
    store: store,
    initialEmail: initialEmail,
    generateBitLength: generateBitLength,
  ),
);

class _StudioMailKeyringDialog extends StatefulWidget {
  const _StudioMailKeyringDialog({
    required this.store,
    required this.initialEmail,
    required this.generateBitLength,
  });

  final StudioMailCryptoKeyringStore store;
  final String initialEmail;
  final int generateBitLength;

  @override
  State<_StudioMailKeyringDialog> createState() =>
      _StudioMailKeyringDialogState();
}

class _StudioMailKeyringDialogState extends State<_StudioMailKeyringDialog> {
  bool _loading = true;
  bool _busy = false;
  String? _status;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      await widget.store.load();
    } on Object {
      _status = 'Failed to load keyring.';
      _isError = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generate() async {
    final res = await showDialog<({StudioMailCryptoMode mode, String email, String name})>(
      context: context,
      builder: (_) => _GenerateIdentityDialog(initialEmail: widget.initialEmail),
    );
    if (res == null || res.email.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
      _isError = false;
    });
    try {
      final entry = await widget.store.generateIdentity(
        mode: res.mode,
        email: res.email,
        displayName: res.name,
        bitLength: widget.generateBitLength,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Generated ${entry.category}: ${entry.id}';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Key generation failed: $e';
        _isError = true;
      });
    }
  }

  Future<void> _import() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _ImportKeyDialog(),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
      _isError = false;
    });
    try {
      final entry = await widget.store.importPublicMaterial(raw);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Imported ${entry.category}: ${entry.id}';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '$e';
        _isError = true;
      });
    }
  }

  Future<void> _delete(StudioMailCryptoEntry entry) async {
    setState(() => _busy = true);
    await widget.store.deleteEntry(entry.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = 'Deleted ${entry.id}.';
      _isError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.store.entries;
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.vpn_key_outlined),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'S/MIME & OpenPGP Keys',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('keyring-generate-button'),
                  onPressed: _busy || _loading ? null : _generate,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Generate'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('keyring-import-button'),
                  onPressed: _busy || _loading ? null : _import,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Import'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_status case final status?) ...[
              Text(
                status,
                key: const ValueKey('keyring-status'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _isError
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : items.isEmpty
                  ? const Center(
                      child: Text(
                        'No S/MIME certificates or OpenPGP keys stored yet.',
                      ),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (ctx, i) {
                        final item = items[i];
                        final isOwn = item.category.endsWith('-id');
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            key: ValueKey('keyring-entry-${item.id}'),
                            leading: Icon(
                              isOwn
                                  ? Icons.key_outlined
                                  : Icons.verified_user_outlined,
                            ),
                            title: Text(item.label),
                            subtitle: Text(
                              '${item.category} · ${item.fingerprint.length > 24 ? '${item.fingerprint.substring(0, 24)}…' : item.fingerprint}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (item.publicMaterial != null)
                                  IconButton(
                                    tooltip: 'Copy public key / certificate',
                                    onPressed: _busy
                                        ? null
                                        : () {
                                            Clipboard.setData(
                                              ClipboardData(
                                                text: item.publicMaterial!,
                                              ),
                                            );
                                            setState(() {
                                              _status =
                                                  'Copied public key for ${item.id}.';
                                              _isError = false;
                                            });
                                          },
                                    icon: const Icon(Icons.copy, size: 18),
                                  ),
                                IconButton(
                                  key: ValueKey('keyring-delete-${item.id}'),
                                  tooltip: 'Delete key',
                                  onPressed: _busy ? null : () => _delete(item),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _GenerateIdentityDialog extends StatefulWidget {
  const _GenerateIdentityDialog({required this.initialEmail});
  final String initialEmail;

  @override
  State<_GenerateIdentityDialog> createState() =>
      _GenerateIdentityDialogState();
}

class _GenerateIdentityDialogState extends State<_GenerateIdentityDialog> {
  late final TextEditingController _email = TextEditingController(
    text: widget.initialEmail,
  );
  final TextEditingController _name = TextEditingController();
  StudioMailCryptoMode _mode = StudioMailCryptoMode.smime;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Generate Encryption Identity'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<StudioMailCryptoMode>(
            key: const ValueKey('keyring-gen-mode'),
            initialValue: _mode,
            decoration: const InputDecoration(labelText: 'Protocol'),
            items: const [
              DropdownMenuItem(
                value: StudioMailCryptoMode.smime,
                child: Text('S/MIME (X.509 RSA Certificate)'),
              ),
              DropdownMenuItem(
                value: StudioMailCryptoMode.pgp,
                child: Text('OpenPGP (RFC 4880 RSA Key Pair)'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _mode = v);
            },
          ),
          TextField(
            key: const ValueKey('keyring-gen-email'),
            controller: _email,
            decoration: const InputDecoration(labelText: 'Email address'),
          ),
          TextField(
            key: const ValueKey('keyring-gen-name'),
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Display name (optional)',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('keyring-gen-confirm'),
        onPressed: () => Navigator.pop(context, (
          mode: _mode,
          email: _email.text.trim(),
          name: _name.text.trim(),
        )),
        child: const Text('Generate'),
      ),
    ],
  );
}

class _ImportKeyDialog extends StatefulWidget {
  const _ImportKeyDialog();

  @override
  State<_ImportKeyDialog> createState() => _ImportKeyDialogState();
}

class _ImportKeyDialogState extends State<_ImportKeyDialog> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Import Certificate / Public Key'),
    content: SizedBox(
      width: 480,
      child: TextField(
        key: const ValueKey('keyring-import-input'),
        controller: _text,
        maxLines: 8,
        decoration: const InputDecoration(
          hintText:
              'Paste -----BEGIN CERTIFICATE----- or -----BEGIN PGP PUBLIC KEY BLOCK-----',
          border: OutlineInputBorder(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('keyring-import-confirm'),
        onPressed: () => Navigator.pop(context, _text.text),
        child: const Text('Import'),
      ),
    ],
  );
}
