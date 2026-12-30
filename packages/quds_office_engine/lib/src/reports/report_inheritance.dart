/// Report inheritance: a `.qrep` that follows the design of a base report.
///
/// A derived report holds its whole layout, so any reader can open and print
/// it, plus a copy of the base layout as it was when the report was saved.
/// Comparing both tells what was changed in the derived report; everything
/// else is taken from the current base when [ReportInheritance.resolve] runs.
library;

import 'dart:typed_data';

import '../xml/xml_node.dart';
import '../xml/xml_reader.dart';
import 'report_diagnostic_target.dart';
import 'report_font_file.dart';
import 'report_package.dart';
import 'report_script.dart';
import 'report_template.dart';
import 'report_xml.dart';

/// Bytes of the base report stored under [report] (a file name, a database
/// key, …), or null when the host does not have it.
typedef ReportBaseResolver = Uint8List? Function(String report);

/// Package refreshed by [ReportInheritance.resolve] and what went wrong.
typedef ReportResolution = ({
  ReportPackage package,
  List<ReportDiagnostic> diagnostics,
});

/// The base report as a derived report last saw it.
class ReportBase {
  /// ReportBase API.
  ReportBase({
    required this.report,
    required this.xml,
    this.images = const <String, Uint8List>{},
    this.shapes = const <String, Uint8List>{},
    this.documents = const <String, Uint8List>{},
    this.subreports = const <String, String>{},
    this.fonts = const <String, ReportFontFiles>{},
    this.base,
  });

  /// [package] as the base stored under [report]. Its unnamed elements get
  /// names, because inherited elements are matched by name.
  factory ReportBase.of(ReportPackage package, {required String report}) {
    final ReportTemplate template = QudsReportXmlParser()
        .parse(package.xml)
        .template;
    template.assignElementNames();
    return ReportBase(
      report: report,
      xml: const QudsReportXmlWriter().write(template),
      images: package.images,
      shapes: package.shapes,
      documents: package.documents,
      subreports: package.subreports,
      fonts: package.fonts,
      base: package.base,
    );
  }

  /// Key the host finds the base report by ([ReportBaseResolver]).
  final String report;

  /// Layout of the base report.
  final String xml;

  /// Images of the base report.
  final Map<String, Uint8List> images;

  /// Shape layers of the base report.
  final Map<String, Uint8List> shapes;

  /// Word documents of the base report.
  final Map<String, Uint8List> documents;

  /// Child templates of the base report.
  final Map<String, String> subreports;

  /// Fonts of the base report.
  final Map<String, ReportFontFiles> fonts;

  /// The base of the base report, or null. Read from a file, it only has its
  /// [report] and [xml], which is what its scripts need.
  final ReportBase? base;

  /// [xml] parsed. Shared by every copy of the derived template: do not
  /// change it.
  late final ReportTemplate template = QudsReportXmlParser()
      .parse(xml)
      .template;

  late final Map<String, (ReportBand, ReportElement)> _elements =
      <String, (ReportBand, ReportElement)>{
        for (final (ReportBand, ReportElement) p in template.allElements)
          if (p.$2.name case final String name) name.toLowerCase(): p,
      };

  /// Whether [element] of the derived report comes from the base.
  bool inherits(ReportElement element) =>
      _elements.containsKey(element.name?.toLowerCase());

  /// Whether [band] of the derived report comes from the base.
  /// Child bands are matched by their host and their place below it, so
  /// [derived], the report that has [band], is needed for them.
  bool inheritsBand(ReportBand band, {ReportTemplate? derived}) {
    if (band.kind != ReportBandKind.child || derived == null) {
      return template.bandIn(band.kind, band.section, level: band.level) !=
          null;
    }
    final _BandKey key = _keyOf(derived, band);
    return template.bands.any((ReportBand b) => _keyOf(template, b) == key);
  }

  /// Band of the base report that [element] comes from, or null.
  ReportBand? bandOf(ReportElement element) =>
      _elements[element.name?.toLowerCase()]?.$1;

