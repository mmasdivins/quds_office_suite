import 'dart:async';
import 'dart:convert';

import 'package:crispoffice_credentials/crispoffice_credentials.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_office_automation.dart'
    show OfficeOperationCatalog;
import 'package:quds_office_studio/crisp_office_sample.dart';
import 'package:quds_office_studio/studio_assistant_client.dart';
import 'package:quds_office_studio/studio_assistant_document.dart';
import 'package:quds_office_studio/studio_assistant_panel.dart';
import 'package:quds_office_studio/studio_assistant_settings.dart';
import 'package:quds_office_studio/studio_recent_files.dart';
import 'package:quds_office_studio/studio_ribbon_preferences.dart';
import 'package:quds_office_studio/studio_settings.dart';
import 'package:quds_office_studio/studio_strings.dart';
import 'package:quds_office_studio/studio_window.dart';
import 'package:quds_office_studio/suite_workspace.dart';

const _settings = AssistantSettings(model: 'test-writing-model');

http.Response _answer(String text, {String? reportedModel}) => http.Response(
  jsonEncode({
    'model': ?reportedModel,
    'choices': [
      {
        'message': {'role': 'assistant', 'content': text},
        'finish_reason': 'stop',
      },
    ],
    'usage': {'prompt_tokens': 10, 'completion_tokens': 6, 'total_tokens': 16},
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _toolAnswer(String name, Map<String, Object?> arguments) =>
    _toolAnswers([(name, arguments)]);

http.Response _toolAnswers(List<(String, Map<String, Object?>)> calls) =>
    http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': 'This chat commentary must stay out of the document.',
              'tool_calls': [
                for (final (index, (name, arguments)) in calls.indexed)
                  {
                    'id': 'tool-${index + 1}',
                    'type': 'function',
                    'function': {
                      'name': name,
                      'arguments': jsonEncode(arguments),
                    },
                  },
              ],
            },
            'finish_reason': 'tool_calls',
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _draft(
  String text, {
  String target = 'selection',
  List<String>? kinds,
}) => _toolAnswer('propose_document_edit', {
  'target': target,
  'blocks': [
    for (final (index, line) in text.split('\n').indexed)
      {'kind': kinds?[index] ?? 'paragraph', 'text': line},
  ],
});

WordEditorController _controller({bool selected = true}) {
  final document = WmlDocument.empty(text: 'Before old after');
  document.sections.single.blocks.add(
    WmlParagraph(inlines: [WmlRun(text: 'PRIVATE_UNSELECTED_PARAGRAPH')]),
  );
  final controller = WordEditorController(document: document);
  controller.proofing.enabled = false;
  controller.caret
    ..paragraphIndex = 0
    ..logicalIndex = 10
    ..selectionAnchorParagraph = 0
    ..selectionAnchor = selected ? 7 : 10;
  return controller;
}

class _PanelFixture {
  _PanelFixture(this.controller, this.client, this.store, this.requests);

  final WordEditorController controller;
  final StudioAssistantClient client;
  final StudioAssistantSettingsStore store;
  final List<http.Request> requests;
  final Object documentId = Object();

  Widget app({
    WordEditorController? activeController,
    Object? activeDocumentId,
    bool canMutate = true,
    StudioLanguage language = StudioLanguage.en,
    Future<void> Function(ZoteroCitingCommand)? onZoteroAction,
    double width = 400,
  }) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SizedBox(
          width: width,
          child: StudioAssistantPanel(
            controller: activeController ?? controller,
            documentId: activeDocumentId ?? documentId,
            documentName: 'Writing.docx',
            canMutate: canMutate,
            language: language,
            client: client,
            settingsStore: store,
            onZoteroAction: onZoteroAction,
            onClose: () {},
          ),
        ),
      ),
    ),
  );
}

Future<_PanelFixture> _fixture(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) respond, {
  bool selected = true,
  AssistantSettings settings = _settings,
  Future<SecureStorage> Function()? credentials,
}) async {
  final requests = <http.Request>[];
  final client = StudioAssistantClient(
    createClient: () => MockClient((request) {
      requests.add(request);
      return respond(request);
    }),
  );
  final secrets = InMemorySecureStorage();
  final store = StudioAssistantSettingsStore(
    settingsBackend: MemoryStudioSettingsBackend(),
    credentials: credentials ?? () async => secrets,
  );
  await store.save(settings);
  if (settings.usesApiKey) {
    await store.saveApiKey(settings, 'widget-test-secret');
  }
  final controller = _controller(selected: selected);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    client.dispose();
    controller.dispose();
  });
  return _PanelFixture(controller, client, store, requests);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      100,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('assistant-conversation')),
        matching: find.byType(Scrollable),
      ),
    );
  }
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _send(
  WidgetTester tester,
  String prompt, {
  bool pending = false,
}) async {
  await tester.enterText(
    find.byKey(const ValueKey('assistant-prompt')),
    prompt,
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('assistant-send')));
  await _approveSharing(tester);
  if (pending) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  } else {
    await tester.pumpAndSettle();
  }
}

