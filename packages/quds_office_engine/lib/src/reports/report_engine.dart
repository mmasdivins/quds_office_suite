/// Public entry point: `.qrep` template → PDF / XLSX / DOCX.
library;

import 'dart:typed_data';

import '../pdf/pdf_save_options.dart';
import 'report_data.dart';
import 'report_docx_writer.dart';
import 'report_expression.dart';
import 'report_expression_engine.dart';
import 'report_font_file.dart';
import 'report_fonts.dart';
import 'report_format.dart';
import 'report_generator.dart';
import 'report_inheritance.dart';
import 'report_layout.dart';
import 'report_package.dart';
import 'report_pdf_writer.dart';
import 'report_script.dart';
import 'report_sql.dart';
import 'report_template.dart';
import 'report_value.dart';
import 'report_xlsx_writer.dart';
import 'report_xml.dart';

/// Output format of [QudsReportEngine.export].
enum ReportExportFormat {
  /// PDF document.
  pdf,

  /// Excel workbook.
  xlsx,

  /// Word document.
  docx,
}

/// Thrown by the named-element API ([QudsReportEngine.element] and the
/// setters) when no element has the name or it is of another type.
class ReportElementException implements Exception {
  /// ReportElementException API.
  const ReportElementException(this.message);

  /// message API.
  final String message;

  @override
  String toString() => 'ReportElementException: $message';
}

/// Band report engine.
///
/// ```dart
/// final engine = QudsReportEngine.fromXml(templateXml, fonts: fonts);
/// final Uint8List pdf = await engine.exportToPdf(<String, Object?>{
///   'invoiceNo': 'INV-2026-001',
///   'items': <Map<String, Object?>>[
///     <String, Object?>{'code': 'P01', 'qty': 1, 'price': 500, 'total': 500},
///   ],
/// });
/// ```
///
/// Data is converted once into typed [ReportValue]s (maps → records,
/// iterables → lists). The template is read at export time, so a designer
/// can keep editing [template] and re-export.
///
/// Hosts can also feed the report piece by piece: put values in [data],
/// address elements by their unique name, then export.
///
/// ```dart
/// final engine = QudsReportEngine.fromPackage(qrepBytes, fonts: fonts);
/// engine.data
///   ..set('customer.name', 'Northwind Traders')
///   ..setTable('items', rows);
/// engine.setText('title', 'Quarterly invoice');
/// engine.elementAs<ReportTextElement>('title').style.color = '#C00000';
/// engine.setImage('logo', logoPng);
/// engine.setVisible('discountNote', false);
/// final Uint8List pdf = await engine.export(ReportExportFormat.pdf);
/// ```
class QudsReportEngine {
  /// QudsReportEngine API.
  QudsReportEngine(
    this.template, {
    ReportFontRegistry? fonts,
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    this.userName = '',
    this.clock,
    Map<String, ReportFunction>? functions,
    Map<String, Object?>? variables,
    this.strict = false,
    this.imageLoader,
    this.diagnostics = const <ReportDiagnostic>[],
    Map<String, ReportFontFiles>? embeddedFonts,
    ReportData? data,
    this.sampleData,
  }) : data = data ?? ReportData(),
       embeddedFonts = embeddedFonts ?? <String, ReportFontFiles>{},
       fonts = fonts ?? ReportFontRegistry(),
       images = images ?? <String, Uint8List>{},
       shapes = shapes ?? <String, Uint8List>{},
       documents = documents ?? <String, Uint8List>{},
       functions = functions ?? <String, ReportFunction>{},
       variables = variables ?? <String, Object?>{};

  /// Parses [xml]; throws [ReportTemplateException] when it has errors.
  factory QudsReportEngine.fromXml(
    String xml, {
    ReportFontRegistry? fonts,
    Map<String, Uint8List>? images,
    Map<String, Uint8List>? shapes,
    Map<String, Uint8List>? documents,
    String userName = '',
    DateTime Function()? clock,
    Map<String, ReportFunction>? functions,
    Map<String, Object?>? variables,
    bool strict = false,
    Uint8List? Function(String path)? imageLoader,
  }) {
    final ReportParseResult parsed = QudsReportXmlParser().parse(xml);
    return QudsReportEngine(
      parsed.templateOrThrow,
      fonts: fonts,
      images: images,
      shapes: shapes,
      documents: documents,
      userName: userName,
      clock: clock,
      functions: functions,
      variables: variables,
      strict: strict,
      imageLoader: imageLoader,
      diagnostics: parsed.diagnostics,
    );
  }

  /// Opens `.qrep` bytes (package ZIP or legacy plain XML).
  ///
  /// The package's embedded images and fonts are used; [images] and [fonts]
  /// add to them and win on name clashes ([fonts] is not modified). Throws
  /// [ReportPackageException] for a damaged package and
  /// [ReportTemplateException] when the layout has errors.
  ///
  /// A report that inherits from another follows it as it is now when
  /// [baseResolver] finds it, and else as it was when the report was saved
  /// ([ReportInheritance.resolve]).
  factory QudsReportEngine.fromPackage(
    Uint8List bytes, {
    ReportFontRegistry? fonts,
    Map<String, Uint8List>? images,
    String userName = '',
    DateTime Function()? clock,
    Map<String, ReportFunction>? functions,
    Map<String, Object?>? variables,
    bool strict = false,
    Uint8List? Function(String path)? imageLoader,
    ReportBaseResolver? baseResolver,
  }) {
    final ReportPackage saved = ReportPackage.decode(bytes);
    final ReportResolution resolution = baseResolver == null
        ? (package: saved, diagnostics: const <ReportDiagnostic>[])
        : ReportInheritance.resolve(saved, baseResolver);
    final ReportPackage package = resolution.package;
    final ReportParseResult parsed = QudsReportXmlParser().parse(package.xml);
    final ReportTemplate template = parsed.templateOrThrow
      ..subreports.addAll(package.subreports)
      ..base = package.base;
    return QudsReportEngine(
      template,
      fonts: package.fontRegistry(base: fonts),
      images: <String, Uint8List>{...package.images, ...?images},
      shapes: package.shapes,
      documents: package.documents,
      userName: userName,
      clock: clock,
      functions: functions,
      variables: variables,
      strict: strict,
      imageLoader: imageLoader,
      diagnostics: <ReportDiagnostic>[
        ...resolution.diagnostics,
        ...parsed.diagnostics,
      ],
      embeddedFonts: package.fonts,
      sampleData: package.sampleData,
    );
  }

