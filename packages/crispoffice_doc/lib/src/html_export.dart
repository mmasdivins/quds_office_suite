import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';

/// Writes [document] as one self-contained HTML5 page: headings, paragraphs,
/// lists, tables, pictures as `data:` URIs, notes at the end and tracked
/// changes as `<ins>`/`<del>`. What the page cannot show is added to
/// [limitations] by name.
String wordToHtml(
  WmlDocument document, {
  required String title,
  required List<String> limitations,
}) {
  final writer = _HtmlWriter(document, limitations);
  for (final (index, section) in document.sections.indexed) {
    if (index > 0 && section.breakKind != WmlSectionBreakKind.continuous) {
      writer.pageBreak();
    }
    writer.blocks(section.blocks);
  }
  writer
    ..closeLists()
    ..notes()
    ..noteLimitations();
  final heading = document.properties.title.trim();
  return writer.page(heading.isEmpty ? title : heading);
}

final _orderedLabel = RegExp(
  r'^\s*[(\[]?(?:\d+|[a-zA-Z]{1,5})(?:\.\d+)*[.)\]:]?\s*$',
);
final _numericLabel = RegExp(r'^\s*(\d+)[.)]?\s*$');
final _hexColor = RegExp(r'^[0-9A-Fa-f]{6}$');

/// One open list level: its tag and whether an item is still open.
final class _OpenList {
  _OpenList(this.tag);
  final String tag;
  var itemOpen = false;
}

/// A piece of run text with the change it belongs to.
final class _Piece {
  _Piece(this.run, this.text, this.revision) : anchor = null;

  /// A bookmark target that internal links point to.
  _Piece.anchor(String this.anchor) : run = null, text = '', revision = null;

  final WmlRun? run;
  final String text;
  final WmlRevision? revision;
  final String? anchor;
}

final class _HtmlWriter {
  _HtmlWriter(this.document, this.limitations) : _parent = null {
    final pending = [
      for (final revision in document.revisions)
        if (revision.accepted == null &&
            (revision.kind.isInsertion || revision.kind.isDeletion))
          revision,
    ];
    final resolved = WordRevisions.resolveParagraphs(document, pending);
    for (final MapEntry(key: revision, value: paragraph) in resolved.entries) {
      if (paragraph == null) continue;
      _revisions.putIfAbsent(paragraph, () => []).add(revision);
    }
    _bodySize = _commonFontSize();
  }

  /// A writer for a table cell or a note, sharing the page's state.
  _HtmlWriter._child(_HtmlWriter parent)
    : document = parent.document,
      limitations = parent.limitations,
      _parent = parent {
    _bodySize = parent._bodySize;
  }

  final WmlDocument document;
  final List<String> limitations;
  final _HtmlWriter? _parent;
  final _out = StringBuffer();
  final _lists = <_OpenList>[];
  final _revisions = Map<WmlParagraph, List<WmlRevision>>.identity();

  /// Note keys (`f12`, `e3`) in order of first reference, with their
  /// numbers. Only the writer of the page keeps them.
  final _noteNumbers = <String, int>{};
  final _noteRefs = <String, int>{};
  late final int _bodySize;

  _HtmlWriter get _root => _parent?._root ?? this;

  void _limit(String name) {
    if (!limitations.contains(name)) limitations.add(name);
  }

  /// The most common run size in half-points: the page's base size.
  int _commonFontSize() {
    final counts = <int, int>{};
    for (final paragraph in document.paragraphs) {
      for (final inline in paragraph.inlines) {
        if (inline is WmlRun && inline.text.isNotEmpty) {
          final size = inline.properties.fontSizeHalfPoints;
          counts[size] = (counts[size] ?? 0) + inline.text.length;
        }
      }
    }
    var best = 22;
    var most = -1;
    for (final MapEntry(key: size, value: count) in counts.entries) {
      if (count > most && size > 0) {
        best = size;
        most = count;
      }
    }
    return best;
  }

