import 'dart:async';
import 'dart:convert';

import 'package:crispoffice_credentials/crispoffice_credentials.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quds_office_studio/studio_assistant_settings.dart';
import 'package:quds_office_studio/studio_settings.dart';

const _settings = AssistantSettings(model: 'account/text-model');

Matcher _storageError() => isA<AssistantException>().having(
  (error) => error.code,
  'code',
  AssistantErrorCode.storage,
);

void main() {
  test(
    'non-secret preferences persist separately from BYOK credentials',
    () async {
      final preferences = MemoryStudioSettingsBackend();
      final credentials = InMemorySecureStorage();
      final store = StudioAssistantSettingsStore(
        settingsBackend: preferences,
        credentials: () async => credentials,
      );
      expect((await store.load()).providerId, 'nebius');
      await store.saveApiKey(_settings, 'private-test-api-key');
      await store.save(_settings);
      expect(preferences.contents, isNot(contains('private-test-api-key')));
      expect(jsonDecode(preferences.contents!), isNot(contains('apiKey')));
      expect((await store.load()).toJson(), _settings.toJson());
      expect(await store.loadApiKey(_settings), 'private-test-api-key');
      expect(await store.credentialsArePersistent(), isFalse);
    },
  );

  test('saved preferences without a timeout use the current default', () async {
    final oldSettings = _settings.toJson()..remove('responseTimeoutSeconds');
    final backend = MemoryStudioSettingsBackend();
    await backend.write(jsonEncode(oldSettings));
    final store = StudioAssistantSettingsStore(settingsBackend: backend);
    expect((await store.load()).responseTimeoutSeconds, 180);
  });

  test('saving keyless preferences never opens the credential store', () async {
    var credentialOpens = 0;
    final preferences = MemoryStudioSettingsBackend();
    final store = StudioAssistantSettingsStore(
      settingsBackend: preferences,
      credentials: () async {
        credentialOpens++;
        throw StateError('No keyring is available.');
      },
    );
    const settings = AssistantSettings(
      providerId: 'ollama',
      model: 'local-model',
    );
    await store.save(settings);
    expect((await store.load()).usesApiKey, isFalse);
    expect(credentialOpens, 0);
  });

  test(
    'explicit key storage does not silently enable optional authentication',
    () async {
      final credentials = InMemorySecureStorage();
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => credentials,
      );
      const settings = AssistantSettings(
        providerId: 'ollama',
        model: 'local-model',
      );
      await store.saveApiKey(settings, 'explicitly-saved-key');
      await store.save(settings);
      expect(await store.loadApiKey(settings), 'explicitly-saved-key');
      expect((await store.load()).usesApiKey, isFalse);
    },
  );

  test('credentials are scoped by provider and entire API root', () async {
    final credentials = InMemorySecureStorage();
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => credentials,
    );
    const first = AssistantSettings(
      providerId: 'scaleway',
      baseUrl: 'https://api.scaleway.ai/project-a/v1',
      model: 'text',
    );
    final second = first.copyWith(
      baseUrl: 'https://api.scaleway.ai/project-b/v1',
    );
    await store.saveApiKey(first, 'first-project-key');
    expect(await store.loadApiKey(second), isNull);
    expect(
      await store.loadApiKey(
        first.copyWith(baseUrl: 'https://other.example/v1'),
      ),
      isNull,
    );
    expect(
      await store.loadApiKey(
        first.copyWith(baseUrl: 'https://api.scaleway.ai:9443/project-a/v1'),
      ),
      isNull,
    );
    expect(
      await store.loadApiKey(first.copyWith(providerId: 'custom')),
      isNull,
    );
    expect(
      await store.loadApiKey(first.copyWith(model: 'different-model')),
      'first-project-key',
    );
    expect(
      await store.loadApiKey(first.copyWith(baseUrl: '${first.baseUrl}///')),
      'first-project-key',
    );
    await store.saveApiKey(second, 'second-project-key');
    await store.forgetApiKey(first);
    expect(await store.loadApiKey(first), isNull);
    expect(await store.loadApiKey(second), 'second-project-key');
  });

  test(
    'changing the selected credential backend does not reuse cached keys',
    () async {
      final first = InMemorySecureStorage();
      final second = InMemorySecureStorage();
      SecureStorage selected = first;
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => selected,
      );
      await store.saveApiKey(_settings, 'first-store-key');
      selected = second;
      expect(await store.loadApiKey(_settings), isNull);
      await store.saveApiKey(_settings, 'second-store-key');
      selected = first;
      expect(await store.loadApiKey(_settings), 'first-store-key');
    },
  );

  test(
    'a blocked credential store fails instead of saving elsewhere',
    () async {
      final preferences = MemoryStudioSettingsBackend();
      final store = StudioAssistantSettingsStore(
        settingsBackend: preferences,
        credentials: () async =>
            throw StateError('secret token in a backend diagnostic'),
      );
      for (final operation in [
        () => store.loadApiKey(_settings),
        () => store.saveApiKey(_settings, 'private-key'),
        () => store.forgetApiKey(_settings),
      ]) {
        try {
          await operation();
          fail('Credential access must fail.');
        } on AssistantException catch (error) {
          expect(error.code, AssistantErrorCode.storage);
          expect(error.toString(), isNot(contains('secret token')));
          expect(error.toString(), isNot(contains('private-key')));
        }
      }
      expect(preferences.contents, isNull);
    },
  );

  test('requires read-back confirmation of writes and deletes', () async {
    final credentials = _UnreliableStorage();
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => credentials,
    );
    await expectLater(
      store.saveApiKey(_settings, 'key'),
      throwsA(_storageError()),
    );
    credentials.dropWrites = false;
    await store.saveApiKey(_settings, 'key');
    await expectLater(store.forgetApiKey(_settings), throwsA(_storageError()));
    expect(await store.loadApiKey(_settings), 'key');
    credentials.dropDeletes = false;
    await store.saveApiKey(_settings, '');
    expect(await store.loadApiKey(_settings), isNull);
  });

  test('serializes a slow key write before a later Forget', () async {
    final credentials = _SlowWriteStorage();
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => credentials,
    );
    final saved = store.saveApiKey(_settings, 'pending-key');
    await credentials.started.future;
    final forgotten = store.forgetApiKey(_settings);
    credentials.release.complete();
    await saved;
    await forgotten;
    expect(await store.loadApiKey(_settings), isNull);
  });

  test(
    'unreadable preferences remain untouched and are not copied as diagnostics',
    () async {
      const raw = '{"version":99,"apiKey":"unexpected-secret"}';
      final preferences = MemoryStudioSettingsBackend(raw);
      final store = StudioAssistantSettingsStore(settingsBackend: preferences);
      await expectLater(store.load(), throwsA(_storageError()));
      expect(preferences.contents, raw);
      expect(preferences.quarantined, isNull);
      await store.save(_settings);
      expect(preferences.contents, isNot(contains('unexpected-secret')));
    },
  );

  test('URL credentials and secret query strings cannot enter preferences', () {
    final preferences = MemoryStudioSettingsBackend();
    final store = StudioAssistantSettingsStore(settingsBackend: preferences);
    for (final url in [
      'https://name:secret@example.test/v1',
      'https://example.test/v1?api_key=secret',
    ]) {
      expect(
        () => store.save(_settings.copyWith(baseUrl: url)),
        throwsA(isA<AssistantException>()),
      );
      expect(preferences.contents, isNull);
    }
  });

  test('non-secret preference write failures are surfaced', () async {
    final store = StudioAssistantSettingsStore(
      settingsBackend: _FailingPreferences(),
    );
    await expectLater(store.save(_settings), throwsA(_storageError()));
  });
}

class _UnreliableStorage extends InMemorySecureStorage {
  bool dropWrites = true;
  bool dropDeletes = true;

  @override
  Future<void> write(String key, String value) async {
    if (!dropWrites) await super.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (!dropDeletes) await super.delete(key);
  }
}

class _SlowWriteStorage extends InMemorySecureStorage {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    started.complete();
    await release.future;
    await super.write(key, value);
  }
}

class _FailingPreferences implements StudioSettingsBackend {
  @override
  String get location => 'test';

  @override
  Future<String?> read() async => null;

  @override
  Future<void> quarantine(String contents) async {}

  @override
  Future<void> write(String contents) async => throw StateError('disk error');
}