  /// The script [property] (`beforePrint` or `afterPrint`) that [owner], an
  /// element or band of [derived], has in the base report, or its report
  /// script when [owner] is null. Empty when it has none there, and null when
  /// [owner] is not inherited.
  String? scriptOf(ReportTemplate derived, Object? owner, String property) {
    final bool before = property == 'beforePrint';
    switch (owner) {
      case null:
        return template.script;
      case final ReportElement element:
        final ReportElement? e = _elements[element.name?.toLowerCase()]?.$2;
        return e == null ? null : (before ? e.beforePrint : e.afterPrint) ?? '';
      case final ReportBand band:
        final _BandKey key = _keyOf(derived, band);
        for (final ReportBand b in template.bands) {
          if (_keyOf(template, b) == key) {
            return (before ? b.beforePrint : b.afterPrint) ?? '';
          }
        }
    }
    return null;
  }

  /// A copy of the base element that [element] of [derived] comes from, in
  /// the coordinates of [derived]; null when it is not inherited.
  ReportElement? original(ReportTemplate derived, ReportElement element) {
    final ReportElement? found = _elements[element.name?.toLowerCase()]?.$2;
    if (found == null) {
      return null;
    }
    final ReportElement copy = found.clone();
    if (derived.coordinateOrigin != template.coordinateOrigin) {
      copy.x = derived.elementX(
        template.elementLeft(copy.x, copy.width),
        copy.width,
      );
    }
    return copy;
  }

  /// Attributes of [element] that [derived] changed; `content` stands for
  /// its text, columns, cells, or series, and `band` for a move to another
  /// band. Empty when it follows the base or is not inherited.
  Set<String> overridesOf(ReportTemplate derived, ReportElement element) {
    final ReportElement? base = original(derived, element);
    if (base == null) {
      return const <String>{};
    }
    _Node node(ReportElement e) => _Tree.of(
      ReportTemplate(
        unit: derived.unit,
        bands: <ReportBand>[
          ReportBand(
            kind: ReportBandKind.detail,
            elements: <ReportElement>[e],
          ),
        ],
      ),
    ).elements.single;

    final _Node a = node(element);
    final _Node b = node(base);
    final ReportBand? here = derived.findElement(element.id)?.$1;
    final ReportBand there = bandOf(element)!;
    return <String>{
      for (final String key in <String>{...a.attrs.keys, ...b.attrs.keys})
        if (key != 'name' && a.attrs[key] != b.attrs[key]) key,
      if (a.content != b.content) 'content',
      if (here != null &&
          _keyOf(derived, here) != _keyOf(template, there))
        'band',
    };
  }

  /// Names of the [own] files that are still those of [base].
  static List<String> unchanged<T>(Map<String, T> own, Map<String, T> base) =>
      <String>[
        for (final MapEntry<String, T> e in base.entries)
          if (own.containsKey(e.key) && _same(own[e.key], e.value)) e.key,
      ]..sort();

  static bool _same(Object? a, Object? b) {
    if (identical(a, b)) {
      return true;
    }
    if (a is Uint8List && b is Uint8List) {
      if (a.length != b.length) {
        return false;
      }
      for (int i = 0; i < a.length; i++) {
        if (a[i] != b[i]) {
          return false;
        }
      }
      return true;
    }
    if (a is ReportFontFiles && b is ReportFontFiles) {
      return _same(a.regular, b.regular) &&
          _same(a.bold, b.bold) &&
          _same(a.italic, b.italic) &&
          _same(a.boldItalic, b.boldItalic);
    }
    return a == b;
  }
}

/// Creates derived reports and brings them up to date with their base.
///
/// ```dart
/// final ReportPackage offer = ReportInheritance.derive(
///   ReportPackage.decode(baseBytes),
///   report: 'letterhead',
///   name: 'Offer',
/// );
/// // Later, after the letterhead was changed:
/// final QudsReportEngine engine = QudsReportEngine.fromPackage(
///   offerBytes,
///   baseResolver: (String report) => store[report],
/// );
/// ```
///
/// Elements are matched by name, bands by kind, section and group, and variables,
/// colors, tables and columns by name. Each property is compared on its own:
/// one that was changed in the derived report keeps its value, and any other
/// has that of the base. The text, the columns and cells, and the series and
/// points of an element count as one property each. Elements removed from
/// the base disappear; variables, colors, tables and columns stay, because
/// the derived report may use them.
abstract final class ReportInheritance {
  /// Diagnostic path of the findings of [resolve].
  static const String path = 'Base';

