import 'package:quds_office_engine/quds_office_engine.dart';

/// Which optional stories an extraction includes.
final class DocIncludes {
  const DocIncludes({
    this.notes = true,
    this.comments = false,
    this.headers = false,
    this.footnotes = true,
  });

  /// The default: speaker notes and footnotes.
  static const standard = DocIncludes();

  /// Parses `notes,comments,headers,footnotes`. An empty list includes none.
  static DocIncludes parse(Iterable<String> names, void Function(String) bad) {
    final set = <String>{};
    for (final name in names) {
      final clean = name.trim();
      if (clean.isEmpty) continue;
      if (!const {
        'notes',
        'comments',
        'headers',
        'footnotes',
      }.contains(clean)) {
        bad(clean);
      }
      set.add(clean);
    }
    return DocIncludes(
      notes: set.contains('notes'),
      comments: set.contains('comments'),
      headers: set.contains('headers'),
      footnotes: set.contains('footnotes'),
    );
  }

  final bool notes;
  final bool comments;
  final bool headers;
  final bool footnotes;
}

/// Word-processing content in the three extraction forms.
final class WordRendering {
  WordRendering(this.markdown, this.text, this.blocks, this.counts);

  final String markdown;
  final String text;

  /// JSON blocks: `{type: heading|paragraph|listItem|table, ...}`.
  final List<Map<String, Object?>> blocks;

  /// `paragraphs`, `tables` and `sections`.
  final Map<String, int> counts;
}

/// Renders a Word document model.
WordRendering renderWord(WmlDocument document, DocIncludes includes) {
  final writer = _WordWriter(document, includes);
  for (final section in document.sections) {
    writer.blocks(section.blocks);
  }
  if (includes.headers) writer.headers();
  if (includes.footnotes) writer.notes();
  if (includes.comments) writer.comments();
  return writer.finish(document.sections.length);
}

/// Renders blocks without a document, such as those read from RTF.
WordRendering renderWordBlocks(List<WmlBlock> blocks) {
  final writer = _WordWriter(null, const DocIncludes())..blocks(blocks);
  return writer.finish(1);
}

final _orderedLabel = RegExp(
  r'^\s*[(\[]?(?:\d+|[a-zA-Z]{1,5})(?:\.\d+)*[.)\]:]?\s*$',
);
final _numericLabel = RegExp(r'^\s*(\d+)[.)]?\s*$');

final class _WordWriter {
  _WordWriter(this.document, this.includes);

  final WmlDocument? document;
  final DocIncludes includes;
  final _md = <String>[];
  final _text = <String>[];
  final _json = <Map<String, Object?>>[];
  var _paragraphs = 0;
  var _tables = 0;

  /// Note reference marks in order of first use: key → label.
  final _noteLabels = <String, String>{};

  /// Consecutive list items share one markdown block.
  var _inList = false;

  WordRendering finish(int sections) => WordRendering(
    _joinMarkdown(),
    _text.join('\n'),
    _json,
    {'paragraphs': _paragraphs, 'tables': _tables, 'sections': sections},
  );

  String _joinMarkdown() {
    while (_md.isNotEmpty && _md.last.isEmpty) {
      _md.removeLast();
    }
    return _md.join('\n');
  }

  void _blank() {
    if (_md.isNotEmpty && _md.last.isNotEmpty) _md.add('');
  }

