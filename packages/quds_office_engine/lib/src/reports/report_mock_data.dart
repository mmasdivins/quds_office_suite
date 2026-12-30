/// Sample data inferred from a template's bindings, for designer previews.
library;

import 'report_expression.dart';
import 'report_template.dart';
import 'report_xml.dart';

/// Builds plausible data for every binding a template uses, so a designer can
/// preview pagination, grouping, and totals before real data exists.
///
/// Row fields (`item.qty`, `SUM(items.total)`) become rows of the detail data
/// set; other paths (`invoiceNo`, `Data.customer.name`) become nested records.
/// Values follow the field name: `qty` → integers, `price` / `total` →
/// amounts (with `total = qty × price` when both exist), `date` → dates,
/// `category` / `groupBy` keys → a small set of repeating groups.
abstract final class ReportMockData {
  /// Data for [template] with [rows] detail rows.
  static Map<String, Object?> infer(
    ReportTemplate template, {
    int rows = 12,
    DateTime? now,
  }) {
    final _Bindings b = _Bindings.of(template);
    final DateTime today = now ?? DateTime(2026, 1, 1);
    final Map<String, Object?> data = <String, Object?>{};
    for (final String path in b.scalars) {
      _put(data, path.split('.'), _scalar(path, template.isRtl, today));
    }
    final List<String> fields = b.rowFields.toList()..sort();
    for (final String set in b.datasets) {
      if (b.nested.containsKey(set)) {
        continue;
      }
      _put(data, set.split('.'), <Map<String, Object?>>[
        for (int i = 0; i < rows; i++)
          _row(fields, i, b.groupFields, template.isRtl, today),
      ]);
    }
    // Lists inside rows, the outer ones first.
    final List<String> inner = b.nested.keys.toList()
      ..sort(
        (String x, String y) =>
            x.split('.').length.compareTo(y.split('.').length),
      );
    for (final String path in inner) {
      final List<String> own = b.nested[path]!.toList()..sort();
      var i = 0;
      _fill(
        data,
        path.split('.'),
        () => <Map<String, Object?>>[
          for (int k = 0; k < 3; k++)
            _row(own, i++, b.groupFields, template.isRtl, today),
        ],
      );
    }
    return data;
  }

  /// Puts [rows] at [path] in every row of the lists on the way.
  static void _fill(
    Object? into,
    List<String> path,
    List<Map<String, Object?>> Function() rows,
  ) {
    switch (into) {
      case final List<Object?> list:
        for (final Object? row in list) {
          _fill(row, path, rows);
        }
      case final Map<String, Object?> map when path.length == 1:
        map[path.first] = rows();
      case final Map<String, Object?> map:
        _fill(
          map.putIfAbsent(path.first, () => <String, Object?>{}),
          path.sublist(1),
          rows,
        );
    }
  }

  /// Data-set paths (without a `Data.` prefix) used by [template]. A list
  /// inside the rows of another has the path of both: `orders.lines`.
  static List<String> datasets(ReportTemplate template) =>
      _Bindings.of(template).datasets.toList();

  /// Row field names used by [template] (`item.qty` → `qty`).
  static List<String> rowFields(ReportTemplate template) =>
      _Bindings.of(template).rowFields.toList()..sort();

  static void _put(Map<String, Object?> into, List<String> path, Object? v) {
    if (path.isEmpty) {
      return;
    }
    if (path.length == 1) {
      into[path.first] = v;
      return;
    }
    final Object? existing = into[path.first];
    final Map<String, Object?> child = existing is Map<String, Object?>
        ? existing
        : <String, Object?>{};
    into[path.first] = child;
    _put(child, path.sublist(1), v);
  }

