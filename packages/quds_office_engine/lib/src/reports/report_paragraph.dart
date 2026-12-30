/// Paragraphs with text in several formats, for texts with runs or tags.
library;

import 'dart:math' as math;

import 'report_fonts.dart';
import 'report_layout.dart';
import 'report_template.dart';

/// A piece of a text that has the tags `<b>`, `<i>` and `<u>`.
typedef ReportMarkupPiece = ({
  String text,
  bool bold,
  bool italic,
  bool underline,
});

final RegExp _tags = RegExp(
  r'<(/?)(b|strong|i|em|u|br)\s*/?>',
  caseSensitive: false,
);

/// [text] cut at its tags `<b>`, `<i>`, `<u>` and `<br>`, or null when it has
/// none. Any other `<` is text.
List<ReportMarkupPiece>? reportMarkup(String text) {
  if (!text.contains('<')) {
    return null;
  }
  final List<ReportMarkupPiece> out = <ReportMarkupPiece>[];
  var bold = 0;
  var italic = 0;
  var underline = 0;
  var at = 0;
  var found = false;
  void add(String s) {
    if (s.isNotEmpty) {
      out.add((
        text: s,
        bold: bold > 0,
        italic: italic > 0,
        underline: underline > 0,
      ));
    }
  }

  for (final RegExpMatch m in _tags.allMatches(text)) {
    found = true;
    add(text.substring(at, m.start));
    at = m.end;
    final int by = m[1]!.isEmpty ? 1 : -1;
    switch (m[2]!.toLowerCase()) {
      case 'b' || 'strong':
        bold = math.max(0, bold + by);
      case 'i' || 'em':
        italic = math.max(0, italic + by);
      case 'u':
        underline = math.max(0, underline + by);
      default:
        add('\n');
    }
  }
  if (!found) {
    return null;
  }
  add(text.substring(at));
  return out;
}

/// Text of one format in one line of a [ReportParagraph].
class ReportParagraphPiece {
  /// ReportParagraphPiece API.
  const ReportParagraphPiece({
    required this.span,
    required this.shaped,
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.lineTop,
    required this.lineBottom,
  });

  /// The span it comes from, for its font and color.
  final ReportFlowSpan span;

  /// text API.
  final String text;

  /// [text] as one line.
  final ReportShapedText shaped;

  /// Left edge, from that of the paragraph.
  final double left;

  /// Top, from that of the paragraph. The pieces of a line share a baseline.
  final double top;

  /// width API.
  final double width;

  /// Top of its line.
  final double lineTop;

  /// Bottom of its line.
  final double lineBottom;
}

class _Bit {
  _Bit(this.span, this.text, this.width, {this.blank = false});

  final ReportFlowSpan span;
  String text;
  double width;
  final bool blank;
}

/// [ReportFlowSpan]s set one after another, wrapped as one text.
class ReportParagraph {
  const ReportParagraph._(this.pieces, this.height);

