/// Word documents inside a report: a `.docx` or RTF text laid out as one continuous
/// column and turned into the same primitives as every other element, so the
/// preview, the PDF and the page breaks treat it alike.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../bidi/line_breaker.dart';
import '../builders/image_fit.dart';
import '../fonts/office_font_set.dart';
import '../fonts/office_typeface.dart';
import '../fonts/sfnt_parser.dart';
import '../visual/office_media.dart';
import '../visual/office_visual.dart';
import '../word/layout/word_layout.dart';
import '../word/math/omml_layout.dart';
import '../word/model/wml_clone.dart';
import '../word/model/wml_document.dart';
import '../word/model/wml_run_edit.dart';
import '../word/model/word_tree.dart';
import '../word/properties/wml_properties.dart';
import '../word/rtf/word_rtf.dart';
import '../word/serial/word_deserializer.dart';
import 'report_fonts.dart';
import 'report_layout.dart';
import 'report_template.dart';
import 'report_units.dart';
import 'report_value.dart';

/// Thrown when bytes are not a Word document that can be read.
class ReportWordException implements Exception {
  /// ReportWordException API.
  const ReportWordException(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => 'ReportWordException: $message';
}

/// A Word document laid out at a width, relative to its own top left corner.
///
/// The body is one continuous column: the page size, margins, columns,
/// headers and footers of the document do not apply, because the report has
/// its own. Text keeps its fonts, colors, lists and paragraph settings, and
/// tables, pictures, text boxes, equations and notes are drawn. Charts and
/// SmartArt are not; [warnings] names what was left out.
class ReportWordContent {
  ReportWordContent._(this.primitives, this.flow, this.height, this.warnings);

  /// Lays out [docx], or RTF, in [width] points.
  ///
  /// [evaluate] replaces each `{{ }}` of the text; without it they are
  /// printed as they are. Throws [ReportWordException] for bytes that are not
  /// a `.docx` or RTF.
  factory ReportWordContent.layout(
    Uint8List docx, {
    required double width,
    required ReportTextShaper shaper,
    String Function(String placeholder)? evaluate,
    String elementId = '',
    ReportBandKind? band,
  }) {
    final WmlDocument source = _documents[docx] ??= _read(docx);
    final bool merge = evaluate != null && placeholders(docx).isNotEmpty;
    final LaidOutDocument laid;
    if (merge) {
      laid = _engine(shaper).layout(_view(source, width, evaluate: evaluate));
    } else {
      // The designer draws the document again and again.
      final _Cached? hit = _layouts[docx];
      if (hit != null &&
          hit.width == width &&
          _sameFonts(hit.families, shaper.fonts.families)) {
        laid = hit.laid;
      } else {
        laid = _engine(shaper).layout(_view(source, width));
        _layouts[docx] = _Cached(width, shaper.fonts.families, laid);
      }
    }
    return (_Converter(shaper, width, elementId, band)..document(laid)).result;
  }

  /// Drawing operations.
  final List<ReportPrimitive> primitives;

  /// Paragraphs, tables and pictures for the Word and Excel exports.
  final List<ReportFlowItem> flow;

  /// Height of the content, points.
  final double height;

  /// What could not be drawn.
  final List<String> warnings;

  /// Whether [bytes] look like a `.docx` or RTF, without reading them.
  static bool isDocument(Uint8List bytes) =>
      isRtf(bytes) ||
      bytes.length > 3 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  /// Whether [bytes] are RTF text.
  static bool isRtf(Uint8List bytes) {
    var at = 0;
    while (at < bytes.length && bytes[at] <= 32) {
      at++;
    }
    return bytes.length >= at + 5 &&
        String.fromCharCodes(bytes, at, at + 5) == r'{\rtf';
  }

  /// [rtf] as the bytes of a file. Letters that such a file cannot have are
  /// written as codes.
  static Uint8List rtfBytes(String rtf) {
    final BytesBuilder out = BytesBuilder();
    for (final int c in rtf.codeUnits) {
      if (c < 256) {
        out.addByte(c);
      } else {
        out.add('\\u${c > 0x7fff ? c - 0x10000 : c}?'.codeUnits);
      }
    }
    return out.takeBytes();
  }

  /// Whether [bytes] can be read as a `.docx` or RTF.
  static bool isReadable(Uint8List bytes) {
    try {
      _documents[bytes] ??= _read(bytes);
      return true;
    } on ReportWordException {
      return false;
    }
  }