  static Map<String, Object?> _row(
    List<String> fields,
    int i,
    Set<String> groupFields,
    bool rtl,
    DateTime today,
  ) {
    final Map<String, Object?> row = <String, Object?>{};
    String? qtyKey;
    String? priceKey;
    for (final String f in fields) {
      final String n = f.toLowerCase();
      if (groupFields.contains(f) || _isGroup(n)) {
        row[f] = rtl
            ? const <String>['أ', 'ب', 'ج'][(i ~/ 4) % 3]
            : const <String>['A', 'B', 'C'][(i ~/ 4) % 3];
        continue;
      }
      if (_isQuantity(n)) {
        qtyKey ??= f;
        row[f] = i % 5 + 1;
      } else if (_isUnitPrice(n)) {
        priceKey ??= f;
        row[f] = ((i % 7) + 1) * 12.5;
      } else {
        row[f] = _value(f, i, rtl, today);
      }
    }
    if (qtyKey != null && priceKey != null) {
      final num qty = row[qtyKey]! as num;
      final num price = row[priceKey]! as num;
      for (final String f in fields) {
        if (_isTotal(f.toLowerCase())) {
          row[f] = qty * price;
        }
      }
    }
    return row;
  }

  static Object? _scalar(String path, bool rtl, DateTime today) {
    final String leaf = path.split('.').last;
    final String n = leaf.toLowerCase();
    if (_isCode(n)) {
      final String letters = leaf.replaceAll(RegExp(r'[^A-Za-z]'), '');
      final String prefix = letters.length >= 3
          ? letters.substring(0, 3).toUpperCase()
          : 'DOC';
      return '$prefix-${today.year}-001';
    }
    return _value(leaf, 0, rtl, today);
  }

  static Object? _value(String field, int i, bool rtl, DateTime today) {
    final String n = field.toLowerCase();
    if (n.contains('month') && !_isAmount(n) && !_isTotal(n)) {
      return (rtl ? _monthsAr : _monthsEn)[i % 12];
    }
    if (_has(n, const <String>['region', 'branch', 'city'])) {
      return rtl
          ? const <String>['طرابلس', 'بنغازي', 'مصراتة', 'سبها'][i % 4]
          : const <String>['North', 'South', 'East', 'West'][i % 4];
    }
    if (_isDate(n)) {
      return today.subtract(Duration(days: i));
    }
    if (_isBool(n)) {
      return i.isEven;
    }
    if (_isQuantity(n)) {
      return i % 5 + 1;
    }
    if (_isUnitPrice(n) || _isTotal(n) || _isAmount(n)) {
      return ((i % 7) + 1) * 12.5;
    }
    if (n.contains('percent') || n.contains('rate')) {
      return 0.05 * ((i % 3) + 1);
    }
    if (_isCode(n)) {
      return 'P${(i + 1).toString().padLeft(2, '0')}';
    }
    if (n.contains('email')) {
      return 'user${i + 1}@example.com';
    }
    if (n.contains('phone') || n.contains('mobile')) {
      return '+218 91 000 ${(i + 100).toString()}';
    }
    if (_isName(n)) {
      return rtl ? 'صنف تجريبي ${i + 1}' : 'Sample item ${i + 1}';
    }
    return '$field ${i + 1}';
  }

  static const List<String> _monthsEn = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static const List<String> _monthsAr = <String>[
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  static bool _has(String n, List<String> keys) {
    for (final String k in keys) {
      if (n.contains(k)) {
        return true;
      }
    }
    return false;
  }

  static bool _isGroup(String n) =>
      _has(n, const <String>['category', 'group', 'section']) ||
      n == 'cat' ||
      n == 'type' ||
      n == 'kind';

  static bool _isQuantity(String n) =>
      _has(n, const <String>['qty', 'quantity', 'count', 'units', 'pieces']);

  static bool _isUnitPrice(String n) =>
      _has(n, const <String>['price', 'rate', 'cost', 'unit']);

  static bool _isTotal(String n) =>
      _has(n, const <String>['total', 'subtotal', 'net', 'gross', 'sum']);

  static bool _isAmount(String n) => _has(n, const <String>[
    'amount',
    'value',
    'tax',
    'vat',
    'discount',
    'balance',
    'paid',
    'due',
    'salary',
    'fee',
    'sales',
    'revenue',
    'profit',
    'expense',
    'stock',
    'target',
  ]);

  static bool _isDate(String n) =>
      _has(n, const <String>['date', 'time', 'day', 'created', 'updated']);

  static bool _isBool(String n) =>
      (n.startsWith('is') && n.length > 2) ||
      _has(n, const <String>['active', 'enabled', 'flag']);

  static bool _isCode(String n) =>
      _has(n, const <String>['code', 'sku', 'ref', 'serial', 'number']) ||
      n == 'id' ||
      n == 'no' ||
      n.endsWith('no') ||
      n.endsWith('id');

  static bool _isName(String n) => _has(n, const <String>[
    'name',
    'desc',
    'title',
    'item',
    'product',
    'label',
    'note',
  ]);
}

class _Bindings {
  _Bindings._(this._t, this._open);