  /// Template being generated (mutable; edits apply to the next export).
  final ReportTemplate template;

  /// Fonts used for shaping and PDF embedding.
  final ReportFontRegistry fonts;

  /// Named images (`<Image source="logo"/>`).
  final Map<String, Uint8List> images;

  /// Embedded shape layers (`shape="districts"` on a shape map).
  final Map<String, Uint8List> shapes;

  /// Embedded Word documents (`src="terms"` on a Word document).
  final Map<String, Uint8List> documents;

  /// TrueType files written into [toPackage] (the fonts of a package opened
  /// with [QudsReportEngine.fromPackage]). They must already be in [fonts]
  /// to affect exports.
  final Map<String, ReportFontFiles> embeddedFonts;

  /// `System.UserName`.
  final String userName;

  /// Clock for `System.CurrentDate` (tests pin it).
  final DateTime Function()? clock;

  /// Host functions callable from expressions.
  final Map<String, ReportFunction> functions;

  /// Host values overriding template `<Variables>`.
  final Map<String, Object?> variables;

  /// Throw on expression errors instead of printing `#ERR`.
  final bool strict;

  /// Reads the picture that a source names when it is neither in [images]
  /// nor in the data: a path such as `C:/drawings/12.png`. Without it, or
  /// when it gives null, the picture is left out with a warning.
  ///
  /// The path can come from the template or the data, so give only pictures,
  /// and only from where the user may read them.
  Uint8List? Function(String path)? imageLoader;

  /// Parser warnings from [QudsReportEngine.fromXml].
  final List<ReportDiagnostic> diagnostics;

  /// Data fed by the host, merged under the map passed to an export (the
  /// passed map wins on conflicts).
  final ReportData data;

  /// Design-time data saved in the package (`data/sample.json`); exports do
  /// not use it unless the host passes it.
  Map<String, Object?>? sampleData;

  /// Expression engine with the template's display formats.
  QudsExpressionEngine get expressions => QudsExpressionEngine(
    formatter: ReportFormatter(defaults: template.formats),
    functions: functions,
  );

  /// Serializes [template] back to `.qrep` XML.
  String toXml() => const QudsReportXmlWriter().write(template);

  /// `.qrep` package bytes: [template], every entry of [images], and
  /// [embeddedFonts].
  Uint8List toPackage() => ReportPackage(
    xml: toXml(),
    images: images,
    fonts: embeddedFonts,
    shapes: shapes,
    documents: documents,
    sampleData: sampleData,
    subreports: template.subreports,
    base: template.base,
  ).encode();

  /// Static checks: every placeholder parses and calls known functions.
  List<ReportDiagnostic> validate() => <ReportDiagnostic>[
    ..._validate(template),
    for (final String name in template.pages) ..._validatePage(name),
  ];

  /// The path of what is wrong in another design page is `Pages/<name>`.
  List<ReportDiagnostic> _validatePage(String name) {
    final ReportTemplate? page = template.pageTemplate(name);
    if (page == null) {
      return <ReportDiagnostic>[
        ReportDiagnostic(
          ReportDiagnosticSeverity.error,
          'Pages/$name',
          'Page "$name" is missing or has errors',
        ),
      ];
    }
    final bool shared = page.script.trim().isEmpty;
    if (shared) {
      page.script = template.script;
    }
    return <ReportDiagnostic>[
      for (final ReportDiagnostic d in _validate(page))
        // The report itself already tells what is wrong in its script.
        if (!shared || d.path != 'Script')
          ReportDiagnostic(
            d.severity,
            'Pages/$name',
            'Page "$name", ${d.path}: ${d.summary}',
          ),
    ];
  }