  /// The `{{ }}` written in the text of [docx].
  static Iterable<String> placeholders(Uint8List docx) =>
      (_documents[docx] ??= _read(docx)).sections
          .expand((WmlSection s) => WordTree.paragraphs(s.blocks))
          .expand((WmlParagraph p) => _placeholder.allMatches(p.text))
          .map((RegExpMatch m) => m[0]!);

  static final Expando<WmlDocument> _documents = Expando<WmlDocument>();
  static final Expando<_Cached> _layouts = Expando<_Cached>();

  static WmlDocument _read(Uint8List bytes) {
    if (isRtf(bytes)) {
      return _readRtf(bytes);
    }
    try {
      return WordDeserializer().readBytes(bytes);
    } on Object catch (e) {
      // The reader has no error type of its own for a file of another kind.
      throw ReportWordException('$e');
    }
  }

  static WmlDocument _readRtf(Uint8List bytes) {
    // Fields of a database often end with a zero.
    final String source = String.fromCharCodes(
      bytes,
    ).replaceAll('\x00', '').trim();
    final List<WmlBlock> blocks;
    try {
      blocks = readWordRtf(source, preserveTables: true, listText: true);
    } on Object catch (e) {
      throw ReportWordException('$e');
    }
    if (blocks.isEmpty && !_emptyRtf.hasMatch(source)) {
      throw const ReportWordException('The RTF cannot be read');
    }
    // RTF has no space between paragraphs or lines unless it says so.
    for (final WmlParagraph p in WordTree.paragraphs(blocks)) {
      final WmlParagraphProps props = p.properties;
      if (!props.explicitSpacingBefore) {
        props.spacingBefore = 0;
      }
      if (!props.explicitSpacingAfter) {
        props.spacingAfter = 0;
      }
      if (!props.explicitLineSpacing) {
        props.lineSpacing = 1;
      }
    }
    return WmlDocument(sections: <WmlSection>[WmlSection(blocks: blocks)]);
  }

  /// RTF that is complete, whether or not it has text.
  static final RegExp _emptyRtf = RegExp(r'^\{\\rtf[\s\S]*\}$');

  static bool _sameFonts(List<ReportFontFamily> a, List<ReportFontFamily> b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || !identical(a[i].regular, b[i].regular)) {
        return false;
      }
    }
    return true;
  }

  static final RegExp _placeholder = RegExp(r'\{\{.*?\}\}', dotAll: true);

  /// Far taller than any document, so that only its own page breaks and
  /// sections start a page.
  static const double _pageHeight = 1000000;

  static WmlDocument _view(
    WmlDocument source,
    double width, {
    String Function(String)? evaluate,
  }) {
    final List<WmlSection> sections = <WmlSection>[];
    for (final WmlSection s in source.sections) {
      final List<WmlBlock> blocks = evaluate == null
          ? s.blocks
          : <WmlBlock>[for (final WmlBlock b in s.blocks) WmlClone.block(b)];
      if (evaluate != null) {
        for (final WmlParagraph p in WordTree.paragraphs(blocks)) {
          final List<RegExpMatch> found = _placeholder
              .allMatches(p.text)
              .toList();
          for (final RegExpMatch m in found.reversed) {
            WmlRunEdit.replaceRange(p, m.start, m.end, evaluate(m[0]!));
          }
        }
      }
      sections.add(
        WmlSection(
          blocks: blocks,
          pageSize: WmlPageSize(width: width, height: _pageHeight),
          margins: const WmlPageMargins(
            left: 0,
            right: 0,
            top: 0,
            bottom: 0,
            header: 0,
            footer: 0,
          ),
          breakKind: WmlSectionBreakKind.continuous,
        ),
      );
    }
    return WmlDocument(
      sections: sections,
      footnotes: source.footnotes,
      endnotes: source.endnotes,
      citations: source.citations,
      indexMarks: source.indexMarks,
      styles: source.styles,
      properties: source.properties,
      proofingLanguage: source.proofingLanguage,
      autoHyphenation: source.autoHyphenation,
      defaultTabStop: source.defaultTabStop,
      fieldNumberSeparators: source.fieldNumberSeparators,
      sourceNoSpaceRaiseLower: source.sourceNoSpaceRaiseLower,
      sourceSplitPageBreakAndParagraphMark:
          source.sourceSplitPageBreakAndParagraphMark,
      sourceFootnoteSeparatorsPresent: source.sourceFootnoteSeparatorsPresent,
      footnoteSeparator: source.footnoteSeparator,
    );
  }

  static WordLayoutEngine _engine(ReportTextShaper shaper) => WordLayoutEngine(
    font: null,
    fonts: shaper.fonts.isEmpty ? null : _fontSet(shaper.fonts),
    measure: (int cp, double size, WmlRunProps props) => shaper.advance(
      cp,
      ReportFontSpec(
        family: '',
        size: size,
        bold: props.bold,
        italic: props.italic,
      ),
    ),
    fitsNarrowPages: true,
  );

  /// Families that Word documents ask for and that the free fonts with the
  /// same widths, or at least the same kind of letter, stand in for.
  static const Map<String, List<String>> _aliases = <String, List<String>>{
    'liberation sans': <String>['Arial', 'Helvetica', 'Calibri', 'Aptos'],
    'liberation serif': <String>[
      'Times New Roman', 'Times', 'Cambria', 'Georgia', 'Garamond', //
      'Book Antiqua', 'Palatino Linotype', 'Bookman Old Style',
    ],
    'liberation mono': <String>[
      'Courier New', 'Courier', 'Consolas', 'Lucida Console', //
    ],
  };

  static OfficeFontSet _fontSet(ReportFontRegistry fonts) => OfficeFontSet(
    faces: <OfficeFontFace>[
      for (final ReportFontFamily f in fonts.families)
        for (final (SfntFont? font, int weight, bool italic)
            in <(SfntFont?, int, bool)>[
              (f.regular, 400, false),
              (f.bold, 700, false),
              (f.italic, 400, true),
              (f.boldItalic, 700, true),
            ])
          if (font != null)
            OfficeFontFace(
              font: font,
              family: f.name,
              weight: weight,
              italic: italic,
              aliases: _aliases[f.name.toLowerCase()] ?? const <String>[],
            ),
    ],
    defaultFamily: fonts.family(null)?.name,
  );
}

