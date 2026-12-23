import 'dart:io';

import 'package:crispoffice_doc/crispoffice_doc.dart'
    show DocMcpServer, docValidate;
import 'package:crispoffice_doc/crispoffice_doc_assistant.dart';
import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

WmlParagraph _paragraph(String text) =>
    WmlParagraph(inlines: [WmlRun(text: text)]);

WmlDocument _document(List<WmlParagraph> paragraphs) =>
    WmlDocument(sections: [WmlSection(blocks: paragraphs)]);

DocAssistantCapture _capture(
  WmlDocument document, {
  int start = 0,
  int? end,
  int startParagraph = 0,
  int endParagraph = 0,
  int revision = 7,
  int maxChars = docAssistantContextChars,
  DocAssistantScope scope = DocAssistantScope.selection,
  bool allowMutation = true,
}) => DocAssistantCapture.capture(
  document,
  documentId: 'test-document',
  documentName: 'Report.docx',
  revision: revision,
  selection: DocAssistantSelection(
    startParagraph: startParagraph,
    startOffset: start,
    endParagraph: endParagraph,
    endOffset: end ?? document.paragraphs.elementAt(endParagraph).text.length,
  ),
  scope: scope,
  maxChars: maxChars,
  allowMutation: allowMutation,
);

Matcher _error(DocErrorCode code) =>
    isA<DocException>().having((error) => error.code, 'code', code);

OfficeAiOrigin _origin(String text) => OfficeAiOrigin.create(
  text: text,
  providerId: 'scaleway',
  endpointOrigin: 'https://api.example.test',
  requestedModel: 'requested-model',
  reportedModel: 'reported-model',
  task: 'improve',
  recordedAtUtc: DateTime.utc(2026, 12, 16, 12),
);

