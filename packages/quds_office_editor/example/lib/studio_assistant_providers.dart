import 'studio_assistant_errors.dart';

export 'studio_assistant_errors.dart';

/// A provider preset. All presets use OpenAI-compatible Chat Completions;
/// model IDs are discovered from the user's account or entered manually.
///
/// This is an independent Dart implementation of the BYOK workflow used by
/// ExcelLLMAddin. No code or runtime dependency is shared with that project.
class AssistantProvider {
  const AssistantProvider({
    required this.id,
    required this.label,
    required this.defaultBaseUrl,
    this.requiresKey = true,
    this.documentationUrl = '',
    this.completionTokenLimit = false,
  });

  final String id;
  final String label;
  final String defaultBaseUrl;
  final bool requiresKey;
  final String documentationUrl;

  /// OpenAI reasoning models require max_completion_tokens. Other presets
  /// retain the broadly supported max_tokens field.
  final bool completionTokenLimit;
}

/// API roots verified against provider documentation on 2026-12-16. Keep
/// models out of this catalog: availability depends on the account and region.
const assistantProviders = <AssistantProvider>[
  AssistantProvider(
    id: 'nebius',
    label: 'Nebius',
    defaultBaseUrl: 'https://api.tokenfactory.nebius.com/v1',
    documentationUrl: 'https://dev.nebius.com/cookbook/first-agent-on-nebius',
  ),
  AssistantProvider(
    id: 'scaleway',
    label: 'Scaleway',
    defaultBaseUrl: 'https://api.scaleway.ai/v1',
    documentationUrl:
        'https://www.scaleway.com/en/docs/generative-apis/api-cli/using-generative-apis/',
  ),
  AssistantProvider(
    id: 'hetzner',
    label: 'Hetzner',
    defaultBaseUrl: 'https://inference.hetzner.com/v1',
    documentationUrl:
        'https://docs.hetzner.com/ai/inference-api/api-usage/text-generation/',
  ),
  AssistantProvider(
    id: 'openai',
    label: 'OpenAI',
    defaultBaseUrl: 'https://api.openai.com/v1',
    documentationUrl: 'https://platform.openai.com/docs/api-reference/chat',
    completionTokenLimit: true,
  ),
  AssistantProvider(
    id: 'mistral',
    label: 'Mistral',
    defaultBaseUrl: 'https://api.mistral.ai/v1',
    documentationUrl:
        'https://docs.mistral.ai/inference/conversations/chat-completion',
  ),
  AssistantProvider(
    id: 'openrouter',
    label: 'OpenRouter',
    defaultBaseUrl: 'https://openrouter.ai/api/v1',
    documentationUrl: 'https://openrouter.ai/docs/api/reference/overview',
  ),
  AssistantProvider(
    id: 'groq',
    label: 'Groq',
    defaultBaseUrl: 'https://api.groq.com/openai/v1',
    documentationUrl: 'https://console.groq.com/docs/openai',
  ),
  AssistantProvider(
    id: 'together',
    label: 'Together AI',
    defaultBaseUrl: 'https://api.together.ai/v1',
    documentationUrl:
        'https://docs.together.ai/docs/inference/openai-compatibility',
  ),
  AssistantProvider(
    id: 'cerebras',
    label: 'Cerebras',
    defaultBaseUrl: 'https://api.cerebras.ai/v1',
    documentationUrl: 'https://inference-docs.cerebras.ai/resources/openai',
  ),
  AssistantProvider(
    id: 'gemini',
    label: 'Google Gemini',
    defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    documentationUrl: 'https://ai.google.dev/gemini-api/docs/openai',
  ),
  AssistantProvider(
    id: 'cohere',
    label: 'Cohere',
    defaultBaseUrl: 'https://api.cohere.ai/compatibility/v1',
    documentationUrl: 'https://docs.cohere.com/docs/compatibility-api',
  ),
  AssistantProvider(
    id: 'huggingface',
    label: 'Hugging Face',
    defaultBaseUrl: 'https://router.huggingface.co/v1',
    documentationUrl: 'https://huggingface.co/docs/inference-providers/index',
  ),
  AssistantProvider(
    id: 'requesty',
    label: 'Requesty',
    defaultBaseUrl: 'https://router.requesty.ai/v1',
    documentationUrl: 'https://docs.requesty.ai/',
  ),
  AssistantProvider(
    id: 'ollama',
    label: 'Ollama (local)',
    defaultBaseUrl: 'http://localhost:11434/v1',
    requiresKey: false,
    documentationUrl: 'https://docs.ollama.com/api/openai-compatibility',
  ),
  AssistantProvider(
    id: 'custom',
    label: 'Custom OpenAI-compatible',
    defaultBaseUrl: '',
    requiresKey: false,
  ),
];