class _Cached {
  _Cached(this.width, this.families, this.laid);

  final double width;
  final List<ReportFontFamily> families;
  final LaidOutDocument laid;
}

/// Turns laid-out pages into primitives stacked one below the other.
class _Converter {
  _Converter(this.shaper, this.width, this.id, this.band)
    : fonts = shaper.fonts.isEmpty
          ? null
          : ReportWordContent._fontSet(shaper.fonts);

  final ReportTextShaper shaper;
  final OfficeFontSet? fonts;
  final double width;
  final String id;
  final ReportBandKind? band;

  final List<ReportPrimitive> _out = <ReportPrimitive>[];
  final List<ReportFlowItem> _flow = <ReportFlowItem>[];
  final Set<String> _warnings = <String>{};
  double _height = 0;

  ReportWordContent get result => ReportWordContent._(
    _out,
    _flow,
    _height,
    List<String>.unmodifiable(_warnings),
  );

  void document(LaidOutDocument laid) {
    var top = 0.0;
    for (final LaidOutPage page in laid.pages) {
      final double bottom = page.lines.fold(
        0,
        (double b, LaidOutLine l) => math.max(b, l.y + l.height),
      );
      // Anchored to the bottom of a page that does not exist here.
      final double limit = bottom + 2000;
      final List<LaidOutBox> body = <LaidOutBox>[];
      final List<LaidOutBox> notes = <LaidOutBox>[];
      for (final LaidOutBox f in page.frames) {
        if (f.isNoteContent || f.kind == LaidOutBoxKind.footnote) {
          notes.add(f);
        } else if (f.y > limit) {
          _warnings.add('an object placed at the bottom of its page');
        } else {
          body.add(f);
        }
      }
      var end = bottom;
      for (final LaidOutBox f in body) {
        if (f.kind != LaidOutBoxKind.tocEntry) {
          end = math.max(end, f.y + f.height);
        }
      }
      for (final LaidOutBox f in body) {
        _frame(f, top);
      }
      for (final LaidOutLine l in page.lines) {
        _line(l, top);
      }
      _tables(body, page.lines, top);
      _paragraphs(body, page.lines, top);
      top += end;
      if (page.notes.isNotEmpty) {
        var first = page.notes.map((LaidOutLine l) => l.y).reduce(math.min);
        for (final LaidOutBox f in notes) {
          first = math.min(first, f.y);
        }
        final double shift = top + 6 - first;
        for (final LaidOutBox f in notes) {
          _frame(f, shift);
        }
        for (final LaidOutLine l in page.notes) {
          _line(l, shift);
          top = math.max(top, l.y + l.height + shift);
        }
        _paragraphs(const <LaidOutBox>[], page.notes, shift);
      }
    }
    _height = top;
  }