  /// Sets [spans] in lines of [maxWidth]. [align] is a physical side, center
  /// or justify.
  factory ReportParagraph.layout(
    List<ReportFlowSpan> spans, {
    required ReportTextShaper shaper,
    required double maxWidth,
    required ReportTextAlign align,
    required bool rtl,
    bool wrap = true,
    double lineSpacing = 1,
  }) {
    final List<ReportParagraphPiece> pieces = <ReportParagraphPiece>[];
    var y = 0.0;
    var line = <_Bit>[];
    var lineWidth = 0.0;
    double measure(String s, ReportFlowSpan span) =>
        shaper.measure(s, span.font);

    // [last]: the line ends here, and not because the next word did not fit.
    void end(ReportFlowSpan span, {required bool last}) {
      while (line.isNotEmpty && line.last.blank) {
        lineWidth -= line.removeLast().width;
      }
      final Iterable<ReportFontSpec> fonts = line.isEmpty
          ? <ReportFontSpec>[span.font]
          : line.map((_Bit b) => b.span.font);
      var ascent = 0.0;
      var descent = 0.0;
      for (final ReportFontSpec f in fonts) {
        final double up = shaper.ascent(f, lineSpacing: lineSpacing);
        ascent = math.max(ascent, up);
        descent = math.max(
          descent,
          shaper.lineHeight(f, lineSpacing: lineSpacing) - up,
        );
      }
      final double slack = maxWidth - lineWidth;
      final int gaps = line.where((_Bit b) => b.blank).length;
      final bool spread =
          align == ReportTextAlign.justify && !last && gaps > 0 && slack > 0;
      if (!spread) {
        // One piece for each format.
        final List<_Bit> joined = <_Bit>[];
        for (final _Bit b in line) {
          if (joined.isNotEmpty && identical(joined.last.span, b.span)) {
            joined.last
              ..text += b.text
              ..width += b.width;
          } else {
            joined.add(_Bit(b.span, b.text, b.width));
          }
        }
        line = joined;
      }
      var x = switch (align) {
        ReportTextAlign.center => slack / 2,
        ReportTextAlign.left => rtl ? slack : 0.0,
        ReportTextAlign.right => rtl ? 0.0 : slack,
        _ => 0.0,
      };
      for (final _Bit b in line) {
        final double w = b.width + (spread && b.blank ? slack / gaps : 0);
        if (b.text.trim().isNotEmpty || b.span.underline) {
          final ReportShapedText shaped = shaper.shape(
            b.text,
            b.span.font,
            maxWidth: 100000,
            rtl: rtl,
            wrap: false,
            lineSpacing: lineSpacing,
          );
          pieces.add(
            ReportParagraphPiece(
              span: b.span,
              text: b.text,
              shaped: shaped,
              left: rtl ? maxWidth - x - b.width : x,
              top: y + ascent - shaped.ascent,
              width: b.width,
              lineTop: y,
              lineBottom: y + ascent + descent,
            ),
          );
        }
        x += w;
      }
      y += ascent + descent;
      line = <_Bit>[];
      lineWidth = 0;
    }

    // Parts of a word can have different formats.
    var word = <_Bit>[];
    void put(_Bit b) {
      line.add(b);
      lineWidth += b.width;
    }

    void endWord() {
      if (word.isEmpty) {
        return;
      }
      final double width = word.fold(0, (double w, _Bit b) => w + b.width);
      if (wrap &&
          lineWidth + width > maxWidth + 0.01 &&
          line.any((_Bit b) => !b.blank)) {
        end(word.first.span, last: false);
      }
      if (!wrap || lineWidth + width <= maxWidth + 0.01) {
        word.forEach(put);
      } else {
        // Longer than a line: cut anywhere.
        for (final _Bit b in word) {
          for (final int rune in b.text.runes) {
            final String c = String.fromCharCode(rune);
            final double w = measure(c, b.span);
            if (line.isNotEmpty && lineWidth + w > maxWidth + 0.01) {
              end(b.span, last: false);
            }
            if (line.isNotEmpty && identical(line.last.span, b.span)) {
              line.last
                ..text += c
                ..width += w;
              lineWidth += w;
            } else {
              put(_Bit(b.span, c, w));
            }
          }
        }
      }
      word = <_Bit>[];
    }

    for (final ReportFlowSpan span in spans) {
      for (final RegExpMatch m in _parts.allMatches(span.text)) {
        final String s = m[0]!;
        if (s.startsWith('\n') || s.startsWith('\r')) {
          endWord();
          end(span, last: true);
        } else if (s.startsWith(' ') || s.startsWith('\t')) {
          endWord();
          final String blank = s.replaceAll('\t', '    ');
          put(_Bit(span, blank, measure(blank, span), blank: true));
        } else {
          word.add(_Bit(span, s, measure(s, span)));
        }
      }
    }
    endWord();
    if (spans.isNotEmpty) {
      end(spans.last, last: true);
    }
    return ReportParagraph._(pieces, y);
  }

  static final RegExp _parts = RegExp(r'\r\n|\r|\n|[ \t]+|[^ \t\r\n]+');

  /// pieces API.
  final List<ReportParagraphPiece> pieces;

  /// Height of all the lines, points.
  final double height;
}
