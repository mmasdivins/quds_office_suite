import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crispoffice_doc/crispoffice_device_policy.dart';
import 'package:http/http.dart' as http;

import 'studio_assistant_providers.dart';

export 'studio_assistant_providers.dart';

/// Cancellation shared by the panel, model discovery, and the HTTP request.
/// Cancellation aborts the request; it never becomes a partial answer.
class AssistantCancellationToken {
  bool _cancelled = false;
  final _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  void addListener(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void throwIfCancelled() {
    if (_cancelled) throw _cancelledException;
  }
}

const _cancelledException = AssistantException(
  AssistantErrorCode.cancelled,
  'The assistant request was cancelled.',
);

/// Usage reported by the provider. This is not a token estimate or a bill.
class AssistantUsage {
  const AssistantUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.totalTokens,
  });

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
}

/// A tool request is data only. This client never executes it. A host must
/// validate it against its advertised contracts and obtain edit approval.
class AssistantToolCall {
  AssistantToolCall({
    required this.id,
    required this.name,
    required Map<String, Object?> arguments,
  }) : arguments = Map<String, Object?>.unmodifiable(arguments);

  final String id;
  final String name;
  final Map<String, Object?> arguments;

  Map<String, Object?> toJson() => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': jsonEncode(arguments)},
  };
}

class AssistantResponse {
  const AssistantResponse({
    required this.text,
    this.toolCalls = const [],
    this.usage,
    this.finishReason,
    this.reportedModel,
  });

  final String text;
  final List<AssistantToolCall> toolCalls;
  final AssistantUsage? usage;
  final String? finishReason;

  /// Optional, bounded model identifier reported by the endpoint. This is
  /// unverified metadata, distinct from the model requested by the user.
  /// It is not replayed as conversation content.
  final String? reportedModel;

  /// Replay only the assistant's answer and tool requests. Provider-specific
  /// hidden reasoning is deliberately not retained or sent back.
  Map<String, Object?> toMessage() => {
    'role': 'assistant',
    'content': text.isEmpty && toolCalls.isNotEmpty ? null : text,
    if (toolCalls.isNotEmpty)
      'tool_calls': [for (final call in toolCalls) call.toJson()],
  };
}

/// BYOK Chat Completions transport for the Studio assistant.
///
/// Each operation owns its HTTP client. Redirects are refused, the whole
/// operation has a deadline, response bodies are bounded, and cancellation
/// or disposal closes outstanding work. There are no automatic billed retries.
/// Inject [createClient] to test without credentials or network access.
class StudioAssistantClient {
  StudioAssistantClient({
    http.Client Function()? createClient,
    Duration? requestTimeout,
    this.maxRequestBytes = 1024 * 1024,
    this.maxResponseBytes = 4 * 1024 * 1024,
  }) : _createClient = createClient ?? http.Client.new,
       _requestTimeoutOverride = requestTimeout {
    if ((requestTimeout != null && requestTimeout <= Duration.zero) ||
        maxRequestBytes < 1 ||
        maxResponseBytes < 1) {
      throw ArgumentError('Assistant transport limits must be positive.');
    }
  }

  final http.Client Function() _createClient;
  final Duration? _requestTimeoutOverride;
  Duration get requestTimeout =>
      _requestTimeoutOverride ?? const Duration(seconds: 90);
  final int maxRequestBytes;
  final int maxResponseBytes;
  final _active = <_AssistantRequest>{};
  bool _disposed = false;

