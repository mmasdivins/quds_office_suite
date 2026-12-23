import 'dart:async';
import 'dart:convert';

import 'package:crispoffice_doc/crispoffice_device_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_office_automation.dart';

import 'studio_active_assistant.dart';
import 'studio_assistant_client.dart';
import 'studio_assistant_consent.dart';
import 'studio_assistant_document.dart';
import 'studio_assistant_settings.dart';
import 'studio_assistant_settings_dialog.dart';
import 'studio_document_formatting.dart';
import 'studio_document_assistant_prompt.dart';
import 'studio_formatted_text.dart';
import 'studio_strings.dart';

enum _WritingTask { ask, draft, improve, summarize, shorten, translate }

final class _AssistantTurn {
  _AssistantTurn({
    required this.prompt,
    required this.response,
    required this.document,
    required this.task,
    required this.origin,
    this.draft,
    this.plan,
    this.zoteroAction,
  });

  final String prompt;
  final AssistantResponse response;
  final StudioAssistantDocument document;
  final _WritingTask task;
  final OfficeAiOrigin origin;
  final StudioDocumentDraft? draft;
  final StudioDocumentPlan? plan;
  final ZoteroCitingCommand? zoteroAction;
  bool applied = false;
  bool reviewing = false;
}

/// Document-local conversation chrome. Send shares document context with the
/// configured provider. Responses stay in memory until a reviewed proposal is
/// accepted through the shared document contract.
class StudioAssistantPanel extends StatefulWidget {
  const StudioAssistantPanel({
    super.key,
    required this.controller,
    required this.documentId,
    required this.documentName,
    required this.onClose,
    this.canMutate = true,
    this.language = StudioLanguage.en,
    this.client,
    this.settingsStore,
    this.onOpenEditorTools,
    this.onOpenFileTools,
    this.onZoteroAction,
  });

  final WordEditorController controller;
  final Object documentId;
  final String documentName;
  final VoidCallback onClose;
  final bool canMutate;
  final StudioLanguage language;

  /// Injected clients are owned by the host; the panel cancels its own work.
  final StudioAssistantClient? client;
  final StudioAssistantSettingsStore? settingsStore;
  final VoidCallback? onOpenEditorTools;
  final VoidCallback? onOpenFileTools;
  final Future<void> Function(ZoteroCitingCommand)? onZoteroAction;

  @override
  State<StudioAssistantPanel> createState() => _StudioAssistantPanelState();
}

class _StudioAssistantPanelState extends State<StudioAssistantPanel> {
  late final _client = widget.client ?? StudioAssistantClient();
  late final _store = widget.settingsStore ?? StudioAssistantSettingsStore();
  final _prompt = TextEditingController();
  final _promptFocus = FocusNode(debugLabel: 'assistant-prompt');
  final _scroll = ScrollController();
  final _turns = <_AssistantTurn>[];
  AssistantSettings _settings = const AssistantSettings();
  AssistantCancellationToken? _cancellation;
  late DocAssistantScope _scope = widget.controller.caret.isCollapsed
      ? DocAssistantScope.document
      : DocAssistantScope.selection;
  bool _shareDocumentParts = false;
  bool _sharingAllowed = false;
  _WritingTask _task = _WritingTask.ask;
  bool _loading = true;
  bool _busy = false;
  bool _configuring = false;
  int _request = 0;
  String? _pendingPrompt;
  String? _error;
  String? _notice;