  void blocks(Iterable<WmlBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case WmlParagraph():
          paragraph(block);
        case WmlTable():
          table(block);
        case WmlContentControlBlock():
          this.blocks(block.blocks);
        case WmlFrame():
          this.blocks(block.blocks);
        case WmlToc():
          // The entries repeat the headings; only the title is kept.
          break;
        default:
          break;
      }
    }
  }

  void paragraph(WmlParagraph paragraph) {
    final heading = WordToc.headingLevelOf(paragraph);
    // Headings are bold already: their emphasis would only add noise.
    final markdown = _inlineMarkdown(paragraph, plainBold: heading != null);
    final plain = _inlinePlain(paragraph);
    final properties = paragraph.properties;
    final numId = properties.numId;
    final listed =
        numId != null && numId != 0 && !properties.numberingSuppressed;
    final label = (properties.listLabel ?? '').trim();
    if (plain.trim().isEmpty) {
      if (_inList) {
        _inList = false;
        _blank();
      }
      return;
    }
    _paragraphs++;
    if (heading != null) {
      _inList = false;
      _blank();
      final prefix = listed && label.isNotEmpty ? '$label ' : '';
      _md
        ..add('${'#' * heading.clamp(1, 6)} ${_escape(prefix)}$markdown')
        ..add('');
      _text.add('$prefix$plain');
      _json.add({'type': 'heading', 'level': heading, 'text': '$prefix$plain'});
      return;
    }
    if (listed) {
      if (!_inList) _blank();
      _inList = true;
      final level = properties.ilvl.clamp(0, 8);
      final ordered = label.isNotEmpty && _orderedLabel.hasMatch(label);
      final numeric = _numericLabel.firstMatch(label);
      final marker = !ordered
          ? '- '
          : numeric != null
          ? '${numeric[1]}. '
          : '- ${_escape(label)} ';
      _md.add('${'    ' * level}$marker$markdown');
      _text.add('${'  ' * level}${label.isEmpty ? '•' : label} $plain');
      _json.add({
        'type': 'listItem',
        'level': level,
        'ordered': ordered,
        if (label.isNotEmpty) 'label': label,
        'text': plain,
      });
      return;
    }
    if (_inList) {
      _inList = false;
      _blank();
    }
    _md
      ..add(markdown)
      ..add('');
    _text.add(plain);
    _json.add({'type': 'paragraph', 'text': plain});
  }

  void table(WmlTable table) {
    _tables++;
    _inList = false;
    final rows = <List<String>>[];
    final plainRows = <List<String>>[];
    for (final (index, row) in table.rows.indexed) {
      final cells = <String>[];
      final plain = <String>[];
      for (final cell in row.cells) {
        final merged = cell.vMerge == WmlVMerge.cont;
        final texts = merged
            ? const <String>[]
            : _cellParagraphs(cell.blocks, plainBold: index == 0);
        cells.add(
          texts.map((t) => t.replaceAll('|', r'\|')).join('<br>').trim(),
        );
        plain.add(_cellPlain(merged ? const [] : cell.blocks));
        for (var span = 1; span < cell.gridSpan; span++) {
          cells.add('');
          plain.add('');
        }
      }
      rows.add(cells);
      plainRows.add(plain);
    }
    if (rows.isEmpty) return;
    _blank();
    _md.addAll(markdownTable(rows));
    _md.add('');
    _text.addAll(plainRows.map((row) => row.join('\t')));
    _json.add({'type': 'table', 'rows': plainRows});
  }

  List<String> _cellParagraphs(
    List<WmlBlock> blocks, {
    bool plainBold = false,
  }) => [
    for (final paragraph in WordTree.paragraphs(blocks))
      if (_inlinePlain(paragraph).trim().isNotEmpty)
        _inlineMarkdown(paragraph, plainBold: plainBold),
  ];

  String _cellPlain(List<WmlBlock> blocks) => [
    for (final paragraph in WordTree.paragraphs(blocks))
      if (_inlinePlain(paragraph).trim().isNotEmpty) _inlinePlain(paragraph),
  ].join('\n');

  void headers() {
    final doc = document;
    if (doc == null) return;
    final seen = <String>{};
    final lines = <String>[];
    for (final section in doc.sections) {
      for (final story in [
        section.header,
        section.firstHeader,
        section.evenHeader,
        section.footer,
        section.firstFooter,
        section.evenFooter,
      ]) {
        final text = story.map(_inlinePlain).join(' ').trim();
        if (text.isNotEmpty && seen.add(text)) lines.add(text);
      }
    }
    if (lines.isEmpty) return;
    _section('Headers and footers', lines, 'headers');
  }

  void notes() {
    final doc = document;
    if (doc == null || _noteLabels.isEmpty) return;
    final defined = <String>[];
    final plain = <String>[];
    final json = <Map<String, Object?>>[];
    for (final note in [...doc.footnotes, ...doc.endnotes]) {
      final label = _noteLabels[_noteKey(note.id, note.endnote)];
      if (label == null) continue;
      final paragraphs = WordTree.paragraphs(note.blocks).toList();
      final markdown = paragraphs
          .map(_inlineMarkdown)
          .where((t) => t.trim().isNotEmpty)
          .join(' ')
          .trim();
      final text = paragraphs.map(_inlinePlain).join(' ').trim();
      defined.add('[^$label]: $markdown');
      plain.add('[$label] $text');
      json.add({'label': label, 'endnote': note.endnote, 'text': text});
    }
    if (defined.isEmpty) return;
    _blank();
    _md
      ..addAll(defined)
      ..add('');
    _text
      ..add('')
      ..addAll(plain);
    _json.add({'type': 'notes', 'notes': json});
  }

  void comments() {
    final doc = document;
    if (doc == null || doc.comments.isEmpty) return;
    final lines = <String>[];
    for (final comment in doc.comments) {
      final text = comment.paragraphs.map(_inlinePlain).join(' ').trim();
      if (text.isEmpty) continue;
      final author = comment.author.trim();
      lines.add(author.isEmpty ? text : '$author: $text');
    }
    if (lines.isEmpty) return;
    _section('Comments', lines, 'comments');
  }

  void _section(String title, List<String> lines, String type) {
    _inList = false;
    _blank();
    _md
      ..add('---')
      ..add('')
      ..add('**$title**')
      ..add('');
    for (final line in lines) {
      _md.add('- ${_escape(line)}');
    }
    _md.add('');
    _text
      ..add('')
      ..add(title)
      ..addAll(lines);
    _json.add({'type': type, 'items': lines});
  }

  String _noteKey(int id, bool endnote) => '${endnote ? 'e' : 'f'}$id';

  String _noteLabel(WmlRun run) {
    final key = _noteKey(run.noteRefId!, run.noteRefEndnote);
    return _noteLabels.putIfAbsent(key, () {
      final endnotes = _noteLabels.keys.where((k) => k.startsWith('e')).length;
      final footnotes = _noteLabels.length - endnotes;
      return run.noteRefEndnote ? 'e${endnotes + 1}' : '${footnotes + 1}';
    });
  }

  String _inlinePlain(WmlParagraph paragraph) {
    final buffer = StringBuffer();
    for (final inline in paragraph.inlines) {
      if (inline is! WmlRun) continue;
      if (inline.noteRefId != null) {
        if (!inline.noteRefCustomMark) buffer.write('[${_noteLabel(inline)}]');
        continue;
      }
      if (inline.inlineVisual != null) continue;
      buffer.write(_clean(inline.text));
    }
    return buffer.toString().trimRight();
  }

  String _inlineMarkdown(WmlParagraph paragraph, {bool plainBold = false}) {
    final segments = <_Segment>[];
    for (final inline in paragraph.inlines) {
      if (inline is! WmlRun) continue;
      if (inline.noteRefId != null) {
        if (!inline.noteRefCustomMark) {
          segments.add(_Segment.raw('[^${_noteLabel(inline)}]'));
        }
        continue;
      }
      if (inline.inlineVisual != null) continue;
      final text = _clean(inline.text);
      if (text.isEmpty) continue;
      final link = inline.hyperlink;
      segments.add(
        _Segment(
          text,
          bold: inline.properties.bold && !plainBold,
          italic: inline.properties.italic,
          url: link != null && link.isWeb ? link.url : null,
        ),
      );
    }
    final merged = <_Segment>[];
    for (final segment in segments) {
      final last = merged.lastOrNull;
      if (last != null && last.sameStyle(segment)) {
        merged[merged.length - 1] = last.join(segment);
      } else {
        merged.add(segment);
      }
    }
    return merged.map((segment) => segment.markdown).join().trimRight();
  }
}

