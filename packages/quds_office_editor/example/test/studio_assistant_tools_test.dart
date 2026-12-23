import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_active_assistant.dart';
import 'package:quds_office_studio/studio_assistant_client.dart';
import 'package:quds_office_studio/studio_assistant_settings.dart';
import 'package:quds_office_studio/studio_assistant_tools.dart';
import 'package:quds_office_studio/studio_settings.dart';

Map<String, Object?> _plan(
  String format,
  String operation,
  Map<String, Object?> arguments,
  int revision,
) => {
  'expectRevision': revision,
  'plan': {
    'version': 1,
    'name': 'Assistant test',
    'format': format,
    'steps': [
      {'tool': '$format.$operation', 'arguments': arguments},
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'workbook plan previews before publishing and undoes in one step',
    () async {
      final controller = SheetEditorController();
      addTearDown(controller.dispose);
      final initial = controller.workbook;
      var reviewCount = 0;
      final tools = studioActiveAssistant(
        controller: controller,
        isCurrent: () => true,
        canEdit: true,
        review: (before, after) async {
          expect(controller.workbook, same(initial));
          final preview = after as StudioMacroPreview;
          expect((preview.view as Map)['cells'], [
            {'cell': 'A1', 'value': 12},
          ]);
          expect(preview.steps.single.arguments['cell'], 'A1');
          expect(preview.packageChanges, contains('xl/worksheets/sheet1.xml'));
          return ++reviewCount == 2;
        },
      );
      final plan = _plan('xlsx', 'cellValue', {
        'cell': 'A1',
        'value': 12,
      }, controller.contentRevision);
      expect(await tools.call('studio_preview_plan', plan), {'applied': false});
      expect(controller.canUndo, isFalse);
      expect(
        await tools.call('studio_preview_plan', plan),
        containsPair('applied', true),
      );
      expect(controller.sheet.cellOrNull(const SmlCellRef(0, 0))?.value, 12);
      controller.undo();
      expect(controller.workbook, same(initial));
      controller.redo();
      expect(controller.sheet.cellOrNull(const SmlCellRef(0, 0))?.value, 12);
    },
  );

  test('Word plan refuses a changed scope during preview', () async {
    final controller = WordEditorController(
      document: WmlDocument.empty(text: 'Before'),
    );
    addTearDown(controller.dispose);
    var current = true;
    final tools = studioActiveAssistant(
      controller: controller,
      isCurrent: () => current,
      canEdit: true,
      review: (_, _) async {
        current = false;
        return true;
      },
    );
    final plan = _plan('docx', 'replaceText', {
      'paragraph': 0,
      'text': 'After',
      'track': true,
    }, controller.contentRevision);
    expect(await tools.call('studio_preview_plan', plan), {'applied': false});
    expect(controller.document.paragraphs.single.text, 'Before');
    expect(controller.canUndo, isFalse);
  });

  test(
    'compiles VBA locally before reviewing the compiled editor plan',
    () async {
      final controller = SheetEditorController();
      addTearDown(controller.dispose);
      final initial = controller.workbook;
      var reviewCount = 0;
      final tools = studioActiveAssistant(
        controller: controller,
        isCurrent: () => true,
        canEdit: true,
        review: (_, _) async {
          expect(controller.workbook, same(initial));
          reviewCount++;
          return true;
        },
      );
      final compiled = await tools.call('office_macro_compile', {
        'source': {
          'language': 'vba-excel',
          'format': 'xlsx',
          'source':
              'Sub Main()\nWorksheets(1).Range("A1").Value2 = 42\nEnd Sub',
        },
      });
      expect(compiled, containsPair('steps', 1));
      expect(controller.workbook, same(initial));
      expect(reviewCount, 0);
      expect(
        await tools.call('studio_preview_plan', {
          'source': {
            'language': 'vba-excel',
            'format': 'xlsx',
            'source':
                'Sub Main()\nWorksheets(1).Range("A1").Value2 = 42\nEnd Sub',
          },
          'expectRevision': controller.contentRevision,
        }),
        containsPair('applied', true),
      );
      expect(reviewCount, 1);
      expect(controller.sheet.cellOrNull(const SmlCellRef(0, 0))?.value, 42);
      controller.undo();
      expect(controller.workbook, same(initial));
    },
  );

  for (final (automaticReads, toolName) in [
    (false, 'office_info'),
    (true, 'office_info'),
    (true, 'office_create'),
  ]) {
    testWidgets('assistant approval: $toolName, automatic=$automaticReads', (
      tester,
    ) async {
      final requests = <Map<String, Object?>>[];
      final client = StudioAssistantClient(
        createClient: () => MockClient((request) async {
          requests.add(jsonDecode(request.body) as Map<String, Object?>);
          final toolRequest = requests.length == 1;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': toolRequest ? 'tool_calls' : 'stop',
                  'message': {
                    'role': 'assistant',
                    'content': toolRequest ? null : 'Done.',
                    if (toolRequest)
                      'tool_calls': [
                        {
                          'id': 'read-1',
                          'type': 'function',
                          'function': {
                            'name': toolName,
                            'arguments': '{"path":"sample.docx"}',
                          },
                        },
                      ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(client.dispose);
      final store = StudioAssistantSettingsStore(
        settingsBackend: MemoryStudioSettingsBackend(),
      );
      await store.save(
        const AssistantSettings(providerId: 'ollama', model: 'test'),
      );
      var calls = 0;
      final tools = StudioAssistantTools(
        descriptors: const [
          {
            'name': 'office_info',
            'description': 'Inspect a file',
            'inputSchema': {'type': 'object'},
          },
          {
            'name': 'office_create',
            'description': 'Create a file',
            'inputSchema': {'type': 'object'},
          },
        ],
        automaticReadTools: const {'office_info'},
        call: (name, args) async {
          calls++;
          expect(name, toolName);
          expect(args['path'], 'sample.docx');
          return {'text': 'LOCAL_RESULT'};
        },
        isCurrent: () => true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showStudioAssistantTools(
                  context,
                  title: 'Assistant test',
                  tools: tools,
                  client: client,
                  settingsStore: store,
                ),
                child: const Text('Open tools'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open tools'));
      await tester.pumpAndSettle();
      if (automaticReads) {
        await tester.tap(find.text('Automatically read and share results'));
        await tester.pumpAndSettle();
        expect(find.textContaining(':11434'), findsWidgets);
        await tester.tap(find.text('Allow for this session'));
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byType(TextField), 'inspect the sample');
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(requests, isEmpty);
      expect(
        find.byKey(const ValueKey('assistant-sharing-consent')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('assistant-allow-sharing')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      if (!automaticReads || toolName == 'office_create') {
        expect(calls, 0);
        expect(find.text('Review tool request'), findsOneWidget);
        await tester.tap(find.text('Run tool'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(requests, hasLength(1));
        expect(find.text('Review result to share'), findsOneWidget);
        await tester.tap(find.text('Share with model'));
      }
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(requests, hasLength(2));
      final continuation = requests.last['messages']! as List;
      expect(continuation.last, containsPair('tool_call_id', 'read-1'));
      expect(continuation.last['content'], contains('LOCAL_RESULT'));
      expect(find.text('Done.'), findsOneWidget);
    });
  }
}