Future<void> _approveSharing(WidgetTester tester) async {
  await tester.pump();
  final allow = find.byKey(const ValueKey('assistant-allow-sharing'));
  if (allow.evaluate().isEmpty) return;
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(allow);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _conversationEnd(WidgetTester tester) async {
  final scroll = tester
      .widget<ListView>(find.byKey(const ValueKey('assistant-conversation')))
      .controller!;
  scroll.jumpTo(scroll.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

Future<void> _hostFrames(WidgetTester tester) async {
  // The actual document canvas keeps its caret ticker running while focused.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Map<String, Object?> _payload(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

List<Map<String, Object?>> _messages(http.Request request) =>
    (_payload(request)['messages']! as List<Object?>)
        .cast<Map<String, Object?>>();

Map<String, Object?> _requestContent(http.Request request) =>
    jsonDecode(_messages(request).last['content']! as String)
        as Map<String, Object?>;

List<String> _text(WordEditorController controller) => [
  for (final paragraph in controller.document.paragraphs) paragraph.text,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('keeps the AI label visible and details available before sending', (
    tester,
  ) async {
    final fixture = await _fixture(
      tester,
      (_) async => _answer('Check this answer.'),
      settings: const AssistantSettings(
        providerId: 'nebius',
        baseUrl: 'https://gateway.example:8443/project-a/v1/',
        model: 'test-writing-model',
      ),
    );
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();

    expect(fixture.requests, isEmpty);
    expect(find.text('AI Assistant').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant-ai-notice')), findsNothing);
    expect(find.byKey(const ValueKey('assistant-recipient')), findsNothing);
    await _tap(tester, 'assistant-info');
    expect(
      find
          .text(
            'This AI model can give wrong facts or invented references. Check answers before applying or sharing.',
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(
      find
          .text(
            'Your message, context, and recent conversation go to https://gateway.example:8443.',
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(find.textContaining('widget-test-secret'), findsNothing);
    expect(find.textContaining('go to Nebius'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    await _tap(tester, 'assistant-review-context');
    expect(find.text('https://gateway.example:8443'), findsOneWidget);
    expect(fixture.requests, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();

    await _send(tester, 'Write one sentence.');

    expect(
      fixture.requests.single.url,
      Uri.parse('https://gateway.example:8443/project-a/v1/chat/completions'),
    );
    expect(find.byKey(const ValueKey('assistant-replace-0')), findsNothing);
    expect(find.byKey(const ValueKey('assistant-insert-0')), findsNothing);
    expect(
      jsonEncode(_payload(fixture.requests.single)['tools']),
      isNot(contains('web_search')),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('research can replace a document with links and comments', (
    tester,
  ) async {
    final source = CrispOfficeSample.build();
    const url = 'https://example.test/old';
    (source.paragraphs.elementAt(3).inlines.single as WmlRun).hyperlink =
        const WmlHyperlink(url: url);
    source.comments.add(WmlComment(id: 1, text: 'Original comment'));
    source.sections.single.header.add(
      WmlParagraph(inlines: [WmlRun(text: 'Original header')]),
    );
    final controller = WordEditorController(document: source);
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 0
      ..selectionAnchorParagraph = 0
      ..selectionAnchor = 0;
    addTearDown(controller.dispose);
    final documentId = Object();
    final editableBody = StudioAssistantDocument.capture(
      controller: controller,
      documentId: documentId,
      documentName: 'Sample',
      scope: DocAssistantScope.document,
    );
    expect(editableBody.canReplaceDocument, isTrue);
    expect(
      () => editableBody.paragraphRange(2, 3, documentId: documentId),
      throwsA(isA<DocException>()),
    );
    final original = _text(controller);
    var calls = 0;
    final fixture = await _fixture(
      tester,
      (request) async {
        calls++;
        if (calls == 1) {
          return _toolAnswer('web_search', {
            'query': 'CrispOffice capabilities',
          });
        }
        if (request.url.host == 'api.tavily.com') {
          return http.Response(
            '{"results":[{"title":"Website","url":"https://example.com/","content":"Edit OOXML files locally."}]}',
            200,
          );
        }
        expect(request.body, contains('https://example.com/'));
        return _draft(
          'CrispOffice\nOverview\nEdit OOXML files locally.\nWorkflow\nOpen a file.\nSave or export.',
          target: 'document',
          kinds: [
            'title',
            'heading',
            'paragraph',
            'heading',
            'numbered',
            'numbered',
          ],
        );
      },
      settings: const AssistantSettings(
        model: 'test-writing-model',
        webSearch: true,
        confirmWebSearch: false,
      ),
    );
    await fixture.store.saveSearchKey('test-search-key');
    await tester.pumpWidget(fixture.app(activeController: controller));
    await tester.pumpAndSettle();
    await _send(
      tester,
      'Research what CrispOffice can do and replace the document by a better brief.',
    );
    expect(calls, 3);
    expect(find.text('Send search to Tavily?'), findsNothing);
    final tools = _payload(fixture.requests.first)['tools'];
    expect(
      jsonEncode(tools),
      contains('"enum":["insertion","document","paragraph_range"]'),
    );
    expect(find.byKey(const ValueKey('assistant-error')), findsNothing);
    await _tap(tester, 'assistant-replace-0');
    expect(find.text('Original document'), findsOneWidget);
    expect(find.textContaining('Undo restores the original.'), findsOneWidget);
    expect(_text(controller), original);
    expect(controller.document.comments, hasLength(1));
    await _tap(tester, 'assistant-apply-edit');
    expect(_text(controller), [
      'CrispOffice',
      'Overview',
      'Edit OOXML files locally.',
      'Workflow',
      'Open a file.',
      'Save or export.',
    ]);
    final paragraphs = controller.document.paragraphs.toList();
    expect(paragraphs[0].properties.styleId, 'Title');
    expect(paragraphs[1].properties.headingLevel, 1);
    expect(paragraphs[4].properties.numId, isNotNull);
    expect(paragraphs[5].properties.numId, paragraphs[4].properties.numId);
    expect(controller.document.aiOrigin, isNotNull);
    expect(controller.document.comments, isEmpty);
    expect(controller.document.sections.single.header, isEmpty);
    controller.undo();
    expect(_text(controller), original);
    expect(controller.document.comments.single.id, 1);
    expect(
      controller.document.sections.single.header.single.text,
      'Original header',
    );
    expect(
      (controller.document.paragraphs.elementAt(3).inlines.single as WmlRun)
          .hyperlink
          ?.url,
      url,
    );
    controller.redo();
    expect(controller.document.paragraphs.last.properties.numId, isNotNull);
  });

  testWidgets(
    'translation repairs its proposal and retains native formatting',
    (tester) async {
      final title = WmlParagraph(inlines: [WmlRun(text: 'Product brief')]);
      WordStyles.apply(title, 'Title');
      final document = WmlDocument(
        sections: [
          WmlSection(
            blocks: [
              title,
              WmlParagraph(
                inlines: [
                  WmlRun(text: 'Local ', properties: WmlRunProps(bold: true)),
                  WmlRun(
                    text: 'editing',
                    properties: WmlRunProps(italic: true),
                  ),
                  WmlRun(
                    text: ' manual',
                    hyperlink: const WmlHyperlink(
                      url: 'https://example.test/guide',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final controller = WordEditorController(document: document);
      addTearDown(controller.dispose);
      var calls = 0;
      final fixture = await _fixture(tester, (request) async {
        final messages = _messages(request);
        final user = messages.firstWhere(
          (message) => message['role'] == 'user',
        );
        final input = jsonDecode(user['content']! as String) as Map;
        final formatInput = input['formattedText'] as Map;
        final spans = (formatInput['spans'] as List).cast<Map>();
        expect(spans.map((span) => span['text']), [
          'Product brief',
          'Local',
          'editing',
          'manual',
        ]);
        final tools = jsonEncode(_payload(request)['tools']);
        expect(tools, contains('propose_formatted_text'));
        expect(tools, isNot(contains('propose_document_edit')));
        if (++calls == 1) {
          return _toolAnswer('propose_document_edit', {
            'target': 'document',
            'preserveFormatting': true,
          });
        }
        expect(messages.last['content'], contains('invalid_proposal'));
        const translations = {
          'Product brief': 'Produktübersicht',
          'Local': 'Lokales',
          'editing': 'Bearbeiten',
          'manual': 'Handbuch',
        };
        return _toolAnswer('propose_formatted_text', {
          'replacements': [
            for (final span in spans)
              {'id': span['id'], 'text': translations[span['text']]},
          ],
        });
      });
      await tester.pumpWidget(fixture.app(activeController: controller));
      await tester.pumpAndSettle();
      await _send(tester, 'translate it to german, preserve formatting');
      expect(calls, 2);
      final original = _text(controller);
      expect(original, ['Product brief', 'Local editing manual']);
      final preview = find.byKey(const ValueKey('assistant-plan-preview'));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('assistant-plan-0')));
        for (
          var attempt = 0;
          attempt < 120 && preview.evaluate().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      expect(_text(controller), original);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('assistant-apply-plan')));
        for (var attempt = 0; attempt < 120 && !controller.canUndo; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(_text(controller), [
        'Produktübersicht',
        'Lokales Bearbeiten Handbuch',
      ]);
      expect(controller.document.paragraphs.first.properties.styleId, 'Title');
      final runs = controller.document.paragraphs.last.inlines
          .whereType<WmlRun>()
          .toList();
      expect(runs.first.properties.bold, isTrue);
      expect(runs[1].properties.italic, isTrue);
      expect(runs.last.hyperlink?.url, 'https://example.test/guide');
      controller.undo();
      expect(_text(controller), original);
    },
  );

  testWidgets(
    'auxiliary parts require opt-in and expose native run coordinates',
    (tester) async {
      final document = WmlDocument.empty(text: 'Public body');
      document.sections.single.header.add(
        WmlParagraph(inlines: [WmlRun(text: 'Private header')]),
      );
      document.footnotes.add(
        WmlNote(
          id: 2,
          endnote: false,
          paragraphs: [
            WmlParagraph(inlines: [WmlRun(text: 'Private note')]),
          ],
        ),
      );
      final controller = WordEditorController(document: document);
      addTearDown(controller.dispose);
      var calls = 0;
      final fixture = await _fixture(tester, (request) async {
        final tools = jsonEncode(_payload(request)['tools']);
        final messages = _messages(request);
        final wire = jsonEncode(messages);
        switch (++calls) {
          case 1:
            expect(tools, isNot(contains('list_document_parts')));
            expect(wire, isNot(contains('Private header')));
            expect(wire, isNot(contains('Private note')));
            return _answer('Only body shared.');
          case 2:
            expect(tools, contains('list_document_parts'));
            expect(wire, isNot(contains('Private header')));
            return _toolAnswer('list_document_parts', {});
          case 3:
            final result =
                jsonDecode(messages.last['content'] as String) as Map;
            final parts = (result['parts'] as List).cast<Map>();
            expect(parts.map((part) => part['story']), [
              'body',
              'header',
              'footnote',
            ]);
            expect(parts[2]['note'], 2);
            expect(wire, isNot(contains('Private note')));
            return _toolAnswer('read_document_part', {
              'part': 1,
              'paragraph': 0,
            });
          default:
            final result =
                jsonDecode(messages.last['content'] as String) as Map;
            expect(result['story'], 'header');
            expect(result['section'], 0);
            expect(result['text'], 'Private header');
            expect((result['runs'] as List).single, containsPair('runEnd', 14));
            return _toolAnswer('propose_document_plan', {
              'plan': {
                'version': 1,
                'format': 'docx',
                'name': 'Revise header',
                'steps': [
                  {
                    'tool': 'docx.replaceRunText',
                    'arguments': {
                      'story': 'header',
                      'section': 0,
                      'paragraph': 0,
                      'run': 0,
                      'expectText': 'Private header',
                      'text': 'New header',
                    },
                  },
                ],
              },
            });
        }
      });
      await tester.pumpWidget(fixture.app(activeController: controller));
      await tester.pumpAndSettle();
      await _send(tester, 'Check document context.');
      await tester.tap(
        find.byKey(const ValueKey('assistant-context-document')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Document and parts').last);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await _send(tester, 'Replace the header text.', pending: true);
        final proposal = find.byKey(const ValueKey('assistant-plan-0'));
        for (
          var attempt = 0;
          attempt < 120 && proposal.evaluate().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(calls, 4);
      final preview = find.byKey(const ValueKey('assistant-plan-preview'));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('assistant-plan-0')));
        for (
          var attempt = 0;
          attempt < 120 && preview.evaluate().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      expect(
        controller.document.sections.single.header.single.text,
        'Private header',
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('assistant-apply-plan')));
        for (var attempt = 0; attempt < 120 && !controller.canUndo; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(
        controller.document.sections.single.header.single.text,
        'New header',
      );
      expect(controller.document.paragraphs.single.text, 'Public body');
      expect(
        controller.document.footnotes.single.paragraphs.single.text,
        ' Private note',
      );
      controller.undo();
      expect(
        controller.document.sections.single.header.single.text,
        'Private header',
      );
    },
  );

  testWidgets('a quoted title can be formatted with one model call', (
    tester,
  ) async {
    const title = 'CrispOffice Produktkurzbeschreibung';
    final controller = WordEditorController(
      document: WmlDocument.empty(text: title),
    );
    addTearDown(controller.dispose);
    final fixture = await _fixture(tester, (request) async {
      final original = _messages(request).last['content'] as String;
      final input = jsonDecode(original) as Map;
      final match = (input['quotedTextMatches'] as List).single as Map;
      expect(match['text'], title);
      expect(match['paragraph'], 0);
      expect(input['quotedParagraphFormatting'], containsPair('text', title));
      return _toolAnswer('propose_document_plan', {
        'plan': {
          'version': 1,
          'format': 'docx',
          'name': 'Fit the title',
          'steps': [
            {
              'tool': 'docx.runFormat',
              'arguments': {
                'paragraph': match['paragraph'],
                'start': match['start'],
                'end': match['end'],
                'size': 10,
              },
            },
          ],
        },
      });
    });
    await tester.pumpWidget(fixture.app(activeController: controller));
    await tester.pumpAndSettle();
    await _send(tester, 'Make "$title" fit 1 line');
    expect(fixture.requests, hasLength(1));
    expect(find.byKey(const ValueKey('assistant-plan-0')), findsOneWidget);
    expect(_text(controller), [title]);
  });

  testWidgets(
    'Zotero inventory respects scope and changing style needs a click',
    (tester) async {
      final document = WmlDocument.empty(text: 'Book ');
      final body = document.paragraphs.single;
      final note = WmlNote(id: 1, endnote: false);
      document.footnotes.add(note);
      for (final (id, paragraph, title) in [
        ('body-item', body, '(Smith, 2024)'),
        ('private-note-id', note.paragraphs.single, 'Private note citation'),
      ]) {
        WordZotero.insertCitation(
          paragraph,
          ZoteroCitation(
            citationId: id,
            plainCitation: title,
            items: [
              ZoteroCitationItem.fromJson({
                'id': id,
                'itemData': {'title': 'Unshared embedded metadata'},
              }),
            ],
          ),
          index: paragraph.text.length,
        );
      }
      final inventory =
          OfficeOperationCatalog.inspect(document)['citations'] as List;
      expect(inventory.last, containsPair('story', 'footnote'));
      expect(inventory.last, containsPair('note', 1));
      expect(inventory.last, containsPair('paragraph', 0));
      final controller = WordEditorController(document: document);
      addTearDown(controller.dispose);
      final actions = <ZoteroCitingCommand>[];
      var requests = 0;
      final fixture = await _fixture(tester, (request) async {
        if (++requests == 1) return _toolAnswer('read_document_citations', {});
        final messages = _messages(request);
        final result = jsonDecode(messages.last['content'] as String) as Map;
        final fields = result['fields'] as List;
        expect(fields, hasLength(1));
        expect(fields.single, containsPair('text', '(Smith, 2024)'));
        expect(request.body, isNot(contains('Private note citation')));
        expect(request.body, isNot(contains('Unshared embedded metadata')));
        return _toolAnswer('propose_zotero_action', {'action': 'change_style'});
      });
      await tester.pumpWidget(
        fixture.app(
          activeController: controller,
          onZoteroAction: (action) async {
            actions.add(action);
          },
        ),
      );
      await tester.pumpAndSettle();
      await _send(tester, 'Change the active Zotero citations to Chicago.');
      expect(actions, isEmpty);
      await tester.tap(find.byKey(const ValueKey('assistant-zotero-0')));
      await tester.pumpAndSettle();
      expect(actions, [ZoteroCitingCommand.setDocPrefs]);
    },
  );

  testWidgets('assistant finds formatted text without a supplied literal', (
    tester,
  ) async {
    final document = WmlDocument.empty(text: 'Title');
    document.paragraphs.single.inlines = [
      WmlRun(text: 'Title', properties: WmlRunProps(bold: true)),
      WmlRun(text: ' body'),
    ];
    final controller = WordEditorController(document: document);
    addTearDown(controller.dispose);
    var requests = 0;
    final fixture = await _fixture(tester, (request) async {
      if (++requests == 1) {
        return _toolAnswer('find_document_text', {
          'match': {'bold': true},
        });
      }
      final message = _messages(request).last;
      final data = jsonDecode(message['content'] as String) as Map;
      expect((data['matches'] as List).single, containsPair('text', 'Title'));
      return _answer('Found one bold run.');
    });
    await tester.pumpWidget(fixture.app(activeController: controller));
    await tester.pumpAndSettle();
    await _send(tester, 'Find every bold passage.');
    expect(fixture.requests, hasLength(2));
    expect(find.text('Found one bold run.'), findsOneWidget);
  });

  testWidgets('a named section can be edited without selecting it', (
    tester,
  ) async {
    final controller = WordEditorController(
      document: CrispOfficeSample.build(),
    );
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 0
      ..selectionAnchorParagraph = 0
      ..selectionAnchor = 0;
    addTearDown(controller.dispose);
    final original = _text(controller);
    var calls = 0;
    final fixture = await _fixture(tester, (request) async {
      calls++;
      expect(
        jsonEncode(_payload(request)['tools']),
        contains('paragraph_range'),
      );
      expect(_payload(request)['max_tokens'], 8192);
      final input =
          jsonDecode(_messages(request).last['content']! as String) as Map;
      expect(input['editTargets'], contains('paragraph_range'));
      final structure = input['documentStructure'] as Map;
      final overview = (structure['paragraphs'] as List)[2] as Map;
      expect(overview['text'], 'Overview');
      expect(overview['sectionEndParagraph'], 3);
      return _toolAnswer('propose_document_edit', {
        'target': 'paragraph_range',
        'range': {'startParagraph': 3, 'endParagraph': 3},
        'blocks': [
          {
            'kind': 'paragraph',
            'text': 'CrispOffice edits OOXML files locally.',
          },
          {
            'kind': 'paragraph',
            'text': 'A shared ribbon spans all three editors.',
          },
        ],
      });
    });
    await tester.pumpWidget(fixture.app(activeController: controller));
    await tester.pumpAndSettle();
    await _send(tester, 'Expand the Overview section.');
    expect(calls, 1);
    expect(_text(controller), original);
    await _tap(tester, 'assistant-replace-0');
    expect(find.text('Original paragraphs (4)'), findsOneWidget);
    expect(find.text(original[3]), findsOneWidget);
    expect(_text(controller), original);
    await _tap(tester, 'assistant-apply-edit');
    expect(_text(controller), [
      ...original.take(3),
      'CrispOffice edits OOXML files locally.',
      'A shared ribbon spans all three editors.',
      ...original.skip(4),
    ]);
    controller.undo();
    expect(_text(controller), original);
  });

  testWidgets('a macro italicizes every search match without replacing text', (
    tester,
  ) async {
    final controller = WordEditorController(
      document: CrispOfficeSample.build(),
    );
    controller.caret
      ..paragraphIndex = 0
      ..logicalIndex = 0
      ..selectionAnchorParagraph = 0
      ..selectionAnchor = 0;
    addTearDown(controller.dispose);
    final original = _text(controller);
    final occurrences = 'CrispOffice'.allMatches(original.join('\n')).length;
    var calls = 0;
    final fixture = await _fixture(tester, (request) async {
      if (++calls == 1) {
        expect(
          jsonEncode(_payload(request)['tools']),
          contains('propose_document_plan'),
        );
        return _toolAnswers([
          ('document_operations', {'operation': 'runFormat'}),
          ('find_document_text', {'text': 'CrispOffice', 'wholeWord': true}),
          ('read_document_formatting', {'paragraph': 0}),
          ('read_document_styles', {}),
        ]);
      }
      final outputs = _messages(
        request,
      ).where((message) => message['role'] == 'tool').toList();
      expect(outputs[0]['content'], contains('italic'));
      expect(outputs[2]['content'], contains('"style":"Title"'));
      expect(outputs[2]['content'], contains('"bold":true'));
      expect(outputs[3]['content'], contains('"id":"Title"'));
      final search =
          jsonDecode(outputs[1]['content']! as String) as Map<String, Object?>;
      final matches = (search['matches']! as List).cast<Map<String, Object?>>();
      expect(matches, hasLength(occurrences));
      return _toolAnswer('propose_document_plan', {
        'plan': {
          'version': 1,
          'name': 'Italicize CrispOffice',
          'format': 'docx',
          'steps': [
            for (final match in matches)
              {
                'tool': 'docx.runFormat',
                'arguments': {
                  'paragraph': match['paragraph'],
                  'start': match['start'],
                  'end': match['end'],
                  'italic': true,
                },
              },
          ],
        },
      });
    });
    Iterable<WmlRun> italics() => controller.document.paragraphs
        .expand((paragraph) => paragraph.inlines.whereType<WmlRun>())
        .where((run) => run.properties.italic == true);
    await tester.pumpWidget(fixture.app(activeController: controller));
    await tester.pumpAndSettle();
    await _send(tester, 'Format every occurrence of CrispOffice in italics.');
    expect(calls, 2);
    expect(italics(), isEmpty);
    final preview = find.byKey(const ValueKey('assistant-plan-preview'));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('assistant-plan-0')));
      for (var attempt = 0; attempt < 120; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
        if (preview.evaluate().isNotEmpty ||
            find
                .byKey(const ValueKey('assistant-error'))
                .evaluate()
                .isNotEmpty) {
          break;
        }
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistant-error')), findsNothing);
    expect(preview, findsOneWidget);
    expect(italics(), isEmpty);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('assistant-apply-plan')));
      for (var attempt = 0; attempt < 120 && !controller.canUndo; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistant-error')), findsNothing);
    expect(controller.canUndo, isTrue);
    expect(_text(controller), original);
    expect(
      italics().map((run) => run.text),
      List.filled(occurrences, 'CrispOffice'),
    );
    controller.undo();
    expect(italics(), isEmpty);
    expect(_text(controller), original);
  });

  for (final inside in [true, false]) {
    testWidgets('selection formatting stages only in-scope ranges ($inside)', (
      tester,
    ) async {
      var calls = 0;
      final fixture = await _fixture(tester, (request) async {
        expect(
          jsonEncode(_payload(request)['tools']),
          isNot(contains('find_document_text')),
        );
        if (++calls == 1) {
          return _toolAnswer('read_document_formatting', {'paragraph': 0});
        }
        final message = _messages(request).last;
        final view = jsonDecode(message['content']! as String) as Map;
        expect(view['text'], 'old');
        expect(view['start'], 7);
        return _toolAnswer('propose_document_plan', {
          'plan': {
            'version': 1,
            'name': 'Bold selected word',
            'format': 'docx',
            'steps': [
              {
                'tool': 'docx.runFormat',
                'arguments': {
                  'paragraph': 0,
                  'start': inside ? 7 : 6,
                  'end': 10,
                  'bold': true,
                },
              },
            ],
          },
        });
      });
      await tester.pumpWidget(fixture.app());
      await tester.pumpAndSettle();
      await _send(tester, 'Make the selected word bold.');
      final proposal = find.byKey(const ValueKey('assistant-plan-0'));
      expect(proposal, inside ? findsOneWidget : findsNothing);
      if (!inside) {
        expect(find.textContaining('inside the selected text'), findsOneWidget);
      }
      expect(_text(fixture.controller).first, 'Before old after');
      expect(fixture.controller.canUndo, isFalse);
    });
  }

  testWidgets('web search waits for approval and uses a separate key', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await _fixture(
      tester,
      (request) async {
        calls++;
        if (calls == 1) {
          expect(
            jsonEncode(_payload(request)['tools']),
            contains('web_search'),
          );
          return _toolAnswers([
            ('inspect_document', {}),
            ('web_search', {'query': 'CrispOffice updates'}),
          ]);
        }
        if (request.url.host == 'api.tavily.com') {
          expect(request.headers['authorization'], 'Bearer test-search-key');
          expect(request.body, isNot(contains('old after')));
          return http.Response(
            '{"results":[{"title":"Website","url":"https://example.com/","content":"Found."}]}',
            200,
          );
        }
        expect(request.body, contains('https://example.com/'));
        expect(
          _messages(request).where((entry) => entry['role'] == 'tool'),
          hasLength(2),
        );
        expect(request.body, isNot(contains('test-search-key')));
        return _answer('Found a result.');
      },
      settings: const AssistantSettings(
        model: 'test-writing-model',
        webSearch: true,
      ),
    );
    await fixture.store.saveSearchKey('test-search-key');
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await _send(tester, 'Search for CrispOffice updates', pending: true);
    expect(find.text('Send search to Tavily?'), findsOneWidget);
    expect(calls, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 3);
    expect(find.text('Found a result.'), findsOneWidget);
  });

  testWidgets(
    'uses one action row and opens the saved provider from settings',
    (tester) async {
      final fixture = await _fixture(
        tester,
        (_) async =>
            throw StateError('Settings should not contact the provider'),
        settings: const AssistantSettings(),
      );
      await tester.pumpWidget(fixture.app(width: 320));
      await tester.pumpAndSettle();

      expect(find.text('Connect provider'), findsNothing);
      expect(find.text('Connect your own model to start.'), findsNothing);
      expect(find.text('Draft'), findsNothing);
      final toolbar = find.byKey(const ValueKey('assistant-composer-toolbar'));
      final centers = [
        for (final name in [
          'assistant-context-selection',
          'assistant-review-context',
          'assistant-writing-action',
          'assistant-clear',
          'assistant-send',
        ])
          tester
              .getCenter(
                find.descendant(
                  of: toolbar,
                  matching: find.byKey(ValueKey(name)),
                ),
              )
              .dy,
      ];
      for (final y in centers) {
        expect(y, closeTo(centers.first, 0.1));
      }

      await _tap(tester, 'assistant-writing-action');
      expect(find.text('Draft'), findsOneWidget);
      expect(find.text('Translate'), findsOneWidget);
      await _tap(tester, 'assistant-task-draft');
      expect(fixture.requests, isEmpty);
      await _tap(tester, 'assistant-settings');
      final key = tester.widget<TextField>(
        find.byKey(const ValueKey('assistant-api-key')),
      );
      expect(key.controller?.text, 'widget-test-secret');
      expect(key.obscureText, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('document AI inspection is local and checks current stored records', (
    tester,
  ) async {
    var credentialReads = 0;
    final fixture = await _fixture(
      tester,
      (_) async => throw StateError('Inspection must not call a provider'),
      settings: const AssistantSettings(providerId: 'ollama'),
      credentials: () async {
        credentialReads++;
        throw StateError('Inspection must not read credentials');
      },
    );
    await tester.pumpWidget(fixture.app(canMutate: false));
    await tester.pumpAndSettle();
    await _tap(tester, 'assistant-document-ai-info');
    expect(
      find.text(
        'No AI information record was found. This does not establish human authorship.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'These records are self-declared, unauthenticated, and apply only to the recorded text ranges.',
      ),
      findsOneWidget,
    );
    expect(fixture.controller.canUndo, isFalse);
    expect(fixture.controller.isDirty, isFalse);
    await _tap(tester, 'assistant-document-ai-information-close');

    final document = fixture.controller.document;
    final origin = OfficeAiOrigin.create(
      text: 'old',
      providerId: 'scaleway',
      endpointOrigin: 'https://api.example',
      requestedModel: 'stored/model',
      reportedModel: 'stored/reported-model',
      task: 'draft',
      recordedAtUtc: DateTime.utc(2026, 12, 16, 11),
    );
    document.aiOrigin = OfficeAiOriginData.fromManifest(
      OfficeAiOriginManifest.create(
        bodyText: document.aiOriginBodyText,
        entries: [
          OfficeAiOriginEntry.create(
            origin: origin,
            bodyText: document.aiOriginBodyText,
            start: 7,
            end: 10,
          ),
        ],
      ),
    );
    await _tap(tester, 'assistant-document-ai-info');
    expect(
      find.text(
        'All self-declared records match their stored document body and text ranges.',
      ),
      findsOneWidget,
    );
    expect(find.text('Records: 1 · Matching: 1'), findsOneWidget);
    await _tap(tester, 'assistant-document-ai-entry-0');
    expect(find.text('stored/model'), findsOneWidget);
    expect(find.text('stored/reported-model'), findsOneWidget);
    expect(find.text(origin.textSha256), findsOneWidget);
    await _tap(tester, 'assistant-document-ai-information-close');

    fixture.controller.caret
      ..paragraphIndex = 1
      ..logicalIndex = 0
      ..selectionAnchorParagraph = 1
      ..selectionAnchor = 0;
    fixture.controller.insertText('Manual edit elsewhere. ');
    await tester.pumpAndSettle();
    expect(_text(fixture.controller).first, 'Before old after');
    await _tap(tester, 'assistant-document-ai-info');
    expect(
      find.text('Some records no longer match their stored document body.'),
      findsOneWidget,
    );
    expect(find.text('Records: 1 · Matching: 0'), findsOneWidget);
    expect(
      find.text(
        'The check binds each record to the full document body. An edit elsewhere can break that match without changing the generated passage.',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'assistant-document-ai-information-close');

    document.aiOrigin = OfficeAiOriginData.parse('PRIVATE_MALFORMED_CARRIER');
    await _tap(tester, 'assistant-document-ai-info');
    expect(
      find.text(
        'The stored AI information record is malformed and cannot be verified.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('PRIVATE_MALFORMED_CARRIER'), findsNothing);
    expect(
      find.byKey(const ValueKey('assistant-document-ai-entry-0')),
      findsNothing,
    );
    expect(credentialReads, 0);
    expect(fixture.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'external sharing needs permission and is reset for a wider scope',
    (tester) async {
      final fixture = await _fixture(tester, (_) async => _answer('Done.'));
      await tester.pumpWidget(fixture.app());
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('assistant-prompt')),
        'Review the selection.',
      );
      final send = find.byKey(const ValueKey('assistant-send'));
      final consent = find.byKey(const ValueKey('assistant-sharing-consent'));
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(consent, findsOneWidget);
      expect(fixture.requests, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(consent, findsNothing);
      expect(fixture.requests, isEmpty);

      await _send(tester, 'Review the selection.');
      expect(fixture.requests, hasLength(1));
      await _send(tester, 'Continue.');
      expect(fixture.requests, hasLength(2));

      await tester.tap(
        find.byKey(const ValueKey('assistant-context-selection')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Document text').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('assistant-prompt')),
        'Review the document.',
      );
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(consent, findsOneWidget);
      expect(fixture.requests, hasLength(2));
      await tester.tap(find.byKey(const ValueKey('assistant-allow-sharing')));
      await tester.pumpAndSettle();
      expect(fixture.requests, hasLength(3));
    },
  );

  testWidgets('a selection rewrite is previewed before one undoable edit', (
    tester,
  ) async {
    final fixture = await _fixture(tester, (_) async => _draft('New'));
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    expect(fixture.requests, isEmpty);
    await _tap(tester, 'assistant-writing-action');
    await _tap(tester, 'assistant-task-improve');
    await tester.tap(find.byKey(const ValueKey('assistant-send')));
    await _approveSharing(tester);
    await tester.pumpAndSettle();

    expect(fixture.requests, hasLength(1));
    final request = fixture.requests.single;
    final content = _requestContent(request);
    expect(content['task'], 'improve');
    expect(
      (content['documentContext']! as Map<String, Object?>)['text'],
      'old',
    );
    expect(request.body, isNot(contains('PRIVATE_UNSELECTED_PARAGRAPH')));
    expect(request.body, isNot(contains('widget-test-secret')));
    expect(request.body, isNot(contains('Writing.docx')));
    expect(
      request.body,
      isNot(
        contains(
          'editor-${identityHashCode(fixture.documentId).toRadixString(16)}',
        ),
      ),
    );
    final sharedContext = content['documentContext']! as Map<String, Object?>;
    for (final field in [
      'documentName',
      'documentId',
      'hostRevision',
      'paragraphCount',
      'selection',
      'startParagraph',
      'startOffset',
      'endParagraph',
      'endOffset',
    ]) {
      expect(sharedContext.containsKey(field), isFalse, reason: field);
    }
    expect(_payload(request)['tools'], isNotEmpty);
    expect(request.headers['authorization'], 'Bearer widget-test-secret');
    expect(_text(fixture.controller), [
      'Before old after',
      'PRIVATE_UNSELECTED_PARAGRAPH',
    ]);
    expect(fixture.controller.canUndo, isFalse);
    expect(fixture.controller.isDirty, isFalse);

    await _tap(tester, 'assistant-replace-0');
    expect(
      find.byKey(const ValueKey('assistant-edit-preview')),
      findsOneWidget,
    );
    expect(find.text('Original selection'), findsOneWidget);
    expect(_text(fixture.controller).first, 'Before old after');
    await _tap(tester, 'assistant-apply-edit');

    expect(_text(fixture.controller), [
      'Before New after',
      'PRIVATE_UNSELECTED_PARAGRAPH',
    ]);
    expect(fixture.controller.isDirty, isTrue);
    expect(fixture.controller.document.aiOrigin, isNotNull);
    fixture.controller.undo();
    await tester.pumpAndSettle();
    expect(fixture.controller.document.aiOrigin, isNull);
    expect(_text(fixture.controller), [
      'Before old after',
      'PRIVATE_UNSELECTED_PARAGRAPH',
    ]);
    expect(fixture.controller.canUndo, isFalse);
    fixture.controller.redo();
    await tester.pumpAndSettle();
    expect(fixture.controller.document.aiOrigin, isNotNull);
    expect(_text(fixture.controller).first, 'Before New after');
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI information stays with the answer and portable copy', (
    tester,
  ) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final Object? arguments = call.arguments;
            if (arguments is! Map<Object?, Object?>) {
              throw StateError('Expected clipboard arguments');
            }
            final text = arguments['text'];
            if (text is! String) throw StateError('Expected clipboard text');
            copied.add(text);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    var answers = 0;
    final fixture = await _fixture(
      tester,
      (request) async {
        if (request.method == 'GET') return http.Response('{"data":[]}', 200);
        answers++;
        return _answer(
          'Generated answer $answers.',
          reportedModel: 'served/model-$answers',
        );
      },
      settings: const AssistantSettings(
        providerId: 'nebius',
        baseUrl: 'https://gateway.example:8443/PRIVATE_PROJECT_PATH/v1',
        model: 'chosen/model',
      ),
    );
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    final before = DateTime.now().toUtc();
    await _send(tester, 'PRIVATE_PROMPT_NOT_RECORD');
    final after = DateTime.now().toUtc();
    await _tap(tester, 'assistant-ai-info-0');

    expect(
      find.byKey(const ValueKey('assistant-ai-information')),
      findsOneWidget,
    );
    expect(
      find.text('Self-declared record matches this text.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'CrispOffice recorded these details. They are not authenticated by the provider.',
      ),
      findsOneWidget,
    );
    expect(find.text('https://gateway.example:8443'), findsOneWidget);
    expect(find.text('chosen/model'), findsOneWidget);
    expect(find.text('served/model-1'), findsOneWidget);
    final recorded = DateTime.parse(
      tester
          .widget<SelectableText>(
            find.byKey(const ValueKey('assistant-ai-recorded-at')),
          )
          .data!,
    );
    expect(recorded.isUtc, isTrue);
    expect(recorded.isBefore(before), isFalse);
    expect(recorded.isAfter(after), isFalse);
    expect(find.textContaining('PRIVATE_PROJECT_PATH'), findsNothing);
    expect(find.textContaining('widget-test-secret'), findsNothing);
    await _tap(tester, 'assistant-copy-ai-information');

    expect(copied, hasLength(1));
    final firstBundle = copied.single;
    expect(
      OfficeAiOriginBundle.verifyJson(firstBundle).status,
      OfficeAiOriginStatus.matching,
    );
    expect(firstBundle, contains('Generated answer 1.'));
    expect(firstBundle, contains('chosen/model'));
    expect(firstBundle, contains('served/model-1'));
    for (final sensitive in [
      'PRIVATE_PROMPT_NOT_RECORD',
      'PRIVATE_PROJECT_PATH',
      'Writing.docx',
      'widget-test-secret',
      'hostRevision',
      'documentId',
    ]) {
      expect(firstBundle, isNot(contains(sensitive)), reason: sensitive);
    }
    await _tap(tester, 'assistant-copy-0');
    expect(copied.last, 'Generated answer 1.');
    expect(find.text('Text copied without AI information.'), findsOneWidget);

    await _tap(tester, 'assistant-settings');
    await tester.enterText(
      find.byKey(const ValueKey('assistant-model')),
      'next/model',
    );
    await _tap(tester, 'assistant-save-settings');
    expect(find.byKey(const ValueKey('assistant-response-0')), findsNothing);
    expect(find.byKey(const ValueKey('assistant-ai-info-0')), findsNothing);
    await _send(tester, 'Another writing request');
    await _tap(tester, 'assistant-ai-info-0');
    expect(find.text('next/model'), findsOneWidget);
    expect(find.text('served/model-2'), findsOneWidget);
    expect(find.text('chosen/model'), findsNothing);
    await _tap(tester, 'assistant-copy-ai-information');
    expect(copied, hasLength(3));
    expect(
      OfficeAiOriginBundle.verifyJson(copied.last).status,
      OfficeAiOriginStatus.matching,
    );
    expect(copied.last, contains('next/model'));
    expect(copied.last, contains('served/model-2'));
    expect(firstBundle, isNot(contains('next/model')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'canceling an edit preview leaves the document and undo unchanged',
    (tester) async {
      final fixture = await _fixture(
        tester,
        (_) async => _draft('replacement'),
      );
      await tester.pumpWidget(fixture.app());
      await tester.pumpAndSettle();
      await _send(tester, 'Improve the selection');
      await _tap(tester, 'assistant-replace-0');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(_text(fixture.controller).first, 'Before old after');
      expect(fixture.controller.isDirty, isFalse);
      expect(fixture.controller.canUndo, isFalse);
      expect(
        find.byKey(const ValueKey('assistant-edit-preview')),
        findsNothing,
      );
    },
  );

  testWidgets('a manual edit during preview rejects the stale response', (
    tester,
  ) async {
    final fixture = await _fixture(
      tester,
      (_) async => _draft('AI replacement'),
    );
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await _send(tester, 'Improve the selection');
    await _tap(tester, 'assistant-replace-0');
    fixture.controller.insertText('manual change');
    await tester.pump();
    await _tap(tester, 'assistant-apply-edit');

    expect(_text(fixture.controller).first, 'Before manual change after');
    await _conversationEnd(tester);
    expect(find.byKey(const ValueKey('assistant-error')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('assistant-error'))).data,
      contains('changed'),
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('assistant-replace-0')),
          )
          .onPressed,
      isNull,
    );
    fixture.controller.undo();
    expect(_text(fixture.controller).first, 'Before old after');
    expect(fixture.controller.canUndo, isFalse);
  });

  testWidgets('stopping a request discards a late response without edits', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await _fixture(tester, (_) => pending.future);
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(_answer('late reply'));
    });
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await _send(tester, 'Improve the selection', pending: true);
    expect(fixture.requests, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('assistant-stop')));
    await tester.pumpAndSettle();
    pending.complete(_answer('late reply'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('assistant-response-0')), findsNothing);
    await _conversationEnd(tester);
    expect(find.text('Request stopped.'), findsOneWidget);
    expect(_text(fixture.controller).first, 'Before old after');
    expect(fixture.controller.canUndo, isFalse);
    expect(find.byKey(const ValueKey('assistant-send')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching documents drops the old request and conversation', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await _fixture(tester, (_) => pending.future);
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(_answer('old document reply'));
    });
    final nextController = _controller();
    addTearDown(nextController.dispose);
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await _send(tester, 'Summarize this document', pending: true);
    await tester.pumpWidget(
      fixture.app(activeController: nextController, activeDocumentId: Object()),
    );
    await tester.pumpAndSettle();
    pending.complete(_answer('old document reply'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('assistant-response-0')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('assistant-prompt')))
          .controller!
          .text,
      isEmpty,
    );
    expect(fixture.controller.canUndo, isFalse);
    expect(nextController.canUndo, isFalse);
    expect(_text(nextController).first, 'Before old after');
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only mode allows answers and disables document actions', (
    tester,
  ) async {
    final fixture = await _fixture(
      tester,
      (_) async => _answer('A clear answer.'),
    );
    await tester.pumpWidget(fixture.app(canMutate: false));
    await tester.pumpAndSettle();
    await _send(tester, 'Explain the selection');

    expect(find.byKey(const ValueKey('assistant-response-0')), findsOneWidget);
    for (final key in ['assistant-replace-0', 'assistant-insert-0']) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    expect(_text(fixture.controller).first, 'Before old after');
    expect(fixture.controller.canUndo, isFalse);
  });

  testWidgets('no-context mode also clears old conversation before sending', (
    tester,
  ) async {
    final fixture = await _fixture(
      tester,
      (_) async => _answer('PREVIOUS_RESPONSE_PRIVATE_CONTEXT'),
    );
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    await _send(tester, 'Rewrite my selection');
    await tester.tap(find.byKey(const ValueKey('assistant-context-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No document context').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assistant-response-0')), findsNothing);
    await _send(tester, 'Write a paragraph about trees');

    expect(fixture.requests, hasLength(2));
    final request = fixture.requests.last;
    expect(_messages(request), hasLength(2));
    expect(_requestContent(request).containsKey('documentContext'), isFalse);
    expect(request.body, isNot(contains('PRIVATE_UNSELECTED_PARAGRAPH')));
    expect(request.body, isNot(contains('PREVIOUS_RESPONSE_PRIVATE_CONTEXT')));
    expect(request.body, isNot(contains('Before old after')));
    expect(request.body, isNot(contains('Writing.docx')));
    expect(request.body, isNot(contains('hostRevision')));
    expect(request.body, isNot(contains('documentId')));
  });

  testWidgets(
    'a collapsed cursor uses document context and previews insertion',
    (tester) async {
      final fixture = await _fixture(
        tester,
        (_) async => _draft(' inserted', target: 'insertion'),
        selected: false,
      );
      await tester.pumpWidget(fixture.app());
      await tester.pumpAndSettle();
      await _send(tester, 'Continue this thought');
      final context =
          _requestContent(fixture.requests.single)['documentContext']!
              as Map<String, Object?>;
      expect(context['scope'], 'document');
      expect(context['text'], 'Before old after\nPRIVATE_UNSELECTED_PARAGRAPH');
      expect(context.containsKey('documentName'), isFalse);
      expect(context.containsKey('documentId'), isFalse);
      expect(context.containsKey('hostRevision'), isFalse);
      expect(context.containsKey('paragraphCount'), isFalse);
      expect(context.containsKey('selection'), isFalse);
      expect(find.byKey(const ValueKey('assistant-replace-0')), findsNothing);
      await _tap(tester, 'assistant-insert-0');
      expect(_text(fixture.controller).first, 'Before old after');
      await _tap(tester, 'assistant-apply-edit');

      expect(_text(fixture.controller).first, 'Before old inserted after');
      fixture.controller.undo();
      expect(_text(fixture.controller).first, 'Before old after');
      expect(fixture.controller.canUndo, isFalse);
    },
  );

  testWidgets('keyless Ollama sends without opening the credential vault', (
    tester,
  ) async {
    var credentialCalls = 0;
    final fixture = await _fixture(
      tester,
      (_) async => _answer('A locally generated answer.'),
      settings: const AssistantSettings(
        providerId: 'ollama',
        model: 'local-model',
      ),
      credentials: () async {
        credentialCalls++;
        throw StateError('The credential vault is locked.');
      },
    );
    await tester.pumpWidget(fixture.app());
    await tester.pumpAndSettle();
    expect(credentialCalls, 0);
    await _send(tester, 'Improve this selection');

    expect(credentialCalls, 0);
    expect(fixture.requests, hasLength(1));
    expect(
      fixture.requests.single.url.toString(),
      'http://localhost:11434/v1/chat/completions',
    );
    expect(
      fixture.requests.single.headers.containsKey('authorization'),
      isFalse,
    );
    expect(find.byKey(const ValueKey('assistant-response-0')), findsOneWidget);
    expect(fixture.controller.canUndo, isFalse);
  });

  for (final language in [StudioLanguage.de, StudioLanguage.ar]) {
    testWidgets('panel and answer fit a 320 pixel window in ${language.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = await _fixture(
        tester,
        (_) async => _draft(
          language == StudioLanguage.ar
              ? 'هذه إجابة عربية واضحة.'
              : 'Ein hilfreicher Vorschlag für die Verständigung.',
        ),
      );
      await tester.pumpWidget(fixture.app(language: language, width: 320));
      await tester.pumpAndSettle();
      await _send(tester, 'Summarize this passage');

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('assistant-send')).hitTestable(),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('assistant-replace-0')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('assistant-replace-0')).hitTestable(),
        findsOneWidget,
      );
      final actions = find.byKey(
        const ValueKey('assistant-response-actions-0'),
      );
      expect(tester.getSize(actions).height, lessThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
      await _tap(tester, 'assistant-ai-info-0');
      expect(
        find.byKey(const ValueKey('assistant-ai-information')),
        findsOneWidget,
      );
      expect(
        find
            .byKey(const ValueKey('assistant-copy-ai-information'))
            .hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _tap(tester, 'assistant-ai-information-close');
    });
  }

  testWidgets(
    'Studio exposes a document assistant and creates no client on launch',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1000));
      final supported = StudioWindow.supported;
      StudioWindow.supported = false;
      final preferences = StudioRibbonPreferences(persist: false);
      final secrets = InMemorySecureStorage();
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
        credentials: () async => secrets,
      );
      await store.save(_settings);
      await store.saveApiKey(_settings, 'workspace-test-key');
      var clientsCreated = 0;
      var requests = 0;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        preferences.dispose();
        StudioWindow.supported = supported;
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SuiteWorkspace(
            initialWord: (
              name: 'Report.docx',
              document: WmlDocument.empty(text: 'A report to review.'),
            ),
            ribbonPreferences: preferences,
            settingsStore: StudioSettingsStore(
              backend: MemoryStudioSettingsBackend(),
            ),
            recentFiles: StudioRecentFiles(MemoryStudioSettingsBackend()),
            assistantSettingsStore: store,
            assistantClientFactory: () {
              clientsCreated++;
              return StudioAssistantClient(
                createClient: () => MockClient((_) async {
                  requests++;
                  return _answer('The report is about a review.');
                }),
              );
            },
          ),
        ),
      );
      await tester.pump();
      final controller = tester
          .widget<QudsWordEditor>(find.byType(QudsWordEditor))
          .controller;
      controller.proofing.enabled = false;
      await tester.pump(const Duration(milliseconds: 500));
      expect(clientsCreated, 0);
      expect(requests, 0);
      await tester.tap(find.byKey(const ValueKey('studio-assistant-toggle')));
      await _hostFrames(tester);
      expect(clientsCreated, 1);
      expect(requests, 0);
      expect(
        find.byKey(const ValueKey('studio-assistant-panel')),
        findsOneWidget,
      );
      await _send(tester, 'What is this report about?', pending: true);
      await _hostFrames(tester);
      expect(requests, 1);
      expect(controller.document.paragraphs.single.text, 'A report to review.');
      expect(controller.isDirty, isFalse);
      await tester.binding.setSurfaceSize(const Size(380, 780));
      await _hostFrames(tester);
      expect(
        find.byKey(const ValueKey('assistant-response-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('assistant-send')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('assistant-close')));
      await _hostFrames(tester);
      expect(
        find.byKey(const ValueKey('studio-assistant-panel')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