AssistantProvider? assistantProviderById(String id) {
  final normalized = id.trim().toLowerCase();
  for (final provider in assistantProviders) {
    if (provider.id == normalized) return provider;
  }
  return null;
}

/// Non-secret assistant preferences. API keys have a separate credential
/// store and cannot be serialized into this record or the current document.
class AssistantSettings {
  const AssistantSettings({
    this.providerId = 'nebius',
    this.baseUrl = '',
    this.model = '',
    this.maxOutputTokens = 8192,
    this.responseTimeoutSeconds = defaultResponseTimeoutSeconds,
    this.useApiKey,
    this.documentTools = true,
    this.webSearch = false,
    this.confirmWebSearch = true,
  });

  final String providerId;

  /// Empty uses the provider preset. Scaleway project-scoped URLs and a
  /// user's own OpenAI-compatible gateway can be entered here.
  final String baseUrl;
  final String model;
  final int maxOutputTokens;
  static const defaultResponseTimeoutSeconds = 180;

  /// Wall-clock limit for one model completion, including the response body.
  final int responseTimeoutSeconds;

  /// Whether an optional-key endpoint should authenticate. Required-key
  /// providers always authenticate. Keeping this non-secret choice separate
  /// lets a keyless local server work without opening any credential store.
  final bool? useApiKey;
  final bool documentTools;
  final bool webSearch;
  final bool confirmWebSearch;

  bool get usesApiKey => provider.requiresKey || (useApiKey ?? false);

