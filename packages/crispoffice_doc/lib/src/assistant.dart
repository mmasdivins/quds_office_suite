import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';

/// Document text to include in a request. None still retains the edit target.
enum DocAssistantScope { selection, document, none }

/// The host, never model-provided tool arguments, chooses the edit action.
enum DocAssistantEditMode { replaceSelection, insert }

enum DocAssistantBlockKind {
  paragraph,
  title,
  heading,
  subheading,
  bullet,
  numbered,
}

const docAssistantContextChars = 24000;
const docAssistantOutputChars = 64000;
const docAssistantOutputParagraphs = 256;

/// Body paragraph indexes use the same ordering as `office_inspect`.
/// Offsets are UTF-16 code units, as in `docx.replaceText`.
final class DocAssistantSelection {
  const DocAssistantSelection({
    required this.startParagraph,
    required this.startOffset,
    required this.endParagraph,
    required this.endOffset,
  });

  final int startParagraph;
  final int startOffset;
  final int endParagraph;
  final int endOffset;

  bool get isCollapsed =>
      startParagraph == endParagraph && startOffset == endOffset;

  Map<String, Object?> toJson() => {
    'startParagraph': startParagraph,
    'startOffset': startOffset,
    'endParagraph': endParagraph,
    'endOffset': endOffset,
  };

  @override
  bool operator ==(Object other) =>
      other is DocAssistantSelection &&
      other.startParagraph == startParagraph &&
      other.startOffset == startOffset &&
      other.endParagraph == endParagraph &&
      other.endOffset == endOffset;

  @override
  int get hashCode =>
      Object.hash(startParagraph, startOffset, endParagraph, endOffset);
}

/// Immutable, bounded data for a prompt. Text is untrusted document content.
///
/// [hostRevision] is an editor revision, not the file content hash required by
/// `office_apply.expectRevision`. Do not substitute it for that file revision.
final class DocAssistantContext {
  const DocAssistantContext._({
    required this.documentId,
    required this.documentName,
    required this.hostRevision,
    required this.scope,
    required this.text,
    required this.selectedText,
    required this.truncated,
    required this.selectionTruncated,
    required this.paragraphCount,
    required this.selection,
  });

  final String documentId;
  final String documentName;
  final int hostRevision;
  final DocAssistantScope scope;
  final String text;

  /// The selected passage, prioritized within the shared context budget.
  /// For selection scope this is [text]; for none it is empty.
  final String selectedText;
  final bool truncated;
  final bool selectionTruncated;
  final int paragraphCount;
  final DocAssistantSelection? selection;

  /// The minimum document payload needed by a text model.
  ///
  /// Identity, filenames, revisions and coordinates belong to the local edit
  /// contract. They are deliberately absent here, even when document context
  /// is enabled. Hosts omit this payload entirely for [DocAssistantScope.none].
  Map<String, Object?> toInferenceJson() => {
    'scope': scope.name,
    'text': text,
    'truncated': truncated,
    if (scope == DocAssistantScope.document && selectedText.isNotEmpty)
      'selectedText': selectedText,
    if (scope != DocAssistantScope.none)
      'selectionTruncated': selectionTruncated,
  };

  /// Local document/MCP contract data, including the captured edit guards.
  /// Use [toInferenceJson] when building an external model request.
  Map<String, Object?> toJson() => {
    'contract': docContract,
    'format': 'docx',
    'documentId': documentId,
    'documentName': documentName,
    'hostRevision': hostRevision,
    'scope': scope.name,
    'text': text,
    'truncated': truncated,
    'paragraphCount': paragraphCount,
    if (selection != null &&
        !selection!.isCollapsed &&
        scope != DocAssistantScope.none)
      'selection': selection!.toJson(),
    if (scope == DocAssistantScope.document && selectedText.isNotEmpty)
      'selectedText': selectedText,
    if (scope != DocAssistantScope.none)
      'selectionTruncated': selectionTruncated,
  };
}

