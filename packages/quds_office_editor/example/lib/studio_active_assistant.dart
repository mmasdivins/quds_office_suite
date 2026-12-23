import 'dart:math' as math;

import 'package:crispoffice_doc/crispoffice_doc_assistant.dart';
import 'package:flutter/foundation.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_office_automation.dart';

import 'studio_assistant_tools.dart';
import 'studio_ocr_model.dart';

typedef StudioPlanReview = Future<bool> Function(Object before, Object after);

final class StudioMacroPreview {
  const StudioMacroPreview(this.view, this.steps, this.packageChanges);
  final Object view;
  final List<OfficeMacroStep> steps;
  final Map<String, String> packageChanges;
}

Map<String, Object?> _tool(
  String name,
  String description, {
  Map<String, Object?> properties = const {},
  List<String> required = const [],
}) => {
  'name': name,
  'description': description,
  'inputSchema': {
    'type': 'object',
    'additionalProperties': false,
    'properties': properties,
    'required': required,
  },
};

const _page = {'type': 'integer', 'minimum': 1};
const _index = {'type': 'integer', 'minimum': 0};
const _string = {'type': 'string'};

/// Tools scoped to one open editor, including unsaved edits. Capture and
/// publication are local even when the inference endpoint is remote.
StudioAssistantTools studioActiveAssistant({
  required Object controller,
  required bool Function() isCurrent,
  required bool canEdit,
  required StudioPlanReview review,
  StudioOcrModel? ocrModel,
}) {
  final format = switch (controller) {
    WordEditorController() => OfficeMacroFormat.docx,
    SheetEditorController() => OfficeMacroFormat.xlsx,
    SlideEditorController() => OfficeMacroFormat.pptx,
    _ => null,
  };
  final editable = canEdit && format != null;
  final pdf = controller is PdfEditorController ? controller : null;
  final descriptors = [
    if (controller is WordEditorController)
      _tool(
        'studio_read_paragraphs',
        'Read up to eight paragraphs from the open document.',
        properties: {'offset': _index},
      ),
    if (controller is SheetEditorController)
      _tool(
        'studio_read_cells',
        'Read values and formulas in a bounded range. Defaults to the active '
            'worksheet and current selection. Use explicit A1 ranges for more rows.',
        properties: {'sheet': _index, 'range': _string},
      ),
    if (controller is SlideEditorController)
      _tool(
        'studio_read_slide',
        'Read shapes and speaker notes on one slide. Defaults to the current slide.',
        properties: {'slide': _index},
      ),
    if (pdf != null)
      _tool(
        'studio_read_pdf_page',
        'Read searchable PDF text in reading order with a physical page number. '
            'The page argument is one-based and defaults to the current page.',
        properties: {'page': _page},
      ),
    if (pdf != null)
      _tool(
        'studio_go_to_pdf_page',
        'Open a physical PDF page in Studio.',
        properties: {'page': _page},
        required: ['page'],
      ),
    if (pdf != null)
      _tool(
        'studio_pdf_form_fields',
        'List up to 20 PDF form fields with their supported values.',
        properties: {'offset': _index},
      ),
    if (canEdit && pdf?.canEditPdfDocument == true)
      _tool(
        'studio_fill_pdf_form',
        'Apply reviewed values to editable PDF form fields as one undoable edit.',
        properties: {
          'values': {
            'type': 'object',
            'additionalProperties': {'type': 'string'},
          },
        },
        required: ['values'],
      ),
    if (canEdit && pdf?.canEditNavigation == true)
      _tool(
        'studio_add_pdf_bookmark',
        'Add a bookmark pointing to a physical PDF page.',
        properties: {'page': _page, 'title': _string},
        required: ['page', 'title'],
      ),
    if (pdf?.file?.encrypted == false && ocrModel?.activePackageId != null)
      _tool(
        'studio_ocr_pdf_page',
        'Recognize one PDF page locally using the installed OCR model.',
        properties: {'page': _page},
      ),
    if (format != null)
      _tool(
        'studio_operations',
        'List available ${format.name} plan operation names or describe one operation.',
        properties: {'operation': _string},
      ),
    if (format != null)
      {
        'name': 'office_macro_compile',
        'description':
            'Compile explicit native JSON or supported VBA to an '
            'inspectable plan for this editor. Compilation opens and edits no files. '
            'Use studio_preview_plan to review and apply the result.',
        'inputSchema': docMacroCompileSchema(format: format),
      },
    if (editable)
      _tool(
        'studio_preview_plan',
        'Validate and prepare a native Office plan or supported inline VBA '
            'for the open editor. Supply exactly one of plan or source. '
            'Pass the revision from a current editor read. Studio presents '
            'all resolved operations and asks whether to apply it.',
        properties: {
          'plan': {'type': 'object'},
          'source': docMacroSourceSchema(format: format),
          'parameters': {
            'type': 'object',
            'description': 'Values for declared macro parameters.',
          },
          'expectRevision': _index,
        },
        required: ['expectRevision'],
      ),
  ];
  late final StudioAssistantTools tools;
  tools = StudioAssistantTools(
    descriptors: descriptors,
    isCurrent: isCurrent,
    automaticReadTools: const {
      'studio_read_paragraphs',
      'studio_read_cells',
      'studio_read_slide',
      'studio_read_pdf_page',
      'studio_operations',
      'office_macro_compile',
    },
    call: (name, args) async {
      if (!tools.isCurrent()) return _error('The editor is no longer active.');
      try {
        switch (name) {
          case 'office_macro_compile' when format != null:
            final source = args['source'];
            if (source is! Map || source['format'] != format.name) {
              return _error('Use the active editor format.');
            }
            final compiled = await compute(docCompileMacroTool, args);
            return compiled.result;
          case 'studio_read_paragraphs' when controller is WordEditorController:
            return {
              ..._word(controller.document, args['offset'] as int? ?? 0),
              'revision': controller.contentRevision,
            };
          case 'studio_read_cells' when controller is SheetEditorController:
            return {
              ..._sheet(
                controller.workbook,
                args['sheet'] as int? ?? controller.activeSheetIndex,
                args['range'] is String
                    ? SmlRange.parse(args['range']! as String)
                    : controller.selection.range,
              ),
              'revision': controller.contentRevision,
            };
          case 'studio_read_slide' when controller is SlideEditorController:
            return {
              ..._slide(
                controller.presentation,
                args['slide'] as int? ?? controller.activeSlideIndex,
              ),
              'revision': controller.contentRevision,
            };
          case 'studio_read_pdf_page' when pdf != null:
            final file = pdf.file;
            final page = _pdfPage(pdf, args);
            final revision = pdf.contentRevision;
            if (!pdf.canCopyText) {
              return _error('This PDF restricts text copying.');
            }
            final blocks = await pdf.readingBlocksAsync();
            if (!tools.isCurrent() ||
                !identical(file, pdf.file) ||
                revision != pdf.contentRevision ||
                !pdf.canCopyText) {
              return _error('The PDF changed during extraction.');
            }
            return {
              'page': page + 1,
              'pages': pdf.pageCount,
              ..._text(
                blocks.map((block) => block.textOnPage(page)),
                limit: 4500,
              ),
            };
          case 'studio_go_to_pdf_page' when pdf != null:
            final page = _pdfPage(pdf, args);
            pdf.goToPage(page);
            return {'page': page + 1};
          case 'studio_pdf_form_fields' when pdf != null:
            if (!pdf.canCopyText) return _error('This PDF restricts copying.');
            return _pdfFields(pdf, args['offset'] as int? ?? 0);
          case 'studio_fill_pdf_form'
              when canEdit && pdf != null && pdf.canEditPdfDocument:
            final values = Map<String, String>.from(args['values']! as Map);
            final fields = pdf.file!.form.namedFields;
            if (values.isEmpty ||
                values.length > 32 ||
                values.keys.any(
                  (name) => fields[name] == null || _password(fields[name]!),
                )) {
              return _error('Specify editable, non-password PDF fields.');
            }
            return {'applied': pdf.setFieldValues(values)};
          case 'studio_add_pdf_bookmark'
              when canEdit && pdf != null && pdf.canEditNavigation:
            final page = _pdfPage(pdf, args);
            final title = args['title']! as String;
            if (title.trim().isEmpty || title.length > 250) {
              return _error('Enter a bookmark title of 1–250 characters.');
            }
            return {
              'applied':
                  pdf.addBookmark(title: title, targetPage: page) != null,
            };
          case 'studio_ocr_pdf_page' when pdf != null && ocrModel != null:
            return await _recognize(
              pdf,
              ocrModel,
              _pdfPage(pdf, args),
              tools.isCurrent,
            );
          case 'studio_operations' when format != null:
            final operation = args['operation'];
            if (operation == null) {
              return docOperations(format: format.name, namesOnly: true).result;
            }
            if (operation is! String ||
                !OfficeOperationCatalog.fields(format).containsKey(operation)) {
              return _error('Unknown operation.');
            }
            return operationSchema(format, operation);
          case 'studio_preview_plan' when editable:
            final source = args['source'];
            final native = args['plan'];
            if ((source == null) == (native == null)) {
              return _error('Pass exactly one of plan or source.');
            }
            final Map<String, Object?> planJson;
            if (source != null) {
              if (source is! Map || source['format'] != format.name) {
                return _error('Use the active editor format.');
              }
              final compiled = await compute(docCompileMacroTool, {
                'source': source,
              });
              planJson = compiled.result['macro']! as Map<String, Object?>;
            } else {
              planJson = Map<String, Object?>.from(native! as Map);
            }
            return await _apply(
              controller as OfficeController,
              OfficeMacro.fromJson(planJson),
              format,
              args['expectRevision'] as int?,
              Map<String, Object?>.from(args['parameters'] as Map? ?? const {}),
              review,
              tools.isCurrent,
            );
          default:
            return _error('This tool is unavailable in the active editor.');
        }
      } on OfficeMacroException catch (error) {
        return {'isError': true, 'error': error.toJson()};
      } on DocException catch (error) {
        return {'isError': true, 'error': error.toJson()};
      } on Object {
        return _error(
          'The editor rejected the arguments or could not complete the tool.',
        );
      }
    },
  );
  return tools;
}