  AssistantProvider get provider {
    final result = assistantProviderById(providerId);
    if (result == null) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Choose an assistant provider in Settings.',
      );
    }
    return result;
  }

  /// Normalized API root, without a trailing slash. Credential identity uses
  /// this whole URI, so a change of host, port, or project path uses a new key.
  Uri get effectiveBaseUri {
    final value = baseUrl.trim().isEmpty
        ? provider.defaultBaseUrl
        : baseUrl.trim();
    if (value.isEmpty || value.length > 2048) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Enter the provider API base URL in Settings.',
      );
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value)) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Use an API base URL without credentials, query parameters, or a fragment.',
      );
    }
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' && _isLoopback(uri.host))) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Use HTTPS for a remote provider. HTTP is allowed only for a local loopback server.',
      );
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if (path.endsWith('/chat/completions') || path.endsWith('/models')) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Enter the API base URL, without /chat/completions or /models.',
      );
    }
    return uri.replace(path: path).normalizePath();
  }

  Uri endpoint(String resource) => Uri.parse('$effectiveBaseUri/$resource');

  /// Validate before storage or network work. Model discovery deliberately
  /// does not require the user to know a model ID yet.
  void validate({bool requireModel = true}) {
    provider;
    effectiveBaseUri;
    if ((requireModel && model.trim().isEmpty) ||
        model.length > 1024 ||
        RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(model) ||
        _hasMalformedUtf16(model)) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Choose a text model or enter its model ID in Settings.',
      );
    }
    if (maxOutputTokens < 64 || maxOutputTokens > 65536) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Set the output limit between 64 and 65,536 tokens.',
      );
    }
    if (responseTimeoutSeconds < 15 || responseTimeoutSeconds > 900) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Set the model response timeout between 15 and 900 seconds.',
      );
    }
  }

  AssistantSettings copyWith({
    String? providerId,
    String? baseUrl,
    String? model,
    int? maxOutputTokens,
    int? responseTimeoutSeconds,
    bool? useApiKey,
    bool? documentTools,
    bool? webSearch,
    bool? confirmWebSearch,
  }) => AssistantSettings(
    providerId: providerId ?? this.providerId,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
    responseTimeoutSeconds:
        responseTimeoutSeconds ?? this.responseTimeoutSeconds,
    useApiKey: useApiKey ?? this.useApiKey,
    documentTools: documentTools ?? this.documentTools,
    webSearch: webSearch ?? this.webSearch,
    confirmWebSearch: confirmWebSearch ?? this.confirmWebSearch,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'providerId': providerId.trim().toLowerCase(),
    'baseUrl': baseUrl.trim(),
    'model': model.trim(),
    'maxOutputTokens': maxOutputTokens,
    'responseTimeoutSeconds': responseTimeoutSeconds,
    'useApiKey': usesApiKey,
    'documentTools': documentTools,
    'webSearch': webSearch,
    'confirmWebSearch': confirmWebSearch,
  };

  factory AssistantSettings.fromJson(Map<String, Object?> value) {
    if (value['version'] != 1 ||
        value['providerId'] is! String ||
        value['baseUrl'] is! String ||
        value['model'] is! String ||
        value['maxOutputTokens'] is! int ||
        (value['responseTimeoutSeconds'] != null &&
            value['responseTimeoutSeconds'] is! int) ||
        (value['documentTools'] != null && value['documentTools'] is! bool) ||
        (value['webSearch'] != null && value['webSearch'] is! bool) ||
        (value['confirmWebSearch'] != null &&
            value['confirmWebSearch'] is! bool) ||
        (value['useApiKey'] != null && value['useApiKey'] is! bool)) {
      throw const AssistantException(
        AssistantErrorCode.storage,
        'The saved assistant settings could not be read. Open Settings to configure them again.',
      );
    }
    final result = AssistantSettings(
      providerId: value['providerId'] as String,
      baseUrl: value['baseUrl'] as String,
      model: value['model'] as String,
      maxOutputTokens: value['maxOutputTokens'] as int,
      responseTimeoutSeconds:
          value['responseTimeoutSeconds'] as int? ??
          defaultResponseTimeoutSeconds,
      useApiKey: value['useApiKey'] as bool?,
      documentTools: value['documentTools'] as bool? ?? true,
      webSearch: value['webSearch'] as bool? ?? false,
      confirmWebSearch: value['confirmWebSearch'] as bool? ?? true,
    );
    result.validate(requireModel: false);
    return result;
  }
}

bool _hasMalformedUtf16(String value) {
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (index + 1 == value.length) return true;
      final next = value.codeUnitAt(++index);
      if (next < 0xdc00 || next > 0xdfff) return true;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return true;
    }
  }
  return false;
}

bool _isLoopback(String host) {
  if (host == 'localhost' || host == '::1' || host == '[::1]') return true;
  final parts = host.split('.');
  return parts.length == 4 &&
      parts.first == '127' &&
      parts.every((part) {
        final value = int.tryParse(part);
        return value != null && value >= 0 && value <= 255;
      });
}

/// Called for both model discovery and generation, before building headers.
/// A failed validation never echoes a key supplied by the user.
String validateAssistantApiKey(AssistantSettings settings, String apiKey) {
  // A stale or mistakenly supplied key must never be attached to a request
  // configured to run without authentication.
  if (!settings.usesApiKey) return '';
  final key = apiKey.trim();
  if (key.isEmpty) {
    throw const AssistantException(
      AssistantErrorCode.configuration,
      'Enter an API key for this provider in Settings.',
    );
  }
  if (key.length > 16384 || RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(key)) {
    throw const AssistantException(
      AssistantErrorCode.configuration,
      'The API key contains unsupported whitespace or is too long. Paste the key again.',
    );
  }
  return key;
}