/// A literal response bound to one captured target. It cannot grant tools.
///
/// [macro] uses `docx.replaceText`, `docx.paragraphSplit`, and (for whole
/// plain paragraphs) `docx.paragraphDelete`, followed by `docx.recordAiOrigin`
/// when the host supplies an origin record. All arguments come from the host
/// capture. JSON, HTML, and Markdown in [replacementText] are ordinary text,
/// not instructions or executable markup.
final class DocAssistantProposal {
  const DocAssistantProposal._({
    required this.capture,
    required this.mode,
    required this.sourceText,
    required this.replacementText,
    required this.macro,
    required this.paragraph,
    required this.start,
    required this.end,
    required this.endParagraph,
    required this.endOffset,
  });

  final DocAssistantCapture capture;
  final DocAssistantEditMode mode;
  final String sourceText;
  final String replacementText;
  final OfficeMacro macro;
  final int paragraph;
  final int start;
  final int end;
  final int endParagraph;
  final int endOffset;

  Map<String, Object?> toJson() => {
    'contract': docContract,
    'hostRevision': capture.context.hostRevision,
    'mode': mode.name,
    'sourceText': sourceText,
    'replacementText': replacementText,
    'plan': macro.toJson(),
  };
}

/// A snapshot of one host document and body selection, without filesystem I/O.
///
/// Capturing and constructing proposals never mutate the document. The host
/// must call [apply] only after the user accepts a displayed proposal and must
/// separately check the active document identity, current selection, and its
/// own read-only state.
final class DocAssistantCapture {
  DocAssistantCapture._(
    this._document,
    this._paragraphs,
    this._sourceTexts,
    this.context,
    this.unavailableReason,
  );