  factory _Bindings.of(ReportTemplate t) =>
      _Bindings._(t, <String>{}).._collect();

  final ReportTemplate _t;

  /// Subreports being read, one inside another.
  final Set<String> _open;
  final Set<String> scalars = <String>{};
  final Set<String> rowFields = <String>{};
  final Set<String> groupFields = <String>{};
  final Set<String> datasets = <String>{};
  final List<String> _paths = <String>[];

  static const Set<String> _rowNames = <String>{'item', 'row', 'record'};
  static const Set<String> _reserved = <String>{
    'system',
    'variables',
    'vars',
    'var',
    'group',
  };

  /// Fields of the lists inside rows, by path (`orders.lines`).
  final Map<String, Set<String>> nested = <String, Set<String>>{};

  /// Row paths of the band that is read, from its own to the outermost.
  List<String?> _rows = const <String?>[null];

  /// List that gives the columns of the band that is read.
  String? _columns;
  ReportBand? _band;

  static final RegExp _inRow = RegExp(
    r'^(?:item|row|record)\.',
    caseSensitive: false,
  );

  /// Adds the data set [source] of an element in the band that is read.
  /// What the element shows next are its fields.
  void _dataset(String? source) {
    if (source == null || source.trim().isEmpty) {
      return;
    }
    final String set = source.trim();
    final String path = _t.rowPath(_band!, dataSet: set) ?? set;
    if (_inRow.hasMatch(set) && !_inRow.hasMatch(path)) {
      nested.putIfAbsent(path, () => <String>{});
      _rows = <String?>[path, ..._rows.skip(1)];
    }
    datasets.add(_stripData(path));
  }

  /// Keeps [path], or the field that it is of a list inside rows.
  void _add(String path) {
    final List<String> parts = path.split('.');
    final bool own = _rowNames.contains(parts.first.toLowerCase());
    final String? columns = _columns;
    if (columns != null && parts.first.toLowerCase() == 'column') {
      if (parts.length > 1) {
        (nested[columns] ?? rowFields).add(parts[1]);
      }
      return;
    }
    var up = 0;
    while (!own &&
        up < parts.length &&
        up + 1 < _rows.length &&
        parts[up].toLowerCase() == 'parent') {
      up++;
    }
    if (!own && up == 0) {
      _paths.add(path);
      return;
    }
    final List<String> rest = parts.sublist(own ? 1 : up);
    if (rest.isEmpty) {
      return;
    }
    final Set<String>? fields = nested[_rows[up]];
    if (fields == null) {
      _paths.add('item.${rest.join('.')}');
    } else {
      fields.add(rest.first);
    }
  }

  void _subreport(ReportSubreportElement e) {
    final String? xml = _t.subreports[e.templateName.trim()];
    if (xml == null || xml.isEmpty || !_open.add(e.templateName.trim())) {
      _expr(e.dataSet);
      return;
    }
    // It prints the list as `items`, or the fields of a single record.
    final _Bindings inner = _Bindings._(
      QudsReportXmlParser().parse(xml).template..subreports.addAll(
        _t.subreports,
      ),
      _open,
    ).._collect();
    _open.remove(e.templateName.trim());
    if (e.dataSet?.trim().isNotEmpty ?? false) {
      _dataset(e.dataSet);
      for (final String field in inner.rowFields) {
        _add('item.$field');
      }
      return;
    }
    final bool inRow = _rows.first != null;
    for (final String path in inner.scalars) {
      _add(inRow ? 'item.$path' : path);
    }
    for (final String set in inner.datasets) {
      if (inner.nested.containsKey(set)) {
        continue;
      }
      final List<String?> before = _rows;
      _dataset(inRow ? 'item.$set' : set);
      for (final String field in inner.rowFields) {
        _add('item.$field');
      }
      _rows = before;
    }
  }

