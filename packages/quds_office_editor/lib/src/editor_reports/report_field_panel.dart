import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../embed/office_theme.dart';
import 'render_report_designer.dart';
import 'report_designer_controller.dart';
import 'report_drag_item.dart';

/// The data, variables and bands of a report, to drag onto its canvas. A
/// double click adds one to the selected band.
class ReportFieldPanel extends StatefulWidget {
  /// ReportFieldPanel API.
  const ReportFieldPanel({
    super.key,
    required this.controller,
    required this.onDragStart,
    this.theme = OfficeTheme.light,
  });

  /// controller API.
  final ReportDesignerController controller;

  /// theme API.
  final OfficeTheme theme;

  /// The pointer started to drag an item.
  final void Function(ReportDragItem item, PointerEvent event) onDragStart;

  /// Panel width, logical pixels.
  static const double width = 200;

  @override
  State<ReportFieldPanel> createState() => _ReportFieldPanelState();
}

class _Row {
  const _Row(
    this.label, {
    this.item,
    this.action,
    this.toggle,
    this.depth = 0,
    this.mark = '',
    this.color,
  });

  final String label;
  final ReportDragItem? item;

  /// What a click on the row does.
  final VoidCallback? action;

  /// What a click on the row opens and closes.
  final String? toggle;
  final int depth;

  /// Letters for the type of a value.
  final String mark;
  final Color? color;
}

class _ReportFieldPanelState extends State<ReportFieldPanel> {
  final Map<String, bool> _open = <String, bool>{};
  final ScrollController _scroll = ScrollController();
  String? _hover;
  ReportDragItem? _pressed;
  Offset _down = Offset.zero;

  ReportDesignerController get _c => widget.controller;

  String _t(String english) => _c.strings.t(english);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _isOpen(String key, {bool initially = true}) => _open[key] ?? initially;

  static String _markOf(ReportDataType type) => switch (type) {
    ReportDataType.text => 'Aa',
    ReportDataType.number => '12',
    ReportDataType.boolean => 'y/n',
    ReportDataType.date => '31',
  };

  List<_Row> _rows() {
    final List<ReportDataTableView> tables = _c.dataOutline;
    final bool few = tables.length <= 4;
    final bool noData = tables.every(
      (ReportDataTableView t) => t.isFields && t.rows.isEmpty,
    );
    final List<ReportVariable> variables = _c.template.variables;
    return <_Row>[
      _Row(_t('Data'), toggle: 'data'),
      if (_isOpen('data')) ...<_Row>[
        if (_c.sqlConnectors.isNotEmpty)
          _Row(_t('+ Table from SQL'), action: _c.editQuery, depth: 1)
        else if (noData)
          _Row(_t('Add tables with the Data button'), depth: 1),
        for (final ReportDataTableView t in tables)
          if (!t.isFields) ...<_Row>[
            _Row(
              t.title,
              item: ReportDragTable(t.name),
              toggle: 't:${t.name}',
              depth: 1,
            ),
            if (_isOpen('t:${t.name}', initially: few))
              for (final ReportDataColumnView c in t.columns)
                _Row(
                  c.name,
                  item: ReportDragColumn(t.name, c.name),
                  depth: 2,
                  mark: c.isCalculated ? 'fx' : _markOf(c.type),
                ),
          ] else if (t.rows.isNotEmpty) ...<_Row>[
            _Row(_t('Fields'), toggle: 'fields', depth: 1),
            if (_isOpen('fields'))
              for (final List<ReportValue> row in t.rows)
                _Row(
                  row[0].displayText,
                  item: ReportDragField(row[0].displayText),
                  depth: 2,
                  mark: _markOf(
                    ReportDataType.fromName(row[2].displayText) ??
                        ReportDataType.text,
                  ),
                ),
          ],
      ],
      if (variables.isNotEmpty) ...<_Row>[
        _Row(_t('Variables'), toggle: 'variables'),
        if (_isOpen('variables'))
          for (final ReportVariable v in variables)
            _Row(
              v.name,
              item: ReportDragVariable(v.name),
              depth: 1,
              mark: '{ }',
            ),
      ],
      _Row(_t('Bands'), toggle: 'bands'),
      if (_isOpen('bands'))
        for (final ReportBandKind kind in ReportBandKind.values)
          _Row(
            _t(RenderReportDesigner.bandName(kind)),
            item: ReportDragBand(kind),
            depth: 1,
            color: RenderReportDesigner.bandColor(kind),
          ),
    ];
  }

