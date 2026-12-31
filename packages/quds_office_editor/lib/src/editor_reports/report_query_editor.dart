import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../embed/office_theme.dart';
import 'report_designer_controller.dart';
import 'report_designer_strings.dart';
import 'report_script_editor.dart';

/// Opens the window that makes a table from a query: write the SELECT, run it
/// to see its rows, and tick the columns to print. With [table], it edits the
/// query of that table. Nothing in the report changes until it is accepted,
/// which is one undo step. [onHelp] is behind a help button.
Future<void> showReportQueryEditor(
  BuildContext context,
  ReportDesignerController controller, {
  OfficeTheme theme = OfficeTheme.light,
  ReportDesignerStrings strings = ReportDesignerStrings.english,
  String? table,
  void Function(BuildContext context)? onHelp,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => reportWindowTheme(
    theme,
    strings,
    ReportQueryEditor(
      controller: controller,
      strings: strings,
      table: table,
      onHelp: onHelp,
    ),
  ),
);

/// Content of [showReportQueryEditor].
class ReportQueryEditor extends StatefulWidget {
  /// ReportQueryEditor API.
  const ReportQueryEditor({
    super.key,
    required this.controller,
    this.strings = ReportDesignerStrings.english,
    this.table,
    this.onHelp,
  });

  /// controller API.
  final ReportDesignerController controller;

  /// strings API.
  final ReportDesignerStrings strings;

  /// Table to edit; null for a new one.
  final String? table;

  /// Opens help about queries; without it there is no button.
  final void Function(BuildContext context)? onHelp;

  @override
  State<ReportQueryEditor> createState() => _ReportQueryEditorState();
}

/// A parameter that the report does not have yet.
class _Parameter {
  _Parameter(String name)
    : isDate = RegExp('dat|dia|day', caseSensitive: false).hasMatch(name) {
    type = isDate ? ReportVariableType.date : ReportVariableType.text;
    value.text = isDate ? 'today' : '';
  }

  final bool isDate;
  late ReportVariableType type;
  final TextEditingController value = TextEditingController();
}

class _Column {
  _Column(this.name, this.type, String title)
    : title = TextEditingController(text: title);

  final String name;
  ReportDataType type;
  final TextEditingController title;
  bool print = true;
}

class _ReportQueryEditorState extends State<ReportQueryEditor> {
  static const TextStyle _code = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: <String>['Liberation Mono', 'Courier New', 'monospace'],
    fontSize: 13.5,
    height: 1.4,
  );
  static const double _cell = 170;

  late final ReportDataTable? _old = widget.table == null
      ? null
      : _c.template.dataSchema.table(widget.table!);
  late final TextEditingController _sql = TextEditingController(
    text: _old?.sql ?? '',
  );
  late final TextEditingController _name = TextEditingController(
    text: _old?.name ?? '',
  );
  late String _connection = _firstConnection();
  late final FocusNode _focus = FocusNode(onKeyEvent: _onKey);
  final ScrollController _across = ScrollController();
  /// Table that the query runs for each row of; null to run once.
  late String? _forEach = _outerTable();
  final Map<String, _Parameter> _parameters = <String, _Parameter>{};
  final Map<String, _Column> _columns = <String, _Column>{};

  /// Rows of [_ran], the text that gave them.
  ReportSqlResult? _result;
  String _ran = '';
  String? _problem;
  bool _running = false;
  bool _named = false;
  bool _place = true;

  ReportDesignerController get _c => widget.controller;

  bool get _isNew => _old == null;

  String _t(String english) => widget.strings.t(english);

  String _firstConnection() {
    final String wanted = (_old?.connection ?? '').toLowerCase();
    return _c.sqlConnectors.keys.firstWhere(
      (String k) => k.toLowerCase() == wanted,
      orElse: () => _c.sqlConnectors.keys.first,
    );
  }

  /// The table around the one that is edited.
  String? _outerTable() {
    final ReportDataTable? old = _old;
    final int dot = old?.name.lastIndexOf('.') ?? -1;
    return dot > 0 &&
            _c.engine.isRowQuery(old!, data: _c.mockData)
        ? old.name.substring(0, dot)
        : null;
  }

  @override
  void initState() {
    super.initState();
    _old?.parameters.forEach((String name, String expression) {
      _parameters[name.toLowerCase()] = _Parameter(name)
        ..type = ReportVariableType.expression
        ..value.text = expression;
    });
    _findParameters();
    _sql.addListener(_typed);
    if (!_isNew &&
        _sql.text.trim().isNotEmpty &&
        _parameters.values.every(
          (_Parameter p) => p.type == ReportVariableType.expression,
        )) {
      unawaited(_run());
    }
  }

  @override
  void dispose() {
    _sql.dispose();
    _name.dispose();
    _focus.dispose();
    _across.dispose();
    for (final _Parameter p in _parameters.values) {
      p.value.dispose();
    }
    for (final _Column c in _columns.values) {
      c.title.dispose();
    }
    super.dispose();
  }

  void _typed() => setState(() {
    _findParameters();
    if (_isNew && !_named && _sql.text.trim().isNotEmpty) {
      _name.text = _c.queryTableName(_sql.text);
    }
  });

  List<String> _unknown = const <String>[];

  void _findParameters() {
    final Set<String> unknown = <String>{
      ..._c.unknownParameters(_sql.text, forEach: _forEach),
    };
    _unknown = <String>[
      for (final String p in ReportSql.parameters(_sql.text))
        // One with an expression stays, to change it.
        if (unknown.contains(p) ||
            _parameters[p.toLowerCase()]?.type ==
                ReportVariableType.expression)
          p,
    ];
    for (final String p in _unknown) {
      _parameters.putIfAbsent(p.toLowerCase(), () => _Parameter(p));
    }
  }

  Map<String, String> _expressions() => <String, String>{
    for (final String p in _unknown)
      if (_parameters[p.toLowerCase()] case final _Parameter x
          when x.type == ReportVariableType.expression)
        p: x.value.text.trim(),
  };

  List<ReportVariable> _variables() => <ReportVariable>[
    for (final String p in _unknown)
      if (_parameters[p.toLowerCase()]!.type != ReportVariableType.expression)
        ReportVariable(
          name: p,
          type: _parameters[p.toLowerCase()]!.type,
          value: _parameters[p.toLowerCase()]!.value.text.trim(),
          description: _titleOf(p),
          prompt: true,
        ),
  ];

  /// `client_name` as a heading.
  static String _titleOf(String name) {
    final String words = name.replaceAll('_', ' ').trim();
    return words.isEmpty
        ? name
        : words[0].toUpperCase() + words.substring(1).toLowerCase();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final bool run =
        event.logicalKey == LogicalKeyboardKey.f5 ||
        (event.logicalKey == LogicalKeyboardKey.enter &&
            (HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isMetaPressed));
    if (!run) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      unawaited(_run());
    }
    return KeyEventResult.handled;
  }

  Future<bool> _run() async {
    if (_running) {
      return false;
    }
    final String sql = _sql.text;
    final Map<String, Object?> values = <String, Object?>{};
    for (final ReportVariable v in _variables()) {
      if (v.error case final String error) {
        setState(() => _problem = ':${v.name}  ·  $error');
        return false;
      }
      values[v.name] = v.literal()?.toDart();
    }
    final Map<String, String> expressions = _expressions();
    for (final MapEntry<String, String> e in expressions.entries) {
      if (e.value.isEmpty) {
        setState(() => _problem = ':${e.key}  ·  Expression is empty');
        return false;
      }
    }
    final String? forEach = _forEach;
    setState(() {
      _running = true;
      _problem = null;
    });
    ReportSqlResult? result;
    String? problem;
    try {
      result = await _c.tryQuery(
        sql,
        connection: _connection,
        values: values,
        parameters: expressions,
        forEach: forEach,
      );
    } on Object catch (e) {
      problem = e is ReportSqlException ? e.message : '$e';
    }
    if (!mounted) {
      return false;
    }
    setState(() {
      _running = false;
      _result = result;
      _problem = problem;
      _ran = sql;
      for (final ({String name, ReportDataType type}) c
          in result?.columns ??
              const <({String name, ReportDataType type})>[]) {
        // Pictures and documents need an element of their own.
        final bool file = result!.rows.any((Map<String, Object?> row) {
          final Object? v = row[c.name];
          return v is Uint8List || v is String && v.startsWith(r'{\rtf');
        });
        final ReportDataColumn? old = _old?.column(c.name);
        _columns
            .putIfAbsent(
              c.name,
              () => _Column(
                c.name,
                c.type,
                old != null && old.description.isNotEmpty
                    ? old.description
                    : _titleOf(c.name),
              )..print = !file,
            )
            .type = c.type;
      }
    });
    return result != null;
  }

  /// Numbers with decimals print with two, unless the table says otherwise.
  String? _format(_Column c) {
    final ReportDataColumn? old = _old?.column(c.name);
    if (old != null) {
      return old.format;
    }
    return c.type == ReportDataType.number &&
            _result!.rows.any((Map<String, Object?> row) {
              final Object? v = row[c.name];
              return v is num && v != v.roundToDouble();
            })
        ? 'n2'
        : null;
  }

  Future<void> _accept() async {
    // The columns are those of the text as it is now.
    if ((_result == null || _ran != _sql.text) && !await _run()) {
      return;
    }
    final ReportSqlResult result = _result!;
    if (!mounted || _ran != _sql.text) {
      return;
    }
    final List<_Column> columns = <_Column>[
      for (final ({String name, ReportDataType type}) c in result.columns)
        _columns[c.name]!,
    ];
    final String name = _name.text.trim();
    final bool done = _c.saveQuery(
      _isNew && _forEach != null ? '$_forEach.$name' : name,
      connection: _connection,
      sql: _sql.text,
      result: result,
      variables: _variables(),
      parameters: _expressions(),
      columns: <ReportDataColumn>[
        for (final _Column c in columns)
          ReportDataColumn(
            name: c.name,
            type: c.type,
            format: _format(c),
            description: c.title.text.trim(),
          ),
      ],
      print: _isNew && _place
          ? <String>{
              for (final _Column c in columns)
                if (c.print) c.name,
            }
          : null,
    );
    if (done) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _c.notice);
    }
  }

  // ----------------------------------------------------------------- widgets

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Size screen = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: math.min(1000, screen.width - 40),
        height: math.min(760, screen.height - 40),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _isNew
                          ? _t('Table from a query')
                          : '${_t('Edit SQL')}  ·  ${_old!.name}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (_c.sqlConnectors.length > 1)
                    DropdownButton<String>(
                      value: _connection,
                      items: <DropdownMenuItem<String>>[
                        for (final String k in _c.sqlConnectors.keys)
                          DropdownMenuItem<String>(value: k, child: Text(k)),
                      ],
                      onChanged: (String? v) => setState(() {
                        _connection = v!;
                        _result = null;
                      }),
                    ),
                  if (widget.onHelp case final void Function(BuildContext) help)
                    TextButton.icon(
                      key: const ValueKey<String>('query help'),
                      onPressed: () => help(context),
                      icon: const Icon(Icons.help_outline),
                      label: Text(_t('Help')),
                    ),
                ],
              ),
              if (_forEach != null || (_isNew && _c.rowTables.isNotEmpty))
                _rowsOf(colors),
              const SizedBox(height: 10),
              Expanded(flex: 2, child: _query(colors)),
              if (_unknown.isNotEmpty) _asked(colors),
              const SizedBox(height: 10),
              _bar(colors),
              const SizedBox(height: 10),
              Expanded(flex: 3, child: _rows(colors)),
              const SizedBox(height: 12),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  /// Whether the query runs once, or for each row of a table, and what it can
  /// take from that row.
  Widget _rowsOf(ColorScheme colors) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Text(_t('For each row of')),
        if (_isNew)
          DropdownButton<String>(
            key: const ValueKey<String>('query rows'),
            value: _forEach ?? '',
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(
                value: '',
                child: Text(_t('None: it runs once')),
              ),
              for (final String t in _c.rowTables)
                DropdownMenuItem<String>(value: t, child: Text(t)),
            ],
            onChanged: (String? v) => setState(() {
              _forEach = v!.isEmpty ? null : v;
              _result = null;
              _findParameters();
            }),
          )
        else
          Text(_forEach!, style: _code),
        if (_forEach != null) ...<Widget>[
          const SizedBox(width: 8),
          Text(_t('Its values:'), style: TextStyle(color: colors.outline)),
          for (final String c in _c.rowParameters(_forEach!).take(24))
            ActionChip(
              key: ValueKey<String>('insert $c'),
              visualDensity: VisualDensity.compact,
              label: Text(':$c', style: _code.copyWith(fontSize: 12)),
              onPressed: () => _insert(':$c'),
            ),
        ],
      ],
    ),
  );

  void _insert(String text) {
    final TextSelection at = _sql.selection.isValid
        ? _sql.selection
        : TextSelection.collapsed(offset: _sql.text.length);
    _sql.value = TextEditingValue(
      text: _sql.text.replaceRange(at.start, at.end, text),
      selection: TextSelection.collapsed(offset: at.start + text.length),
    );
    _focus.requestFocus();
  }

  Widget _query(ColorScheme colors) => TextField(
    key: const ValueKey<String>('query sql'),
    controller: _sql,
    focusNode: _focus,
    autofocus: true,
    expands: true,
    maxLines: null,
    textAlignVertical: TextAlignVertical.top,
    textDirection: TextDirection.ltr,
    style: _code,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    decoration: InputDecoration(
      isDense: true,
      border: const OutlineInputBorder(),
      hintText:
          'SELECT code, name, price\n  FROM products\n WHERE price > :price',
      hintStyle: _code.copyWith(color: colors.outline),
    ),
  );

  Widget _asked(ColorScheme colors) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          _t(
            'New parameters. The report will ask for them before printing. '
            'Give a value to try the query:',
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: <Widget>[
            for (final String p in _unknown)
              _parameter(p, _parameters[p.toLowerCase()]!),
          ],
        ),
      ],
    ),
  );

  Widget _parameter(String name, _Parameter p) => Row(
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      Text(':$name', style: _code),
      const SizedBox(width: 8),
      DropdownButton<ReportVariableType>(
        value: p.type,
        items: <DropdownMenuItem<ReportVariableType>>[
          for (final ReportVariableType t in const <ReportVariableType>[
            ReportVariableType.text,
            ReportVariableType.number,
            ReportVariableType.date,
            ReportVariableType.expression,
          ])
            DropdownMenuItem<ReportVariableType>(
              value: t,
              child: Text(widget.strings.option(t.name)),
            ),
        ],
        onChanged: (ReportVariableType? t) => setState(() {
          p.type = t!;
          // What was there may not be a value of the new type.
          p.value.text = switch (t) {
            ReportVariableType.date => 'today',
            ReportVariableType.number => '0',
            _ => '',
          };
        }),
      ),
      const SizedBox(width: 8),
      SizedBox(
        width: p.type == ReportVariableType.expression ? 260 : 130,
        child: TextField(
          key: ValueKey<String>('parameter $name'),
          controller: p.value,
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            isDense: true,
            border: const OutlineInputBorder(),
            hintText: switch (p.type) {
              ReportVariableType.date => 'yyyy-mm-dd',
              ReportVariableType.expression =>
                _forEach == null ? 'Data.order.number' : 'TRIM(item.code)',
              _ => null,
            },
          ),
        ),
      ),
    ],
  );

  Widget _bar(ColorScheme colors) {
    final ReportSqlResult? result = _result;
    final String? problem = _problem;
    final (String text, Color color) = _running
        ? (_t('Reading data…'), colors.outline)
        : problem != null
        ? (widget.strings.message(problem), colors.error)
        : result == null
        ? (
            _t('Run the query to see its rows and choose the columns.'),
            colors.outline,
          )
        : _ran != _sql.text
        ? (
            _t('The query has changed: run it again to see its rows.'),
            colors.outline,
          )
        : result.rows.isEmpty
        ? (_t('The query gives no rows.'), colors.outline)
        : result.truncated
        ? (
            widget.strings.message(
              'Showing the first ${result.rows.length} rows',
            ),
            colors.outline,
          )
        : (widget.strings.count(result.rows.length, 'row'), colors.outline);
    return Row(
      children: <Widget>[
        Tooltip(
          message: 'Ctrl+Enter',
          child: FilledButton.tonalIcon(
            onPressed: _running || _sql.text.trim().isEmpty ? null : _run,
            icon: const Icon(Icons.play_arrow),
            label: Text(_t('Run query')),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SelectableText(
            text,
            maxLines: problem == null ? 1 : 3,
            style: TextStyle(color: color),
          ),
        ),
      ],
    );
  }

  Widget _rows(ColorScheme colors) {
    final ReportSqlResult? result = _result;
    if (result == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: colors.outlineVariant),
        ),
      );
    }
    final List<_Column> columns = <_Column>[
      for (final ({String name, ReportDataType type}) c in result.columns)
        _columns[c.name]!,
    ];
    final ReportFormatter show = ReportFormatter(
      defaults: _c.template.formats,
    );
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) => Scrollbar(
          controller: _across,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _across,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: math.max(box.maxWidth, columns.length * _cell),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    color: colors.surfaceContainerHighest,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        for (final _Column c in columns) _heading(c, colors),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemExtent: 26,
                      itemCount: result.rows.length,
                      itemBuilder: (BuildContext context, int i) => Row(
                        children: <Widget>[
                          for (final _Column c in columns)
                            Container(
                              width: _cell,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              alignment: c.type == ReportDataType.number
                                  ? AlignmentDirectional.centerEnd
                                  : AlignmentDirectional.centerStart,
                              child: Text(
                                switch (result.rows[i][c.name]) {
                                  null => '',
                                  final Uint8List bytes =>
                                    '(${bytes.length} bytes)',
                                  final Object v => show.format(
                                    ReportValue.from(v),
                                    _format(c),
                                  ),
                                },
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _place && _isNew && !c.print
                                      ? colors.outline
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The name of a column, whether it prints, and under what title.
  Widget _heading(_Column c, ColorScheme colors) => SizedBox(
    width: _cell,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (_isNew && _place)
                SizedBox(
                  width: 26,
                  height: 26,
                  child: Checkbox(
                    key: ValueKey<String>('print ${c.name}'),
                    value: c.print,
                    onChanged: (bool? v) => setState(() => c.print = v!),
                  ),
                ),
              Expanded(
                child: Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _code.copyWith(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            key: ValueKey<String>('title ${c.name}'),
            controller: c.title,
            enabled: !_isNew || !_place || c.print,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _footer() => Row(
    children: <Widget>[
      if (_isNew) ...<Widget>[
        SizedBox(
          width: 210,
          child: TextField(
            key: const ValueKey<String>('query name'),
            controller: _name,
            onChanged: (_) => _named = true,
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              labelText: _t('Name of the table'),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: InkWell(
            onTap: () => setState(() => _place = !_place),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Checkbox(
                  key: const ValueKey<String>('query place'),
                  value: _place,
                  onChanged: (bool? v) => setState(() => _place = v!),
                ),
                Flexible(child: Text(_t('Put it on the page'))),
              ],
            ),
          ),
        ),
      ],
      const Spacer(),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(_t('Cancel')),
      ),
      const SizedBox(width: 8),
      FilledButton(
        onPressed: _running || _sql.text.trim().isEmpty ? null : _accept,
        child: Text(_t(_isNew ? 'Create table' : 'Save')),
      ),
    ],
  );
}