  static ReportColor _color(String? hex) =>
      ReportColor.tryParse(
        hex == null || hex.startsWith('#') ? hex : '#$hex',
      ) ??
      ReportColor.black;

  // ------------------------------------------------------------------ boxes

  void _frame(LaidOutBox f, double dy) {
    if (f.kind == LaidOutBoxKind.tocEntry) {
      return;
    }
    final ReportRect rect = ReportRect(f.x, f.y + dy, f.width, f.height);
    final String? fill = f.fillColor;
    if (fill != null && fill.isNotEmpty) {
      _rect(rect, fill: _color(fill));
    }
    if (f.kind == LaidOutBoxKind.tableCell) {
      for (final s in f.tableBorderSegments()) {
        _rule(s.x1, s.y1 + dy, s.x2, s.y2 + dy, _color(s.color), s.weight);
      }
    } else if (f.strokeColor.isNotEmpty && f.strokeColor != '00000000') {
      _rect(rect, stroke: _color(f.strokeColor));
    }
    final LaidOutOmml? omml = f.omml;
    if (omml != null) {
      _equation(omml, f.x, f.y + dy);
      return;
    }
    final OfficeVisual? visual = f.visual;
    if (visual == null) {
      return;
    }
    if (visual.isPicture) {
      _picture(visual, rect);
    } else {
      _warnings.add(
        visual.kind.name.startsWith('chart') ? 'a chart' : 'a SmartArt drawing',
      );
    }
  }

  void _picture(OfficeVisual visual, ReportRect rect) {
    final Uint8List? source = visual.imageBytes;
    if (source == null) {
      return;
    }
    final Uint8List? bytes = ImageFit.readSize(source) != null
        ? source
        : OfficeMedia.asPng(source);
    if (bytes == null || rect.width <= 0 || rect.height <= 0) {
      _warnings.add('a picture that is not PNG or JPEG');
      return;
    }
    final PictureAdjust p = visual.picture;
    if (p.rotationDeg.abs() > 0.05 || p.flipH || p.flipV) {
      _warnings.add('the rotation of a picture');
    }
    final double w = 1 - p.cropLeft - p.cropRight;
    final double h = 1 - p.cropTop - p.cropBottom;
    final bool cropped = w > 0.01 && h > 0.01 && (w != 1 || h != 1);
    final double fullW = cropped ? rect.width / w : rect.width;
    final double fullH = cropped ? rect.height / h : rect.height;
    _out.add(
      ReportImagePrimitive(
        bounds: rect,
        elementId: id,
        band: band,
        bytes: bytes,
        whole: true,
        imageRect: cropped
            ? ReportRect(
                rect.left - fullW * p.cropLeft,
                rect.top - fullH * p.cropTop,
                fullW,
                fullH,
              )
            : rect,
      ),
    );
    _flow.add(ReportFlowImage(elementId: id, rect: rect, bytes: bytes));
  }

  void _rect(ReportRect rect, {ReportColor? fill, ReportColor? stroke}) {
    _out.add(
      ReportRectPrimitive(
        bounds: rect,
        elementId: id,
        band: band,
        fill: fill,
        stroke: stroke,
        strokeWidth: stroke == null ? 0 : 0.5,
      ),
    );
  }

  void _rule(
    double x1,
    double y1,
    double x2,
    double y2,
    ReportColor color,
    double weight, {
    ReportLineStyle style = ReportLineStyle.solid,
  }) {
    _out.add(
      ReportLinePrimitive(
        bounds: ReportRect(
          math.min(x1, x2),
          math.min(y1, y2),
          (x2 - x1).abs(),
          (y2 - y1).abs(),
        ),
        elementId: id,
        band: band,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        color: color,
        width: weight,
        lineStyle: style,
      ),
    );
  }

  static const ReportColor _mathColor = ReportColor.black;

