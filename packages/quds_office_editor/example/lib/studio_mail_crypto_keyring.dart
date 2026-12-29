import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import 'credentials/secure_storage_service.dart' show SecureStorage;
import 'studio_command_menu.dart';
import 'studio_error_text.dart';
import 'studio_strings.dart';

/// Shared credential-vault key matching `crispoffice_cli` (`cli_crypto_keys.dart`)
/// so keys created or imported in Studio GUI work seamlessly in the CLI too.
const studioMailCryptoKeyringStorageKey = 'crispoffice.mail.crypto.keyring.v1';

/// Outbound signing or encryption protocol choice in Studio Mail compose.
///
/// The draft store keeps the same choice, so a reopened draft does not lose it.
typedef StudioMailCryptoMode = MailDraftProtection;

/// Loads the keys when a message asks for protection.
typedef StudioMailKeyringLoader = Future<MailCryptoKeyring> Function();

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

  /// Whether the private key belongs to it, too.
  bool get isOwn => category.endsWith('-id');

  String get protocol => category.startsWith('smime') ? 'S/MIME' : 'OpenPGP';
}

/// `Name <address>`, or the address alone where that is the name, too.
String _certificateLabel(Object? name, Object? email) =>
    '${name ?? ''}'.trim().isEmpty || name == email
    ? '${email ?? ''}'
    : '$name <${email ?? ''}>';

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
        label: _certificateLabel(r['name'], r['email']),
        fingerprint: r['fingerprint'] as String? ?? '',
        publicMaterial: r['certPem'] as String?,
      ),
    for (final r in _trustedCerts)
      StudioMailCryptoEntry(
        id: r['id'] as String? ?? '',
        category: 'smime-cert',
        label: _certificateLabel(r['name'], r['email']),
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
        } on Object {
          /* skip malformed */
        }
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
        } on Object {
          /* skip malformed */
        }
      }
    }
    final pgpPubs = <MailPgpPublicKey>[];
    final pgpIds = <MailPgpKeyPair>[];
    for (final row in _pgpPublicKeys) {
      final armor = row['publicArmor'] as String?;
      if (armor != null) {
        try {
          pgpPubs.add(parseOpenPgpPublicKeyArmor(armor));
        } on Object {
          /* skip malformed */
        }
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
        } on Object {
          /* skip malformed */
        }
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
        label: _certificateLabel(cleanName, cleanEmail),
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
        label: _certificateLabel(cert.subjectCommonName, cert.subjectEmail),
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
  StudioStrings strings = const StudioStrings(StudioLanguage.en),
  String initialEmail = '',
  int generateBitLength = 2048,
}) => showDialog<void>(
  context: context,
  builder: (_) => _StudioMailKeyringDialog(
    strings: strings,
    store: store,
    initialEmail: initialEmail,
    generateBitLength: generateBitLength,
  ),
);

class _StudioMailKeyringDialog extends StatefulWidget {
  const _StudioMailKeyringDialog({
    required this.strings,
    required this.store,
    required this.initialEmail,
    required this.generateBitLength,
  });