  /// [messages] use Chat Completions roles and text content. [tools], when
  /// explicitly supplied, use OpenAI function envelopes (`type`, `function`).
  /// The host chooses the schemas for the active security and document scope.
  Future<AssistantResponse> complete({
    required AssistantSettings settings,
    required String apiKey,
    required List<Map<String, Object?>> messages,
    List<Map<String, Object?>> tools = const [],
    AssistantCancellationToken? cancellation,
  }) async {
    settings.validate();
    final key = validateAssistantApiKey(settings, apiKey);
    _validateMessages(messages);
    if (tools.length > 64) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'The assistant request contains too many tools.',
      );
    }
    final payload = <String, Object?>{
      'model': settings.model.trim(),
      'messages': messages,
      'stream': false,
      if (settings.provider.completionTokenLimit)
        'max_completion_tokens': settings.maxOutputTokens
      else
        'max_tokens': settings.maxOutputTokens,
      if (tools.isNotEmpty) 'tools': tools,
      if (tools.isNotEmpty) 'tool_choice': 'auto',
    };
    final data = await _send(
      method: 'POST',
      uri: settings.endpoint('chat/completions'),
      apiKey: key,
      payload: payload,
      cancellation: cancellation,
      modelTimeout: Duration(seconds: settings.responseTimeoutSeconds),
    );
    cancellation?.throwIfCancelled();
    return _parseCompletion(data, allowTools: tools.isNotEmpty);
  }

  Future<Map<String, Object?>> searchWeb({
    required String query,
    required String apiKey,
    required AssistantCancellationToken cancellation,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty || cleanQuery.length > 300) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'Use a search query of 1–300 characters.',
      );
    }
    final data = await _send(
      method: 'POST',
      uri: Uri.https('api.tavily.com', '/search'),
      apiKey: validateAssistantApiKey(
        const AssistantSettings(useApiKey: true),
        apiKey,
      ),
      payload: {
        'query': cleanQuery,
        'max_results': 5,
        'search_depth': 'basic',
        'include_answer': false,
        'include_raw_content': false,
      },
      cancellation: cancellation,
    );
    String clip(Object? value, int limit) =>
        value is String ? String.fromCharCodes(value.runes.take(limit)) : '';
    bool publicResultUrl(String url) {
      if (url.length > 2048) return false;
      final parsed = Uri.tryParse(url);
      return parsed != null &&
          parsed.userInfo.isEmpty &&
          parsed.host.isNotEmpty &&
          (parsed.scheme == 'http' || parsed.scheme == 'https');
    }

    final results = data['results'];
    if (results is! List<Object?>) {
      throw const AssistantException(
        AssistantErrorCode.invalidResponse,
        'The search service returned an invalid response.',
      );
    }
    return {
      'results': [
        for (final item in results.whereType<Map<String, Object?>>().take(5))
          if (item['url'] case final String url when publicResultUrl(url))
            {
              'url': url,
              'title': clip(item['title'], 200),
              'content': clip(item['content'], 900),
            },
      ],
    };
  }

  /// Model listing authenticates the connection without transmitting any
  /// document content. Providers may list non-text models too; the user can
  /// always enter a text model ID manually if discovery is unavailable.
  Future<List<String>> listModels({
    required AssistantSettings settings,
    required String apiKey,
    AssistantCancellationToken? cancellation,
  }) async {
    settings.validate(requireModel: false);
    final key = validateAssistantApiKey(settings, apiKey);
    final data = await _send(
      method: 'GET',
      uri: settings.endpoint('models'),
      apiKey: key,
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    final models = data['data'];
    if (models is! List<Object?> || models.length > 20000) {
      throw const AssistantException(
        AssistantErrorCode.invalidResponse,
        'This endpoint did not return a model list. Enter a text model ID manually.',
      );
    }
    final ids = <String>{};
    for (final entry in models) {
      if (entry is! Map<String, Object?>) continue;
      final id = entry['id'];
      if (id is String &&
          id.trim().isNotEmpty &&
          id.length <= 1024 &&
          !RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) {
        ids.add(id.trim());
      }
    }
    return ids.toList()..sort();
  }

  Future<Map<String, Object?>> _send({
    required String method,
    required Uri uri,
    required String apiKey,
    Map<String, Object?>? payload,
    AssistantCancellationToken? cancellation,
    Duration? modelTimeout,
  }) async {
    if (crispOfficeAiAndMcpRestricted) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'AI and MCP are disabled by your device administrator.',
      );
    }
    if (_disposed) throw _cancelledException;
    cancellation?.throwIfCancelled();
    final timeout = _requestTimeoutOverride ?? modelTimeout ?? requestTimeout;
    final bytes = payload == null ? null : _encodeRequest(payload);
    _AssistantRequest? operation;
    void cancel() => operation?.stop(_cancelledException);

    try {
      final request = operation = _AssistantRequest(_createClient());
      _active.add(request);
      cancellation?.addListener(cancel);
      cancellation?.throwIfCancelled();
      final outbound =
          http.AbortableRequest(
              method,
              uri,
              abortTrigger: request.aborted.future,
            )
            ..followRedirects = false
            ..maxRedirects = 0
            ..headers.addAll({
              'Accept': 'application/json',
              if (bytes != null) 'Content-Type': 'application/json',
              if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
            });
      if (bytes != null) outbound.bodyBytes = bytes;
      return await Future.any<Map<String, Object?>>([
        _read(request, outbound),
        request.stopped.future.then<Map<String, Object?>>((error) {
          throw error;
        }),
      ]).timeout(
        timeout,
        onTimeout: () {
          final error = AssistantException(
            AssistantErrorCode.timeout,
            modelTimeout == null
                ? 'The request timed out. Try again.'
                : 'Studio stopped waiting after ${timeout.inSeconds} seconds. '
                      'Choose a faster model or increase Model response timeout in Assistant settings.',
          );
          request.stop(error);
          throw error;
        },
      );
    } on AssistantException {
      rethrow;
    } on Object {
      // Transport exceptions can contain URLs, request headers and response
      // bodies. Never forward their text to the panel, diagnostics, or logs.
      if (_disposed || cancellation?.isCancelled == true) {
        throw _cancelledException;
      }
      throw const AssistantException(
        AssistantErrorCode.network,
        'Could not reach the provider. Check the connection and API URL. In a browser, the endpoint must allow CORS.',
      );
    } finally {
      cancellation?.removeListener(cancel);
      if (operation != null) {
        _active.remove(operation);
        operation.close();
      }
    }
  }

  List<int> _encodeRequest(Map<String, Object?> payload) {
    final String encoded;
    try {
      encoded = jsonEncode(payload);
    } on Object {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'The assistant request contains unsupported data.',
      );
    }
    if (encoded.length > maxRequestBytes) throw _requestTooLarge;
    final bytes = utf8.encode(encoded);
    if (bytes.length > maxRequestBytes) throw _requestTooLarge;
    return bytes;
  }

  Future<Map<String, Object?>> _read(
    _AssistantRequest operation,
    http.BaseRequest outbound,
  ) async {
    final response = await operation.client.send(outbound);
    if (operation.isClosed) throw _cancelledException;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _httpError(response.statusCode);
    }
    if ((response.contentLength ?? 0) > maxResponseBytes) {
      throw _responseTooLarge;
    }
    final reader = operation.reader = StreamIterator(response.stream);
    final bytes = BytesBuilder(copy: false);
    while (await reader.moveNext()) {
      if (operation.isClosed) throw _cancelledException;
      if (bytes.length + reader.current.length > maxResponseBytes) {
        throw _responseTooLarge;
      }
      bytes.add(reader.current);
    }
    if (operation.isClosed) throw _cancelledException;
    try {
      final Object? decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is Map<String, Object?>) {
        if (decoded['error'] != null) {
          throw const AssistantException(
            AssistantErrorCode.provider,
            'The provider could not complete this request. Check the selected model and account access.',
          );
        }
        return decoded;
      }
    } on FormatException {
      // A malformed body may contain credentials or document text. Drop it.
    }
    throw const AssistantException(
      AssistantErrorCode.invalidResponse,
      'The provider returned an invalid response. Check that the API URL supports Chat Completions.',
    );
  }

  /// Abort every in-flight operation. A disposed client cannot be reused.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final operation in _active.toList()) {
      operation.stop(_cancelledException);
    }
    _active.clear();
  }
}