  /// A new report that follows [base], stored by the host under [report].
  ///
  /// Throws [ReportTemplateException] when [base] has errors.
  static ReportPackage derive(
    ReportPackage base, {
    required String report,
    String? name,
  }) {
    QudsReportXmlParser().parse(base.xml).templateOrThrow;
    final ReportBase link = ReportBase.of(base, report: report);
    final ReportTemplate template = QudsReportXmlParser()
        .parse(link.xml)
        .template;
    template.name = name ?? template.name;
    return ReportPackage(
      xml: const QudsReportXmlWriter().write(template),
      images: Map<String, Uint8List>.of(base.images),
      shapes: Map<String, Uint8List>.of(base.shapes),
      documents: Map<String, Uint8List>.of(base.documents),
      subreports: Map<String, String>.of(base.subreports),
      fonts: Map<String, ReportFontFiles>.of(base.fonts),
      sampleData: base.sampleData,
      base: link,
    );
  }

  /// [package] with everything it did not change taken from its base as it
  /// is now, and so on for the base of the base.
  ///
  /// Never throws for a base that is missing, damaged, or inherits from
  /// itself: the copy saved in the package is used and the reason is in the
  /// diagnostics. A package without a base is returned as it is.
  static ReportResolution resolve(
    ReportPackage package,
    ReportBaseResolver resolver,
  ) {
    final List<ReportDiagnostic> diagnostics = <ReportDiagnostic>[];
    return (
      package: _resolve(package, resolver, const <String>[], diagnostics),
      diagnostics: diagnostics,
    );
  }

  /// [resolve] for hosts that load reports asynchronously.
  static Future<ReportResolution> resolveAsync(
    ReportPackage package,
    Future<Uint8List?> Function(String report) load,
  ) async {
    final Map<String, Uint8List?> loaded = <String, Uint8List?>{};
    String? next = package.base?.report;
    while (next != null && !loaded.containsKey(next)) {
      final Uint8List? bytes = await load(next);
      loaded[next] = bytes;
      try {
        next = bytes == null ? null : ReportPackage.decode(bytes).base?.report;
      } on ReportPackageException {
        next = null;
      }
    }
    return resolve(package, (String report) => loaded[report]);
  }

  static ReportPackage _resolve(
    ReportPackage package,
    ReportBaseResolver resolver,
    List<String> chain,
    List<ReportDiagnostic> out,
  ) {
    final ReportBase? before = package.base;
    if (before == null) {
      return package;
    }
    void warn(String message) => out.add(
      ReportDiagnostic(ReportDiagnosticSeverity.warning, path, message),
    );

    final String report = before.report;
    if (chain.contains(report)) {
      warn(
        'Base reports inherit from each other: '
        '${<String>[...chain, report].join(' → ')}',
      );
      return package;
    }
    final Uint8List? bytes = resolver(report);
    if (bytes == null) {
      warn('Base report "$report" is missing; its last copy is used');
      return package;
    }
    final ReportPackage base;
    try {
      base = _resolve(
        ReportPackage.decode(bytes),
        resolver,
        <String>[...chain, report],
        out,
      );
      QudsReportXmlParser().parse(base.xml).templateOrThrow;
    } on ReportPackageException catch (e) {
      warn(
        'Base report "$report" is damaged; its last copy is used: '
        '${e.message}',
      );
      return package;
    } on ReportTemplateException catch (e) {
      warn(
        'Base report "$report" is damaged; its last copy is used: '
        '${e.errors.first.summary}',
      );
      return package;
    }
    final ReportParseResult own = QudsReportXmlParser().parse(package.xml);
    if (own.hasErrors) {
      warn('The report has errors; its base "$report" was not updated');
      return package;
    }
    // The parser drops markup it does not know, so say so now.
    out.addAll(
      own.diagnostics.where(
        (ReportDiagnostic d) => d.kind == ReportDiagnosticKind.unsupported,
      ),
    );

    final ReportBase after = ReportBase.of(base, report: report);
    final String xml = _mergeLayout(own.template, before, after, warn);
    Map<String, T> files<T>(
      Map<String, T> mine,
      Map<String, T> old,
      Map<String, T> now,
    ) => _mergeFiles(mine, old, now, xml, warn);

    return ReportPackage(
      xml: xml,
      images: files(package.images, before.images, after.images),
      shapes: files(package.shapes, before.shapes, after.shapes),
      documents: files(package.documents, before.documents, after.documents),
      subreports: files(package.subreports, before.subreports, after.subreports),
      fonts: files(package.fonts, before.fonts, after.fonts),
      sampleData: package.sampleData ?? base.sampleData,
      template: package.template,
      base: after,
    );
  }