  List<String?> _rowsOf(ReportBand own) {
    final ReportBand band = _t.hostOf(own);
    final List<String?> out = <String?>[_t.rowPath(band)];
    if (band.kind == ReportBandKind.detail ||
        band.kind == ReportBandKind.groupHeader ||
        band.kind == ReportBandKind.groupFooter) {
      for (
        int? p = _t.parentSection(band.section);
        p != null;
        p = _t.parentSection(p)
      ) {
        out.add(_t.rowPath(_t.bandIn(ReportBandKind.detail, p)!));
      }
    }
    return out;
  }

  String? _columnsOf(ReportBand band) {
    final ReportBand? cross = _t.crossOf(band);
    if (cross == null) {
      return null;
    }
    final String set = cross.crossDataSet!.trim();
    return _stripData(_t.rowPath(cross, dataSet: set) ?? set);
  }

  void _collect() {
    for (final ReportBand band in _t.bands) {
      if (band.kind != ReportBandKind.detail) {
        continue;
      }
      final String? path = _t.rowPath(band);
      if (path == null) {
        continue;
      }
      datasets.add(path);
      if (_inRow.hasMatch(band.dataSet!.trim()) && !_inRow.hasMatch(path)) {
        nested.putIfAbsent(path, () => <String>{});
      }
    }
    for (final ReportBand band in _t.bands) {
      final String? columns = _columnsOf(band);
      // Its own fields, unless they are those of the rows of the report.
      if (columns != null && datasets.add(columns)) {
        nested.putIfAbsent(columns, () => <String>{});
      }
    }
    _text(_t.watermark?.text ?? '');
    _expr(_t.watermark?.visibleWhen);
    for (final ReportBand band in _t.bands) {
      _band = band;
      _rows = _rowsOf(band);
      _columns = _columnsOf(band);
      _expr(band.groupBy, groupKey: true);
      _expr(band.filter);
      _expr(band.visibleWhen);
      final String? sort = band.sortBy;
      if (sort != null) {
        try {
          for (final ({String source, bool? descending}) k
              in ReportExpression.sortKeys(sort)) {
            _expr(k.source);
          }
        } on ReportExpressionException {
          // Invalid sort specs are reported by validation, not here.
        }
      }
      final List<String?> bandRows = _rows;
      for (final ReportElement e in band.elements) {
        _rows = bandRows;
        _expr(e.visibleWhen);
        switch (e) {
          case ReportTextElement(:final String text):
            _text(text);
          case ReportImageElement(:final String source):
            if (source.contains('{{')) {
              _text(source);
            }
          case ReportWordElement(:final String source):
            if (source.contains('{{')) {
              _text(source);
            }
          case ReportBarcodeElement(:final String data):
            _text(data);
          case ReportShapeElement():
            _expr(e.checkedWhen);
          case ReportChartElement():
            _dataset(e.dataSet);
            _text(e.title);
            _expr(e.category);
            for (final ReportChartSeries s in e.series) {
              _text(s.name);
              _expr(s.value);
            }
            for (final ReportChartPoint p in e.points) {
              _text(p.label);
              _expr(p.value);
            }
          case ReportCrosstabElement():
            _dataset(e.dataSet);
            _expr(e.rowField);
            _expr(e.columnField);
            _expr(e.valueField);
          case ReportSubreportElement():
            _subreport(e);
          case ReportTableElement():
            _dataset(e.dataSet);
            for (final ReportTableColumn c in e.columns) {
              _text(c.header);
            }
            for (final ReportTableCell c in <ReportTableCell>[
              ...e.cells,
              ...e.footerCells,
            ]) {
              _text(c.template);
            }
        }
      }
    }
    for (final String name in _t.pages) {
      final ReportTemplate? page = _t.pageTemplate(name);
      if (page == null || !_open.add(name)) {
        continue;
      }
      final _Bindings own = _Bindings._(page, _open).._collect();
      _open.remove(name);
      scalars.addAll(own.scalars);
      rowFields.addAll(own.rowFields);
      groupFields.addAll(own.groupFields);
      datasets.addAll(own.datasets);
      own.nested.forEach(
        (String set, Set<String> fields) =>
            nested.putIfAbsent(set, () => <String>{}).addAll(fields),
      );
    }
    if (datasets.isEmpty && rowFields.isNotEmpty) {
      datasets.add('items');
    }
    for (final String path in _paths) {
      final List<String> parts = path.split('.');
      final String head = parts.first.toLowerCase();
      if (_rowNames.contains(head)) {
        if (parts.length > 1) {
          rowFields.add(parts[1]);
        }
        continue;
      }
      if (_reserved.contains(head)) {
        continue;
      }
      final String rest = _stripData(path);
      final String? set = _datasetOf(rest);
      if (set != null) {
        final String tail = rest.length > set.length
            ? rest.substring(set.length + 1)
            : '';
        if (tail.isNotEmpty) {
          rowFields.add(tail.split('.').first);
        }
        continue;
      }
      if (rest.isNotEmpty) {
        scalars.add(rest);
      }
    }
    if (datasets.isEmpty && rowFields.isNotEmpty) {
      datasets.add('items');
    }
    scalars.removeWhere((String s) => datasets.contains(s));
  }

