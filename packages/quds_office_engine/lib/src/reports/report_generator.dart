/// Band flow and pagination: template + data → [ReportDocumentLayout].
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../builders/image_fit.dart';
import '../pdf/widgets/pw_barcode.dart';
import '../pdf/widgets/pw_data_matrix.dart';
import '../pdf/widgets/pw_qr.dart';
import 'report_chart.dart';
import 'report_expression.dart';
import 'report_expression_engine.dart';
import 'report_fonts.dart';
import 'report_inheritance.dart';
import 'report_layout.dart';
import 'report_paragraph.dart';
import 'report_png.dart';
import 'report_script.dart';
import 'report_shape.dart';
import 'report_template.dart';
import 'report_units.dart';
import 'report_value.dart';
import 'report_word_content.dart';
import 'report_xml.dart';

/// Lays out a [ReportTemplate] against data.
///
/// Flow per page set: report header (page 1), page header, then for every
/// group: group header, detail rows (or the detail table), group footer;
/// finally the report summary. A free-form detail row (no table in the
/// band) honors [ReportBand.newPageBefore] and [ReportBand.newPageAfter],
/// so one record can occupy its own page. Page footers are reserved at the
/// bottom of each page and painted once the page content is known, so they can show
/// page totals. When any text references `System.TotalPages`, layout runs
/// again until the page count is stable.
class ReportGenerator {
  /// ReportGenerator API.
  ReportGenerator({
    required this.template,
    required this.engine,
    required this.shaper,
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    DateTime? now,
    this.userName = '',
    Map<String, ReportValue>? variableOverrides,
    this.strict = false,
    this.imageLoader,
  }) : images = images ?? <String, Uint8List>{},
       shapes = shapes ?? <String, Uint8List>{},
       documents = documents ?? <String, Uint8List>{},
       now = now ?? DateTime.now(),
       variableOverrides = variableOverrides ?? <String, ReportValue>{};

  /// template API.
  final ReportTemplate template;

  /// engine API.
  final QudsExpressionEngine engine;

  /// shaper API.
  final ReportTextShaper shaper;

  /// Named image resources (`source="logo"`).
  final Map<String, Uint8List> images;

  /// Embedded shape layers (`shape="districts"`), encoded shape bytes.
  final Map<String, Uint8List> shapes;

  /// Embedded Word documents (`src="terms"`).
  final Map<String, Uint8List> documents;

  /// `System.CurrentDate` / `CurrentTime`.
  final DateTime now;

  /// `System.UserName`.
  final String userName;

  /// Host values that replace template `<Variables>`.
  final Map<String, ReportValue> variableOverrides;

  /// Throw on expression errors instead of printing `#ERR`.
  final bool strict;

  /// See `QudsReportEngine.imageLoader`.
  final Uint8List? Function(String path)? imageLoader;

  /// What [imageLoader] gave, by path.
  final Map<String, Uint8List?> _loaded = <String, Uint8List?>{};

  Uint8List? _load(String path) => _loaded.putIfAbsent(path, () {
    try {
      return imageLoader?.call(path);
    } on Object {
      return null;
    }
  });

  /// Of a subreport: what the element that prints it sees. The report is
  /// then laid out as one strip without pages, as tall as it needs, with its
  /// page header at the top and its page footer at the end.
  ReportScope? _host;

  /// Of a subreport without a report script of its own: the scripts of the
  /// report that prints it, whose functions and variables it uses.
  ReportScriptRuntime? _hostScript;

  /// The subreports that this one is inside of, and itself.
  Set<String> _within = const <String>{};

  /// Of another design page of a report ([ReportTemplate.pages]): what
  /// printed before it.
  _Flow? _before;

  /// Name of the report that this design page is of.
  String? _reportName;

  /// Pages of the report before those of this design page.
  int _pagesBefore = 0;

  /// Whether everything goes on one page as tall as it needs.
  bool get _strip => _host != null || template.endless;

  /// Longest page of a PDF file without a scale of its own, points.
  static const double _longest = 14400;

  static const double _eps = 0.01;

  /// Generates the paginated layout for [data].
  ReportDocumentLayout generate(ReportRecord data) {
    final List<ReportTemplate> others = _otherPages();
    final bool paging =
        _usesPaging(template) || others.any(_usesPaging);
    List<int> totals = <int>[for (int i = 0; i <= others.length; i++) 1];
    List<_Flow> flows = _run(data, others, totals);
    if (paging) {
      for (int attempt = 0; attempt < 3; attempt++) {
        final List<int> counted = _totals(flows);
        if (_sameNumbers(counted, totals)) {
          break;
        }
        totals = counted;
        flows = _run(data, others, totals);
      }
    }
    if (template.pages.isEmpty) {
      return flows.single.g._layoutOf(flows.single);
    }
    final List<_Flow> printed = <_Flow>[
      for (final _Flow f in flows)
        if (f.pages.isNotEmpty) f,
    ];
    final List<ReportDocumentLayout> parts = <ReportDocumentLayout>[
      for (final _Flow f in printed) f.g._layoutOf(f),
    ];
    final List<String> warnings = <String>[
      for (final ReportDocumentLayout p in parts) ...p.warnings,
      for (final _Flow f in flows)
        if (f.pages.isEmpty) ...f.warnings,
      for (final String name in template.pages)
        if (_missingPages.contains(name))
          'Page "$name" is missing or has errors',
      if (parts.isEmpty) 'No page of the report prints',
    ];
    var number = 0;
    final List<ReportPageLayout> pages = <ReportPageLayout>[
      for (final ReportDocumentLayout part in parts)
        for (final ReportPageLayout p in part.pages)
          ReportPageLayout(
            pageNumber: ++number,
            width: part.pageWidth,
            height: part.pageHeight,
            primitives: p.primitives,
          ),
      // A file without pages cannot be opened.
      if (parts.isEmpty) ReportPageLayout(pageNumber: 1),
    ];
    return ReportDocumentLayout(
      template: flows.first.t,
      pageWidth: parts.firstOrNull?.pageWidth ?? template.pageWidth,
      pageHeight: parts.firstOrNull?.pageHeight ?? template.pageHeight,
      pages: pages,
      warnings: List<String>.unmodifiable(warnings),
      fonts: shaper.fonts,
      flow: List<ReportFlowEntry>.unmodifiable(<ReportFlowEntry>[
        for (final ReportDocumentLayout p in parts) ...p.flow,
      ]),
      parts: List<ReportDocumentLayout>.unmodifiable(parts),
    );
  }

  final Set<String> _missingPages = <String>{};

  /// The templates of [ReportTemplate.pages] that can be read.
  List<ReportTemplate> _otherPages() {
    final List<ReportTemplate> out = <ReportTemplate>[];
    for (final String name in template.pages) {
      final ReportTemplate? page = template.pageTemplate(name);
      if (page == null) {
        _missingPages.add(name);
      } else {
        out.add(page);
      }
    }
    return out;
  }

  static bool _sameNumbers(List<int> a, List<int> b) {
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  /// `System.TotalPages` for each of [flows]: the pages of those that are
  /// numbered together.
  static List<int> _totals(List<_Flow> flows) {
    final List<int> out = List<int>.filled(flows.length, 1);
    var start = 0;
    var count = 0;
    void close(int end) {
      out.fillRange(start, end, math.max(1, count));
      start = end;
      count = 0;
    }

    for (int i = 0; i < flows.length; i++) {
      if (flows[i].pages.isNotEmpty && flows[i].g.template.resetPageNumbers) {
        close(i);
      }
      count += flows[i].pages.length;
    }
    close(flows.length);
    return out;
  }

  /// One layout pass over this design page and the [others].
  List<_Flow> _run(
    ReportRecord data,
    List<ReportTemplate> others,
    List<int> totals,
  ) {
    final _Flow first = _Flow(this, data, totals.first)..run();
    final List<_Flow> out = <_Flow>[first];
    var number = first.pages.length;
    for (int i = 0; i < others.length; i++) {
      final ReportTemplate page = others[i];
      final _Flow before = out.last;
      final ReportGenerator g =
          ReportGenerator(
              template: page,
              engine: engine,
              shaper: shaper,
              images: images,
              shapes: shapes,
              documents: documents,
              now: now,
              userName: userName,
              variableOverrides: <String, ReportValue>{
                for (final ReportVariable v in template.variables)
                  if (!page.variables.any(
                    (ReportVariable own) => own.name == v.name,
                  ))
                    v.name: before._evaluate('Variables.${v.name}', before.base),
                ...variableOverrides,
              },
              strict: strict,
              imageLoader: _load,
            )
            .._before = before
            .._reportName = template.name
            .._within = <String>{page.name}
            .._pagesBefore = page.resetPageNumbers ? 0 : number;
      final _Flow flow = _Flow(g, data, totals[i + 1])..run();
      if (flow.pages.isNotEmpty) {
        number = g._pagesBefore + flow.pages.length;
      }
      out.add(flow);
    }
    return out;
  }

  ReportDocumentLayout _layoutOf(_Flow flow) {
    final double height = template.endless
        ? flow._cursor + template.margins.bottom
        : template.pageHeight;
    if (template.endless && height > _longest) {
      flow.warnings.add(
        'The page is longer than 5 m: many PDF readers cannot show all of it',
      );
    }
    return ReportDocumentLayout(
      template: flow.t,
      pageWidth: template.pageWidth,
      pageHeight: height,
      pages: flow.pages,
      warnings: List<String>.unmodifiable(flow.warnings),
      fonts: shaper.fonts,
      flow: List<ReportFlowEntry>.unmodifiable(flow.entries),
      printed: flow._keeps ? flow.printed : null,
      firstPageNumber: _pagesBefore + 1,
    );
  }

  /// Root scope: data, evaluated `<Variables>` (host overrides win), and
  /// `System.*` for page 1 of [totalPages].
  ReportScope baseScope(
    ReportRecord data, {
    int totalPages = 1,
    List<String>? warnings,
    ReportNames? names,
  }) {
    final ReportSystemInfo system = ReportSystemInfo(
      now: now,
      totalPages: totalPages,
      userName: userName,
      reportName: _reportName ?? template.name,
    );
    final Map<String, ReportValue> vars = <String, ReportValue>{};
    final List<ReportValue>? detailRows = template.variables.isEmpty
        ? null
        : _variableRows(
            ReportScope(
              names: names,
              data: data,
              variables: ReportRecord.empty,
              system: system,
            ),
          );
    for (final ReportVariable v in template.variables) {
      final ReportValue? host = variableOverrides[v.name];
      if (host != null) {
        vars[v.name] = host;
        continue;
      }
      final ReportValue? literal = v.literal(now: now);
      if (literal != null) {
        vars[v.name] = literal;
        continue;
      }
      final String? invalid =
          v.type == ReportVariableType.text ||
              v.type == ReportVariableType.expression
          ? null
          : v.error;
      if (invalid != null) {
        if (strict) {
          throw ReportExpressionException('Variable ${v.name}: $invalid');
        }
        warnings?.add('Variable ${v.name}: $invalid');
        vars[v.name] = ReportNull.instance;
        continue;
      }
      final ReportScope partial = ReportScope(
        names: names,
        data: data,
        variables: nestVariables(vars),
        system: system,
        aggregateRows: detailRows,
      );
      try {
        vars[v.name] = v.type == ReportVariableType.expression
            ? engine.evaluateSource(v.value.trim(), partial)
            : engine.valueOf(ReportTemplateText.parse(v.value), partial);
      } on ReportExpressionException catch (e) {
        if (strict) {
          rethrow;
        }
        warnings?.add('Variable ${v.name}: $e');
        vars[v.name] = const ReportText('#ERR');
      }
    }
    for (final MapEntry<String, ReportValue> e in variableOverrides.entries) {
      vars.putIfAbsent(e.key, () => e.value);
    }
    return ReportScope(
      names: names,
      data: data,
      variables: nestVariables(vars),
      system: system,
    );
  }

  /// `Variables.*` record for [flat] values keyed by variable name: dotted
  /// names (`stats.sum`) become nested records, so expressions read them as
  /// `Variables.stats.sum`. When a name is both a value and a folder, the
  /// first one wins.
  static ReportRecord nestVariables(Map<String, ReportValue> flat) {
    final Map<String, ReportValue> root = <String, ReportValue>{};
    final Map<ReportRecord, Map<String, ReportValue>> folders =
        Map<ReportRecord, Map<String, ReportValue>>.identity();
    for (final MapEntry<String, ReportValue> e in flat.entries) {
      final List<String> parts = e.key.split('.');
      Map<String, ReportValue>? at = root;
      for (int i = 0; i < parts.length - 1 && at != null; i++) {
        final ReportValue? next = at[parts[i]];
        if (next == null) {
          final Map<String, ReportValue> fields = <String, ReportValue>{};
          final ReportRecord folder = ReportRecord(fields);
          folders[folder] = fields;
          at[parts[i]] = folder;
          at = fields;
        } else {
          at = next is ReportRecord ? folders[next] : null;
        }
      }
      if (at != null) {
        at.putIfAbsent(parts.last, () => e.value);
      }
    }
    return ReportRecord(root);
  }

  /// Rows a variable's `SUM(item.x)` aggregates over: the detail band's data
  /// set before its filter and sort, which may themselves read variables.
  List<ReportValue>? _variableRows(ReportScope scope) {
    final String? path = template.detail?.dataSet?.trim();
    if (path == null || path.isEmpty) {
      return null;
    }
    final ReportValue v;
    try {
      v = engine.evaluateSource(path, scope);
    } on ReportExpressionException {
      return null;
    }
    return switch (v) {
      ReportList(:final List<ReportValue> items) => items,
      ReportNull() => null,
      _ => <ReportValue>[v],
    };
  }

  bool _documentUsesPaging(String source) {
    final Uint8List? docx = documents[source.trim()];
    if (docx == null) {
      return false;
    }
    try {
      return ReportWordContent.placeholders(docx).any((String s) {
        try {
          return ReportTemplateText.parse(s).usesPaging;
        } on ReportExpressionException {
          return false;
        }
      });
    } on ReportWordException {
      return false;
    }
  }

  static final RegExp _pagingNames = RegExp(
    r'\bSystem\s*\.\s*(?:PageNumber|TotalPages|PageCount)\b',
    caseSensitive: false,
  );

  bool _usesPaging(ReportTemplate template) {
    bool uses(String? s) {
      if (s == null || !s.contains('{{')) {
        return false;
      }
      try {
        return ReportTemplateText.parse(s).usesPaging;
      } on ReportExpressionException {
        return false;
      }
    }

    final ReportWatermark? mark = template.watermark;
    if (mark != null &&
        (uses(mark.text) || uses('{{${mark.visibleWhen ?? ''}}}'))) {
      return true;
    }
    for (final (String path, String source) in <(String, String)>[
      ...ReportScriptRuntime.of(template),
      // `base()` runs those of the base reports.
      for (ReportBase? b = template.base; b != null; b = b.base)
        ...ReportScriptRuntime.of(b.template),
    ]) {
      try {
        if (ReportScriptCode.parse(
          source,
          allowFunctions: path == 'Script',
        ).usesPaging) {
          return true;
        }
      } on ReportScriptException {
        // Running it reports the problem.
      }
    }
    for (final ReportBand b in template.bands) {
      for (final ReportElement e in b.elements) {
        final bool hit = switch (e) {
          ReportTextElement(:final String text) => uses(text),
          ReportBarcodeElement(:final String data) => uses(data),
          ReportImageElement(:final String source) => uses(source),
          // Those written inside a document are found by printing it.
          ReportWordElement(:final String source) =>
            uses(source) || _documentUsesPaging(source),
          ReportTableElement(
            :final List<ReportTableColumn> columns,
            :final List<ReportTableCell> cells,
            :final List<ReportTableCell> footerCells,
          ) =>
            columns.any((ReportTableColumn c) => uses(c.header)) ||
                cells.any((ReportTableCell c) => uses(c.template)) ||
                footerCells.any((ReportTableCell c) => uses(c.template)),
          ReportShapeElement() => false,
          ReportChartElement(
            :final String title,
            :final List<ReportChartSeries> series,
            :final List<ReportChartPoint> points,
          ) =>
            uses(title) ||
                series.any((ReportChartSeries s) => uses(s.name)) ||
                points.any((ReportChartPoint p) => uses(p.label)),
          ReportCrosstabElement() => false,
          ReportSubreportElement(:final String templateName) =>
            _pagingNames.hasMatch(
              template.subreports[templateName.trim()] ?? '',
            ),
        };
        if (hit) {
          return true;
        }
      }
    }
    return false;
  }
}

/// Positioned primitives relative to a band top, plus the band height.
class _Box {
  _Box(
    this.primitives,
    this.height, {
    this.flow = const <ReportFlowItem>[],
    this.entry,
    this.breaks = const <double>[],
    this.whole = false,
    this.resize,
  });

  /// The same element with another height, for `stretch`. Nothing is
  /// evaluated again.
  final _Box Function(double height)? resize;

  /// Moves to the next page before it is cut at one of [breaks].
  final bool whole;

  /// Where the box is best cut when it does not fit on a page, from top to
  /// bottom: between the bands of a subreport.
  final List<double> breaks;

  final List<ReportPrimitive> primitives;
  final double height;

  /// Logical items (relative to the box top).
  final List<ReportFlowItem> flow;

  /// Flow entry recorded when the box is placed.
  final ReportFlowEntry? entry;

  bool get isEmpty => primitives.isEmpty;
}

/// Stands for a band that does not print but whose child bands do.
class _HiddenBand extends ReportBand {
  _HiddenBand(ReportBand design)
    : super(
        kind: design.kind,
        section: design.section,
        printAtBottom: design.printAtBottom,
      );
}

/// The columns of the data that print on one page across. See
/// [ReportBand.crossDataSet].
class _Cross {
  const _Cross(
    this.band,
    this.columns, {
    required this.back,
    required this.first,
    required this.last,
  });

  /// The detail band that has the columns.
  final ReportBand band;

  final List<ReportColumnInfo> columns;

  /// How much the zone starts before its place in the design.
  final double back;
  final bool first;
  final bool last;
}

/// Sort key: expression plus direction.
class _SortKey {
  const _SortKey(this.expression, {required this.descending});

  final ReportExpression expression;
  final bool descending;
}

/// Group of detail rows.
class _Group {
  _Group(this.key, this.rows);

  final ReportValue key;
  final List<ReportValue> rows;
}

/// One layout pass with a fixed `System.TotalPages` guess.
/// One time that a detail band prints, and the row that it adds to the totals.
typedef _Printing = ({ReportScope scope, ReportValue? row});

class _Flow {
  _Flow(this.g, this.data, this.totalPages);

  final ReportGenerator g;
  final ReportRecord data;
  final int totalPages;

  final List<ReportPageLayout> pages = <ReportPageLayout>[];
  final List<List<ReportValue>> pageRows = <List<ReportValue>>[];
  final List<String> warnings = <String>[];
  final List<ReportFlowEntry> entries = <ReportFlowEntry>[];

  /// Elements whose primitives move to the next page as one unit.
  final Set<String> _atomic = <String>{};

  late ReportScope base;
  double _cursor = 0;
  double _limit = 0;
  double _freshCursor = 0;