  static Map<String, T> _mergeFiles<T>(
    Map<String, T> mine,
    Map<String, T> old,
    Map<String, T> now,
    String xml,
    void Function(String) warn,
  ) {
    final Set<String> inherited = ReportBase.unchanged(mine, old).toSet();
    final Map<String, T> out = <String, T>{};
    for (final MapEntry<String, T> e in mine.entries) {
      if (!inherited.contains(e.key)) {
        if (!old.containsKey(e.key) &&
            now.containsKey(e.key) &&
            !ReportBase._same(e.value, now[e.key])) {
          warn('The report keeps its own file "${e.key}" instead of the base');
        }
        out[e.key] = e.value;
      } else if (!now.containsKey(e.key) &&
          xml.contains(encodeXmlAttribute(e.key))) {
        // Gone from the base, but an element of the report still names it.
        out[e.key] = e.value;
      }
    }
    for (final MapEntry<String, T> e in now.entries) {
      out.putIfAbsent(e.key, () => e.value);
    }
    return out;
  }

  static String _mergeLayout(
    ReportTemplate mine,
    ReportBase before,
    ReportBase after,
    void Function(String) warn,
  ) {
    final ReportTemplate old = before.template.copy();
    final ReportTemplate now = after.template.copy();

    final ReportCoordinateOrigin origin =
        mine.coordinateOrigin != old.coordinateOrigin
        ? mine.coordinateOrigin
        : now.coordinateOrigin;
    // Lengths are compared as they are written, so all are in one unit.
    for (final ReportTemplate t in <ReportTemplate>[mine, old, now]) {
      _setOrigin(t, origin);
      t.unit = mine.unit;
    }
    _separateSections(mine, old, now);
    _separateNames(mine, old, now, warn);

    final String merged = _Tree.merge(
      _Tree.of(mine),
      _Tree.of(old),
      _Tree.of(now),
    ).toXml();
    return const QudsReportXmlWriter().write(
      QudsReportXmlParser().parse(merged).template,
    );
  }

  static void _setOrigin(ReportTemplate t, ReportCoordinateOrigin origin) {
    if (t.coordinateOrigin == origin) {
      return;
    }
    final List<(ReportElement, double)> lefts = <(ReportElement, double)>[
      for (final (ReportBand _, ReportElement e) in t.allElements)
        (e, t.elementLeft(e.x, e.width)),
    ];
    t.coordinateOrigin = origin;
    for (final (ReportElement e, double left) in lefts) {
      e.x = t.elementX(left, e.width);
    }
  }

  /// Moves the data sections that only [mine] has after those of the base,
  /// when the base got a section of the same number.
  static void _separateSections(
    ReportTemplate mine,
    ReportTemplate old,
    ReportTemplate now,
  ) {
    Set<int> ids(ReportTemplate t) => <int>{
      for (final ReportSection s in t.sections) s.index,
    };
    final Set<int> base = ids(now);
    final Set<int> own = ids(mine).difference(ids(old));
    if (own.intersection(base).isEmpty) {
      return;
    }
    final int last = <int>{
      ...base,
      ...ids(old),
    }.reduce((int a, int b) => a > b ? a : b);
    final int first = own.reduce((int a, int b) => a < b ? a : b);
    for (final ReportBand b in mine.bands) {
      if (_isData(b.kind) && own.contains(b.section)) {
        b.section += last + 1 - first;
      }
    }
    mine.sortBands();
  }

  /// Renames elements of [mine] whose name is now that of a base element.
  static void _separateNames(
    ReportTemplate mine,
    ReportTemplate old,
    ReportTemplate now,
    void Function(String) warn,
  ) {
    for (final (ReportBand _, ReportElement e) in mine.allElements.toList()) {
      final String? name = e.name;
      if (name == null ||
          old.elementNamed(name) != null ||
          now.elementNamed(name) == null) {
        continue;
      }
      String fresh = mine.uniqueElementName(name);
      while (now.elementNamed(fresh) != null) {
        // Taken by the base too: hold it here so that the next one is tried.
        e.name = fresh;
        fresh = mine.uniqueElementName(name);
      }
      e.name = fresh;
      warn('Element "$name" is now "$fresh", because the base has that name');
    }
  }
}