  List<ReportDiagnostic> _validate(ReportTemplate template) {
    final QudsExpressionEngine engine = expressions;
    final List<ReportDiagnostic> out = <ReportDiagnostic>[];
    final Set<String> declared = <String>{
      for (final ReportScriptFunction f in ReportScriptRuntime.functionsOf(
        template,
      ))
        f.name.toLowerCase(),
    };
    for (final ReportScriptProblem p in ReportScriptRuntime.check(
      template,
      knowsFunction: engine.knowsFunction,
    )) {
      out.add(ReportDiagnostic(ReportDiagnosticSeverity.error, p.path, '$p'));
    }
    bool knows(String name) =>
        engine.knowsFunction(name) || declared.contains(name.toLowerCase());
    void check(String path, String? source, {bool expression = false}) {
      if (source == null || source.trim().isEmpty) {
        return;
      }
      final List<ReportExpression> exprs = <ReportExpression>[];
      try {
        if (expression && !source.contains('{{')) {
          exprs.add(ReportExpression.parse(source));
        } else {
          exprs.addAll(ReportTemplateText.parse(source).expressions);
        }
      } on ReportExpressionException catch (e) {
        out.add(
          ReportDiagnostic(ReportDiagnosticSeverity.error, path, e.message),
        );
        return;
      }
      for (final ReportExpression x in exprs) {
        for (final String fn in ReportExpression.functions(x.root)) {
          if (!knows(fn)) {
            out.add(
              ReportDiagnostic(
                ReportDiagnosticSeverity.error,
                path,
                'Unknown function $fn() in "${x.source}"',
              ),
            );
          }
        }
      }
    }

    for (final String n in template.duplicateElementNames) {
      out.add(
        ReportDiagnostic(
          ReportDiagnosticSeverity.warning,
          'Bands',
          'Element name "$n" is used more than once',
        ),
      );
    }
    for (final ReportDataTable table in template.dataSchema.tables) {
      for (final ReportDataColumn c in table.columns) {
        if (c.isCalculated) {
          check(
            'DataSchema/${table.name}/${c.name}',
            c.expression,
            expression: true,
          );
        }
      }
    }
    for (final ReportVariable v in template.variables) {
      final String path = 'Variables/${v.name}';
      switch (v.type) {
        case ReportVariableType.text:
          check(path, v.value);
        case ReportVariableType.expression:
          check(path, v.value, expression: true);
        case ReportVariableType.number:
        case ReportVariableType.boolean:
        case ReportVariableType.date:
        case ReportVariableType.list:
          final String? err = v.error;
          if (err != null) {
            out.add(
              ReportDiagnostic(ReportDiagnosticSeverity.error, path, err),
            );
          }
      }
    }
    check(
      'Settings/Page@visibleWhen',
      template.visibleWhen,
      expression: true,
    );
    check('Settings/Watermark', template.watermark?.text);
    check(
      'Settings/Watermark@visibleWhen',
      template.watermark?.visibleWhen,
      expression: true,
    );
    for (final ReportBand b in template.bands) {
      final String bp = 'Bands/${b.kind.xmlName}';
      if (b.kind == ReportBandKind.detail && b.level > 0) {
        final int? parent = template.parentSection(b.section);
        final ReportBand? outer = parent == null
            ? null
            : template.bandIn(ReportBandKind.detail, parent);
        final String? problem = outer == null
            ? 'There is no detail band above to print this one inside'
            : outer.elements.any((ReportElement e) => e is ReportTableElement)
            ? 'The detail band above has a table: nothing can print inside '
                  'its rows. Use texts instead of a table'
            : null;
        if (problem != null) {
          out.add(
            ReportDiagnostic(
              ReportDiagnosticSeverity.warning,
              '$bp@level',
              problem,
            ),
          );
        }
      }
      check('$bp@dataSet', b.dataSet, expression: true);
      check('$bp@groupBy', b.groupBy, expression: true);
      check('$bp@filter', b.filter, expression: true);
      check('$bp@visibleWhen', b.visibleWhen, expression: true);
      check('$bp@copies', b.copies, expression: true);
      check('$bp@crossDataSet', b.crossDataSet, expression: true);
      check('$bp@crossBy', b.crossBy, expression: true);
      for (final (String name, String? sortBy) in <(String, String?)>[
        ('sortBy', b.sortBy),
        ('crossSortBy', b.crossSortBy),
      ]) {
        if (sortBy != null) {
          for (final ({String source, bool? descending}) key
              in ReportExpression.sortKeys(sortBy)) {
            check('$bp@$name', key.source, expression: true);
          }
        }
      }
      for (int i = 0; i < b.elements.length; i++) {
        final ReportElement e = b.elements[i];
        final String ep = '$bp/${e.displayName}[$i]';
        check('$ep@visibleWhen', e.visibleWhen, expression: true);
        switch (e) {
          case ReportTextElement(:final String text):
            check(ep, text);
          case ReportImageElement(:final String source):
            check(ep, source);
          case ReportWordElement(:final String source):
            check(ep, source);
          case ReportBarcodeElement(:final String data):
            check(ep, data);
          case ReportTableElement():
            check('$ep@dataSet', e.dataSet, expression: true);
            for (int c = 0; c < e.columns.length; c++) {
              check('$ep/Column[$c]', e.columns[c].header);
            }
            for (int c = 0; c < e.cells.length; c++) {
              check('$ep/Cell[$c]', e.cells[c].template);
            }
            for (int c = 0; c < e.footerCells.length; c++) {
              check('$ep/FooterCell[$c]', e.footerCells[c].template);
            }
          case ReportShapeElement():
            check('$ep@checkedWhen', e.checkedWhen, expression: true);
          case ReportChartElement():
            check('$ep@dataSet', e.dataSet, expression: true);
            check('$ep@title', e.title);
            check('$ep@category', e.category, expression: true);
            for (int s = 0; s < e.series.length; s++) {
              check('$ep/Series[$s]', e.series[s].name);
              check(
                '$ep/Series[$s]@value',
                e.series[s].value,
                expression: true,
              );
            }
            for (int p = 0; p < e.points.length; p++) {
              check('$ep/Point[$p]', e.points[p].label);
              check('$ep/Point[$p]@value', e.points[p].value, expression: true);
            }
          case ReportCrosstabElement():
            check('$ep@dataSet', e.dataSet, expression: true);
            check('$ep@rowField', e.rowField, expression: true);
            check('$ep@columnField', e.columnField, expression: true);
            check('$ep@valueField', e.valueField, expression: true);
          case ReportSubreportElement():
            check('$ep@dataSet', e.dataSet, expression: true);
        }
      }
    }
    return out;
  }

  ReportGenerator _generator(QudsExpressionEngine engine, DateTime now) {
    return ReportGenerator(
      template: template,
      engine: engine,
      shaper: ReportTextShaper(fonts),
      images: images,
      shapes: shapes,
      documents: documents,
      now: now,
      userName: userName,
      variableOverrides: <String, ReportValue>{
        for (final MapEntry<String, Object?> e in variables.entries)
          e.key: ReportValue.from(e.value),
      },
      strict: strict,
      imageLoader: imageLoader,
    );
  }

  static ReportRecord _record(Map<String, Object?> data) {
    final ReportValue v = ReportValue.from(data);
    return v is ReportRecord ? v : ReportRecord.empty;
  }

