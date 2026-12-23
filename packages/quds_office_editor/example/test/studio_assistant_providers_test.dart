import 'package:flutter_test/flutter_test.dart';

import 'package:quds_office_studio/studio_assistant_providers.dart';

void main() {
  test(
    'includes verified Nebius, Scaleway and Hetzner managed API presets',
    () {
      expect(
        assistantProviderById('nebius')?.defaultBaseUrl,
        'https://api.tokenfactory.nebius.com/v1',
      );
      expect(
        assistantProviderById('scaleway')?.defaultBaseUrl,
        'https://api.scaleway.ai/v1',
      );
      expect(
        assistantProviderById('hetzner')?.defaultBaseUrl,
        'https://inference.hetzner.com/v1',
      );
      expect(
        assistantProviderById('together')?.defaultBaseUrl,
        'https://api.together.ai/v1',
      );
      expect(assistantProviderById(' HETZNER ')?.requiresKey, isTrue);
      expect(assistantProviderById('not-a-provider'), isNull);
      expect(
        assistantProviders.map((provider) => provider.id).toSet().length,
        assistantProviders.length,
      );
    },
  );

  test('permits HTTPS and precise loopback HTTP roots', () {
    for (final url in [
      'https://my-provider.example/v1',
      'http://localhost:11434/v1',
      'http://127.0.0.1:8080/v1',
      'http://127.0.0.2:8080/v1',
      'http://[::1]:11434/v1',
    ]) {
      final settings = AssistantSettings(
        providerId: 'custom',
        baseUrl: url,
        model: 'text',
      );
      expect(settings.validate, returnsNormally, reason: url);
    }
  });

  test(
    'rejects cleartext remote APIs, misleading loopback hosts, and URL secrets',
    () {
      for (final url in [
        'http://provider.example/v1',
        'http://192.168.1.5:11434/v1',
        'http://localhost.evil.example/v1',
        'http://127.0.0.1.evil.example/v1',
        'http://localhost@evil.example/v1',
        'https://name:secret@example.test/v1',
        'https://example.test/v1?key=secret',
        'https://example.test/v1?',
        'https://example.test/v1#secret',
        '//example.test/v1',
        'file:///tmp/api',
        'https://example.test/v1/chat/completions',
        'https://example.test/v1/models',
      ]) {
        final settings = AssistantSettings(
          providerId: 'custom',
          baseUrl: url,
          model: 'text',
        );
        expect(
          settings.validate,
          throwsA(isA<AssistantException>()),
          reason: url,
        );
      }
    },
  );

  test('allows model discovery before a model is configured', () {
    const settings = AssistantSettings();
    expect(() => settings.validate(requireModel: false), returnsNormally);
    expect(settings.validate, throwsA(isA<AssistantException>()));
  });

  test(
    'optional authentication choice persists without disabling required keys',
    () {
      const keyless = AssistantSettings(
        providerId: 'ollama',
        model: 'local-model',
      );
      expect(keyless.usesApiKey, isFalse);
      expect(keyless.toJson()['useApiKey'], isFalse);
      final authenticated = keyless.copyWith(useApiKey: true);
      expect(
        AssistantSettings.fromJson(authenticated.toJson()).usesApiKey,
        isTrue,
      );
      expect(
        const AssistantSettings(
          providerId: 'hetzner',
          useApiKey: false,
        ).usesApiKey,
        isTrue,
      );
      final earlier = keyless.toJson()..remove('useApiKey');
      expect(AssistantSettings.fromJson(earlier).usesApiKey, isFalse);
      earlier['providerId'] = 'hetzner';
      earlier['baseUrl'] = '';
      expect(AssistantSettings.fromJson(earlier).usesApiKey, isTrue);
    },
  );

  test(
    'rejects invalid output budgets and control characters without echoing input',
    () {
      for (final settings in [
        const AssistantSettings(model: 'text', maxOutputTokens: 0),
        const AssistantSettings(model: 'text', maxOutputTokens: 65537),
        const AssistantSettings(model: 'private\nmodel'),
      ]) {
        expect(settings.validate, throwsA(isA<AssistantException>()));
      }
      expect(
        () => validateAssistantApiKey(
          const AssistantSettings(),
          'secret\r\nAuthorization: other',
        ),
        throwsA(
          isA<AssistantException>().having(
            (error) => error.message,
            'message',
            isNot(contains('secret')),
          ),
        ),
      );
    },
  );

  test(
    'rejects C1 controls and malformed Unicode model IDs before saving or sending',
    () {
      for (final model in [
        'PRIVATE_MODEL\u0080id',
        'PRIVATE_MODEL\u0085id',
        'PRIVATE_MODEL\u009fid',
        'PRIVATE_MODEL\ud800',
        'PRIVATE_MODEL\udc00',
        'PRIVATE_MODEL\ud800x',
        'PRIVATE_MODEL\ud800\ud800',
        List.filled(1025, 'm').join(),
      ]) {
        final settings = AssistantSettings(model: model);
        final sanitized = throwsA(
          isA<AssistantException>().having(
            (error) => error.message,
            'message',
            isNot(contains('PRIVATE_MODEL')),
          ),
        );
        expect(settings.validate, sanitized);
        expect(() => settings.validate(requireModel: false), sanitized);
        expect(() => AssistantSettings.fromJson(settings.toJson()), sanitized);
      }
    },
  );

  test('accepts valid Unicode and the bounded model length', () {
    for (final model in [
      'provider/模型-🖋',
      ' provider/model ',
      List.filled(1024, 'm').join(),
    ]) {
      final settings = AssistantSettings(model: model);
      expect(settings.validate, returnsNormally);
      expect(AssistantSettings.fromJson(settings.toJson()).model, model.trim());
    }
  });

  test(
    'local provider needs no key and known fields round-trip without secrets',
    () {
      const settings = AssistantSettings(
        providerId: 'ollama',
        model: 'local-model',
      );
      expect(validateAssistantApiKey(settings, ''), '');
      expect(
        AssistantSettings.fromJson(settings.toJson()).toJson(),
        settings.toJson(),
      );
      expect(settings.toJson(), isNot(contains('apiKey')));
    },
  );
}
