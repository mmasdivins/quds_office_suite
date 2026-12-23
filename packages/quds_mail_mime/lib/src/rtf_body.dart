part of 'codec.dart';

final _rtfCodePage = RegExp(
  r'\\ansicpg(-?[0-9]+)|\\(?:mac|pc|pca)(?![a-zA-Z])',
);

extension _RtfFallback on _Reader {
  _Body withRtfFallback(_Body body) {
    final rtf = rtfBody;
    if (rtf == null || (body.html != null && !rtfBodyIsAlternative)) {
      return body;
    }
    final hasHtml = body.html != null;
    // The chosen HTML body retains precedence. A genuine RTF alternative
    // remains separately selectable, including when both parts are present.
    if (hasHtml) attachments.remove(rtf);
    currentPath = rtf.partPath;
    try {
      if (rtf.observedSize > wordRtfInputLimit) {
        throw const _RtfProjectionLimit();
      }
      final source = latin1.decode(rtf.content.bytes);
      final firstGroup = source.indexOf('{', 1);
      final header = firstGroup < 0 ? source : source.substring(0, firstGroup);
      if (_rtfCodePage.allMatches(header).any((match) => match[1] != '1252')) {
        if (!hasHtml) {
          note(
            MailDiagnosticCode.unsupportedCharset,
            'The RTF body uses an unsupported character set and remains an attachment.',
          );
        }
        return body;
      }
      final blocks = readWordRtf(source, preserveTables: true);
      if (blocks.isEmpty) throw const FormatException();
      final remaining = [
        budget.maxBodyBytes - bodyBytes,
        budget.maxDecodedBytes - decodedBytes + rtf.observedSize,
        budget.maxRenderTextBytes - renderBytes,
        wordRtfInputLimit,
      ].reduce(math.min);
      final writer = _RtfBodyWriter(
        bytesRemaining: remaining,
        nodesRemaining: budget.maxHtmlNodes,
        includePlain: body.plain == null && !hasHtml,
      );
      writer.write(blocks, cancellation);
      if (!hasHtml) attachments.remove(rtf);
      final projected = writer.html.toString();
      return _Body(
        plain: body.plain ?? (hasHtml ? null : writer.plain.toString()),
        plainPath: body.plainPath ?? (hasHtml ? null : rtf.partPath),
        html: body.html ?? projected,
        htmlPath: body.htmlPath ?? rtf.partPath,
        rtfHtml: projected,
        rtfPartPath: rtf.partPath,
      );
    } on _RtfProjectionLimit {
      if (!hasHtml) {
        note(
          MailDiagnosticCode.renderLimit,
          'The RTF body exceeds the display limits and remains an attachment.',
        );
      }
    } on FormatException {
      if (!hasHtml) {
        note(
          MailDiagnosticCode.malformedMime,
          'The RTF body could not be displayed and remains an attachment.',
        );
      }
    }
    return body;
  }
}

final class _RtfProjectionLimit implements Exception {
  const _RtfProjectionLimit();
}

final class _RtfBodyWriter {
  _RtfBodyWriter({
    required this._bytesRemaining,
    required this._nodesRemaining,
    required this.includePlain,
  });

  static const _escape = HtmlEscape(HtmlEscapeMode.element);
  static final _rgbPattern = RegExp(r'^[0-9A-Fa-f]{6}$');

  final bool includePlain;
  final plain = StringBuffer();
  final html = StringBuffer();
  int _bytesRemaining;
  int _nodesRemaining;
  void write(List<WmlBlock> blocks, MailCancellationToken? cancellation) {
    for (final (index, block) in blocks.indexed) {
      cancellation?.throwIfCancelled();
      if (index > 0) _addPlain('\n');
      switch (block) {
        case WmlParagraph():
          _addParagraph(block);
        case WmlTable():
          _addTable(block, cancellation);
        default:
          throw const FormatException('Unsupported RTF body block');
      }
    }
  }

  void _addTable(WmlTable table, MailCancellationToken? cancellation) {
    final rowSpans = _rtfRowSpans(table, cancellation);
    _addHtml('<table style="border-collapse:collapse"><tbody>', nodes: 2);
    for (final (rowIndex, row) in table.rows.indexed) {
      cancellation?.throwIfCancelled();
      if (rowIndex > 0) _addPlain('\n');
      _addHtml('<tr>', nodes: 1);
      final tag = row.repeatHeader ? 'th' : 'td';
      for (final (columnIndex, cell) in row.cells.indexed) {
        if (columnIndex > 0) _addPlain('\t');
        if (cell.vMerge == WmlVMerge.cont) continue;
        final rowSpan = rowSpans[cell];
        final spans = [
          if (cell.gridSpan > 1) ' colspan="${cell.gridSpan}"',
          if (rowSpan != null) ' rowspan="$rowSpan"',
        ].join();
        final width = cell.width!;
        final verticalAlignment = switch (cell.verticalAlignment) {
          WmlCellVerticalAlignment.center => 'middle',
          WmlCellVerticalAlignment.bottom => 'bottom',
          _ => 'top',
        };
        final fill = cell.fillColor;
        final styles = [
          'width:${(width * 4 / 3).round().clamp(1, 9999)}px',
          'vertical-align:$verticalAlignment',
          'padding:2px 4px',
          if (row.repeatHeader) ...['text-align:left', 'font-weight:normal'],
          if (fill != null && _rgbPattern.hasMatch(fill))
            'background-color:#$fill',
          for (final entry in cell.borders.entries)
            'border-${entry.key.name}:${_borderCss(entry.value.style, entry.value.width, entry.value.color)}',
        ];
        _addHtml('<$tag$spans style="${styles.join(';')}">', nodes: 1);
        for (final (index, paragraph)
            in cell.blocks.whereType<WmlParagraph>().indexed) {
          if (index > 0) _addPlain('\n');
          _addParagraph(paragraph);
        }
        _addHtml('</$tag>');
      }
      _addHtml('</tr>');
    }
    _addHtml('</tbody></table>');
  }