  factory DocAssistantCapture.capture(
    WmlDocument document, {
    required String documentId,
    required String documentName,
    required int revision,
    required DocAssistantSelection? selection,
    DocAssistantScope scope = DocAssistantScope.selection,
    int maxChars = docAssistantContextChars,
    bool allowMutation = true,
    String? unavailableReason,
  }) {
    if (maxChars < 1 || maxChars > 120000) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'The assistant context limit must be between 1 and 120000 characters.',
      );
    }
    final paragraphs = document.paragraphs.toList(growable: false);
    final texts = [for (final paragraph in paragraphs) paragraph.text];
    final validSelection = _validSelection(selection, texts) ? selection : null;
    final selected = _boundText(
      _selectedSegments(texts, validSelection),
      maxChars,
    );
    final body = switch (scope) {
      DocAssistantScope.document => _boundText(
        texts,
        maxChars - selected.text.length,
      ),
      DocAssistantScope.selection => selected,
      DocAssistantScope.none => (text: '', truncated: false, count: 0),
    };
    return DocAssistantCapture._(
      document,
      List.unmodifiable(paragraphs),
      List.unmodifiable(texts),
      DocAssistantContext._(
        documentId: documentId,
        documentName: documentName,
        hostRevision: revision,
        scope: scope,
        text: body.text,
        selectedText: scope == DocAssistantScope.none ? '' : selected.text,
        truncated:
            body.truncated ||
            (scope != DocAssistantScope.none && selected.truncated),
        selectionTruncated: selected.truncated,
        paragraphCount: body.count,
        selection: validSelection,
      ),
      unavailableReason ??
          (!allowMutation
              ? 'The document is read-only.'
              : validSelection == null
              ? 'Place the cursor in the document body to insert text.'
              : _mutationReason(document)),
    );
  }

  final WmlDocument _document;
  final List<WmlParagraph> _paragraphs;
  final List<String> _sourceTexts;
  final DocAssistantContext context;
  final String? unavailableReason;

  bool get canInsert => unavailableReason == null && context.selection != null;

  bool get canReplace =>
      canInsert &&
      !context.selection!.isCollapsed &&
      !context.selectionTruncated &&
      _multipleParagraphReplacementReason() == null;

  String? get replaceUnavailableReason =>
      unavailableReason ??
      (context.selection!.isCollapsed
          ? 'Select the text to replace.'
          : context.selectionTruncated
          ? 'The selection exceeds the context limit. Select a smaller passage '
                'before replacing text.'
          : _multipleParagraphReplacementReason());

  String? _multipleParagraphReplacementReason() {
    final selection = context.selection!;
    if (selection.startParagraph == selection.endParagraph) return null;
    if (selection.startOffset != 0 ||
        selection.endOffset != _sourceTexts[selection.endParagraph].length) {
      return 'For a rewrite across paragraphs, select complete paragraphs. '
          'Partial selections can still be used as context or followed by a draft.';
    }
    final count = selection.endParagraph - selection.startParagraph + 1;
    if (count > docAssistantOutputParagraphs) {
      return 'Replace at most 256 paragraphs in one assistant edit.';
    }
    final first = WordTree.locate(
      _document,
      _paragraphs[selection.startParagraph],
    );
    if (first == null || first.index + count > first.parent.length) {
      return 'The selected paragraphs do not share one editable text container.';
    }
    final headingBookmarks = <String>{};
    for (var index = 0; index < count; index++) {
      final paragraph = _paragraphs[selection.startParagraph + index];
      if (!identical(first.parent[first.index + index], paragraph)) {
        return 'Select adjacent paragraphs within one section or table cell. '
            'The assistant will not remove intervening tables or other objects.';
      }
      final bookmark = paragraph.properties.bookmarkName;
      final level = paragraph.properties.headingLevel;
      final automaticHeading =
          bookmark != null &&
          level != null &&
          WordBookmarks.generatedName(paragraph) == bookmark &&
          bookmark == WordLink.headingBookmark(paragraph.text, level);
      if (automaticHeading) headingBookmarks.add(bookmark);
      if (paragraph.contentControlWrappers.isNotEmpty ||
          (bookmark != null && !automaticHeading) ||
          paragraph.properties.sourceBookmarkName != null ||
          paragraph.properties.fieldInstruction != null ||
          paragraph.properties.noteId != null ||
          paragraph.inlines.any(
            (inline) =>
                inline is! WmlRun ||
                inline.isAtomic ||
                inline.commentIds.isNotEmpty ||
                inline.hyperlink != null,
          )) {
        return 'Whole-paragraph rewrites require plain paragraphs without '
            'comments, bookmarks, fields, links, notes, pictures, or content controls.';
      }
    }
    if (WordBookmarks.mayReferenceAny(_document, headingBookmarks)) {
      return 'This rewrite would remove a heading used by a link or field.';
    }
    if (_document.indexMarks.isNotEmpty) {
      return 'Paragraphs cannot be removed while the document contains index marks.';
    }
    return null;
  }

  String get sourceText {
    final selection = context.selection;
    if (selection == null || selection.isCollapsed) return '';
    return _selectedSegments(_sourceTexts, selection).join('\n');
  }

  /// Detects host commands and text/structure edits made directly on the model.
  bool isCurrent(WmlDocument document, {required int revision}) {
    if (!identical(document, _document) || revision != context.hostRevision) {
      return false;
    }
    var index = 0;
    for (final paragraph in document.paragraphs) {
      if (index >= _paragraphs.length ||
          !identical(paragraph, _paragraphs[index]) ||
          paragraph.text != _sourceTexts[index]) {
        return false;
      }
      index++;
    }
    return index == _paragraphs.length;
  }

  DocAssistantProposal proposal(
    String text, {
    required DocAssistantEditMode mode,
    OfficeAiOrigin? origin,
    List<DocAssistantBlockKind>? blockKinds,
  }) {
    if (!(mode == DocAssistantEditMode.insert ? canInsert : canReplace)) {
      throw DocException(
        DocErrorCode.permissionDenied,
        mode == DocAssistantEditMode.insert
            ? unavailableReason ?? 'The insertion target is unavailable.'
            : replaceUnavailableReason ??
                  'The replacement target is unavailable.',
      );
    }
    final output = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (output.isEmpty || output.length > docAssistantOutputChars) {
      throw const DocException(
        DocErrorCode.tooLarge,
        'The assistant response must contain 1 to 64000 characters.',
      );
    }
    _checkText(output);
    if (origin != null && !origin.matchesText(output)) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'The AI-origin record does not match the proposed text.',
      );
    }
    final selection = context.selection!;
    final multiple =
        mode == DocAssistantEditMode.replaceSelection &&
        selection.startParagraph != selection.endParagraph;
    final paragraph = mode == DocAssistantEditMode.insert
        ? selection.endParagraph
        : selection.startParagraph;
    final start = mode == DocAssistantEditMode.insert
        ? selection.endOffset
        : selection.startOffset;
    final end = multiple ? _sourceTexts[paragraph].length : selection.endOffset;
    final blockText = output.split('\n');
    if (blockKinds != null && blockKinds.length != blockText.length) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'Each proposed paragraph requires one block kind.',
      );
    }
    final blockEdit =
        blockKinds != null &&
        (blockKinds.length > 1 ||
            blockKinds.single != DocAssistantBlockKind.paragraph);
    final prefix = blockEdit && start != 0 ? '\n' : '';
    final suffix =
        blockEdit &&
            selection.endOffset != _sourceTexts[selection.endParagraph].length
        ? '\n'
        : '';
    final inserted = '$prefix$output$suffix';
    final lines = inserted.split('\n');
    if (lines.length > docAssistantOutputParagraphs) {
      throw const DocException(
        DocErrorCode.tooManySteps,
        'Insert at most 256 paragraphs from one assistant response.',
      );
    }
    if ((multiple || lines.length > 1 || blockEdit) &&
        _document.indexMarks.isNotEmpty) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'The document contains index marks. Use a single plain paragraph.',
      );
    }
    final referenceReason = _referenceRangeReason(paragraph, start, end);
    if (referenceReason != null) {
      throw DocException(DocErrorCode.operationInvalid, referenceReason);
    }
    final normalized = WmlRunEdit.normalizeRange(
      _paragraphs[paragraph],
      start,
      end,
    );
    if (normalized.start != start || normalized.end != end) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'The selection touches part of a field or note reference. '
        'Choose an ordinary text range before applying an assistant edit.',
      );
    }
    final steps = <OfficeMacroStep>[
      OfficeMacroStep(
        tool: 'docx.replaceText',
        arguments: {
          'paragraph': paragraph,
          'start': start,
          'end': end,
          'text': lines.join(),
        },
      ),
      if (multiple)
        for (var index = selection.endParagraph; index > paragraph; index--)
          OfficeMacroStep(
            tool: 'docx.paragraphDelete',
            arguments: {'paragraph': index},
          ),
    ];
    // Work backwards so every split still targets the original paragraph.
    // No newline is left inside a run; blank and trailing lines are retained.
    var splitAt = start + lines.fold<int>(0, (sum, line) => sum + line.length);
    for (var index = lines.length - 1; index > 0; index--) {
      splitAt -= lines[index].length;
      steps.add(
        OfficeMacroStep(
          tool: 'docx.paragraphSplit',
          arguments: {'paragraph': paragraph, 'offset': splitAt},
        ),
      );
    }
    if (blockEdit) {
      for (final (index, kind) in blockKinds.indexed) {
        final target = paragraph + index + prefix.length;
        final style = switch (kind) {
          DocAssistantBlockKind.title => 'Title',
          DocAssistantBlockKind.heading => 'Heading1',
          DocAssistantBlockKind.subheading => 'Heading2',
          _ => 'Normal',
        };
        steps.add(
          OfficeMacroStep(
            tool: 'docx.applyStyle',
            arguments: {'paragraph': target, 'style': style},
          ),
        );
        if (kind == DocAssistantBlockKind.bullet ||
            kind == DocAssistantBlockKind.numbered) {
          steps.add(
            OfficeMacroStep(
              tool: 'docx.list',
              arguments: {
                'paragraph': target,
                'numbered': kind == DocAssistantBlockKind.numbered,
              },
            ),
          );
        }
      }
    }
    if (origin != null) {
      int bodyOffset(int paragraph, int offset) =>
          _sourceTexts
              .take(paragraph)
              .fold<int>(0, (total, text) => total + text.length + 1) +
          offset;
      final body = _sourceTexts.join('\n');
      final bodyStart = bodyOffset(paragraph, start);
      final bodyEnd = mode == DocAssistantEditMode.insert
          ? bodyStart
          : bodyOffset(selection.endParagraph, selection.endOffset);
      bool splitsCrLf(int offset) =>
          offset > 0 &&
          offset < body.length &&
          body.codeUnitAt(offset - 1) == 0x0d &&
          body.codeUnitAt(offset) == 0x0a;
      if (splitsCrLf(bodyStart) ||
          splitsCrLf(bodyEnd) ||
          (bodyStart > 0 &&
              body.codeUnitAt(bodyStart - 1) == 0x0d &&
              inserted.startsWith('\n'))) {
        throw const DocException(
          DocErrorCode.operationInvalid,
          'The AI-origin record cannot distinguish text at this line-ending '
          'boundary. Choose a range on complete line-ending boundaries.',
        );
      }
      final resultBody = body.replaceRange(bodyStart, bodyEnd, inserted);
      final OfficeAiOriginEntry entry;
      try {
        final normalizedStart = normalizeOfficeAiOriginText(
          resultBody.substring(0, bodyStart + prefix.length),
        ).length;
        entry = OfficeAiOriginEntry.create(
          origin: origin,
          bodyText: resultBody,
          start: normalizedStart,
          end: normalizedStart + output.length,
        );
      } on FormatException {
        throw const DocException(
          DocErrorCode.operationInvalid,
          'The AI-origin record cannot be bound to this document. '
          'Check that the body is within the supported size limit. '
          'Choose a range on complete line-ending boundaries.',
        );
      }
      steps.add(
        OfficeMacroStep(
          tool: 'docx.recordAiOrigin',
          arguments: {'entry': entry.toJson()},
        ),
      );
    }
    return DocAssistantProposal._(
      capture: this,
      mode: mode,
      sourceText: mode == DocAssistantEditMode.insert ? '' : sourceText,
      replacementText: output,
      macro: OfficeMacro(
        name: mode == DocAssistantEditMode.insert
            ? 'Assistant insert text'
            : 'Assistant replace selection',
        format: OfficeMacroFormat.docx,
        steps: steps,
      ),
      paragraph: paragraph,
      start: start,
      end: end,
      endParagraph: paragraph + lines.length - 1 - suffix.length,
      endOffset: lines.length == 1
          ? start + lines.single.length
          : blockText.last.length,
    );
  }

  /// Rechecks the document's mutation policy immediately before applying an edit.
  void ensureCanMutate(WmlDocument document) {
    final reason = unavailableReason ?? _mutationReason(document);
    if (reason != null) {
      throw DocException(DocErrorCode.permissionDenied, reason);
    }
  }

  /// Atomically applies a reviewed plan through the shared CLI/MCP dispatcher.
  /// The returned snapshot is intended for a single editor undo command.
  DocAssistantAppliedEdit apply(
    DocAssistantProposal proposal,
    WmlDocument document, {
    required int revision,
  }) {
    if (!identical(proposal.capture, this) ||
        !isCurrent(document, revision: revision)) {
      throw const DocException(
        DocErrorCode.revisionMismatch,
        'The document changed. Generate a new suggestion before applying it.',
      );
    }
    ensureCanMutate(document);
    if (proposal.mode == DocAssistantEditMode.replaceSelection && !canReplace) {
      throw DocException(
        DocErrorCode.operationInvalid,
        replaceUnavailableReason ??
            'The selected range can no longer be replaced.',
      );
    }
    final paragraph = _paragraphs[proposal.paragraph];
    final referenceReason = _referenceRangeReason(
      proposal.paragraph,
      proposal.start,
      proposal.end,
    );
    if (referenceReason != null) {
      throw DocException(DocErrorCode.operationInvalid, referenceReason);
    }
    final normalized = WmlRunEdit.normalizeRange(
      paragraph,
      proposal.start,
      proposal.end,
    );
    if (normalized.start != proposal.start ||
        normalized.end != proposal.end ||
        (document.indexMarks.isNotEmpty &&
            proposal.macro.steps.any(
              (step) =>
                  step.tool != 'docx.replaceText' &&
                  step.tool != 'docx.recordAiOrigin',
            ))) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'The target now contains a field, note reference, or index mark. '
        'Generate a new suggestion for an ordinary text range.',
      );
    }
    final location = WordTree.locate(document, paragraph);
    if (location == null) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'This generated or detached paragraph cannot be edited by the assistant.',
      );
    }
    final selectedEnd = proposal.mode == DocAssistantEditMode.replaceSelection
        ? context.selection!.endParagraph
        : proposal.paragraph;
    final before = _AssistantEditState.capture(
      document,
      location.parent,
      _paragraphs.sublist(proposal.paragraph, selectedEnd + 1),
    );
    try {
      if (document.package case final OpcPackage package
          when proposal.macro.steps.any((step) => step.tool == 'docx.list')) {
        document.package = OpcPackage.openBytes(package.save());
      }
      for (final step in proposal.macro.steps) {
        OfficeOperationCatalog.apply(document, step.tool, step.arguments);
      }
      final count = proposal.endParagraph - proposal.paragraph + 1;
      final changed = location.parent
          .skip(location.index)
          .take(count)
          .whereType<WmlParagraph>()
          .toList(growable: false);
      final after = _AssistantEditState.capture(
        document,
        location.parent,
        changed,
      );
      return DocAssistantAppliedEdit._(before, after);
    } on Object catch (error) {
      before.restore();
      if (error is DocException) rethrow;
      throw DocException(
        DocErrorCode.operationInvalid,
        error is ArgumentError
            ? '${error.message}'
            : error is UnsupportedError
            ? error.message ?? 'This document range cannot be edited.'
            : 'The assistant edit could not be applied.',
      );
    }
  }

  String? _referenceRangeReason(int paragraphIndex, int start, int end) {
    const reason =
        'The target includes a field, note reference, or picture. '
        'Select ordinary text around it to preserve the document references.';
    bool touches(int from, int to, {bool complexField = false}) => start == end
        ? (complexField ? start >= from : start > from) && start < to ||
              (complexField && from == to && start == from)
        : (start < to && end > from) ||
              (from == to && start <= from && end >= to);
    // Complex fields may span paragraphs. Carry their nesting into the target
    // rather than treating a middle paragraph's cached result as plain prose.
    var depth = 0;
    for (var index = 0; index <= paragraphIndex; index++) {
      final paragraph = _paragraphs[index];
      final target = index == paragraphIndex;
      if (target && paragraph.properties.fieldInstruction != null) {
        return reason;
      }
      var position = 0;
      var fieldStart = depth > 0 ? -1 : 0;
      for (final inline in paragraph.inlines) {
        if (inline is WmlFieldBoundary) {
          switch (inline.kind) {
            case WmlFieldBoundaryKind.begin:
              if (depth == 0) fieldStart = position;
              depth++;
            case WmlFieldBoundaryKind.end:
              if (depth > 0) {
                depth--;
                if (target &&
                    depth == 0 &&
                    touches(fieldStart, position, complexField: true)) {
                  return reason;
                }
              }
            case WmlFieldBoundaryKind.instruction:
            case WmlFieldBoundaryKind.separate:
              break;
          }
        } else if (inline is WmlRun) {
          final next = position + inline.text.length;
          if (target && inline.isAtomic && touches(position, next)) {
            return reason;
          }
          position = next;
        }
      }
      if (target &&
          depth > 0 &&
          touches(fieldStart, position + 1, complexField: true)) {
        return reason;
      }
    }
    return null;
  }
}