  /// Group headers that repeat on each page, those of the outer lists first.
  final List<(ReportBand, ReportScope)> _repeating =
      <(ReportBand, ReportScope)>[];

  /// Of a subreport: where its bands end.
  final List<double> breaks = <double>[];
  ReportTableElement? _activeTable;
  ReportScope? _activeTableScope;
  ReportBand? _activeDetail;

  /// The template; with scripts, a copy that they can change.
  late final ReportTemplate t =
      ReportScriptRuntime.usedBy(g.template) ||
          g._before?.script != null ||
          g._hostScript != null
      ? g.template.copy()
      : g.template;

  /// Null when the report has no scripts.
  late final ReportScriptRuntime? script = identical(t, g.template)
      ? null
      : ReportScriptRuntime(
          template: t,
          engine: g.engine,
          warnings: warnings,
          strict: g.strict,
          report: g._before?.script ?? g._hostScript,
        );

  /// Columns of the data that are printing, or null.
  _Cross? _cross;

  /// Whether each band has the columns of [_cross].
  final Map<ReportBand, ReportBand?> _crossOf = <ReportBand, ReportBand?>{};

  /// The column of each element that prints once for each of them.
  final Expando<ReportColumnInfo> _columnOf = Expando<ReportColumnInfo>();

  static const int _maxCross = 1000;

  bool get _keeps => script != null || g._before != null;

  /// See [ReportDocumentLayout.printed].
  final Map<ReportBandKind, ReportBand> printed =
      <ReportBandKind, ReportBand>{};

  /// What the variables held at the end of each page, for its footer.
  final List<ReportScriptState> _pageStates = <ReportScriptState>[];

  /// Text of each element with [ReportTextElement.hideRepeated] in the row
  /// above, on this page.
  final Map<String, String> _above = <String, String>{};

  bool get _fresh => (_cursor - _freshCursor).abs() < ReportGenerator._eps;

  double get _remaining => _limit - _cursor;

  // ---------------------------------------------------------------- flow

  void run() {
    script
      ?..load()
      ..columns = _columnOf;
    base = _baseScope();
    script?.start(base);
    if (g._host == null && !_visible(t.visibleWhen, base)) {
      return;
    }
    final ReportBand? detail = t.detail;
    final String? dataset = detail?.dataSet;
    final List<ReportValue> allRows = detail == null
        ? const <ReportValue>[]
        : _prepareRows(detail, base);
    final ReportScope reportScope = base.copyWith(
      aggregateRows: allRows,
      datasetPath: dataset,
      overrideDataset: dataset != null,
    );

    _newPage(firstPage: true);
    final ReportBand? reportHeader = t.band(ReportBandKind.reportHeader);
    final ReportBand? headerBand = _prepare(reportHeader, reportScope);
    if (headerBand != null) {
      _place(_renderBand(headerBand, _pageScope(reportScope)));
      _printed(headerBand, reportScope);
      if (headerBand.newPageAfter) {
        _newPage();
      }
    }
    _placePageHeader(reportScope, afterReportHeader: true);

    final List<ReportSection> sections = t.sections;
    if (sections.isEmpty && detail != null) {
      _runCross(detail, base, base, () => _runGroups(detail, allRows, base));
    } else {
      _sections = <int, ReportSection>{
        for (final ReportSection s in sections) s.index: s,
      };
      _children = <int?, List<int>>{
        for (final int? i in <int?>[null, ..._sections.keys])
          i: t.childSections(i),
      };
      _runSections(null, base);
    }

    final ReportBand? last = t.band(ReportBandKind.reportSummary);
    final ReportBand? summary = _prepareStarting(
      last,
      () => _prepare(last, reportScope),
    );
    if (summary != null) {
      _put(
        summary,
        _renderBand(summary, _pageScope(reportScope)),
        together: summary.keepTogether,
      );
      _printed(summary, reportScope);
    }
    _flushBottom();
    _finishFooters(dataset);
    _watermark();
  }

  /// Puts [ReportTemplate.watermark] behind what the pages have.
  void _watermark() {
    final ReportWatermark? w = t.watermark;
    if (w == null || w.text.trim().isEmpty || g._host != null) {
      return;
    }
    final double width = t.pageWidth;
    final double height = t.endless
        ? _cursor + t.margins.bottom
        : t.pageHeight;
    final double turn = w.angle == null
        ? math.atan2(height, width)
        : w.angle! * math.pi / 180;
    final double cos = math.cos(turn).abs();
    final double sin = math.sin(turn).abs();
    for (int i = 0; i < pages.length; i++) {
      final ReportScope scope = base.copyWith(
        system: base.system.copyWith(
          pageNumber: g._pagesBefore + i + 1,
          totalPages: totalPages,
        ),
      );
      if (!_visible(w.visibleWhen, scope)) {
        continue;
      }
      final String text = _text(w.text, scope, null).trim();
      if (text.isEmpty) {
        continue;
      }
      ReportFontSpec font(double size) =>
          ReportFontSpec(family: t.defaultFont, size: size, bold: w.bold);
      ReportShapedText shape(double size) => g.shaper.shape(
        text,
        font(size),
        maxWidth: double.infinity,
        rtl: t.isRtl,
        wrap: false,
      );
      double size = w.fontSize ?? 0;
      if (size <= 0) {
        // What fits, turned, in most of the page.
        final ReportShapedText s = shape(100);
        size =
            90 *
            math.min(
              width / (s.maxLineWidth * cos + s.height * sin),
              height / (s.maxLineWidth * sin + s.height * cos),
            );
        size = size.clamp(1, 400).toDouble();
      }
      final ReportShapedText shaped = shape(size);
      final double boxW = shaped.maxLineWidth + 1;
      final double boxH = shaped.height + 1;
      pages[i].primitives.insert(
        0,
        ReportTextPrimitive(
          bounds: ReportRect(0, 0, width, height),
          text: text,
          shaped: shaped,
          contentRect: ReportRect(
            (width - boxW) / 2,
            (height - boxH) / 2,
            boxW,
            boxH,
          ),
          font: font(size),
          color: t.resolveColor(w.color, const ReportColor(0xFFD0D0D0)),
          align: ReportTextAlign.center,
          verticalAlign: ReportVerticalAlign.middle,
          rtl: false,
          rotation: (turn * 180 / math.pi).round(),
        ),
      );
    }
  }

  Map<int, ReportSection> _sections = const <int, ReportSection>{};
  Map<int?, List<int>> _children = const <int?, List<int>>{};

  /// Prints the lists inside the detail band of section [parent], for the
  /// row in [scope]; with null, those that print on their own.
  void _runSections(int? parent, ReportScope scope) {
    final List<int> children = _children[parent] ?? const <int>[];
    if (children.isEmpty) {
      return;
    }
    final ReportBand? outer = _activeDetail;
    // Inside, `items` is the whole list again and not the rows of a group.
    final ReportScope at = parent == null
        ? scope
        : scope.copyWith(overrideDataset: false);
    final ReportScope inside = parent == null
        ? base
        : base.copyWith(
            parent: at,
            system: base.system.copyWith(
              copyNumber: at.system.copyNumber,
              copyCount: at.system.copyCount,
            ),
          );
    for (final int i in children) {
      final ReportSection section = _sections[i]!;
      final ReportBand band = section.detail!;
      final List<ReportValue> rows = _prepareRows(band, at, inside: inside);
      // A row without lines does not print their header and footer either.
      if (parent != null && rows.isEmpty && _nonEmpty(band.dataSet) != null) {
        continue;
      }
      _activeDetail = band;
      _runCross(
        band,
        at,
        inside,
        () => _runGroups(band, rows, inside, groups: section.groups),
      );
    }
    _activeDetail = outer;
  }

  /// Runs [body], which prints the section of [detail], once for each page
  /// that the columns of its data need across.
  void _runCross(
    ReportBand detail,
    ReportScope at,
    ReportScope inside,
    void Function() body,
  ) {
    if (!t.usesCross(detail)) {
      body();
      return;
    }
    final _Cross? outer = _cross;
    final List<_Cross> pages = _crossPages(
      detail,
      _crossColumns(detail, at, inside),
    );
    final ReportScriptState? state = pages.length > 1
        ? script?.save(base)
        : null;
    for (final _Cross page in pages) {
      if (!page.first) {
        _flushBottom();
        if (!_fresh) {
          _newPage();
        }
        // The same rows again: the scripts count them once.
        if (state != null) {
          script!.restore(state, base);
        }
      }
      _cross = page;
      body();
    }
    _cross = outer;
  }

  List<ReportColumnInfo> _crossColumns(
    ReportBand detail,
    ReportScope at,
    ReportScope inside,
  ) {
    List<ReportValue> rows = _prepareRows(
      ReportBand(
        kind: ReportBandKind.detail,
        dataSet: detail.crossDataSet,
        sortBy: detail.crossSortBy,
      ),
      at,
      inside: inside,
    );
    final String? by = _nonEmpty(detail.crossBy);
    if (by != null) {
      rows = <ReportValue>[
        for (final _Group g in _group(rows, by, inside)) g.rows.first,
      ];
    }
    if (rows.length > _maxCross) {
      warnings.add('At most $_maxCross columns print, not ${rows.length}');
      rows = rows.sublist(0, _maxCross);
    }
    return <ReportColumnInfo>[
      for (int i = 0; i < rows.length; i++)
        ReportColumnInfo(row: rows[i], index: i, count: rows.length),
    ];
  }

  /// [columns] divided in those that fit side by side on each page.
  List<_Cross> _crossPages(ReportBand detail, List<ReportColumnInfo> columns) {
    final double width = detail.crossWidth!;
    final double room = t.remainingWidth(detail.crossLeft);
    final double back = detail.crossRepeat
        ? 0
        : math.max(0, t.remainingWidth(_crossStart) - room);
    var after = 0.0;
    for (final ReportBand b in t.bands) {
      if (identical(t.crossOf(b), detail)) {
        for (final ReportElement e in b.elements) {
          if (ReportTemplate.crossPart(detail, e) == ReportCrossPart.after) {
            after = math.max(
              after,
              e.x + e.width - detail.crossLeft - width,
            );
          }
        }
      }
    }
    if (width > room + back + 0.5) {
      warnings.add('The columns of the data do not fit between the margins');
    }
    final List<_Cross> out = <_Cross>[];
    var at = 0;
    while (true) {
      final double shift = out.isEmpty ? 0 : back;
      int fit(double less) => math.max(
        0,
        ((room + shift - less + 0.5) / width).floor(),
      );
      final int left = columns.length - at;
      // What is after the zone prints with the last column.
      final bool last = left <= fit(after) || left <= 1;
      final int n = last
          ? left
          : math.min(left - 1, math.max(1, fit(0)));
      out.add(
        _Cross(
          detail,
          columns.sublist(at, at + n),
          back: shift,
          first: out.isEmpty,
          last: last,
        ),
      );
      at += n;
      if (last) {
        return out;
      }
    }
  }

  /// Template x of the page margin that the columns start from.
  double get _crossStart =>
      t.coordinateOrigin == ReportCoordinateOrigin.margin
      ? 0
      : (t.mirrored ? t.margins.right : t.margins.left);

  /// [band], which comes from [design], with its elements for each of the
  /// columns that are printing.
  ReportBand _crossed(ReportBand band, ReportBand design) {
    final _Cross? c = _cross;
    if (c == null ||
        !identical(
          _crossOf.putIfAbsent(design, () => t.crossOf(design)),
          c.band,
        )) {
      return band;
    }
    final double left = c.band.crossLeft;
    final double width = c.band.crossWidth!;
    final double limit = left + t.remainingWidth(left);
    final int n = c.columns.length;
    final double end = left - c.back + n * width;
    final List<ReportElement> elements = <ReportElement>[];
    for (final ReportElement e in band.elements) {
      switch (ReportTemplate.crossPart(c.band, e)) {
        case ReportCrossPart.before:
          if (c.first || c.band.crossRepeat) {
            elements.add(e);
          }
        case ReportCrossPart.column:
          for (int i = 0; i < n; i++) {
            final ReportElement copy = e.clone(keepId: true)
              ..x = e.x - c.back + i * width;
            _columnOf[copy] = c.columns[i];
            elements.add(copy);
          }
        case ReportCrossPart.after:
          if (c.last) {
            elements.add(
              e.clone(keepId: true)..x = e.x - left - width + end,
            );
          }
        case ReportCrossPart.over:
          final double from = c.back > 0 ? _crossStart : e.x;
          final double right = e.x + e.width;
          var to = c.last ? right - left - width + end : end;
          // The line up to the margin stays there.
          if (to > limit && right <= limit + 0.5) {
            to = math.max(limit, end);
          }
          elements.add(
            e.clone(keepId: true)
              ..x = from
              ..width = math.max(0, to - from),
          );
      }
    }
    final ReportBand out = band.copy(elements: elements);
    script?.replace(band, out);
    return out;
  }

  /// [scope] with the column of [e], if it has one.
  ReportScope _in(ReportElement e, ReportScope scope) {
    final ReportColumnInfo? column = _cross == null ? null : _columnOf[e];
    return column == null ? scope : scope.copyWith(column: column);
  }

  /// Height of the header and the first row of the first list that prints
  /// inside the detail band of section [parent] for the row in [scope].
  double _listStart(int parent, ReportScope scope) {
    final ReportScope at = scope.copyWith(overrideDataset: false);
    for (final int i in _children[parent] ?? const <int>[]) {
      final ReportSection section = _sections[i]!;
      final ReportBand band = section.detail!;
      if (_prepareRows(
        band,
        at,
        inside: base.copyWith(parent: at),
      ).isNotEmpty) {
        final double height =
            _headersHeight(section.groups) +
            (band.rowHeight ?? band.designHeight);
        // A tall one is cut anyway.
        return height > (_limit - _freshCursor) / 2 ? 0 : height;
      }
    }
    return 0;
  }

  ReportScope _baseScope() {
    final ReportScope scope = g.baseScope(
      data,
      totalPages: totalPages,
      warnings: warnings,
      names: script,
    );
    return scope.copyWith(parent: g._host);
  }

  // ------------------------------------------------------------- scripts

  /// [design] as its scripts leave it, or null when it does not print.
  /// [shown]: `visibleWhen` of the design was already found to be true.
  ReportBand? _prepare(
    ReportBand? design,
    ReportScope scope, {
    bool shown = false,
    bool footerPage = false,
  }) {
    if (design == null) {
      return null;
    }
    final ReportScriptRuntime? s = script;
    if (s == null) {
      return _ready(
        shown || _visible(design.visibleWhen, scope)
            ? _crossed(design, design)
            : _hidden(design),
        inFlow: !footerPage,
      );
    }
    // Footers print after the last page was laid out: [scope] has theirs.
    final ReportScope at = footerPage ? scope : _pageScope(scope);
    ReportBand band = s.before(design, at);
    if (!(shown && band.visibleWhen == design.visibleWhen) &&
        !_visible(band.visibleWhen, scope)) {
      return _ready(_hidden(design), inFlow: !footerPage);
    }
    band = _crossed(band, design);
    s.beforeElements(band, at);
    return _ready(band, inFlow: !footerPage);
  }

  /// What [prepare] gives for [design], on a new page if that band [starts]
  /// one. Its script runs there, so the footer of the page before does not
  /// see what it changes.
  ReportBand? _prepareStarting(
    ReportBand? design,
    ReportBand? Function() prepare, {
    bool Function(ReportBand band)? starts,
  }) {
    final bool may =
        design != null &&
        (starts != null ||
            design.newPageBefore ||
            (design.beforePrint?.contains('newPageBefore') ?? false));
    final ReportScriptState? state = may ? script?.save(base) : null;
    final ReportBand? band = prepare();
    if (band == null ||
        _fresh ||
        !(starts?.call(band) ?? band.newPageBefore)) {
      return band;
    }
    if (state == null) {
      _newPage();
      return band;
    }
    script!.restore(state, base);
    _newPage();
    return prepare();
  }

  /// [band] is about to print: what waits for the bottom of the page goes
  /// there first, unless [band] joins it.
  ReportBand? _ready(ReportBand? band, {required bool inFlow}) {
    if (band != null &&
        inFlow &&
        (band.newPageBefore || !t.printsAtBottom(band))) {
      _flushBottom();
    }
    return band;
  }

  /// Boxes that wait for the bottom of the page, with the row that counts
  /// for its footer.
  final List<(_Box, ReportValue?)> _bottom = <(_Box, ReportValue?)>[];

  /// Places the box of [band], or keeps it for the bottom of the page.
  void _put(ReportBand band, _Box box, {bool together = true, ReportValue? row}) {
    // A subreport does not know where its page ends.
    if (!g._strip && t.printsAtBottom(band)) {
      _bottom.add((box, row));
      return;
    }
    _place(box, keepTogether: together);
    if (row != null) {
      pageRows.last.add(row);
    }
  }

  void _flushBottom() {
    if (_bottom.isEmpty) {
      return;
    }
    final List<(_Box, ReportValue?)> boxes = _bottom.toList();
    _bottom.clear();
    final double height = boxes.fold(
      0,
      (double h, (_Box, ReportValue?) b) => h + b.$1.height,
    );
    // What is taller than a page starts here. The first page is not fresh
    // below a report header, which the next one does not have.
    final ReportBand? header = t.band(ReportBandKind.pageHeader);
    final double top =
        t.margins.top + (header == null ? 0 : t.fullHeight(header));
    if (height > _remaining + ReportGenerator._eps &&
        (!_fresh ||
            pages.length == 1 && _cursor > top + ReportGenerator._eps) &&
        height <= _limit - top + ReportGenerator._eps) {
      _newPage();
    }
    if (height <= _remaining) {
      _cursor = _limit - height;
    }
    for (final (_Box box, ReportValue? row) in boxes) {
      _place(box, keepTogether: true);
      if (row != null) {
        pageRows.last.add(row);
      }
    }
  }

  /// What prints instead of [design] when that does not: its child bands, or
  /// nothing.
  ReportBand? _hidden(ReportBand design) =>
      design.printChildWhenHidden && t.childrenOf(design).isNotEmpty
      ? _HiddenBand(design)
      : null;

  /// Runs the scripts for after [band], as returned by [_prepare].
  void _printed(ReportBand band, ReportScope scope) =>
      script?.after(band, _pageScope(scope));

  /// Renders something once more without counting twice in the scripts.
  T _again<T>(T Function() render) {
    final ReportScriptRuntime? s = script;
    if (s == null) {
      return render();
    }
    final ReportScriptState state = s.save(base);
    try {
      return render();
    } finally {
      s.restore(state, base);
    }
  }

  /// Keeps [band] for [ReportDocumentLayout.printed].
  void _keep(ReportBand band, ReportScope scope) {
    if (!_keeps || printed.containsKey(band.kind)) {
      return;
    }
    final int before = warnings.length;
    final ReportBand copy = t.merged(band).copy();
    _again(() {
      for (final ReportElement e in copy.elements) {
        e.visibleWhen = _visible(e.visibleWhen, scope) ? null : 'false';
        if (e is ReportTextElement && e.text.contains('{{')) {
          e.text = _filled(e.text, e.format, scope, hideZeros: e.hideZeros);
        }
      }
    });
    // Printing the band already gave them.
    warnings.length = before;
    printed[band.kind] = copy;
  }