const _requestTooLarge = AssistantException(
  AssistantErrorCode.requestTooLarge,
  'The request is too large. Select a smaller passage or clear the conversation.',
);
const _responseTooLarge = AssistantException(
  AssistantErrorCode.responseTooLarge,
  'The provider response was too large. Request a shorter answer.',
);

void _validateMessages(List<Map<String, Object?>> messages) {
  const roles = {'system', 'developer', 'user', 'assistant', 'tool'};
  if (messages.isEmpty || messages.length > 256) {
    throw const AssistantException(
      AssistantErrorCode.configuration,
      'Enter a request, or start a new conversation if this one is too long.',
    );
  }
  for (final message in messages) {
    if (!roles.contains(message['role']) ||
        (message['content'] is! String &&
            !(message['role'] == 'assistant' &&
                message['content'] == null &&
                message['tool_calls'] is List<Object?>))) {
      throw const AssistantException(
        AssistantErrorCode.configuration,
        'The assistant conversation contains an unsupported message.',
      );
    }
  }
}

AssistantException _httpError(int status) {
  final (code, message) = switch (status) {
    401 || 403 => (
      AssistantErrorCode.authentication,
      'The provider rejected the API key or model access. Check the key and permissions in Settings.',
    ),
    402 || 429 => (
      AssistantErrorCode.quota,
      'The provider reported a rate or billing limit. Check your account quota and try again later.',
    ),
    408 || 504 => (
      AssistantErrorCode.timeout,
      'The provider or its gateway ended the request before Studio received a reply. Try a faster model or a smaller request.',
    ),
    404 => (
      AssistantErrorCode.provider,
      'The API endpoint or model was not found. Check the base URL and model ID in Settings.',
    ),
    >= 300 && < 400 => (
      AssistantErrorCode.configuration,
      'The provider redirected the request. Enter its current API base URL in Settings.',
    ),
    >= 500 => (
      AssistantErrorCode.provider,
      'The provider is temporarily unavailable. Try again later.',
    ),
    _ => (
      AssistantErrorCode.provider,
      'The provider could not process this request. Check the model, output limit, and API URL in Settings.',
    ),
  };
  return AssistantException(code, message, statusCode: status);
}

