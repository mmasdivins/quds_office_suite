import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'files.dart';
import 'find.dart';
import 'kind.dart';
import 'limits.dart';
import 'read.dart';

/// The most issues `check` reports.
const docMaxIssues = 500;

/// `check IN`: problems an agent should fix before handing a document on,
/// each with a severity, a code, where it is and, when there is one, the
/// operation that fixes it.
Future<DocOutcome> docCheck(String path, {DocLimits? limits}) async {
  final limit = limits ?? DocLimits.defaults();
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  return runLimited(() async {
    final detection = detectDocument(bytes, name: path);
    if (detection.encrypted) {
      throw const DocException(
        DocErrorCode.encrypted,
        'The document is encrypted.',
      );
    }
    final issues = <Map<String, Object?>>[];
    if (detection.kind.isOoxml) _checkPackage(bytes, issues);
    if (detection.kind.isSheet) {
      _checkSheet(readWorkbook(bytes, detection), issues);
    } else if (detection.kind.isText) {
      _checkWord(await wordDocumentOf(bytes, detection), issues);
    } else if (detection.kind == DocKind.pptx ||
        detection.kind == DocKind.pptm) {
      final deck = OfficeOperationCatalog.open(bytes, OfficeMacroFormat.pptx);
      _checkSlides(deck as PmlPresentation, issues);
    } else {
      throw DocException(
        DocErrorCode.unsupportedFormat,
        'check works on Word, ODT, spreadsheet and PowerPoint files, not '
        '${detection.kind.name}.',
      );
    }
    final truncated = issues.length > docMaxIssues;
    return DocOutcome({
      'kind': detection.kind.name,
      'ok': !issues.any((i) => i['severity'] == 'error'),
      'counts': {
        for (final severity in const ['error', 'warning', 'info'])
          severity: issues.where((i) => i['severity'] == severity).length,
      },
      'issues': issues.take(docMaxIssues).toList(),
      'truncated': truncated,
    });
  }, timeout: limit.timeout);
}

Map<String, Object?> _issue(
  String severity,
  String code,
  String message, {
  Map<String, Object?>? where,
  Map<String, Object?>? fix,
}) => {
  'severity': severity,
  'code': code,
  'message': message,
  'where': ?where,
  'fix': ?fix,
};

final _referenceField = RegExp(
  r'^\s*(REF|PAGEREF|NOTEREF)\s+([^\s\\]+)',
  caseSensitive: false,
);

void _checkWord(WmlDocument doc, List<Map<String, Object?>> issues) {
  final bookmarks = {
    for (final range in WordBookmarks.ranges(doc)) range.name.toLowerCase(),
  };
  final body = doc.paragraphs.toList();
  for (final (index, paragraph) in body.indexed) {
    final instructions = {
      ?paragraph.properties.fieldInstruction,
      for (final run in paragraph.inlines.whereType<WmlRun>())
        ?run.fieldInstruction,
    };
    for (final instruction in instructions) {
      final reference = _referenceField.firstMatch(instruction);
      if (reference != null &&
          !bookmarks.contains(reference[2]!.toLowerCase())) {
        issues.add(
          _issue(
            'error',
            'broken_reference',
            'A ${reference[1]!.toUpperCase()} field points to the missing '
                'bookmark "${reference[2]}".',
            where: {'paragraph': index},
          ),
        );
      }
    }
    final level =
        paragraph.properties.headingLevel ?? WordToc.headingLevelOf(paragraph);
    if (level != null && level > 0 && paragraph.text.trim().isEmpty) {
      issues.add(
        _issue(
          'warning',
          'empty_heading',
          'A heading has no text.',
          where: {'paragraph': index},
          fix: {
            'tool': 'docx.paragraphDelete',
            'arguments': {'paragraph': index},
          },
        ),
      );
    }
  }
  final placeholders = WordFind.find(
    doc,
    WordFindQuery(
      find: r'\{\{\s*[\p{L}\p{N}_.\- ]{1,100}?\s*\}\}',
      regex: true,
      scope: WordFindScope.all,
    ),
    limit: 100,
  );
  if (placeholders.isNotEmpty) {
    final names = {
      for (final m in placeholders)
        m.text.substring(2, m.text.length - 2).trim(),
    };
    issues.add(
      _issue(
        'error',
        'unfilled_placeholder',
        'Placeholders are not filled: ${names.join(', ')}.',
        where: placeholders.first.toJson(),
        fix: {
          'tool': 'docx.fillPlaceholders',
          'arguments': {
            'data': {for (final name in names) name: '…'},
          },
        },
      ),
    );
  }
  try {
    for (final (index, field) in WordZotero.fields(doc).indexed) {
      if (!field.isValid) {
        issues.add(
          _issue(
            'error',
            'broken_citation',
            'A Zotero ${field.kind.name} field has unreadable data.',
            where: {'field': index, 'text': field.cachedText},
          ),
        );
      }
    }
  } on Object {
    issues.add(
      _issue(
        'warning',
        'citations_unreadable',
        'The Zotero fields could not all be read.',
      ),
    );
  }
  final hasHeadings = body.any(
    (p) => (p.properties.headingLevel ?? WordToc.headingLevelOf(p) ?? 0) > 0,
  );
  final tocs = OfficeOperationCatalog.inspect(doc)['tocs'];
  if (tocs is List && tocs.isNotEmpty && !hasHeadings) {
    issues.add(
      _issue(
        'warning',
        'empty_toc',
        'There is a table of contents but no headings.',
      ),
    );
  }
  for (final (index, visual) in doc.visuals.indexed) {
    if (visual.visual.isPicture && visual.visual.title.trim().isEmpty) {
      issues.add(
        _issue(
          'info',
          'image_without_alt_text',
          'An image has no alternative text.',
          where: {'image': index},
          fix: {
            'tool': 'docx.imageWrap',
            'arguments': {'image': index, 'altTitle': '…'},
          },
        ),
      );
    }
  }
  if (doc.revisions.isNotEmpty) {
    issues.add(
      _issue(
        'info',
        'tracked_changes',
        '${doc.revisions.length} tracked changes are not accepted or '
            'rejected.',
        fix: {'tool': 'docx.revisionAccept', 'arguments': <String, Object?>{}},
      ),
    );
  }
  if (doc.comments.isNotEmpty) {
    issues.add(
      _issue(
        'info',
        'comments',
        'The document has ${doc.comments.length} comments.',
      ),
    );
  }
  if (doc.properties.title.trim().isEmpty) {
    issues.add(
      _issue(
        'info',
        'no_title',
        'The document properties have no title.',
        fix: {
          'tool': 'docx.documentProperties',
          'arguments': {'title': '…'},
        },
      ),
    );
  }
}