String _clean(String text) => text
    .replaceAll('￼', '')
    .replaceAll('\t', ' ')
    .replaceAll('­', '')
    .replaceAll('\r', '');

/// Escapes characters that would change markdown emphasis or code.
String _escape(String text) =>
    text.replaceAllMapped(RegExp(r'[\\`*_]'), (m) => '\\${m[0]}');

final class _Segment {
  _Segment(this.text, {this.bold = false, this.italic = false, this.url})
    : raw = false;
  _Segment.raw(this.text)
    : bold = false,
      italic = false,
      url = null,
      raw = true;

  final String text;
  final bool bold;
  final bool italic;
  final String? url;
  final bool raw;

  bool sameStyle(_Segment other) =>
      !raw &&
      !other.raw &&
      bold == other.bold &&
      italic == other.italic &&
      url == other.url;

  _Segment join(_Segment other) =>
      _Segment(text + other.text, bold: bold, italic: italic, url: url);

  String get markdown {
    if (raw) return text;
    final lines = text.split('\n');
    return lines.map(_line).join('  \n');
  }

  String _line(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return line;
    final lead = line.substring(0, line.indexOf(trimmed));
    final tail = line.substring(lead.length + trimmed.length);
    var body = _escape(trimmed);
    final marker = bold && italic
        ? '***'
        : bold
        ? '**'
        : italic
        ? '*'
        : '';
    body = '$marker$body$marker';
    if (url != null) body = '[$body](${url!.replaceAll(')', '%29')})';
    return '$lead$body$tail';
  }
}

/// A GitHub-flavoured markdown table. The first row is the header.
List<String> markdownTable(List<List<String>> rows) {
  var width = 0;
  for (final row in rows) {
    if (row.length > width) width = row.length;
  }
  if (width == 0) return const [];
  String line(List<String> cells) {
    final padded = [
      for (var i = 0; i < width; i++)
        i < cells.length ? cells[i].replaceAll('\n', '<br>') : '',
    ];
    return '| ${padded.join(' | ')} |';
  }

  return [
    line(rows.first),
    '|${List.filled(width, ' --- ').join('|')}|',
    for (final row in rows.skip(1)) line(row),
  ];
}