  Map<WmlTableCell, int> _rtfRowSpans(
    WmlTable table,
    MailCancellationToken? cancellation,
  ) {
    final spans = <WmlTableCell, int>{};
    var above = <int, WmlTableCell>{};
    var current = <int, WmlTableCell>{};
    for (final row in table.rows) {
      cancellation?.throwIfCancelled();
      var column = row.gridBefore;
      for (final cell in row.cells) {
        switch (cell.vMerge) {
          case WmlVMerge.restart:
            current[column] = cell;
          case WmlVMerge.cont:
            // The RTF importer has already checked the complete extent.
            final origin = above[column]!;
            spans[origin] = (spans[origin] ?? 1) + 1;
            current[column] = origin;
          case WmlVMerge.none:
            break;
        }
        column += cell.gridSpan;
      }
      (above, current) = (current, above);
      current.clear();
    }
    return spans;
  }

  String _borderCss(String style, double? width, String? color) {
    if (!const {'solid', 'double', 'dotted', 'dashed'}.contains(style)) {
      return 'none';
    }
    final ink = color != null && _rgbPattern.hasMatch(color)
        ? '#$color'
        : 'currentColor';
    return '${(width ?? 0.75).toStringAsFixed(2)}pt $style $ink';
  }

  void _addParagraph(WmlParagraph paragraph) {
    final props = paragraph.properties;
    final direction = switch (props.rightToLeft) {
      true => ' dir="rtl"',
      false => ' dir="ltr"',
      null => '',
    };
    final alignment = switch (props.justification) {
      WmlJustification.center => 'center',
      WmlJustification.right => 'right',
      WmlJustification.justify => 'justify',
      _ => 'left',
    };
    final style = props.explicitJustification
        ? ' style="text-align:$alignment"'
        : '';
    _addHtml('<p$direction$style>', nodes: 1);
    for (final inline in paragraph.inlines) {
      if (inline is WmlRun) _addRun(inline);
      if (inline is WmlBreak) {
        _addPlain('\n');
        _addHtml('<br>', nodes: 1);
      }
    }
    _addHtml('</p>');
  }

  void _addRun(WmlRun run) {
    final props = run.properties;
    final tags = [
      if (props.bold) 'strong',
      if (props.italic) 'em',
      if (props.underline != WmlUnderline.none) 'u',
      if (props.strike) 's',
      if (props.vertAlign == WmlVertAlign.superscript) 'sup',
      if (props.vertAlign == WmlVertAlign.subscript) 'sub',
    ];
    final color = props.color;
    final highlight = props.highlight;
    final size = props.fontSizeHalfPoints;
    final style = [
      if (props.explicitProperties.contains('color') &&
          _rgbPattern.hasMatch(color))
        'color:#$color',
      if (size != 22 && size >= 16 && size <= 144)
        'font-size:${size ~/ 2}${size.isOdd ? '.5' : ''}pt',
      if (highlight != null && _rgbPattern.hasMatch(highlight))
        'background-color:#$highlight',
    ];
    final span = style.isEmpty ? '' : '<span style="${style.join(';')}">';
    _addPlain(run.text);
    // RTF writes an in-paragraph line break as a newline in the run text. A
    // browser collapses that whitespace, so the formatted projection uses an
    // explicit break, and each break is charged to the node budget.
    final segments = run.text.split('\n');
    final text = segments.map(_escape.convert).join('<br>');
    final breaks = segments.length - 1;
    _addHtml(
      '$span'
      '${tags.map((tag) => '<$tag>').join()}'
      '$text'
      '${tags.reversed.map((tag) => '</$tag>').join()}'
      '${span.isEmpty ? '' : '</span>'}',
      nodes: 1 + tags.length + (span.isEmpty ? 0 : 1) + breaks,
    );
  }

  void _addPlain(String text) {
    if (includePlain) _add(plain, text);
  }

  void _addHtml(String text, {int nodes = 0}) {
    _nodesRemaining -= nodes;
    if (_nodesRemaining < 0) throw const _RtfProjectionLimit();
    _add(html, text);
  }

  void _add(StringBuffer output, String text) {
    if (text.length > _bytesRemaining) throw const _RtfProjectionLimit();
    _bytesRemaining -= utf8.encode(text).length;
    if (_bytesRemaining < 0) throw const _RtfProjectionLimit();
    output.write(text);
  }
}