const _errorValues = {
  '#REF!',
  '#DIV/0!',
  '#NAME?',
  '#VALUE!',
  '#N/A',
  '#NUM!',
  '#NULL!',
  '#SPILL!',
  '#CALC!',
};

void _checkSheet(SmlWorkbook workbook, List<Map<String, Object?>> issues) {
  try {
    FormulaEvaluator.recalculate(workbook);
  } on Object catch (error) {
    issues.add(
      _issue(
        'warning',
        'recalculation_failed',
        'The formulas could not all be recalculated: $error',
      ),
    );
  }
  for (final sheet in workbook.sheets) {
    final cells = sheet.allCells.toList()
      ..sort(
        (a, b) => a.ref.row == b.ref.row
            ? a.ref.col.compareTo(b.ref.col)
            : a.ref.row.compareTo(b.ref.row),
      );
    for (final cell in cells) {
      final value = cell.value?.toString();
      if (value != null && _errorValues.contains(value)) {
        issues.add(
          _issue(
            'error',
            'formula_error',
            '${sheet.name}!${cell.ref.a1} is $value.',
            where: {
              'sheet': sheet.name,
              'cell': cell.ref.a1,
              if (cell.formula != null) 'formula': '=${cell.formula}',
            },
          ),
        );
        if (issues.length > docMaxIssues) return;
      }
    }
  }
  for (final name in workbook.definedNames) {
    if (name.formula.contains('#REF!')) {
      issues.add(
        _issue(
          'error',
          'broken_name',
          'A defined name refers to a deleted range.',
          where: {'name': name.name},
        ),
      );
    }
  }
}

