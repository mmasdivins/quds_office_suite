import 'dart:io';

import 'package:crispoffice_credentials/crispoffice_credentials_io.dart';

import '../secret_store.dart';

/// The app's encrypted vault file, opened with its master password.
final class VaultStore implements SecretStore {
  VaultStore._(this._vault);

  static Future<bool> exists(File file) =>
      _guard(() => EncryptedFileStorage(file).hasVault());

  static Future<VaultStore> open(
    File file,
    String password, {
    bool create = false,
  }) async {
    if (password.isEmpty) {
      throw const CliException('A master password is required.');
    }
    if (create) await file.parent.create(recursive: true);
    final vault = EncryptedFileStorage(file);
    await _guard(() => vault.initialize(password, expectedExisting: !create));
    return VaultStore._(vault);
  }

  final EncryptedFileStorage _vault;

  static Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on StateError catch (error) {
      // The vault's own messages never contain credentials.
      throw CliException('${error.message}.');
    }
  }

  @override
  Future<String?> read(String key) => _guard(() => _vault.read(key));

  @override
  Future<void> update(Map<String, String?> changes) => _guard(() async {
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null ? await _vault.delete(key) : await _vault.write(key, value);
    }
  });
}