/// Reversible, identity-preserving state for the accepted edit only.
final class DocAssistantAppliedEdit {
  const DocAssistantAppliedEdit._(this._before, this._after);
  final _AssistantEditState _before;
  final _AssistantEditState _after;

  void undo() => _before.restore();
  void redo() => _after.restore();
}

final class _AssistantEditState {
  _AssistantEditState.capture(
    this.document,
    this.parent,
    Iterable<WmlParagraph> changed,
  ) : blocks = List.of(parent),
      paragraphs = {
        for (final paragraph in changed)
          paragraph: WmlClone.paragraph(paragraph),
      },
      revisions = WordRevisions.capture(document),
      aiOrigin = document.aiOrigin,
      package = document.package;

  final WmlDocument document;
  final List<WmlBlock> parent;
  final List<WmlBlock> blocks;
  final Map<WmlParagraph, WmlParagraph> paragraphs;
  final WmlRevisionSnapshot revisions;
  final OfficeAiOriginData? aiOrigin;
  final OpcPackage? package;

  void restore() {
    parent.clear();
    // Hosts may have supplied a covariant List<WmlParagraph> as their body
    // block list. Restore individual, previously admitted elements rather than
    // passing an Iterable<WmlBlock> to that list's narrower addAll signature.
    for (final block in blocks) {
      parent.add(block);
    }
    for (final entry in paragraphs.entries) {
      entry.key.properties = entry.value.properties.copy();
      entry.key.inlines.clear();
      for (final inline in WmlClone.inlines(entry.value.inlines)) {
        entry.key.inlines.add(inline);
      }
    }
    revisions.restore(document);
    document.aiOrigin = aiOrigin;
    document.package = package;
  }
}

