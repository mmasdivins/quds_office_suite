import 'dart:io';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';
import 'edit.dart';
import 'files.dart';
import 'kind.dart';
import 'limits.dart';

/// How `split` cuts a document.
const docSplitModes = ['heading1', 'heading2', 'section', 'pagebreak'];

/// The default file name of a part: `report-01-introduction`.
const docSplitNamePattern = '{stem}-{n}-{slug}';

/// Most parts one `split` writes, and most documents one `join` reads.
const docSplitMaxParts = 1000;
const docJoinMaxInputs = 100;

/// `split IN --out-dir DIR [--by MODE]`: one Word file per part, each made by
/// deleting every top-level block of the input outside the part, so styles,
/// lists, headers and the notes, comments and tracked changes the part still
/// references keep working. Parts start at each heading 1 (`heading1`),
/// heading 1 or 2 (`heading2`), section (`section`) or page break
/// (`pagebreak`). Files are named by [namePattern] with `{stem}` (the input
/// name), `{n}` (the part number, zero-padded) and `{slug}` (its heading).
Future<DocOutcome> docSplit(
  String path, {
  required String outputDirectory,
  String by = 'heading1',
  String namePattern = docSplitNamePattern,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  if (!docSplitModes.contains(by)) {
    throw DocException(
      DocErrorCode.usage,
      '--by must be one of ${docSplitModes.join(', ')}.',
    );
  }
  if (!namePattern.contains('{n}') && !namePattern.contains('{slug}')) {
    throw const DocException(
      DocErrorCode.usage,
      'The name pattern needs {n} or {slug} so the parts get their own names.',
    );
  }
  final bytes = readInputFile(path, maxBytes: limit.maxBytes);
  final detection = detectDocument(bytes, name: path);
  final extension = _outputExtension(detection);
  if (!Directory(outputDirectory).existsSync()) {
    throw DocException(
      DocErrorCode.outputFailed,
      'The folder $outputDirectory does not exist.',
    );
  }
  final directory = Directory(outputDirectory).absolute.path;
  final stem = _stem(path);
  return runLimited(() async {
    final docx = await _docxOf(bytes, detectDocument(bytes, name: path));
    final probe = WordDeserializer().readBytes(docx);
    final flat = [
      for (final (s, section) in probe.sections.indexed)
        for (final block in section.blocks) (section: s, block: block),
    ];
    final starts = _starts(probe, flat, by);
    if (starts.length > docSplitMaxParts) {
      throw DocException(
        DocErrorCode.tooLarge,
        'The document would split into ${starts.length} parts; the limit is '
        '$docSplitMaxParts.',
      );
    }
    final ranges = [
      for (final (i, start) in starts.indexed)
        (start, i + 1 < starts.length ? starts[i + 1] : flat.length),
    ];
    final width = '${ranges.length}'.length < 2 ? 2 : '${ranges.length}'.length;
    final names = <String>{};
    final paths = <String>[];
    final titles = <String>[];
    for (final (i, (start, end)) in ranges.indexed) {
      final title = _title(flat.sublist(start, end).map((e) => e.block));
      titles.add(title);
      final base = _fileName(
        namePattern
            .replaceAll('{stem}', stem)
            .replaceAll('{n}', '${i + 1}'.padLeft(width, '0'))
            .replaceAll('{slug}', _slug(title)),
        i,
        width,
      );
      var name = base;
      for (var n = 2; !names.add(name.toLowerCase()); n++) {
        name = '$base-$n';
      }
      final output = '$directory${Platform.pathSeparator}$name.$extension';
      // Check every name before writing anything.
      checkOutput(output, input: path, extensions: {extension}, force: force);
      paths.add(output);
    }
    for (final (i, (start, end)) in ranges.indexed) {
      final document = WordDeserializer().readBytes(docx);
      _keep(document, start, end);
      WordJoin.prune(document);
      final written = WordSerializer().writeBytes(document);
      writeOutputFile(
        paths[i],
        extension == 'odt'
            ? finishEdit(written, (
                bytes: written,
                format: OfficeMacroFormat.docx,
                odt: true,
              ))
            : written,
        force: force,
      );
    }
    return DocOutcome({
      'by': by,
      'parts': paths.length,
      'outputs': paths,
      'titles': titles,
    });
  }, timeout: limit.timeout * 4);
}

/// `join A B [C…] -o OUT`: appends the bodies of the later documents to the
/// first. Each starts in a new section with its own page setup
/// ([pageBreak] false) or after a page break. Lists keep their own numbering,
/// missing styles are copied (the first document wins on a clash), and
/// notes, comments, tracked changes and bookmarks are renumbered.
Future<DocOutcome> docJoin(
  List<String> paths, {
  required String output,
  bool pageBreak = false,
  bool force = false,
  DocLimits? limits,
}) async {
  final limit = limits ?? DocLimits.defaults();
  if (paths.length < 2 || paths.length > docJoinMaxInputs) {
    throw const DocException(
      DocErrorCode.usage,
      'join takes 2–$docJoinMaxInputs documents.',
    );
  }
  final inputs = [
    for (final path in paths)
      (path: path, bytes: readInputFile(path, maxBytes: limit.maxBytes)),
  ];
  final detections = [
    for (final input in inputs) detectDocument(input.bytes, name: input.path),
  ];
  for (final detection in detections) {
    _outputExtension(detection);
  }
  final first = detections.first.kind;
  final extensions = {
    'docx',
    'odt',
    if (first == DocKind.docm || first == DocKind.dotx) first.name,
  };
  for (final path in paths) {
    checkOutput(output, input: path, extensions: extensions, force: force);
  }
  final to = fileExtension(output);
  final outcome = await runLimited(() async {
    final target = WordDeserializer().readBytes(
      await _docxOf(
        inputs.first.bytes,
        detectDocument(inputs.first.bytes, name: inputs.first.path),
      ),
    );
    final warnings = <String, DocWarning>{};
    for (final input in inputs.skip(1)) {
      final source = WordDeserializer().readBytes(
        await _docxOf(
          input.bytes,
          detectDocument(input.bytes, name: input.path),
        ),
      );
      for (final warning in WordJoin.append(
        target,
        source,
        breakKind: pageBreak ? WordJoinBreak.page : WordJoinBreak.section,
      )) {
        warnings.putIfAbsent(
          '${warning.code}:${warning.message}',
          () => DocWarning(warning.code, warning.message),
        );
      }
    }
    final written = WordSerializer().writeBytes(target);
    final bytes = to == 'odt'
        ? finishEdit(written, (
            bytes: written,
            format: OfficeMacroFormat.docx,
            odt: true,
          ))
        : written;
    return DocOutcome({
      'inputs': inputs.length,
      'sections': target.sections.length,
      'revision': docRevision(bytes),
      '_bytes': bytes,
    }, warnings.values.toList());
  }, timeout: limit.timeout * 2);
  return writeResult(
    outcome,
    output,
    input: paths.first,
    extensions: extensions,
    force: force,
  );
}

/// The extension a split part of [detection] is written with.
String _outputExtension(DocDetection detection) {
  if (detection.encrypted) {
    throw const DocException(
      DocErrorCode.encrypted,
      'The document is protected with a password.',
    );
  }
  return switch (detection.kind) {
    DocKind.docx || DocKind.docm || DocKind.dotx => detection.kind.name,
    DocKind.odt => 'odt',
    DocKind.doc || DocKind.dot => 'docx',
    final kind => throw DocException(
      DocErrorCode.unsupportedFormat,
      'Split and join work on Word documents (DOCX, DOC or ODT); this is '
      '${kind.name}.',
      detail: {'kind': kind.name},
    ),
  };
}

/// The input as DOCX bytes: list and style definitions live in its package.
Future<Uint8List> _docxOf(Uint8List bytes, DocDetection detection) async {
  switch (detection.kind) {
    case DocKind.doc || DocKind.dot:
      return convertLegacyWordToStructuredDocx(bytes, recover: true).bytes;
    case DocKind.odt:
      return (await editableOf(bytes, detection)).bytes;
    default:
      return bytes;
  }
}

typedef _Flat = ({int section, WmlBlock block});

/// Where each part starts, as indexes into [flat]. The first is always 0.
List<int> _starts(WmlDocument document, List<_Flat> flat, String by) {
  final starts = <int>{};
  switch (by) {
    case 'heading1' || 'heading2':
      final deepest = by == 'heading1' ? 1 : 2;
      for (final (i, entry) in flat.indexed) {
        final block = entry.block;
        if (block is! WmlParagraph || block.text.trim().isEmpty) continue;
        final level = WordToc.headingLevelOf(block);
        if (level != null && level <= deepest) starts.add(i);
      }
      // Empty lines before the first heading stay with it.
      if (starts.isNotEmpty &&
          flat.take(starts.first).every((entry) => _blank(entry.block))) {
        starts.remove(starts.first);
      }
    case 'section':
      for (final (i, entry) in flat.indexed) {
        if (i > 0 && flat[i - 1].section != entry.section) starts.add(i);
      }
    case 'pagebreak':
      for (final (i, entry) in flat.indexed) {
        final block = entry.block;
        if (i > 0 &&
            flat[i - 1].section != entry.section &&
            document.sections[entry.section].breakKind !=
                WmlSectionBreakKind.continuous) {
          starts.add(i);
        }
        if (block is! WmlParagraph) continue;
        if (block.properties.pageBreakBefore) starts.add(i);
        final breaks = _breakSplit(block);
        if (breaks == null) continue;
        // A break before any text starts this paragraph's part; any other
        // starts the next block's.
        if (breaks.before.trim().isEmpty && breaks.after.trim().isNotEmpty) {
          starts.add(i);
        } else {
          starts.add(i + 1);
        }
      }
  }
  starts
    ..add(0)
    ..removeWhere((start) => start >= flat.length);
  return starts.toList()..sort();
}

/// The text before the first and after the last page break, or null.
({String before, String after})? _breakSplit(WmlParagraph paragraph) {
  final inlines = paragraph.inlines;
  final first = inlines.indexWhere(_isPageBreak);
  if (first < 0) return null;
  final last = inlines.lastIndexWhere(_isPageBreak);
  String text(Iterable<WmlInline> items) =>
      items.whereType<WmlRun>().map((run) => run.text).join();
  return (
    before: text(inlines.take(first)),
    after: text(inlines.skip(last + 1)),
  );
}

bool _isPageBreak(WmlInline inline) =>
    inline is WmlBreak && inline.type == WmlBreakType.page;

bool _blank(WmlBlock block) =>
    block is WmlParagraph &&
    block.text.trim().isEmpty &&
    !block.inlines.any((inline) => inline is WmlRun && inline.isAtomic);

/// Deletes every top-level block outside [start, end) and the sections that
/// become empty, then removes page breaks at the edges of the part.
void _keep(WmlDocument document, int start, int end) {
  var index = 0;
  final sections = <WmlSection>[];
  for (final section in document.sections) {
    final kept = <WmlBlock>[];
    for (final block in section.blocks) {
      if (index >= start && index < end) kept.add(block);
      index++;
    }
    if (kept.isEmpty) continue;
    section.blocks
      ..clear()
      ..addAll(kept);
    sections.add(section);
  }
  document.sections
    ..clear()
    ..addAll(sections);
  final first = sections.first.blocks.first;
  if (first is WmlParagraph) {
    first.properties.pageBreakBefore = false;
    final inlines = first.inlines;
    while (inlines.isNotEmpty &&
        (_isPageBreak(inlines.first) ||
            (inlines.first is WmlRun &&
                (inlines.first as WmlRun).text.isEmpty &&
                !(inlines.first as WmlRun).isAtomic))) {
      inlines.removeAt(0);
    }
  }
  final last = sections.last.blocks.last;
  if (last is WmlParagraph) {
    final inlines = last.inlines;
    final at = inlines.lastIndexWhere(_isPageBreak);
    if (at >= 0 &&
        inlines
            .skip(at + 1)
            .every(
              (inline) => inline is! WmlRun || inline.text.trim().isEmpty,
            )) {
      inlines.removeAt(at);
    }
  }
  for (final section in sections) {
    if (section.blocks.last is WmlTable) section.blocks.add(WmlParagraph());
  }
}

/// The heading or first line of a part.
String _title(Iterable<WmlBlock> blocks) {
  for (final paragraph in WordTree.paragraphs(blocks)) {
    final text = paragraph.text.replaceAll('\uFFFC', '').trim();
    if (text.isNotEmpty) {
      return text.length > 200 ? text.substring(0, 200) : text;
    }
  }
  return '';
}

String _slug(String title) {
  final slug = title
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.isEmpty) return 'part';
  if (slug.length <= 40) return slug;
  final cut = slug.substring(0, 40);
  final dash = cut.lastIndexOf('-');
  return dash > 10 ? cut.substring(0, dash) : cut;
}

String _fileName(String value, int index, int width) {
  final safe = value
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '')
      .trim();
  final reserved = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)$',
    caseSensitive: false,
  ).hasMatch(safe);
  if (safe.isNotEmpty && safe.length <= 150 && !reserved) return safe;
  return 'part-${'${index + 1}'.padLeft(width, '0')}';
}

String _stem(String path) {
  final base = path.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? base : base.substring(0, dot);
}
