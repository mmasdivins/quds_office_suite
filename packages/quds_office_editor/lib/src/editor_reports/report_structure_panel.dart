import 'dart:math' as math;

import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../embed/office_theme.dart';
import 'render_report_designer.dart';
import 'report_designer_controller.dart';

/// The bands of a report and what is in them, as a tree in the order they
/// print. A click selects one and shows it on the canvas, and what is
/// selected on the canvas is marked here.
class ReportStructurePanel extends StatefulWidget {
  /// ReportStructurePanel API.
  const ReportStructurePanel({
    super.key,
    required this.controller,
    this.theme = OfficeTheme.light,
    this.onActivate,
    this.onContextMenu,
  });

  /// controller API.
  final ReportDesignerController controller;

  /// theme API.
  final OfficeTheme theme;

  /// A row was clicked.
  final VoidCallback? onActivate;

  /// Right-click on a band or an element, as on the canvas.
  final ValueChanged<ReportCanvasContextHit>? onContextMenu;

  /// Panel width, logical pixels.
  static const double width = 240;

  @override
  State<ReportStructurePanel> createState() => _ReportStructurePanelState();
}

/// The report, a band, an element, or a part of one.
class _Node {
  _Node(
    this.key,
    this.label, {
    this.detail = '',
    this.icon,
    this.swatch,
    this.band,
    this.element,
    this.owner,
    this.initiallyOpen = true,
    List<_Node>? children,
  }) : children = children ?? <_Node>[];

  final String key;
  final String label;

  /// What it prints, after the [label].
  final String detail;
  final IconData? icon;
  final Color? swatch;

  /// The band, or the one of [element]. Null for the report.
  final ReportBand? band;
  final ReportElement? element;

  /// Element that this is a part of; a click selects it.
  final ReportElement? owner;
  final bool initiallyOpen;
  final List<_Node> children;
}

class _ReportStructurePanelState extends State<ReportStructurePanel> {
  static const double _rowHeight = 24;

  final Map<String, bool> _open = <String, bool>{};
  final ScrollController _scroll = ScrollController();
  final TextEditingController _find = TextEditingController();
  final FocusNode _findFocus = FocusNode();
  final Map<String, (String, ReportTemplate?)> _subreports =
      <String, (String, ReportTemplate?)>{};
  String? _hover;
  String? _lastTap;
  DateTime _lastTapAt = DateTime(0);
  String? _shown;

  ReportDesignerController get _c => widget.controller;

  String _t(String english) => _c.strings.t(english);