Map<String, Object?> _error(String message) => {
  'isError': true,
  'error': message,
};

String _clip(String value, int limit) => value.length <= limit
    ? value
    : '${String.fromCharCodes(value.runes.take(limit ~/ 2))}…';

Map<String, Object?> _text(Iterable<String> parts, {required int limit}) {
  final buffer = StringBuffer();
  for (final part in parts) {
    if (part.isEmpty) continue;
    final budget = limit - buffer.length;
    if (part.length >= budget) {
      buffer.write(_clip(part, math.max(0, budget)));
      return {'text': buffer.toString(), 'truncated': true};
    }
    buffer.writeln(part);
  }
  return {'text': buffer.toString()};
}

Map<String, Object?> _word(WmlDocument document, int offset) {
  final paragraphs = document.paragraphs;
  RangeError.checkValueInInterval(offset, 0, paragraphs.length);
  return {
    'total': paragraphs.length,
    'paragraphs': [
      for (final (index, paragraph) in paragraphs.skip(offset).take(8).indexed)
        {'index': offset + index, 'text': _clip(paragraph.text, 600)},
    ],
  };
}

Map<String, Object?> _sheet(SmlWorkbook book, int sheet, SmlRange range) {
  final rows = <Map<String, Object?>>[];
  final worksheet = book.sheets[sheet];
  for (
    var row = range.minRow;
    row <= math.min(range.maxRow, range.minRow + 15);
    row++
  ) {
    for (
      var col = range.minCol;
      col <= math.min(range.maxCol, range.minCol + 7);
      col++
    ) {
      final ref = SmlCellRef(col, row);
      final cell = worksheet.cellOrNull(ref);
      if (cell == null || cell.value == null && cell.formula == null) continue;
      final value = cell.value;
      rows.add({
        'cell': ref.a1,
        if (value != null)
          'value': value is num || value is bool ? value : _clip('$value', 100),
        if (cell.formula case final formula?) 'formula': _clip(formula, 160),
      });
    }
  }
  return {
    'sheet': sheet,
    'worksheets': [
      for (final item in book.sheets.take(32)) _clip(item.name, 50),
    ],
    'range': '${range.start.a1}:${range.end.a1}',
    'cells': rows,
    'truncated':
        range.maxRow - range.minRow >= 16 || range.maxCol - range.minCol >= 8,
  };
}