  /// [data] merged over the host [QudsReportEngine.data], converted to
  /// typed values, with [ReportTemplate.dataSchema] applied: field and
  /// column types coerced (`'12.5'` → 12.5) and calculated columns added to
  /// every row. This is what exports and the designer's data explorer see.
  ReportRecord prepare([Map<String, Object?>? data]) {
    final QudsExpressionEngine engine = expressions;
    return _prepare(
      data,
      engine,
      _generator(engine, clock?.call() ?? DateTime.now()),
    );
  }

  /// Runs the queries of [ReportTemplate.dataSchema] and returns [data] with
  /// their rows, ready for an export:
  ///
  /// ```dart
  /// final Map<String, Object?> data = await engine.loadQueries(
  ///   <String, ReportSqlConnector>{'oracle': connector},
  ///   data: <String, Object?>{'company': company},
  /// );
  /// await engine.exportToPdf(data);
  /// ```
  ///
  /// `:name` in a query takes the value of the report variable `name`, or of
  /// the single value `Data.name`, or else of the expression for it in
  /// [ReportDataTable.parameters]. Set [variables] first: what scripts change
  /// comes too late. A table without connection uses the only one there is.
  ///
  /// The query of `orders.lines` runs for each row of `orders`, which can come
  /// from [data] or from a query, and puts its rows in the `lines` of that row.
  /// `:name` is then first a column of the row, and of the rows around it. Rows
  /// with the same values run it once, and a [ReportSqlBatchConnector] gets
  /// many at a time.
  ///
  /// Throws a [ReportSqlException] with the name of the table when a query
  /// fails, or when it has more than [maxRows] rows, because a report that
  /// lacks rows without saying so is worse than none. With [onTruncated] the
  /// first rows are used, and it is called instead.
  Future<Map<String, Object?>> loadQueries(
    Map<String, ReportSqlConnector> connectors, {
    Map<String, Object?>? data,
    int? maxRows,
    void Function(String table)? onTruncated,
  }) async {
    final ReportData out = ReportData(
      ReportData.copyMap(data ?? const <String, Object?>{}),
    );
    if (!template.dataSchema.tables.any((ReportDataTable t) => t.isQuery)) {
      return out.values;
    }
    ReportScope? scope;
    for (final ReportDataTable table in _queriesInOrder()) {
      try {
        final ReportScope values = scope ??= _queryScope(out.values);
        final bool truncated;
        final int count;
        if (_isRowQuery(table, values.data)) {
          final List<String> path = _path(table.name);
          _ownList(out.values, path.first);
          final List<_ListRow> parents = _listRows(out.values, table, values);
          final ReportRowQueryResult result = await _runForRows(
            table,
            connectors,
            parents,
            maxRows: maxRows,
          );
          for (int i = 0; i < parents.length; i++) {
            final Map<String, Object?> into = parents[i].into;
            // Rows with the same values must not share what goes into them.
            into[_nameIn(into, path.last)] = <Map<String, Object?>>[
              for (final Map<String, Object?> r in result.byRow[i])
                Map<String, Object?>.of(r),
            ];
          }
          truncated = result.all.truncated;
          count = result.all.rows.length;
        } else {
          final ReportSqlResult result = await _run(
            table,
            connectors,
            values,
            maxRows,
          );
          out.setTable(table.name, result.rows);
          truncated = result.truncated;
          count = result.rows.length;
        }
        if (truncated) {
          if (onTruncated == null) {
            throw ReportSqlException('The query has more than $count rows');
          }
          onTruncated(table.name);
        }
        scope = null;
      } on ReportSqlException catch (e) {
        throw ReportSqlException('${table.name}: ${e.message}');
      }
    }
    return out.values;
  }

  /// Most times that the query of a list inside another one runs, without
  /// counting the rows that have the same values.
  static const int maxRowQueryRuns = 5000;

  /// Most rows of a query that runs for each row, all runs together.
  static const int maxRowQueryRows = 100000;

  static const int _batch = 200;

  /// Runs the query of [table] alone. See [loadQueries]. One that runs for
  /// each row of a list gives the rows of all of them.
  Future<ReportSqlResult> runQuery(
    ReportDataTable table,
    Map<String, ReportSqlConnector> connectors, {
    ReportScope? scope,
    Map<String, Object?>? data,
    int? maxRows,
  }) async {
    final ReportScope values = scope ?? _queryScope(data);
    if (scope == null && _isRowQuery(table, values.data)) {
      return (await runRowQuery(
        table,
        connectors,
        data: data,
        maxRows: maxRows,
      )).all;
    }
    return _run(table, connectors, values, maxRows);
  }

  /// Whether the query of [table] runs for each row of a list: a table that
  /// is declared, or one of [data].
  bool isRowQuery(ReportDataTable table, {Map<String, Object?>? data}) =>
      _isRowQuery(table, _record(_hostData(data)));

  /// Runs the query of [table] for each row of the list that it is in, or
  /// for the first [maxParents]. See [loadQueries].
  Future<ReportRowQueryResult> runRowQuery(
    ReportDataTable table,
    Map<String, ReportSqlConnector> connectors, {
    Map<String, Object?>? data,
    int? maxRows,
    int? maxParents,
  }) {
    final Map<String, Object?> all = _hostData(data);
    final ReportScope scope = _queryScope(data);
    final List<_ListRow> rows = _listRows(all, table, scope);
    if (rows.isEmpty) {
      final List<String> path = _path(table.name);
      throw ReportSqlException(
        '"${path.take(path.length - 1).join('.')}" has no rows to run the '
        'query for',
      );
    }
    return _runForRows(
      table,
      connectors,
      maxParents == null ? rows : rows.take(maxParents).toList(),
      maxRows: maxRows,
    );
  }

  Map<String, Object?> _hostData(Map<String, Object?>? data) =>
      (ReportData(this.data.toMap())
            ..merge(data ?? const <String, Object?>{}))
          .values;