  @override
  void dispose() {
    _scroll.dispose();
    _find.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------- tree

  static IconData _icon(ReportElementType type) => switch (type) {
    ReportElementType.text => Icons.text_fields,
    ReportElementType.image => Icons.image_outlined,
    ReportElementType.table => Icons.table_chart_outlined,
    ReportElementType.barcode => Icons.qr_code,
    ReportElementType.shape => Icons.crop_square,
    ReportElementType.chart => Icons.bar_chart,
    ReportElementType.crosstab => Icons.grid_on,
    ReportElementType.subreport => Icons.article_outlined,
    ReportElementType.word => Icons.description_outlined,
  };

  static String _content(ReportElement e) => switch (e) {
    ReportTextElement() => e.plainText,
    ReportImageElement() => e.source,
    ReportBarcodeElement() => e.data,
    ReportWordElement() => e.source,
    ReportTableElement() => e.dataSet ?? '',
    ReportSubreportElement() => e.dataSet ?? '',
    _ => '',
  }.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _isData(ReportBandKind kind) =>
      kind == ReportBandKind.groupHeader ||
      kind == ReportBandKind.detail ||
      kind == ReportBandKind.groupFooter;

  static String _keyOf(ReportBand b) {
    final int level = ReportScriptSlot.groupLevelOf(b);
    return '${b.kind.name}:${b.section}${level == 0 ? '' : ':$level'}';
  }

  /// The bands of [t] as a tree. [prefix] tells those of a subreport apart,
  /// and [owner] is its element.
  List<_Node> _bands(
    ReportTemplate t, {
    String prefix = '',
    ReportElement? owner,
    int nesting = 0,
  }) {
    _Node band(ReportBand b) => _Node(
      '${prefix}b:${_keyOf(b)}',
      '${_t(RenderReportDesigner.bandName(b.kind))}'
          '${ReportScriptSlot.groupLevelOf(b) == 0 ? '' : ' ${b.level + 1}'}',
      detail: <String?>[
        b.dataSet,
        if (b.groupBy != null) b.groupBy,
      ].whereType<String>().join(' · '),
      swatch: RenderReportDesigner.bandColor(t.hostOf(b).kind),
      band: b,
      owner: owner,
      children: <_Node>[
        for (final ReportElement e
            in b.elements.toList()..sort((ReportElement p, ReportElement q) {
              final int down = p.y.compareTo(q.y);
              return down != 0 ? down : p.x.compareTo(q.x);
            }))
          _element(t, b, e, prefix, owner, nesting),
      ],
    );
    _Node host(ReportBand b) =>
        band(b)..children.addAll(t.childrenOf(b).map(band));

    late final List<_Node> Function(ReportSection s) section;
    final Map<int, ReportSection> sections = <int, ReportSection>{
      for (final ReportSection s in t.sections) s.index: s,
    };
    section = (ReportSection s) => <_Node>[
      for (final ReportGroupBands g in s.groups)
        if (g.header case final ReportBand b) host(b),
      if (s.detail case final ReportBand b)
        host(b)
          ..children.addAll(
            t.childSections(s.index).expand((int i) => section(sections[i]!)),
          ),
      for (final ReportGroupBands g in s.groups.reversed)
        if (g.footer case final ReportBand b) host(b),
    ];
    final List<_Node> out = <_Node>[];
    var data = false;
    for (final ReportBand b in t.bands) {
      if (_isData(b.kind)) {
        if (!data) {
          data = true;
          for (final ReportSection s in sections.values) {
            if (t.parentSection(s.index) == null) {
              out.addAll(section(s));
            }
          }
        }
      } else if (identical(t.hostOf(b), b)) {
        out.add(host(b));
      }
    }
    return out;
  }

  _Node _element(
    ReportTemplate t,
    ReportBand band,
    ReportElement e,
    String prefix,
    ReportElement? owner,
    int nesting,
  ) {
    // The ids of a subreport are not those of the report it is in.
    final String key =
        '${prefix}e:${owner == null ? e.id : band.elements.indexOf(e)}'
        '${owner == null ? '' : ':${_keyOf(band)}'}';
    final String name = e.name ?? '';
    final List<_Node> parts = <_Node>[];
    if (e is ReportTableElement) {
      for (int i = 0; i < e.columns.length; i++) {
        final String header = e.columns[i].header.trim();
        parts.add(
          _Node(
            '$key/$i',
            header.isEmpty ? '${_t('Column')} ${i + 1}' : header,
            detail: i < e.cells.length ? e.cells[i].template : '',
            icon: Icons.view_column_outlined,
            band: band,
            owner: owner ?? e,
          ),
        );
      }
    } else if (e is ReportSubreportElement && nesting < 5) {
      if (_contentOf(t, e.templateName.trim()) case final ReportTemplate c) {
        parts.addAll(
          _bands(c, prefix: '$key/', owner: owner ?? e, nesting: nesting + 1),
        );
      }
    }
    return _Node(
      key,
      name.isEmpty ? _t(e.displayName) : name,
      detail: _content(e),
      icon: _icon(e.type),
      band: band,
      element: e,
      owner: owner,
      initiallyOpen: false,
      children: parts,
    );
  }

  ReportTemplate? _contentOf(ReportTemplate t, String name) {
    final String xml = t.subreports[name] ?? _c.template.subreports[name] ?? '';
    if (xml.trim().isEmpty) {
      return null;
    }
    final (String, ReportTemplate?)? known = _subreports[name];
    if (known != null && known.$1 == xml) {
      return known.$2;
    }
    final ReportParseResult parsed = QudsReportXmlParser().parse(xml);
    final ReportTemplate? read = parsed.readable ? parsed.template : null;
    _subreports[name] = (xml, read);
    return read;
  }

  bool _isOpen(_Node n) => _open[n.key] ?? n.initiallyOpen;

  bool _isSelected(_Node n) {
    if (n.owner != null) {
      return false;
    }
    if (n.element case final ReportElement e) {
      return _c.isSelected(e.id);
    }
    if (_c.selection.isNotEmpty) {
      return false;
    }
    return n.band == null
        ? _c.selectedBand == null
        : identical(n.band, _c.currentBand) && _c.selectedBand != null;
  }

  /// The rows to show, with how deep each one is.
  List<(_Node, int)> _rows(_Node report) {
    final String find = _find.text.trim().toLowerCase();
    final List<(_Node, int)> out = <(_Node, int)>[];
    if (find.isEmpty) {
      void add(_Node n, int depth) {
        out.add((n, depth));
        if (_isOpen(n)) {
          for (final _Node c in n.children) {
            add(c, depth + 1);
          }
        }
      }

      add(report, 0);
      return out;
    }
    // What matches, below what it is in.
    bool add(_Node n, int depth) {
      final int at = out.length;
      out.add((n, depth));
      var any =
          n.label.toLowerCase().contains(find) ||
          n.detail.toLowerCase().contains(find);
      for (final _Node c in n.children) {
        any = add(c, depth + 1) || any;
      }
      if (!any) {
        out.length = at;
      }
      return any;
    }

    add(report, 0);
    return out;
  }

  /// Opens what the selected node is in. Returns whether there is one.
  bool _reveal(_Node n) {
    if (_isSelected(n)) {
      return true;
    }
    for (final _Node c in n.children) {
      if (_reveal(c)) {
        _open[n.key] = true;
        return true;
      }
    }
    return false;
  }

  void _scrollTo(int row) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) {
      return;
    }
    final ScrollPosition p = _scroll.position;
    final double top = row * _rowHeight;
    if (top < p.pixels || top + _rowHeight > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(
        (top - p.viewportDimension / 3).clamp(0.0, p.maxScrollExtent),
      );
    }
  });

  // --------------------------------------------------------------- commands

  void _select(_Node n, {bool additive = false}) {
    final ReportElement? e = n.owner ?? n.element;
    if (e != null) {
      if (!additive && _c.selection.length > 1) {
        // It would keep the others, to drag them together.
        _c.select(null);
      }
      _c.select(e.id, additive: additive);
    } else if (n.band case final ReportBand b) {
      _c.selectBand(b.kind, section: b.section, level: b.level);
    } else {
      _c.select(null);
    }
  }

  void _tap(_Node n) {
    widget.onActivate?.call();
    final DateTime now = DateTime.now();
    final bool twice =
        _lastTap == n.key &&
        now.difference(_lastTapAt) < const Duration(milliseconds: 400);
    _lastTap = twice ? null : n.key;
    _lastTapAt = now;
    if (twice) {
      final ReportElement? e = n.owner ?? n.element;
      if (e is ReportSubreportElement) {
        _c.openSubreport(e.id);
      } else if (e is ReportTextElement) {
        _c.beginTextEdit(e.id);
      } else if (n.children.isNotEmpty) {
        setState(() => _open[n.key] = !_isOpen(n));
      }
      return;
    }
    _select(
      n,
      additive:
          HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed,
    );
    _c.revealSelection();
  }

  void _menu(_Node n, Offset at) {
    final ReportBand? band = n.band;
    if (band == null || widget.onContextMenu == null) {
      return;
    }
    widget.onActivate?.call();
    if (!_isSelected(n)) {
      _select(n);
    }
    // The band of something in a subreport is not one of this report.
    final ReportElement? e = n.owner ?? n.element;
    final ReportBand? own = e == null
        ? band
        : _c.template.findElement(e.id)?.$1;
    widget.onContextMenu!(
      ReportCanvasContextHit(
        globalPosition: at,
        elementId: e?.id,
        band: own?.kind,
        section: own?.section ?? 0,
        level: own?.level ?? 0,
      ),
    );
  }

  void _scripts(_Node n) {
    _select(n);
    _c.scriptEditor?.call();
  }

  // ------------------------------------------------------------------ build

  TextStyle get _style => TextStyle(
    fontFamily: widget.theme.fontFamily ?? 'Liberation Sans',
    fontFamilyFallback: const <String>['Noto Naskh Arabic'],
    fontSize: 12,
    color: widget.theme.chromeText,
    decoration: TextDecoration.none,
  );

  Widget _row(_Node n, int depth) {
    final OfficeTheme theme = widget.theme;
    final Color ink = theme.chromeText;
    final TextStyle style = _style;
    final Color faint = ink.withValues(alpha: 0.6);
    final ReportElement? e = n.element;
    final ReportBand? b = e == null && n.icon == null ? n.band : null;
    final bool own = n.owner == null;
    final bool selected = _isSelected(n);
    final bool scripted =
        own &&
        <String?>[
          if (e != null) ...<String?>[e.beforePrint, e.afterPrint],
          if (b != null) ...<String?>[b.beforePrint, b.afterPrint],
          if (n.band == null) _c.template.script,
        ].any((String? s) => (s ?? '').trim().isNotEmpty);
    final String condition = (e?.visibleWhen ?? b?.visibleWhen ?? '').trim();
    final bool inherited =
        own &&
        (e != null
            ? _c.isInherited(e)
            : b != null && _c.isInheritedBand(
                    b.kind,
                    section: b.section,
                    level: b.level,
                  ));
    final bool changed = inherited && e != null && _c.overridesOf(e).isNotEmpty;
    Widget mark(IconData icon, String key, String label) => Semantics(
      label: label,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 4),
        child: Icon(
          icon,
          key: ValueKey<String>('$key ${n.key}'),
          size: 12,
          color: faint,
        ),
      ),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = n.key),
      onExit: (_) {
        if (_hover == n.key) {
          setState(() => _hover = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _tap(n),
        onSecondaryTapUp: (TapUpDetails d) => _menu(n, d.globalPosition),
        child: Container(
          height: _rowHeight,
          color: selected
              ? theme.selectionStroke.withValues(alpha: 0.24)
              : _hover == n.key
              ? theme.selectionStroke.withValues(alpha: 0.10)
              : null,
          padding: EdgeInsetsDirectional.only(
            start: 4 + math.min(depth, 8) * 12.0,
            end: 8,
          ),
          child: Row(
            children: <Widget>[
              GestureDetector(
                key: ValueKey<String>('open ${n.key}'),
                behavior: HitTestBehavior.opaque,
                onTap: n.children.isEmpty
                    ? null
                    : () => setState(() => _open[n.key] = !_isOpen(n)),
                child: SizedBox(
                  width: 14,
                  height: _rowHeight,
                  child: n.children.isEmpty || _find.text.trim().isNotEmpty
                      ? null
                      : Center(
                          child: Text(_isOpen(n) ? '−' : '+', style: style),
                        ),
                ),
              ),
              if (n.swatch case final Color swatch)
                Container(
                  width: 12,
                  height: 8,
                  decoration: BoxDecoration(
                    color: swatch,
                    border: Border.all(color: ink.withValues(alpha: 0.35)),
                  ),
                )
              else
                Icon(n.icon, size: 14, color: faint),
              const SizedBox(width: 5),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: n.label,
                    style: style.copyWith(
                      fontWeight: b != null || n.band == null
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                    children: <InlineSpan>[
                      if (n.detail.isNotEmpty)
                        TextSpan(
                          text: '  ${n.detail}',
                          style: TextStyle(
                            color: faint,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (condition.isNotEmpty)
                mark(
                  Icons.visibility_outlined,
                  'visible',
                  '${_t('Visible when')}: $condition',
                ),
              if (scripted)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _scripts(n),
                  child: mark(Icons.code, 'script', _t('Edit scripts')),
                ),
              if (inherited)
                mark(
                  changed ? Icons.edit : Icons.link,
                  'inherited',
                  _t('Inherited from the base report'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _search() {
    final TextStyle style = _style;
    final Color ink = widget.theme.chromeText;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _findFocus.requestFocus,
      child: Container(
        height: 26,
        margin: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          border: Border.all(color: widget.theme.pageBorder),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.search, size: 14, color: ink.withValues(alpha: 0.6)),
            const SizedBox(width: 5),
            Expanded(
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: <Widget>[
                  if (_find.text.isEmpty)
                    Text(
                      _t('Search bands and elements'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(color: ink.withValues(alpha: 0.5)),
                    ),
                  EditableText(
                    key: const ValueKey<String>('findStructure'),
                    controller: _find,
                    focusNode: _findFocus,
                    style: style,
                    cursorColor: ink,
                    backgroundCursorColor: ink,
                    selectionColor: widget.theme.selectionStroke.withValues(
                      alpha: 0.3,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
            if (_find.text.isNotEmpty)
              GestureDetector(
                onTap: () => setState(_find.clear),
                child: Icon(Icons.close, size: 14, color: ink),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tree() {
    final _Node report = _Node(
      'report',
      _t('Report'),
      detail: _c.template.name,
      icon: Icons.description_outlined,
      children: _bands(_c.template),
    );
    // What was just selected, here or on the canvas, comes into view.
    final ReportBand? band = _c.currentBand;
    final String now = _c.selection.isNotEmpty
        ? _c.selection.last
        : (band == null ? '' : _keyOf(band));
    final bool moved = now != _shown;
    _shown = now;
    if (moved) {
      _reveal(report);
    }
    final List<(_Node, int)> rows = _rows(report);
    if (moved) {
      final int at = rows.indexWhere(((_Node, int) r) => _isSelected(r.$1));
      if (at >= 0) {
        _scrollTo(at);
      }
    }
    return RawScrollbar(
      controller: _scroll,
      thumbVisibility: true,
      thickness: 6,
      radius: const Radius.circular(3),
      thumbColor: widget.theme.chromeText.withValues(alpha: 0.35),
      child: ListView.builder(
        controller: _scroll,
        itemExtent: _rowHeight,
        itemCount: rows.length,
        itemBuilder: (BuildContext context, int i) =>
            _row(rows[i].$1, rows[i].$2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: _c.strings.direction,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: widget.theme.chromeFill,
        border: BorderDirectional(
          end: BorderSide(color: widget.theme.pageBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _search(),
          Expanded(
            child: ListenableBuilder(
              listenable: _c,
              builder: (BuildContext context, _) => _tree(),
            ),
          ),
        ],
      ),
    ),
  );
}
