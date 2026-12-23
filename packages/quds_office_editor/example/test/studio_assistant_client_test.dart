import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:quds_office_studio/studio_assistant_client.dart';

const _settings = AssistantSettings(model: 'account/text-model');
const _messages = <Map<String, Object?>>[
  {'role': 'system', 'content': 'Help with the selected passage.'},
  {'role': 'user', 'content': 'Improve: Grüße aus Tübingen.'},
];

Matcher _error(AssistantErrorCode code) =>
    isA<AssistantException>().having((error) => error.code, 'code', code);

http.Response _json(Object? value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _answer({
  Object? content = 'Herzliche Grüße aus Tübingen.',
  String finish = 'stop',
}) => {
  'choices': [
    {
      'finish_reason': finish,
      'message': {'role': 'assistant', 'content': content},
    },
  ],
  'usage': {'prompt_tokens': 20, 'completion_tokens': 10, 'total_tokens': 30},
};

void main() {
  group('document text generation', () {
    test(
      'sends BYOK request to the selected API and preserves Unicode',
      () async {
        var requests = 0;
        final transport = MockClient((request) async {
          requests++;
          expect(
            request.url.toString(),
            'https://api.tokenfactory.nebius.com/v1/chat/completions',
          );
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], 'Bearer unit-test-key');
          expect(request.followRedirects, isFalse);
          expect(request.maxRedirects, 0);
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['model'], 'account/text-model');
          expect(body['messages'], _messages);
          expect(body['max_tokens'], 8192);
          expect(body['stream'], isFalse);
          expect(body, isNot(contains('tools')));
          expect(body, isNot(contains('apiKey')));
          return _json(_answer());
        });
        final client = StudioAssistantClient(createClient: () => transport);
        addTearDown(client.dispose);
        final answer = await client.complete(
          settings: _settings,
          apiKey: 'unit-test-key',
          messages: _messages,
        );
        expect(answer.text, 'Herzliche Grüße aus Tübingen.');
        expect(answer.usage?.totalTokens, 30);
        expect(answer.toolCalls, isEmpty);
        expect(requests, 1);
      },
    );

    test(
      'OpenAI uses a completion token budget without sampling overrides',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient((r) async {
            final body = jsonDecode(r.body) as Map<String, Object?>;
            expect(body['max_completion_tokens'], 4096);
            expect(body, isNot(contains('max_tokens')));
            expect(body, isNot(contains('temperature')));
            return _json(_answer());
          }),
        );
        addTearDown(client.dispose);
        await client.complete(
          settings: _settings.copyWith(
            providerId: 'openai',
            maxOutputTokens: 4096,
          ),
          apiKey: 'unit-test-key',
          messages: _messages,
        );
      },
    );

    test(
      'local Ollama uses the compatible API without a fabricated key',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient((r) async {
            expect(
              r.url.toString(),
              'http://localhost:11434/v1/chat/completions',
            );
            expect(r.headers, isNot(contains('Authorization')));
            return _json(_answer());
          }),
        );
        addTearDown(client.dispose);
        expect(
          (await client.complete(
            settings: _settings.copyWith(providerId: 'ollama'),
            apiKey: '',
            messages: _messages,
          )).text,
          isNotEmpty,
        );
      },
    );

    test('reads text chunks and omits provider reasoning', () async {
      final client = StudioAssistantClient(
        createClient: () => MockClient(
          (_) async => _json(
            _answer(
              content: [
                {
                  'type': 'thinking',
                  'thinking': 'Do not expose internal reasoning.',
                },
                {'type': 'text', 'text': 'A clearer '},
                {'type': 'text', 'text': 'sentence.'},
              ],
            ),
          ),
        ),
      );
      addTearDown(client.dispose);
      final result = await client.complete(
        settings: _settings,
        apiKey: 'unit-test-key',
        messages: _messages,
      );
      expect(result.text, 'A clearer sentence.');
      expect(
        jsonEncode(result.toMessage()),
        isNot(contains('internal reasoning')),
      );
    });

    test('retains a bounded reported model without replaying it', () async {
      final client = StudioAssistantClient(
        createClient: () => MockClient(
          (_) async =>
              _json(_answer()..['model'] = ' provider/model-revision '),
        ),
      );
      addTearDown(client.dispose);
      final result = await client.complete(
        settings: _settings,
        apiKey: 'unit-test-key',
        messages: _messages,
      );
      expect(result.reportedModel, 'provider/model-revision');
      expect(result.toMessage().containsKey('model'), isFalse);
      expect(jsonEncode(result.toMessage()), isNot(contains('model-revision')));
    });

    test(
      'invalid optional model metadata does not discard the answer',
      () async {
        final invalid = <Object?>[
          null,
          '',
          '   ',
          42,
          {'id': 'untrusted-model'},
          ['untrusted-model'],
          'model\nspoofed label',
          'model\u0085spoofed label',
          'model\ud800',
          'model\udc00',
          'model\ud800x',
          List.filled(1025, 'm').join(),
        ];
        for (final value in invalid) {
          final client = StudioAssistantClient(
            createClient: () =>
                MockClient((_) async => _json(_answer()..['model'] = value)),
          );
          try {
            final result = await client.complete(
              settings: _settings,
              apiKey: 'unit-test-key',
              messages: _messages,
            );
            expect(result.text, 'Herzliche Grüße aus Tübingen.');
            expect(result.reportedModel, isNull);
          } finally {
            client.dispose();
          }
        }
      },
    );

    test(
      'keyless custom requests ignore accidentally supplied credentials',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient((request) async {
            expect(request.headers, isNot(contains('Authorization')));
            return request.method == 'GET'
                ? _json({
                    'data': [
                      {'id': 'local-model'},
                    ],
                  })
                : _json(_answer());
          }),
        );
        addTearDown(client.dispose);
        const settings = AssistantSettings(
          providerId: 'custom',
          baseUrl: 'http://localhost:1234/v1',
          model: 'local-model',
          useApiKey: false,
        );
        await client.complete(
          settings: settings,
          apiKey: 'accidentally-supplied-secret',
          messages: _messages,
        );
        expect(
          await client.listModels(
            settings: settings,
            apiKey: 'accidentally-supplied-secret',
          ),
          ['local-model'],
        );
      },
    );

    test(
      'optional authentication is explicit and still requires its saved key',
      () async {
        var requests = 0;
        final client = StudioAssistantClient(
          createClient: () => MockClient((request) async {
            requests++;
            expect(request.headers['Authorization'], 'Bearer self-hosted-key');
            return _json(_answer());
          }),
        );
        addTearDown(client.dispose);
        const settings = AssistantSettings(
          providerId: 'custom',
          baseUrl: 'https://my-endpoint.example/v1',
          model: 'text-model',
          useApiKey: true,
        );
        await expectLater(
          client.complete(settings: settings, apiKey: '', messages: _messages),
          throwsA(_error(AssistantErrorCode.configuration)),
        );
        expect(requests, 0);
        await client.complete(
          settings: settings,
          apiKey: 'self-hosted-key',
          messages: _messages,
        );
        expect(requests, 1);
      },
    );

    test(
      'does not present truncated output as a finished document edit',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient(
            (_) async => _json(
              _answer(content: 'Incomplete replacement', finish: 'length'),
            ),
          ),
        );
        addTearDown(client.dispose);
        await expectLater(
          client.complete(
            settings: _settings,
            apiKey: 'key',
            messages: _messages,
          ),
          throwsA(_error(AssistantErrorCode.outputLimit)),
        );
      },
    );

    test(
      'unexpected tool calls are rejected when no tools were offered',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient((_) async => _json(_toolAnswer())),
        );
        addTearDown(client.dispose);
        await expectLater(
          client.complete(
            settings: _settings,
            apiKey: 'key',
            messages: _messages,
          ),
          throwsA(_error(AssistantErrorCode.invalidResponse)),
        );
      },
    );

    test('explicit tool calls are parsed as data without execution', () async {
      final client = StudioAssistantClient(
        createClient: () => MockClient((r) async {
          final request = jsonDecode(r.body) as Map<String, Object?>;
          expect(request['tool_choice'], 'auto');
          return _json(_toolAnswer());
        }),
      );
      addTearDown(client.dispose);
      final response = await client.complete(
        settings: _settings,
        apiKey: 'key',
        messages: _messages,
        tools: const [
          {
            'type': 'function',
            'function': {
              'name': 'document_query',
              'description': 'Read document text.',
              'parameters': {'type': 'object'},
            },
          },
        ],
      );
      expect(response.text, isEmpty);
      expect(response.toolCalls.single.name, 'document_query');
      expect(response.toolCalls.single.arguments, {'kind': 'text'});
      final message = response.toMessage();
      expect(message['role'], 'assistant');
      expect(message['tool_calls'], hasLength(1));
    });

    test(
      'rejects invalid completion shapes without showing their body',
      () async {
        for (final body in <Object?>[
          [],
          {'choices': []},
          _answer(content: 17),
          _answer(content: ''),
          {
            'error': {'message': 'key=private-document-and-token'},
          },
        ]) {
          final client = StudioAssistantClient(
            createClient: () => MockClient((_) async => _json(body)),
          );
          try {
            await client.complete(
              settings: _settings,
              apiKey: 'key',
              messages: _messages,
            );
            fail('An invalid response must not be accepted.');
          } on AssistantException catch (error) {
            expect(
              error.toString(),
              isNot(contains('private-document-and-token')),
            );
          } finally {
            client.dispose();
          }
        }
      },
    );
  });

  group('provider and network failures', () {
    test('does not start a request without a required key or model', () async {
      var created = 0;
      final client = StudioAssistantClient(
        createClient: () {
          created++;
          return MockClient((_) async => _json(_answer()));
        },
      );
      addTearDown(client.dispose);
      await expectLater(
        client.complete(settings: _settings, apiKey: '', messages: _messages),
        throwsA(_error(AssistantErrorCode.configuration)),
      );
      await expectLater(
        client.complete(
          settings: const AssistantSettings(),
          apiKey: 'key',
          messages: _messages,
        ),
        throwsA(_error(AssistantErrorCode.configuration)),
      );
      expect(created, 0);
    });

    test(
      'auth, quota, redirect and service failures are sanitized and not retried',
      () async {
        for (final entry in {
          401: AssistantErrorCode.authentication,
          403: AssistantErrorCode.authentication,
          429: AssistantErrorCode.quota,
          302: AssistantErrorCode.configuration,
          503: AssistantErrorCode.provider,
          408: AssistantErrorCode.timeout,
          504: AssistantErrorCode.timeout,
        }.entries) {
          var requests = 0;
          final client = StudioAssistantClient(
            createClient: () => MockClient((_) async {
              requests++;
              return http.Response('echoed-key-and-document', entry.key);
            }),
          );
          try {
            await client.complete(
              settings: _settings,
              apiKey: 'key',
              messages: _messages,
            );
            fail('Expected an HTTP failure.');
          } on AssistantException catch (error) {
            expect(error.code, entry.value);
            expect(error.statusCode, entry.key);
            expect(
              error.toString(),
              isNot(contains('echoed-key-and-document')),
            );
          } finally {
            client.dispose();
          }
          expect(requests, 1);
        }
      },
    );

    test('transport exception text cannot leak into UI diagnostics', () async {
      final client = StudioAssistantClient(
        createClient: () => MockClient((_) async {
          throw StateError(
            'Authorization: Bearer super-secret; body=private-document',
          );
        }),
      );
      addTearDown(client.dispose);
      try {
        await client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: _messages,
        );
        fail('Expected a network failure.');
      } on AssistantException catch (error) {
        expect(error.code, AssistantErrorCode.network);
        expect(error.toString(), isNot(contains('super-secret')));
        expect(error.toString(), isNot(contains('private-document')));
      }
    });

    test('bounds request UTF-8 bytes before opening a client', () async {
      var opened = false;
      final client = StudioAssistantClient(
        maxRequestBytes: 180,
        createClient: () {
          opened = true;
          return MockClient((_) async => _json(_answer()));
        },
      );
      addTearDown(client.dispose);
      await expectLater(
        client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: [
            {'role': 'user', 'content': List.filled(80, '漢').join()},
          ],
        ),
        throwsA(_error(AssistantErrorCode.requestTooLarge)),
      );
      expect(opened, isFalse);
    });

    test(
      'bounds an unknown-length response while reading and closes it',
      () async {
        final transport = _ControlledClient(
          (_) async => http.StreamedResponse(
            Stream.fromIterable([
              List<int>.filled(30, 65),
              List<int>.filled(30, 66),
            ]),
            200,
          ),
        );
        final client = StudioAssistantClient(
          createClient: () => transport,
          maxResponseBytes: 40,
        );
        addTearDown(client.dispose);
        await expectLater(
          client.complete(
            settings: _settings,
            apiKey: 'key',
            messages: _messages,
          ),
          throwsA(_error(AssistantErrorCode.responseTooLarge)),
        );
        expect(transport.closed, isTrue);
      },
    );

    test('cancel before send performs no network work', () async {
      final cancellation = AssistantCancellationToken()..cancel();
      var opened = false;
      final client = StudioAssistantClient(
        createClient: () {
          opened = true;
          return MockClient((_) async => _json(_answer()));
        },
      );
      addTearDown(client.dispose);
      await expectLater(
        client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: _messages,
          cancellation: cancellation,
        ),
        throwsA(_error(AssistantErrorCode.cancelled)),
      );
      expect(opened, isFalse);
    });

    test(
      'cancellation interrupts a stalled send and closes the client',
      () async {
        final pending = Completer<http.StreamedResponse>();
        final started = Completer<void>();
        final transport = _ControlledClient((request) {
          expect(request, isA<http.AbortableRequest>());
          started.complete();
          return pending.future;
        });
        final client = StudioAssistantClient(createClient: () => transport);
        addTearDown(client.dispose);
        final cancellation = AssistantCancellationToken();
        final completion = expectLater(
          client.complete(
            settings: _settings,
            apiKey: 'key',
            messages: _messages,
            cancellation: cancellation,
          ),
          throwsA(_error(AssistantErrorCode.cancelled)),
        );
        await started.future;
        cancellation.cancel();
        await completion;
        expect(transport.closed, isTrue);
        pending.complete(
          http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(_answer()))),
            200,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      },
    );

    test('cancellation interrupts a stalled response body', () async {
      final streamCancelled = Completer<void>();
      final body = StreamController<List<int>>(
        onCancel: () => streamCancelled.complete(),
      );
      final transport = _ControlledClient(
        (_) async => http.StreamedResponse(body.stream, 200),
      );
      final client = StudioAssistantClient(createClient: () => transport);
      addTearDown(client.dispose);
      final cancellation = AssistantCancellationToken();
      final completion = expectLater(
        client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: _messages,
          cancellation: cancellation,
        ),
        throwsA(_error(AssistantErrorCode.cancelled)),
      );
      await Future<void>.delayed(Duration.zero);
      body.add(utf8.encode('{"choices":'));
      cancellation.cancel();
      await completion;
      await streamCancelled.future;
      expect(transport.closed, isTrue);
      await body.close();
    });

    for (final (settings, seconds) in [
      (_settings, 180),
      (_settings.copyWith(responseTimeoutSeconds: 45), 45),
    ]) {
      testWidgets('a model call waits up to $seconds seconds', (tester) async {
        final pending = Completer<http.StreamedResponse>();
        final transport = _ControlledClient((_) => pending.future);
        final client = StudioAssistantClient(createClient: () => transport);
        addTearDown(client.dispose);
        final completion = expectLater(
          client.complete(
            settings: settings,
            apiKey: 'key',
            messages: _messages,
          ),
          throwsA(
            isA<AssistantException>()
                .having(
                  (error) => error.code,
                  'code',
                  AssistantErrorCode.timeout,
                )
                .having(
                  (error) => error.message,
                  'message',
                  contains('$seconds seconds'),
                ),
          ),
        );
        await tester.pump(Duration(seconds: seconds - 1));
        expect(transport.closed, isFalse);
        await tester.pump(const Duration(seconds: 1));
        await completion;
        expect(transport.closed, isTrue);
      });
    }

    test(
      'a deadline closes a request whose transport never completes',
      () async {
        final pending = Completer<http.StreamedResponse>();
        final transport = _ControlledClient((_) => pending.future);
        final client = StudioAssistantClient(
          createClient: () => transport,
          requestTimeout: const Duration(milliseconds: 20),
        );
        addTearDown(client.dispose);
        await expectLater(
          client.complete(
            settings: _settings,
            apiKey: 'key',
            messages: _messages,
          ),
          throwsA(_error(AssistantErrorCode.timeout)),
        );
        expect(transport.closed, isTrue);
        pending.completeError(StateError('late transport diagnostic'));
        await Future<void>.delayed(Duration.zero);
      },
    );

    test('dispose cancels pending requests and prevents reuse', () async {
      final pending = Completer<http.StreamedResponse>();
      final started = Completer<void>();
      final transport = _ControlledClient((_) {
        started.complete();
        return pending.future;
      });
      final client = StudioAssistantClient(createClient: () => transport);
      final completion = expectLater(
        client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: _messages,
        ),
        throwsA(_error(AssistantErrorCode.cancelled)),
      );
      await started.future;
      client.dispose();
      await completion;
      await expectLater(
        client.complete(
          settings: _settings,
          apiKey: 'key',
          messages: _messages,
        ),
        throwsA(_error(AssistantErrorCode.cancelled)),
      );
      pending.completeError(StateError('late completion'));
      await Future<void>.delayed(Duration.zero);
      expect(transport.closed, isTrue);
    });
  });

  group('model discovery', () {
    test('does not require a known model or send document contents', () async {
      final client = StudioAssistantClient(
        createClient: () => MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.body, isEmpty);
          expect(
            request.url.toString(),
            'https://inference.hetzner.com/v1/models',
          );
          expect(request.headers['Authorization'], 'Bearer inference-token');
          return _json({
            'data': [
              {'id': 'zai-org/GLM-test'},
              {'id': 'another/model'},
              {'id': 'zai-org/GLM-test'},
              {'id': ''},
            ],
          });
        }),
      );
      addTearDown(client.dispose);
      expect(
        await client.listModels(
          settings: const AssistantSettings(providerId: 'hetzner'),
          apiKey: 'inference-token',
        ),
        ['another/model', 'zai-org/GLM-test'],
      );
    });

    test(
      'keeps Scaleway project scope and strips only trailing slashes',
      () async {
        final client = StudioAssistantClient(
          createClient: () => MockClient((request) async {
            expect(
              request.url.toString(),
              'https://api.scaleway.ai/project-123/v1/models',
            );
            return _json({'data': <Object?>[]});
          }),
        );
        addTearDown(client.dispose);
        expect(
          await client.listModels(
            settings: const AssistantSettings(
              providerId: 'scaleway',
              baseUrl: 'https://api.scaleway.ai/project-123/v1///',
            ),
            apiKey: 'scaleway-key',
          ),
          isEmpty,
        );
      },
    );
  });
}

Map<String, Object?> _toolAnswer() => {
  'choices': [
    {
      'finish_reason': 'tool_calls',
      'message': {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {
              'name': 'document_query',
              'arguments': '{"kind":"text"}',
            },
          },
        ],
      },
    },
  ],
};

class _ControlledClient extends http.BaseClient {
  _ControlledClient(this.onSend);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onSend;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      onSend(request);

  @override
  void close() => closed = true;
}