  void _equation(LaidOutOmml omml, double left, double top) {
    for (final LaidOutOmmlItem i in omml.items) {
      final double x = left + i.x;
      final double y = top + i.y;
      switch (i) {
        case LaidOutOmmlText():
          _label(
            i.text,
            x,
            y,
            i.fontSize * 0.85,
            ReportFontSpec(
              family: '',
              size: i.fontSize,
              bold: i.bold,
              italic: i.italic,
            ),
            _mathColor,
          );
        case LaidOutOmmlRule():
          _rule(x, y, x + i.width, y, _mathColor, i.height);
        case LaidOutOmmlStroke():
          _out.add(
            ReportPathPrimitive.through(
              Float64List.fromList(_stroke(i, x, y)),
              elementId: id,
              band: band,
              stroke: _mathColor,
              strokeWidth: 0.8,
            ),
          );
        case LaidOutOmmlSlot():
          break;
      }
    }
  }

  static List<double> _stroke(LaidOutOmmlStroke s, double x, double y) {
    final double w = s.width;
    final double h = s.height;
    if (s.kind == OmmlStrokeKind.radical) {
      return <double>[
        x, y + h * 0.55, x + w * 0.12, y + h, x + w * 0.22, y, x + w, y, //
      ];
    }
    final bool left =
        s.kind == OmmlStrokeKind.parenLeft ||
        s.kind == OmmlStrokeKind.braceLeft;
    return <double>[
      for (int i = 0; i <= 12; i++) ...<double>[
        x +
            (left
                ? w * (1 - math.sin(math.pi * i / 12))
                : w * math.sin(math.pi * i / 12)),
        y + h * i / 12,
      ],
    ];
  }

  // ------------------------------------------------------------------ text

  /// The registered family that draws [cp] when a document asks for [family];
  /// the one that measured it.
  OfficeFontFace? _face(String? family, int cp, bool bold, bool italic) => fonts
      ?.resolve(cp, family: family, weight: bold ? 700 : 400, italic: italic);

  /// [text] with its baseline [ascent] below [top], outside the paragraphs.
  void _label(
    String text,
    double x,
    double top,
    double ascent,
    ReportFontSpec font,
    ReportColor color,
  ) {
    final ReportShapedText shaped = shaper.shape(
      text,
      font,
      maxWidth: 10000,
      rtl: false,
      wrap: false,
    );
    if (shaped.lines.isEmpty) {
      return;
    }
    final double w = shaped.maxLineWidth;
    final ReportRect box = ReportRect(x, top, w, font.size * 1.2);
    _out.add(
      ReportTextPrimitive(
        bounds: box,
        elementId: id,
        band: band,
        text: text,
        shaped: ReportShapedText(
          lines: <ReportTextLine>[shaped.lines.first],
          lineHeight: box.height,
          ascent: ascent,
        ),
        contentRect: box,
        font: font,
        color: color,
        align: ReportTextAlign.left,
        verticalAlign: ReportVerticalAlign.top,
        rtl: false,
        whole: true,
      ),
    );
  }

  void _line(LaidOutLine line, double dy) {
    final double top = line.y + dy;
    final List<LaidOutGlyph> glyphs = line.glyphs;
    final String? label = line.listLabel?.trim();
    if (label != null && label.isNotEmpty && line.isParagraphStart) {
      final LaidOutGlyph? g = glyphs.isEmpty ? null : glyphs.first;
      final double size = g?.fontSize ?? 10;
      _label(
        label,
        line.listMarkerX != 0 ? line.listMarkerX : line.x - 14,
        top,
        g == null ? line.height * 0.78 : g.y - line.y,
        ReportFontSpec(
          family:
              _face(g?.fontFamily, label.runes.first, false, false)?.family ??
              '',
          size: size,
        ),
        _color(g?.color),
      );
    }
    final String? overlay = line.overlayText;
    if (overlay != null && overlay.isNotEmpty) {
      // The page number of a contents entry is that of another pagination.
      if (glyphs.isEmpty) {
        _label(
          overlay,
          line.x,
          top,
          line.overlayBaseline ?? 11,
          ReportFontSpec(
            family: '',
            size: line.overlaySize,
            bold: line.overlayBold,
          ),
          _color(line.overlayColor),
        );
      }
    }
    for (final LaidOutGlyph g in glyphs) {
      final String? mark = g.highlight;
      if (mark != null && mark.isNotEmpty) {
        _rect(ReportRect(g.x, top, g.advance, line.height), fill: _color(mark));
      }
    }
    var from = 0;
    while (from < glyphs.length) {
      var to = from + 1;
      while (to < glyphs.length && _sameStyle(glyphs[from], glyphs[to])) {
        to++;
      }
      _segment(
        line,
        glyphs.sublist(from, to),
        dy,
        next: to < glyphs.length ? glyphs[to] : null,
      );
      from = to;
    }
  }