AssistantResponse _parseCompletion(
  Map<String, Object?> data, {
  required bool allowTools,
}) {
  final choices = data['choices'];
  if (choices is! List<Object?> ||
      choices.isEmpty ||
      choices.first is! Map<String, Object?>) {
    throw _invalidCompletion;
  }
  final choice = choices.first as Map<String, Object?>;
  final message = choice['message'];
  if (message is! Map<String, Object?> || message['role'] != 'assistant') {
    throw _invalidCompletion;
  }
  final reason = choice['finish_reason'];
  if (reason == 'length') {
    throw const AssistantException(
      AssistantErrorCode.outputLimit,
      'The response reached the output limit. Increase the limit in Settings or request a shorter passage.',
    );
  }
  if (reason == 'content_filter') {
    throw const AssistantException(
      AssistantErrorCode.provider,
      'The provider could not produce an answer for this request. Try rewording it.',
    );
  }
  final rawCalls = message['tool_calls'];
  if (rawCalls != null && rawCalls is! List<Object?>) {
    throw _invalidCompletion;
  }
  final calls = rawCalls as List<Object?>? ?? const <Object?>[];
  if (calls.length > 64 || (!allowTools && calls.isNotEmpty)) {
    throw const AssistantException(
      AssistantErrorCode.invalidResponse,
      'The provider returned an unsupported tool request. Choose a text response model and try again.',
    );
  }
  final toolCalls = <AssistantToolCall>[];
  final ids = <String>{};
  for (final entry in calls) {
    if (entry is! Map<String, Object?>) throw _invalidCompletion;
    final id = entry['id'];
    final function = entry['function'];
    if (entry['type'] != 'function' ||
        id is! String ||
        id.isEmpty ||
        id.length > 1024 ||
        !ids.add(id) ||
        function is! Map<String, Object?>) {
      throw _invalidCompletion;
    }
    final name = function['name'];
    if (name is! String || name.isEmpty || name.length > 256) {
      throw _invalidCompletion;
    }
    Object? arguments = function['arguments'];
    if (arguments is String) {
      try {
        arguments = jsonDecode(arguments);
      } on FormatException {
        throw _invalidCompletion;
      }
    }
    if (arguments is! Map<String, Object?>) throw _invalidCompletion;
    toolCalls.add(AssistantToolCall(id: id, name: name, arguments: arguments));
  }
  final text = _textContent(message['content']);
  if (text.trim().isEmpty && toolCalls.isEmpty) throw _invalidCompletion;
  return AssistantResponse(
    text: text,
    toolCalls: List<AssistantToolCall>.unmodifiable(toolCalls),
    usage: _usage(data['usage']),
    finishReason: reason is String ? reason : null,
    reportedModel: _reportedModel(data['model']),
  );
}

String? _reportedModel(Object? value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 1024 ||
      RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(value)) {
    return null;
  }
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (index + 1 == value.length) return null;
      final next = value.codeUnitAt(++index);
      if (next < 0xdc00 || next > 0xdfff) return null;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return null;
    }
  }
  return value.trim();
}

const _invalidCompletion = AssistantException(
  AssistantErrorCode.invalidResponse,
  'The provider did not return a usable text answer. Check that the selected model supports text chat.',
);

String _textContent(Object? content) {
  if (content == null) return '';
  if (content is String) return content;
  if (content is! List<Object?>) throw _invalidCompletion;
  final text = StringBuffer();
  for (final part in content) {
    if (part is! Map<String, Object?>) throw _invalidCompletion;
    if (part['type'] == 'text' || part['type'] == 'output_text') {
      final value = part['text'];
      if (value is! String) throw _invalidCompletion;
      text.write(value);
    }
  }
  return text.toString();
}

AssistantUsage? _usage(Object? value) {
  if (value is! Map<String, Object?>) return null;
  int count(String key) {
    final count = value[key];
    return count is int && count >= 0 ? count : 0;
  }

  final prompt = count('prompt_tokens');
  final completion = count('completion_tokens');
  final total = count('total_tokens');
  return AssistantUsage(
    promptTokens: prompt,
    completionTokens: completion,
    totalTokens: total == 0 ? prompt + completion : total,
  );
}

class _AssistantRequest {
  _AssistantRequest(this.client);

  final http.Client client;
  final aborted = Completer<void>();
  final stopped = Completer<AssistantException>();
  StreamIterator<List<int>>? reader;
  bool isClosed = false;

  void stop(AssistantException error) {
    if (!stopped.isCompleted) stopped.complete(error);
    close();
  }

  void close() {
    if (isClosed) return;
    isClosed = true;
    if (!aborted.isCompleted) aborted.complete();
    unawaited(_cancelReader());
    try {
      client.close();
    } on Object {
      // Cleanup errors must not leak transport diagnostics or hide the result.
    }
  }

  Future<void> _cancelReader() async {
    try {
      await reader?.cancel();
    } on Object {
      // A closed/failed response stream needs no further work.
    }
  }
}
