import 'dart:async';
import 'dart:convert';

import 'package:crispoffice_credentials/crispoffice_credentials.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quds_office_studio/studio_assistant_client.dart';
import 'package:quds_office_studio/studio_assistant_settings.dart';
import 'package:quds_office_studio/studio_assistant_settings_dialog.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';

const _initial = AssistantSettings(model: 'text-model');

Future<void> _openSettings(
  WidgetTester tester, {
  required StudioAssistantSettingsStore store,
  required StudioAssistantClient client,
  AssistantSettings initial = _initial,
  StudioLanguage language = StudioLanguage.en,
  void Function(AssistantSettings?)? onClosed,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              final result = await showStudioAssistantSettings(
                context,
                store: store,
                client: client,
                initial: initial,
                language: language,
              );
              onClosed?.call(result);
            },
            child: const Text('Configure assistant'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Configure assistant'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }
}

String _value(WidgetTester tester, String key) {
  final field = tester.widget(find.byKey(ValueKey(key)));
  return switch (field) {
    DropdownMenu<String> menu => menu.controller!.text,
    TextField field => field.controller!.text,
    _ => throw StateError('Expected an editable field for $key'),
  };
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump();
}

class _DelayedReadStorage extends InMemorySecureStorage {
  final pending = Completer<String?>();
  bool delayNextRead = true;

  @override
  Future<String?> read(String key) {
    if (delayNextRead) {
      delayNextRead = false;
      return pending.future;
    }
    return super.read(key);
  }
}

class _DelayedWriteStorage extends InMemorySecureStorage {
  final pending = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    await pending.future;
    await super.write(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (field, value) in [
    ('assistant-model', 'local/custom'),
    ('assistant-output-limit', '12288'),
    ('assistant-response-timeout', '300'),
  ]) {
    testWidgets('Enter saves settings from $field', (tester) async {
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => InMemorySecureStorage(),
      );
      final client = StudioAssistantClient(
        createClient: () =>
            MockClient((_) => throw StateError('Settings stayed offline')),
      );
      addTearDown(client.dispose);
      final results = <AssistantSettings?>[];
      await _openSettings(
        tester,
        store: store,
        client: client,
        initial: const AssistantSettings(
          providerId: 'ollama',
          model: 'previous',
        ),
        onClosed: results.add,
      );
      await _enter(tester, field, value);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(results.single, isNotNull);
      final saved = await store.load();
      expect(switch (field) {
        'assistant-model' => saved.model,
        'assistant-output-limit' => saved.maxOutputTokens.toString(),
        _ => saved.responseTimeoutSeconds.toString(),
      }, value);
    });
  }

  testWidgets('Enter affirms settings after the saved key loads', (
    tester,
  ) async {
    final storage = InMemorySecureStorage();
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => storage,
    );
    await store.saveApiKey(_initial, 'stored-test-key');
    final client = StudioAssistantClient(
      createClient: () =>
          MockClient((_) => throw StateError('Settings stayed offline')),
    );
    addTearDown(client.dispose);
    final results = <AssistantSettings?>[];
    await _openSettings(
      tester,
      store: store,
      client: client,
      onClosed: results.add,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(results.single?.model, _initial.model);
  });

  testWidgets('Escape cancels assistant settings without saving', (
    tester,
  ) async {
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => InMemorySecureStorage(),
    );
    final client = StudioAssistantClient(
      createClient: () =>
          MockClient((_) => throw StateError('Settings stayed offline')),
    );
    addTearDown(client.dispose);
    final results = <AssistantSettings?>[];
    await _openSettings(
      tester,
      store: store,
      client: client,
      onClosed: results.add,
    );
    await _enter(
      tester,
      'assistant-base-url',
      'https://example.test/discarded',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(results, [null]);
    expect((await store.load()).model, isEmpty);
  });

  testWidgets('a saved Tavily key is recognized and reused when left blank', (
    tester,
  ) async {
    final storage = InMemorySecureStorage();
    final preferences = MemoryStudioSettingsBackend();
    StudioAssistantSettingsStore openStore() => StudioAssistantSettingsStore(
      settingsBackend: preferences,
      credentials: () async => storage,
    );
    final client = StudioAssistantClient(
      createClient: () =>
          MockClient((_) => throw StateError('Settings stayed offline')),
    );
    addTearDown(client.dispose);
    const initial = AssistantSettings(
      providerId: 'ollama',
      model: 'text-model',
    );
    final store = openStore();
    await _openSettings(tester, store: store, client: client, initial: initial);
    final web = find.byKey(const ValueKey('assistant-web-search'));
    await tester.ensureVisible(web);
    await tester.tap(web);
    await tester.pumpAndSettle();
    final confirm = find.byKey(const ValueKey('assistant-confirm-web-search'));
    expect(tester.widget<SwitchListTile>(confirm).value, isTrue);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await _enter(tester, 'assistant-search-key', 'private-test-search-key');
    await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
    await tester.pumpAndSettle();

    final reopened = openStore();
    final saved = await reopened.load();
    expect(saved.webSearch, isTrue);
    expect(saved.confirmWebSearch, isFalse);
    expect(
      await reopened.loadEnabledSearchKey(saved),
      'private-test-search-key',
    );
    await _openSettings(
      tester,
      store: reopened,
      client: client,
      initial: saved,
    );
    final field = find.byKey(const ValueKey('assistant-search-key'));
    await tester.ensureVisible(field);
    expect(find.text('Tavily API key saved'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(confirm).value, isFalse);
    expect(_value(tester, 'assistant-search-key'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
    await tester.pumpAndSettle();
    expect(
      await reopened.loadEnabledSearchKey(await reopened.load()),
      'private-test-search-key',
    );
  });

  testWidgets(
    'empty model lists load automatically and survive reopening or provider changes',
    (tester) async {
      final storage = InMemorySecureStorage();
      final settingsBackend = MemoryStudioSettingsBackend();
      final catalogBackend = MemoryStudioSettingsBackend();
      StudioAssistantSettingsStore newStore() => StudioAssistantSettingsStore(
        settingsBackend: settingsBackend,
        modelCatalogBackend: catalogBackend,
        credentials: () async => storage,
      );
      final store = newStore();
      await store.saveApiKey(_initial, 'test-discovery-key');
      await store.cacheModels(const AssistantSettings(providerId: 'hetzner'), [
        'stored-hetzner-model',
      ]);
      final requests = <http.Request>[];
      final client = StudioAssistantClient(
        createClient: () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'text-model'},
                {'id': 'second-model'},
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(client.dispose);

      await _openSettings(tester, store: store, client: client);
      expect(requests, hasLength(1));
      expect(_value(tester, 'assistant-api-key'), 'test-discovery-key');
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('assistant-api-key')))
            .obscureText,
        isTrue,
      );
      expect(requests.single.method, 'GET');
      expect(
        requests.single.url.toString(),
        'https://api.tokenfactory.nebius.com/v1/models',
      );
      expect(
        requests.single.headers['authorization'],
        'Bearer test-discovery-key',
      );
      expect(requests.single.body, isEmpty);
      expect(
        find.text('Found 2 models. Choose a text/chat model.'),
        findsOneWidget,
      );
      expect(_value(tester, 'assistant-model'), 'text-model');
      final model = find.byKey(const ValueKey('assistant-model'));
      expect(tester.widget<DropdownMenu<String>>(model).enableFilter, isTrue);
      await _enter(tester, 'assistant-model', 'second');
      await tester.pumpAndSettle();
      expect(find.text('text-model').hitTestable(), findsNothing);
      final filtered = find.text('second-model').hitTestable();
      expect(filtered, findsOneWidget);
      await tester.tap(filtered);
      await tester.pumpAndSettle();
      expect(_value(tester, 'assistant-model'), 'second-model');
      expect(requests, hasLength(1));
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      await _openSettings(tester, store: newStore(), client: client);
      List<String> options() => tester
          .widget<DropdownMenu<String>>(model)
          .dropdownMenuEntries
          .map((entry) => entry.value)
          .toList();
      expect(options(), ['second-model', 'text-model']);
      final provider = find.byKey(const ValueKey('assistant-provider-nebius'));
      await tester.ensureVisible(provider);
      await tester.tap(provider);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hetzner').last);
      await tester.pumpAndSettle();
      expect(options(), ['stored-hetzner-model']);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      await _openSettings(tester, store: newStore(), client: client);
      expect(options(), ['second-model', 'text-model']);
      expect(requests, hasLength(1));
      final discover = find.byKey(const ValueKey('assistant-discover-models'));
      await tester.ensureVisible(discover);
      await tester.tap(discover);
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
    },
  );

  testWidgets('provider selection saves the new connection and separate key', (
    tester,
  ) async {
    final backend = MemoryStudioSettingsBackend();
    final storage = InMemorySecureStorage();
    final store = StudioAssistantSettingsStore(
      settingsBackend: backend,
      credentials: () async => storage,
    );
    await store.saveApiKey(_initial, 'original-nebius-key');
    await store.cacheModels(_initial, ['text-model']);
    await store.cacheModels(const AssistantSettings(providerId: 'hetzner'), [
      'saved-hetzner-model',
    ]);
    var networkCalls = 0;
    final client = StudioAssistantClient(
      createClient: () => MockClient((request) async {
        networkCalls++;
        return http.Response('{}', 500);
      }),
    );
    addTearDown(client.dispose);
    AssistantSettings? selected;

    await _openSettings(
      tester,
      store: store,
      client: client,
      onClosed: (result) => selected = result,
    );
    await tester.tap(find.byKey(const ValueKey('assistant-provider-nebius')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hetzner').last);
    await tester.pumpAndSettle();
    expect(
      _value(tester, 'assistant-base-url'),
      'https://inference.hetzner.com/v1',
    );
    expect(_value(tester, 'assistant-api-key'), isEmpty);
    expect(_value(tester, 'assistant-model'), isEmpty);

    await _enter(tester, 'assistant-api-key', 'new-hetzner-key');
    await _enter(tester, 'assistant-model', 'chosen-chat-model');
    await _enter(tester, 'assistant-output-limit', '4096');
    await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('assistant-settings-dialog')),
      findsNothing,
    );
    expect(selected?.providerId, 'hetzner');
    expect(selected?.model, 'chosen-chat-model');
    expect(selected?.maxOutputTokens, 4096);
    expect((await store.load()).providerId, 'hetzner');
    expect(await store.loadApiKey(selected!), 'new-hetzner-key');
    expect(await store.loadApiKey(_initial), 'original-nebius-key');
    expect(backend.contents, isNot(contains('new-hetzner-key')));
    expect(backend.contents, isNot(contains('original-nebius-key')));
    expect(networkCalls, 0);
  });

  testWidgets(
    'changing API root clears the displayed key and requires a new key',
    (tester) async {
      final backend = MemoryStudioSettingsBackend();
      final storage = InMemorySecureStorage();
      final store = StudioAssistantSettingsStore(
        settingsBackend: backend,
        credentials: () async => storage,
      );
      await store.saveApiKey(_initial, 'original-route-key');
      final client = StudioAssistantClient(
        createClient: () => MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(client.dispose);

      await _openSettings(tester, store: store, client: client);
      await _enter(
        tester,
        'assistant-base-url',
        'https://gateway.example/project/v1',
      );
      expect(_value(tester, 'assistant-api-key'), isEmpty);
      await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
      await tester.pumpAndSettle();

      expect(find.text('Enter your API key.'), findsOneWidget);
      expect(backend.writes, 0);
      expect(await store.loadApiKey(_initial), 'original-route-key');
      expect(
        await store.loadApiKey(
          _initial.copyWith(baseUrl: 'https://gateway.example/project/v1'),
        ),
        isNull,
      );
    },
  );

  testWidgets('late saved-key loading cannot overwrite a key the user typed', (
    tester,
  ) async {
    final storage = _DelayedReadStorage();
    addTearDown(() {
      if (!storage.pending.isCompleted) storage.pending.complete(null);
    });
    final store = StudioAssistantSettingsStore(
      settingsBackend: MemoryStudioSettingsBackend(),
      credentials: () async => storage,
    );
    final client = StudioAssistantClient(
      createClient: () => MockClient((_) async => http.Response('{}', 500)),
    );
    addTearDown(client.dispose);

    await _openSettings(tester, store: store, client: client, settle: false);
    await _enter(tester, 'assistant-api-key', 'newly-typed-key');
    storage.pending.complete('old-saved-key');
    await tester.pumpAndSettle();

    expect(_value(tester, 'assistant-api-key'), 'newly-typed-key');
  });

  testWidgets('Cancel and back stay disabled until a pending save finishes', (
    tester,
  ) async {
    final backend = MemoryStudioSettingsBackend();
    final storage = _DelayedWriteStorage();
    addTearDown(() {
      if (!storage.pending.isCompleted) storage.pending.complete();
    });
    final store = StudioAssistantSettingsStore(
      settingsBackend: backend,
      credentials: () async => storage,
    );
    final client = StudioAssistantClient(
      createClient: () => MockClient((_) async => http.Response('{}', 500)),
    );
    addTearDown(client.dispose);
    AssistantSettings? saved;
    await _openSettings(
      tester,
      store: store,
      client: client,
      onClosed: (result) => saved = result,
    );
    await _enter(tester, 'assistant-api-key', 'slow-keychain-write');
    await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
    await tester.pump();

    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
          .onPressed,
      isNull,
    );
    expect(backend.writes, 0);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('assistant-settings-dialog')),
      findsOneWidget,
    );
    expect(saved, isNull);

    storage.pending.complete();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('assistant-settings-dialog')),
      findsNothing,
    );
    expect(saved?.model, _initial.model);
    expect(backend.writes, 1);
    expect(await store.loadApiKey(_initial), 'slow-keychain-write');
  });

  testWidgets('keyless Ollama settings never open a credential store', (
    tester,
  ) async {
    var credentialCalls = 0;
    const config = AssistantSettings(
      providerId: 'ollama',
      model: 'local-model',
    );
    final backend = MemoryStudioSettingsBackend();
    final store = StudioAssistantSettingsStore(
      settingsBackend: backend,
      credentials: () async {
        credentialCalls++;
        throw StateError('The credential vault is locked.');
      },
    );
    final client = StudioAssistantClient(
      createClient: () => MockClient((_) async => http.Response('{}', 500)),
    );
    addTearDown(client.dispose);
    await _openSettings(tester, store: store, client: client, initial: config);
    expect(credentialCalls, 0);
    await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('assistant-settings-dialog')),
      findsNothing,
    );
    expect(credentialCalls, 0);
    expect((await store.load()).providerId, 'ollama');
    expect((await store.load()).usesApiKey, isFalse);
    expect(backend.writes, 1);
  });

  testWidgets(
    'removing an optional key wins over an unfinished saved-key load',
    (tester) async {
      const config = AssistantSettings(
        providerId: 'custom',
        baseUrl: 'https://gateway.example/v1',
        model: 'local-model',
        useApiKey: true,
      );
      final storage = _DelayedReadStorage()..delayNextRead = false;
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => storage,
      );
      await store.saveApiKey(config, 'optional-route-key');
      storage.delayNextRead = true;
      addTearDown(() {
        if (!storage.pending.isCompleted) storage.pending.complete(null);
      });
      final client = StudioAssistantClient(
        createClient: () => MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(client.dispose);
      await _openSettings(
        tester,
        store: store,
        client: client,
        initial: config,
        settle: false,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('assistant-save-settings')),
            )
            .onPressed,
        isNull,
      );
      final remove = find.widgetWithText(TextButton, 'Remove saved key');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      storage.pending.complete('optional-route-key');
      await tester.pumpAndSettle();

      expect(_value(tester, 'assistant-api-key'), isEmpty);
      expect(find.text('Saved key removed.'), findsOneWidget);
      expect(await store.loadApiKey(config), isNull);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('assistant-save-settings')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('assistant-save-settings')));
      await tester.pumpAndSettle();
      expect((await store.load()).usesApiKey, isFalse);
    },
  );

  for (final language in [StudioLanguage.de, StudioLanguage.ar]) {
    testWidgets('settings fit a narrow window in ${language.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => InMemorySecureStorage(),
      );
      final client = StudioAssistantClient(
        createClient: () => MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(client.dispose);

      await _openSettings(
        tester,
        store: store,
        client: client,
        language: language,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('assistant-output-limit')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('assistant-settings-dialog')))
            .right,
        lessThanOrEqualTo(320),
      );
      expect(
        find.byKey(const ValueKey('assistant-save-settings')).hitTestable(),
        findsOneWidget,
      );
    });
  }
}