  /// [template] with its values; page numbers stay placeholders.
  String _filled(
    String template,
    String? format,
    ReportScope scope, {
    required bool hideZeros,
  }) {
    final StringBuffer out = StringBuffer();
    try {
      for (final ReportTextSegment s in ReportTemplateText.parse(
        template,
      ).segments) {
        switch (s) {
          case ReportLiteralSegment(:final String text):
            out.write(text);
          case ReportExpressionSegment(
            :final ReportExpression expression,
            format: final String? own,
          ):
            final String? path = ReportExpression.dottedPath(
              expression.root,
            )?.toLowerCase();
            out.write(
              const <String>{
                    'system.pagenumber',
                    'system.totalpages',
                    'system.pagecount',
                  }.contains(path)
                  ? '{{${expression.source}}}'
                  : switch (g.engine.evaluate(expression, scope)) {
                      final ReportValue v
                          when hideZeros && QudsExpressionEngine.isZero(v) =>
                        '',
                      final ReportValue v => g.engine.formatter.format(
                        v,
                        own ?? format,
                      ),
                    },
            );
        }
      }
    } on ReportExpressionException {
      return '#ERR';
    }
    return out.toString();
  }

  ReportScope _pageScope(ReportScope scope) {
    // A subreport does not know where on the page it is going to be.
    final bool placed = _limit.isFinite && g._host == null;
    double inUnits(double points) =>
        double.parse((points / t.unit.points).toStringAsFixed(4));
    return scope.copyWith(
      system: scope.system.copyWith(
        pageNumber:
            g._host?.system.pageNumber ?? g._pagesBefore + pages.length,
        totalPages: totalPages,
        cursorY: placed ? inUnits(_cursor - t.margins.top) : null,
        remainingHeight: placed ? inUnits(_remaining) : null,
        pageHeight: placed
            ? inUnits(t.pageHeight - t.margins.top - t.margins.bottom)
            : null,
      ),
    );
  }

  double _headersHeight(Iterable<ReportGroupBands> groups) => groups.fold(
    0,
    (double h, ReportGroupBands g) =>
        g.header == null ? h : h + t.fullHeight(g.header!),
  );

  /// Prints [rows]. [scope] is what they see besides themselves.
  void _runGroups(
    ReportBand detail,
    List<ReportValue> rows,
    ReportScope scope, {
    List<ReportGroupBands> groups = const <ReportGroupBands>[],
  }) {
    List<ReportGroupBands> all = groups;
    // Group bands without a detail band of their own belong to the first one.
    if (detail.section == 0) {
      final List<ReportGroupBands> others = <ReportGroupBands>[
        for (final ReportSection s in t.sections)
          if (s.detail == null) ...s.groups,
      ];
      if (all.isEmpty) {
        all = others;
      } else if (all.length == 1 && others.length == 1) {
        // The header in one section and the footer in another.
        all = <ReportGroupBands>[
          (
            level: all.single.level,
            header: all.single.header ?? others.single.header,
            footer: all.single.footer ?? others.single.footer,
          ),
        ];
      }
    }
    if (all.isEmpty) {
      all = const <ReportGroupBands>[(level: 0, header: null, footer: null)];
    }
    _runGroup(detail, all, 0, rows, scope, headed: false);
  }

  /// Prints [rows] divided by the group [at] of [levels], and each part by
  /// those that follow. [headed]: the header of an outer group was the last
  /// that printed. Returns whether what comes next starts a new page.
  bool _runGroup(
    ReportBand detail,
    List<ReportGroupBands> levels,
    int at,
    List<ReportValue> rows,
    ReportScope scope, {
    required bool headed,
  }) {
    final (level: _, :ReportBand? header, :ReportBand? footer) = levels[at];
    final List<ReportGroupBands> inner = levels.sublist(at + 1);
    final String? groupBy =
        (inner.isEmpty ? _nonEmpty(detail.groupBy) : null) ??
        _nonEmpty(header?.groupBy) ??
        _nonEmpty(footer?.groupBy);
    final List<_Group> groups = groupBy == null
        ? <_Group>[_Group(ReportNull.instance, rows)]
        : _group(rows, groupBy, scope);
    // A header does not stay alone at the end of a page.
    final double innerHeaders = _headersHeight(inner);
    final double below =
        (innerHeaders > (_limit - _freshCursor) / 2 ? 0 : innerHeaders) +
        (detail.rowHeight ?? detail.height);
    final bool innerPages = inner.any(
      (ReportGroupBands g) => g.header?.newPageBefore ?? false,
    );
    final String? dataset = detail.dataSet;
    var breakAfter = false;
    for (int gi = 0; gi < groups.length; gi++) {
      if (breakAfter) {
        _newPage();
        breakAfter = false;
      }
      final _Group group = groups[gi];
      final int repeating = _repeating.length;
      final ReportScope gScope = scope.copyWith(
        group: ReportGroupInfo(
          key: group.key,
          rows: group.rows,
          index: gi,
          outer: at == 0 ? null : scope.group,
        ),
        aggregateRows: group.rows,
        datasetPath: dataset,
        overrideDataset: dataset != null,
      );
      var under = headed && gi == 0;
      final ReportBand? head = _prepareStarting(
        header,
        () => _prepare(header, gScope),
        // Below the header of an outer group, that one started the page.
        starts: (ReportBand b) => (b.newPageBefore || innerPages) && !under,
      );
      if (head != null) {
        final ReportScriptState? state = script?.save(base);
        final _Box box = _renderBand(head, _pageScope(gScope));
        if (box.height + below > _remaining + ReportGenerator._eps &&
            !_fresh) {
          if (state != null) {
            script!.restore(state, base);
          }
          _newPage();
          _place(_renderBand(head, _pageScope(gScope)));
        } else {
          _place(box);
        }
        _printed(head, gScope);
        if (head.repeatOnEveryPage) {
          _repeating.add((head, gScope));
        }
        under = true;
      }
      var owed = false;
      if (inner.isNotEmpty) {
        owed = _runGroup(
          detail,
          levels,
          at + 1,
          group.rows,
          gScope,
          headed: under,
        );
      } else {
        final bool shown = _visible(detail.visibleWhen, gScope);
        if (shown || _hidden(detail) != null) {
          _runDetail(detail, group.rows, gScope, shown: shown);
        }
      }
      _repeating.length = repeating;
      final ReportBand? foot = _prepare(footer, gScope);
      if (foot != null) {
        _put(
          foot,
          _renderBand(foot, _pageScope(gScope)),
          together: foot.keepTogether,
        );
        _printed(foot, gScope);
      }
      breakAfter = owed || (foot?.newPageAfter ?? false);
    }
    return breakAfter;
  }

  ReportTableElement? _shownTable(ReportBand detail, ReportScope scope) {
    for (final ReportElement e in detail.elements) {
      if (e is ReportTableElement && _visible(e.visibleWhen, scope)) {
        return e;
      }
    }
    return null;
  }

  void _runDetail(
    ReportBand detail,
    List<ReportValue> rows,
    ReportScope gScope, {
    required bool shown,
  }) {
    ReportBand? prepare(ReportScope scope) =>
        shown ? _prepare(detail, scope, shown: true) : _hidden(detail);
    final List<ReportElement> repeats = <ReportElement>[
      for (final ReportBand b in <ReportBand>[detail, ...t.childrenOf(detail)])
        for (final ReportElement e in b.elements)
          if (e is ReportTextElement && e.hideRepeated) e,
    ];
    for (final ReportElement e in repeats) {
      _above.removeWhere((String k, _) => k.startsWith('${e.id}@'));
    }
    ReportTableElement? table = _shownTable(detail, gScope);
    if (table != null ||
        detail.dataSet == null && _nonEmpty(detail.copies) == null) {
      final ReportBand? band = prepare(gScope);
      if (band == null) {
        return;
      }
      if (!identical(band, detail)) {
        table = _shownTable(band, gScope);
      }
      final bool lists = _children[detail.section]?.isNotEmpty ?? false;
      if (table != null) {
        if (lists) {
          const String message =
              'A list cannot print inside the rows of a table';
          if (!warnings.contains(message)) {
            warnings.add(message);
          }
        }
        _runDetailTable(band, table, rows, gScope);
      } else {
        _put(
          band,
          _renderBand(band, _pageScope(gScope)),
          together: band.keepTogether,
        );
      }
      _printed(band, gScope);
      if (table == null && lists && band is! _HiddenBand) {
        _runSections(detail.section, gScope);
      }
      return;
    }
    final bool lists = _children[detail.section]?.isNotEmpty ?? false;
    // The page footer adds up the rows of the outer list.
    final bool outermost = t.parentSection(detail.section) == null;
    if (t.usesColumns(detail)) {
      _runColumns(detail, rows, gScope, prepare, outermost: outermost);
      return;
    }
    final bool hides = repeats.isNotEmpty;
    var breakAfter = false;
    for (final _Printing p in _printings(detail, rows, gScope)) {
      if (breakAfter) {
        _newPage();
        breakAfter = false;
      }
      final ReportScope rowScope = p.scope;
      final ReportBand? band = _prepareStarting(
        detail,
        () => prepare(rowScope),
      );
      if (band == null) {
        continue;
      }
      _Box render() => _renderBand(
        band,
        _pageScope(rowScope),
        baseHeight: band.rowHeight ?? band.height,
      );
      final ReportScriptState? state = hides ? script?.save(base) : null;
      _Box box = render();
      if (band is _HiddenBand) {
        _put(band, box);
        continue;
      }
      if (!_fresh) {
        final bool fits = box.height <= _remaining + ReportGenerator._eps;
        // The row does not stay alone at the end of a page, without its list.
        if (fits
            ? lists &&
                  box.height + _listStart(detail.section, rowScope) >
                      _remaining + ReportGenerator._eps
            : hides &&
                  !t.printsAtBottom(band) &&
                  (box.whole || _breakOf(box) == null)) {
          if (hides) {
            // The first row of a page has all of its texts.
            if (state != null) {
              script!.restore(state, base);
            }
            _newPage();
            box = render();
          } else {
            _newPage();
          }
        }
      }
      _put(band, box, row: outermost ? p.row : null);
      _printed(band, rowScope);
      _runSections(detail.section, rowScope);
      breakAfter = band.newPageAfter;
    }
  }

  /// Each time that [detail] prints, for its [rows] or, without a data set,
  /// on its own; see [ReportBand.copies].
  Iterable<_Printing> _printings(
    ReportBand detail,
    List<ReportValue> rows,
    ReportScope gScope,
  ) sync* {
    final String? copies = _nonEmpty(detail.copies);
    final bool own = _nonEmpty(detail.dataSet) == null;
    for (int i = 0; i < (own ? 1 : rows.length); i++) {
      final ReportScope scope = own
          ? gScope
          : gScope.copyWith(row: rows[i], rowIndex: i);
      final ReportValue? row = own ? null : rows[i];
      if (copies == null) {
        yield (scope: scope, row: row);
        continue;
      }
      final double asked =
          _evaluate(copies, scope).asNumber?.toDouble() ?? 0;
      var count = asked.isFinite ? asked.floor() : 0;
      if (count > _maxCopies) {
        warnings.add('A row prints at most $_maxCopies times, not $count');
        count = _maxCopies;
      }
      for (int c = 1; c <= count; c++) {
        yield (
          scope: scope.copyWith(
            system: scope.system.copyWith(copyNumber: c, copyCount: count),
          ),
          // Its totals count the row once.
          row: c == 1 ? row : null,
        );
      }
    }
  }

  static const int _maxCopies = 10000;

  /// Prints [rows] side by side, see [ReportBand.columns].
  void _runColumns(
    ReportBand detail,
    List<ReportValue> rows,
    ReportScope gScope,
    ReportBand? Function(ReportScope scope) prepare, {
    required bool outermost,
  }) {
    final bool down = detail.columnOrder == ReportColumnOrder.down;
    final double width = t.columnWidthOf(detail);
    final double step = (width + detail.columnGap) * (t.mirrored ? -1 : 1);
    final int count = detail.columns;

    // What waits to be placed, as one block.
    final List<_Box> cells = <_Box>[];
    final List<(int, double)> spots = <(int, double)>[];
    final List<ReportValue> waiting = <ReportValue>[];
    var column = 0;
    var bottom = 0.0;
    final Iterable<_Printing> all = _printings(detail, rows, gScope);
    // A subreport does not know its page: its columns are as long as each
    // other.
    final int length = down && _limit.isInfinite ? all.length : 0;
    void flush() {
      if (cells.isNotEmpty) {
        _place(_block(cells, spots, step), keepTogether: true);
        if (outermost) {
          pageRows.last.addAll(waiting);
        }
      }
      cells.clear();
      spots.clear();
      waiting.clear();
      column = 0;
      bottom = 0;
    }

    var breakAfter = false;
    for (final _Printing p in all) {
      if (breakAfter) {
        _newPage();
        breakAfter = false;
      }
      final ReportScope rowScope = p.scope;
      final ReportBand? band = prepare(rowScope);
      if (band == null) {
        continue;
      }
      if (band.newPageBefore) {
        flush();
        if (!_fresh) {
          _newPage();
        }
      }
      _columnWidth = width;
      final _Box box = _renderBand(
        band,
        _pageScope(rowScope),
        baseHeight: band.rowHeight ?? band.height,
      );
      _columnWidth = null;
      if (down) {
        final bool full = _remaining.isInfinite
            ? cells.length >= ((length + count - 1) ~/ count) * (column + 1)
            : bottom > 0 &&
                  bottom + box.height > _remaining + ReportGenerator._eps;
        if (full) {
          column++;
          bottom = 0;
          if (column >= count) {
            flush();
            _newPage();
          }
        }
        if (cells.isEmpty &&
            !_fresh &&
            box.height > _remaining + ReportGenerator._eps) {
          _newPage();
        }
        spots.add((column, bottom));
        bottom += box.height;
      } else {
        if (cells.length == count) {
          flush();
        }
        spots.add((cells.length, 0));
      }
      cells.add(box);
      final ReportValue? row = p.row;
      if (row != null && band is! _HiddenBand) {
        waiting.add(row);
      }
      _printed(band, rowScope);
      if (band.newPageAfter) {
        flush();
        breakAfter = true;
      }
    }
    flush();
  }

  /// [cells] in one box, each at its column and top in [spots].
  _Box _block(List<_Box> cells, List<(int, double)> spots, double step) {
    var height = 0.0;
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    final List<ReportFlowItem> flow = <ReportFlowItem>[];
    for (int i = 0; i < cells.length; i++) {
      final (int column, double top) = spots[i];
      for (final ReportPrimitive p in cells[i].primitives) {
        out.add(_move(p, column * step, top));
      }
      for (final ReportFlowItem item in cells[i].flow) {
        flow.add(_moveItem(item, top, dx: column * step));
      }
      height = math.max(height, top + cells[i].height);
    }
    return _withEntry(
      _Box(out, height, flow: flow),
      ReportBandKind.detail,
      whole: true,
    );
  }

  /// Width of the column being printed, or null.
  double? _columnWidth;

  void _runDetailTable(
    ReportBand detail,
    ReportTableElement table,
    List<ReportValue> groupRows,
    ReportScope gScope,
  ) {
    final List<ReportElement> lead = <ReportElement>[];
    final List<ReportElement> trail = <ReportElement>[];
    for (final ReportElement e in detail.elements) {
      if (identical(e, table)) {
        continue;
      }
      (e.y < table.y ? lead : trail).add(e);
    }
    script?.current = detail;
    if (lead.isNotEmpty || table.y > 0) {
      final _Box leadBox = _withEntry(
        _renderElements(
          lead,
          _pageScope(gScope),
          detail.kind,
          baseHeight: table.y,
        ),
        detail.kind,
      );
      if (leadBox.height > 0) {
        _place(leadBox);
      }
    }

    final String? tableSet = _nonEmpty(table.dataSet);
    final List<ReportValue> rows =
        tableSet != null && tableSet != detail.dataSet
        ? _datasetRows(tableSet, gScope)
        : groupRows;
    final double minRow = _minBodyRow(table, detail);

    if (table.showHeader) {
      final _Box header = _tableHeader(table, _pageScope(gScope), detail);
      final double need = header.height + (rows.isEmpty ? 0 : minRow);
      if (need > _remaining + ReportGenerator._eps && !_fresh) {
        _newPage();
      }
      _place(header, keepTogether: true);
    }
    _activeTable = table.showHeader && table.repeatHeader ? table : null;
    _activeTableScope = gScope;
    final bool outermost = t.parentSection(detail.section) == null;
    var printedRows = 0;
    for (int i = 0; i < rows.length; i++) {
      final ReportScope rowScope = gScope.copyWith(row: rows[i], rowIndex: i);
      final ReportTableElement? row = script == null
          ? table
          : script!.beforeRow(table, detail, _pageScope(rowScope));
      if (row == null) {
        continue;
      }
      final _Box box = _tableBodyRow(
        row,
        row.cells,
        _pageScope(rowScope),
        detail,
        stripe: printedRows++ % 2 == 1,
        minHeight: minRow,
      );
      if (box.height > _remaining + ReportGenerator._eps && !_fresh) {
        _newPage();
      }
      _place(box);
      if (outermost) {
        pageRows.last.add(rows[i]);
      }
      script?.afterRow(row, detail, _pageScope(rowScope));
    }
    script?.current = detail;
    _activeTable = null;
    _activeTableScope = null;
    if (table.footerCells.isNotEmpty) {
      _place(
        _tableBodyRow(
          table,
          table.footerCells,
          _pageScope(gScope),
          detail,
          stripe: false,
          minHeight: minRow,
          footer: true,
        ),
        keepTogether: true,
      );
    }

    final double tableBottom = table.y + table.height;
    final double rest = detail.height - tableBottom;
    if (trail.isNotEmpty || rest > 0) {
      final _Box trailBox = _withEntry(
        _renderElements(
          trail,
          _pageScope(gScope),
          detail.kind,
          baseHeight: rest > 0 ? rest : 0,
          dy: -tableBottom,
        ),
        detail.kind,
      );
      if (trailBox.height > 0) {
        _place(trailBox);
      }
    }
    for (final ReportBand design in t.childrenOf(detail)) {
      final ReportBand? child = _prepare(design, gScope);
      if (child != null) {
        _place(
          _renderOne(child, _pageScope(gScope)),
          keepTogether: child.keepTogether,
        );
        _printed(child, gScope);
      }
    }
    script?.current = detail;
  }

  // ---------------------------------------------------------------- pages

  void _newPage({bool firstPage = false}) {
    // A subreport breaks where the report that prints it does.
    if (g._strip && !firstPage) {
      return;
    }
    _flushBottom();
    _above.clear();
    final ReportScriptRuntime? s = script;
    if (s != null && !firstPage) {
      _pageStates.add(s.save(base));
    }
    final ReportBand? printing = s?.current;
    pages.add(ReportPageLayout(pageNumber: pages.length + 1));
    pageRows.add(<ReportValue>[]);
    final int n = pages.length;
    _cursor = t.margins.top;
    _limit = g._strip
        ? double.infinity
        : t.pageHeight - t.margins.bottom - _footerReserve(n);
    _freshCursor = _cursor;
    if (firstPage) {
      return;
    }
    _placePageHeader(base, afterReportHeader: false);
    s?.current = printing;
  }