Map<String, Object?> _slide(PmlPresentation deck, int index) {
  final slide = deck.slides[index];
  return {
    'slide': index,
    'slides': deck.slides.length,
    'notes': _clip(slide.notes, 1000),
    'shapes': [
      for (final (i, shape) in slide.shapes.take(20).indexed)
        {
          'shape': i,
          'name': _clip(shape.name, 80),
          'text': _clip(shape.text, 250),
        },
    ],
    'truncated': slide.shapes.length > 20,
  };
}

int _pdfPage(PdfEditorController pdf, Map<String, Object?> args) =>
    RangeError.checkValidIndex(
      (args['page'] as int? ?? pdf.pageIndex + 1) - 1,
      pdf,
      'page',
      pdf.pageCount,
    );

bool _password(PdfFormField field) =>
    field.type == 'Tx' && field.fieldFlags & (1 << 13) != 0;

Map<String, Object?> _pdfFields(PdfEditorController editor, int offset) {
  final fields = editor.file!.form.namedFields.values;
  RangeError.checkValueInInterval(offset, 0, fields.length);
  return {
    'total': fields.length,
    'fields': [
      for (final field in fields.skip(offset).take(20))
        {
          'name': field.name,
          'type': field.type,
          'page': field.pageIndex + 1,
          'editable': field.canEdit && !_password(field),
          if (!_password(field)) 'value': _clip(field.value, 200),
          if (field.optionValues.isNotEmpty)
            'choices': [
              for (final value in field.optionValues.take(12)) _clip(value, 80),
            ],
        },
    ],
  };
}