  String page(String title) =>
      '<!DOCTYPE html>\n'
      '<html>\n<head>\n<meta charset="utf-8">\n'
      '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
      '<meta name="generator" content="CrispOffice">\n'
      '<title>${_escape(title)}</title>\n'
      '<style>\n'
      'body{font-family:Calibri,Arial,Helvetica,sans-serif;'
      'font-size:${_points(_bodySize)}pt;line-height:1.4;max-width:48em;'
      'margin:2em auto;padding:0 1em;color:#000;background:#fff}\n'
      'table{border-collapse:collapse;margin:.5em 0}\n'
      'td,th{border:1px solid #999;padding:.2em .4em;vertical-align:top}\n'
      'th{text-align:left}\n'
      'img{max-width:100%;height:auto}\n'
      'hr.page-break{border:0;border-top:1px dashed #bbb;margin:2em 0}\n'
      'ins{background:#e6ffe6;text-decoration:underline}\n'
      'del{background:#ffe6e6;text-decoration:line-through}\n'
      'li.label{list-style:none}\n'
      'li.label>.label{display:inline-block;min-width:1.6em;'
      'margin-left:-1.6em}\n'
      '.tab{white-space:pre}\n'
      '.frame{border:1px solid #ccc;padding:.5em;margin:.5em 0}\n'
      'section.notes{border-top:1px solid #999;margin-top:2em;'
      'font-size:.9em}\n'
      '</style>\n</head>\n<body>\n'
      '$_out'
      '</body>\n</html>\n';

  void pageBreak() {
    closeLists();
    _out.write('<hr class="page-break">\n');
  }