  void _placePageHeader(ReportScope scope, {required bool afterReportHeader}) {
    final int n = pages.length;
    final ReportBand? design = t.band(ReportBandKind.pageHeader);
    final ReportBand? header =
        design != null && (n > 1 || design.printOnFirstPage)
        ? _prepare(design, _pageScope(scope))
        : null;
    if (header != null) {
      _emit(_renderBand(header, _pageScope(scope)));
      _keep(header, _pageScope(scope));
      _printed(header, scope);
    }
    if (!afterReportHeader) {
      for (final (ReportBand groupBand, ReportScope groupScope)
          in _repeating) {
        _emit(_again(() => _renderBand(groupBand, _pageScope(groupScope))));
      }
      final ReportTableElement? table = _activeTable;
      final ReportScope? tableScope = _activeTableScope;
      final ReportBand? detail = _activeDetail ?? t.detail;
      if (table != null && tableScope != null && detail != null) {
        _emit(_tableHeader(table, _pageScope(tableScope), detail));
      }
    }
    _freshCursor = _cursor;
  }

  double _footerReserve(int pageNumber) {
    final ReportBand? footer = t.band(ReportBandKind.pageFooter);
    if (footer == null || (pageNumber == 1 && !footer.printOnFirstPage)) {
      return 0;
    }
    return t.fullHeight(footer);
  }

  void _finishFooters(String? dataset) {
    final ReportBand? footer = t.band(ReportBandKind.pageFooter);
    if (footer == null) {
      return;
    }
    final ReportScriptRuntime? s = script;
    if (s != null) {
      _pageStates.add(s.save(base));
    }
    for (int i = 0; i < pages.length; i++) {
      final int n = i + 1;
      if (n == 1 && !footer.printOnFirstPage) {
        continue;
      }
      if (n == pages.length && !footer.printOnLastPage && pages.length > 1) {
        continue;
      }
      final ReportScope scope = base.copyWith(
        system: base.system.copyWith(
          pageNumber: g._host?.system.pageNumber ?? g._pagesBefore + n,
          totalPages: totalPages,
        ),
        aggregateRows: pageRows[i],
        datasetPath: dataset,
        overrideDataset: dataset != null,
      );
      s?.restore(_pageStates[i], base);
      _above.clear();
      final ReportBand? band = _prepare(footer, scope, footerPage: true);
      if (band == null) {
        continue;
      }
      final _Box box = _renderBand(band, scope);
      _keep(band, scope);
      s?.after(band, scope);
      if (g._strip) {
        _emit(box);
        continue;
      }
      final double top = t.pageHeight - t.margins.bottom - t.fullHeight(footer);
      for (final ReportPrimitive p in box.primitives) {
        pages[i].primitives.add(_move(p, 0, top));
      }
    }
    // For the next design page.
    s?.restore(_pageStates.last, base);
  }

  /// Places [box] at the cursor, breaking pages (and splitting the box when
  /// it is taller than an empty page) as needed.
  void _place(_Box box, {bool keepTogether = false}) {
    final ReportFlowEntry? entry = box.entry;
    if (entry != null) {
      entries.add(entry);
    }
    var current = box;
    if (current.height > _remaining + ReportGenerator._eps &&
        !_fresh &&
        (box.whole || _breakOf(current) == null)) {
      _newPage();
    }
    var guard = 0;
    while (current.height > _remaining + ReportGenerator._eps && guard < 500) {
      guard++;
      final double cut = _breakOf(current) ?? _remaining;
      if (cut <= 1) {
        break;
      }
      final (_Box first, _Box rest) = _split(current, cut);
      if (first.isEmpty && rest.height >= current.height - 0.5) {
        break;
      }
      _emit(first);
      _newPage();
      current = rest;
    }
    if (keepTogether &&
        current.height > _remaining + ReportGenerator._eps &&
        !_fresh) {
      _newPage();
    }
    _emit(current);
  }

  /// The last place where [box] can be cut to fit on this page, if any.
  double? _breakOf(_Box box) {
    double? found;
    for (final double y in box.breaks) {
      if (y > _remaining + ReportGenerator._eps) {
        break;
      }
      if (y > 1 && y < box.height - ReportGenerator._eps) {
        found = y;
      }
    }
    return found;
  }

  void _emit(_Box box) {
    final ReportPageLayout page = pages.last;
    if (g._host != null) {
      final double top = _cursor - t.margins.top;
      breaks
        ..addAll(box.breaks.map((double y) => top + y))
        ..add(top + box.height);
    }
    for (final ReportPrimitive p in box.primitives) {
      page.primitives.add(_move(p, 0, _cursor));
    }
    _cursor += box.height;
  }

  // ---------------------------------------------------------------- data

  /// Rows of [detail]: its data set is looked up in [scope]; its filter and
  /// its order see [inside] and the row.
  List<ReportValue> _prepareRows(
    ReportBand detail,
    ReportScope scope, {
    ReportScope? inside,
  }) {
    final String? path = _nonEmpty(detail.dataSet);
    if (path == null) {
      return const <ReportValue>[];
    }
    List<ReportValue> rows = _datasetRows(path, scope);
    scope = inside ?? scope;
    final String? filter = _nonEmpty(detail.filter);
    if (filter != null) {
      final Iterable<int> all =
          (inside == null || rows.length < 32
              ? null
              : _joined(detail, filter, rows, scope)) ??
          Iterable<int>.generate(rows.length);
      rows = <ReportValue>[
        for (final int i in all)
          if (_visible(filter, scope.copyWith(row: rows[i], rowIndex: i)))
            rows[i],
      ];
    }
    final String? sortBy = _nonEmpty(detail.sortBy);
    if (sortBy != null) {
      rows = _sort(rows, sortBy, scope, descending: detail.sortDescending);
    }
    return rows;
  }

  /// Rows of the lists inside others by the field that joins them.
  final Map<ReportBand, (List<ReportValue>, Map<String, List<int>>)> _joins =
      <ReportBand, (List<ReportValue>, Map<String, List<int>>)>{};

  /// Indexes of the [rows] that can pass a [filter] like
  /// `item.order = Parent.id`, so that not every row is tried for every row
  /// of the outer list. Null when the filter has no such part.
  List<int>? _joined(
    ReportBand detail,
    String filter,
    List<ReportValue> rows,
    ReportScope scope,
  ) {
    ReportExpression? own;
    ReportExpression? outer;
    bool isPath(ReportExpr e, Set<String> heads) => heads.contains(
      ReportExpression.dottedPath(e)?.split('.').first.toLowerCase(),
    );
    const Set<String> row = <String>{'item', 'row', 'record'};
    const Set<String> parent = <String>{'parent'};
    void find(ReportExpr e) {
      if (e is! ReportBinaryExpr || own != null) {
        return;
      }
      if (e.op == ReportBinaryOp.and) {
        find(e.left);
        find(e.right);
      } else if (e.op == ReportBinaryOp.equal) {
        if (isPath(e.left, row) && isPath(e.right, parent)) {
          own = ReportExpression.parse(ReportExpression.dottedPath(e.left)!);
          outer = ReportExpression.parse(ReportExpression.dottedPath(e.right)!);
        } else if (isPath(e.right, row) && isPath(e.left, parent)) {
          own = ReportExpression.parse(ReportExpression.dottedPath(e.right)!);
          outer = ReportExpression.parse(ReportExpression.dottedPath(e.left)!);
        }
      }
    }

    try {
      find(ReportExpression.parse(filter).root);
    } on ReportExpressionException {
      return null;
    }
    final ReportExpression? key = own;
    if (key == null) {
      return null;
    }
    // Two equal values share at least one of these (see reportValuesEqual).
    List<String> keysOf(ReportValue v) {
      final num? n = v.asNumber;
      return <String>['t${v.displayText}', if (n != null) 'n${n.toDouble()}'];
    }

    var (List<ReportValue> known, Map<String, List<int>> index) =
        _joins[detail] ??
        (const <ReportValue>[], const <String, List<int>>{});
    if (!identical(known, rows)) {
      index = <String, List<int>>{};
      for (int i = 0; i < rows.length; i++) {
        final ReportValue v = _evalParsed(
          key,
          scope.copyWith(row: rows[i], rowIndex: i),
        );
        for (final String k in keysOf(v)) {
          (index[k] ??= <int>[]).add(i);
        }
      }
      _joins[detail] = (rows, index);
    }
    return <int>{
      for (final String k in keysOf(_evalParsed(outer!, scope)))
        ...?index[k],
    }.toList()..sort();
  }

  List<ReportValue> _datasetRows(String path, ReportScope scope) {
    final ReportValue v = _evaluate(path, scope);
    return switch (v) {
      // `orders.lines` is a list of lists: the lines of every order.
      ReportList(:final List<ReportValue> items)
          when items.any((ReportValue x) => x is ReportList) =>
        <ReportValue>[
          for (final ReportValue x in items)
            if (x is ReportList) ...x.items else if (x is! ReportNull) x,
        ],
      ReportList(:final List<ReportValue> items) => items,
      ReportNull() => const <ReportValue>[],
      _ => <ReportValue>[v],
    };
  }

  List<ReportValue> _sort(
    List<ReportValue> rows,
    String spec,
    ReportScope scope, {
    required bool descending,
  }) {
    final List<_SortKey> keys = <_SortKey>[
      for (final ({String source, bool? descending}) k
          in ReportExpression.sortKeys(spec))
        _SortKey(
          ReportExpression.parse(k.source),
          descending: k.descending ?? descending,
        ),
    ];
    final List<List<ReportValue>> values = <List<ReportValue>>[
      for (int i = 0; i < rows.length; i++)
        <ReportValue>[
          for (final _SortKey k in keys)
            _evalParsed(
              k.expression,
              scope.copyWith(row: rows[i], rowIndex: i),
            ),
        ],
    ];
    final List<int> order = List<int>.generate(rows.length, (int i) => i);
    order.sort((int a, int b) {
      for (int k = 0; k < keys.length; k++) {
        final int c = compareReportValues(values[a][k], values[b][k]);
        if (c != 0) {
          return keys[k].descending ? -c : c;
        }
      }
      return a - b;
    });
    return <ReportValue>[for (final int i in order) rows[i]];
  }

  List<_Group> _group(
    List<ReportValue> rows,
    String groupBy,
    ReportScope scope,
  ) {
    final ReportExpression expr = ReportExpression.parse(groupBy);
    final Map<String, _Group> byKey = <String, _Group>{};
    final List<_Group> ordered = <_Group>[];
    for (int i = 0; i < rows.length; i++) {
      final ReportValue key = _evalParsed(
        expr,
        scope.copyWith(row: rows[i], rowIndex: i),
      );
      final String k = '${key.runtimeType}:${key.displayText}';
      final _Group group = byKey.putIfAbsent(k, () {
        final _Group created = _Group(key, <ReportValue>[]);
        ordered.add(created);
        return created;
      });
      group.rows.add(rows[i]);
    }
    return ordered;
  }

  // ---------------------------------------------------------------- eval

  ReportValue _evaluate(String source, ReportScope scope) {
    try {
      return source.contains('{{')
          ? g.engine.valueOf(ReportTemplateText.parse(source), scope)
          : g.engine.evaluateSource(source, scope);
    } on ReportExpressionException catch (e) {
      if (g.strict) {
        rethrow;
      }
      warnings.add(e.toString());
      return ReportNull.instance;
    }
  }

  ReportValue _evalParsed(ReportExpression expr, ReportScope scope) {
    try {
      return g.engine.evaluate(expr, scope);
    } on ReportExpressionException catch (e) {
      if (g.strict) {
        rethrow;
      }
      warnings.add(e.toString());
      return ReportNull.instance;
    }
  }

  bool _visible(String? expr, ReportScope scope) {
    final String? s = _nonEmpty(expr);
    return s == null || _evaluate(s, scope).truthy;
  }

  /// Typed value of a template (single placeholder) or its text.
  ReportValue _value(
    String template,
    ReportScope scope,
    String? format, {
    bool hideZeros = false,
  }) {
    try {
      final ReportTemplateText parsed = ReportTemplateText.parse(template);
      if (format != null && format.isNotEmpty) {
        return ReportText(
          g.engine.formatter.format(g.engine.valueOf(parsed, scope), format),
        );
      }
      return g.engine.valueOf(parsed, scope, hideZeros: hideZeros);
    } on ReportExpressionException catch (e) {
      if (g.strict) {
        rethrow;
      }
      warnings.add(e.toString());
      return const ReportText('#ERR');
    }
  }

  /// Display text plus the typed value it was formatted from.
  ({String text, ReportValue value}) _textValue(
    String template,
    ReportScope scope,
    String? format, {
    bool hideZeros = false,
  }) {
    final String? spec = format == null || format.trim().isEmpty
        ? null
        : format;
    if (!template.contains('{{')) {
      final ReportText v = ReportText(template);
      return (
        text: spec == null ? template : g.engine.formatter.format(v, spec),
        value: v,
      );
    }
    final ReportValue v = _value(template, scope, null, hideZeros: hideZeros);
    return (text: g.engine.formatter.format(v, spec), value: v);
  }

  String _text(String template, ReportScope scope, String? format) =>
      _textValue(template, scope, format).text;

  _Box _withEntry(
    _Box box,
    ReportBandKind kind, {
    bool whole = false,
  }) => _Box(
    box.primitives,
    box.height,
    flow: box.flow,
    entry: ReportFlowBand(kind, height: box.height, items: box.flow),
    breaks: box.breaks,
    whole: whole,
  );

  static String? _nonEmpty(String? s) =>
      s == null || s.trim().isEmpty ? null : s.trim();

  // ---------------------------------------------------------------- bands

  /// [band] with its child bands below it.
  _Box _renderBand(ReportBand band, ReportScope scope, {double? baseHeight}) {
    final _Box own = _renderOne(band, scope, baseHeight: baseHeight);
    final List<ReportBand> children = t.childrenOf(band);
    if (children.isEmpty) {
      return own;
    }
    final List<_Box> boxes = <_Box>[own];
    for (final ReportBand design in children) {
      final ReportBand? child = _prepare(design, scope, footerPage: true);
      if (child != null) {
        boxes.add(_renderOne(child, scope));
        script?.after(child, scope);
      }
    }
    script?.current = band;
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    final List<ReportFlowItem> flow = <ReportFlowItem>[];
    final List<double> breaks = <double>[];
    var height = 0.0;
    for (final _Box b in boxes) {
      if (height > 0) {
        breaks.add(height);
      }
      breaks.addAll(b.breaks.map((double y) => height + y));
      out.addAll(b.primitives.map((ReportPrimitive p) => _move(p, 0, height)));
      flow.addAll(b.flow.map((ReportFlowItem i) => _moveItem(i, height)));
      height += b.height;
    }
    return _withEntry(
      _Box(out, height, flow: flow, breaks: breaks),
      band.kind,
      whole: band.keepTogether,
    );
  }

  _Box _renderOne(ReportBand band, ReportScope scope, {double? baseHeight}) {
    script?.current = band;
    final _Box box = _renderElements(
      band.elements,
      scope,
      band.kind,
      baseHeight: baseHeight ?? band.height,
    );
    final String? bg = band.background;
    if (bg == null || box.height <= 0) {
      return _withEntry(box, band.kind, whole: band.keepTogether);
    }
    return _withEntry(
      _Box(
        <ReportPrimitive>[
          ReportRectPrimitive(
            bounds: switch (_columnWidth) {
              final double w => ReportRect(
                t.mirrored
                    ? t.pageWidth - t.margins.right - w
                    : t.margins.left,
                0,
                w,
                box.height,
              ),
              null => ReportRect(
                t.margins.left,
                0,
                t.contentWidth,
                box.height,
              ),
            },
            band: band.kind,
            fill: t.resolveColor(bg, ReportColor.transparent),
          ),
          ...box.primitives,
        ],
        box.height,
        flow: box.flow,
        breaks: box.breaks,
      ),
      band.kind,
      whole: band.keepTogether,
    );
  }

  /// Lays out [elements] with can-grow push-down.
  ///
  /// An element moves down by the largest (shift + growth) of the elements
  /// that end above its top edge, so grown text never overlaps what follows.
  _Box _renderElements(
    List<ReportElement> elements,
    ReportScope scope,
    ReportBandKind kind, {
    required double baseHeight,
    double dy = 0,
  }) {
    final List<ReportElement> visible = <ReportElement>[
      for (final ReportElement e in elements)
        if (_visible(e.visibleWhen, _in(e, scope))) e,
    ];
    final int n = visible.length;
    final List<int> order = List<int>.generate(n, (int i) => i)
      ..sort((int a, int b) {
        final int c = visible[a].y.compareTo(visible[b].y);
        return c != 0 ? c : a - b;
      });
    final Float64List tops = Float64List(n);
    final Float64List bottoms = Float64List(n);
    final Float64List growth = Float64List(n);
    final Float64List shift = Float64List(n);
    final List<_Box?> boxes = List<_Box?>.filled(n, null);
    var designBottom = 0.0;
    var finalBottom = 0.0;
    for (int k = 0; k < n; k++) {
      final int i = order[k];
      final ReportElement e = visible[i];
      final double top = e.y + dy;
      final _Box box = _renderElement(e, _in(e, scope), kind);
      var s = 0.0;
      for (int m = 0; m < k; m++) {
        final int j = order[m];
        if (e.overhang || visible[j].overhang) {
          continue;
        }
        if (bottoms[j] <= top + ReportGenerator._eps) {
          final double cand = shift[j] + growth[j];
          if (cand > s) {
            s = cand;
          }
        }
      }
      tops[i] = top;
      bottoms[i] = top + e.height;
      growth[i] = box.height - e.height;
      shift[i] = s;
      boxes[i] = box;
      if (e.overhang) {
        continue;
      }
      if (top + e.height > designBottom) {
        designBottom = top + e.height;
      }
      final double fb = top + s + box.height;
      if (fb > finalBottom) {
        finalBottom = fb;
      }
    }
    for (int i = 0; i < n; i++) {
      final ReportElement e = visible[i];
      final _Box Function(double)? resize = boxes[i]!.resize;
      if (resize == null ||
          !switch (e) {
            ReportTextElement(:final bool stretch) => stretch,
            ReportWordElement(:final bool stretch) => stretch,
            ReportShapeElement(:final bool stretch) => stretch,
            _ => false,
          }) {
        continue;
      }
      // To the lowest end in the band, or to what is below the element.
      var bottom = finalBottom;
      for (int j = 0; j < n; j++) {
        final ReportElement o = visible[j];
        if (j != i &&
            tops[j] >= bottoms[i] - ReportGenerator._eps &&
            o.x < e.x + e.width - ReportGenerator._eps &&
            o.x + o.width > e.x + ReportGenerator._eps) {
          bottom = math.min(bottom, bottoms[i] + shift[j]);
        }
      }
      final double tall = bottom - tops[i] - shift[i];
      if (tall > boxes[i]!.height + ReportGenerator._eps) {
        boxes[i] = resize(tall);
      }
    }
    final double pad = baseHeight - designBottom;
    var height = baseHeight;
    final double needed = finalBottom + (pad > 0 ? pad : 0);
    if (needed > height ||
        // Without its document, a band does not keep the space for it.
        <int>[for (int i = 0; i < n; i++) i].any(
          (int i) => visible[i] is ReportWordElement && growth[i] < 0,
        )) {
      height = needed;
    }
    // Paint in document order (z-order); flow items follow reading order.
    final List<ReportPrimitive> out = <ReportPrimitive>[
      for (int i = 0; i < n; i++)
        for (final ReportPrimitive p in boxes[i]!.primitives)
          _move(p, 0, tops[i] + shift[i]),
    ];
    final List<ReportFlowItem> flow = <ReportFlowItem>[
      for (final int i in order)
        for (final ReportFlowItem item in boxes[i]!.flow)
          _moveItem(item, tops[i] + shift[i]),
    ];
    return _Box(
      out,
      height < 0 ? 0 : height,
      flow: _inheritBackdrops(out, flow),
      breaks: <double>[
        for (int i = 0; i < n; i++)
          for (final double y in boxes[i]!.breaks) y + tops[i] + shift[i],
      ]..sort(),
    );
  }