bool _isData(ReportBandKind kind) =>
    kind == ReportBandKind.groupHeader ||
    kind == ReportBandKind.detail ||
    kind == ReportBandKind.groupFooter;

typedef _Attrs = Map<String, String>;

/// [group]: level of the headers and footers of groups, 0 for the others.
/// [child]: 0 for a band of its own, 1 for its first child band, and so on.
typedef _BandKey = ({ReportBandKind kind, int section, int group, int child});

_BandKey _keyOf(ReportTemplate t, ReportBand band) {
  final ReportBand host = t.hostOf(band);
  return (
    kind: host.kind,
    section: host.section,
    group: host.kind == ReportBandKind.detail ? 0 : host.level,
    child: identical(host, band)
        ? 0
        : t
                  .childrenOf(host)
                  .indexWhere((ReportBand b) => identical(b, band)) +
              1,
  );
}

/// One element of a layout.
class _Node {
  _Node(this.key, this.band, this.tag, this.attrs, this.content);

  final String key;
  final _BandKey band;
  final String tag;
  final _Attrs attrs;

  /// XML inside of the element.
  final String content;

  String get type => '$tag/${attrs['type']}';
}

/// A data table with its columns.
class _Table {
  _Table(this.attrs, this.columns, this.parameters);

  final _Attrs attrs;
  final Map<String, _Attrs> parameters;
  final Map<String, _Attrs> columns;
}

/// A layout taken apart into what is inherited piece by piece. Read from the
/// XML that [QudsReportXmlWriter] writes, so a new property of the report
/// model is inherited without a change here.
class _Tree {
  _Tree._();

  factory _Tree.of(ReportTemplate t) {
    final _Tree out = _Tree._();
    final XmlElement root = XmlDocument.parse(
      const QudsReportXmlWriter(indent: '').write(t),
    ).root!;
    out.root.addAll(_attrs(root));
    for (final XmlElement part in root.childElements) {
      switch (part.localName) {
        case 'Settings':
          for (final XmlElement s in part.childElements) {
            out.settings[s.localName] = _attrs(s);
          }
        case 'Variables':
          for (final XmlElement v in part.childElements) {
            out.variables[_name(v)] = _attrs(v);
          }
        case 'DataSchema':
          for (final XmlElement d in part.childElements) {
            if (d.localName == 'Field') {
              out.fields[_name(d)] = _attrs(d);
            } else {
              Map<String, _Attrs> named(bool params) => <String, _Attrs>{
                for (final XmlElement c in d.childElements)
                  if ((c.localName == 'Param') == params) _name(c): _attrs(c),
              };
              out.tables[_name(d)] = _Table(
                _attrs(d),
                named(false),
                named(true),
              );
            }
          }
        case 'Script':
          out.script = _text(part).trim();
        case 'Pages':
          out.pages.addAll(t.pages);
        case 'Bands':
          // The writer keeps the order of the bands and of their elements.
          final List<XmlElement> written = <XmlElement>[
            for (final XmlElement b in part.childElements)
              if (b.localName == 'Section') ...b.childElements else b,
          ];
          for (int i = 0; i < written.length; i++) {
            out._readBand(_keyOf(t, t.bands[i]), t.bands[i], written[i]);
          }
      }
    }
    return out;
  }

  final _Attrs root = <String, String>{};
  final List<String> pages = <String>[];
  String script = '';
  final Map<String, _Attrs> settings = <String, _Attrs>{};
  final Map<String, _Attrs> variables = <String, _Attrs>{};
  final Map<String, _Attrs> fields = <String, _Attrs>{};
  final Map<String, _Table> tables = <String, _Table>{};
  final Map<_BandKey, _Attrs> bands = <_BandKey, _Attrs>{};
  final Map<String, _Node> _byKey = <String, _Node>{};

  Iterable<_Node> get elements => _byKey.values;