  void blocks(Iterable<WmlBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case WmlParagraph():
          paragraph(block);
        case WmlTable():
          closeLists();
          table(block);
        case WmlContentControlBlock():
          this.blocks(block.blocks);
        case WmlFrame():
          closeLists();
          _limit('textBoxPositions');
          _out.write('<div class="frame">\n');
          this.blocks(block.blocks);
          closeLists();
          _out.write('</div>\n');
        case WmlToc():
          closeLists();
          _out.write('<nav class="toc">\n');
          final items =
              WordToc.nativeParagraphs(block) ??
              [block.titleParagraph, ...block.itemParagraphs];
          for (final item in items) {
            paragraph(item, plain: true);
          }
          closeLists();
          _out.write('</nav>\n');
        case WmlVisual():
          closeLists();
          final image = _visual(block);
          if (image.isNotEmpty) _out.write('<p>$image</p>\n');
        case WmlEquation():
          closeLists();
          _limit('equations');
          _out.write(
            '<p class="equation"><code>'
            '${_escape(block.math.linearText)}</code></p>\n',
          );
        case WmlOpaqueBlock():
          _limit('unsupportedContent');
      }
    }
  }

  void paragraph(WmlParagraph paragraph, {bool plain = false}) {
    final properties = paragraph.properties;
    if (properties.pageBreakBefore) pageBreak();
    final heading = plain ? null : WordToc.headingLevelOf(paragraph);
    final numId = properties.numId;
    final listed =
        !plain &&
        numId != null &&
        numId != 0 &&
        !properties.numberingSuppressed;
    final label = (properties.listLabel ?? '').trim();
    final chunks = _inlines(paragraph);
    final style = _paragraphStyle(properties);
    final direction = properties.rightToLeft == true ? ' dir="rtl"' : '';
    for (final (index, chunk) in chunks.indexed) {
      if (index > 0) pageBreak();
      final empty = chunk.trim().isEmpty;
      // A paragraph that only holds a page break leaves no empty lines.
      if (empty && chunks.length > 1) continue;
      if (heading != null) {
        closeLists();
        if (empty) continue;
        final level = heading.clamp(1, 6);
        final prefix = listed && label.isNotEmpty && index == 0
            ? '${_escape(label)} '
            : '';
        _out.write('<h$level$direction$style>$prefix$chunk</h$level>\n');
      } else if (listed && index == 0) {
        _item(properties.ilvl.clamp(0, 8), label, chunk, style, direction);
      } else {
        closeLists();
        // An empty paragraph keeps its vertical space, as in Word.
        _out.write('<p$direction$style>${empty ? '<br>' : chunk}</p>\n');
      }
    }
  }

  void _item(
    int level,
    String label,
    String content,
    String style,
    String direction,
  ) {
    final ordered = label.isNotEmpty && _orderedLabel.hasMatch(label);
    final tag = ordered ? 'ol' : 'ul';
    while (_lists.length > level + 1) {
      _closeList();
    }
    if (_lists.length == level + 1 && _lists.last.tag != tag) _closeList();
    if (_lists.length == level + 1 && _lists.last.itemOpen) {
      _out.write('</li>\n');
      _lists.last.itemOpen = false;
    }
    while (_lists.length < level + 1) {
      if (_lists.isNotEmpty && !_lists.last.itemOpen) {
        // A level skipped in the source still needs an item to nest in.
        _out.write('<li class="label">');
        _lists.last.itemOpen = true;
      }
      final opened = _OpenList(_lists.length == level ? tag : 'ul');
      _out.write('<${opened.tag}>\n');
      _lists.add(opened);
    }
    final numeric = _numericLabel.firstMatch(label);
    if (ordered && numeric != null) {
      _out.write('<li value="${numeric[1]}"$direction$style>$content');
    } else if (ordered || (label.isNotEmpty && label != '•')) {
      // Labels such as "a)", "1.2" or a custom bullet are shown as written.
      _out.write(
        '<li class="label"$direction$style><span class="label">'
        '${_escape(label)}</span> $content',
      );
    } else {
      _out.write('<li$direction$style>$content');
    }
    _lists.last.itemOpen = true;
  }

  void _closeList() {
    final list = _lists.removeLast();
    if (list.itemOpen) _out.write('</li>\n');
    _out.write('</${list.tag}>\n');
  }

  void closeLists() {
    while (_lists.isNotEmpty) {
      _closeList();
    }
  }

  String _paragraphStyle(WmlParagraphProps properties) {
    final rtl = properties.rightToLeft == true;
    final align = switch (properties.justification) {
      WmlJustification.center => 'center',
      WmlJustification.right => rtl ? null : 'right',
      WmlJustification.left => rtl ? 'left' : null,
      WmlJustification.justify || WmlJustification.distributed => 'justify',
    };
    final fill = properties.shadingFill;
    final rules = [
      if (align != null) 'text-align:$align',
      if (fill != null && _hexColor.hasMatch(fill)) 'background:#$fill',
    ];
    return rules.isEmpty ? '' : ' style="${rules.join(';')}"';
  }

  void table(WmlTable table) {
    _out.write('<table>\n');
    final rows = table.rows;
    // The grid column of every cell, to find the cells a vertical merge
    // spans.
    final starts = <List<int>>[];
    for (final row in rows) {
      var column = row.gridBefore;
      final columns = <int>[];
      for (final cell in row.cells) {
        columns.add(column);
        column += cell.gridSpan;
      }
      starts.add(columns);
    }
    WmlVMerge? mergeAt(int row, int column) {
      final index = starts[row].indexOf(column);
      return index < 0 ? null : rows[row].cells[index].vMerge;
    }

    for (final (r, row) in rows.indexed) {
      _out.write('<tr>');
      final tag = row.repeatHeader ? 'th' : 'td';
      for (final (c, cell) in row.cells.indexed) {
        if (cell.vMerge == WmlVMerge.cont) continue;
        var rowSpan = 1;
        if (cell.vMerge == WmlVMerge.restart) {
          while (r + rowSpan < rows.length &&
              mergeAt(r + rowSpan, starts[r][c]) == WmlVMerge.cont) {
            rowSpan++;
          }
        }
        final fill = cell.fillColor;
        final attributes = [
          if (cell.gridSpan > 1) ' colspan="${cell.gridSpan}"',
          if (rowSpan > 1) ' rowspan="$rowSpan"',
          if (fill != null && _hexColor.hasMatch(fill))
            ' style="background:#$fill"',
        ].join();
        _out.write('<$tag$attributes>${_cell(cell.blocks)}</$tag>');
      }
      _out.write('</tr>\n');
    }
    _out.write('</table>\n');
  }

  /// Cell content: one plain paragraph stays inline; more become blocks.
  String _cell(List<WmlBlock> blocks) {
    final child = _HtmlWriter._child(this);
    if (blocks.length == 1 && blocks.single is WmlParagraph) {
      final paragraph = blocks.single as WmlParagraph;
      final numId = paragraph.properties.numId;
      if ((numId == null || numId == 0) &&
          WordToc.headingLevelOf(paragraph) == null &&
          !paragraph.properties.pageBreakBefore) {
        return child._inlines(paragraph).join('<br>');
      }
    }
    child
      ..blocks(blocks)
      ..closeLists();
    return '\n${child._out}';
  }

  /// The paragraph's inline content as HTML, split at manual page breaks.
  List<String> _inlines(WmlParagraph paragraph) {
    final revisions = _root._revisions[paragraph] ?? const <WmlRevision>[];
    final chunks = <String>[];
    final pieces = <_Piece>[];
    var offset = 0;
    final generated = WordBookmarks.generatedName(paragraph);
    if (generated != null) pieces.add(_Piece.anchor(generated));
    for (final inline in paragraph.inlines) {
      switch (inline) {
        case WmlBookmarkBoundary(isStart: true, :final name?):
          pieces.add(_Piece.anchor(name));
        case WmlRun():
          final text = inline.text;
          if (revisions.isEmpty || text.isEmpty) {
            pieces.add(_Piece(inline, text, null));
          } else {
            // Split the run where a tracked change starts or ends.
            final cuts = <int>{0, text.length};
            for (final revision in revisions) {
              for (final at in [revision.start, revision.end]) {
                if (at > offset && at < offset + text.length) {
                  cuts.add(at - offset);
                }
              }
            }
            final sorted = cuts.toList()..sort();
            for (var i = 0; i + 1 < sorted.length; i++) {
              final from = offset + sorted[i];
              final to = offset + sorted[i + 1];
              WmlRevision? owner;
              for (final revision in revisions) {
                if (revision.start <= from && to <= revision.end) {
                  owner = revision;
                  break;
                }
              }
              pieces.add(
                _Piece(inline, text.substring(sorted[i], sorted[i + 1]), owner),
              );
            }
          }
          offset += text.length;
        case WmlBreak(type: WmlBreakType.page):
          chunks.add(_render(pieces));
          pieces.clear();
        case WmlObject():
          _limit('embeddedObjects');
        case WmlOpaqueInline():
          _limit('unsupportedContent');
        default:
          break;
      }
    }
    chunks.add(_render(pieces));
    return chunks;
  }

  /// Pieces as HTML: links outermost, then changes, then formatting.
  String _render(List<_Piece> pieces) {
    final out = StringBuffer();
    String? link;
    WmlRevision? open;
    void closeRevision() {
      final revision = open;
      if (revision == null) return;
      out.write(revision.kind.isDeletion ? '</del>' : '</ins>');
      open = null;
    }

    for (final piece in pieces) {
      if (piece.anchor case final anchor?) {
        out.write('<span id="${_escape(anchor)}"></span>');
        continue;
      }
      final html = _piece(piece);
      if (html.isEmpty) continue;
      final target = _href(piece.run!.hyperlink);
      if (target != link) {
        closeRevision();
        if (link != null) out.write('</a>');
        link = target;
        if (target != null) out.write('<a href="${_escape(target)}">');
      }
      final revision = piece.revision;
      if (!identical(revision, open)) {
        closeRevision();
        if (revision != null) {
          final tag = revision.kind.isDeletion ? 'del' : 'ins';
          final date = revision.dateIso.isEmpty
              ? ''
              : ' datetime="${_escape(revision.dateIso)}"';
          out.write('<$tag data-author="${_escape(revision.author)}"$date>');
          open = revision;
        }
      }
      out.write(html);
    }
    closeRevision();
    if (link != null) out.write('</a>');
    return out.toString();
  }

  String? _href(WmlHyperlink? link) {
    if (link == null) return null;
    if (link.isWeb) return link.url;
    if (link.isInternal) return '#${link.anchor}';
    final target = link.url ?? link.file;
    if (target == null || target.isEmpty) return null;
    final scheme = Uri.tryParse(target)?.scheme.toLowerCase() ?? '';
    // Script and data links would run in the reader's browser.
    if (const {'javascript', 'vbscript', 'data'}.contains(scheme)) return null;
    return target;
  }

  String _piece(_Piece piece) {
    final run = piece.run!;
    if (run.noteRefId != null) return _noteReference(run);
    if (run.inlineVisual != null) return _visual(run.inlineVisual!);
    final text = piece.text.replaceAll('\uFFFC', '');
    if (text.isEmpty) return '';
    final buffer = StringBuffer();
    for (final (index, line) in text.split('\n').indexed) {
      if (index > 0) buffer.write('<br>');
      buffer.write(
        _escape(line).replaceAll('\t', '<span class="tab">\t</span>'),
      );
    }
    return _format(run.properties, buffer.toString());
  }

  String _format(WmlRunProps properties, String html) {
    var result = html;
    final color = properties.color;
    final background = WmlHighlight.toRgb(properties.highlight);
    final size = properties.fontSizeHalfPoints;
    final rules = <String>[
      if (_hexColor.hasMatch(color) && color != '000000') 'color:#$color',
      if (background != null && _hexColor.hasMatch(background))
        'background:#$background',
      if (size != _bodySize &&
          size > 0 &&
          properties.vertAlign == WmlVertAlign.baseline)
        'font-size:${_points(size)}pt',
      if (properties.allCaps) 'text-transform:uppercase',
      if (properties.smallCaps) 'font-variant:small-caps',
    ];
    if (rules.isNotEmpty) {
      result = '<span style="${rules.join(';')}">$result</span>';
    }
    result = switch (properties.vertAlign) {
      WmlVertAlign.superscript => '<sup>$result</sup>',
      WmlVertAlign.subscript => '<sub>$result</sub>',
      WmlVertAlign.baseline => result,
    };
    if (properties.strike) result = '<s>$result</s>';
    if (properties.underline != WmlUnderline.none) result = '<u>$result</u>';
    if (properties.italic) result = '<em>$result</em>';
    if (properties.bold) result = '<strong>$result</strong>';
    return result;
  }

  static String _noteKey(int id, bool endnote) => '${endnote ? 'e' : 'f'}$id';

  String _noteReference(WmlRun run) {
    final root = _root;
    final key = _noteKey(run.noteRefId!, run.noteRefEndnote);
    final number = root._noteNumbers.putIfAbsent(
      key,
      () => root._noteNumbers.keys.where((k) => k[0] == key[0]).length + 1,
    );
    final uses = root._noteRefs[key] = (root._noteRefs[key] ?? 0) + 1;
    final id = uses == 1 ? 'ref-$key' : 'ref-$key-$uses';
    final label = run.noteRefEndnote ? _roman(number) : '$number';
    return '<sup class="note-ref"><a href="#note-$key" id="$id">'
        '$label</a></sup>';
  }

  /// Footnotes, then endnotes, each in the order of their first reference,
  /// with a link back to it.
  void notes() {
    for (final endnote in [false, true]) {
      int number(WmlNote note) => _noteNumbers[_noteKey(note.id, endnote)]!;
      final notes = [
        for (final note in endnote ? document.endnotes : document.footnotes)
          if (_noteNumbers.containsKey(_noteKey(note.id, endnote))) note,
      ]..sort((a, b) => number(a).compareTo(number(b)));
      if (notes.isEmpty) continue;
      _out.write(
        '<section class="notes ${endnote ? 'endnotes' : 'footnotes'}">\n'
        '<h2>${endnote ? 'Endnotes' : 'Footnotes'}</h2>\n'
        '<ol${endnote ? ' type="i"' : ''}>\n',
      );
      for (final note in notes) {
        final key = _noteKey(note.id, endnote);
        final child = _HtmlWriter._child(this)
          ..blocks(note.blocks)
          ..closeLists();
        var body = child._out.toString().trim();
        final back =
            '<a href="#ref-$key" class="note-back" '
            'aria-label="Back to the text">↩</a>';
        // The back-link goes inside the last paragraph when there is one.
        body = body.endsWith('</p>')
            ? '${body.substring(0, body.length - 4)} $back</p>'
            : '$body\n<p>$back</p>';
        _out.write(
          '<li id="note-$key" value="${number(note)}">\n$body\n</li>\n',
        );
      }
      _out.write('</ol>\n</section>\n');
    }
  }

  void noteLimitations() {
    if (document.comments.isNotEmpty) _limit('comments');
    final headers = document.sections.any(
      (section) => [
        section.header,
        section.footer,
        section.firstHeader,
        section.firstFooter,
        section.evenHeader,
        section.evenFooter,
      ].any((story) => story.any((p) => p.text.trim().isNotEmpty)),
    );
    if (headers) _limit('headersFooters');
    _limit('pageLayout');
  }

  String _visual(WmlVisual visual) {
    final image = visual.visual;
    if (!image.isPicture) {
      _limit(image.isChart ? 'charts' : 'drawings');
      final title = image.title.trim();
      return title.isEmpty
          ? ''
          : '<span class="drawing">[${_escape(title)}]</span>';
    }
    final bytes = image.imageBytes;
    if (bytes == null || bytes.isEmpty) return '';
    final mime = _imageType(bytes);
    if (mime == null) {
      _limit('metafileImages');
      return '';
    }
    final size = [
      if (image.width > 0) 'width:${_number(image.width)}pt',
      if (image.height > 0) 'height:${_number(image.height)}pt',
    ].join(';');
    return '<img src="data:$mime;base64,${base64Encode(bytes)}" '
        'alt="${_escape(image.title)}"'
        '${size.isEmpty ? '' : ' style="$size"'}>';
  }
}