  /// Flow exporters drop free-standing shapes, so transparent text sitting
  /// on a filled shape takes the smallest such fill as its own background
  /// (white heading text on a colored banner stays readable).
  static List<ReportFlowItem> _inheritBackdrops(
    List<ReportPrimitive> primitives,
    List<ReportFlowItem> flow,
  ) {
    final List<ReportRectPrimitive> fills = <ReportRectPrimitive>[
      for (final ReportPrimitive p in primitives)
        if (p is ReportRectPrimitive && (p.fill?.alpha ?? 0) > 0) p,
    ];
    if (fills.isEmpty) {
      return flow;
    }
    return <ReportFlowItem>[
      for (final ReportFlowItem item in flow)
        if (item is ReportFlowText && item.background == null)
          _withBackdrop(item, fills)
        else
          item,
    ];
  }

  static ReportFlowText _withBackdrop(
    ReportFlowText item,
    List<ReportRectPrimitive> fills,
  ) {
    final double cx = item.rect.left + item.rect.width / 2;
    final double cy = item.rect.top + item.rect.height / 2;
    ReportRectPrimitive? best;
    for (final ReportRectPrimitive f in fills) {
      if (f.elementId == item.elementId || !f.bounds.contains(cx, cy)) {
        continue;
      }
      if (best == null ||
          f.bounds.width * f.bounds.height <
              best.bounds.width * best.bounds.height) {
        best = f;
      }
    }
    if (best == null) {
      return item;
    }
    return ReportFlowText(
      elementId: item.elementId,
      rect: item.rect,
      text: item.text,
      value: item.value,
      format: item.format,
      font: item.font,
      color: item.color,
      align: item.align,
      rtl: item.rtl,
      underline: item.underline,
      background: best.fill,
      spans: item.spans,
      rotation: item.rotation,
    );
  }

  static ReportFlowItem _moveItem(
    ReportFlowItem item,
    double dy, {
    double dx = 0,
  }) {
    final ReportRect r = item.rect.translate(dx, dy);
    return switch (item) {
      ReportFlowText() => ReportFlowText(
        elementId: item.elementId,
        rect: r,
        text: item.text,
        value: item.value,
        format: item.format,
        font: item.font,
        color: item.color,
        align: item.align,
        rtl: item.rtl,
        underline: item.underline,
        background: item.background,
        spans: item.spans,
        rotation: item.rotation,
      ),
      ReportFlowImage() => ReportFlowImage(
        elementId: item.elementId,
        rect: r,
        bytes: item.bytes,
      ),
      ReportFlowRule() => ReportFlowRule(
        elementId: item.elementId,
        rect: r,
        color: item.color,
        width: item.width,
      ),
      ReportFlowTableBlock() => ReportFlowTableBlock(
        elementId: item.elementId,
        rect: r,
        rows: item.rows,
      ),
      ReportFlowChart() => ReportFlowChart(
        elementId: item.elementId,
        rect: r,
        data: item.data,
      ),
    };
  }

  /// Primitives of one element relative to its own top (y = 0).
  _Box _renderElement(ReportElement e, ReportScope scope, ReportBandKind kind) {
    final double x = t.elementLeft(e.x, e.width);
    return switch (e) {
      ReportTextElement() => _textElement(e, x, scope, kind),
      ReportImageElement() => _imageElement(e, x, scope, kind),
      ReportWordElement() => _wordElement(e, x, scope, kind),
      ReportBarcodeElement() => _barcodeElement(e, x, scope, kind),
      ReportShapeElement() => _shapeElement(e, x, scope, kind),
      ReportTableElement() => _inlineTable(e, scope, kind),
      ReportChartElement() => _chartElement(e, x, scope, kind),
      ReportCrosstabElement() => _crosstabElement(e, scope, kind),
      ReportSubreportElement() => _subreportElement(e, x, scope),
    };
  }

  _Box _crosstabElement(
    ReportCrosstabElement e,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final String? set = _nonEmpty(e.dataSet);
    final List<ReportValue> rows = set == null
        ? (scope.aggregateRows ?? const <ReportValue>[])
        : _datasetRows(set, scope);
    final List<String> rowKeys = <String>[];
    final List<String> colKeys = <String>[];
    final Map<String, Map<String, List<double>>> grid =
        <String, Map<String, List<double>>>{};
    for (int i = 0; i < rows.length; i++) {
      final ReportScope rs = scope.copyWith(row: rows[i], rowIndex: i);
      final String rowKey = e.rowField.trim().isEmpty
          ? ''
          : g.engine.formatter.display(_evaluate(e.rowField, rs));
      final String colKey = e.columnField.trim().isEmpty
          ? ''
          : g.engine.formatter.display(_evaluate(e.columnField, rs));
      final double value = e.valueField.trim().isEmpty
          ? 0
          : _evaluate(e.valueField, rs).asNumber?.toDouble() ?? 0;
      if (!grid.containsKey(rowKey)) {
        rowKeys.add(rowKey);
        grid[rowKey] = <String, List<double>>{};
      }
      final Map<String, List<double>> cols = grid[rowKey]!;
      if (!cols.containsKey(colKey) && !colKeys.contains(colKey)) {
        colKeys.add(colKey);
      }
      (cols[colKey] ??= <double>[]).add(value);
    }
    final int cap = e.maxColumns < 1 ? 1 : e.maxColumns;
    if (colKeys.length > cap) {
      warnings.add(
        'Crosstab kept $cap of ${colKeys.length} columns',
      );
      colKeys.removeRange(cap, colKeys.length);
    }
    final int n = colKeys.length + 1;
    final double width = e.width > 0 ? e.width : 72.0 * n;
    final ReportTableElement table = ReportTableElement(
      x: e.x,
      y: e.y,
      width: width,
      height: e.height,
      fontSize: e.fontSize,
      headerBold: e.headerBold,
      columns: <ReportTableColumn>[
        for (int i = 0; i < n; i++)
          ReportTableColumn(header: i == 0 ? '' : colKeys[i - 1]),
      ],
    );
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    var y = 0.0;
    void add(_Box b) {
      for (final ReportPrimitive p in b.primitives) {
        out.add(_move(p, 0, y));
      }
      y += b.height;
    }

    add(_tableHeader(table, scope, ReportBand(kind: kind)));
    for (final String rowKey in rowKeys) {
      final Map<String, List<double>> cols =
          grid[rowKey] ?? <String, List<double>>{};
      add(
        _tableBodyRow(
          table,
          <ReportTableCell>[
            ReportTableCell(text: rowKey),
            for (final String col in colKeys)
              ReportTableCell(
                text: g.engine.formatter.display(
                  ReportNumber(_combine(e.aggregate, cols[col] ?? <double>[])),
                ),
              ),
          ],
          scope,
          ReportBand(kind: kind),
          stripe: false,
          minHeight: e.fontSize + 6,
        ),
      );
    }
    return _Box(out, y == 0 ? e.height : y);
  }

  double _combine(ReportChartAggregate aggregate, List<double> values) {
    if (values.isEmpty) {
      return 0;
    }
    switch (aggregate) {
      case ReportChartAggregate.sum:
        return values.fold<double>(0, (double a, double b) => a + b);
      case ReportChartAggregate.avg:
        return values.fold<double>(0, (double a, double b) => a + b) /
            values.length;
      case ReportChartAggregate.count:
        return values.length.toDouble();
      case ReportChartAggregate.min:
        return values.reduce((double a, double b) => a < b ? a : b);
      case ReportChartAggregate.max:
        return values.reduce((double a, double b) => a > b ? a : b);
      case ReportChartAggregate.first:
        return values.first;
      case ReportChartAggregate.last:
        return values.last;
    }
  }

  /// Templates of the subreports by name; null when one cannot be read.
  final Map<String, ReportTemplate?> _subreports = <String, ReportTemplate?>{};

  _Box _subreportElement(
    ReportSubreportElement e,
    double x,
    ReportScope scope,
  ) {
    final String name = e.templateName.trim();
    final String? xml = t.subreports[name];
    if (xml == null || xml.isEmpty) {
      warnings.add('Missing subreport "$name"');
      return _Box(const <ReportPrimitive>[], 0);
    }
    if (g._within.contains(name)) {
      warnings.add('Subreport "$name" refers to itself');
      return _Box(const <ReportPrimitive>[], 0);
    }
    final ReportTemplate? child = _subreports.putIfAbsent(name, () {
      final ReportParseResult parsed = QudsReportXmlParser().parse(xml);
      return parsed.readable
          ? (parsed.template..subreports.addAll(t.subreports))
          : null;
    });
    if (child == null) {
      warnings.add('Subreport "$name" has errors');
      return _Box(const <ReportPrimitive>[], 0);
    }
    try {
      final ReportScope at = _pageScope(scope);
      final ReportGenerator inner =
          ReportGenerator(
              template: child,
              engine: g.engine,
              shaper: g.shaper,
              images: g.images,
              shapes: g.shapes,
              documents: g.documents,
              now: g.now,
              userName: g.userName,
              variableOverrides: <String, ReportValue>{
                for (final ReportVariable v in t.variables)
                  if (!child.variables.any(
                    (ReportVariable c) => c.name == v.name,
                  ))
                    v.name: _evaluate('Variables.${v.name}', scope),
                ...g.variableOverrides,
              },
              strict: g.strict,
              imageLoader: g._load,
            )
            .._host = at
            .._hostScript = child.script.trim().isEmpty ? script : null
            .._within = <String>{...g._within, name};
      final _Flow strip = _Flow(inner, _subreportData(e, scope), totalPages)
        ..run();
      warnings.addAll(strip.warnings);
      final double left = x - child.margins.left;
      return _Box(
        <ReportPrimitive>[
          for (final ReportPrimitive p in strip.pages.single.primitives)
            _move(p, left, -child.margins.top),
        ],
        strip._cursor - child.margins.top,
        flow: _stripItems(strip.entries, child, left),
        breaks: strip.breaks,
      );
    } on ReportExpressionException {
      rethrow;
    } on Object catch (err) {
      warnings.add('Subreport "$name" failed: $err');
      return _Box(const <ReportPrimitive>[], 0);
    }
  }

  /// What a subreport printed, one under another, for flow exporters.
  static List<ReportFlowItem> _stripItems(
    List<ReportFlowEntry> entries,
    ReportTemplate child,
    double left,
  ) {
    final List<ReportFlowItem> out = <ReportFlowItem>[];
    var y = 0.0;
    for (int i = 0; i < entries.length; i++) {
      switch (entries[i]) {
        case ReportFlowBand(
          :final double height,
          :final List<ReportFlowItem> items,
        ):
          for (final ReportFlowItem item in items) {
            out.add(_moveItem(item, y, dx: left));
          }
          y += height;
        case final ReportFlowTableRow first:
          final List<ReportFlowTableRow> rows = <ReportFlowTableRow>[first];
          var height = first.height;
          while (i + 1 < entries.length) {
            final ReportFlowEntry next = entries[i + 1];
            if (next is! ReportFlowTableRow ||
                next.table.id != first.table.id ||
                next.header) {
              break;
            }
            rows.add(next);
            height += next.height;
            i++;
          }
          final double width = first.columnWidths.fold(
            0,
            (double a, double b) => a + b,
          );
          out.add(
            ReportFlowTableBlock(
              elementId: first.table.id,
              rect: ReportRect(
                left + child.elementLeft(first.table.x, width),
                y,
                width,
                height,
              ),
              rows: rows,
            ),
          );
          y += height;
      }
    }
    return out;
  }

  ReportRecord _subreportData(ReportSubreportElement e, ReportScope scope) {
    final String? set = _nonEmpty(e.dataSet);
    if (set == null) {
      final ReportValue? row = scope.row;
      if (row is ReportRecord) {
        return row;
      }
      return scope.data;
    }
    final ReportValue value = _evaluate(set, scope);
    if (value is ReportRecord) {
      return value;
    }
    if (value is ReportList) {
      return ReportRecord(<String, ReportValue>{'items': value});
    }
    return ReportRecord(<String, ReportValue>{
      'items': ReportList(<ReportValue>[value]),
    });
  }

  ReportFontSpec _font(ReportTextStyle style) => ReportFontSpec(
    family: style.fontFamily ?? t.defaultFont,
    size: style.fontSize ?? t.defaultFontSize,
    bold: style.bold ?? false,
    italic: style.italic ?? false,
  );

  bool _rtl(ReportTextDirection d) => switch (d) {
    ReportTextDirection.rtl => true,
    ReportTextDirection.ltr => false,
    ReportTextDirection.auto => t.isRtl,
  };

  static ReportTextAlign _physical(
    ReportTextAlign a, {
    required bool rtl,
  }) => switch (a) {
    ReportTextAlign.start => rtl ? ReportTextAlign.right : ReportTextAlign.left,
    ReportTextAlign.end => rtl ? ReportTextAlign.left : ReportTextAlign.right,
    _ => a,
  };

  /// Background and border of an element.
  List<ReportPrimitive> _frame(
    ReportElement e,
    ReportRect r,
    ReportBandKind kind, {
    String? background,
    String? borderColor,
    double borderWidth = 0,
    Set<ReportBorderSide> sides = const <ReportBorderSide>{},
  }) {
    final ReportColor? fill = background == null
        ? null
        : t.resolveColor(background, ReportColor.transparent);
    final ReportColor? stroke = borderWidth > 0 && sides.isNotEmpty
        ? t.resolveColor(borderColor, t.textColor)
        : null;
    final bool all = sides.length == ReportBorderSide.values.length;
    if (fill == null && stroke == null) {
      return const <ReportPrimitive>[];
    }
    // Lines are as thick and in the same place as those of a whole border,
    // and a page break cuts them in the same way.
    ReportRectPrimitive line(double x, double y, double w, double h) =>
        ReportRectPrimitive(
          bounds: ReportRect(
            x - borderWidth / 2,
            y - borderWidth / 2,
            w + borderWidth,
            h + borderWidth,
          ),
          elementId: e.id,
          band: kind,
          fill: stroke,
        );
    return <ReportPrimitive>[
      if (fill != null || all)
        ReportRectPrimitive(
          bounds: r,
          elementId: e.id,
          band: kind,
          fill: fill,
          stroke: all ? stroke : null,
          strokeWidth: borderWidth,
        ),
      if (stroke != null && !all)
        for (final ReportBorderSide side in sides)
          switch (side) {
            ReportBorderSide.top => line(r.left, r.top, r.width, 0),
            ReportBorderSide.bottom => line(r.left, r.bottom, r.width, 0),
            _ => line(
              (side == ReportBorderSide.left) != t.mirrored ? r.left : r.right,
              r.top,
              0,
              r.height,
            ),
          },
    ];
  }

  /// Text of [e] in several formats, as one paragraph.
  _Box _richText(
    ReportTextElement e,
    double x,
    ReportBandKind kind,
    List<ReportFlowSpan> spans,
  ) {
    final bool rtl = _rtl(e.direction);
    final ReportTextAlign align = _physical(e.align, rtl: rtl);
    final String text = spans.map((ReportFlowSpan s) => s.text).join();
    final double inner = math.max(1, e.width - 2 * e.padding);
    final ReportParagraph paragraph = ReportParagraph.layout(
      spans,
      shaper: g.shaper,
      maxWidth: inner,
      align: align,
      rtl: rtl,
      wrap: e.wordWrap,
      lineSpacing: e.lineSpacing,
    );
    final double need = paragraph.height + 2 * e.padding;
    var h = e.height;
    if ((e.canGrow && need > h) || (e.canShrink && need < h)) {
      h = need;
    }
    _Box build(double h) {
      final double slack = math.max(0, h - need);
      final double top =
          e.padding +
          switch (e.verticalAlign) {
            ReportVerticalAlign.top => 0,
            ReportVerticalAlign.middle => slack / 2,
            ReportVerticalAlign.bottom => slack,
          };
      final double left = x + e.padding;
      final List<ReportPrimitive> out = _frame(
        e,
        ReportRect(x, 0, e.width, h),
        kind,
        background: e.background,
        borderColor: e.borderColor,
        borderWidth: e.borderWidth,
        sides: e.borderSides,
      ).toList();
      if (e.editable) {
        out.add(_textField(e, x, h, text, align, kind));
      }
      for (final ReportParagraphPiece p in paragraph.pieces) {
        // What does not fit in the box is cut at its edges.
        final double l = math.max(x, left + p.left);
        final double r = math.min(x + e.width, left + p.left + p.width);
        final double y = top + p.lineTop;
        final double bottom = math.min(math.max(h, need), top + p.lineBottom);
        final double end = need > h + 0.5 ? math.min(h, bottom) : bottom;
        if (r <= l || end <= y) {
          continue;
        }
        out.add(
          ReportTextPrimitive(
            bounds: ReportRect(l, y, r - l, end - y),
            elementId: e.id,
            band: kind,
            text: p.text,
            shaped: p.shaped,
            contentRect: ReportRect(
              left + p.left,
              top + p.top,
              r - left - p.left,
              math.min(p.shaped.height, end - top - p.top),
            ),
            font: p.span.font,
            color: p.span.color,
            align: ReportTextAlign.left,
            verticalAlign: ReportVerticalAlign.top,
            rtl: rtl,
            underline: p.span.underline,
            link: p.span.link,
            whole: true,
          ),
        );
      }
      return _Box(
        out,
        h,
        resize: build,
        flow: <ReportFlowItem>[
          ReportFlowText(
            elementId: e.id,
            rect: ReportRect(x, 0, e.width, h),
            text: text,
            value: ReportText(text),
            format: null,
            font: _font(e.style),
            color: t.resolveColor(e.style.color, t.textColor),
            align: align,
            rtl: rtl,
            underline: e.style.underline ?? false,
            background: e.background == null
                ? null
                : t.resolveColor(e.background, ReportColor.transparent),
            spans: spans,
          ),
        ],
      );
    }

    return build(h);
  }