  void _readBand(_BandKey key, ReportBand band, XmlElement xml) {
    bands[key] = _attrs(xml);
    var i = 0;
    for (final XmlElement e in xml.childElements) {
      final String? name = band.elements[i].name?.toLowerCase();
      // `#` is in no name: elements without one, or with one that is taken,
      // are never inherited.
      final String id = name == null || name.isEmpty || _byKey.containsKey(name)
          ? '#${band.elements[i].id}'
          : name;
      _byKey[id] = _Node(id, key, e.localName, _attrs(e), _content(e));
      i++;
    }
  }

  static String _name(XmlElement e) =>
      (e.getAttribute('name') ?? '').toLowerCase();

  static _Attrs _attrs(XmlElement e) => <String, String>{
    for (final XmlAttribute a in e.attributes) a.qualifiedName: a.value,
  };

  static String _content(XmlElement e) {
    if (e.childElements.isEmpty) {
      return encodeXmlText(
        QudsReportXmlParser.normalizeContent(_text(e)),
      );
    }
    final StringBuffer b = StringBuffer();
    for (final XmlElement c in e.childElements) {
      _writeOpen(b, c.localName, _attrs(c));
      b.write(
        c.childElements.isEmpty ? encodeXmlText(_text(c)) : _content(c),
      );
      b.write('</${c.localName}>');
    }
    return b.toString();
  }

  static String _text(XmlElement e) => <String>[
    for (final XmlNode n in e.children)
      if (n is XmlText) n.text else if (n is XmlCdata) n.text,
  ].join();

  static void _writeOpen(StringBuffer b, String tag, _Attrs attrs) {
    b.write('<$tag');
    for (final MapEntry<String, String> a in attrs.entries) {
      b.write(' ${a.key}="${encodeXmlAttribute(a.value)}"');
    }
    b.write('>');
  }

  // -------------------------------------------------------------- merging

  /// Attributes that only make sense together.
  static const List<Set<String>> _groups = <Set<String>>[
    <String>{'pageSize', 'pageWidth', 'pageHeight'},
    <String>{'sortBy', 'sortOrder'},
    <String>{'columns', 'columnWidth', 'columnGap'},
    <String>{'crossDataSet', 'crossBy', 'crossSortBy'},
    <String>{'crossLeft', 'crossWidth'},
    <String>{'symbology', 'showText'},
  ];
  static const List<Set<String>> _variableGroups = <Set<String>>[
    <String>{'type', 'value'},
    <String>{'connection', 'sql'},
  ];
  static const Set<String> _lineGroup = <String>{
    'kind',
    'x1',
    'y1',
    'x2',
    'y2',
    'x',
    'y',
    'width',
    'height',
  };

  /// What [mine] changed since [old], over [now].
  static _Attrs _mergeAttrs(
    _Attrs mine,
    _Attrs old,
    _Attrs now, {
    List<Set<String>> groups = _groups,
  }) {
    final Set<String> changed = <String>{
      for (final String key in <String>{...mine.keys, ...old.keys})
        if (mine[key] != old[key]) key,
    };
    for (final Set<String> g in groups) {
      if (changed.any(g.contains)) {
        changed.addAll(g);
      }
    }
    return <String, String>{
      for (final String key in <String>{...now.keys, ...mine.keys})
        if ((changed.contains(key) ? mine : now)[key] case final String value)
          key: value,
    };
  }

  /// Named entries: those removed from the base stay, those removed from
  /// [mine] stay away.
  static Map<String, T> _mergeNamed<T>(
    Map<String, T> mine,
    Map<String, T> old,
    Map<String, T> now,
    T Function(T mine, T? old, T now) merge,
  ) {
    final Map<String, T> out = <String, T>{};
    for (final MapEntry<String, T> e in now.entries) {
      final T? own = mine[e.key];
      if (own != null) {
        out[e.key] = merge(own, old[e.key], e.value);
      } else if (!old.containsKey(e.key)) {
        out[e.key] = e.value;
      }
    }
    for (final MapEntry<String, T> e in mine.entries) {
      out.putIfAbsent(e.key, () => e.value);
    }
    return out;
  }