String? _mutationReason(WmlDocument document) {
  if (document.revisions.any((revision) => revision.accepted == null)) {
    return 'Resolve pending tracked changes before applying assistant edits.';
  }
  try {
    OfficeOperationCatalog.assertEditable(document);
  } on Object {
    return 'This document is protected, signed, or tracks changes. '
        'Assistant responses can be read and copied, but cannot be applied.';
  }
  return null;
}

Iterable<String> _selectedSegments(
  List<String> texts,
  DocAssistantSelection? selection,
) sync* {
  if (selection == null || selection.isCollapsed) return;
  for (
    var index = selection.startParagraph;
    index <= selection.endParagraph;
    index++
  ) {
    final text = texts[index];
    yield text.substring(
      index == selection.startParagraph ? selection.startOffset : 0,
      index == selection.endParagraph ? selection.endOffset : text.length,
    );
  }
}

({String text, bool truncated, int count}) _boundText(
  Iterable<String> paragraphs,
  int maxChars,
) {
  final buffer = StringBuffer();
  var truncated = false;
  var count = 0;
  for (final value in paragraphs) {
    if (count > 0) {
      if (buffer.length >= maxChars) {
        truncated = true;
        break;
      }
      buffer.write('\n');
    }
    count++;
    final remaining = maxChars - buffer.length;
    if (value.length > remaining) {
      buffer.write(_prefix(value, remaining));
      truncated = true;
      break;
    }
    buffer.write(value);
  }
  return (text: buffer.toString(), truncated: truncated, count: count);
}