Future<Map<String, Object?>> _recognize(
  PdfEditorController pdf,
  StudioOcrModel model,
  int page,
  bool Function() isCurrent,
) async {
  final file = pdf.file;
  final revision = pdf.contentRevision;
  final package = model.activePackageId;
  if (file == null ||
      file.encrypted ||
      !pdf.canCopyText ||
      package == null ||
      file.redactions.isNotEmpty) {
    return _error(
      'OCR is unavailable for this PDF. Finalize any pending redactions first.',
    );
  }
  final owner = Object();
  if (!model.reserveScan(owner)) return _error('The OCR model is busy.');
  try {
    StudioPdfOcrPage? result;
    await model.recognizePdf(
      readBytes: pdf.saveBytesAsync,
      packageId: package,
      pages: [page],
      owner: owner,
      onPage: (_, value) => result = value,
    );
    if (!isCurrent() ||
        !identical(file, pdf.file) ||
        revision != pdf.contentRevision ||
        !pdf.canCopyText) {
      return _error('The PDF changed during OCR.');
    }
    if (result == null) return _error('OCR returned no result for this page.');
    return {
      'page': page + 1,
      'source': 'local OCR',
      ..._text([result!.text], limit: 4500),
    };
  } finally {
    model.releaseScan(owner);
  }
}