  void _onMove(PointerMoveEvent e) {
    final ReportDragItem? item = _pressed;
    if (item == null) {
      return;
    }
    final Offset by = e.position - _down;
    // Up and down scrolls the list with a finger.
    if (e.kind == PointerDeviceKind.touch
        ? by.dx.abs() > 12 && by.dx.abs() > by.dy.abs()
        : by.distance > 5) {
      _pressed = null;
      widget.onDragStart(item, e);
    }
  }

  Widget _row(_Row row, int index) {
    final OfficeTheme theme = widget.theme;
    final String key = '$index:${row.label}';
    final Color ink = theme.chromeText;
    final bool heading = row.depth == 0;
    final String? toggle = row.toggle;
    final TextStyle style = TextStyle(
      fontFamily: theme.fontFamily ?? 'Liberation Sans',
      fontFamilyFallback: const <String>['Noto Naskh Arabic'],
      fontSize: heading ? 11 : 12,
      fontWeight: heading ? FontWeight.w600 : FontWeight.w400,
      color: ink,
      decoration: TextDecoration.none,
    );
    final bool open = switch (toggle) {
      null => false,
      _ when toggle.startsWith('t:') => _isOpen(
        toggle,
        initially: _c.dataOutline.length <= 4,
      ),
      _ => _isOpen(toggle),
    };
    final Color? swatch = row.color;
    return MouseRegion(
      cursor: row.item != null
          ? SystemMouseCursors.grab
          : toggle != null || row.action != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = key),
      onExit: (_) {
        if (_hover == key) {
          setState(() => _hover = null);
        }
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (PointerDownEvent e) {
          if (e.buttons == kPrimaryButton) {
            _pressed = row.item;
            _down = e.position;
          }
        },
        onPointerMove: _onMove,
        onPointerUp: (_) => _pressed = null,
        onPointerCancel: (_) => _pressed = null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toggle == null
              ? row.action
              : () => setState(() => _open[toggle] = !open),
          onDoubleTap: toggle != null || row.item == null
              ? null
              : () => _c.insertItem(row.item!),
          child: Container(
            height: heading ? 26 : 24,
            color: _hover == key && (row.item != null || row.action != null)
                ? theme.selectionStroke.withValues(alpha: 0.10)
                : null,
            padding: EdgeInsetsDirectional.only(
              start: 8 + row.depth * 10.0,
              end: 6,
            ),
            child: Row(
              children: <Widget>[
                if (toggle != null)
                  SizedBox(
                    width: 12,
                    child: Text(open ? '−' : '+', style: style),
                  ),
                if (swatch != null)
                  Container(
                    width: 12,
                    height: 8,
                    margin: const EdgeInsetsDirectional.only(end: 6),
                    decoration: BoxDecoration(
                      color: swatch,
                      border: Border.all(color: ink.withValues(alpha: 0.35)),
                    ),
                  ),
                if (row.mark.isNotEmpty)
                  SizedBox(
                    width: 22,
                    child: Text(
                      row.mark,
                      maxLines: 1,
                      style: style.copyWith(
                        fontSize: 9.5,
                        color: ink.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    row.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<_Row> rows = _rows();
    return Directionality(
      textDirection: _c.strings.direction,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.theme.chromeFill,
          border: BorderDirectional(
            end: BorderSide(color: widget.theme.pageBorder),
          ),
        ),
        child: RawScrollbar(
          controller: _scroll,
          thumbVisibility: true,
          thickness: 6,
          radius: const Radius.circular(3),
          thumbColor: widget.theme.chromeText.withValues(alpha: 0.35),
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: rows.length,
            itemBuilder: (BuildContext context, int i) => _row(rows[i], i),
          ),
        ),
      ),
    );
  }
}