  /// Text of [e] in pieces of one format, or null when it has only one.
  List<ReportFlowSpan>? _spans(ReportTextElement e, ReportScope scope) {
    if (e.runs.isEmpty && !e.markup) {
      return null;
    }
    final List<ReportFlowSpan> out = <ReportFlowSpan>[];
    var tags = false;
    void add(ReportTextRun run, String text) {
      final List<ReportMarkupPiece>? marked = e.markup
          ? reportMarkup(text)
          : null;
      tags = tags || marked != null;
      for (final ReportMarkupPiece p
          in marked ??
              <ReportMarkupPiece>[
                (text: text, bold: false, italic: false, underline: false),
              ]) {
        if (p.text.isEmpty) {
          continue;
        }
        out.add(
          ReportFlowSpan(
            text: p.text,
            font: ReportFontSpec(
              family: e.style.fontFamily ?? t.defaultFont,
              size: run.fontSize ?? e.style.fontSize ?? t.defaultFontSize,
              bold: p.bold || (run.bold ?? e.style.bold ?? false),
              italic: p.italic || (run.italic ?? e.style.italic ?? false),
            ),
            color: t.resolveColor(run.color ?? e.style.color, t.textColor),
            underline:
                p.underline || (run.underline ?? e.style.underline ?? false),
            link: run.link,
          ),
        );
      }
    }

    if (e.runs.isEmpty) {
      add(
        ReportTextRun(),
        _textValue(e.text, scope, e.format, hideZeros: e.hideZeros).text,
      );
      return tags ? out : null;
    }
    for (final ReportTextRun run in e.runs) {
      add(
        run,
        _textValue(run.text, scope, null, hideZeros: e.hideZeros).text,
      );
    }
    return out;
  }

  /// Whether [text] is that of the row above, and so [e] does not print it.
  bool _repeated(ReportTextElement e, String text) {
    if (!e.hideRepeated) {
      return false;
    }
    final String key = '${e.id}@${_columnOf[e]?.index ?? ''}';
    final bool same = _above[key] == text;
    _above[key] = text;
    return same;
  }

  _Box _textElement(
    ReportTextElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final List<ReportFlowSpan>? spans = _spans(e, scope);
    ({String text, ReportValue value}) tv;
    if (spans == null) {
      tv = _textValue(e.text, scope, e.format, hideZeros: e.hideZeros);
    } else {
      final String joined = spans.map((ReportFlowSpan s) => s.text).join();
      tv = (text: joined, value: ReportText(joined));
    }
    if (_repeated(e, tv.text)) {
      tv = (text: '', value: ReportNull.instance);
    } else if (spans != null && spans.isNotEmpty && e.rotation == 0) {
      return _richText(e, x, kind, spans);
    }
    final String text = tv.text;
    final ReportFontSpec font = _font(e.style);
    final bool rtl = _rtl(e.direction);
    final ReportTextAlign align = _physical(e.align, rtl: rtl);
    ReportShapedText shape(double width) => g.shaper.shape(
      text,
      font,
      maxWidth: width - 2 * e.padding,
      rtl: rtl,
      wrap: e.wordWrap,
      justify: align == ReportTextAlign.justify,
      lineSpacing: e.lineSpacing,
    );
    if (e.rotation % 180 != 0) {
      _Box turned(double h) => _textBox(
        e,
        x,
        h,
        kind,
        tv,
        shape(h),
        font,
        align,
        rtl: rtl,
        resize: turned,
      );
      return turned(e.height);
    }
    final ReportShapedText shaped = shape(e.width);
    final double need = shaped.height + 2 * e.padding;
    var h = e.height;
    if ((e.canGrow && need > h) || (e.canShrink && need < h)) {
      h = need;
    }
    return _textBox(e, x, h, kind, tv, shaped, font, align, rtl: rtl);
  }

  _Box _textBox(
    ReportTextElement e,
    double x,
    double h,
    ReportBandKind kind,
    ({String text, ReportValue value}) tv,
    ReportShapedText shaped,
    ReportFontSpec font,
    ReportTextAlign align, {
    required bool rtl,
    _Box Function(double h)? resize,
  }) {
    final String text = tv.text;
    final ReportRect bounds = ReportRect(x, 0, e.width, h);
    final ReportRect straight = bounds.straight(e.rotation);
    final ReportColor? fill = e.background == null
        ? null
        : t.resolveColor(e.background, ReportColor.transparent);
    final List<ReportPrimitive> out = _frame(
      e,
      bounds,
      kind,
      background: e.background,
      borderColor: e.borderColor,
      borderWidth: e.borderWidth,
      sides: e.borderSides,
    ).toList();
    if (e.editable && e.rotation == 0) {
      out.add(_textField(e, x, h, text, align, kind));
    }
    if (text.isNotEmpty) {
      out.add(
        ReportTextPrimitive(
          bounds: bounds,
          elementId: e.id,
          band: kind,
          text: text,
          shaped: shaped,
          contentRect: ReportRect(
            straight.left + e.padding,
            straight.top + e.padding,
            math.max(0, straight.width - 2 * e.padding),
            math.max(0, straight.height - 2 * e.padding),
          ),
          font: font,
          color: t.resolveColor(e.style.color, t.textColor),
          align: align,
          verticalAlign: e.verticalAlign,
          rtl: rtl,
          underline: e.style.underline ?? false,
          whole: e.rotation != 0,
          rotation: e.rotation,
        ),
      );
    }
    return _Box(
      out,
      h,
      resize:
          resize ??
          (double h) =>
              _textBox(e, x, h, kind, tv, shaped, font, align, rtl: rtl),
      flow: <ReportFlowItem>[
        ReportFlowText(
          elementId: e.id,
          rect: bounds,
          text: text,
          value: tv.value,
          format: e.format,
          font: font,
          color: t.resolveColor(e.style.color, t.textColor),
          align: align,
          rtl: rtl,
          underline: e.style.underline ?? false,
          background: fill,
          rotation: e.rotation,
        ),
      ],
    );
  }

  _Box _imageElement(
    ReportImageElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final ReportRect bounds = ReportRect(x, 0, e.width, e.height);
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    if (e.background != null) {
      out.add(
        ReportRectPrimitive(
          bounds: bounds,
          elementId: e.id,
          band: kind,
          fill: t.resolveColor(e.background, ReportColor.transparent),
        ),
      );
    }
    final Uint8List? bytes = _imageBytes(e.source, scope);
    final List<ReportFlowItem> flow = <ReportFlowItem>[];
    if (bytes != null) {
      final ImageSize? size = ImageFit.readSize(bytes);
      if (size == null || size.widthPx <= 0 || size.heightPx <= 0) {
        warnings.add(
          'Image ${e.displayName}: unsupported format (PNG/JPEG only)',
        );
      } else {
        flow.add(ReportFlowImage(elementId: e.id, rect: bounds, bytes: bytes));
        out.add(
          ReportImagePrimitive(
            bounds: bounds,
            elementId: e.id,
            band: kind,
            bytes: bytes,
            imageRect: _fit(bounds, size, e.fit),
          ),
        );
      }
    } else if (e.source.trim().isNotEmpty) {
      warnings.add('Image ${e.displayName}: source "${e.source}" not found');
    }
    out.addAll(
      _frame(
        e,
        bounds,
        kind,
        borderColor: e.borderColor,
        borderWidth: e.borderWidth,
        sides: e.borderSides,
      ),
    );
    return _Box(out, e.height, flow: flow);
  }

  _Box _wordElement(
    ReportWordElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    ReportWordContent? content;
    final Uint8List? bytes = _sourceBytes(e.source, scope, g.documents);
    if (bytes != null) {
      final double inner = e.width - 2 * e.padding;
      try {
        content = ReportWordContent.layout(
          bytes,
          width: inner < 10 ? 10 : inner,
          shaper: g.shaper,
          // The data cannot run expressions of its own.
          evaluate: g.documents.values.any((Uint8List d) => identical(d, bytes))
              ? (String s) => _text(s, scope, null)
              : null,
          elementId: e.id,
          band: kind,
        );
      } on ReportWordException {
        warnings.add('${e.displayName}: not a Word document (.docx or .rtf)');
      }
      for (final String left in content?.warnings ?? const <String>[]) {
        warnings.add('${e.displayName}: $left is not printed');
      }
    } else if (e.source.contains('{{')) {
      final ReportValue v = _value(e.source, scope, null);
      final String text = v is ReportText ? v.value.trim() : '';
      if (v is! ReportText && v is! ReportNull) {
        warnings.add('${e.displayName}: not a Word document (.docx or .rtf)');
      } else if (text.isNotEmpty) {
        // Old records may still have plain text.
        return _renderElement(
          ReportTextElement(
            id: e.id,
            name: e.name,
            x: e.x,
            y: e.y,
            width: e.width,
            height: e.height,
            text: e.source,
            canGrow: e.canGrow,
            canShrink: e.canShrink,
            padding: e.padding,
            borderColor: e.borderColor,
            borderWidth: e.borderWidth,
            borderSides: e.borderSides,
            background: e.background,
          ),
          scope,
          kind,
        );
      }
    } else if (e.source.trim().isNotEmpty) {
      warnings.add('${e.displayName}: source "${e.source}" not found');
    }
    final double need = (content?.height ?? 0) + 2 * e.padding;
    var h = e.height;
    if ((e.canGrow && need > h) || (e.canShrink && need < h)) {
      h = need;
    }
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    final double limit = h - 2 * e.padding + 0.5;
    var cut = false;
    for (final ReportPrimitive p
        in content?.primitives ?? const <ReportPrimitive>[]) {
      if (p.bounds.bottom <= limit) {
        out.add(_move(p, x + e.padding, e.padding));
      } else {
        cut = true;
      }
    }
    if (cut) {
      warnings.add('${e.displayName}: the document does not fit');
    }
    final List<ReportFlowItem> flow = <ReportFlowItem>[
      for (final ReportFlowItem i in content?.flow ?? const <ReportFlowItem>[])
        _moveItem(i, e.padding, dx: x + e.padding),
    ];
    _Box build(double h) => _Box(
      <ReportPrimitive>[
        ..._frame(
          e,
          ReportRect(x, 0, e.width, h),
          kind,
          background: e.background,
          borderColor: e.borderColor,
          borderWidth: e.borderWidth,
          sides: e.borderSides,
        ),
        ...out,
      ],
      h,
      resize: build,
      flow: flow,
    );
    return build(h);
  }

  static ReportRect _fit(ReportRect box, ImageSize size, ReportImageFit fit) {
    final double iw = size.widthPx.toDouble();
    final double ih = size.heightPx.toDouble();
    switch (fit) {
      case ReportImageFit.fill:
        return box;
      case ReportImageFit.none:
        final double w = iw * 0.75;
        final double h = ih * 0.75;
        return ReportRect(
          box.left + (box.width - w) / 2,
          box.top + (box.height - h) / 2,
          w,
          h,
        );
      case ReportImageFit.contain:
      case ReportImageFit.cover:
        final double sx = box.width / iw;
        final double sy = box.height / ih;
        final double s = fit == ReportImageFit.contain
            ? (sx < sy ? sx : sy)
            : (sx > sy ? sx : sy);
        final double w = iw * s;
        final double h = ih * s;
        return ReportRect(
          box.left + (box.width - w) / 2,
          box.top + (box.height - h) / 2,
          w,
          h,
        );
    }
  }

  Uint8List? _imageBytes(String source, ReportScope scope) =>
      _sourceBytes(source, scope, g.images);

  /// Bytes that [source] names in [named], or that it reads from the data.
  Uint8List? _sourceBytes(
    String source,
    ReportScope scope,
    Map<String, Uint8List> named,
  ) {
    final String raw = source.trim();
    if (raw.isEmpty) {
      return null;
    }
    final ReportValue v = raw.contains('{{')
        ? _value(raw, scope, null)
        : ReportText(raw);
    if (v is ReportBinary) {
      return v.bytes;
    }
    final String s = v.displayText.trim();
    if (s.isEmpty) {
      return null;
    }
    if (identical(named, g.documents) && s.startsWith(r'{\rtf')) {
      return ReportWordContent.rtfBytes(s);
    }
    final Uint8List? stored = named[s];
    if (stored != null) {
      return stored;
    }
    if (s.startsWith('data:')) {
      final int comma = s.indexOf(',');
      if (comma < 0 || !s.substring(0, comma).contains(';base64')) {
        return null;
      }
      return _decodeBase64(s.substring(comma + 1));
    }
    final Uint8List? decoded = _decodeBase64(s);
    if (decoded != null &&
        (ImageFit.readSize(decoded) != null ||
            ReportWordContent.isDocument(decoded))) {
      return decoded;
    }
    return identical(named, g.images) && s.length < 1024 ? g._load(s) : null;
  }