  ReportScope _queryScope(Map<String, Object?>? data) => _generator(
    expressions,
    clock?.call() ?? DateTime.now(),
  ).baseScope(_record(_hostData(data)));

  /// The query tables, each one after those that it takes its values from.
  List<ReportDataTable> _queriesInOrder() {
    final List<ReportDataTable> left = <ReportDataTable>[
      for (final ReportDataTable t in template.dataSchema.tables)
        if (t.isQuery) t,
    ];
    bool uses(ReportDataTable t, ReportDataTable other) {
      final String name = _path(other.name).join('.').toLowerCase();
      return '${_path(t.name).join('.').toLowerCase()}.'.startsWith('$name.') ||
          t.parameters.values.any(
            (String x) => RegExp(
              '\\bdata\\s*\\.\\s*${RegExp.escape(name)}\\b',
              caseSensitive: false,
            ).hasMatch(x),
          );
    }

    final List<ReportDataTable> out = <ReportDataTable>[];
    while (left.isNotEmpty) {
      final int next = left.indexWhere(
        (ReportDataTable t) => !left.any(
          (ReportDataTable o) => !identical(o, t) && uses(t, o),
        ),
      );
      // Two that need each other run as they are written.
      out.add(left.removeAt(next < 0 ? 0 : next));
    }
    return out;
  }

  bool _isRowQuery(ReportDataTable table, ReportRecord data) {
    if (template.dataSchema.parentOf(table.name) != null) {
      return true;
    }
    final List<String> path = _path(table.name);
    ReportValue? at = data;
    for (final String s in path.take(path.length - 1)) {
      if (at is! ReportRecord) {
        break;
      }
      at = at.field(s);
    }
    return at is ReportList;
  }

  static String _nameIn(Map<String, Object?> map, String name) {
    final String lower = name.toLowerCase();
    return map.keys.firstWhere(
      (String k) => k.toLowerCase() == lower,
      orElse: () => name,
    );
  }

  /// Copies [name] of the host data into [out], to put lists into its rows.
  void _ownList(Map<String, Object?> out, String name) {
    final String key = _nameIn(out, name);
    if (out.containsKey(key)) {
      return;
    }
    final Map<String, Object?> host = this.data.values;
    final String own = _nameIn(host, name);
    if (host.containsKey(own)) {
      out[own] = ReportData.copyValue(host[own]);
    }
  }

  /// The rows of the list that [table] is in, over any number of levels, each
  /// with the scope that its query takes its values from.
  List<_ListRow> _listRows(
    Map<String, Object?> data,
    ReportDataTable table,
    ReportScope scope,
  ) {
    final List<String> path = _path(table.name);
    final QudsExpressionEngine engine = expressions;
    final List<_ListRow> out = <_ListRow>[];
    void walk(Object? at, int depth, ReportScope scope) {
      if (at is List<Object?>) {
        final String name = path.take(depth).join('.');
        final ReportDataTable? list = template.dataSchema.table(name);
        final List<(ReportDataColumn, ReportExpression?)> calculated =
            list == null
            ? const <(ReportDataColumn, ReportExpression?)>[]
            : _calculated(list);
        for (int i = 0; i < at.length; i++) {
          ReportValue row = ReportValue.from(at[i]);
          if (list != null) {
            row = _row(
              row,
              i,
              list,
              calculated,
              engine,
              scope.row == null ? scope : scope.copyWith(parent: scope),
            );
          }
          walk(
            at[i],
            depth,
            ReportScope(
              data: scope.data,
              variables: scope.variables,
              system: scope.system,
              row: row,
              rowIndex: i,
              datasetPath: name,
              parent: scope.row == null ? null : scope,
            ),
          );
        }
      } else if (at is Map<String, Object?>) {
        if (depth == path.length - 1) {
          out.add((into: at, scope: scope));
        } else {
          walk(at[_nameIn(at, path[depth])], depth + 1, scope);
        }
      }
    }

    walk(data, 0, scope);
    return out;
  }

  Future<ReportRowQueryResult> _runForRows(
    ReportDataTable table,
    Map<String, ReportSqlConnector> connectors,
    List<_ListRow> rows, {
    int? maxRows,
  }) async {
    final ReportSqlConnector connector = _connector(table, connectors);
    final int most = maxRows ?? maxRowQueryRows;
    // Many rows ask for the same: the product of each line, for one.
    final Map<String, int> known = <String, int>{};
    final List<ReportSqlQuery> queries = <ReportSqlQuery>[];
    final List<int> runOf = <int>[];
    for (final _ListRow row in rows) {
      final ReportSqlQuery q = _bind(table, row.scope, maxRows);
      final String key = <Object?>[
        q.sql,
        for (final MapEntry<String, Object?> e in q.parameters.entries)
          '${e.key}:${e.value.runtimeType}:${'${e.value}'.length}:${e.value}',
      ].join('|');
      runOf.add(
        known.putIfAbsent(key, () {
          queries.add(q);
          return queries.length - 1;
        }),
      );
      if (queries.length > maxRowQueryRuns) {
        throw const ReportSqlException(
          'The query would run more than $maxRowQueryRuns times',
        );
      }
    }
    final List<ReportSqlResult> results = <ReportSqlResult>[];
    var read = 0;
    var truncated = false;
    if (connector is ReportSqlBatchConnector) {
      for (int i = 0; i < queries.length && read <= most; i += _batch) {
        final List<ReportSqlQuery> some = queries.skip(i).take(_batch).toList();
        final List<ReportSqlResult> got = await connector.runAll(some);
        if (got.length != some.length) {
          throw const ReportSqlException('The connection left out a result');
        }
        results.addAll(got);
        for (final ReportSqlResult r in got) {
          read += r.rows.length;
        }
      }
    } else {
      for (int i = 0; i < queries.length && read <= most; i++) {
        results.add(await connector.run(queries[i]));
        read += results.last.rows.length;
      }
    }
    if (results.isNotEmpty) {
      _checkColumns(results.first);
    }
    final List<List<Map<String, Object?>>> byRow =
        <List<Map<String, Object?>>>[];
    final List<Map<String, Object?>> all = <Map<String, Object?>>[];
    for (final int run in runOf) {
      final ReportSqlResult? r = run < results.length ? results[run] : null;
      List<Map<String, Object?>> found =
          r?.rows ?? const <Map<String, Object?>>[];
      if (r == null || r.truncated) {
        truncated = true;
      }
      if (all.length + found.length > most) {
        truncated = true;
        found = found.take(most - all.length).toList();
      }
      byRow.add(found);
      all.addAll(found);
    }
    return ReportRowQueryResult(
      all: ReportSqlResult(
        columns: results.isEmpty
            ? const <({String name, ReportDataType type})>[]
            : results.first.columns,
        rows: all,
        truncated: truncated,
      ),
      byRow: byRow,
      runs: results.length,
    );
  }