  String? _datasetOf(String path) {
    for (final String set in datasets) {
      if (path == set || path.startsWith('$set.')) {
        return set;
      }
    }
    return null;
  }

  static String _stripData(String path) =>
      path.toLowerCase().startsWith('data.') ? path.substring(5) : path;

  void _text(String source) {
    if (!source.contains('{{')) {
      return;
    }
    try {
      for (final ReportExpression x in ReportTemplateText.parse(
        source,
      ).expressions) {
        final List<String> found = <String>[];
        _walk(x.root, found);
        found.forEach(_add);
      }
    } on ReportExpressionException {
      // Malformed placeholders are reported by validation, not here.
    }
  }

  void _expr(String? source, {bool groupKey = false}) {
    if (source == null || source.trim().isEmpty) {
      return;
    }
    try {
      final ReportExpression x = ReportExpression.parse(source);
      final List<String> found = <String>[];
      _walk(x.root, found);
      found.forEach(_add);
      if (groupKey) {
        for (final String p in found) {
          final List<String> parts = p.split('.');
          if (parts.length > 1 &&
              _rowNames.contains(parts.first.toLowerCase())) {
            groupFields.add(parts[1]);
          }
        }
      }
    } on ReportExpressionException {
      // Malformed expressions are reported by validation, not here.
    }
  }

  static void _walk(ReportExpr e, List<String> out) {
    final String? dotted = ReportExpression.dottedPath(e);
    if (dotted != null) {
      out.add(dotted);
      return;
    }
    switch (e) {
      case ReportLiteralExpr():
      case ReportIdentifierExpr():
        break;
      case ReportMemberExpr(:final ReportExpr target):
        _walk(target, out);
      case ReportIndexExpr(:final ReportExpr target, :final ReportExpr index):
        _walk(target, out);
        _walk(index, out);
      case ReportUnaryExpr(:final ReportExpr operand):
        _walk(operand, out);
      case ReportBinaryExpr(:final ReportExpr left, :final ReportExpr right):
        _walk(left, out);
        _walk(right, out);
      case ReportConditionalExpr(
        :final ReportExpr condition,
        :final ReportExpr whenTrue,
        :final ReportExpr whenFalse,
      ):
        _walk(condition, out);
        _walk(whenTrue, out);
        _walk(whenFalse, out);
      case ReportCallExpr(:final List<ReportExpr> arguments):
        for (final ReportExpr a in arguments) {
          _walk(a, out);
        }
    }
  }
}