  static Uint8List? _decodeBase64(String s) {
    try {
      return base64.decode(s.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return null;
    }
  }

  _Box _barcodeElement(
    ReportBarcodeElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final String raw = _text(e.data, scope, null);
    // What a reader of the code gives.
    final String text = switch (e.symbology) {
      ReportBarcodeType.code39 => Code39Encoder.normalize(raw),
      ReportBarcodeType.gs1128 ||
      ReportBarcodeType.gs1DataMatrix => Gs1128Encoder.normalize(raw),
      _ => raw,
    };
    final ReportRect bounds = ReportRect(x, 0, e.width, e.height);
    final ReportColor color = t.resolveColor(e.color, ReportColor.black);
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    if (e.background != null) {
      out.add(
        ReportRectPrimitive(
          bounds: bounds,
          elementId: e.id,
          band: kind,
          fill: t.resolveColor(e.background, ReportColor.white),
        ),
      );
    }
    if (text.isEmpty) {
      return _Box(out, e.height);
    }
    final List<ReportFlowItem> flow = <ReportFlowItem>[];
    try {
      if (e.symbology.isMatrix) {
        final List<List<bool>> matrix = encodeReportMatrix(e.symbology, text);
        out.add(
          ReportBarcodePrimitive(
            bounds: bounds,
            elementId: e.id,
            band: kind,
            symbology: e.symbology,
            color: color,
            matrix: matrix,
            rotation: e.rotation,
          ),
        );
        flow.add(
          ReportFlowImage(
            elementId: e.id,
            rect: bounds,
            bytes: encodeMatrixPng(matrix),
          ),
        );
        return _Box(out, e.height, flow: flow);
      }
      final List<bool> modules = encodeReportBarcode(e.symbology, text);
      final ReportFontSpec font = ReportFontSpec(
        family: t.defaultFont,
        size: e.fontSize,
      );
      final ReportRect straight = bounds.straight(e.rotation);
      final ReportShapedText? label = e.showText
          ? g.shaper.shape(
              text.replaceAll(Gs1128Encoder.separator, ''),
              font,
              maxWidth: straight.width,
              rtl: false,
              wrap: false,
            )
          : null;
      final double labelH = label == null ? 0 : label.lineHeight;
      final double barH = straight.height - labelH > 4
          ? straight.height - labelH
          : straight.height;
      final ReportRect bars = bounds.turn(
        ReportRect(straight.left, straight.top, straight.width, barH),
        e.rotation,
      );
      out.add(
        ReportBarcodePrimitive(
          bounds: bars,
          elementId: e.id,
          band: kind,
          symbology: e.symbology,
          color: color,
          modules: modules,
          rotation: e.rotation,
        ),
      );
      flow.add(
        ReportFlowImage(
          elementId: e.id,
          rect: bars,
          bytes: encodeBarcodePng(modules, upright: e.rotation % 180 != 0),
        ),
      );
      if (label != null && barH < straight.height) {
        final ReportRect below = ReportRect(
          straight.left,
          straight.top + barH,
          straight.width,
          labelH,
        );
        final ReportRect turned = bounds.turn(below, e.rotation);
        out.add(
          ReportTextPrimitive(
            bounds: turned,
            elementId: e.id,
            band: kind,
            text: text,
            shaped: label,
            contentRect: turned.straight(e.rotation),
            font: font,
            color: color,
            align: ReportTextAlign.center,
            verticalAlign: ReportVerticalAlign.top,
            rtl: false,
            whole: e.rotation != 0,
            rotation: e.rotation,
          ),
        );
      }
    } on ArgumentError catch (err) {
      warnings.add('Barcode ${e.displayName}: ${err.message}');
    }
    return _Box(out, e.height, flow: flow);
  }

  _Box _shapeElement(
    ReportShapeElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final _Box box = _shapeBox(e, x, e.height, scope, kind);
    if (e.isCheckBox || e.kind == ReportShapeKind.line && e.width > 0.5) {
      return box;
    }
    return _Box(
      box.primitives,
      box.height,
      flow: box.flow,
      resize: (double h) => _shapeBox(e, x, h, scope, kind),
    );
  }

  _Box _shapeBox(
    ReportShapeElement e,
    double x,
    double height,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final ReportColor stroke = t.resolveColor(e.strokeColor, t.textColor);
    final bool twice = e.lineStyle == ReportLineStyle.double;
    if (e.kind == ReportShapeKind.line) {
      final bool rising = t.mirrored ? !e.rising : e.rising;
      final double y1 = rising ? height : 0;
      final double y2 = rising ? 0 : height;
      ReportLinePrimitive line(double dx, double dy) => ReportLinePrimitive(
        bounds: ReportRect(x + dx, dy, e.width, height),
        elementId: e.id,
        band: kind,
        x1: x + dx,
        y1: y1 + dy,
        x2: x + e.width + dx,
        y2: y2 + dy,
        color: stroke,
        width: e.strokeWidth,
        lineStyle: twice ? ReportLineStyle.solid : e.lineStyle,
      );
      // Each one as far as its width from where a single line would be.
      final double length = math.sqrt(e.width * e.width + height * height);
      final double off = length == 0 ? 0 : e.strokeWidth / length;
      final double dx = (y1 - y2) * off;
      final double dy = e.width * off;
      return _Box(
        <ReportPrimitive>[
          if (twice) ...<ReportPrimitive>[
            line(-dx, -dy),
            line(dx, dy),
          ] else
            line(0, 0),
        ],
        height,
        flow: height <= e.width * 0.05
            ? <ReportFlowItem>[
                ReportFlowRule(
                  elementId: e.id,
                  rect: ReportRect(x, 0, e.width, height),
                  color: stroke,
                  width: e.strokeWidth,
                ),
              ]
            : const <ReportFlowItem>[],
      );
    }
    final double radius = e.kind == ReportShapeKind.roundedRectangle
        ? (e.cornerRadius > 0 ? e.cornerRadius : 4)
        : 0;
    // The second line of a double one goes inside of the first.
    final double inset = 2 * e.strokeWidth;
    return _Box(<ReportPrimitive>[
      ReportRectPrimitive(
        bounds: ReportRect(x, 0, e.width, height),
        elementId: e.id,
        band: kind,
        fill: e.fill == null
            ? null
            : t.resolveColor(e.fill, ReportColor.transparent),
        stroke: e.strokeWidth > 0 ? stroke : null,
        strokeWidth: e.strokeWidth,
        radius: radius,
        ellipse: e.kind == ReportShapeKind.ellipse,
        lineStyle: twice ? ReportLineStyle.solid : e.lineStyle,
      ),
      if (twice &&
          e.strokeWidth > 0 &&
          e.width > 2 * inset &&
          height > 2 * inset)
        ReportRectPrimitive(
          bounds: ReportRect(
            x + inset,
            inset,
            e.width - 2 * inset,
            height - 2 * inset,
          ),
          elementId: e.id,
          band: kind,
          stroke: stroke,
          strokeWidth: e.strokeWidth,
          radius: math.max(0, radius - inset),
          ellipse: e.kind == ReportShapeKind.ellipse,
        ),
      if (e.isCheckBox) ..._checkBox(e, x, scope, kind, stroke),
    ], height, flow: <ReportFlowItem>[
      ReportFlowImage(
        elementId: e.id,
        rect: ReportRect(x, 0, e.width, height),
        bytes: encodeShapePng(
          width: e.width.round().clamp(1, 512),
          height: height.round().clamp(1, 512),
          rgb: (e.fill == null
                  ? stroke
                  : t.resolveColor(e.fill, ReportColor.transparent))
              .argb,
          ellipse: e.kind == ReportShapeKind.ellipse,
        ),
      ),
    ]);
  }

  // ----------------------------------------------------------- form fields

  /// Field of [e], and its tick for the preview and for paper.
  List<ReportPrimitive> _checkBox(
    ReportShapeElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
    ReportColor color,
  ) {
    _atomic.add(e.id);
    final String? when = _nonEmpty(e.checkedWhen);
    final bool checked = when != null && _evaluate(when, scope).truthy;
    final double w = e.width;
    final double h = e.height;
    return <ReportPrimitive>[
      ReportFieldPrimitive(
        bounds: ReportRect(x, 0, w, h),
        elementId: e.id,
        band: kind,
        name: e.name ?? '',
        checkBox: true,
        checked: checked,
      ),
      if (checked)
        ReportPathPrimitive(
          bounds: ReportRect(x, 0, w, h),
          elementId: e.id,
          band: kind,
          points: Float64List.fromList(<double>[
            x + w * 0.2, h * 0.55, x + w * 0.42, h * 0.78, x + w * 0.8, h * 0.22, //
          ]),
          stroke: color,
          strokeWidth: math.max(0.75, math.min(w, h) * 0.1),
        ),
    ];
  }

  /// Field of [e], which prints [text] in a box of height [height].
  ReportFieldPrimitive _textField(
    ReportTextElement e,
    double x,
    double height,
    String text,
    ReportTextAlign align,
    ReportBandKind kind,
  ) {
    _atomic.add(e.id);
    // The border of the element stays visible around the field.
    final double inset = e.borderWidth;
    final double size = e.style.fontSize ?? t.defaultFontSize;
    return ReportFieldPrimitive(
      bounds: ReportRect(
        x + inset,
        inset,
        math.max(1, e.width - 2 * inset),
        math.max(1, height - 2 * inset),
      ),
      elementId: e.id,
      band: kind,
      name: e.name ?? '',
      value: text,
      multiline: text.contains('\n') || height >= size * 2.6,
      fontSize: size,
      align: align,
      background: e.background == null
          ? null
          : t.resolveColor(e.background, ReportColor.white),
    );
  }

  // ---------------------------------------------------------------- charts

  _Box _chartElement(
    ReportChartElement e,
    double x,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    _atomic.add(e.id);
    final ReportChartData data = _chartData(e, scope);
    final double room =
        t.pageHeight - t.margins.top - t.margins.bottom - _footerReserve(1);
    final double height = e.height > room && room > 8 ? room : e.height;
    if (height < e.height - 0.5) {
      warnings.add(
        'Chart ${e.displayName} was scaled to the page (${height.toStringAsFixed(0)} pt)',
      );
    }
    final ReportRect bounds = ReportRect(x, 0, e.width, height);
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    final bool border = e.borderWidth > 0 && e.borderColor != null;
    if (e.background != null || border) {
      out.add(
        ReportRectPrimitive(
          bounds: bounds,
          elementId: e.id,
          band: kind,
          fill: e.background == null
              ? null
              : t.resolveColor(e.background, ReportColor.transparent),
          stroke: border ? t.resolveColor(e.borderColor, t.textColor) : null,
          strokeWidth: border ? e.borderWidth : 0,
        ),
      );
    }
    out.addAll(
      ReportChartRenderer(
        shaper: g.shaper,
        formatter: g.engine.formatter,
      ).render(
        data,
        bounds,
        font: ReportFontSpec(
          family: e.fontFamily ?? t.defaultFont,
          size: e.fontSize > 0 ? e.fontSize : 7.5,
          bold: e.bold,
          italic: e.italic,
        ),
        textColor: t.resolveColor(e.textColor, t.textColor),
        labelColor: (e.labelStyle.color ?? e.textColor) == null
            ? null
            : t.resolveColor(e.labelStyle.color ?? e.textColor, t.textColor),
        elementId: e.id,
        band: kind,
      ),
    );
    return _Box(
      out,
      height,
      flow: <ReportFlowItem>[
        ReportFlowChart(elementId: e.id, rect: bounds, data: data),
      ],
    );
  }

  ReportExpression? _parseExpression(String source) {
    try {
      return ReportExpression.parse(source);
    } on ReportExpressionException catch (err) {
      if (g.strict) {
        rethrow;
      }
      warnings.add(err.toString());
      return null;
    }
  }

  List<ReportValue> _chartRows(ReportChartElement e, ReportScope scope) {
    final String? path = _nonEmpty(e.dataSet);
    if (path != null) {
      return _datasetRows(path, scope);
    }
    final List<ReportValue>? rows = scope.aggregateRows;
    if (rows != null) {
      return rows;
    }
    final String? dataset = _nonEmpty(scope.datasetPath);
    if (dataset != null) {
      return _datasetRows(dataset, scope);
    }
    final ReportValue? row = scope.row;
    return row == null ? const <ReportValue>[] : <ReportValue>[row];
  }

  /// Categories and aggregated series values of [e] in [scope].
  ReportChartData _chartData(ReportChartElement e, ReportScope scope) {
    ReportColor palette(int i) =>
        t.resolveColor(e.paletteColor(i), t.primaryColor);
    final List<String> categories = <String>[];
    final List<ReportValue> keys = <ReportValue>[];
    final List<ReportChartSeriesData> series = <ReportChartSeriesData>[];
    final List<ReportColor> pointColors = <ReportColor>[];
    List<ReportColor?>? regionColors;
    List<String>? regionLabels;
    var varyColors = e.isRadial;
    if (e.series.isEmpty) {
      final List<double> values = <double>[];
      final List<double> xs = <double>[];
      final List<double> sizes = <double>[];
      final List<bool> totals = <bool>[];
      for (int i = 0; i < e.points.length; i++) {
        final ReportChartPoint p = e.points[i];
        final String label = _text(p.label, scope, null);
        categories.add(label);
        keys.add(ReportText(label));
        values.add(_evaluate(p.value, scope).asNumber?.toDouble() ?? 0);
        xs.add(
          p.x == null || p.x!.trim().isEmpty
              ? (i + 1).toDouble()
              : _evaluate(p.x!, scope).asNumber?.toDouble() ??
                    (i + 1).toDouble(),
        );
        sizes.add(
          p.size == null || p.size!.trim().isEmpty
              ? 1
              : _evaluate(p.size!, scope).asNumber?.toDouble() ?? 1,
        );
        totals.add(p.total);
        pointColors.add(
          p.color == null ? palette(i) : t.resolveColor(p.color, palette(i)),
        );
        varyColors = varyColors || p.color != null;
      }
      if (e.lastIsTotal && totals.isNotEmpty) {
        totals[totals.length - 1] = true;
      }
      series.add(
        ReportChartSeriesData(
          name: '',
          color: palette(0),
          values: values,
          xs: xs,
          sizes: sizes,
          totals: totals,
        ),
      );
    } else if (e.chartType.plotsPoints) {
      final List<ReportValue> rows = _chartRows(e, scope);
      final ReportExpression? category = _nonEmpty(e.category) == null
          ? null
          : _parseExpression(e.category!.trim());
      for (int s = 0; s < e.series.length; s++) {
        final ReportChartSeries def = e.series[s];
        final ReportExpression? yExpr = _nonEmpty(def.value) == null
            ? null
            : _parseExpression(def.value.trim());
        final ReportExpression? xExpr = _nonEmpty(def.x) == null
            ? null
            : _parseExpression(def.x!.trim());
        final ReportExpression? zExpr = _nonEmpty(def.size) == null
            ? null
            : _parseExpression(def.size!.trim());
        final List<double> values = <double>[];
        final List<double> xs = <double>[];
        final List<double> sizes = <double>[];
        for (int r = 0; r < rows.length; r++) {
          final ReportScope rs = scope.copyWith(row: rows[r], rowIndex: r);
          if (s == 0) {
            final String label = category == null
                ? '${r + 1}'
                : g.engine.formatter.display(_evalParsed(category, rs));
            categories.add(label);
            keys.add(ReportText(label));
            pointColors.add(palette(r));
          }
          values.add(
            yExpr == null
                ? 0
                : _evalParsed(yExpr, rs).asNumber?.toDouble() ?? 0,
          );
          xs.add(
            xExpr == null
                ? (r + 1).toDouble()
                : _evalParsed(xExpr, rs).asNumber?.toDouble() ??
                      (r + 1).toDouble(),
          );
          sizes.add(
            zExpr == null
                ? 1
                : _evalParsed(zExpr, rs).asNumber?.toDouble() ?? 1,
          );
        }
        final String name = _text(def.name, scope, null);
        series.add(
          ReportChartSeriesData(
            name: name.isEmpty && e.series.length > 1
                ? 'Series ${s + 1}'
                : name,
            color: def.color == null
                ? palette(s)
                : t.resolveColor(def.color, palette(s)),
            values: values,
            xs: xs,
            sizes: sizes,
            style: def.style,
            secondary: def.secondary,
          ),
        );
      }
    } else {
      final List<ReportValue> rows = _chartRows(e, scope);
      final ReportExpression? category = _nonEmpty(e.category) == null
          ? null
          : _parseExpression(e.category!.trim());
      final List<ReportExpression?> measures = <ReportExpression?>[
        for (final ReportChartSeries s in e.series)
          _nonEmpty(s.value) == null ? null : _parseExpression(s.value.trim()),
      ];
      final Map<String, int> index = <String, int>{};
      final List<List<List<double>>> samples = <List<List<double>>>[
        for (int s = 0; s < e.series.length; s++) <List<double>>[],
      ];
      final ReportExpression? colorExpr =
          e.chartType.isShapeMap && _nonEmpty(e.regionColor) != null
          ? _parseExpression(e.regionColor!.trim())
          : null;
      final List<ReportColor?> paints = <ReportColor?>[];
      for (int r = 0; r < rows.length; r++) {
        final ReportScope rs = scope.copyWith(row: rows[r], rowIndex: r);
        final ReportValue key = category == null
            ? ReportText('${r + 1}')
            : _evalParsed(category, rs);
        final String label = g.engine.formatter.display(key);
        final int ci = index.putIfAbsent(label, () {
          categories.add(label);
          keys.add(key);
          paints.add(null);
          for (final List<List<double>> s in samples) {
            s.add(<double>[]);
          }
          return categories.length - 1;
        });
        if (colorExpr != null && paints[ci] == null) {
          paints[ci] = _paintColor(
            t,
            g.engine.formatter.display(_evalParsed(colorExpr, rs)),
          );
        }
        for (int s = 0; s < measures.length; s++) {
          final ReportExpression? m = measures[s];
          final num? v = m == null ? null : _evalParsed(m, rs).asNumber;
          if (v != null) {
            samples[s][ci].add(v.toDouble());
          }
        }
      }
      for (int s = 0; s < e.series.length; s++) {
        final ReportChartSeries def = e.series[s];
        final String name = _text(def.name, scope, null);
        series.add(
          ReportChartSeriesData(
            name: name.isEmpty && e.series.length > 1
                ? 'Series ${s + 1}'
                : name,
            color: def.color == null
                ? palette(s)
                : t.resolveColor(def.color, palette(s)),
            values: <double>[
              for (final List<double> v in samples[s])
                _aggregate(e.aggregate, v),
            ],
            style: def.style,
            secondary: def.secondary,
            totals: e.chartType == ReportChartType.waterfall
                ? <bool>[
                    for (int i = 0; i < samples[s].length; i++)
                      e.lastIsTotal && i == samples[s].length - 1,
                  ]
                : null,
          ),
        );
      }
      for (int i = 0; i < categories.length; i++) {
        pointColors.add(palette(i));
      }
      if (colorExpr != null) {
        regionColors = paints;
      }
      final String labelSource = (e.labelField ?? '').trim();
      if (e.chartType.isShapeMap &&
          QudsExpressionEngine.isLabelFormula(labelSource)) {
        final Map<String, String> captions = g.engine.regionCaptions(
          labelSource,
          e.category,
          rows,
          scope,
          shapes: _shapeLayer(e),
        );
        regionLabels = <String>[
          for (final String key in categories) captions[key] ?? '',
        ];
      }
    }
    final List<int> order = List<int>.generate(categories.length, (int i) => i);
    if (e.sortBy != ReportChartSort.none) {
      order.sort((int a, int b) {
        final int c = e.sortBy == ReportChartSort.category
            ? compareReportValues(keys[a], keys[b])
            : series.first.values[a].compareTo(series.first.values[b]);
        return c == 0 ? a - b : (e.descending ? -c : c);
      });
    }
    final int keep = e.limit > 0 && e.limit < order.length
        ? e.limit
        : order.length;
    final List<int> picked = order.sublist(0, keep);
    const ReportColor increase = ReportColor(0xFF2E7D32);
    const ReportColor decrease = ReportColor(0xFFC62828);
    const ReportColor total = ReportColor(0xFF37474F);
    final double? target = _nonEmpty(e.target) == null
        ? null
        : _evaluate(e.target!, scope).asNumber?.toDouble();
    Map<String, String>? featureLabels;
    if (e.chartType.isShapeMap && e.showLabels) {
      final ReportShapeLayer? layer = _shapeLayer(e);
      final String field = (e.labelField ?? '').trim();
      if (layer != null && field.isNotEmpty) {
        featureLabels = g.engine.shapeFieldLabels(
          field: field,
          layer: layer,
          schema: t.dataSchema,
          data: scope.data,
          keyField: e.shapeKey,
        );
      }
    }
    final ReportFontSpec chartFont = ReportFontSpec(
      family: e.fontFamily ?? t.defaultFont,
      size: e.fontSize > 0 ? e.fontSize : 7.5,
      bold: e.bold,
      italic: e.italic,
    );
    final bool map = e.chartType.isShapeMap;
    return ReportChartData(
      type: e.chartType,
      title: _text(e.title, scope, null),
      categories: <String>[for (final int i in picked) categories[i]],
      series: <ReportChartSeriesData>[
        for (final ReportChartSeriesData s in series) s.pick(picked),
      ],
      pointColors: <ReportColor>[
        for (final int i in picked)
          if (i < pointColors.length) pointColors[i],
      ],
      rtl: t.mirrored,
      varyColors: varyColors,
      showLegend: e.showLegend,
      showValues: e.showValues,
      showGrid: e.showGrid,
      showAxes: e.showAxes,
      valueFormat: _nonEmpty(e.valueFormat),
      depth: e.depth,
      skew: e.skew,
      hole: e.hole,
      startAngle: e.startAngle,
      smooth: e.smooth,
      showMarkers: e.showMarkers,
      markerSize: e.markerSize,
      lineWidth: e.lineWidth,
      axisMin: e.axisMin,
      axisMax: e.axisMax,
      axisMin2: e.axisMin2,
      axisMax2: e.axisMax2,
      target: target,
      showPercent: e.showPercent,
      lastIsTotal: e.lastIsTotal,
      bands: e.bands,
      increase: e.increaseColor == null
          ? increase
          : t.resolveColor(e.increaseColor, increase),
      decrease: e.decreaseColor == null
          ? decrease
          : t.resolveColor(e.decreaseColor, decrease),
      total: e.totalColor == null ? total : t.resolveColor(e.totalColor, total),
      shapes: e.chartType.isShapeMap ? _shapeLayer(e) : null,
      showLabels: e.showLabels,
      labelField: e.labelField,
      regionLabels: regionLabels == null
          ? null
          : <String>[for (final int i in picked) regionLabels[i]],
      featureLabels: featureLabels,
      titleFont: map ? reportStyleFont(e.titleStyle, chartFont) : null,
      titleInk: map
          ? t.resolveColor(e.titleStyle.color ?? e.textColor, t.textColor)
          : null,
      labelFont: map ? reportStyleFont(e.labelStyle, chartFont) : null,
      legendFont: map ? reportStyleFont(e.legendStyle, chartFont) : null,
      legendInk: map
          ? t.resolveColor(e.legendStyle.color ?? e.textColor, t.textColor)
          : null,
      low: t.resolveColor(e.lowColor, const ReportColor(0xFFDEEBF7)),
      high: t.resolveColor(e.highColor, const ReportColor(0xFF08306B)),
      empty: t.resolveColor(e.emptyColor, const ReportColor(0xFFE4E4E4)),
      regionColors: regionColors == null
          ? null
          : <ReportColor?>[for (final int i in picked) regionColors[i]],
    );
  }

  /// A region color from `#hex`, a CSS name, or a palette entry.
  ReportColor? _paintColor(ReportTemplate template, String raw) {
    final String key = raw.trim();
    if (key.isEmpty) {
      return null;
    }
    final String lower = key.toLowerCase();
    String? mapped;
    for (final MapEntry<String, String> entry in template.colors.entries) {
      if (entry.key.toLowerCase() == lower) {
        mapped = entry.value;
        break;
      }
    }
    return ReportColor.tryParse(mapped ?? key);
  }

  ReportShapeLayer? _shapeLayer(ReportChartElement e) =>
      ReportShapes.resolve(e.shape, g.shapes);

  static double _aggregate(ReportChartAggregate a, List<double> v) {
    if (a == ReportChartAggregate.count) {
      return v.length.toDouble();
    }
    if (v.isEmpty) {
      return 0;
    }
    switch (a) {
      case ReportChartAggregate.sum:
      case ReportChartAggregate.avg:
        var sum = 0.0;
        for (final double x in v) {
          sum += x;
        }
        return a == ReportChartAggregate.avg ? sum / v.length : sum;
      case ReportChartAggregate.min:
        return v.reduce(math.min);
      case ReportChartAggregate.max:
        return v.reduce(math.max);
      case ReportChartAggregate.first:
        return v.first;
      case ReportChartAggregate.last:
        return v.last;
      case ReportChartAggregate.count:
        return v.length.toDouble();
    }
  }

  // ---------------------------------------------------------------- tables

  double _minBodyRow(ReportTableElement table, ReportBand band) {
    final double? explicit = table.rowHeight ?? band.rowHeight;
    if (explicit != null && explicit > 0) {
      return explicit;
    }
    final ReportFontSpec font = ReportFontSpec(
      family: table.fontFamily ?? t.defaultFont,
      size: table.fontSize ?? t.defaultFontSize,
    );
    return g.shaper.lineHeight(font) + 2 * table.padding;
  }

  /// Table rendered as one block (non-detail bands).
  _Box _inlineTable(
    ReportTableElement table,
    ReportScope scope,
    ReportBandKind kind,
  ) {
    final ReportBand band =
        script?.current ?? t.band(kind) ?? ReportBand(kind: kind);
    final String? set = _nonEmpty(table.dataSet) ?? _nonEmpty(band.dataSet);
    final List<ReportValue> rows = set == null
        ? (scope.aggregateRows ?? const <ReportValue>[])
        : _datasetRows(set, scope);
    final ReportScope tableScope = scope.copyWith(
      aggregateRows: rows,
      datasetPath: set,
      overrideDataset: set != null,
    );
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    final List<ReportFlowTableRow> flowRows = <ReportFlowTableRow>[];
    var y = 0.0;
    void add(_Box b) {
      for (final ReportPrimitive p in b.primitives) {
        out.add(_move(p, 0, y));
      }
      final ReportFlowEntry? entry = b.entry;
      if (entry is ReportFlowTableRow) {
        flowRows.add(entry);
      }
      y += b.height;
    }

    final double minRow = _minBodyRow(table, band);
    if (table.showHeader) {
      add(_tableHeader(table, tableScope, band));
    }
    var printedRows = 0;
    for (int i = 0; i < rows.length; i++) {
      final ReportScope rowScope = tableScope.copyWith(
        row: rows[i],
        rowIndex: i,
      );
      final ReportTableElement? row = script == null
          ? table
          : script!.beforeRow(table, band, rowScope);
      if (row == null) {
        continue;
      }
      add(
        _tableBodyRow(
          row,
          row.cells,
          rowScope,
          band,
          stripe: printedRows++ % 2 == 1,
          minHeight: minRow,
        ),
      );
      script?.afterRow(row, band, rowScope);
    }
    if (table.footerCells.isNotEmpty) {
      add(
        _tableBodyRow(
          table,
          table.footerCells,
          tableScope,
          band,
          stripe: false,
          minHeight: minRow,
          footer: true,
        ),
      );
    }
    var width = 0.0;
    for (final double w in table.resolvedColumnWidths()) {
      width += w;
    }
    return _Box(
      out,
      y,
      flow: <ReportFlowItem>[
        ReportFlowTableBlock(
          elementId: table.id,
          rect: ReportRect(t.elementLeft(table.x, width), 0, width, y),
          rows: flowRows,
        ),
      ],
    );
  }

  List<double> _columnLefts(ReportTableElement table, List<double> widths) {
    var total = 0.0;
    for (final double w in widths) {
      total += w;
    }
    final double x0 = t.elementLeft(table.x, total);
    final List<double> lefts = <double>[];
    var acc = 0.0;
    for (final double w in widths) {
      lefts.add(t.isRtl ? x0 + total - acc - w : x0 + acc);
      acc += w;
    }
    return lefts;
  }

  _Box _tableHeader(
    ReportTableElement table,
    ReportScope scope,
    ReportBand band,
  ) {
    final List<String> texts = <String>[
      for (final ReportTableColumn c in table.columns)
        _text(c.header, scope, null),
    ];
    final List<ReportTextAlign> aligns = <ReportTextAlign>[
      for (final ReportTableColumn c in table.columns) c.headerAlign ?? c.align,
    ];
    final ReportFontSpec font = ReportFontSpec(
      family: table.fontFamily ?? t.defaultFont,
      size: table.headerFontSize ?? table.fontSize ?? t.defaultFontSize,
      bold: table.headerBold,
    );
    final double minH = table.headerHeight ?? _minBodyRow(table, band);
    return _tableRow(
      table,
      texts: texts,
      values: <ReportValue>[for (final String s in texts) ReportText(s)],
      formats: List<String?>.filled(texts.length, null),
      header: true,
      footer: false,
      aligns: aligns,
      fonts: List<ReportFontSpec>.filled(texts.length, font),
      colors: List<ReportColor>.filled(
        texts.length,
        t.resolveColor(table.headerColor, ReportColor.white),
      ),
      cellFills: List<ReportColor?>.filled(texts.length, null),
      rowFill: t.resolveColor(table.headerBackground, t.primaryColor),
      minHeight: minH,
      kind: band.kind,
    );
  }

  _Box _tableBodyRow(
    ReportTableElement table,
    List<ReportTableCell> cells,
    ReportScope scope,
    ReportBand band, {
    required bool stripe,
    required double minHeight,
    bool footer = false,
  }) {
    final int n = table.columns.length;
    final List<String> texts = <String>[];
    final List<ReportValue> values = <ReportValue>[];
    final List<String?> formats = <String?>[];
    final List<ReportTextAlign> aligns = <ReportTextAlign>[];
    final List<ReportFontSpec> fonts = <ReportFontSpec>[];
    final List<ReportColor> colors = <ReportColor>[];
    final List<ReportColor?> fills = <ReportColor?>[];
    final ReportColor bodyColor = t.resolveColor(table.color, t.textColor);
    for (int i = 0; i < n; i++) {
      final ReportTableCell? cell = i < cells.length ? cells[i] : null;
      if (cell == null) {
        texts.add('');
        values.add(ReportNull.instance);
        formats.add(null);
      } else {
        final ({String text, ReportValue value}) tv = _textValue(
          cell.template,
          scope,
          cell.format,
          hideZeros: cell.hideZeros,
        );
        texts.add(tv.text);
        values.add(tv.value);
        formats.add(cell.format);
      }
      aligns.add(cell?.align ?? table.columns[i].align);
      fonts.add(
        ReportFontSpec(
          family: table.fontFamily ?? t.defaultFont,
          size: table.fontSize ?? t.defaultFontSize,
          bold: cell?.bold ?? footer,
          italic: cell?.italic ?? false,
        ),
      );
      colors.add(t.resolveColor(cell?.color, bodyColor));
      final String? bg = cell?.background;
      fills.add(
        bg == null ? null : t.resolveColor(bg, ReportColor.transparent),
      );
    }
    final String? stripeColor = table.stripeColor;
    return _tableRow(
      table,
      texts: texts,
      values: values,
      formats: formats,
      header: false,
      footer: footer,
      aligns: aligns,
      fonts: fonts,
      colors: colors,
      cellFills: fills,
      rowFill: stripe && stripeColor != null
          ? t.resolveColor(stripeColor, ReportColor.transparent)
          : null,
      minHeight: minHeight,
      kind: band.kind,
    );
  }

  _Box _tableRow(
    ReportTableElement table, {
    required List<String> texts,
    required List<ReportValue> values,
    required List<String?> formats,
    required bool header,
    required bool footer,
    required List<ReportTextAlign> aligns,
    required List<ReportFontSpec> fonts,
    required List<ReportColor> colors,
    required List<ReportColor?> cellFills,
    required ReportColor? rowFill,
    required double minHeight,
    required ReportBandKind kind,
  }) {
    final List<double> widths = table.resolvedColumnWidths();
    final List<double> lefts = _columnLefts(table, widths);
    final double pad = table.padding;
    final bool rtl = t.isRtl;
    final List<ReportShapedText> shaped = <ReportShapedText>[];
    var h = minHeight;
    for (int i = 0; i < widths.length; i++) {
      final ReportShapedText s = g.shaper.shape(
        texts[i],
        fonts[i],
        maxWidth: widths[i] - 2 * pad,
        rtl: rtl,
      );
      shaped.add(s);
      final double need = s.height + 2 * pad;
      if (need > h) {
        h = need;
      }
    }
    var tableWidth = 0.0;
    for (final double w in widths) {
      tableWidth += w;
    }
    final double x0 = t.elementLeft(table.x, tableWidth);
    final List<ReportPrimitive> out = <ReportPrimitive>[];
    if (rowFill != null) {
      out.add(
        ReportRectPrimitive(
          bounds: ReportRect(x0, 0, tableWidth, h),
          elementId: table.id,
          band: kind,
          fill: rowFill,
        ),
      );
    }
    final ReportColor grid = t.resolveColor(
      table.borderColor,
      const ReportColor(0xFFBFBFBF),
    );
    for (int i = 0; i < widths.length; i++) {
      final ReportRect cellRect = ReportRect(lefts[i], 0, widths[i], h);
      final ReportColor? fill = cellFills[i];
      if (fill != null) {
        out.add(
          ReportRectPrimitive(
            bounds: cellRect,
            elementId: table.id,
            band: kind,
            fill: fill,
          ),
        );
      }
      if (texts[i].isNotEmpty) {
        out.add(
          ReportTextPrimitive(
            bounds: cellRect,
            elementId: table.id,
            band: kind,
            text: texts[i],
            shaped: shaped[i],
            contentRect: ReportRect(
              lefts[i] + pad,
              pad,
              widths[i] - 2 * pad < 0 ? 0 : widths[i] - 2 * pad,
              h - 2 * pad < 0 ? 0 : h - 2 * pad,
            ),
            font: fonts[i],
            color: colors[i],
            align: _physical(aligns[i], rtl: rtl),
            verticalAlign: ReportVerticalAlign.middle,
            rtl: rtl,
          ),
        );
      }
      if (table.showGrid && table.borderWidth > 0) {
        out.add(
          ReportRectPrimitive(
            bounds: cellRect,
            elementId: table.id,
            band: kind,
            stroke: grid,
            strokeWidth: table.borderWidth,
          ),
        );
      }
    }
    return _Box(
      out,
      h,
      entry: ReportFlowTableRow(
        kind,
        table: table,
        header: header,
        footer: footer,
        columnWidths: widths,
        height: h,
        fill: rowFill,
        cells: <ReportFlowCell>[
          for (int i = 0; i < widths.length; i++)
            ReportFlowCell(
              text: texts[i],
              value: values[i],
              format: formats[i],
              bold: fonts[i].bold,
              italic: fonts[i].italic,
              align: _physical(aligns[i], rtl: rtl),
              color: colors[i],
              fontSize: fonts[i].size,
              background: cellFills[i],
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- geometry

  (_Box, _Box) _split(_Box box, double cut) {
    final List<ReportPrimitive> first = <ReportPrimitive>[];
    final List<ReportPrimitive> rest = <ReportPrimitive>[];
    var restBottom = box.height - cut;
    void toRest(ReportPrimitive p, double dy) {
      final ReportPrimitive moved = _move(p, 0, dy);
      rest.add(moved);
      if (moved.bounds.bottom > restBottom) {
        restBottom = moved.bounds.bottom;
      }
    }

    final Map<String, ({double top, double bottom})> units =
        <String, ({double top, double bottom})>{};
    for (final ReportPrimitive p in box.primitives) {
      final String? id = p.elementId;
      if (id == null || !_atomic.contains(id)) {
        continue;
      }
      final ({double top, double bottom})? u = units[id];
      units[id] = u == null
          ? (top: p.bounds.top, bottom: p.bounds.bottom)
          : (
              top: math.min(u.top, p.bounds.top),
              bottom: math.max(u.bottom, p.bounds.bottom),
            );
    }
    final List<({double top, double bottom})> solid =
        <({double top, double bottom})>[
          ...units.values,
          for (final ReportPrimitive p in box.primitives)
            if (switch (p) {
              ReportTextPrimitive(:final bool whole) => whole,
              ReportImagePrimitive(:final bool whole) => whole,
              _ => false,
            })
              (top: p.bounds.top, bottom: p.bounds.bottom),
        ];
    // An atomic chart that straddles the cut moves as a whole. Retreat the
    // cut to its top, and repeat, so the charts below it keep their spacing
    // instead of being drawn on top of the one that moved.
    var splitAt = cut;
    var retreated = true;
    while (retreated) {
      retreated = false;
      for (final ({double top, double bottom}) unit in solid) {
        if (unit.top > ReportGenerator._eps &&
            unit.top < splitAt - ReportGenerator._eps &&
            unit.bottom > splitAt + ReportGenerator._eps) {
          splitAt = unit.top;
          retreated = true;
        }
      }
    }
    cut = splitAt;
    restBottom = box.height - cut;
    for (final ReportPrimitive p in box.primitives) {
      final ReportRect b = p.bounds;
      final ({double top, double bottom})? unit = units[p.elementId];
      if (unit != null &&
          unit.top < cut - ReportGenerator._eps &&
          unit.bottom > cut + ReportGenerator._eps) {
        toRest(p, -unit.top);
        continue;
      }
      if (b.bottom <= cut + ReportGenerator._eps) {
        first.add(p);
      } else if (b.top >= cut - ReportGenerator._eps) {
        toRest(p, -cut);
      } else if (p is ReportTextPrimitive && p.rotation == 0) {
        final double lh = p.shaped.lineHeight;
        final int n = p.shaped.lines.length;
        final double top = p.firstLineTop;
        var keep = lh <= 0 ? n : ((cut - top) / lh).floor();
        keep = keep.clamp(0, n);
        if (keep > 0) {
          first.add(_textSlice(p, 0, keep, top, cut - b.top));
        }
        if (keep < n) {
          final ReportTextPrimitive tail = _textSlice(
            p,
            keep,
            n,
            top + keep * lh,
            null,
          );
          toRest(tail, -tail.bounds.top);
        }
      } else if (p is ReportImagePrimitive && b.height > 1) {
        final double keep = cut - b.top;
        final double span = b.height;
        final double frac = (keep / span).clamp(0.0, 1.0);
        if (frac > 0.02) {
          first.add(
            ReportImagePrimitive(
              bounds: ReportRect(b.left, b.top, b.width, keep),
              elementId: p.elementId,
              band: p.band,
              bytes: p.bytes,
              imageRect: ReportRect(b.left, b.top, b.width, keep),
              cropTop: p.cropTop,
              cropHeight: p.cropHeight * frac,
            ),
          );
        }
        final double tail = span - keep;
        if (tail > 1 && frac < 0.98) {
          toRest(
            ReportImagePrimitive(
              bounds: ReportRect(b.left, cut, b.width, tail),
              elementId: p.elementId,
              band: p.band,
              bytes: p.bytes,
              imageRect: ReportRect(b.left, cut, b.width, tail),
              cropTop: p.cropTop + p.cropHeight * frac,
              cropHeight: p.cropHeight * (1 - frac),
            ),
            -cut,
          );
        }
      } else if (p is ReportLinePrimitive && p.x1 == p.x2) {
        ReportLinePrimitive piece(double y1, double y2) => ReportLinePrimitive(
          bounds: ReportRect(b.left, y1, b.width, y2 - y1),
          elementId: p.elementId,
          band: p.band,
          x1: p.x1,
          y1: y1,
          x2: p.x2,
          y2: y2,
          color: p.color,
          width: p.width,
          lineStyle: p.lineStyle,
        );
        first.add(piece(b.top, cut));
        toRest(piece(cut, b.bottom), -cut);
      } else if (p is ReportRectPrimitive && !p.ellipse) {
        first.add(
          _rectWith(p, ReportRect(b.left, b.top, b.width, cut - b.top)),
        );
        toRest(
          _rectWith(p, ReportRect(b.left, cut, b.width, b.bottom - cut)),
          -cut,
        );
      } else {
        toRest(p, -b.top);
      }
    }
    return (
      _Box(first, cut),
      _Box(
        rest,
        restBottom < 0 ? 0 : restBottom,
        breaks: <double>[
          for (final double y in box.breaks)
            if (y > cut + ReportGenerator._eps) y - cut,
        ],
      ),
    );
  }

  static ReportTextPrimitive _textSlice(
    ReportTextPrimitive p,
    int from,
    int to,
    double top,
    double? maxHeight,
  ) {
    final ReportShapedText shaped = ReportShapedText(
      lines: p.shaped.lines.sublist(from, to),
      lineHeight: p.shaped.lineHeight,
      ascent: p.shaped.ascent,
    );
    final double h = maxHeight ?? shaped.height;
    final ReportRect content = ReportRect(
      p.contentRect.left,
      top,
      p.contentRect.width,
      shaped.height,
    );
    return ReportTextPrimitive(
      bounds: ReportRect(
        p.bounds.left,
        top,
        p.bounds.width,
        h < shaped.height ? shaped.height : h,
      ),
      elementId: p.elementId,
      band: p.band,
      text: p.text,
      shaped: shaped,
      contentRect: content,
      font: p.font,
      color: p.color,
      align: p.align,
      verticalAlign: ReportVerticalAlign.top,
      rtl: p.rtl,
      underline: p.underline,
    );
  }

  static ReportRectPrimitive _rectWith(ReportRectPrimitive p, ReportRect r) =>
      ReportRectPrimitive(
        bounds: r,
        elementId: p.elementId,
        band: p.band,
        fill: p.fill,
        stroke: p.stroke,
        strokeWidth: p.strokeWidth,
        radius: p.radius,
        ellipse: p.ellipse,
        lineStyle: p.lineStyle,
      );
}

/// Bars (true) and spaces of a code of one dimension, with its quiet zones.
/// Throws an [ArgumentError] for characters that [type] does not have.
List<bool> encodeReportBarcode(ReportBarcodeType type, String data) =>
    switch (type) {
      ReportBarcodeType.ean13 => const Ean13Encoder().encode(data),
      ReportBarcodeType.code39 => const Code39Encoder().encode(data),
      ReportBarcodeType.gs1128 => const Gs1128Encoder().encode(data),
      _ => const Code128Encoder().encodeWithQuietZone(data),
    };

/// Modules (true is dark) of a code that is a square, without its quiet zone.
/// Throws an [ArgumentError] when [data] does not fit in one.
List<List<bool>> encodeReportMatrix(ReportBarcodeType type, String data) =>
    type == ReportBarcodeType.qr
    ? const QrEncoder().encode(String.fromCharCodes(utf8.encode(data)))
    : DataMatrixEncoder(
        gs1: type == ReportBarcodeType.gs1DataMatrix,
      ).encode(data);

/// Copy of [p] shifted by ([dx], [dy]).
ReportPrimitive _move(ReportPrimitive p, double dx, double dy) {
  if (dx == 0 && dy == 0) {
    return p;
  }
  return switch (p) {
    ReportTextPrimitive() => ReportTextPrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      text: p.text,
      shaped: p.shaped,
      contentRect: p.contentRect.translate(dx, dy),
      font: p.font,
      color: p.color,
      align: p.align,
      verticalAlign: p.verticalAlign,
      rtl: p.rtl,
      underline: p.underline,
      link: p.link,
      whole: p.whole,
      rotation: p.rotation,
    ),
    ReportRectPrimitive() => ReportRectPrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      fill: p.fill,
      stroke: p.stroke,
      strokeWidth: p.strokeWidth,
      radius: p.radius,
      ellipse: p.ellipse,
      lineStyle: p.lineStyle,
    ),
    ReportLinePrimitive() => ReportLinePrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      x1: p.x1 + dx,
      y1: p.y1 + dy,
      x2: p.x2 + dx,
      y2: p.y2 + dy,
      color: p.color,
      width: p.width,
      lineStyle: p.lineStyle,
    ),
    ReportImagePrimitive() => ReportImagePrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      bytes: p.bytes,
      imageRect: p.imageRect.translate(dx, dy),
      cropTop: p.cropTop,
      cropHeight: p.cropHeight,
      whole: p.whole,
    ),
    ReportFieldPrimitive() => p.at(p.bounds.translate(dx, dy)),
    ReportBarcodePrimitive() => ReportBarcodePrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      symbology: p.symbology,
      color: p.color,
      modules: p.modules,
      matrix: p.matrix,
      rotation: p.rotation,
    ),
    ReportPathPrimitive() => ReportPathPrimitive(
      bounds: p.bounds.translate(dx, dy),
      elementId: p.elementId,
      band: p.band,
      points: Float64List.fromList(<double>[
        for (int i = 0; i < p.points.length; i++)
          p.points[i] + (i.isEven ? dx : dy),
      ]),
      closed: p.closed,
      fill: p.fill,
      stroke: p.stroke,
      strokeWidth: p.strokeWidth,
      lineStyle: p.lineStyle,
    ),
  };
}