  Future<ReportSqlResult> _run(
    ReportDataTable table,
    Map<String, ReportSqlConnector> connectors,
    ReportScope values,
    int? maxRows,
  ) async {
    final ReportSqlConnector connector = _connector(table, connectors);
    final ReportSqlResult result = await connector.run(
      _bind(table, values, maxRows),
    );
    _checkColumns(result);
    return result;
  }

  static ReportSqlConnector _connector(
    ReportDataTable table,
    Map<String, ReportSqlConnector> connectors,
  ) {
    final String? problem = ReportSql.check(table.sql);
    if (problem != null) {
      throw ReportSqlException(problem);
    }
    final String wanted = table.connection.toLowerCase();
    ReportSqlConnector? connector;
    for (final MapEntry<String, ReportSqlConnector> e in connectors.entries) {
      if (e.key.toLowerCase() == wanted ||
          (wanted.isEmpty && connectors.length == 1)) {
        connector = e.value;
      }
    }
    if (connector == null) {
      throw ReportSqlException(
        wanted.isEmpty
            ? 'The query has no connection'
            : 'Unknown connection "${table.connection}"',
      );
    }
    return connector;
  }

  ReportSqlQuery _bind(ReportDataTable table, ReportScope scope, int? maxRows) {
    Object? valueOf(String name) {
      if (table.parameter(name) case final String source) {
        try {
          return expressions
              .evaluate(ReportExpression.parse(source), scope)
              .toDart();
        } on ReportExpressionException catch (e) {
          throw ReportSqlException('Parameter :$name: $e');
        }
      }
      // The row, and then the rows around it.
      for (ReportScope? s = scope; s != null; s = s.parent) {
        if (s.row case final ReportRecord row) {
          final ReportValue? v = row.field(name);
          if (v != null && v is! ReportRecord && v is! ReportList) {
            return v.toDart();
          }
        }
      }
      final ReportValue? value =
          scope.variables.field(name) ?? scope.data.field(name);
      if (value == null || value is ReportRecord) {
        throw ReportSqlException(
          scope.row == null
              ? 'Parameter :$name is not a variable of the report'
              : 'Parameter :$name is not a column of the row, nor a variable '
                    'of the report',
        );
      }
      return value.toDart();
    }

    return ReportSql.bind(table.sql, valueOf, maxRows: maxRows);
  }

  static void _checkColumns(ReportSqlResult result) {
    final Set<String> names = <String>{};
    for (final ({String name, ReportDataType type}) c in result.columns) {
      if (!ReportData.isValidName(c.name)) {
        throw ReportSqlException(
          'Column "${c.name}" needs an alias: letters, digits and _',
        );
      }
      if (!names.add(c.name.toLowerCase())) {
        throw ReportSqlException('Column "${c.name}" is there twice');
      }
    }
  }

  ReportRecord _prepare(
    Map<String, Object?>? data,
    QudsExpressionEngine engine,
    ReportGenerator generator,
  ) {
    final Map<String, Object?> merged;
    if (this.data.values.isEmpty) {
      merged = data ?? const <String, Object?>{};
    } else if (data == null || data.isEmpty) {
      merged = this.data.values;
    } else {
      merged = (ReportData(this.data.toMap())..merge(data)).values;
    }
    final ReportRecord record = _record(merged);
    final ReportDataSchema schema = template.dataSchema;
    if (schema.isEmpty) {
      return record;
    }
    return _applySchema(record, schema, engine, generator);
  }

  ReportRecord _applySchema(
    ReportRecord root,
    ReportDataSchema schema,
    QudsExpressionEngine engine,
    ReportGenerator generator,
  ) {
    var out = root;
    for (final ReportDataField f in schema.fields) {
      // As with the columns of a table, text is also the type of what has none:
      // numbers and dates stay what they are.
      if (f.type != ReportDataType.text) {
        out = _updateAt(out, _path(f.name), f.type.coerceValue);
      }
    }
    for (final ReportDataTable table in schema.tables) {
      final List<(ReportDataColumn, ReportExpression?)> calculated =
          _calculated(table);
      out =
          _updateRows(out, _path(table.name), generator.baseScope(out), (
                ReportValue value,
                ReportScope scope,
              ) {
                if (value is! ReportList) {
                  return value;
                }
                return ReportList(<ReportValue>[
                  for (int i = 0; i < value.items.length; i++)
                    _row(
                      value.items[i],
                      i,
                      table,
                      calculated,
                      engine,
                      scope,
                    ),
                ]);
              })
              as ReportRecord;
    }
    return out;
  }