  String _t(String en, String de, String ar) => switch (widget.language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_documentChanged);
    unawaited(_loadSettings());
  }

  @override
  void didUpdateWidget(StudioAssistantPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_documentChanged);
      widget.controller.addListener(_documentChanged);
    }
    if (!identical(oldWidget.documentId, widget.documentId) ||
        !identical(oldWidget.controller, widget.controller)) {
      _cancel(clearNotice: true);
      _turns.clear();
      _prompt.clear();
      _error = null;
      _shareDocumentParts = false;
      _sharingAllowed = false;
      _scope = widget.controller.caret.isCollapsed
          ? DocAssistantScope.document
          : DocAssistantScope.selection;
    }
  }

  @override
  void dispose() {
    _request++;
    _cancellation?.cancel();
    widget.controller.removeListener(_documentChanged);
    if (widget.client == null) _client.dispose();
    _prompt.dispose();
    _promptFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _documentChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSettings() async {
    try {
      final settings = await _store.load();
      if (mounted) setState(() => _settings = settings);
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _message(Object error) => switch (error) {
    AssistantException() => error.message,
    DocException() => error.message,
    OfficeMacroException() => error.message,
    _ => _t(
      'The assistant could not complete this action. Check the settings and try again.',
      'Der Assistent konnte diese Aktion nicht abschließen. Prüfen Sie die Einstellungen und versuchen Sie es erneut.',
      'تعذر على المساعد إكمال هذا الإجراء. تحقق من الإعدادات ثم أعد المحاولة.',
    ),
  };

  Future<void> _configure() async {
    if (_busy || _configuring) return;
    setState(() => _configuring = true);
    try {
      final next = await showStudioAssistantSettings(
        context,
        store: _store,
        client: _client,
        initial: _settings,
        language: widget.language,
      );
      if (!mounted || next == null) return;
      setState(() {
        // A provider or model change starts a fresh conversation; no previous
        // document content is silently forwarded to the newly selected route.
        if (jsonEncode(next.toJson()) != jsonEncode(_settings.toJson())) {
          _turns.clear();
          _sharingAllowed = false;
        }
        _settings = next;
        _error = null;
        _notice = null;
      });
    } finally {
      if (mounted) setState(() => _configuring = false);
    }
  }

  StudioAssistantDocument _capture() => StudioAssistantDocument.capture(
    controller: widget.controller,
    documentId: widget.documentId,
    documentName: widget.documentName,
    scope: _scope,
  );

  String _taskLabel(_WritingTask task) => switch (task) {
    _WritingTask.ask => _t('Ask', 'Fragen', 'سؤال'),
    _WritingTask.draft => _t('Draft', 'Entwerfen', 'صياغة'),
    _WritingTask.improve => _t(
      'Improve writing',
      'Text verbessern',
      'تحسين النص',
    ),
    _WritingTask.summarize => _t('Summarize', 'Zusammenfassen', 'تلخيص'),
    _WritingTask.shorten => _t('Shorten', 'Kürzen', 'اختصار'),
    _WritingTask.translate => _t('Translate', 'Übersetzen', 'ترجمة'),
  };

  String _defaultPrompt(_WritingTask task) => switch (task) {
    _WritingTask.ask => '',
    _WritingTask.draft => _t(
      'Draft a paragraph about ',
      'Entwirf einen Absatz über ',
      'اكتب فقرة عن ',
    ),
    _WritingTask.improve => _t(
      'Improve clarity and style while preserving the meaning.',
      'Verbessere Klarheit und Stil und erhalte die Aussage.',
      'حسّن الوضوح والأسلوب مع الحفاظ على المعنى.',
    ),
    _WritingTask.summarize => _t(
      'Summarize the main points concisely.',
      'Fasse die wichtigsten Punkte prägnant zusammen.',
      'لخّص النقاط الرئيسية بإيجاز.',
    ),
    _WritingTask.shorten => _t(
      'Make this text more concise without losing important information.',
      'Kürze den Text, ohne wichtige Informationen zu verlieren.',
      'اختصر النص مع الحفاظ على المعلومات المهمة.',
    ),
    _WritingTask.translate => _t(
      'Translate this text into German.',
      'Übersetze diesen Text ins Englische.',
      'ترجم هذا النص إلى العربية.',
    ),
  };

  void _chooseTask(_WritingTask task) {
    setState(() {
      _task = task;
      _prompt.text = _defaultPrompt(task);
      _prompt.selection = TextSelection.collapsed(offset: _prompt.text.length);
    });
    _promptFocus.requestFocus();
  }

  String get _documentPartsLabel =>
      _t('Document and parts', 'Dokument und Bestandteile', 'المستند وأجزاؤه');

  String _scopeLabel(DocAssistantScope scope) => switch (scope) {
    DocAssistantScope.selection => _t(
      'Selected text',
      'Markierter Text',
      'النص المحدد',
    ),
    DocAssistantScope.document => _t(
      'Document text',
      'Dokumenttext',
      'نص المستند',
    ),
    DocAssistantScope.none => _t(
      'No document context',
      'Ohne Dokumentkontext',
      'بدون سياق المستند',
    ),
  };

  List<Map<String, Object?>> _messages(
    String prompt,
    StudioAssistantDocument document,
  ) {
    final history = <Map<String, Object?>>[];
    var historyChars = 0;
    // Keep complete pairs only; bounded conversation history is never saved.
    for (final turn in _turns.reversed.take(4)) {
      final count = turn.prompt.length + turn.response.text.length;
      if (historyChars + count > 16000) break;
      historyChars += count;
      history.insertAll(0, [
        {'role': 'user', 'content': turn.prompt},
        {'role': 'assistant', 'content': turn.response.text},
      ]);
    }
    return [
      {'role': 'system', 'content': studioDocumentAssistantPrompt},
      ...history,
      {
        'role': 'user',
        'content': jsonEncode({
          'task': _task.name,
          'request': prompt,
          if (_scope != DocAssistantScope.none)
            'documentContext': document.context.toInferenceJson(),
        }),
      },
    ];
  }

  Future<
    (
      AssistantResponse,
      StudioDocumentDraft?,
      StudioDocumentPlan?,
      ZoteroCitingCommand?,
    )
  >
  _completeWriting(
    AssistantSettings settings,
    String key,
    String prompt,
    List<Map<String, Object?>> messages,
    StudioAssistantDocument document,
    AssistantCancellationToken cancellation, {
    required Set<String> targets,
    required bool preserveFormatting,
  }) async {
    final canInspect =
        settings.documentTools &&
        document.context.scope != DocAssistantScope.none;
    final canReadStructure =
        canInspect &&
        document.context.scope == DocAssistantScope.document &&
        !document.context.truncated;
    final canReadParts = canReadStructure && _shareDocumentParts;
    final selectedScope = document.context.scope == DocAssistantScope.selection;
    final canPlan =
        settings.documentTools &&
        widget.canMutate &&
        document.canInsert &&
        document.controller.canApplyAutomationDocument &&
        (targets.contains('paragraph_range') ||
            (selectedScope &&
                !preserveFormatting &&
                document.hasSelection &&
                !document.context.truncated &&
                !document.context.selectionTruncated));
    final formattedText =
        widget.canMutate &&
            settings.documentTools &&
            document.isCurrent(documentId: widget.documentId)
        ? StudioFormattedText.capture(document)
        : null;
    final canProposeZotero =
        canReadStructure &&
        !preserveFormatting &&
        widget.canMutate &&
        document.canInsert &&
        widget.onZoteroAction != null;
    final editTargets = preserveFormatting ? const <String>{} : targets;
    final searchKey = await _store.loadEnabledSearchKey(settings);
    final canSearch = searchKey != null;
    final tools = studioDocumentFunctions(
      editTargets: editTargets,
      webSearch: canSearch,
      canInspect: canInspect,
      canReadStructure: canReadStructure,
      canPlan: canPlan,
      canReplaceFormattedText: formattedText != null,
      canReadFormatting: canInspect,
      canReadParts: canReadParts,
      canReadCitations: canReadStructure,
      canProposeZotero: canProposeZotero,
      canFindDocumentText: canReadStructure,
    );
    if (canInspect) {
      final request = messages.removeLast();
      final input =
          jsonDecode(request['content']! as String) as Map<String, Object?>;
      input['editTargets'] = editTargets.toList();
      if (canReadParts) input['documentPartsShared'] = true;
      if (preserveFormatting && formattedText != null) {
        input['formattedText'] = formattedText.toInferenceJson();
      } else if (preserveFormatting) {
        input['formattingPreservation'] =
            'Unavailable for this scope. Suggest sharing a smaller editable '
            'selection. Do not propose a whole-document rewrite.';
      }
      if (canReadStructure &&
          document.isCurrent(documentId: widget.documentId)) {
        input['documentStructure'] = _documentStructure(document, 0);
        if (canPlan && !preserveFormatting) {
          final quote = RegExp(
            r'["\u201c\u201e]([^"\u201c\u201d\r\n]{2,160})["\u201c\u201d]',
          ).firstMatch(prompt)?.group(1);
          if (quote != null) {
            final matches = WordFind.find(
              document.controller.document,
              WordFindQuery(find: quote, matchCase: true),
              limit: 6,
            );
            if (matches.isNotEmpty && matches.length < 6) {
              input['quotedTextMatches'] = matches
                  .map((match) => match.toJson())
                  .toList();
              if (matches.length == 1) {
                input['quotedParagraphFormatting'] = studioDocumentFormatting(
                  document,
                  {'paragraph': matches.single.paragraph},
                );
              }
            }
          }
        }
      }
      messages.add({...request, 'content': jsonEncode(input)});
    }
    Future<WmlDocument>? partSnapshot;
    Future<Map<String, Object?>> readParts(
      Map<String, Object?> Function(WmlDocument) read,
    ) async {
      if (!document.isCurrent(documentId: widget.documentId)) {
        return {'error': 'The shared document changed.'};
      }
      // Plans edit a reopened DOCX. Use that same representation for part
      // coordinates, including prefixes materialized when a new note is saved.
      final source = await (partSnapshot ??= OfficeIsolateSave.word(
        document.controller.document,
      ).then(OfficeIsolateOpen.wordDocument));
      cancellation.throwIfCancelled();
      if (!document.isCurrent(documentId: widget.documentId)) {
        return {'error': 'The shared document changed.'};
      }
      return read(source);
    }

    var repairRequested = false;
    var repairing = false;
    for (var round = 0; round < 6; round++) {
      final response = await _client.complete(
        settings: settings,
        apiKey: key,
        messages: messages,
        tools: round == 5 && !repairing ? const [] : tools,
        cancellation: cancellation,
      );
      repairing = false;
      cancellation.throwIfCancelled();
      if (response.toolCalls.isEmpty) return (response, null, null, null);
      final calls = response.toolCalls;
      if (calls.length > 4 ||
          calls.map((call) => call.id).toSet().length != calls.length) {
        throw const AssistantException(
          AssistantErrorCode.invalidResponse,
          'The model returned too many tool calls or repeated a call ID.',
        );
      }
      if (canProposeZotero &&
          calls.length == 1 &&
          calls.single.name == 'propose_zotero_action') {
        final args = calls.single.arguments;
        final command = switch (args['action']) {
          'change_style' => ZoteroCitingCommand.setDocPrefs,
          'refresh' => ZoteroCitingCommand.refresh,
          _ => null,
        };
        if (command == null || args.length != 1) {
          throw const AssistantException(
            AssistantErrorCode.invalidResponse,
            'Choose a supported Zotero action.',
          );
        }
        return (
          AssistantResponse(
            text: command == ZoteroCitingCommand.setDocPrefs
                ? 'Choose the citation style in Zotero. Zotero will update the active citations and bibliography together.'
                : 'Refresh the active citations and bibliography with Zotero.',
            usage: response.usage,
            reportedModel: response.reportedModel,
          ),
          null,
          null,
          command,
        );
      }
      if (calls.length == 1) {
        final call = calls.single;
        try {
          if (call.name == 'propose_formatted_text' && formattedText != null) {
            final plan = formattedText.proposal(call.arguments);
            return (
              AssistantResponse(
                text: _t(
                  'Text changes are ready for review.',
                  'Die Textänderungen können geprüft werden.',
                  'تغييرات النص جاهزة للمراجعة.',
                ),
                usage: response.usage,
                reportedModel: response.reportedModel,
              ),
              null,
              plan,
              null,
            );
          }
          if (call.name == 'propose_document_edit' && editTargets.isNotEmpty) {
            final draft = StudioDocumentDraft.parse(
              call.arguments,
              editTargets,
            );
            return (
              AssistantResponse(
                text: draft.text,
                usage: response.usage,
                reportedModel: response.reportedModel,
              ),
              draft,
              null,
              null,
            );
          }
          if (call.name == 'propose_document_edit' && formattedText != null) {
            throw const AssistantException(
              AssistantErrorCode.invalidResponse,
              'Use propose_formatted_text and the supplied span IDs to keep formatting.',
            );
          }
        } on AssistantException catch (error) {
          if (repairRequested || round == 5) rethrow;
          repairRequested = repairing = true;
          messages.addAll([
            response.toMessage(),
            {
              'role': 'tool',
              'tool_call_id': call.id,
              'content': jsonEncode({
                'status': 'invalid_proposal',
                'message': error.message,
                'instruction':
                    'Submit one corrected proposal using the available tool schema. Use the existing request and context.',
              }),
            },
          ]);
          continue;
        }
      }
      if (calls.length == 1 &&
          calls.single.name == 'propose_document_plan' &&
          canPlan) {
        final plan = StudioDocumentPlan.parse(
          calls.single.arguments,
          allowParts: canReadParts,
          preserveFormatting: preserveFormatting,
        );
        plan.validateSelection(document);
        final count = plan.macro.steps.length;
        return (
          AssistantResponse(
            text: _t(
              '$count proposed document operations.',
              '$count vorgeschlagene Dokumentoperationen.',
              '$count عمليات مقترحة على المستند.',
            ),
            usage: response.usage,
            reportedModel: response.reportedModel,
          ),
          null,
          plan,
          null,
        );
      }
      messages.add(response.toMessage());
      for (final call in calls) {
        cancellation.throwIfCancelled();
        final Map<String, Object?> result;
        switch (call.name) {
          case 'propose_document_edit'
              when editTargets.isNotEmpty || formattedText != null:
          case 'propose_formatted_text' when formattedText != null:
          case 'propose_document_plan' when canPlan:
          case 'propose_zotero_action' when canProposeZotero:
            result = {
              'status': 'review_not_started',
              'message':
                  'Use the tool results and submit one document edit proposal in a separate response.',
            };
          case 'inspect_document' when canInspect && call.arguments.isEmpty:
            final captured = document.context;
            result = {
              'scope': captured.scope.name,
              'hasSelection': document.hasSelection,
              'truncated': captured.truncated || captured.selectionTruncated,
              'paragraphCount': captured.paragraphCount,
              'editTargets': editTargets.toList(),
              'webSearch': canSearch,
            };
          case 'document_operations' when canPlan:
            result = _documentOperations(
              call.arguments,
              selectedScope: selectedScope,
              preserveFormatting: preserveFormatting,
            );
          case 'read_formatted_text' when formattedText != null:
            final offset = call.arguments['offset'] ?? 0;
            result =
                offset is int &&
                    offset >= 0 &&
                    call.arguments.keys.every((key) => key == 'offset') &&
                    document.isCurrent(documentId: widget.documentId)
                ? formattedText.toInferenceJson(offset: offset)
                : {'error': 'Use a valid offset in the current document.'};
          case 'list_document_parts' when canReadParts:
            result = await readParts(
              (source) => studioListDocumentParts(source, call.arguments),
            );
          case 'read_document_part' when canReadParts:
            result = await readParts(
              (source) => studioReadDocumentPart(source, call.arguments),
            );
          case 'read_document_formatting' when canInspect:
            result = document.isCurrent(documentId: widget.documentId)
                ? studioDocumentFormatting(document, call.arguments)
                : {'error': 'The shared document changed.'};
          case 'read_document_citations' when canReadStructure:
            result = canReadParts
                ? await readParts(
                    (source) => studioDocumentCitations(
                      source,
                      call.arguments,
                      includeParts: true,
                    ),
                  )
                : document.isCurrent(documentId: widget.documentId)
                ? studioDocumentCitations(
                    document.controller.document,
                    call.arguments,
                    includeParts: false,
                  )
                : {'error': 'The shared document changed.'};
          case 'read_document_styles' when canReadStructure:
            result = document.isCurrent(documentId: widget.documentId)
                ? studioDocumentStyles(
                    document.controller.document,
                    call.arguments,
                  )
                : {'error': 'The shared document changed.'};
          case 'find_document_text' when canReadStructure:
            if (canReadParts && (call.arguments['scope'] ?? 'body') != 'body') {
              result = await readParts(
                (source) => _findDocumentText(
                  document,
                  call.arguments,
                  includeParts: true,
                  source: source,
                ),
              );
            } else {
              result = _findDocumentText(
                document,
                call.arguments,
                includeParts: false,
              );
            }
          case 'read_document_structure' when canReadStructure:
            final offset = call.arguments['offset'];
            final paragraphs = document.controller.document.paragraphs.toList();
            if (call.arguments.length != 1 ||
                offset is! int ||
                offset < 0 ||
                offset > paragraphs.length ||
                !document.isCurrent(documentId: widget.documentId)) {
              result = {'error': 'Use a valid offset in the current document.'};
            } else {
              result = _documentStructure(document, offset);
            }
          case 'web_search' when canSearch:
            final query = call.arguments['query'];
            if (call.arguments.length != 1 ||
                query is! String ||
                query.trim().isEmpty ||
                query.length > 300) {
              throw const AssistantException(
                AssistantErrorCode.invalidResponse,
                'The assistant returned an invalid web search query.',
              );
            }
            if (!mounted) {
              cancellation.cancel();
              cancellation.throwIfCancelled();
            }
            final approved =
                !settings.confirmWebSearch || await _approveSearch(query);
            cancellation.throwIfCancelled();
            result = approved
                ? await _client.searchWeb(
                    query: query,
                    apiKey: searchKey,
                    cancellation: cancellation,
                  )
                : {'error': 'The user declined this web query.'};
          default:
            throw const AssistantException(
              AssistantErrorCode.invalidResponse,
              'The assistant requested a tool outside the current scope.',
            );
        }
        messages.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': jsonEncode(result),
        });
      }
    }
    throw const AssistantException(
      AssistantErrorCode.invalidResponse,
      'The assistant exceeded the document tool limit.',
    );
  }

  Map<String, Object?> _documentStructure(
    StudioAssistantDocument document,
    int offset,
  ) {
    final paragraphs = document.controller.document.paragraphs.toList();
    return {
      'total': paragraphs.length,
      'indexBase': 0,
      'paragraphs': [
        for (final (index, paragraph)
            in paragraphs.skip(offset).take(24).indexed)
          {
            'index': offset + index,
            'style': paragraph.properties.styleId ?? 'Normal',
            'headingLevel': ?paragraph.properties.headingLevel,
            if (paragraph.properties.headingLevel case final level?)
              'sectionEndParagraph': _sectionEnd(
                paragraphs,
                offset + index,
                level,
              ),
            'text': String.fromCharCodes(paragraph.text.runes.take(180)),
          },
      ],
    };
  }

  Map<String, Object?> _documentOperations(
    Map<String, Object?> arguments, {
    required bool selectedScope,
    required bool preserveFormatting,
  }) {
    const format = OfficeMacroFormat.docx;
    final names = OfficeOperationCatalog.fields(format).keys
        .where(
          (name) =>
              !preserveFormatting ||
              name == 'replaceRunText' ||
              name == 'replaceStyledParagraph',
        )
        .where(
          (name) => selectedScope
              ? studioSelectionRangeOperations.contains(name) ||
                    studioSelectionParagraphOperations.contains(name)
              : name != 'protection' && name != 'recordAiOrigin',
        )
        .toList();
    final operation = arguments['operation'];
    if (arguments.isEmpty) return {'operations': names};
    if (arguments.length == 1 &&
        operation is String &&
        names.contains(operation)) {
      return operationSchema(format, operation);
    }
    return {'error': 'Choose an available operation by name.'};
  }

  Map<String, Object?> _findDocumentText(
    StudioAssistantDocument document,
    Map<String, Object?> arguments, {
    required bool includeParts,
    WmlDocument? source,
  }) {
    final text = arguments['text'];
    final matchCase = arguments['matchCase'];
    final wholeWord = arguments['wholeWord'];
    final scope = arguments['scope'] ?? 'body';
    final format = arguments['match'] ?? const <String, Object?>{};
    if (!document.isCurrent(documentId: widget.documentId) ||
        (text != null &&
            (text is! String || text.trim().isEmpty || text.length > 256)) ||
        (matchCase != null && matchCase is! bool) ||
        (wholeWord != null && wholeWord is! bool) ||
        (scope != 'body' && !includeParts) ||
        format is! Map<String, Object?> ||
        arguments.keys.any(
          (key) => !const {
            'text',
            'matchCase',
            'wholeWord',
            'scope',
            'match',
          }.contains(key),
        )) {
      return {
        'error':
            'Use literal text or formatting filters in a shared search scope.',
      };
    }
    try {
      final query = WordFindQuery(
        find: text as String? ?? '',
        matchCase: matchCase as bool? ?? false,
        wholeWord: wholeWord as bool? ?? false,
        scope: WordFindScope.values.byName('$scope'),
        match: format,
      );
      final matches = WordFind.find(
        source ?? document.controller.document,
        query,
        limit: 49,
      );
      return {
        'matches': [for (final match in matches.take(48)) match.toJson()],
        'truncated': matches.length > 48,
      };
    } on ArgumentError {
      return {
        'error': 'Use a listed story scope and supported formatting values.',
      };
    }
  }

  static int _sectionEnd(
    List<WmlParagraph> paragraphs,
    int heading,
    int level,
  ) {
    final next = paragraphs.indexWhere(
      (paragraph) => (paragraph.properties.headingLevel ?? 10) <= level,
      heading + 1,
    );
    return next < 0 ? paragraphs.length - 1 : next - 1;
  }

  String _replacementSource(StudioDocumentDraft draft) {
    if (draft.range case final range?) {
      final first = range.start + 1;
      final last = range.end + 1;
      final numbers = first == last ? '$first' : '$first–$last';
      return _t(
        'Original paragraphs ($numbers)',
        'Ursprüngliche Absätze ($numbers)',
        'الفقرات الأصلية ($numbers)',
      );
    }
    return draft.target == 'document'
        ? _t('Original document', 'Ursprüngliches Dokument', 'المستند الأصلي')
        : _t(
            'Original selection',
            'Ursprüngliche Auswahl',
            'النص المحدد الأصلي',
          );
  }

  Future<bool> _approveSearch(String query) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _t(
              'Send search to Tavily?',
              'Suche an Tavily senden?',
              'إرسال البحث إلى Tavily؟',
            ),
          ),
          content: SelectableText(query),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t('Search', 'Suchen', 'بحث')),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _send() async {
    if (_busy || _loading || _configuring) return;
    if (crispOfficeAiAndMcpRestricted) {
      setState(
        () => _error = 'AI and MCP are disabled by your device administrator.',
      );
      return;
    }
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) return;
    if (_settings.model.isEmpty) {
      await _configure();
      return;
    }
    final request = ++_request;
    final cancellation = AssistantCancellationToken();
    _cancellation = cancellation;
    final identity = widget.documentId;
    final task = _task;
    final settings = _settings;
    setState(() {
      _busy = true;
      _pendingPrompt = prompt;
      _error = null;
      _notice = null;
    });
    _scrollToEnd();
    try {
      final document = _capture();
      if (_scope == DocAssistantScope.selection &&
          document.context.text.isEmpty) {
        throw AssistantException(
          AssistantErrorCode.configuration,
          _t(
            'Select some text, or choose Document text as context.',
            'Markieren Sie Text oder wählen Sie Dokumenttext als Kontext.',
            'حدد نصًا أو اختر نص المستند كسياق.',
          ),
        );
      }
      if (!_sharingAllowed) {
        final scope = _shareDocumentParts
            ? _documentPartsLabel
            : _scopeLabel(_scope);
        final allowed = await confirmStudioAiSharing(
          context,
          language: widget.language,
          settings: settings,
          dataDescription: _t(
            'Studio sends your prompt, recent conversation and the context set below. Parts can include headers, footers, notes and comments.\n\nContext: $scope',
            'Studio sendet Ihre Nachricht, den bisherigen Gesprächsverlauf und den unten gewählten Kontext. Bestandteile können Kopf- und Fußzeilen, Noten und Kommentare enthalten.\n\nKontext: $scope',
            'يرسل Studio رسالتك والمحادثة الأخيرة والسياق المحدد. قد تشمل الأجزاء الرؤوس والتذييلات والملاحظات والتعليقات.\n\nالسياق: $scope',
          ),
        );
        if (!allowed ||
            !mounted ||
            request != _request ||
            !document.isCurrent(documentId: widget.documentId)) {
          return;
        }
        _sharingAllowed = true;
      }
      final messages = _messages(prompt, document);
      final key = settings.usesApiKey
          ? await _store.loadApiKey(settings) ?? ''
          : '';
      if (!mounted ||
          request != _request ||
          !identical(identity, widget.documentId)) {
        return;
      }
      cancellation.throwIfCancelled();
      final targets = <String>{
        if (settings.documentTools && widget.canMutate) ...[
          if (document.canInsert) 'insertion',
          if (document.canReplace && !document.context.selectionTruncated)
            'selection',
          if (document.canReplaceDocument) 'document',
          if (document.canTargetParagraphRange) 'paragraph_range',
        ],
      };
      final (response, draft, plan, zoteroAction) = await _completeWriting(
        settings,
        key,
        prompt,
        messages,
        document,
        cancellation,
        targets: targets,
        preserveFormatting:
            task == _WritingTask.translate ||
            RegExp(
              r'\b(?:preserve (?:the |original )?formatting|keep (?:the |original )?formatting|formatierung beibehalten)\b',
              caseSensitive: false,
              unicode: true,
            ).hasMatch(prompt),
      );
      if (!mounted ||
          request != _request ||
          !identical(identity, widget.documentId)) {
        return;
      }
      if (response.toolCalls.isNotEmpty || response.text.trim().isEmpty) {
        throw AssistantException(
          AssistantErrorCode.invalidResponse,
          _t(
            'The provider did not return a usable text answer. Try a text/chat model.',
            'Der Anbieter hat keine nutzbare Textantwort geliefert. Versuchen Sie ein Text-/Chatmodell.',
            'لم يُرجع المزود إجابة نصية صالحة. جرّب نموذج محادثة نصية.',
          ),
        );
      }
      final origin = OfficeAiOrigin.create(
        text: response.text,
        providerId: settings.provider.id,
        endpointOrigin: settings.effectiveBaseUri.origin,
        requestedModel: settings.model.trim(),
        reportedModel: response.reportedModel,
        recordedAtUtc: DateTime.now().toUtc(),
        task: task.name,
      );
      final range = draft?.range;
      final editDocument = range != null
          ? document.paragraphRange(
              range.start,
              range.end,
              documentId: identity,
            )
          : document;
      setState(() {
        _turns.add(
          _AssistantTurn(
            prompt: prompt,
            response: response,
            document: editDocument,
            task: task,
            origin: origin,
            draft: draft,
            plan: plan,
            zoteroAction: zoteroAction,
          ),
        );
        if (_turns.length > 12) _turns.removeAt(0);
        _prompt.clear();
      });
      _scrollToEnd();
    } on Object catch (error) {
      if (mounted && request == _request && !cancellation.isCancelled) {
        setState(() => _error = _message(error));
        _scrollToEnd();
      }
    } finally {
      if (mounted && request == _request) {
        setState(() {
          _busy = false;
          _pendingPrompt = null;
          _cancellation = null;
        });
      }
    }
  }

  void _cancel({bool clearNotice = false}) {
    _request++;
    _cancellation?.cancel();
    _cancellation = null;
    _busy = false;
    _pendingPrompt = null;
    _notice = clearNotice
        ? null
        : _t('Request stopped.', 'Anfrage gestoppt.', 'تم إيقاف الطلب.');
    if (!clearNotice) _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showContext() async {
    try {
      final capture = _capture();
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          key: const ValueKey('assistant-context-preview'),
          scrollable: true,
          title: Text(
            _t(
              'Document text to share',
              'Freigegebener Dokumenttext',
              'نص المستند الذي سيُرسل',
            ),
          ),
          content: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _shareDocumentParts
                      ? _documentPartsLabel
                      : _scopeLabel(_scope),
                ),
                if (_shareDocumentParts)
                  for (final part in studioDocumentParts(
                    widget.controller.document,
                  ).skip(1).take(100))
                    ExpansionTile(
                      title: Text(part.selector.values.join(' ')),
                      children: [
                        SelectableText(
                          part.paragraphs
                              .map((paragraph) => paragraph.text)
                              .join('\n'),
                        ),
                      ],
                    ),
                if (_settings.model.isNotEmpty)
                  SelectableText(_settings.effectiveBaseUri.origin),
                const SizedBox(height: 8),
                if (_scope == DocAssistantScope.document &&
                    capture.context.selectedText.isNotEmpty) ...[
                  Text(
                    _t(
                      'Selected writing target',
                      'Markierter Schreibbereich',
                      'النص المحدد للتحرير',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(capture.context.selectedText),
                  const Divider(height: 24),
                  Text(
                    _t('Document context', 'Dokumentkontext', 'سياق المستند'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                ],
                SelectableText(
                  capture.context.text.isEmpty
                      ? _t(
                          'No document text.',
                          'Kein Dokumenttext.',
                          'لا يوجد نص مستند.',
                        )
                      : capture.context.text,
                ),
                if (capture.context.truncated)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_truncationLabel),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: Text(_t('Close', 'Schließen', 'إغلاق')),
            ),
          ],
        ),
      );
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    }
  }

  Future<void> _showAssistantInfo() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('assistant-info-dialog'),
      scrollable: true,
      title: Text(
        _t(
          'About the AI Assistant',
          'Über den KI-Assistenten',
          'حول مساعد الذكاء الاصطناعي',
        ),
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _t(
                'This AI model can give wrong facts or invented references. Check answers before applying or sharing.',
                'Dieses KI-Modell kann falsche Fakten oder erfundene Quellen liefern. Prüfen Sie Antworten vor dem Übernehmen oder Teilen.',
                'قد يعطي نموذج الذكاء الاصطناعي هذا معلومات خاطئة أو مراجع مختلقة. تحقق من الإجابات قبل تطبيقها أو مشاركتها.',
              ),
              key: const ValueKey('assistant-ai-notice'),
            ),
            const SizedBox(height: 12),
            Text(
              _t(
                'Select a passage to rewrite it. Review suggested edits before applying them.',
                'Markieren Sie eine Passage zum Umschreiben. Prüfen Sie vorgeschlagene Änderungen vor dem Übernehmen.',
                'حدد مقطعًا لإعادة صياغته. راجع التعديلات المقترحة قبل تطبيقها.',
              ),
            ),
            if (_settings.model.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('${_settings.provider.label} · ${_settings.model}'),
              SelectableText(
                _t(
                  'Your message, context, and recent conversation go to ${_settings.effectiveBaseUri.origin}.',
                  'Nachricht, Kontext und letzte Gesprächsbeiträge gehen an ${_settings.effectiveBaseUri.origin}.',
                  'تُرسل رسالتك والسياق والمحادثة الأخيرة إلى ${_settings.effectiveBaseUri.origin}.',
                ),
                key: const ValueKey('assistant-recipient'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    ),
  );

  String get _truncationLabel => _t(
    'Shared document context is limited to 24,000 characters. Some text was left out; select a smaller passage for a complete review.',
    'Der freigegebene Dokumentkontext ist auf 24.000 Zeichen begrenzt. Ein Teil wurde ausgelassen; wählen Sie für eine vollständige Prüfung einen kürzeren Abschnitt.',
    'السياق المُرسل محدود بـ24,000 حرف. تم استبعاد بعض النص؛ حدد مقطعًا أقصر لمراجعته بالكامل.',
  );

  Future<void> _reviewPlan(_AssistantTurn turn) async {
    final plan = turn.plan;
    if (plan == null ||
        !widget.canMutate ||
        _busy ||
        turn.applied ||
        turn.reviewing) {
      return;
    }
    bool current() =>
        mounted &&
        turn.document.isCurrent(documentId: widget.documentId) &&
        widget.canMutate &&
        _turns.contains(turn);
    if (!current()) return;
    setState(() => turn.reviewing = true);
    try {
      final tools = studioActiveAssistant(
        controller: turn.document.controller,
        isCurrent: current,
        canEdit: true,
        review: (before, after) => _showPlanPreview(turn, before, after),
      );
      final result = await tools.call('studio_preview_plan', {
        'plan': plan.macro.toJson(),
        'parameters': plan.parameters,
        'expectRevision': turn.document.context.hostRevision,
      });
      if (mounted) {
        setState(() {
          if (result['applied'] == true) {
            turn.applied = true;
          } else if (result['isError'] == true) {
            final error = result['error'];
            _error = error is Map
                ? error['message'] as String?
                : error as String?;
          }
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => turn.reviewing = false);
    }
  }

  Future<bool> _showPlanPreview(
    _AssistantTurn turn,
    Object before,
    Object after,
  ) async {
    if (!mounted || after is! StudioMacroPreview) return false;
    final document = turn.document.controller.document;
    const encoder = JsonEncoder.withIndent('  ');
    String? source(OfficeMacroStep step) {
      final args = step.arguments;
      final expected = args['expectText'];
      if (step.tool == 'docx.replaceRunText' && expected is String) {
        return expected.length <= 90 ? expected : expected.substring(0, 90);
      }
      final index = args['paragraph'];
      if (index is! int || index < 0) return null;
      final story = args['story'] ?? 'body';
      final part = studioDocumentParts(document)
          .where(
            (part) =>
                part.selector['story'] == story &&
                part.selector.entries.every(
                  (entry) =>
                      entry.key == 'story' || args[entry.key] == entry.value,
                ),
          )
          .firstOrNull;
      final paragraph = part?.paragraphs.skip(index).firstOrNull;
      if (paragraph == null) return null;
      final run = args['run'];
      final text = run is int && run >= 0
          ? paragraph.inlines.whereType<WmlRun>().skip(run).firstOrNull?.text
          : paragraph.text;
      if (text == null) return null;
      final start = args['start'] ?? 0;
      final end = args['end'] ?? text.length;
      if (start is! int ||
          end is! int ||
          start < 0 ||
          end < start ||
          end > text.length) {
        return null;
      }
      final excerptEnd = (start + 90).clamp(start, end);
      return text.substring(start, excerptEnd);
    }

    String operationTitle(int index, OfficeMacroStep step) {
      final text = source(step);
      final story = step.arguments['story'];
      final part = story == null || story == 'body' ? '' : ' ($story)';
      return '${index + 1}. ${step.tool}$part${text == null ? '' : ' · $text'}';
    }

    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: const ValueKey('assistant-plan-preview'),
            title: Text(
              _t('Review changes', 'Änderungen prüfen', 'مراجعة التغييرات'),
            ),
            scrollable: true,
            content: SizedBox(
              width: 540,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, step) in after.steps.indexed)
                    ExpansionTile(
                      title: Text(operationTitle(index, step)),
                      children: [
                        if (step.arguments['segments']
                            case final List<Object?> segments)
                          SelectableText(
                            segments
                                .whereType<Map<String, Object?>>()
                                .map((segment) => segment['text'])
                                .join(),
                          ),
                        SelectableText(encoder.convert(step.arguments)),
                      ],
                    ),
                  ExpansionTile(
                    title: Text(
                      _t('Before and after', 'Vorher und nachher', 'قبل وبعد'),
                    ),
                    children: [
                      SelectableText(encoder.convert(before)),
                      const Divider(),
                      SelectableText(encoder.convert(after.view)),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
              FilledButton(
                key: const ValueKey('assistant-apply-plan'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  _t(
                    'Apply changes',
                    'Änderungen übernehmen',
                    'تطبيق التغييرات',
                  ),
                ),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _review(_AssistantTurn turn, DocAssistantEditMode mode) async {
    final draft = turn.draft;
    if (!widget.canMutate || _busy || turn.applied || draft?.mode != mode) {
      return;
    }
    try {
      if (!turn.document.isCurrent(documentId: widget.documentId)) {
        throw const DocException(
          DocErrorCode.revisionMismatch,
          'The document or selection changed. Generate a new suggestion before applying it.',
        );
      }
      final wholeDocument = draft!.target == 'document';
      final replacement = wholeDocument
          ? turn.document.prepareDocumentReplacement(
              draft.text,
              draft.kinds,
              origin: turn.origin,
              documentId: widget.documentId,
            )
          : null;
      final proposal = wholeDocument
          ? null
          : turn.document.proposal(
              draft.text,
              mode: mode,
              origin: turn.origin,
              blockKinds: draft.kinds,
            );
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('assistant-edit-preview'),
          scrollable: true,
          title: Text(_t('Review edit', 'Änderung prüfen', 'مراجعة التعديل')),
          content: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mode == DocAssistantEditMode.replaceSelection) ...[
                  Text(
                    _replacementSource(draft),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    proposal?.sourceText ?? turn.document.context.text,
                  ),
                  const Divider(height: 24),
                ],
                if (wholeDocument)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _t(
                        'Replacing the entire document removes its existing comments, links, notes, headers, footers, and other content. Undo restores the original.',
                        'Beim Ersetzen des gesamten Dokuments werden vorhandene Kommentare, Links, Notizen, Kopf- und Fußzeilen sowie andere Inhalte entfernt. Rückgängig stellt das Original wieder her.',
                        'يؤدي استبدال المستند بالكامل إلى إزالة التعليقات والروابط والملاحظات والرؤوس والتذييلات والمحتوى الآخر. يعيد التراجع المستند الأصلي.',
                      ),
                      key: const ValueKey(
                        'assistant-document-replacement-notice',
                      ),
                    ),
                  ),
                Text(
                  mode == DocAssistantEditMode.replaceSelection
                      ? _t('Replacement', 'Ersetzung', 'النص البديل')
                      : _t(
                          'Insert at the captured cursor or after the captured selection',
                          'Am ursprünglichen Cursor oder nach der ursprünglichen Auswahl einfügen',
                          'إدراج عند موضع المؤشر الأصلي أو بعد النص المحدد',
                        ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                _draftBody(draft),
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
            ),
            FilledButton(
              key: const ValueKey('assistant-apply-edit'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(
                wholeDocument
                    ? _t(
                        'Replace document',
                        'Dokument ersetzen',
                        'استبدال المستند',
                      )
                    : _t('Apply edit', 'Änderung übernehmen', 'تطبيق التعديل'),
              ),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true || !widget.canMutate) return;
      // Revalidate after the modal too: native menus or a host may have edited
      // or replaced the document while the preview was open.
      if (replacement != null) {
        turn.document.applyDocumentReplacement(
          replacement,
          documentId: widget.documentId,
        );
      } else {
        turn.document.apply(proposal!, documentId: widget.documentId);
      }
      setState(() {
        turn.applied = true;
        _error = null;
        _notice = _t(
          'Edit applied. Use Undo to restore the original.',
          'Änderung übernommen. Mit Rückgängig stellen Sie das Original wieder her.',
          'تم تطبيق التعديل. استخدم تراجع لاستعادة الأصل.',
        );
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    }
  }

  Future<bool> _copy(
    _AssistantTurn turn, {
    bool includeAiInformation = false,
  }) async {
    if (!mounted || !_turns.contains(turn)) return false;
    try {
      final text = includeAiInformation
          ? OfficeAiOriginBundle.create(
              text: turn.response.text,
              origin: turn.origin,
            ).toJsonString()
          : turn.response.text;
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted && _turns.contains(turn)) {
        setState(() {
          _error = null;
          _notice = includeAiInformation
              ? _t(
                  'Answer and AI information copied as JSON.',
                  'Antwort und KI-Angaben als JSON kopiert.',
                  'تم نسخ الإجابة ومعلومات الذكاء الاصطناعي بصيغة JSON.',
                )
              : _t(
                  'Text copied without AI information.',
                  'Text ohne KI-Angaben kopiert.',
                  'تم نسخ النص بدون معلومات الذكاء الاصطناعي.',
                );
        });
        _scrollToEnd();
      }
      return true;
    } on Object {
      if (mounted && _turns.contains(turn)) {
        setState(() {
          _notice = null;
          _error = _t(
            'Could not copy this answer. Try again or request a shorter answer.',
            'Die Antwort konnte nicht kopiert werden. Versuchen Sie es erneut oder fordern Sie eine kürzere Antwort an.',
            'تعذر نسخ هذه الإجابة. أعد المحاولة أو اطلب إجابة أقصر.',
          );
        });
      }
      return false;
    }
  }

  Widget _aiInformationField(String label, String value, {Key? valueKey}) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            SelectableText(value, key: valueKey),
          ],
        ),
      );

  List<Widget> _originInformationFields(
    OfficeAiOrigin origin, {
    required String keyPrefix,
    String? taskLabel,
  }) => [
    _aiInformationField(
      _t('Provider preset', 'Anbietervoreinstellung', 'إعداد المزود'),
      origin.providerId,
    ),
    _aiInformationField(
      _t('Endpoint origin', 'Zieladresse', 'عنوان الوجهة'),
      origin.endpointOrigin,
      valueKey: ValueKey('$keyPrefix-endpoint'),
    ),
    _aiInformationField(
      _t('Requested model', 'Angefordertes Modell', 'النموذج المطلوب'),
      origin.requestedModel,
      valueKey: ValueKey('$keyPrefix-requested-model'),
    ),
    _aiInformationField(
      _t(
        'Provider-reported model',
        'Vom Anbieter gemeldetes Modell',
        'النموذج الذي أبلغ عنه المزود',
      ),
      origin.reportedModel ??
          _t('Not reported', 'Nicht gemeldet', 'لم يُبلَّغ عنه'),
      valueKey: ValueKey('$keyPrefix-reported-model'),
    ),
    _aiInformationField(
      _t('Recorded at (UTC)', 'Aufgezeichnet (UTC)', 'وقت التسجيل (UTC)'),
      origin.recordedAtUtc.toIso8601String(),
      valueKey: ValueKey('$keyPrefix-recorded-at'),
    ),
    _aiInformationField(
      _t('Writing action', 'Schreibaktion', 'إجراء الكتابة'),
      taskLabel ?? origin.task,
    ),
    _aiInformationField(
      _t(
        'Text hash (SHA-256)',
        'Textprüfsumme (SHA-256)',
        'بصمة النص (SHA-256)',
      ),
      origin.textSha256,
      valueKey: ValueKey('$keyPrefix-text-hash'),
    ),
  ];

  String _documentAiStatus(OfficeAiOriginStatus status) => switch (status) {
    OfficeAiOriginStatus.matching => _t(
      'All self-declared records match their stored document body and text ranges.',
      'Alle selbst deklarierten Datensätze passen zum gespeicherten Dokumenttext und den Textbereichen.',
      'تتطابق جميع السجلات المصرّح بها ذاتيًا مع نص المستند المخزن ونطاقاته النصية.',
    ),
    OfficeAiOriginStatus.changedOrUnbound => _t(
      'Some records no longer match their stored document body.',
      'Einige Datensätze passen nicht mehr zum gespeicherten Dokumenttext.',
      'لم تعد بعض السجلات تتطابق مع نص المستند المخزن.',
    ),
    OfficeAiOriginStatus.absent => _t(
      'No AI information record was found. This does not establish human authorship.',
      'Es wurde kein KI-Datensatz gefunden. Das belegt keine menschliche Urheberschaft.',
      'لم يُعثر على سجل لمعلومات الذكاء الاصطناعي. هذا لا يثبت أن النص من تأليف إنسان.',
    ),
    OfficeAiOriginStatus.malformed => _t(
      'The stored AI information record is malformed and cannot be verified.',
      'Der gespeicherte KI-Datensatz ist fehlerhaft und kann nicht geprüft werden.',
      'سجل معلومات الذكاء الاصطناعي المخزن تالف ولا يمكن التحقق منه.',
    ),
    OfficeAiOriginStatus.unsupported => _t(
      'The stored AI information record uses an unsupported format and cannot be verified.',
      'Der gespeicherte KI-Datensatz verwendet ein nicht unterstütztes Format und kann nicht geprüft werden.',
      'يستخدم سجل معلومات الذكاء الاصطناعي المخزن صيغة غير مدعومة ولا يمكن التحقق منه.',
    ),
  };

  Future<void> _showDocumentAiInformation() async {
    final document = widget.controller.document;
    final data = document.aiOrigin;
    final verification = OfficeAiOriginData.verifyOptional(
      data,
      document.aiOriginBodyText,
    );
    final entries = data?.manifest?.entries ?? const <OfficeAiOriginEntry>[];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('assistant-document-ai-information'),
        scrollable: true,
        title: Text(
          _t(
            'Document AI information',
            'KI-Informationen zum Dokument',
            'معلومات الذكاء الاصطناعي للمستند',
          ),
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _documentAiStatus(verification.status),
                key: const ValueKey('assistant-document-ai-status'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  'These records are self-declared, unauthenticated, and apply only to the recorded text ranges.',
                  'Diese Datensätze sind selbst deklariert, nicht authentifiziert und beziehen sich nur auf die erfassten Textbereiche.',
                  'هذه السجلات مصرّح بها ذاتيًا وغير مصادق عليها، وتنطبق فقط على النطاقات النصية المسجلة.',
                ),
              ),
              if (entries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _t(
                    'The check binds each record to the full document body. An edit elsewhere can break that match without changing the generated passage.',
                    'Die Prüfung bindet jeden Datensatz an den gesamten Dokumenttext. Eine Änderung an anderer Stelle kann die Übereinstimmung aufheben, ohne die erzeugte Passage zu ändern.',
                    'يربط الفحص كل سجل بنص المستند الكامل. قد يزيل تعديل في موضع آخر هذا التطابق دون تغيير المقطع المولّد.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Text(
                  _t(
                    'Records: ${verification.entryCount} · Matching: ${verification.matchingEntries}',
                    'Datensätze: ${verification.entryCount} · Passend: ${verification.matchingEntries}',
                    'السجلات: ${verification.entryCount} · المتطابقة: ${verification.matchingEntries}',
                  ),
                  key: const ValueKey('assistant-document-ai-counts'),
                ),
                for (var index = 0; index < entries.length; index++)
                  ExpansionTile(
                    key: ValueKey('assistant-document-ai-entry-$index'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      _t(
                        'Record ${index + 1}',
                        'Datensatz ${index + 1}',
                        'السجل ${index + 1}',
                      ),
                    ),
                    subtitle: Text(
                      verification.entries[index].status ==
                              OfficeAiOriginStatus.matching
                          ? _t(
                              'Matches stored body and text range',
                              'Passt zu gespeichertem Text und Textbereich',
                              'يتطابق مع النص المخزن والنطاق النصي',
                            )
                          : _t(
                              'Changed or unbound document body',
                              'Geänderter oder nicht zugeordneter Dokumenttext',
                              'نص المستند متغير أو غير مرتبط',
                            ),
                    ),
                    children: [
                      ..._originInformationFields(
                        entries[index].origin,
                        keyPrefix: 'assistant-document-ai-entry-$index',
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('assistant-document-ai-information-close'),
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t('Close', 'Schließen', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  Future<void> _showAiInformation(_AssistantTurn turn) async {
    final origin = turn.origin;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('assistant-ai-information'),
        scrollable: true,
        title: Text(
          _t('AI information', 'KI-Informationen', 'معلومات الذكاء الاصطناعي'),
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                origin.matchesText(turn.response.text)
                    ? _t(
                        'Self-declared record matches this text.',
                        'Der selbst deklarierte Datensatz passt zu diesem Text.',
                        'يتطابق السجل المصرّح به ذاتيًا مع هذا النص.',
                      )
                    : _t(
                        'This text differs from its AI information record.',
                        'Dieser Text weicht von seinem KI-Datensatz ab.',
                        'يختلف هذا النص عن سجل معلومات الذكاء الاصطناعي الخاص به.',
                      ),
                key: const ValueKey('assistant-ai-status'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Text(
                _t(
                  'CrispOffice recorded these details. They are not authenticated by the provider.',
                  'CrispOffice hat diese Angaben aufgezeichnet. Sie sind nicht vom Anbieter authentifiziert.',
                  'سجّل CrispOffice هذه التفاصيل. لم يصادق عليها المزود.',
                ),
              ),
              ..._originInformationFields(
                origin,
                keyPrefix: 'assistant-ai',
                taskLabel: _taskLabel(turn.task),
              ),
              if (turn.response.usage case final usage?)
                _aiInformationField(
                  _t(
                    'Tokens reported by provider',
                    'Vom Anbieter gemeldete Tokens',
                    'الرموز التي أبلغ عنها المزوّد',
                  ),
                  '${usage.totalTokens}',
                ),
              if (turn.document.context.truncated)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_truncationLabel),
                ),
              const SizedBox(height: 16),
              Text(
                _t(
                  'Copy with AI information includes the answer and this record in portable JSON. Copy text includes only the answer.',
                  'Mit KI-Informationen kopieren enthält die Antwort und diesen Datensatz als portables JSON. Text kopieren enthält nur die Antwort.',
                  'يتضمن النسخ مع معلومات الذكاء الاصطناعي الإجابة وهذا السجل بصيغة JSON قابلة للنقل. نسخ النص يتضمن الإجابة فقط.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('assistant-copy-ai-information'),
            onPressed: () async {
              final copied = await _copy(turn, includeAiInformation: true);
              if (copied && dialogContext.mounted) {
                Navigator.pop(dialogContext);
              }
            },
            child: Text(
              _t(
                'Copy with AI information',
                'Mit KI-Informationen kopieren',
                'نسخ مع معلومات الذكاء الاصطناعي',
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('assistant-ai-information-close'),
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_t('Close', 'Schließen', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  Widget _turn(_AssistantTurn turn, int index) {
    final current = turn.document.isCurrent(documentId: widget.documentId);
    final canApply = widget.canMutate && !_busy && current && !turn.applied;
    return Column(
      key: ValueKey('assistant-turn-$index'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsetsDirectional.only(start: 24, bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText(turn.prompt),
        ),
        if (turn.draft case final draft?)
          KeyedSubtree(
            key: ValueKey('assistant-response-$index'),
            child: _draftBody(draft),
          )
        else
          SelectableText(
            turn.response.text,
            key: ValueKey('assistant-response-$index'),
          ),
        if (turn.document.context.truncated)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _t(
                'Shared context was truncated.',
                'Kontext wurde gekürzt.',
                'تم اختصار السياق المُرسل.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        _responseActions(turn, index, canApply: canApply),
        const Divider(height: 28),
      ],
    );
  }

  Widget _draftBody(StudioDocumentDraft draft) {
    final theme = Theme.of(context).textTheme;
    final lines = draft.text.split('\n');
    var number = 0;
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, kind) in draft.kinds.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                switch (kind) {
                  DocAssistantBlockKind.bullet => '• ${lines[index]}',
                  DocAssistantBlockKind.numbered =>
                    '${++number}. ${lines[index]}',
                  _ => lines[index],
                },
                style: switch (kind) {
                  DocAssistantBlockKind.title => theme.titleLarge,
                  DocAssistantBlockKind.heading => theme.titleMedium,
                  DocAssistantBlockKind.subheading => theme.titleSmall,
                  _ => theme.bodyMedium,
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _responseActions(
    _AssistantTurn turn,
    int index, {
    required bool canApply,
  }) {
    final draft = turn.draft;
    final insertion = draft?.mode == DocAssistantEditMode.insert;
    return Row(
      key: ValueKey('assistant-response-actions-$index'),
      children: [
        IconButton(
          key: ValueKey('assistant-copy-$index'),
          style: _toolbarButtonStyle,
          onPressed: () => _copy(turn),
          tooltip: _t('Copy text', 'Text kopieren', 'نسخ النص'),
          icon: const Icon(Icons.copy_outlined, size: 18),
        ),
        IconButton(
          key: ValueKey('assistant-ai-info-$index'),
          style: _toolbarButtonStyle,
          onPressed: () => _showAiInformation(turn),
          tooltip: _t(
            'AI information',
            'KI-Informationen',
            'معلومات الذكاء الاصطناعي',
          ),
          icon: const Icon(Icons.info_outline, size: 18),
        ),
        if (turn.zoteroAction case final action?)
          Flexible(
            child: OutlinedButton(
              key: ValueKey('assistant-zotero-$index'),
              onPressed: canApply && widget.onZoteroAction != null
                  ? () async {
                      if (turn.document.isCurrent(
                        documentId: widget.documentId,
                      )) {
                        await widget.onZoteroAction?.call(action);
                      }
                    }
                  : null,
              child: Text(_t('Open Zotero', 'Zotero öffnen', 'فتح Zotero')),
            ),
          )
        else if (turn.plan != null)
          Flexible(
            child: OutlinedButton(
              key: ValueKey('assistant-plan-$index'),
              onPressed: canApply && !turn.reviewing
                  ? () => _reviewPlan(turn)
                  : null,
              child: Text(
                turn.applied
                    ? _t('Applied', 'Übernommen', 'تم التطبيق')
                    : _t(
                        'Review changes',
                        'Änderungen prüfen',
                        'مراجعة التغييرات',
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
        else if (draft != null)
          Flexible(
            child: OutlinedButton(
              key: ValueKey(
                insertion
                    ? 'assistant-insert-$index'
                    : 'assistant-replace-$index',
              ),
              onPressed: canApply ? () => _review(turn, draft.mode) : null,
              child: Text(
                turn.applied
                    ? _t('Applied', 'Übernommen', 'تم التطبيق')
                    : insertion
                    ? _t(
                        'Review insertion',
                        'Einfügung prüfen',
                        'مراجعة الإدراج',
                      )
                    : _t(
                        'Review replacement',
                        'Ersetzung prüfen',
                        'مراجعة الاستبدال',
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  static const _toolbarButtonStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(40, 40)),
    padding: WidgetStatePropertyAll(EdgeInsets.zero),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  Widget _composerToolbar() => Row(
    key: const ValueKey('assistant-composer-toolbar'),
    children: [
      Expanded(
        child: Semantics(
          label: _t(
            'Context to share',
            'Freigegebener Kontext',
            'السياق المُرسل',
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<({DocAssistantScope scope, bool parts})>(
              key: ValueKey('assistant-context-${_scope.name}'),
              value: (scope: _scope, parts: _shareDocumentParts),
              isExpanded: true,
              items: [
                for (final scope in DocAssistantScope.values)
                  DropdownMenuItem(
                    value: (scope: scope, parts: false),
                    child: Text(
                      _scopeLabel(scope),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                DropdownMenuItem(
                  value: (scope: DocAssistantScope.document, parts: true),
                  child: Text(
                    _documentPartsLabel,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (choice) {
                      if (choice == null ||
                          (choice.scope == _scope &&
                              choice.parts == _shareDocumentParts)) {
                        return;
                      }
                      setState(() {
                        _scope = choice.scope;
                        _shareDocumentParts = choice.parts;
                        _sharingAllowed = false;
                        _turns.clear();
                        _error = null;
                        _notice = null;
                      });
                    },
            ),
          ),
        ),
      ),
      IconButton(
        key: const ValueKey('assistant-review-context'),
        style: _toolbarButtonStyle,
        onPressed: _busy ? null : _showContext,
        tooltip: _t(
          'Review shared text',
          'Freigegebenen Text prüfen',
          'مراجعة النص المُرسل',
        ),
        icon: const Icon(Icons.visibility_outlined, size: 20),
      ),
      PopupMenuButton<_WritingTask>(
        key: const ValueKey('assistant-writing-action'),
        enabled: !_busy && !_loading && !_configuring,
        tooltip:
            '${_t('Writing action', 'Schreibaktion', 'إجراء الكتابة')} · ${_taskLabel(_task)}',
        style: _toolbarButtonStyle,
        initialValue: _task,
        onSelected: _chooseTask,
        icon: const Icon(Icons.edit_note, size: 20),
        itemBuilder: (_) => [
          for (final task in _WritingTask.values)
            CheckedPopupMenuItem(
              key: ValueKey('assistant-task-${task.name}'),
              value: task,
              checked: task == _task,
              child: Text(_taskLabel(task)),
            ),
        ],
      ),
      IconButton(
        key: const ValueKey('assistant-clear'),
        style: _toolbarButtonStyle,
        tooltip: _t('New conversation', 'Neue Unterhaltung', 'محادثة جديدة'),
        onPressed: _busy
            ? null
            : () => setState(() {
                _turns.clear();
                _error = null;
                _notice = null;
                _task = _WritingTask.ask;
              }),
        icon: const Icon(Icons.add_comment_outlined, size: 20),
      ),
      if (_busy)
        IconButton.outlined(
          key: const ValueKey('assistant-stop'),
          style: _toolbarButtonStyle,
          tooltip: _t('Stop', 'Stopp', 'إيقاف'),
          onPressed: () => setState(_cancel),
          icon: const Icon(Icons.stop, size: 18),
        )
      else
        IconButton.filled(
          key: const ValueKey('assistant-send'),
          style: _toolbarButtonStyle,
          tooltip: _settings.model.isEmpty
              ? _t('Choose a model', 'Modell wählen', 'اختر نموذجًا')
              : _t(
                  'Send to ${_settings.effectiveBaseUri.origin}',
                  'Senden an ${_settings.effectiveBaseUri.origin}',
                  'إرسال إلى ${_settings.effectiveBaseUri.origin}',
                ),
          onPressed: _loading || _configuring || _prompt.text.trim().isEmpty
              ? null
              : _send,
          icon: const Icon(Icons.arrow_upward, size: 18),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('studio-assistant-panel'),
    elevation: 4,
    color: Theme.of(context).colorScheme.surface,
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
      },
      child: Focus(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 4),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _t(
                        'AI Assistant',
                        'KI-Assistent',
                        'مساعد الذكاء الاصطناعي',
                      ),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('assistant-info'),
                    style: _toolbarButtonStyle,
                    onPressed: _showAssistantInfo,
                    tooltip: _t(
                      'About the AI Assistant',
                      'Über den KI-Assistenten',
                      'حول مساعد الذكاء الاصطناعي',
                    ),
                    icon: const Icon(Icons.info_outline, size: 20),
                  ),
                  IconButton(
                    key: const ValueKey('assistant-document-ai-info'),
                    style: _toolbarButtonStyle,
                    onPressed: _showDocumentAiInformation,
                    tooltip: _t(
                      'Document AI information',
                      'KI-Informationen zum Dokument',
                      'معلومات الذكاء الاصطناعي للمستند',
                    ),
                    icon: const Icon(Icons.fact_check_outlined, size: 20),
                  ),
                  IconButton(
                    key: const ValueKey('assistant-settings'),
                    style: _toolbarButtonStyle,
                    onPressed: _busy || _loading || _configuring
                        ? null
                        : _configure,
                    tooltip: _t(
                      'Assistant settings',
                      'Assistent einrichten',
                      'إعدادات المساعد',
                    ),
                    icon: const Icon(Icons.settings_outlined, size: 20),
                  ),
                  if (widget.onOpenEditorTools != null ||
                      widget.onOpenFileTools != null)
                    PopupMenuButton<bool>(
                      tooltip: _t(
                        'More assistant actions',
                        'Weitere Assistentenaktionen',
                        'المزيد من إجراءات المساعد',
                      ),
                      enabled: !_busy && !_configuring,
                      onSelected: (files) =>
                          (files
                                  ? widget.onOpenFileTools
                                  : widget.onOpenEditorTools)
                              ?.call(),
                      itemBuilder: (_) => [
                        if (widget.onOpenEditorTools != null)
                          PopupMenuItem(
                            value: false,
                            child: Text(
                              _t(
                                'Advanced document operations',
                                'Erweiterte Dokumentaktionen',
                                'عمليات المستند المتقدمة',
                              ),
                            ),
                          ),
                        if (widget.onOpenFileTools != null)
                          PopupMenuItem(
                            value: true,
                            child: Text(
                              _t(
                                'Work with files…',
                                'Mit Dateien arbeiten…',
                                'العمل مع الملفات…',
                              ),
                            ),
                          ),
                      ],
                    ),
                  IconButton(
                    key: const ValueKey('assistant-close'),
                    style: _toolbarButtonStyle,
                    onPressed: widget.onClose,
                    tooltip: _t(
                      'Close assistant',
                      'Assistent schließen',
                      'إغلاق المساعد',
                    ),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                key: const ValueKey('assistant-conversation'),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                children: [
                  if (_loading) const LinearProgressIndicator(),
                  for (final (index, turn) in _turns.indexed)
                    _turn(turn, index),
                  if (_pendingPrompt != null) ...[
                    Text(_pendingPrompt!),
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (_notice != null)
                    Text(_notice!, key: const ValueKey('assistant-notice')),
                  if (_error != null)
                    Text(
                      _error!,
                      key: const ValueKey('assistant-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('assistant-prompt'),
                    controller: _prompt,
                    focusNode: _promptFocus,
                    enabled: !_busy && !_loading && !_configuring,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 6000,
                    decoration: InputDecoration(
                      hintText: _t(
                        'Ask or describe what to write…',
                        'Fragen oder Schreibauftrag eingeben…',
                        'اسأل أو صف ما تريد كتابته…',
                      ),
                      border: const OutlineInputBorder(),
                      isDense: true,
                      counterText: '',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 4),
                  _composerToolbar(),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