/// The MIME type of a picture a browser can show, or null.
String? _imageType(Uint8List bytes) {
  bool starts(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (starts([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (starts([0x42, 0x4D])) return 'image/bmp';
  if (starts([0x52, 0x49, 0x46, 0x46]) && starts([0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  final head = latin1
      .decode(bytes.sublist(0, bytes.length < 512 ? bytes.length : 512))
      .trimLeft();
  if (head.startsWith('<') && head.contains('<svg')) return 'image/svg+xml';
  return null;
}

String _points(int halfPoints) => _number(halfPoints / 2);

String _number(double value) {
  final rounded = (value * 10).round() / 10;
  return rounded == rounded.roundToDouble() ? '${rounded.round()}' : '$rounded';
}

String _roman(int value) {
  const numerals = [
    (1000, 'm'),
    (900, 'cm'),
    (500, 'd'),
    (400, 'cd'),
    (100, 'c'),
    (90, 'xc'),
    (50, 'l'),
    (40, 'xl'),
    (10, 'x'),
    (9, 'ix'),
    (5, 'v'),
    (4, 'iv'),
    (1, 'i'),
  ];
  final out = StringBuffer();
  var rest = value;
  for (final (amount, numeral) in numerals) {
    while (rest >= amount) {
      out.write(numeral);
      rest -= amount;
    }
  }
  return out.toString();
}

final _invalid = RegExp('[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]');

String _escape(String text) => text
    .replaceAll(_invalid, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