  List<(ReportDataColumn, ReportExpression?)> _calculated(
    ReportDataTable table,
  ) {
    final List<(ReportDataColumn, ReportExpression?)> out =
        <(ReportDataColumn, ReportExpression?)>[];
    for (final ReportDataColumn c in table.columns) {
      if (!c.isCalculated) {
        continue;
      }
      try {
        out.add((c, ReportExpression.parse(c.expression!)));
      } on ReportExpressionException {
        if (strict) {
          rethrow;
        }
        out.add((c, null));
      }
    }
    return out;
  }

  /// [value] with what is at [path] replaced by [update], in every row of the
  /// lists on the way. The scope has those rows as its parents.
  static ReportValue _updateRows(
    ReportValue value,
    List<String> path,
    ReportScope scope,
    ReportValue Function(ReportValue value, ReportScope scope) update,
  ) {
    if (path.isEmpty) {
      return update(value, scope);
    }
    if (value is ReportRecord) {
      final String? key = _key(value.fields, path.first);
      if (key == null) {
        return value;
      }
      final ReportValue current = value.fields[key]!;
      final ReportValue next = _updateRows(
        current,
        path.sublist(1),
        scope,
        update,
      );
      return identical(next, current)
          ? value
          : ReportRecord(<String, ReportValue>{...value.fields, key: next});
    }
    if (value is ReportList) {
      var changed = false;
      final List<ReportValue> items = <ReportValue>[
        for (int i = 0; i < value.items.length; i++)
          () {
            final ReportValue row = value.items[i];
            final ReportValue next = _updateRows(
              row,
              path,
              scope.copyWith(
                parent: scope.copyWith(row: row, rowIndex: i),
              ),
              update,
            );
            changed = changed || !identical(next, row);
            return next;
          }(),
      ];
      return changed ? ReportList(items) : value;
    }
    return value;
  }

  ReportValue _row(
    ReportValue row,
    int index,
    ReportDataTable table,
    List<(ReportDataColumn, ReportExpression?)> calculated,
    QudsExpressionEngine engine,
    ReportScope base,
  ) {
    if (row is! ReportRecord) {
      return row;
    }
    final Map<String, ReportValue> fields = Map<String, ReportValue>.of(
      row.fields,
    );
    for (final ReportDataColumn c in table.columns) {
      if (c.isCalculated || c.type == ReportDataType.text) {
        continue;
      }
      final String? key = _key(fields, c.name);
      if (key != null) {
        fields[key] = c.type.coerceValue(fields[key]!);
      }
    }
    for (final (ReportDataColumn c, ReportExpression? x) in calculated) {
      ReportValue v = ReportNull.instance;
      if (x != null) {
        try {
          v = engine.evaluate(
            x,
            base.copyWith(
              row: ReportRecord(fields),
              rowIndex: index,
              datasetPath: table.name,
            ),
          );
        } on ReportExpressionException {
          if (strict) {
            rethrow;
          }
        }
      }
      fields[_key(fields, c.name) ?? c.name] = c.type == ReportDataType.text
          ? v
          : c.type.coerceValue(v);
    }
    return ReportRecord(fields);
  }

  static List<String> _path(String path) => <String>[
    for (final String s in ReportData.normalizePath(path).split('.'))
      if (s.isNotEmpty) s,
  ];

  static String? _key(Map<String, ReportValue> fields, String name) {
    if (fields.containsKey(name)) {
      return name;
    }
    final String lower = name.toLowerCase();
    for (final String k in fields.keys) {
      if (k.toLowerCase() == lower) {
        return k;
      }
    }
    return null;
  }

  /// [root] with the value at [path] replaced by [update] (unchanged when
  /// the path does not exist).
  static ReportRecord _updateAt(
    ReportRecord root,
    List<String> path,
    ReportValue Function(ReportValue) update,
  ) {
    if (path.isEmpty) {
      return root;
    }
    final String? key = _key(root.fields, path.first);
    if (key == null) {
      return root;
    }
    final ReportValue current = root.fields[key]!;
    final ReportValue next;
    if (path.length == 1) {
      next = update(current);
    } else if (current is ReportRecord) {
      next = _updateAt(current, path.sublist(1), update);
    } else {
      return root;
    }
    if (identical(next, current)) {
      return root;
    }
    return ReportRecord(<String, ReportValue>{...root.fields, key: next});
  }

  /// Paginated layout (what the PDF writer and the designer preview paint).
  ReportDocumentLayout layout(Map<String, Object?> data) {
    final QudsExpressionEngine engine = expressions;
    final ReportGenerator generator = _generator(
      engine,
      clock?.call() ?? DateTime.now(),
    );
    final ReportDocumentLayout result = generator.generate(
      _prepare(data, engine, generator),
    );
    if (!fonts.isEmpty) {
      return result;
    }
    return ReportDocumentLayout(
      template: result.template,
      pageWidth: result.pageWidth,
      pageHeight: result.pageHeight,
      pages: result.pages,
      fonts: result.fonts,
      flow: result.flow,
      printed: result.printed,
      parts: result.parts,
      warnings: <String>[
        'No font registered: only WinAnsi Latin text is drawn (Helvetica)',
        ...result.warnings,
      ],
    );
  }

  /// PDF bytes for [data].
  Uint8List exportToPdfSync(
    Map<String, Object?> data, {
    PdfSaveOptions options = const PdfSaveOptions(),
  }) => ReportPdfWriter(author: userName, options: options).write(layout(data));

  /// PDF bytes for [data].
  Future<Uint8List> exportToPdf(
    Map<String, Object?> data, {
    PdfSaveOptions options = const PdfSaveOptions(),
  }) async => exportToPdfSync(data, options: options);

  /// XLSX bytes for [data].
  Uint8List exportToExcelSync(Map<String, Object?> data) =>
      const ReportXlsxWriter().write(layout(data));

  /// XLSX bytes for [data].
  Future<Uint8List> exportToExcel(Map<String, Object?> data) async =>
      exportToExcelSync(data);

