import 'package:crispoffice_doc/crispoffice_doc_assistant.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

export 'package:crispoffice_doc/crispoffice_doc_assistant.dart';

/// A request's immutable source and edit target in one open Studio document.
///
/// The assistant panel keeps this object with the response. It must not capture
/// a new target when the user presses Apply: that would redirect an old response
/// to whichever document or selection happens to be active then.
final class StudioAssistantDocument {
  StudioAssistantDocument._(
    this.controller,
    this.documentId,
    this._capture,
    this._caret,
  );

  factory StudioAssistantDocument.capture({
    required WordEditorController controller,
    required Object documentId,
    required String documentName,
    DocAssistantScope scope = DocAssistantScope.selection,
    int maxChars = docAssistantContextChars,
  }) {
    // Capturing does not commit or discard an IME/draft, nor move the caret.
    final reason = _targetUnavailable(controller);
    final caret = _CaretSnapshot.capture(controller.caret);
    final range = reason == null ? controller.caret.normalizedRange : null;
    final capture = DocAssistantCapture.capture(
      controller.document,
      documentId: 'editor-${identityHashCode(documentId).toRadixString(16)}',
      documentName: documentName,
      revision: controller.contentRevision,
      selection: range == null
          ? null
          : DocAssistantSelection(
              startParagraph: range.startPara,
              startOffset: range.startIdx,
              endParagraph: range.endPara,
              endOffset: range.endIdx,
            ),
      scope: scope,
      maxChars: maxChars,
      allowMutation: controller.config.allowsMutation,
      unavailableReason: reason,
    );
    return StudioAssistantDocument._(controller, documentId, capture, caret);
  }

  final WordEditorController controller;
  final Object documentId;
  final DocAssistantCapture _capture;
  final _CaretSnapshot _caret;

  DocAssistantContext get context => _capture.context;
  bool get canReplace => _capture.canReplace;
  bool get canInsert => _capture.canInsert;
  String? get unavailableReason => _capture.unavailableReason;
  String? get replaceUnavailableReason => _capture.replaceUnavailableReason;
  String get sourceText => _capture.sourceText;
  bool get hasSelection =>
      context.selection != null && !context.selection!.isCollapsed;

  bool get canTargetParagraphRange =>
      canInsert &&
      context.scope == DocAssistantScope.document &&
      !context.truncated;

  bool get canReplaceDocument =>
      canTargetParagraphRange && controller.canApplyAutomationDocument;

  bool isCurrent({required Object documentId}) =>
      identical(this.documentId, documentId) &&
      !controller.isDisposed &&
      _targetUnavailable(controller) == null &&
      _caret.matches(controller.caret) &&
      _capture.isCurrent(
        controller.document,
        revision: controller.contentRevision,
      );

  StudioAssistantDocument paragraphRange(
    int start,
    int end, {
    required Object documentId,
  }) {
    if (!isCurrent(documentId: documentId)) {
      throw const DocException(
        DocErrorCode.revisionMismatch,
        'The document or selection changed. Generate a new suggestion before applying it.',
      );
    }
    final paragraphs = controller.document.paragraphs;
    if (!canTargetParagraphRange ||
        start < 0 ||
        end < start ||
        end >= paragraphs.length ||
        end - start >= docAssistantOutputParagraphs) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'The proposed paragraph range is outside the shared document.',
      );
    }
    final target = DocAssistantCapture.capture(
      controller.document,
      documentId: context.documentId,
      documentName: context.documentName,
      revision: context.hostRevision,
      selection: DocAssistantSelection(
        startParagraph: start,
        startOffset: 0,
        endParagraph: end,
        endOffset: paragraphs.elementAt(end).text.length,
      ),
      allowMutation: controller.config.allowsMutation,
    );
    if (!target.canReplace) {
      throw DocException(
        DocErrorCode.operationInvalid,
        target.replaceUnavailableReason ??
            'The paragraph range cannot be replaced.',
      );
    }
    return StudioAssistantDocument._(controller, documentId, target, _caret);
  }

  DocAssistantProposal proposal(
    String text, {
    required DocAssistantEditMode mode,
    OfficeAiOrigin? origin,
    List<DocAssistantBlockKind>? blockKinds,
  }) => _capture.proposal(
    text,
    mode: mode,
    origin: origin,
    blockKinds: blockKinds,
  );

  /// Prepare an explicit full replacement independently of the original
  /// paragraphs. Attached objects in the original remain reachable via Undo.
  WmlDocument prepareDocumentReplacement(
    String text,
    List<DocAssistantBlockKind> blockKinds, {
    required OfficeAiOrigin origin,
    required Object documentId,
  }) {
    _checkDocumentReplacement(documentId);
    final source = controller.document;
    final first = source.sections.firstOrNull;
    final replacement = WmlDocument(
      sections: [
        WmlSection(
          pageSize: first?.pageSize ?? const WmlPageSize(),
          margins: first?.margins ?? const WmlPageMargins(),
          blocks: [WmlParagraph()],
        ),
      ],
      properties: source.properties.copy(),
      proofingLanguage: source.proofingLanguage,
      sourceFileName: source.sourceFileName,
    );
    final capture = DocAssistantCapture.capture(
      replacement,
      documentId: context.documentId,
      documentName: context.documentName,
      revision: context.hostRevision,
      selection: const DocAssistantSelection(
        startParagraph: 0,
        startOffset: 0,
        endParagraph: 0,
        endOffset: 0,
      ),
      scope: DocAssistantScope.none,
    );
    capture.apply(
      capture.proposal(
        text,
        mode: DocAssistantEditMode.insert,
        origin: origin,
        blockKinds: blockKinds,
      ),
      replacement,
      revision: context.hostRevision,
    );
    return replacement;
  }

  void applyDocumentReplacement(
    WmlDocument replacement, {
    required Object documentId,
  }) {
    _checkDocumentReplacement(documentId);
    if (!controller.applyAutomationDocument(
      replacement,
      revision: context.hostRevision,
    )) {
      throw const DocException(
        DocErrorCode.operationInvalid,
        'The document could not be replaced. Generate a new suggestion.',
      );
    }
    controller.requestEditingFocus();
  }

  void _checkDocumentReplacement(Object documentId) {
    if (!isCurrent(documentId: documentId)) {
      throw const DocException(
        DocErrorCode.revisionMismatch,
        'The document or selection changed. Generate a new suggestion before replacing it.',
      );
    }
    _capture.ensureCanMutate(controller.document);
    if (!canReplaceDocument) {
      throw DocException(
        DocErrorCode.permissionDenied,
        unavailableReason ??
            'Choose complete Document text as context for a full replacement.',
      );
    }
  }

  /// Applies only after an explicit click on the proposal's insert/replace action.
  /// All text changes, layout, and selection are restored in one undo unit.
  void apply(DocAssistantProposal proposal, {required Object documentId}) {
    if (!isCurrent(documentId: documentId)) {
      throw const DocException(
        DocErrorCode.revisionMismatch,
        'The document or selection changed. Generate a new suggestion before applying it.',
      );
    }
    if (!controller.config.allowsMutation) {
      throw const DocException(
        DocErrorCode.permissionDenied,
        'The document is read-only.',
      );
    }
    if (!identical(proposal.capture, _capture)) {
      throw const DocException(
        DocErrorCode.invalidArgument,
        'This suggestion belongs to a different document request.',
      );
    }
    controller.detachInput();
    controller.commands.commit(
      _AssistantCommand(controller, _capture, proposal, _caret),
    );
    controller.requestEditingFocus();
  }
}