Future<Map<String, Object?>> _apply(
  OfficeController editor,
  OfficeMacro plan,
  OfficeMacroFormat format,
  int? expectedRevision,
  Map<String, Object?> parameters,
  StudioPlanReview review,
  bool Function() isCurrent,
) async {
  if (plan.format != format ||
      plan.steps.isEmpty ||
      !editor.config.allowsMutation) {
    return _error('Use a nonempty plan for the current writable editor.');
  }
  if (plan.steps.any(
    (step) =>
        step.tool == 'docx.protection' || step.tool == 'docx.recordAiOrigin',
  )) {
    return _error(
      'Use the native protection or writing controls for this operation.',
    );
  }
  final revision = editor.contentRevision;
  if (expectedRevision != revision) {
    return _error('Read the current editor again before proposing an edit.');
  }
  bool current() =>
      isCurrent() &&
      !editor.isDisposed &&
      editor.contentRevision == revision &&
      editor.config.allowsMutation;
  final Uint8List bytes;
  final Object before;
  if (editor is WordEditorController && editor.canApplyAutomationDocument) {
    before = _word(editor.document, editor.documentCaret.paragraphIndex);
    bytes = await OfficeIsolateSave.word(editor.document);
  } else if (editor is SheetEditorController && !editor.cellEditor.editing) {
    before = _sheet(
      editor.workbook,
      editor.activeSheetIndex,
      editor.selection.range,
    );
    bytes = await OfficeIsolateSave.workbook(
      editor.workbook,
      recalculate: false,
    );
  } else if (editor is SlideEditorController &&
      !editor.textEditor.editing &&
      !editor.isPresenting) {
    before = _slide(editor.presentation, editor.activeSlideIndex);
    bytes = await OfficeIsolateSave.presentation(editor.presentation);
  } else {
    return _error('Finish the current editor action before applying a plan.');
  }
  if (!current()) return _error('The editor changed during preparation.');
  final policy = OfficeMacroPolicy(maxSteps: 48);
  final session = OfficeMacroSession(bytes, format: format, policy: policy);
  final executed = await session.run(plan, parameters: parameters);
  if (!current()) return _error('The editor changed during validation.');
  final edited = session.bytes;
  final changes = _packageChanges(bytes, edited, policy.maxPackageParts);
  Future<bool> approve(Object view) =>
      review(before, StudioMacroPreview(view, executed.resolvedSteps, changes));
  final bool applied;
  if (editor is WordEditorController) {
    final after = await OfficeIsolateOpen.wordDocument(edited);
    final preview = _word(
      after,
      math.min(editor.documentCaret.paragraphIndex, after.paragraphs.length),
    );
    if (!current() || !await approve(preview) || !current()) {
      return {'applied': false};
    }
    applied = editor.applyAutomationDocument(after, revision: revision);
  } else if (editor is SheetEditorController) {
    final after = await OfficeIsolateOpen.workbook(
      edited,
      formulaLocale: editor.workbook.formulaLocale,
    );
    final preview = after.sheets.isEmpty
        ? {'worksheets': []}
        : _sheet(
            after,
            math.min(editor.activeSheetIndex, after.sheets.length - 1),
            editor.selection.range,
          );
    if (!current() || !await approve(preview) || !current()) {
      return {'applied': false};
    }
    applied = editor.applyAutomationWorkbook(after, revision: revision);
  } else {
    final slides = editor as SlideEditorController;
    final after = await OfficeIsolateOpen.presentation(edited);
    final preview = after.slides.isEmpty
        ? {'slides': 0}
        : _slide(
            after,
            math.min(slides.activeSlideIndex, after.slides.length - 1),
          );
    if (!current() || !await approve(preview) || !current()) {
      return {'applied': false};
    }
    applied = slides.applyAutomationPresentation(after, revision: revision);
  }
  return {
    'applied': applied,
    'completedSteps': applied ? executed.completedSteps : 0,
  };
}

Map<String, String> _packageChanges(
  Uint8List before,
  Uint8List after,
  int maxParts,
) {
  Map<String, (int, int)> parts(Uint8List bytes) => {
    for (final entry in ZipReader.fromBytes(
      bytes,
      maxEntries: maxParts,
    ).entries)
      if (!entry.isDirectory)
        entry.fileName: (entry.crc32, entry.uncompressedSize),
  };
  final earlier = parts(before);
  final later = parts(after);
  return {
    for (final name in {...earlier.keys, ...later.keys}.toList()..sort())
      if (earlier[name] != later[name])
        name: switch ((earlier.containsKey(name), later.containsKey(name))) {
          (false, _) => 'added',
          (_, false) => 'removed',
          _ => 'changed',
        },
  };
}