  bool _sameStyle(LaidOutGlyph a, LaidOutGlyph b) {
    if (a.color != b.color ||
        a.fontSize != b.fontSize ||
        a.bold != b.bold ||
        a.italic != b.italic ||
        a.underline != b.underline ||
        a.strike != b.strike ||
        a.hyperlink?.url != b.hyperlink?.url ||
        // A mark over a letter stands higher than the letter.
        (a.y != b.y && b.advance != 0)) {
      return false;
    }
    return a.fontFamily == b.fontFamily &&
        _face(a.fontFamily, _codePoint(a), a.bold, a.italic)?.family ==
            _face(b.fontFamily, _codePoint(b), b.bold, b.italic)?.family;
  }

  /// Tabs, breaks and the place of a picture are gaps, not letters.
  static int _codePoint(LaidOutGlyph g) {
    final int cp = g.glyph.codePoint;
    return cp < 0x20 || cp == 0xFFFC ? 0x20 : cp;
  }

  void _segment(
    LaidOutLine line,
    List<LaidOutGlyph> glyphs,
    double dy, {
    LaidOutGlyph? next,
  }) {
    final LaidOutGlyph first = glyphs.first;
    final double left = first.x;
    final double top = line.y + dy;
    double endOf(LaidOutGlyph g) => g.x + g.advance;
    final double right = glyphs.map(endOf).reduce(math.max);
    final ReportColor color = _color(first.color);
    final double baseline = first.y + dy;
    final String family =
        _face(
          first.fontFamily,
          _codePoint(first),
          first.bold,
          first.italic,
        )?.family ??
        '';
    final ReportFontSpec font = ReportFontSpec(
      family: family,
      size: first.fontSize,
      bold: first.bold,
      italic: first.italic,
    );
    final List<ShapedGlyph> shaped = <ShapedGlyph>[];
    for (int i = 0; i < glyphs.length; i++) {
      final LaidOutGlyph g = glyphs[i];
      final int cp = _codePoint(g);
      final double end = i + 1 < glyphs.length ? glyphs[i + 1].x : endOf(g);
      final OfficeFontFace? face = _face(g.fontFamily, cp, g.bold, g.italic);
      shaped.add(
        ShapedGlyph(
          codePoint: cp,
          // Only valid in the face that is going to draw it.
          glyphId:
              face != null &&
                  cp == g.glyph.codePoint &&
                  identical(
                    face.font,
                    shaper.fonts.faceFor(
                      family,
                      cp,
                      bold: g.bold,
                      italic: g.italic,
                    ),
                  )
              ? g.glyph.glyphId
              : 0,
          advance: end - g.x,
          logicalIndex: g.glyph.logicalIndex,
          level: g.glyph.level,
          isSpace: cp == 0x20 || cp == 0xA0,
          paintDy: first.y - g.y,
        ),
      );
    }
    if (shaped.any((ShapedGlyph g) => !g.isSpace)) {
      final List<ShapedGlyph> logical = List<ShapedGlyph>.of(shaped)
        ..sort(
          (ShapedGlyph a, ShapedGlyph b) =>
              a.logicalIndex.compareTo(b.logicalIndex),
        );
      final String text = String.fromCharCodes(
        logical.map((ShapedGlyph g) => g.codePoint),
      );
      final ReportRect box = ReportRect(left, top, right - left, line.height);
      _out.add(
        ReportTextPrimitive(
          bounds: box,
          elementId: id,
          band: band,
          text: text,
          shaped: ReportShapedText(
            lines: <ReportTextLine>[
              ReportTextLine(
                text: text,
                width: box.width,
                broken: BrokenLine(
                  glyphs: shaped,
                  width: box.width,
                  logicalStart: 0,
                  logicalEnd: text.length,
                  justificationRatio: 0,
                ),
              ),
            ],
            lineHeight: line.height,
            ascent: baseline - top,
          ),
          contentRect: box,
          font: font,
          color: color,
          align: ReportTextAlign.left,
          verticalAlign: ReportVerticalAlign.top,
          rtl: false,
          link: first.hyperlink?.url,
          whole: true,
        ),
      );
    }
    // Across the whole gap to the next piece, so that it does not break.
    final double end =
        next != null && next.underline == first.underline && next.x > left
        ? next.x
        : right;
    final double size = first.fontSize;
    if (first.strike) {
      final double y = baseline - size * 0.3;
      _rule(left, y, right, y, color, size * 0.05);
    }
    final WmlUnderline u = first.underline;
    if (u == WmlUnderline.none) {
      return;
    }
    final double weight = size * (u.isHeavy ? 0.1 : 0.05);
    final double y = baseline + size * 0.12;
    if (u == WmlUnderline.double || u == WmlUnderline.wavyDouble) {
      _rule(left, y, end, y, color, weight);
      _rule(left, y + weight * 2.5, end, y + weight * 2.5, color, weight);
      return;
    }
    if (u == WmlUnderline.words) {
      for (int i = 0; i < glyphs.length; i++) {
        if (!shaped[i].isSpace) {
          _rule(glyphs[i].x, y, endOf(glyphs[i]), y, color, weight);
        }
      }
      return;
    }
    _rule(
      left,
      y,
      end,
      y,
      color,
      weight,
      style: u.dashPattern.isEmpty
          ? ReportLineStyle.solid
          : u == WmlUnderline.dotted || u == WmlUnderline.dottedHeavy
          ? ReportLineStyle.dotted
          : ReportLineStyle.dashed,
    );
  }