String? _targetUnavailable(WordEditorController controller) {
  if (controller.isDisposed) return 'This document has been closed.';
  if (controller.isEditingComment ||
      controller.isEditingHeaderFooter ||
      controller.noteEditingTarget != null) {
    return 'Place the cursor in the document body to insert or replace text.';
  }
  if (controller.selectedVisual != null ||
      controller.selectedEquation != null ||
      (controller.selectedFrame != null && !controller.editingFrame) ||
      controller.selectedTable != null ||
      controller.selectedTableBand != null) {
    return 'Select text or place the cursor in a paragraph to use an assistant draft.';
  }
  if (controller.input.composing.isValid &&
      !controller.input.composing.isCollapsed) {
    return 'Finish the current text composition before requesting an assistant draft.';
  }
  return null;
}

final class _CaretSnapshot {
  const _CaretSnapshot(
    this.paragraph,
    this.offset,
    this.anchorParagraph,
    this.anchor,
  );

  factory _CaretSnapshot.capture(CaretEngine caret) => _CaretSnapshot(
    caret.paragraphIndex,
    caret.logicalIndex,
    caret.selectionAnchorParagraph,
    caret.selectionAnchor,
  );

  final int paragraph;
  final int offset;
  final int anchorParagraph;
  final int anchor;

  bool matches(CaretEngine caret) =>
      caret.paragraphIndex == paragraph &&
      caret.logicalIndex == offset &&
      caret.selectionAnchorParagraph == anchorParagraph &&
      caret.selectionAnchor == anchor;

  void restore(WordEditorController controller) =>
      controller.restoreBodySelectionAfterHostEdit(
        paragraphIndex: paragraph,
        offset: offset,
        anchorParagraphIndex: anchorParagraph,
        anchorOffset: anchor,
      );
}

final class _AssistantCommand implements OfficeCommand {
  _AssistantCommand(this.controller, this.capture, this.proposal, this.caret);

  final WordEditorController controller;
  final DocAssistantCapture capture;
  final DocAssistantProposal proposal;
  final _CaretSnapshot caret;
  DocAssistantAppliedEdit? _applied;

  @override
  void execute() {
    final applied = _applied;
    if (applied == null) {
      _applied = capture.apply(
        proposal,
        controller.document,
        revision: controller.contentRevision,
      );
    } else {
      applied.redo();
    }
    controller.restoreBodySelectionAfterHostEdit(
      paragraphIndex: proposal.endParagraph,
      offset: proposal.endOffset,
    );
  }

  @override
  void undo() {
    _applied!.undo();
    caret.restore(controller);
  }

  @override
  OfficeCommand invert() => _InverseAssistantCommand(this);
}

final class _InverseAssistantCommand implements OfficeCommand {
  const _InverseAssistantCommand(this.command);
  final _AssistantCommand command;

  @override
  void execute() => command.undo();

  @override
  void undo() => command.execute();

  @override
  OfficeCommand invert() => command;
}