  final StudioStrings strings;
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
      _status = widget.strings.productivity('Failed to load keyring.');
      _isError = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generate() async {
    final res =
        await showDialog<
          ({StudioMailCryptoMode mode, String email, String name})
        >(
          context: context,
          builder: (_) => _GenerateIdentityDialog(
            strings: widget.strings,
            initialEmail: widget.initialEmail,
          ),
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
        _status = widget.strings.filled('Generated {}: {}', [
          entry.protocol,
          entry.label,
        ]);
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = widget.strings.filled('Key generation failed: {}', [e]);
        _isError = true;
      });
    }
  }

  Future<void> _import() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => _ImportKeyDialog(strings: widget.strings),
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
        _status = widget.strings.filled('Imported {}: {}', [
          entry.protocol,
          entry.label,
        ]);
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = studioErrorText(e, widget.strings);
        _isError = true;
      });
    }
  }

  void _copy(StudioMailCryptoEntry entry) {
    unawaited(Clipboard.setData(ClipboardData(text: entry.publicMaterial!)));
    setState(() {
      _status = widget.strings.filled('Copied public key for {}.', [
        entry.label,
      ]);
      _isError = false;
    });
  }

  Future<void> _delete(StudioMailCryptoEntry entry) async {
    final strings = widget.strings;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.filled('Delete “{}”?', [entry.label])),
        content: Text(
          strings.productivity(
            entry.isOwn
                ? widget.strings.productivity(
                    'This is your private key. Without it, messages that were encrypted for it can never be read again. There is no other copy in CrispOffice.',
                  )
                : widget.strings.productivity(
                    'Messages to this person can no longer be encrypted until the key is imported again.',
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.productivity('Cancel')),
          ),
          FilledButton(
            key: const ValueKey('keyring-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.productivity('Delete key')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    await widget.store.deleteEntry(entry.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = widget.strings.filled('Deleted {}.', [entry.label]);
      _isError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.store.entries;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.vpn_key_outlined),
          SizedBox(width: 8),
          Expanded(
            child: Text(widget.strings.productivity('S/MIME & OpenPGP Keys')),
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
                  label: Text(widget.strings.productivity('Generate')),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('keyring-import-button'),
                  onPressed: _busy || _loading ? null : _import,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: Text(widget.strings.productivity('Import')),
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
                  ? Center(
                      child: Text(
                        widget.strings.productivity(
                          'No S/MIME certificates or OpenPGP keys stored yet.',
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (ctx, i) {
                        final item = items[i];
                        final isOwn = item.isOwn;
                        final narrow = MediaQuery.sizeOf(context).width < 600;
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            key: ValueKey('keyring-entry-${item.id}'),
                            contentPadding: narrow
                                ? const EdgeInsetsDirectional.only(start: 12)
                                : null,
                            leading: narrow
                                ? null
                                : Icon(
                                    isOwn
                                        ? Icons.key_outlined
                                        : Icons.verified_user_outlined,
                                  ),
                            title: Text(
                              item.label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${item.protocol} · ${widget.strings.productivity(isOwn ? 'Own private key' : 'Public key of a contact')}\n${item.fingerprint}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: narrow
                                ? StudioCommandMenu(
                                    key: ValueKey('keyring-more-${item.id}'),
                                    tooltip: widget.strings.productivity(
                                      'More commands',
                                    ),
                                    commands: [
                                      if (item.publicMaterial != null)
                                        (
                                          key: ValueKey(
                                            'keyring-copy-${item.id}',
                                          ),
                                          icon: Icons.copy,
                                          label: widget.strings.productivity(
                                            'Copy public key / certificate',
                                          ),
                                          run: _busy ? null : () => _copy(item),
                                        ),
                                      (
                                        key: ValueKey(
                                          'keyring-delete-${item.id}',
                                        ),
                                        icon: Icons.delete_outline,
                                        label: widget.strings.productivity(
                                          'Delete key',
                                        ),
                                        run: _busy
                                            ? null
                                            : () => unawaited(_delete(item)),
                                      ),
                                    ],
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (item.publicMaterial != null)
                                        IconButton(
                                          tooltip: widget.strings.productivity(
                                            'Copy public key / certificate',
                                          ),
                                          onPressed: _busy
                                              ? null
                                              : () => _copy(item),
                                          icon: const Icon(
                                            Icons.copy,
                                            size: 18,
                                          ),
                                        ),
                                      IconButton(
                                        key: ValueKey(
                                          'keyring-delete-${item.id}',
                                        ),
                                        tooltip: widget.strings.productivity(
                                          'Delete key',
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _delete(item),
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
          child: Text(widget.strings.productivity('Close')),
        ),
      ],
    );
  }
}

class _GenerateIdentityDialog extends StatefulWidget {
  const _GenerateIdentityDialog({
    required this.strings,
    required this.initialEmail,
  });
  final StudioStrings strings;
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
    title: Text(widget.strings.productivity('Generate Encryption Identity')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        // The label of the first field stands on its border.
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            DropdownButtonFormField<StudioMailCryptoMode>(
              key: const ValueKey('keyring-gen-mode'),
              isExpanded: true,
              initialValue: _mode,
              decoration: InputDecoration(
                labelText: widget.strings.productivity('Protocol'),
              ),
              items: [
                DropdownMenuItem(
                  value: StudioMailCryptoMode.smime,
                  child: Text(
                    widget.strings.productivity('S/MIME certificate'),
                  ),
                ),
                DropdownMenuItem(
                  value: StudioMailCryptoMode.pgp,
                  child: Text(widget.strings.productivity('OpenPGP key pair')),
                ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _mode = v);
              },
            ),
            TextField(
              key: const ValueKey('keyring-gen-email'),
              controller: _email,
              decoration: InputDecoration(
                labelText: widget.strings.productivity('Email address'),
              ),
            ),
            TextField(
              key: const ValueKey('keyring-gen-name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: widget.strings.productivity(
                  'Display name (optional)',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.strings.productivity('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('keyring-gen-confirm'),
        onPressed: () => Navigator.pop(context, (
          mode: _mode,
          email: _email.text.trim(),
          name: _name.text.trim(),
        )),
        child: Text(widget.strings.productivity('Generate')),
      ),
    ],
  );
}

class _ImportKeyDialog extends StatefulWidget {
  const _ImportKeyDialog({required this.strings});
  final StudioStrings strings;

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
    title: Text(widget.strings.productivity('Import Certificate / Public Key')),
    content: SizedBox(
      width: 480,
      child: TextField(
        key: const ValueKey('keyring-import-input'),
        controller: _text,
        maxLines: 8,
        decoration: InputDecoration(
          hintText: widget.strings.productivity(
            'Paste -----BEGIN CERTIFICATE----- or -----BEGIN PGP PUBLIC KEY BLOCK-----',
          ),
          border: OutlineInputBorder(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.strings.productivity('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('keyring-import-confirm'),
        onPressed: () => Navigator.pop(context, _text.text),
        child: Text(widget.strings.productivity('Import')),
      ),
    ],
  );
}
