import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'secret_store.dart';
import 'stores/linux_store.dart';
import 'stores/macos_store.dart';
import 'stores/vault_store.dart';
import 'stores/windows_store.dart';

/// Where credentials are kept. The choices are those of the desktop app.
enum CredentialStore {
  system('system'),
  keychain('customKeychain'),
  vault('encryptedVault'),
  session('session');

  const CredentialStore(this.appName);

  /// The name in the app's settings.
  final String appName;
}

typedef StoreChoice = ({CredentialStore store, String? keychain});

/// Asks for a vault password. [create] is true for a new vault.
typedef AskPassword = Future<String> Function({required bool create});

/// The app's data directory and settings on this computer.
final class CredentialStores {
  CredentialStores(this.directory, {this.macPreferences});

  factory CredentialStores.forCurrentUser() {
    String variable(String name) {
      final value = Platform.environment[name];
      if (value == null || value.isEmpty) {
        throw CliException('$name is not set.');
      }
      return value;
    }

    const id = 'com.crispstrobe.crispoffice';
    if (Platform.isWindows) {
      return CredentialStores(
        Directory(p.join(variable('APPDATA'), 'CrispStrobe', 'CrispOffice')),
      );
    }
    if (Platform.isMacOS) {
      // The sandboxed app keeps its files in a container.
      final home = variable('HOME');
      final container = p.join(home, 'Library', 'Containers', id, 'Data');
      final library = p.join(
        Directory(container).existsSync() ? container : home,
        'Library',
      );
      return CredentialStores(
        Directory(p.join(library, 'Application Support', id)),
        macPreferences: p.join(library, 'Preferences', '$id.plist'),
      );
    }
    final data = Platform.environment['XDG_DATA_HOME'];
    return CredentialStores(
      Directory(
        p.join(
          data == null || data.isEmpty
              ? p.join(variable('HOME'), '.local', 'share')
              : data,
          id,
        ),
      ),
    );
  }

  static const _key = 'flutter.crispoffice.credentials.selection.v1';
  final Directory directory;

  /// Settings file on macOS. Elsewhere they are in [directory].
  final String? macPreferences;

  File get vaultFile => File(p.join(directory.path, 'credential-vault.json'));
  File get _preferences =>
      File(p.join(directory.path, 'shared_preferences.json'));

  Future<Map<String, Object?>> _readPreferences() async {
    if (!await _preferences.exists()) return {};
    try {
      return jsonDecode(await _preferences.readAsString())
          as Map<String, Object?>;
    } on Object {
      throw const CliException('The CrispOffice settings could not be read.');
    }
  }

  /// The store that the app uses. A new installation uses the system store.
  Future<StoreChoice> selected() async {
    final String? raw;
    if (macPreferences case final path?) {
      final result = await Process.run('defaults', ['read', path, _key]);
      raw = result.exitCode == 0 ? (result.stdout as String).trim() : null;
    } else {
      raw = (await _readPreferences())[_key] as String?;
    }
    if (raw == null) return (store: CredentialStore.system, keychain: null);
    try {
      final value = jsonDecode(raw) as Map<String, Object?>;
      return (
        store: CredentialStore.values.firstWhere(
          (store) => store.appName == value['mode'],
        ),
        keychain: value['path'] as String?,
      );
    } on Object {
      throw const CliException('The CrispOffice settings could not be read.');
    }
  }

  /// Changes the setting that the app and later commands use.
  Future<void> select(StoreChoice choice) async {
    final value = jsonEncode({
      'mode': choice.store.appName,
      'path': choice.store == CredentialStore.keychain ? choice.keychain : null,
    });
    if (macPreferences case final path?) {
      final result = await Process.run('defaults', [
        'write', path, _key, '-string', value, //
      ]);
      if (result.exitCode == 0) return;
      throw const CliException('The CrispOffice settings could not be saved.');
    }
    final values = await _readPreferences();
    values[_key] = value;
    await directory.create(recursive: true);
    final staged = File('${_preferences.path}.$pid.tmp');
    try {
      await staged.writeAsString(jsonEncode(values), flush: true);
      await staged.rename(_preferences.path);
    } finally {
      if (await staged.exists()) await staged.delete();
    }
  }

  Future<SecretStore> open(
    StoreChoice choice,
    AskPassword password, {
    bool create = false,
  }) async {
    switch (choice.store) {
      case CredentialStore.system:
        if (Platform.isWindows) {
          return WindowsSecretStore(
            File(p.join(directory.path, 'flutter_secure_storage.dat')),
          );
        }
        return Platform.isMacOS ? MacKeychainStore() : LinuxSecretStore();
      case CredentialStore.keychain:
        final path = choice.keychain;
        if (!Platform.isMacOS) {
          throw const CliException(
            'Keychain files are available on macOS only.',
          );
        }
        if (path == null || path.isEmpty) {
          throw const CliException('Set the keychain file with --keychain.');
        }
        return MacKeychainStore(path: p.absolute(path));
      case CredentialStore.vault:
        final exists = await VaultStore.exists(vaultFile);
        if (!exists && !create) {
          throw const CliException(
            'There is no vault yet. Create it with "credentials use vault".',
          );
        }
        return VaultStore.open(
          vaultFile,
          await password(create: !exists),
          create: !exists,
        );
      case CredentialStore.session:
        return const _SessionStore();
    }
  }

  /// Whether the app can read what the CLI writes to [store].
  static bool sharedWithApp(CredentialStore store) => switch (store) {
    // A signed Mac app has a private keychain that no other program can open.
    CredentialStore.system => !Platform.isMacOS,
    CredentialStore.session => false,
    _ => true,
  };

  String location(StoreChoice choice) => switch (choice.store) {
    CredentialStore.system when Platform.isWindows => p.join(
      directory.path,
      'flutter_secure_storage.dat',
    ),
    CredentialStore.system =>
      Platform.isMacOS ? 'login keychain' : 'Secret Service keyring',
    CredentialStore.keychain => choice.keychain ?? '',
    CredentialStore.vault => vaultFile.path,
    CredentialStore.session => 'nothing is saved',
  };
}

/// Nothing outlives a command, so saving an account would mislead.
final class _SessionStore implements SecretStore {
  const _SessionStore();

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> update(Map<String, String?> changes) async =>
      throw const CliException(
        'The session store saves nothing. Use --env-file for a single command, '
        'or choose another store with "credentials use".',
      );
}
