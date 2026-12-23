import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_assistant_document.dart';

WordEditorController _controller() {
  final controller = WordEditorController(
    document: WmlDocument.empty(text: 'Before old after'),
  );
  addTearDown(controller.dispose);
  controller.caret
    ..paragraphIndex = 0
    ..logicalIndex = 10
    ..selectionAnchorParagraph = 0
    ..selectionAnchor = 7;
  return controller;
}

StudioAssistantDocument _capture(
  WordEditorController controller,
  Object identity,
) => StudioAssistantDocument.capture(
  controller: controller,
  documentId: identity,
  documentName: 'Report.docx',
);

Matcher get _stale => isA<DocException>().having(
  (error) => error.code,
  'code',
  DocErrorCode.revisionMismatch,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('capturing and previewing are read-only; apply is one undo step', () {
    final controller = _controller();
    final identity = Object();
    final target = _capture(controller, identity);
    final proposal = target.proposal(
      'New\nparagraph',
      mode: DocAssistantEditMode.replaceSelection,
    );
    expect(target.context.text, 'old');
    expect(target.sourceText, 'old');
    expect(controller.document.paragraphs.single.text, 'Before old after');
    expect(controller.isDirty, isFalse);
    expect(controller.canUndo, isFalse);
    target.apply(proposal, documentId: identity);
    expect(controller.document.paragraphs.map((p) => p.text), [
      'Before New',
      'paragraph after',
    ]);
    expect(controller.caret.paragraphIndex, 1);
    expect(controller.caret.logicalIndex, 9);
    expect(controller.isDirty, isTrue);
    expect(controller.canUndo, isTrue);
    expect(target.isCurrent(documentId: identity), isFalse);
    controller.undo();
    expect(controller.document.paragraphs.single.text, 'Before old after');
    expect(controller.canUndo, isFalse);
    expect(controller.caret.logicalIndex, 10);
    expect(controller.caret.selectionAnchor, 7);
    controller.redo();
    expect(controller.document.paragraphs.map((p) => p.text), [
      'Before New',
      'paragraph after',
    ]);
    expect(controller.canRedo, isFalse);
  });

  test(
    'insertion is at the captured selection end, not a newly focused caret',
    () {
      final controller = _controller();
      final identity = Object();
      final target = _capture(controller, identity);
      expect(target.canInsert, isTrue);
      final proposal = target.proposal(
        ' new',
        mode: DocAssistantEditMode.insert,
      );
      target.apply(proposal, documentId: identity);
      expect(
        controller.document.paragraphs.single.text,
        'Before old new after',
      );
      controller.undo();
      expect(controller.document.paragraphs.single.text, 'Before old after');
    },
  );

  test(
    'a moved selection, document switch and content edit invalidate a response',
    () {
      final controller = _controller();
      final identity = Object();
      final target = _capture(controller, identity);
      final proposal = target.proposal(
        'New',
        mode: DocAssistantEditMode.replaceSelection,
      );
      expect(
        () => target.apply(proposal, documentId: Object()),
        throwsA(_stale),
      );
      controller.caret.logicalIndex = 11;
      expect(
        () => target.apply(proposal, documentId: identity),
        throwsA(_stale),
      );
      controller.caret.logicalIndex = 10;
      controller.document = WmlDocument.empty(text: 'Before old after');
      expect(
        () => target.apply(proposal, documentId: identity),
        throwsA(_stale),
      );
      expect(controller.document.paragraphs.single.text, 'Before old after');
    },
  );

  test('two captures cannot exchange a proposal even on the same document', () {
    final controller = _controller();
    final identity = Object();
    final first = _capture(controller, identity);
    final second = _capture(controller, identity);
    final proposal = first.proposal(
      'New',
      mode: DocAssistantEditMode.replaceSelection,
    );
    expect(
      () => second.apply(proposal, documentId: identity),
      throwsA(isA<DocException>()),
    );
    expect(controller.canUndo, isFalse);
  });

  test('header context never silently uses the inactive body selection', () {
    final controller = _controller();
    controller.document.sections.single.header.add(
      WmlParagraph(inlines: [WmlRun(text: 'Header')]),
    );
    controller.beginHeaderFooterEdit(0, footer: false);
    final target = _capture(controller, Object());
    expect(target.context.text, '');
    expect(target.canInsert, isFalse);
    expect(target.canReplace, isFalse);
    expect(target.unavailableReason, contains('document body'));
  });

  test(
    'IME composition and host viewing mode cannot publish assistant edits',
    () {
      final controller = _controller();
      controller.input.composing = const TextRange(start: 7, end: 10);
      final composing = _capture(controller, Object());
      expect(composing.canInsert, isFalse);
      controller.input.composing = TextRange.empty;
      controller.setMode(OfficeInteractionMode.viewing);
      final viewing = _capture(controller, Object());
      expect(viewing.context.text, 'old');
      expect(viewing.canInsert, isFalse);
      expect(viewing.canReplace, isFalse);
    },
  );

  test('undo from a different story restores the body selection safely', () {
    final controller = _controller();
    controller.document.sections.single.header.add(
      WmlParagraph(inlines: [WmlRun(text: 'Header')]),
    );
    final identity = Object();
    final target = _capture(controller, identity);
    target.apply(
      target.proposal('New', mode: DocAssistantEditMode.replaceSelection),
      documentId: identity,
    );
    controller.beginHeaderFooterEdit(0, footer: false);
    controller.undo();
    expect(controller.isEditingHeaderFooter, isFalse);
    expect(controller.document.paragraphs.single.text, 'Before old after');
    expect(controller.document.sections.single.header.single.text, 'Header');
    expect(controller.caret.logicalIndex, 10);
    expect(controller.caret.selectionAnchor, 7);
  });

  test(
    'whole-paragraph rewrites use one history step and restore all original paragraphs',
    () {
      final controller = _controller();
      controller.document = WmlDocument(
        sections: [
          WmlSection(
            blocks: <WmlBlock>[
              WmlParagraph(inlines: [WmlRun(text: 'Before')]),
              WmlParagraph(inlines: [WmlRun(text: 'One')]),
              WmlParagraph(inlines: [WmlRun(text: 'Two')]),
              WmlParagraph(inlines: [WmlRun(text: 'After')]),
            ],
          ),
        ],
      );
      controller.caret
        ..paragraphIndex = 2
        ..logicalIndex = 3
        ..selectionAnchorParagraph = 1
        ..selectionAnchor = 0;
      final identity = Object();
      final target = _capture(controller, identity);
      expect(target.canReplace, isTrue);
      target.apply(
        target.proposal(
          'Replacement',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        documentId: identity,
      );
      expect(controller.document.paragraphs.map((p) => p.text), [
        'Before',
        'Replacement',
        'After',
      ]);
      controller.undo();
      expect(controller.document.paragraphs.map((p) => p.text), [
        'Before',
        'One',
        'Two',
        'After',
      ]);
      expect(controller.caret.paragraphIndex, 2);
      expect(controller.caret.logicalIndex, 3);
      expect(controller.caret.selectionAnchorParagraph, 1);
      expect(controller.caret.selectionAnchor, 0);
      expect(controller.canUndo, isFalse);
      controller.redo();
      expect(controller.document.paragraphs.map((p) => p.text), [
        'Before',
        'Replacement',
        'After',
      ]);
    },
  );
}