  static _Tree merge(_Tree mine, _Tree old, _Tree now) {
    const _Attrs none = <String, String>{};
    final _Tree out = _Tree._();
    out.root
      ..addAll(_mergeAttrs(mine.root, old.root, now.root))
      ..['name'] = mine.root['name'] ?? '';
    out.script = _mergeScript(mine.script, old.script, now.script);
    out.pages.addAll(_mergePages(mine.pages, old.pages, now.pages));
    for (final String part in <String>{
      ...now.settings.keys,
      ...mine.settings.keys,
    }) {
      final _Attrs a = mine.settings[part] ?? none;
      final _Attrs b = old.settings[part] ?? none;
      final _Attrs c = now.settings[part] ?? none;
      out.settings[part] = part == 'Colors'
          ? _mergeNamed(
              a,
              b,
              c,
              (String m, String? o, String n) => m == o ? n : m,
            )
          : _mergeAttrs(a, b, c);
    }
    _Attrs entry(_Attrs m, _Attrs? o, _Attrs n) =>
        _mergeAttrs(m, o ?? none, n, groups: _variableGroups);
    out.variables.addAll(
      _mergeNamed(mine.variables, old.variables, now.variables, entry),
    );
    out.fields.addAll(_mergeNamed(mine.fields, old.fields, now.fields, entry));
    out.tables.addAll(
      _mergeNamed(
        mine.tables,
        old.tables,
        now.tables,
        (_Table m, _Table? o, _Table n) => _Table(
          entry(m.attrs, o?.attrs, n.attrs),
          _mergeNamed(
            m.columns,
            o?.columns ?? const <String, _Attrs>{},
            n.columns,
            entry,
          ),
          _mergeNamed(
            m.parameters,
            o?.parameters ?? const <String, _Attrs>{},
            n.parameters,
            entry,
          ),
        ),
      ),
    );

    final Map<String, _Node> merged = <String, _Node>{};
    for (final _Node n in now.elements) {
      final _Node? m = mine._byKey[n.key];
      final _Node? o = old._byKey[n.key];
      if (o == null || (m != null && o.type != n.type)) {
        merged[n.key] = n;
      } else if (m != null) {
        merged[n.key] = m.type == n.type ? _mergeNode(m, o, n) : m;
      }
    }
    for (final _Node m in mine.elements) {
      if (!old._byKey.containsKey(m.key)) {
        merged[m.key] = m;
      }
    }

    final Set<_BandKey> keys = <_BandKey>{
      for (final _BandKey k in now.bands.keys)
        if (mine.bands.containsKey(k) || !old.bands.containsKey(k)) k,
      for (final _BandKey k in mine.bands.keys)
        if (!old.bands.containsKey(k)) k,
      for (final _Node n in merged.values) n.band,
    };
    // The host of a child band that stays, stays too.
    for (final _BandKey k in keys.toList()) {
      if (k.child > 0) {
        keys.add((
          kind: k.kind,
          section: k.section,
          group: k.group,
          child: 0,
        ));
      }
    }
    final List<_BandKey> order = keys.toList()
      ..sort((_BandKey a, _BandKey b) => _rank(a) - _rank(b));
    for (final _BandKey k in order) {
      final _Attrs? m = mine.bands[k];
      final _Attrs? n = now.bands[k];
      out.bands[k] = m != null && n != null
          ? _mergeAttrs(m, old.bands[k] ?? none, n)
          : (m ?? n)!;
      for (final String key in _order(k, merged, mine, old, now)) {
        out._byKey[key] = merged[key]!;
      }
    }
    return out;
  }

  /// The order is that of the base, unless [mine] changed the pages: then
  /// those that are new in the base go last.
  static List<String> _mergePages(
    List<String> mine,
    List<String> old,
    List<String> now,
  ) {
    if (mine.join('\n') == old.join('\n')) {
      return now;
    }
    return <String>[
      for (final String p in mine)
        if (now.contains(p) || !old.contains(p)) p,
      for (final String p in now)
        if (!old.contains(p) && !mine.contains(p)) p,
    ];
  }

  /// Function by function; the rest of the script counts as one piece.
  static String _mergeScript(String mine, String old, String now) {
    if (mine == old) {
      return now;
    }
    if (now == old) {
      return mine;
    }
    final ReportScriptCode m;
    final ReportScriptCode o;
    final ReportScriptCode n;
    try {
      m = ReportScriptCode.parse(mine);
      o = ReportScriptCode.parse(old);
      n = ReportScriptCode.parse(now);
    } on ReportScriptException {
      return mine;
    }
    Map<String, String> functions(ReportScriptCode s) => <String, String>{
      for (final MapEntry<String, ReportScriptFunction> f
          in s.functions.entries)
        f.key: f.value.source,
    };
    return <String>[
      m.main == o.main ? n.main : m.main,
      ..._mergeNamed(
        functions(m),
        functions(o),
        functions(n),
        (String mine, String? old, String now) => mine == old ? now : mine,
      ).values,
    ].where((String s) => s.isNotEmpty).join('\n\n');
  }