  // ------------------------------------------------------------------ flow

  static String _plain(String s) =>
      s.replaceAll('\uFFFC', '').replaceAll('\u00AD', '');

  ReportFontSpec _spec(WmlRunProps r, String text) => ReportFontSpec(
    family: OfficeTypeface.familyForRun(
      r,
      text.trim().isEmpty ? 0x41 : text.trim().runes.first,
    ),
    size: r.fontSizeHalfPoints / 2,
    bold: r.bold,
    italic: r.italic,
  );

  void _paragraphs(
    List<LaidOutBox> frames,
    List<LaidOutLine> lines,
    double dy,
  ) {
    final Set<WmlParagraph> inTables = Set<WmlParagraph>.identity();
    for (final LaidOutBox f in frames) {
      final WmlTable? table = f.table;
      if (table != null) {
        inTables.addAll(WordTree.paragraphs(<WmlBlock>[table]));
      }
    }
    final Map<WmlParagraph, List<LaidOutLine>> own =
        Map<WmlParagraph, List<LaidOutLine>>.identity();
    for (final LaidOutLine l in lines) {
      final WmlParagraph? p = l.sourceParagraph;
      if (p != null && !inTables.contains(p)) {
        (own[p] ??= <LaidOutLine>[]).add(l);
      }
    }
    own.forEach((WmlParagraph p, List<LaidOutLine> of) {
      final String? label = of.first.listLabel?.trim();
      final List<ReportFlowSpan> spans = <ReportFlowSpan>[
        for (final WmlRun r in p.inlines.whereType<WmlRun>())
          if (_plain(r.text).isNotEmpty)
            ReportFlowSpan(
              text: _plain(r.text),
              font: _spec(r.properties, r.text),
              color: _color(r.properties.color),
              underline: r.properties.underline != WmlUnderline.none,
              link: r.hyperlink?.url,
            ),
      ];
      if (spans.every((ReportFlowSpan s) => s.text.trim().isEmpty)) {
        return;
      }
      if (label != null && label.isNotEmpty) {
        spans.insert(
          0,
          ReportFlowSpan(
            text: '$label ',
            font: spans.first.font,
            color: spans.first.color,
          ),
        );
      }
      final String text = spans.map((ReportFlowSpan s) => s.text).join();
      final double top = of.map((LaidOutLine l) => l.y).reduce(math.min);
      final double bottom = of
          .map((LaidOutLine l) => l.y + l.height)
          .reduce(math.max);
      _flow.add(
        ReportFlowText(
          elementId: id,
          rect: ReportRect(0, top + dy, width, bottom - top),
          text: text,
          value: ReportText(text),
          format: null,
          font: spans.first.font,
          color: spans.first.color,
          align: _align(p),
          rtl: p.properties.rightToLeft ?? false,
          underline: spans.first.underline,
          spans: spans,
        ),
      );
    });
  }