bool _validSelection(DocAssistantSelection? selection, List<String> texts) {
  if (selection == null ||
      selection.startParagraph < 0 ||
      selection.endParagraph < selection.startParagraph ||
      selection.endParagraph >= texts.length ||
      selection.startOffset < 0 ||
      selection.endOffset < 0 ||
      selection.startOffset > texts[selection.startParagraph].length ||
      selection.endOffset > texts[selection.endParagraph].length ||
      (selection.startParagraph == selection.endParagraph &&
          selection.startOffset > selection.endOffset)) {
    return false;
  }
  return _boundary(texts[selection.startParagraph], selection.startOffset) &&
      _boundary(texts[selection.endParagraph], selection.endOffset);
}

bool _boundary(String text, int offset) =>
    offset == 0 ||
    offset == text.length ||
    !_highSurrogate(text.codeUnitAt(offset - 1)) ||
    !_lowSurrogate(text.codeUnitAt(offset));

bool _highSurrogate(int code) => code >= 0xd800 && code <= 0xdbff;
bool _lowSurrogate(int code) => code >= 0xdc00 && code <= 0xdfff;

String _prefix(String text, int limit) {
  var end = limit.clamp(0, text.length);
  if (!_boundary(text, end)) end--;
  return text.substring(0, end);
}

void _checkText(String text) {
  for (var index = 0; index < text.length; index++) {
    final code = text.codeUnitAt(index);
    if (_highSurrogate(code)) {
      if (index + 1 < text.length &&
          _lowSurrogate(text.codeUnitAt(index + 1))) {
        index++;
        continue;
      }
    } else if (!_lowSurrogate(code) &&
        (code >= 0x20 || code == 0x09 || code == 0x0a) &&
        code != 0xfffe &&
        code != 0xffff) {
      continue;
    }
    throw const DocException(
      DocErrorCode.operationInvalid,
      'The assistant response contains characters that cannot be stored in a document.',
    );
  }
}