/// Slide layout: shapes off the slide, text that overflows its box (estimated
/// from the font size, as no layout engine runs here), and text boxes that
/// overlap.
void _checkSlides(PmlPresentation deck, List<Map<String, Object?>> issues) {
  final width = deck.slideWidth / 12700;
  final height = deck.slideHeight / 12700;
  for (final (s, slide) in deck.slides.indexed) {
    if (slide.hidden) continue;
    final boxes = <(int, String, double, double, double, double)>[];
    for (final (i, shape) in slide.shapes.indexed) {
      if (shape.isBackgroundFill) continue;
      final t = shape.transform;
      final x = t.xPoints;
      final y = t.yPoints;
      final w = t.widthPoints;
      final h = t.heightPoints;
      final where = {'slide': s, 'shape': i, 'name': shape.name};
      if (t.rotationDegrees == 0 &&
          w > 0 &&
          h > 0 &&
          (x < -1 || y < -1 || x + w > width + 1 || y + h > height + 1)) {
        issues.add(
          _issue(
            'warning',
            'off_slide',
            '"${shape.name}" reaches past the edge of the slide.',
            where: where,
            fix: {
              'tool': 'pptx.shapeGeometry',
              'arguments': {
                'slide': s,
                'shape': i,
                'x': x.clamp(0, width).toDouble(),
                'y': y.clamp(0, height).toDouble(),
                'width': w.clamp(1, width).toDouble(),
                'height': h.clamp(1, height).toDouble(),
              },
            },
          ),
        );
      }
      final text = shape.text.trim();
      if (text.isEmpty || shape.visual != null || shape.table != null) {
        continue;
      }
      boxes.add((i, shape.name, x, y, w, h));
      // Shrink-on-overflow text already fits.
      if (shape.textScale < 1 || t.rotationDegrees != 0) continue;
      final size = shape.fontSizePt > 0 ? shape.fontSizePt : 18.0;
      final usable = w - 14.4;
      if (usable <= 0) continue;
      // An average glyph is about half an em wide.
      final perLine = (usable / (size * 0.5)).floor().clamp(1, 1 << 20);
      var lines = 0;
      for (final line in shape.text.split('\n')) {
        lines += (line.length / perLine).ceil().clamp(1, 1 << 20);
      }
      final needed = lines * size * 1.2 + 7.2;
      if (needed > h * 1.2 + 4) {
        final fitting = (size * h / needed).floorToDouble().clamp(8, size);
        issues.add(
          _issue(
            'warning',
            'text_overflow',
            'The text of "${shape.name}" probably does not fit its box '
                '(about ${needed.round()} pt needed, ${h.round()} pt tall).',
            where: where,
            fix: {
              'tool': 'pptx.shapeFormat',
              'arguments': {'slide': s, 'shape': i, 'size': fitting},
            },
          ),
        );
      }
    }
    for (var a = 0; a < boxes.length; a++) {
      for (var b = a + 1; b < boxes.length; b++) {
        final (ia, na, xa, ya, wa, ha) = boxes[a];
        final (ib, nb, xb, yb, wb, hb) = boxes[b];
        final ox =
            (xa + wa < xb + wb ? xa + wa : xb + wb) - (xa > xb ? xa : xb);
        final oy =
            (ya + ha < yb + hb ? ya + ha : yb + hb) - (ya > yb ? ya : yb);
        if (ox <= 0 || oy <= 0) continue;
        final smaller = wa * ha < wb * hb ? wa * ha : wb * hb;
        if (smaller > 0 && ox * oy / smaller > 0.1) {
          issues.add(
            _issue(
              'warning',
              'overlapping_text',
              'The text boxes "$na" and "$nb" overlap.',
              where: {
                'slide': s,
                'shapes': [ia, ib],
              },
            ),
          );
        }
      }
    }
  }
}

/// The package itself: XML parts that do not parse, relationships to missing
/// parts, and parts without a content type. Word, Excel and PowerPoint
/// refuse or "repair" such files.
void _checkPackage(Uint8List bytes, List<Map<String, Object?>> issues) {
  final OpcPackage package;
  try {
    package = OpcPackage.openBytes(bytes);
  } on Object catch (error) {
    issues.add(
      _issue(
        'error',
        'package_unreadable',
        'The ZIP package cannot be read: $error',
      ),
    );
    return;
  }
  final names = package.partNames.toList();
  if (names.length > 4096) return;
  final existing = {for (final name in names) name.toLowerCase()};
  void checkRelationships(String source, RelationshipCollection rels) {
    for (final rel in rels.items) {
      if (rel.targetMode == RelationshipTargetMode.external) continue;
      final target = rels.resolve(rel).split('#').first;
      if (target.isEmpty || existing.contains(target.toLowerCase())) continue;
      issues.add(
        _issue(
          'error',
          'missing_part',
          '$source refers to $target (${rel.type.split('/').last}), which '
              'is not in the package.',
          where: {'part': source, 'relationship': rel.id},
        ),
      );
    }
  }

  checkRelationships('the package', package.packageRelationships);
  for (final name in names) {
    final part = package.getPart(name);
    if (part == null) continue;
    final type = package.contentTypes.contentTypeFor(name);
    if (type == 'application/octet-stream' &&
        !name.toLowerCase().endsWith('.bin')) {
      issues.add(
        _issue(
          'warning',
          'no_content_type',
          '$name has no content type.',
          where: {'part': name},
        ),
      );
    }
    final xml =
        type.endsWith('+xml') ||
        type == 'application/xml' ||
        name.toLowerCase().endsWith('.xml') ||
        name.toLowerCase().endsWith('.rels');
    if (xml && part.length <= 64 * 1024 * 1024) {
      try {
        final reader = XmlPullReader(part.readText());
        while (reader.next()) {}
      } on Object catch (error) {
        issues.add(
          _issue(
            'error',
            'malformed_xml',
            '$name is not well-formed XML: $error',
            where: {'part': name},
          ),
        );
      }
    }
    if (!name.toLowerCase().endsWith('.rels')) {
      checkRelationships(name, package.relationshipsFor(name));
    }
  }
}