void main() {
  test('formatted insertion separates the draft from existing text', () {
    final document = _document([_paragraph('Original document')]);
    final capture = _capture(document, start: 0, end: 0);
    final proposal = capture.proposal(
      'New heading\nFirst item',
      mode: DocAssistantEditMode.insert,
      blockKinds: const [
        DocAssistantBlockKind.heading,
        DocAssistantBlockKind.numbered,
      ],
      origin: _origin('New heading\nFirst item'),
    );
    final edit = capture.apply(proposal, document, revision: 7);
    expect(document.paragraphs.map((p) => p.text), [
      'New heading',
      'First item',
      'Original document',
    ]);
    expect(document.paragraphs.first.properties.headingLevel, 1);
    expect(document.paragraphs.elementAt(1).properties.numId, isNotNull);
    expect(
      document.aiOrigin!.verify(document.aiOriginBodyText).status,
      OfficeAiOriginStatus.matching,
    );
    edit.undo();
    expect(document.paragraphs.single.text, 'Original document');
    expect(document.package, isNull);
    edit.redo();
    expect(document.paragraphs.elementAt(1).properties.numId, isNotNull);
  });

  test('a generated heading bookmark remains protected when referenced', () {
    final heading = _paragraph('Overview');
    WordStyles.apply(heading, 'Heading1');
    final document = _document([
      heading,
      _paragraph('Body'),
      _paragraph('Link'),
    ]);
    WordLink.ensureHeadingBookmarks(document);
    final anchor = heading.properties.bookmarkName!;
    expect(_capture(document, endParagraph: 1).canReplace, isTrue);
    (document.paragraphs.last.inlines.single as WmlRun).hyperlink =
        WmlHyperlink(anchor: anchor);
    expect(_capture(document, endParagraph: 1).canReplace, isFalse);
  });

  test(
    'origin follows the exact accepted fragment through save and history',
    () {
      final document = _document([_paragraph('Before old after')]);
      final capture = _capture(document, start: 7, end: 10);
      final proposal = capture.proposal(
        'First\nSecond',
        mode: DocAssistantEditMode.replaceSelection,
        origin: _origin('First\nSecond'),
      );
      expect(document.aiOrigin, isNull);
      expect(proposal.macro.steps.last.tool, 'docx.recordAiOrigin');
      final edit = capture.apply(proposal, document, revision: 7);
      final data = document.aiOrigin!;
      final entry = data.manifest!.entries.single;
      expect(entry.start, 7);
      expect(entry.end, 19);
      expect(
        data.verify(document.aiOriginBodyText).status,
        OfficeAiOriginStatus.matching,
      );
      final saved = WordDeserializer().readBytes(
        WordSerializer().writeBytes(document),
      );
      expect(saved.aiOrigin!.rawJson, data.rawJson);
      edit.undo();
      expect(document.paragraphs.single.text, 'Before old after');
      expect(document.aiOrigin, isNull);
      // Saving must not resurrect the part retained by the previous save.
      expect(
        WordDeserializer()
            .readBytes(WordSerializer().writeBytes(document))
            .aiOrigin,
        isNull,
      );
      edit.redo();
      expect(document.aiOrigin!.rawJson, data.rawJson);
      expect(
        document.aiOrigin!.verify(document.aiOriginBodyText).status,
        OfficeAiOriginStatus.matching,
      );
      document.paragraphs.first.inlines.add(WmlRun(text: '!'));
      expect(
        document.aiOrigin!.verify(document.aiOriginBodyText).status,
        OfficeAiOriginStatus.changedOrUnbound,
      );
    },
  );

  test('a rejected origin step rolls the text and carrier back atomically', () {
    final document = _document([_paragraph('Old')]);
    final oldData = OfficeAiOriginData.parse('{"futureCarrier":true}');
    document.aiOrigin = oldData;
    final capture = _capture(document);
    final proposal = capture.proposal(
      'New\nlines',
      mode: DocAssistantEditMode.replaceSelection,
      origin: _origin('New\nlines'),
    );
    expect(
      () => capture.apply(proposal, document, revision: 7),
      throwsA(_error(DocErrorCode.operationInvalid)),
    );
    expect(document.paragraphs.map((p) => p.text), ['Old']);
    expect(identical(document.aiOrigin, oldData), isTrue);
  });

  test(
    'a record for different text is refused before a proposal is created',
    () {
      final document = _document([_paragraph('Old')]);
      expect(
        () => _capture(document).proposal(
          'New',
          mode: DocAssistantEditMode.replaceSelection,
          origin: _origin('Another response'),
        ),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      expect(document.paragraphs.single.text, 'Old');
      expect(document.aiOrigin, isNull);
    },
  );

  test(
    'origin ranges account for normalized line endings before the target',
    () {
      final document = _document([
        _paragraph('Header\r\nintro'),
        _paragraph('Before old after'),
      ]);
      final capture = _capture(
        document,
        startParagraph: 1,
        endParagraph: 1,
        start: 7,
        end: 10,
      );
      final proposal = capture.proposal(
        'New',
        mode: DocAssistantEditMode.replaceSelection,
        origin: _origin('New'),
      );
      capture.apply(proposal, document, revision: 7);
      expect(document.aiOrigin!.manifest!.entries.single.start, 20);
      expect(
        document.aiOrigin!.verify(document.aiOriginBodyText).status,
        OfficeAiOriginStatus.matching,
      );
    },
  );

  test(
    'origin refuses split or merging CRLF boundaries without misattribution',
    () {
      for (final (source, end, mode) in [
        ('a\r\n', 2, DocAssistantEditMode.insert),
        ('a\rX\n', 3, DocAssistantEditMode.replaceSelection),
      ]) {
        final document = _document([_paragraph(source)]);
        final capture = _capture(document, start: 2, end: end);
        expect(
          () => capture.proposal('\n', mode: mode, origin: _origin('\n')),
          throwsA(_error(DocErrorCode.operationInvalid)),
        );
        expect(document.paragraphs.single.text, source);
        expect(document.aiOrigin, isNull);
      }
    },
  );

  test('inference context excludes local identity and edit guards', () {
    final document = _document([
      _paragraph('Background'),
      _paragraph('Selected text'),
    ]);
    final capture = _capture(
      document,
      startParagraph: 1,
      endParagraph: 1,
      scope: DocAssistantScope.document,
    );
    expect(capture.context.toInferenceJson(), {
      'scope': 'document',
      'text': 'Background\nSelected text',
      'truncated': false,
      'selectedText': 'Selected text',
      'selectionTruncated': false,
    });
    expect(capture.context.toJson()['documentName'], 'Report.docx');
    expect(capture.context.toJson()['documentId'], 'test-document');
    expect(capture.context.toJson()['hostRevision'], 7);
    expect(capture.context.toJson(), contains('selection'));
    expect(capture.isCurrent(document, revision: 7), isTrue);
  });

  test(
    'bounded source uses canonical body order and never splits a surrogate',
    () {
      final document = _document([_paragraph('A😀B'), _paragraph('Second')]);
      final before = OfficeOperationCatalog.inspect(document);
      final capture = _capture(
        document,
        maxChars: 2,
        scope: DocAssistantScope.document,
      );
      expect(capture.context.text, 'A');
      expect(capture.context.truncated, isTrue);
      expect(capture.context.toJson()['contract'], docContract);
      expect(capture.context.toJson()['hostRevision'], 7);
      expect(capture.context.toJson(), isNot(contains('expectRevision')));
      expect(OfficeOperationCatalog.inspect(document), before);
      expect(
        _capture(document, scope: DocAssistantScope.none).context.text,
        '',
      );
    },
  );

  test(
    'multi-paragraph selection is readable and cannot replace by accident',
    () {
      final document = _document([
        _paragraph('One'),
        _paragraph('Two'),
        _paragraph('Three'),
      ]);
      final capture = _capture(document, start: 1, end: 2, endParagraph: 2);
      expect(capture.context.text, 'ne\nTwo\nTh');
      expect(capture.sourceText, 'ne\nTwo\nTh');
      expect(capture.canReplace, isFalse);
      expect(capture.canInsert, isTrue);
      expect(
        () => capture.proposal(
          'New',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        throwsA(_error(DocErrorCode.permissionDenied)),
      );
      final proposal = capture.proposal('!', mode: DocAssistantEditMode.insert);
      capture.apply(proposal, document, revision: 7);
      expect(document.paragraphs.map((p) => p.text), ['One', 'Two', 'Th!ree']);
    },
  );

  test(
    'a truncated selection is never treated as a complete replacement source',
    () {
      final capture = _capture(
        _document([_paragraph('Long selection')]),
        maxChars: 4,
      );
      expect(capture.context.truncated, isTrue);
      expect(capture.canReplace, isFalse);
      expect(capture.replaceUnavailableReason, contains('context limit'));
      expect(capture.canInsert, isTrue);
    },
  );

  test(
    'document context prioritizes a late selection within one shared budget',
    () {
      final document = _document([
        _paragraph('x' * 100),
        _paragraph('Selected text'),
      ]);
      final capture = _capture(
        document,
        startParagraph: 1,
        endParagraph: 1,
        scope: DocAssistantScope.document,
        maxChars: 20,
      );
      expect(capture.context.selectedText, 'Selected text');
      expect(capture.context.text, 'xxxxxxx');
      expect(
        capture.context.text.length + capture.context.selectedText.length,
        20,
      );
      expect(capture.context.toJson()['selectedText'], 'Selected text');
      expect(capture.context.toJson(), contains('selection'));
      expect(capture.context.truncated, isTrue);
      expect(capture.context.selectionTruncated, isFalse);
      expect(capture.canReplace, isTrue);
      final truncated = _capture(
        document,
        startParagraph: 1,
        endParagraph: 1,
        scope: DocAssistantScope.document,
        maxChars: 5,
      );
      expect(truncated.context.text, '');
      expect(truncated.context.selectedText, 'Selec');
      expect(truncated.context.selectionTruncated, isTrue);
      expect(truncated.canReplace, isFalse);
    },
  );

  test(
    'whole adjacent plain paragraphs rewrite and undo without changing outside objects',
    () {
      final beforeParagraph = _paragraph('Before');
      final first = _paragraph('One')..properties.headingLevel = 2;
      final second = _paragraph('Two');
      final third = _paragraph('Three');
      final afterParagraph = _paragraph('After');
      final document = _document([
        beforeParagraph,
        first,
        second,
        third,
        afterParagraph,
      ]);
      final before = OfficeOperationCatalog.inspect(document);
      final capture = _capture(document, startParagraph: 1, endParagraph: 3);
      expect(capture.canReplace, isTrue);
      final proposal = capture.proposal(
        'New one\nNew two',
        mode: DocAssistantEditMode.replaceSelection,
      );
      expect(proposal.macro.steps.map((step) => step.tool), [
        'docx.replaceText',
        'docx.paragraphDelete',
        'docx.paragraphDelete',
        'docx.paragraphSplit',
      ]);
      final applied = capture.apply(proposal, document, revision: 7);
      expect(document.paragraphs.map((p) => p.text), [
        'Before',
        'New one',
        'New two',
        'After',
      ]);
      expect(identical(document.paragraphs.first, beforeParagraph), isTrue);
      expect(identical(document.paragraphs.last, afterParagraph), isTrue);
      expect(document.paragraphs.elementAt(1).properties.headingLevel, 2);
      expect(document.paragraphs.elementAt(2).properties.headingLevel, 2);
      final after = OfficeOperationCatalog.inspect(document);
      applied.undo();
      expect(OfficeOperationCatalog.inspect(document), before);
      expect(identical(document.paragraphs.elementAt(2), second), isTrue);
      expect(identical(document.paragraphs.elementAt(3), third), isTrue);
      applied.redo();
      expect(OfficeOperationCatalog.inspect(document), after);
    },
  );

  test(
    'multi-paragraph replacement refuses anchored content and intervening structures',
    () {
      final withComment = _document([_paragraph('One'), _paragraph('Two')]);
      withComment.paragraphs.last.inlines
          .whereType<WmlRun>()
          .single
          .commentIds
          .add(5);
      final commentCapture = _capture(withComment, endParagraph: 1);
      expect(commentCapture.canReplace, isFalse);
      expect(commentCapture.replaceUnavailableReason, contains('comments'));
      final first = _paragraph('One');
      final last = _paragraph('Two');
      final structured = WmlDocument(
        sections: [
          WmlSection(
            blocks: <WmlBlock>[
              first,
              WmlTable(rows: [], grid: []),
              last,
            ],
          ),
        ],
      );
      final structureCapture = _capture(structured, endParagraph: 1);
      expect(structureCapture.context.text, 'One\nTwo');
      expect(structureCapture.canReplace, isFalse);
      expect(
        structureCapture.replaceUnavailableReason,
        contains('intervening'),
      );
      final separateSections = WmlDocument(
        sections: [
          WmlSection(blocks: [_paragraph('One')]),
          WmlSection(blocks: [_paragraph('Two')]),
        ],
      );
      expect(_capture(separateSections, endParagraph: 1).canReplace, isFalse);
    },
  );

  test(
    'paragraph structure changes do not silently invalidate index marks',
    () {
      final document = _document([_paragraph('One'), _paragraph('Two')]);
      document.indexMarks.add(WmlIndexMark(term: 'Two', paragraphIndex: 1));
      final capture = _capture(document);
      expect(
        () => capture.proposal(
          'First\nSecond',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      expect(_capture(document, endParagraph: 1).canReplace, isFalse);
      expect(document.paragraphs.map((p) => p.text), ['One', 'Two']);
    },
  );

  test(
    'partial atomic fields are refused before any proposal can expand the selection',
    () {
      final document = _document([
        WmlParagraph(
          inlines: [
            WmlRun(text: 'Before '),
            WmlRun(text: 'FIELD', fieldInstruction: 'DATE'),
            WmlRun(text: ' after'),
          ],
        ),
      ]);
      final capture = _capture(document, start: 8, end: 9);
      expect(
        () => capture.proposal(
          'New',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      expect(document.paragraphs.single.text, 'Before FIELD after');
    },
  );

  test(
    'rewrites cannot flatten complete references; prose beside them remains editable',
    () {
      final paragraph = WmlParagraph(
        inlines: [
          WmlRun(text: 'Before '),
          WmlRun(text: 'FIELD', fieldInstruction: 'DATE'),
          WmlRun(text: ' after'),
        ],
      );
      final document = _document([paragraph]);
      final fieldCapture = _capture(document, start: 7, end: 12);
      expect(
        () => fieldCapture.proposal(
          'New',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      final capture = _capture(document, start: 0, end: 6);
      capture.apply(
        capture.proposal(
          'Updated',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        document,
        revision: 7,
      );
      expect(paragraph.text, 'Updated FIELD after');
      final field = paragraph.inlines.whereType<WmlRun>().firstWhere(
        (run) => run.isAtomic,
      );
      expect(field.text, 'FIELD');
      expect(field.fieldInstruction, 'DATE');
    },
  );

  test(
    'complex fields remain guarded across paragraphs and at their insertion boundary',
    () {
      final document = _document([
        WmlParagraph(
          inlines: [
            WmlFieldBoundary(kind: WmlFieldBoundaryKind.begin),
            WmlFieldBoundary(
              kind: WmlFieldBoundaryKind.instruction,
              text: 'REF target',
            ),
            WmlFieldBoundary(kind: WmlFieldBoundaryKind.separate),
            WmlRun(text: 'First cached line'),
          ],
        ),
        _paragraph('Second cached line'),
        WmlParagraph(
          inlines: [
            WmlRun(text: 'Third cached line'),
            WmlFieldBoundary(kind: WmlFieldBoundaryKind.end),
            WmlRun(text: ' Normal prose'),
          ],
        ),
      ]);
      final middle = _capture(document, startParagraph: 1, endParagraph: 1);
      expect(
        () =>
            middle.proposal('New', mode: DocAssistantEditMode.replaceSelection),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      final atStart = _capture(document, start: 0, end: 0);
      expect(
        () => atStart.proposal('Insert', mode: DocAssistantEditMode.insert),
        throwsA(_error(DocErrorCode.operationInvalid)),
      );
      final after = _capture(
        document,
        startParagraph: 2,
        endParagraph: 2,
        start: 18,
        end: 30,
      );
      after.apply(
        after.proposal(
          'New prose',
          mode: DocAssistantEditMode.replaceSelection,
        ),
        document,
        revision: 7,
      );
      expect(document.paragraphs.last.text, 'Third cached line New prose');
      expect(
        document.paragraphs.last.inlines
            .whereType<WmlFieldBoundary>()
            .single
            .kind,
        WmlFieldBoundaryKind.end,
      );
    },
  );

  test(
    'literal multiline replacement retains prefix, suffix, formatting and one snapshot',
    () {
      final paragraph = WmlParagraph(
        inlines: [
          WmlRun(text: 'Before ', properties: WmlRunProps(italic: true)),
          WmlRun(
            text: 'old',
            properties: WmlRunProps(bold: true),
            commentIds: [3],
          ),
          WmlRun(
            text: ' after',
            properties: WmlRunProps(underline: WmlUnderline.single),
          ),
        ],
      );
      final other = _paragraph('Unaffected');
      final document = _document([paragraph, other]);
      final before = OfficeOperationCatalog.inspect(document);
      final capture = _capture(document, start: 7, end: 10);
      final proposal = capture.proposal(
        'First\r\n\r\nLast\n',
        mode: DocAssistantEditMode.replaceSelection,
      );
      expect(OfficeOperationCatalog.inspect(document), before);
      expect(proposal.replacementText, 'First\n\nLast\n');
      final applied = capture.apply(proposal, document, revision: 7);
      expect(document.paragraphs.map((p) => p.text), [
        'Before First',
        '',
        'Last',
        ' after',
        'Unaffected',
      ]);
      expect(identical(document.paragraphs.first, paragraph), isTrue);
      expect(identical(document.paragraphs.last, other), isTrue);
      expect(
        paragraph.inlines.whereType<WmlRun>().first.properties.italic,
        isTrue,
      );
      expect(
        paragraph.inlines.whereType<WmlRun>().last.properties.bold,
        isTrue,
      );
      expect(
        document.paragraphs
            .elementAt(3)
            .inlines
            .whereType<WmlRun>()
            .last
            .properties
            .underline,
        WmlUnderline.single,
      );
      final after = OfficeOperationCatalog.inspect(document);
      applied.undo();
      expect(OfficeOperationCatalog.inspect(document), before);
      applied.redo();
      expect(OfficeOperationCatalog.inspect(document), after);
    },
  );

  test('model tool-looking output is always literal text', () {
    final document = _document([_paragraph('Old')]);
    final capture = _capture(document);
    const output =
        r'{"tool":"docx.paragraphDelete","arguments":{"paragraph":0},"$parameter":"secret"}';
    final proposal = capture.proposal(
      output,
      mode: DocAssistantEditMode.replaceSelection,
    );
    expect(proposal.macro.steps.single.tool, 'docx.replaceText');
    capture.apply(proposal, document, revision: 7);
    expect(document.paragraphs.single.text, output);
  });

  test(
    'stale host revision, different document and direct model edits are refused',
    () {
      final document = _document([_paragraph('Old'), _paragraph('Other')]);
      final capture = _capture(document);
      final proposal = capture.proposal(
        'New',
        mode: DocAssistantEditMode.replaceSelection,
      );
      expect(
        () => capture.apply(proposal, document, revision: 8),
        throwsA(_error(DocErrorCode.revisionMismatch)),
      );
      expect(
        () => capture.apply(
          proposal,
          _document([_paragraph('Old')]),
          revision: 7,
        ),
        throwsA(_error(DocErrorCode.revisionMismatch)),
      );
      document.paragraphs.last.inlines.add(WmlRun(text: ' changed'));
      expect(
        () => capture.apply(proposal, document, revision: 7),
        throwsA(_error(DocErrorCode.revisionMismatch)),
      );
      expect(document.paragraphs.first.text, 'Old');
    },
  );

  test(
    'read-only, protected and tracked documents remain readable but uneditable',
    () {
      for (final setup in <void Function(WmlDocument)>[
        (document) => document.restrictEditing = true,
        (document) => document.trackRevisions = true,
      ]) {
        final document = _document([_paragraph('Readable')]);
        setup(document);
        final capture = _capture(document);
        expect(capture.context.text, 'Readable');
        expect(capture.canReplace, isFalse);
        expect(capture.canInsert, isFalse);
      }
      final capture = _capture(
        _document([_paragraph('Readable')]),
        allowMutation: false,
      );
      expect(capture.canInsert, isFalse);
      expect(capture.context.text, 'Readable');
    },
  );

  test('new protection after the response is checked again on apply', () {
    final document = _document([_paragraph('Old')]);
    final capture = _capture(document);
    final proposal = capture.proposal(
      'New',
      mode: DocAssistantEditMode.replaceSelection,
    );
    document.trackRevisions = true;
    expect(
      () => capture.apply(proposal, document, revision: 7),
      throwsA(_error(DocErrorCode.permissionDenied)),
    );
    expect(document.paragraphs.single.text, 'Old');
  });

  test('a later split failure rolls back the successful text step', () {
    final control = WmlContentControlData(
      xml:
          '<w:sdt xmlns:w="${OfficeNamespaces.w}"><w:sdtPr><w:id w:val="5"/></w:sdtPr><w:sdtContent/></w:sdt>',
      sourcePartUri: '/word/document.xml',
      relationships: [],
    );
    final paragraph = WmlParagraph(
      inlines: [
        WmlContentControlBoundary(control: control, start: true),
        WmlRun(text: 'Old value'),
        WmlContentControlBoundary(control: control, start: false),
      ],
    );
    final document = _document([paragraph]);
    final capture = _capture(document, start: 0, end: 3);
    final proposal = capture.proposal(
      'New\nlines',
      mode: DocAssistantEditMode.replaceSelection,
    );
    final before = OfficeOperationCatalog.inspect(document);
    expect(
      () => capture.apply(proposal, document, revision: 7),
      throwsA(_error(DocErrorCode.operationInvalid)),
    );
    expect(OfficeOperationCatalog.inspect(document), before);
    expect(identical(document.paragraphs.single, paragraph), isTrue);
  });

  test('a rejected narrow host inline list is restored atomically', () {
    final runs = <WmlRun>[WmlRun(text: 'Original')];
    final paragraph = WmlParagraph(inlines: runs);
    final document = _document([paragraph]);
    final capture = _capture(document);
    final proposal = capture.proposal(
      'Changed',
      mode: DocAssistantEditMode.replaceSelection,
    );
    // The canonical handler admits general WmlInline lists; this caller's
    // covariant list rejects its typed addAll. Rollback must still restore it.
    expect(
      () => capture.apply(proposal, document, revision: 7),
      throwsA(_error(DocErrorCode.operationInvalid)),
    );
    expect(paragraph.text, 'Original');
    expect(identical(paragraph.inlines, runs), isTrue);
  });

  test(
    'rejects invalid text and paragraph limits before changing the document',
    () {
      final document = _document([_paragraph('Old')]);
      final capture = _capture(document);
      for (final value in ['bad\u0000text', '\ud800', '\uffff']) {
        expect(
          () => capture.proposal(value, mode: DocAssistantEditMode.insert),
          throwsA(_error(DocErrorCode.operationInvalid)),
        );
      }
      expect(
        () => capture.proposal(
          'x' * (docAssistantOutputChars + 1),
          mode: DocAssistantEditMode.insert,
        ),
        throwsA(_error(DocErrorCode.tooLarge)),
      );
      expect(
        () => capture.proposal(
          '\n' * docAssistantOutputParagraphs,
          mode: DocAssistantEditMode.insert,
        ),
        throwsA(_error(DocErrorCode.tooManySteps)),
      );
      expect(document.paragraphs.single.text, 'Old');
    },
  );

  test(
    'assistant plan validates and produces identical text through file MCP',
    () async {
      final root = Directory.systemTemp.createTempSync('assistant-mcp-');
      addTearDown(() => root.deleteSync(recursive: true));
      final bytes = (DocxDocumentBuilder()..paragraph('Before old after'))
          .build();
      final input = File('${root.path}/input.docx')..writeAsBytesSync(bytes);
      final document =
          OfficeOperationCatalog.open(bytes, OfficeMacroFormat.docx)
              as WmlDocument;
      final capture = _capture(document, start: 7, end: 10);
      final proposal = capture.proposal(
        'First\nSecond',
        mode: DocAssistantEditMode.replaceSelection,
        origin: _origin('First\nSecond'),
      );
      final validation = await docValidate(
        input.path,
        plan: proposal.macro.encode(),
      );
      expect(validation.result['valid'], isTrue);
      final server = DocMcpServer(root: root.path, write: true);
      final inspected = await server.callTool('office_inspect', {
        'path': 'input.docx',
      });
      final inspection =
          inspected['structuredContent']! as Map<String, Object?>;
      final result = await server.callTool('office_apply', {
        'path': 'input.docx',
        'output': 'output.docx',
        'expectRevision': inspection['revision'],
        'plan': proposal.macro.toJson(),
      });
      expect(result['isError'], isFalse, reason: result.toString());
      capture.apply(proposal, document, revision: 7);
      final written =
          OfficeOperationCatalog.open(
                File('${root.path}/output.docx').readAsBytesSync(),
                OfficeMacroFormat.docx,
              )
              as WmlDocument;
      expect(
        written.paragraphs.map((p) => p.text),
        document.paragraphs.map((p) => p.text),
      );
      expect(input.readAsBytesSync(), bytes);
      expect(written.aiOrigin!.rawJson, document.aiOrigin!.rawJson);
      final originResult = await server.callTool('office_ai_origin', {
        'path': 'output.docx',
      });
      expect(originResult['isError'], isFalse);
      expect(
        originResult['structuredContent'],
        containsPair('status', 'matching'),
      );
      expect(
        originResult['structuredContent'],
        containsPair('authenticated', false),
      );
    },
  );

  test(
    'whole-paragraph rewrite uses the same native plan in an MCP session',
    () async {
      final builder = DocxDocumentBuilder()
        ..paragraph('Before')
        ..paragraph('One')
        ..paragraph('Two')
        ..paragraph('After');
      final bytes = builder.build();
      final document =
          OfficeOperationCatalog.open(bytes, OfficeMacroFormat.docx)
              as WmlDocument;
      final capture = _capture(document, startParagraph: 1, endParagraph: 2);
      final proposal = capture.proposal(
        'First\nSecond\nThird',
        mode: DocAssistantEditMode.replaceSelection,
        origin: _origin('First\nSecond\nThird'),
      );
      final session = OfficeMacroSession(bytes, format: OfficeMacroFormat.docx);
      final mcp = OfficeMacroMcp(session);
      final result = await mcp.callTool('office_macro_run', {
        'macro': proposal.macro.toJson(),
      });
      expect(result['isError'], isFalse, reason: result.toString());
      capture.apply(proposal, document, revision: 7);
      final written =
          OfficeOperationCatalog.open(session.bytes, OfficeMacroFormat.docx)
              as WmlDocument;
      expect(
        written.paragraphs.map((p) => p.text),
        document.paragraphs.map((p) => p.text),
      );
      expect(written.aiOrigin!.rawJson, document.aiOrigin!.rawJson);
    },
  );
}