  static ReportTextAlign _align(WmlParagraph p) =>
      switch (p.properties.justification) {
        WmlJustification.right => ReportTextAlign.right,
        WmlJustification.center => ReportTextAlign.center,
        WmlJustification.justify ||
        WmlJustification.distributed => ReportTextAlign.justify,
        WmlJustification.left => ReportTextAlign.left,
      };

  void _tables(List<LaidOutBox> frames, List<LaidOutLine> lines, double dy) {
    final Map<WmlTable, List<LaidOutBox>> cells =
        Map<WmlTable, List<LaidOutBox>>.identity();
    final Set<WmlTable> nested = Set<WmlTable>.identity();
    for (final LaidOutBox f in frames) {
      final WmlTable? table = f.table;
      if (f.kind == LaidOutBoxKind.tableCell && table != null) {
        (cells[table] ??= <LaidOutBox>[]).add(f);
      }
    }
    for (final WmlTable t in cells.keys) {
      for (final WmlTableRow r in t.rows) {
        for (final WmlTableCell c in r.cells) {
          nested.addAll(WordTree.descendants(c.blocks).whereType<WmlTable>());
        }
      }
    }
    cells.forEach((WmlTable table, List<LaidOutBox> boxes) {
      if (nested.contains(table)) {
        // Its text is in the cell that holds it.
        return;
      }
      final double left = boxes.map((LaidOutBox b) => b.x).reduce(math.min);
      final double top = boxes.map((LaidOutBox b) => b.y).reduce(math.min);
      final double right = boxes
          .map((LaidOutBox b) => b.x + b.width)
          .reduce(math.max);
      final double bottom = boxes
          .map((LaidOutBox b) => b.y + b.height)
          .reduce(math.max);
      int span(WmlTableRow r) => r.cells.fold(
        0,
        (int n, WmlTableCell c) => n + math.max(1, c.gridSpan),
      );
      final int columns = table.rows.map(span).fold(1, math.max);
      final ReportRect rect = ReportRect(
        left,
        top + dy,
        right - left,
        bottom - top,
      );
      final ReportTableElement model = ReportTableElement(
        width: rect.width,
        height: rect.height,
        columns: <ReportTableColumn>[
          for (int i = 0; i < columns; i++) ReportTableColumn(),
        ],
      );
      _flow.add(
        ReportFlowTableBlock(
          elementId: id,
          rect: rect,
          rows: <ReportFlowTableRow>[
            for (final WmlTableRow r in table.rows)
              ReportFlowTableRow(
                band ?? ReportBandKind.detail,
                table: model,
                cells: _rowCells(r, columns),
                header: r.repeatHeader,
                footer: false,
                columnWidths: List<double>.filled(
                  columns,
                  rect.width / columns,
                ),
                height: rect.height / table.rows.length,
              ),
          ],
        ),
      );
    });
  }

  List<ReportFlowCell> _rowCells(WmlTableRow row, int columns) {
    final List<ReportFlowCell> out = <ReportFlowCell>[];
    for (final WmlTableCell c in row.cells) {
      final List<WmlParagraph> own = WordTree.paragraphs(c.blocks).toList();
      final String text = own
          .map((WmlParagraph p) => _plain(p.text))
          .join('\n')
          .trimRight();
      final WmlRun? run = own
          .expand((WmlParagraph p) => p.inlines.whereType<WmlRun>())
          .firstOrNull;
      final String? fill = c.fillColor;
      out.add(
        ReportFlowCell(
          text: text,
          value: ReportText(text),
          format: null,
          bold: run?.properties.bold ?? false,
          italic: run?.properties.italic ?? false,
          align: own.isEmpty ? ReportTextAlign.left : _align(own.first),
          color: _color(run?.properties.color),
          fontSize: (run?.properties.fontSizeHalfPoints ?? 20) / 2,
          background: fill == null || fill.isEmpty ? null : _color(fill),
        ),
      );
      for (int i = 1; i < c.gridSpan; i++) {
        out.add(_blank);
      }
    }
    while (out.length < columns) {
      out.add(_blank);
    }
    return out;
  }

  static const ReportFlowCell _blank = ReportFlowCell(
    text: '',
    value: ReportText(''),
    format: null,
    bold: false,
    italic: false,
    align: ReportTextAlign.left,
    color: ReportColor.black,
    fontSize: 10,
  );
}