  /// DOCX bytes for [data].
  Uint8List exportToWordSync(Map<String, Object?> data) {
    final QudsExpressionEngine engine = expressions;
    final DateTime now = clock?.call() ?? DateTime.now();
    final ReportGenerator generator = _generator(engine, now);
    final ReportRecord record = _prepare(data, engine, generator);
    final ReportDocumentLayout laid = generator.generate(record);
    return ReportDocxWriter(
      engine: engine,
      scope: generator.baseScope(record, totalPages: laid.pages.length),
    ).write(laid);
  }

  /// DOCX bytes for [data].
  Future<Uint8List> exportToWord(Map<String, Object?> data) async =>
      exportToWordSync(data);

  /// [format] bytes for [data] (merged over the host [QudsReportEngine.data]).
  Uint8List exportSync(
    ReportExportFormat format, {
    Map<String, Object?>? data,
    PdfSaveOptions options = const PdfSaveOptions(),
  }) {
    final Map<String, Object?> d = data ?? const <String, Object?>{};
    return switch (format) {
      ReportExportFormat.pdf => exportToPdfSync(d, options: options),
      ReportExportFormat.xlsx => exportToExcelSync(d),
      ReportExportFormat.docx => exportToWordSync(d),
    };
  }

  /// [format] bytes for [data] (merged over the host [QudsReportEngine.data]).
  Future<Uint8List> export(
    ReportExportFormat format, {
    Map<String, Object?>? data,
    PdfSaveOptions options = const PdfSaveOptions(),
  }) async => exportSync(format, data: data, options: options);

  /// Names of every named element, in band order.
  List<String> get elementNames => <String>[
    for (final (ReportBand _, ReportElement e) in template.allElements)
      if (e.name != null && e.name!.isNotEmpty) e.name!,
  ];

  /// Element named [name] (case-insensitive), or null.
  ReportElement? element(String name) => template.elementNamed(name)?.$2;

  /// Element named [name] as a [T].
  ///
  /// Throws [ReportElementException] when no element has the name or it is
  /// not a [T].
  T elementAs<T extends ReportElement>(String name) => _named<T>(name).$2;

  (ReportBand, T) _named<T extends ReportElement>(String name) {
    final (ReportBand, ReportElement)? pair = template.elementNamed(name);
    if (pair == null) {
      throw ReportElementException('No element named "$name"');
    }
    final (ReportBand band, ReportElement e) = pair;
    if (e is! T) {
      throw ReportElementException(
        'Element "$name" is ${e.displayName}, not $T',
      );
    }
    return (band, e);
  }

  /// Sets the text of text element [name]. `{{ }}` placeholders are still
  /// evaluated; pass [literal] to print [text] exactly as given.
  void setText(String name, String text, {bool literal = false}) {
    elementAs<ReportTextElement>(name).text = literal
        ? text.replaceAll('{{', "{{'{{'}}")
        : text;
  }

  /// Draws [bytes] (PNG / JPEG) in image element [name]: they are stored in
  /// [images] under the element's name.
  void setImage(String name, Uint8List bytes) {
    final ReportImageElement e = elementAs<ReportImageElement>(name);
    final String key = e.name!;
    images[key] = bytes;
    e.source = key;
  }

  /// Prints [docx] in Word document element [name]: the bytes are stored in
  /// [documents] under the element's name.
  void setDocument(String name, Uint8List docx) {
    final ReportWordElement e = elementAs<ReportWordElement>(name);
    final String key = e.name!;
    documents[key] = docx;
    e.source = key;
  }

  /// Sets the encoded value of barcode element [name].
  void setBarcode(String name, String value) {
    elementAs<ReportBarcodeElement>(name).data = value;
  }

  /// Feeds the rows of table element [name]. They go into [data] at the
  /// table's data set path (its band's when it has none; the element name
  /// when neither has one, which then becomes the table's data set).
  void setTableRows(String name, Iterable<Map<String, Object?>> rows) {
    final (ReportBand band, ReportTableElement table) =
        _named<ReportTableElement>(name);
    data.setTable(
      _rowsPath(table, table.dataSet, band, (String p) => table.dataSet = p),
      rows,
    );
  }

  /// Feeds the rows of chart element [name] (same path rules as
  /// [setTableRows]); its series and category read them.
  void setChartRows(String name, Iterable<Map<String, Object?>> rows) {
    final (ReportBand band, ReportChartElement chart) =
        _named<ReportChartElement>(name);
    data.setTable(
      _rowsPath(chart, chart.dataSet, band, (String p) => chart.dataSet = p),
      rows,
    );
  }

  static String _rowsPath(
    ReportElement e,
    String? own,
    ReportBand band,
    void Function(String) assign,
  ) {
    if (own != null && own.trim().isNotEmpty) {
      return own.trim();
    }
    final String? bandSet = band.kind == ReportBandKind.detail
        ? band.dataSet
        : null;
    if (bandSet != null && bandSet.trim().isNotEmpty) {
      return bandSet.trim();
    }
    final String path = e.name!;
    assign(path);
    return path;
  }

  /// Replaces chart [name]'s data with fixed [points] (label → value, in
  /// order); its data set and series are cleared.
  void setChartPoints(String name, Map<String, num> points) {
    final ReportChartElement chart = elementAs<ReportChartElement>(name);
    chart
      ..dataSet = null
      ..series.clear()
      ..points.replaceRange(0, chart.points.length, <ReportChartPoint>[
        for (final MapEntry<String, num> p in points.entries)
          ReportChartPoint(label: p.key, value: '${p.value}'),
      ]);
  }

  /// Shows or hides element [name] in every export.
  void setVisible(String name, bool visible) {
    _named<ReportElement>(name).$2.visibleWhen = visible ? null : 'false';
  }
}

/// A row of a list, with the scope of what it holds.
typedef _ListRow = ({Map<String, Object?> into, ReportScope scope});