  static _Node _mergeNode(_Node mine, _Node old, _Node now) {
    final bool line = <_Node>[
      mine,
      old,
      now,
    ].any((_Node n) => n.attrs.containsKey('x1'));
    return _Node(
      now.key,
      mine.band == old.band ? now.band : mine.band,
      now.tag,
      _mergeAttrs(
        mine.attrs,
        old.attrs,
        now.attrs,
        groups: <Set<String>>[..._groups, if (line) _lineGroup],
      )..['name'] = now.attrs['name'] ?? now.key,
      mine.content == old.content ? now.content : mine.content,
    );
  }

  /// Painting order of the elements of [band]: that of the base, unless
  /// [mine] changed it. The others stay behind the element they followed.
  static List<String> _order(
    _BandKey band,
    Map<String, _Node> merged,
    _Tree mine,
    _Tree old,
    _Tree now,
  ) {
    List<String> of(_Tree t) => <String>[
      for (final _Node n in t.elements)
        if (n.band == band && merged[n.key]?.band == band) n.key,
    ];
    final List<String> m = of(mine);
    final List<String> o = of(old);
    final List<String> n = of(now);
    final List<String> before = o.where(m.contains).toList();
    final List<String> after = m.where(o.contains).toList();
    var reordered = false;
    for (int i = 0; i < before.length; i++) {
      reordered = reordered || before[i] != after[i];
    }
    final List<String> out = reordered ? m : n;
    var at = 0;
    for (final String key in reordered ? n : m) {
      final int found = out.indexOf(key);
      if (found >= 0) {
        at = found + 1;
      } else {
        out.insert(at++, key);
      }
    }
    return out;
  }

  static int _rank(_BandKey k) =>
      k.child +
      1000 *
          ReportTemplate.bandOrder(k.kind, section: k.section, level: k.group);

  // -------------------------------------------------------------- writing

  String toXml() {
    final StringBuffer b = StringBuffer();
    void empty(String tag, _Attrs attrs) {
      _writeOpen(b, tag, attrs);
      b.write('</$tag>');
    }

    _writeOpen(b, 'QudsReport', root);
    b.write('<Settings>');
    settings.forEach(empty);
    b.write('</Settings><Variables>');
    for (final _Attrs v in variables.values) {
      empty('Var', v);
    }
    b.write('</Variables><DataSchema>');
    for (final _Attrs f in fields.values) {
      empty('Field', f);
    }
    for (final _Table t in tables.values) {
      _writeOpen(b, 'Table', t.attrs);
      for (final _Attrs p in t.parameters.values) {
        empty('Param', p);
      }
      for (final _Attrs c in t.columns.values) {
        empty('Column', c);
      }
      b.write('</Table>');
    }
    b.write('</DataSchema>');
    if (script.isNotEmpty) {
      b.write('<Script>${encodeXmlText(script)}</Script>');
    }
    if (pages.isNotEmpty) {
      b.write('<Pages>');
      for (final String p in pages) {
        empty('Page', <String, String>{'template': p});
      }
      b.write('</Pages>');
    }
    b.write('<Bands>');
    int? section;
    for (final MapEntry<_BandKey, _Attrs> band in bands.entries) {
      final _BandKey key = band.key;
      final int? wanted = _isData(key.kind) ? key.section : null;
      if (wanted != section) {
        if (section != null) {
          b.write('</Section>');
        }
        if (wanted != null) {
          b.write('<Section>');
        }
        section = wanted;
      }
      final String tag = key.child > 0
          ? ReportBandKind.child.xmlName
          : key.kind.xmlName;
      _writeOpen(b, tag, band.value);
      for (final _Node e in elements) {
        if (e.band == key) {
          _writeOpen(b, e.tag, e.attrs);
          b
            ..write(e.content)
            ..write('</${e.tag}>');
        }
      }
      b.write('</$tag>');
    }
    if (section != null) {
      b.write('</Section>');
    }
    b.write('</Bands></QudsReport>');
    return b.toString();
  }
}
