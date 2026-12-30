import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../embed/office_theme.dart';
import 'render_report_designer.dart';
import 'report_designer_controller.dart';
import 'report_designer_strings.dart';

/// Opens the editor of all scripts of the report of [controller].
///
/// The list on the left has the report, its bands, and its elements, each with
/// what can run before and after it prints. In a report that inherits, it
/// tells the scripts of the base report from those that replace them. Mistakes show while typing; **Check** also
/// runs the scripts with the preview data. Saving is one undo step; nothing
/// changes until then. [slot] is the script to open ([ReportScriptSlot.path]);
/// by default, that of the selection.
Future<void> showReportScriptEditor(
  BuildContext context,
  ReportDesignerController controller, {
  OfficeTheme theme = OfficeTheme.light,
  ReportDesignerStrings strings = ReportDesignerStrings.english,
  String? slot,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => reportWindowTheme(
    theme,
    strings,
    ReportScriptEditor(
      controller: controller,
      strings: strings,
      initialSlot: slot,
    ),
  ),
);

/// [child], a window of the designer, in its [theme] and the direction of
/// [strings].
Widget reportWindowTheme(
  OfficeTheme theme,
  ReportDesignerStrings strings,
  Widget child,
) {
  final bool dark =
      ThemeData.estimateBrightnessForColor(theme.pageBackground) ==
      Brightness.dark;
  return Theme(
    data: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: theme.selectionStroke,
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      fontFamily: theme.fontFamily,
      visualDensity: VisualDensity.compact,
    ),
    child: Directionality(textDirection: strings.direction, child: child),
  );
}

/// Content of [showReportScriptEditor].
class ReportScriptEditor extends StatefulWidget {
  /// ReportScriptEditor API.
  const ReportScriptEditor({
    super.key,
    required this.controller,
    this.strings = ReportDesignerStrings.english,
    this.initialSlot,
  });

  /// controller API.
  final ReportDesignerController controller;

  /// strings API.
  final ReportDesignerStrings strings;

  /// Script to open ([ReportScriptSlot.path]).
  final String? initialSlot;

  @override
  State<ReportScriptEditor> createState() => _ReportScriptEditorState();
}

typedef _Finding = ({
  ReportScriptSlot? slot,
  int line,
  String message,
  bool isError,
});

class _ReportScriptEditorState extends State<ReportScriptEditor> {
  static const TextStyle _code = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: <String>['Liberation Mono', 'Courier New', 'monospace'],
    fontSize: 13.5,
    height: 1.45,
  );
  static const StrutStyle _strut = StrutStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: <String>['Liberation Mono', 'Courier New', 'monospace'],
    fontSize: 13.5,
    height: 1.45,
    forceStrutHeight: true,
  );
  static const double _pad = 8;

  final ScrollController _vertical = ScrollController();
  final ScrollController _horizontal = ScrollController();
  late final FocusNode _focus = FocusNode(onKeyEvent: _onKey);
  final Map<String, _ScriptText> _texts = <String, _ScriptText>{};

  /// The report with what was typed.
  late final ReportTemplate _draft = widget.controller.template.copy();
  late final List<ReportScriptSlot> _slots = ReportScriptSlot.of(_draft);
  late ReportScriptSlot _slot = _initial();

  bool _onlyScripted = false;
  bool _showBase = true;
  String _find = '';
  final Set<String> _closed = <String>{};
  final GlobalKey _current = GlobalKey();
  bool _help = true;
  String _search = '';
  List<ReportScriptProblem> _mistakes = const <ReportScriptProblem>[];

  /// Messages of the last run. Null before it and after a change.
  List<_Finding>? _run;
  Timer? _checking;
  ReportCompletionResult? _completion;
  int _choice = 0;
  bool _applying = false;

  ReportDesignerController get _c => widget.controller;

  String _t(String english) => widget.strings.t(english);

  bool _hasText(ReportScriptSlot s) => s.read(_draft).trim().isNotEmpty;

  _ScriptText get _text => _texts.putIfAbsent(_slot.key, () {
    final _ScriptText t = _ScriptText(_slot.read(_draft));
    t.addListener(() => _typed(t));
    return t;
  });

  bool get _dirty =>
      _slots.any((ReportScriptSlot s) => s.read(_draft) != s.read(_c.template));

  ReportScriptSlot _initial() {
    for (final ReportScriptSlot s in _slots) {
      if (s.key == widget.initialSlot) {
        return s;
      }
    }
    final ReportBand? band = _c.selectedBand == null ? null : _c.currentBand;
    bool selected(ReportScriptSlot s) => _c.primary != null
        ? s.elementId == _c.primary!.id
        : band != null
        ? s.elementId == null &&
              s.band == band.kind &&
              s.section == band.section &&
              s.level == ReportScriptSlot.groupLevelOf(band)
        : s.band == null;
    final List<ReportScriptSlot> own = _slots.where(selected).toList();
    return own.where(_hasText).firstOrNull ?? own.firstOrNull ?? _slots.first;
  }

  @override
  void initState() {
    super.initState();
    _mistakes = _c.checkScripts(_draft);
    _showCurrent();
  }

  /// Scrolls the list to what is open.
  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final BuildContext? row = _current.currentContext;
    if (row != null && row.mounted) {
      unawaited(Scrollable.ensureVisible(row, alignment: 0.4));
    }
  });

  @override
  void dispose() {
    _checking?.cancel();
    for (final _ScriptText t in _texts.values) {
      t.dispose();
    }
    _focus.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- editing

  void _typed(_ScriptText text) {
    if (!mounted || !identical(text, _text)) {
      return;
    }
    final bool changed = text.text != _slot.read(_draft);
    final int caret = text.selection.baseOffset;
    setState(() {
      if (changed) {
        _slot.write(_draft, text.text);
        _run = null;
        _checking?.cancel();
        _checking = Timer(const Duration(milliseconds: 300), _check);
      }
      if (_applying || !changed || !text.selection.isCollapsed) {
        _completion = null;
        return;
      }
      _suggest(caret);
    });
  }

  void _check() {
    if (mounted) {
      setState(() => _mistakes = _c.checkScripts(_draft));
    }
  }

  void _suggest(int caret, {bool force = false}) {
    _completion = _c.completeScript(
      _draft,
      _slot,
      _text.text,
      caret,
      force: force,
    );
    _choice = 0;
  }

  void _edit(int from, int to, String insert, {int back = 0}) {
    final TextEditingController t = _text;
    _applying = true;
    t.value = TextEditingValue(
      text: t.text.replaceRange(from, to, insert),
      selection: TextSelection.collapsed(offset: from + insert.length - back),
    );
    _applying = false;
    _focus.requestFocus();
  }

  /// Puts [insert] in place of the selection.
  void _insert(String insert, {int back = 0}) {
    final TextEditingController t = _text;
    final TextSelection s = t.selection;
    final int from = s.isValid ? s.start : t.text.length;
    _edit(from, s.isValid ? s.end : from, insert, back: back);
  }

  void _accept(ReportCompletionItem item) {
    final ReportCompletionResult r = _completion!;
    _edit(r.start, r.end, item.insert, back: item.caretBack);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final bool ctrl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final ReportCompletionResult? open = _completion;
    if (ctrl && key == LogicalKeyboardKey.space) {
      setState(() => _suggest(_text.selection.baseOffset, force: true));
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyS) {
      _save();
      return KeyEventResult.handled;
    }
    if (ctrl) {
      return KeyEventResult.ignored;
    }
    if (open != null) {
      final int n = open.items.length;
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        final int by = key == LogicalKeyboardKey.arrowDown ? 1 : n - 1;
        setState(() => _choice = (_choice + by) % n);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.tab) {
        _accept(open.items[_choice]);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        setState(() => _completion = null);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.tab &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _insert('  ');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter) {
      final String before = _text.text.substring(
        0,
        math.max(0, _text.selection.start),
      );
      final String line = before.substring(before.lastIndexOf('\n') + 1);
      final String indent = RegExp('^ *').stringMatch(line)!;
      _insert('\n$indent${line.trimRight().endsWith('{') ? '  ' : ''}');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // --------------------------------------------------------------- commands

  void _open(ReportScriptSlot slot, {int? line}) {
    setState(() {
      _slot = slot;
      _completion = null;
    });
    final TextEditingController t = _text;
    if (line != null) {
      _showCurrent();
      final List<String> lines = t.text.split('\n');
      final int at = math.min(line, lines.length) - 1;
      final int from = lines
          .take(at)
          .fold(0, (int n, String l) => n + l.length + 1);
      t.selection = TextSelection(
        baseOffset: from,
        extentOffset: from + lines[at].length,
      );
    }
    _focus.requestFocus();
  }

  static final RegExp _message = RegExp(
    r'^(?:Report script|Script of (.*) \((before|after) print\)), '
    r'line (\d+): (.*)$',
    dotAll: true,
  );

  /// Looks for mistakes, and runs the scripts with the preview data.
  void _test() {
    _checking?.cancel();
    final List<_Finding> found = <_Finding>[];
    for (final String w in _c.runScripts(_draft)) {
      final RegExpMatch? m = _message.firstMatch(w);
      final ReportScriptSlot? slot = m == null
          ? null
          : _slots
                .where(
                  (ReportScriptSlot s) => m[1] == null
                      ? s.band == null
                      : s.owner == m[1] &&
                            s.property == '${m[2]}Print' &&
                            _hasText(s),
                )
                .firstOrNull;
      found.add((
        slot: slot,
        line: m == null ? 0 : int.parse(m[3]!),
        message: m == null ? w : m[4]!,
        isError: m != null,
      ));
    }
    setState(() {
      _mistakes = _c.checkScripts(_draft);
      _run = found;
    });
  }

  void _save() {
    final ReportScriptSlot last = _slot;
    if (_dirty) {
      _c.setScripts(<ReportScriptSlot, String>{
        for (final ReportScriptSlot s in _slots) s: s.read(_draft),
      });
    }
    if (last.elementId != null) {
      _c.select(last.elementId);
    } else {
      _c.selectBand(last.band, section: last.section, level: last.level);
    }
    Navigator.of(context).pop();
  }

  Future<void> _cancel() async {
    if (_dirty) {
      final bool? discard = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          content: Text(_t('Discard the changes to the scripts?')),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_t('Keep editing')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t('Discard')),
            ),
          ],
        ),
      );
      if (discard != true) {
        return;
      }
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  // ----------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool wide = screen.width >= 900;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool popped, Object? _) {
        if (!popped) {
          unawaited(_cancel());
        }
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: math.min(1400, screen.width - 40),
          height: math.min(900, screen.height - 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(wide),
              Divider(height: 1, color: colors.outlineVariant),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(width: wide ? 340 : 240, child: _list(colors)),
                    VerticalDivider(width: 1, color: colors.outlineVariant),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          ..._inherited(colors),
                          Expanded(child: _editor(colors)),
                          Divider(height: 1, color: colors.outlineVariant),
                          SizedBox(height: 130, child: _results(colors)),
                        ],
                      ),
                    ),
                    if (_help && wide) ...<Widget>[
                      VerticalDivider(width: 1, color: colors.outlineVariant),
                      SizedBox(width: 290, child: _reference(colors)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(bool wide) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Row(
      children: <Widget>[
        Expanded(
          child: Text(
            '${_t('Scripts')}  ·  ${_title(_slot)}',
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (wide)
          IconButton(
            tooltip: _t('Help'),
            isSelected: _help,
            onPressed: () => setState(() => _help = !_help),
            icon: const Icon(Icons.menu_book_outlined),
          ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: _test,
          icon: const Icon(Icons.play_arrow),
          label: Text(_t('Check and run')),
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: _cancel, child: Text(_t('Cancel'))),
        const SizedBox(width: 8),
        FilledButton(onPressed: _save, child: Text(_t('Save'))),
      ],
    ),
  );

  String _event(ReportScriptSlot s) => switch (s.property) {
    'beforePrint' => _t('Before print'),
    'afterPrint' => _t('After print'),
    _ => _t('Report script'),
  };

  String _title(ReportScriptSlot s) =>
      s.band == null ? _event(s) : '${_name(s)}  ·  ${_event(s)}';

  String _name(ReportScriptSlot s) {
    final ReportBand? band = s.elementId == null ? s.bandIn(_draft) : null;
    return band == null
        ? widget.strings.element(s.owner)
        : RenderReportDesigner.captionOf(band, widget.strings);
  }

  bool _isWrong(ReportScriptSlot s) =>
      _mistakes.any((ReportScriptProblem p) => _isOf(p, s));

  bool _isOf(ReportScriptProblem p, ReportScriptSlot s) =>
      p.path == s.path && identical(p.owner, s.objectIn(_draft));

  /// What the base report has in [s], and whether it is the same here.
  ({String source, bool same})? _base(ReportScriptSlot s) {
    final String source = s.readBase(_draft);
    return source.trim().isEmpty
        ? null
        : (source: source, same: source.trim() == s.read(_draft).trim());
  }

  // ------------------------------------------------------------------- list

  static const Map<ReportElementType, IconData> _icons =
      <ReportElementType, IconData>{
        ReportElementType.text: Icons.text_fields,
        ReportElementType.image: Icons.image_outlined,
        ReportElementType.table: Icons.table_chart_outlined,
        ReportElementType.barcode: Icons.qr_code,
        ReportElementType.shape: Icons.crop_square,
        ReportElementType.chart: Icons.bar_chart,
        ReportElementType.crosstab: Icons.grid_on,
        ReportElementType.subreport: Icons.article_outlined,
        ReportElementType.word: Icons.description_outlined,
      };

  Widget _list(ColorScheme colors) {
    final List<Widget> rows = <Widget>[];
    final ReportScriptSlot report = _slots.first;
    final String find = _find.trim().toLowerCase();
    if (find.isEmpty) {
      rows.add(
        _owner(
          colors,
          <ReportScriptSlot>[report],
          icon: Icons.description_outlined,
          name: _event(report),
          bold: true,
        ),
      );
    }
    // The band and its elements, each with its two scripts.
    List<ReportScriptSlot> of(ReportBand b, String? element) =>
        <ReportScriptSlot>[
          for (final ReportScriptSlot s in _slots)
            if (s.band == b.kind &&
                s.section == b.section &&
                s.level == ReportScriptSlot.groupLevelOf(b) &&
                s.elementId == element)
              s,
        ];
    bool shown(List<ReportScriptSlot> own) =>
        !_onlyScripted ||
        own.any((ReportScriptSlot s) => _hasText(s) || s.key == _slot.key);
    for (final ReportBand b in _draft.bands) {
      final List<ReportScriptSlot> own = of(b, null);
      final String name = _name(own.first);
      final bool named = name.toLowerCase().contains(find);
      final List<ReportElement> elements =
          <ReportElement>[
            for (final ReportElement e in b.elements)
              if (shown(of(b, e.id)) &&
                  (named ||
                      widget.strings
                          .element(e.displayName)
                          .toLowerCase()
                          .contains(find) ||
                      _content(e).toLowerCase().contains(find)))
                e,
          ]..sort((ReportElement p, ReportElement q) {
            final int down = p.y.compareTo(q.y);
            return down != 0 ? down : p.x.compareTo(q.x);
          });
      if (elements.isEmpty && !(named && shown(own))) {
        continue;
      }
      final String id = own.first.key;
      final bool closed = find.isEmpty && _closed.contains(id);
      rows.add(
        _owner(
          colors,
          own,
          icon: closed ? Icons.chevron_right : Icons.expand_more,
          name: name,
          bold: true,
          onIcon: () =>
              setState(() => closed ? _closed.remove(id) : _closed.add(id)),
        ),
      );
      for (final ReportElement e in elements) {
        if (!closed || e.id == _slot.elementId) {
          rows.add(
            _owner(
              colors,
              of(b, e.id),
              icon: _icons[e.type] ?? Icons.widgets_outlined,
              name: widget.strings.element(e.displayName),
              content: _content(e),
            ),
          );
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: TextField(
            key: const ValueKey<String>('find'),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              hintText: _t('Search bands and elements'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (String v) => setState(() => _find = v),
          ),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: const EdgeInsetsDirectional.only(start: 10, end: 4),
          title: Text(_t('Only those with a script')),
          value: _onlyScripted,
          onChanged: (bool v) => setState(() => _onlyScripted = v),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ],
    );
  }

  /// What tells [e] from others in the list: its text.
  static String _content(ReportElement e) => e is ReportTextElement
      ? e.text.replaceAll(RegExp(r'\s+'), ' ').trim()
      : '';

  /// One line of the list: a band, an element, or the report, with a button
  /// for each of its scripts.
  Widget _owner(
    ColorScheme colors,
    List<ReportScriptSlot> own, {
    required IconData icon,
    required String name,
    String content = '',
    bool bold = false,
    VoidCallback? onIcon,
  }) {
    final bool current = own.any((ReportScriptSlot s) => s.key == _slot.key);
    final bool element = own.first.elementId != null;
    return Material(
      key: current ? _current : null,
      color: current
          ? colors.secondaryContainer
          : bold
          ? colors.surfaceContainerHigh
          : Colors.transparent,
      child: InkWell(
        onTap: () => _open(own.where(_hasText).firstOrNull ?? own.first),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(element ? 22 : 6, 3, 6, 3),
          child: Row(
            children: <Widget>[
              InkWell(
                onTap: onIcon,
                child: Icon(icon, size: 18, color: colors.outline),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: bold ? FontWeight.w700 : null,
                      ),
                    ),
                    if (content.isNotEmpty)
                      Text(
                        content,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: colors.outline),
                      ),
                  ],
                ),
              ),
              for (final ReportScriptSlot s in own) _button(colors, s),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens [s], and tells what it has: a script, that of the base, or none.
  Widget _button(ColorScheme colors, ReportScriptSlot s) {
    final bool has = _hasText(s);
    final bool wrong = _isWrong(s);
    final ({String source, bool same})? base = _base(s);
    final (Color? fill, Color ink) = wrong
        ? (colors.errorContainer, colors.onErrorContainer)
        : !has
        ? (null, colors.outline)
        : base?.same ?? false
        ? (colors.tertiaryContainer, colors.onTertiaryContainer)
        : (colors.primary, colors.onPrimary);
    final String? note = base == null
        ? null
        : base.same
        ? _t('Inherited from the base report')
        : _t('Replaces the script of the base report');
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: Tooltip(
        message: note == null ? _event(s) : '${_event(s)}\n$note',
        child: Material(
          color: fill ?? Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(
              color: s.key == _slot.key
                  ? colors.onSurface
                  : colors.outlineVariant,
              width: s.key == _slot.key ? 1.5 : 1,
            ),
          ),
          child: InkWell(
            key: ValueKey<String>(s.key),
            onTap: () => _open(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (wrong || base != null) ...<Widget>[
                    Icon(
                      wrong
                          ? Icons.error
                          : base!.same
                          ? Icons.link
                          : Icons.edit,
                      size: 11,
                      color: ink,
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(switch (s.property) {
                    'beforePrint' => _t('Before'),
                    'afterPrint' => _t('After'),
                    _ => _t('Script'),
                  }, style: TextStyle(fontSize: 11, color: ink)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ inheritance

  void _replace(String source) => _edit(0, _text.text.length, source);

  /// Above the code: the script of the base report, and what to do with it.
  List<Widget> _inherited(ColorScheme colors) {
    final ({String source, bool same})? base = _base(_slot);
    if (base == null) {
      return const <Widget>[];
    }
    return <Widget>[
      Container(
        color: colors.tertiaryContainer,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: <Widget>[
            Icon(base.same ? Icons.link : Icons.edit, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _t(
                  base.same
                      ? 'Inherited from the base report'
                      : 'Replaces the script of the base report',
                ),
              ),
            ),
            if (base.same)
              FilledButton.tonal(
                onPressed: () => _replace('base();\n'),
                child: Text(_t('Override')),
              )
            else ...<Widget>[
              TextButton(
                onPressed: () => setState(() => _showBase = !_showBase),
                child: Text(
                  _t(
                    _showBase
                        ? 'Hide that of the base'
                        : 'Show that of the base',
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _replace(base.source),
                child: Text(_t('Reset to base')),
              ),
            ],
          ],
        ),
      ),
      if (_showBase && !base.same)
        Container(
          key: const ValueKey<String>('base script'),
          constraints: const BoxConstraints(maxHeight: 150),
          color: colors.surfaceContainerHighest,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(_pad),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText.rich(
                TextSpan(
                  style: _code.copyWith(fontSize: 12.5),
                  children: _ScriptText.spans(
                    base.source,
                    _ScriptColors.of(Theme.of(context).brightness),
                  ),
                ),
              ),
            ),
          ),
        ),
      Divider(height: 1, color: colors.outlineVariant),
    ];
  }

  // ----------------------------------------------------------------- editor

  Widget _editor(ColorScheme colors) {
    final _ScriptText text = _text
      ..colors = _ScriptColors.of(Theme.of(context).brightness);
    final List<String> lines = text.text.split('\n');
    final Set<int> wrong = <int>{
      for (final ReportScriptProblem p in _mistakes)
        if (_isOf(p, _slot)) p.line,
      for (final _Finding f in _run ?? const <_Finding>[])
        if (f.slot?.key == _slot.key) f.line,
    };
    final TextPainter measure = TextPainter(
      text: const TextSpan(text: 'M', style: _code),
      strutStyle: _strut,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final double row = measure.height;
    final double letter = measure.width;
    measure.dispose();
    final double gutter = letter * math.max(3, '${lines.length}'.length) + 18;
    final int longest = lines.fold(
      0,
      (int n, String l) => math.max(n, l.length),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) {
          // Room for wide letters, so that a line never wraps.
          final double width = math.max(
            box.maxWidth - gutter,
            longest * letter * 1.15 + 80,
          );
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: <Widget>[
              Scrollbar(
                controller: _vertical,
                child: SingleChildScrollView(
                  controller: _vertical,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Container(
                            width: gutter,
                            color: colors.surfaceContainerHighest,
                            padding: const EdgeInsets.only(top: _pad, right: 8),
                            child: Text.rich(
                              TextSpan(
                                children: <InlineSpan>[
                                  for (int i = 1; i <= lines.length; i++)
                                    TextSpan(
                                      text: i == lines.length ? '$i' : '$i\n',
                                      style: TextStyle(
                                        color: wrong.contains(i)
                                            ? colors.error
                                            : colors.outline,
                                        fontWeight: wrong.contains(i)
                                            ? FontWeight.w700
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                              textAlign: TextAlign.right,
                              style: _code,
                              strutStyle: _strut,
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              controller: _horizontal,
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(
                                width: width,
                                child: TextField(
                                  key: ValueKey<String>('code ${_slot.key}'),
                                  controller: text,
                                  focusNode: _focus,
                                  autofocus: true,
                                  expands: true,
                                  maxLines: null,
                                  textAlignVertical: TextAlignVertical.top,
                                  style: _code,
                                  strutStyle: _strut,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  smartDashesType: SmartDashesType.disabled,
                                  smartQuotesType: SmartQuotesType.disabled,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    contentPadding: const EdgeInsets.all(_pad),
                                    hintText: _hint(),
                                    hintStyle: _code.copyWith(
                                      color: colors.outline,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_completion case final ReportCompletionResult r)
                _popup(r, box, gutter, row, letter, colors),
            ],
          );
        },
      ),
    );
  }

  String _hint() => switch (_slot.property) {
    'script' => 'var total = 0;\nfunction level(n) { return n > 1000; }',
    'beforePrint' when _slot.elementId != null =>
      "if (this.value < 0) { this.color = '#C00000'; }",
    'beforePrint' => 'band.visible = System.RowNumber <= 10;',
    _ => 'total += item.total;',
  };

  Widget _popup(
    ReportCompletionResult r,
    BoxConstraints box,
    double gutter,
    double row,
    double letter,
    ColorScheme colors,
  ) {
    const double width = 380;
    const double item = 26;
    final double height = math.min(item * r.items.length, item * 8) + 2;
    final String before = _text.text.substring(
      0,
      r.start.clamp(0, _text.text.length),
    );
    final int line = '\n'.allMatches(before).length;
    final int column = before.length - before.lastIndexOf('\n') - 1;
    final double top =
        _pad + line * row - (_vertical.hasClients ? _vertical.offset : 0);
    final double left =
        gutter +
        _pad +
        column * letter -
        (_horizontal.hasClients ? _horizontal.offset : 0);
    final bool above = top + row + height > box.maxHeight && top > height;
    final int first = (_choice - 7).clamp(0, math.max(0, r.items.length - 1));
    return Positioned(
      left: left.clamp(0, math.max(0, box.maxWidth - width)).toDouble(),
      top: above ? top - height : top + row,
      width: math.min(width, box.maxWidth),
      height: height,
      child: Material(
        elevation: 4,
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Column(
          children: <Widget>[
            for (final (int i, ReportCompletionItem it)
                in r.items.indexed.skip(first).take(8))
              InkWell(
                onTap: () => _accept(it),
                child: Container(
                  height: item,
                  color: i == _choice ? colors.secondaryContainer : null,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        flex: 3,
                        fit: FlexFit.tight,
                        child: Text(
                          it.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _code.copyWith(fontSize: 12.5, height: 1.2),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        flex: 2,
                        child: Text(
                          _t(it.detail),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: colors.outline),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- results

  Widget _results(ColorScheme colors) {
    final List<_Finding> found = <_Finding>[
      for (final ReportScriptProblem p in _mistakes)
        (
          slot: _slots.where((ReportScriptSlot s) => _isOf(p, s)).firstOrNull,
          line: p.line,
          message: p.message,
          isError: true,
        ),
    ];
    for (final _Finding f in _run ?? const <_Finding>[]) {
      // The check found the same mistake.
      if (!found.any(
        (_Finding g) => g.slot == f.slot && g.line == f.line && f.line > 0,
      )) {
        found.add(f);
      }
    }
    if (found.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              _run == null ? Icons.info_outline : Icons.check_circle,
              size: 18,
              color: _run == null ? colors.outline : Colors.green,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _t(
                  _run == null
                      ? 'No mistakes in what is written. "Check and run" also '
                            'runs the scripts with the preview data.'
                      : 'The scripts ran with the preview data without '
                            'problems.',
                ),
              ),
            ),
          ],
        ),
      );
    }
    return ListView(
      children: <Widget>[
        for (final _Finding f in found)
          ListTile(
            dense: true,
            minTileHeight: 28,
            leading: Icon(
              f.isError ? Icons.error : Icons.message_outlined,
              size: 16,
              color: f.isError ? colors.error : colors.primary,
            ),
            title: Text(widget.strings.message(f.message)),
            subtitle: f.slot == null
                ? null
                : Text(
                    '${_title(f.slot!)}  ·  '
                    '${widget.strings.message('Line ${f.line}')}',
                  ),
            onTap: f.slot == null ? null : () => _open(f.slot!, line: f.line),
          ),
      ],
    );
  }

  // -------------------------------------------------------------- reference

  static const List<(String, String, String)> _statements =
      <(String, String, String)>[
        ('var x = 0;', 'Declare a variable', 'var x = 0;'),
        (
          'if … else',
          'Condition',
          'if (this.value < 0) {\n  \n} else {\n  \n}',
        ),
        (
          'for (x in list)',
          'Repeat for each row',
          'for (x in Data.items) {\n  \n}',
        ),
        (
          'for (start; condition; step)',
          'Repeat with a counter',
          'for (var i = 0; i < 10; i++) {\n  \n}',
        ),
        ('while', 'Repeat while it is true', 'while (x < 10) {\n  x++;\n}'),
        (
          'function',
          'Function of the report script',
          'function name(value) {\n  return value;\n}',
        ),
        ('base()', 'Run the script of the base report', 'base();'),
        ('LOG(value)', 'Add a message to the warnings', 'LOG();'),
        ('// …', 'Comment', '// '),
      ];

  Widget _reference(ColorScheme colors) {
    final Object? self = _slot.objectIn(_draft);
    final ReportBand? band = _slot.bandIn(_draft);
    final String find = _search.trim().toLowerCase();
    Widget section(
      String title,
      List<(String label, String detail, String insert, int back)> items, {
      bool open = false,
    }) {
      final List<(String, String, String, int)> shown =
          <(String, String, String, int)>[
            for (final (String, String, String, int) i in items)
              if (find.isEmpty ||
                  i.$1.toLowerCase().contains(find) ||
                  _t(i.$2).toLowerCase().contains(find))
                i,
          ];
      if (shown.isEmpty) {
        return const SizedBox.shrink();
      }
      return ExpansionTile(
        key: ValueKey<String>('$title ${find.isEmpty}'),
        dense: true,
        initiallyExpanded: open || find.isNotEmpty,
        shape: const Border(),
        title: Text(title),
        children: <Widget>[
          for (final (String label, String detail, String insert, int back)
              in shown)
            ListTile(
              dense: true,
              minTileHeight: 30,
              title: Text(
                label,
                style: _code.copyWith(fontSize: 12.5, height: 1.3),
              ),
              subtitle: detail.isEmpty ? null : Text(_t(detail)),
              onTap: () => _insert(insert, back: back),
            ),
        ],
      );
    }

    List<(String, String, String, int)> properties(String name, Object? o) =>
        <(String, String, String, int)>[
          for (final String p in ReportScriptRuntime.propertiesOf(o))
            ('$name.$p', '', '$name.$p', 0),
        ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              hintText: _t('Search'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (String v) => setState(() => _search = v),
          ),
        ),
        Expanded(
          child: ListView(
            children: <Widget>[
              section(_t('Statements'), <(String, String, String, int)>[
                for (final (String label, String detail, String insert)
                    in _statements)
                  if ((label != 'function' || _slot.band == null) &&
                      (label != 'base()' || _draft.base != null))
                    (label, detail, insert, label.startsWith('LOG') ? 2 : 0),
              ], open: _slot.band == null),
              if (self != null)
                section(_t('Properties'), properties('this', self), open: true),
              if (band != null && !identical(band, self))
                section(_t('Band'), properties('band', band)),
              section(_t('Functions'), <(String, String, String, int)>[
                for (final ReportFunctionInfo f in ReportCompleter.functions)
                  (
                    '${f.name}(${f.signature})',
                    f.description,
                    '${f.name}()',
                    f.signature.isEmpty ? 0 : 1,
                  ),
              ]),
              section('System', <(String, String, String, int)>[
                for (final (String name, String detail)
                    in ReportCompleter.systemFields)
                  ('System.$name', detail, 'System.$name', 0),
              ]),
              section('Group', <(String, String, String, int)>[
                for (final (String name, String detail)
                    in ReportCompleter.groupFields)
                  ('Group.$name', detail, 'Group.$name', 0),
              ]),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _t('Ctrl+Space shows what can be written at the cursor.'),
                  style: TextStyle(fontSize: 11.5, color: colors.outline),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- coloring

class _ScriptColors {
  const _ScriptColors({
    required this.keyword,
    required this.string,
    required this.number,
    required this.comment,
    required this.function,
    required this.root,
  });

  factory _ScriptColors.of(Brightness b) => b == Brightness.dark
      ? const _ScriptColors(
          keyword: Color(0xFF569CD6),
          string: Color(0xFFCE9178),
          number: Color(0xFFB5CEA8),
          comment: Color(0xFF6A9955),
          function: Color(0xFFDCDCAA),
          root: Color(0xFF4EC9B0),
        )
      : const _ScriptColors(
          keyword: Color(0xFF0000FF),
          string: Color(0xFFA31515),
          number: Color(0xFF098658),
          comment: Color(0xFF008000),
          function: Color(0xFF795E26),
          root: Color(0xFF267F99),
        );

  final Color keyword;
  final Color string;
  final Color number;
  final Color comment;
  final Color function;
  final Color root;
}

/// Text of a script, in colors.
class _ScriptText extends TextEditingController {
  _ScriptText(String text) : super(text: text);

  _ScriptColors colors = _ScriptColors.of(Brightness.light);

  static final RegExp _token = RegExp(
    r'''(//[^\n]*|/\*[\s\S]*?(?:\*/|$))'''
    r'''|("(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?)'''
    r'''|\b(\d+(?:\.\d+)?)\b'''
    r'''|\b(var|let|if|else|for|foreach|in|while|break|continue|return|function|true|false|null|and|or|not|base(?=\s*\())\b'''
    r'''|\b(this|band|item|row|record|data|system|variables|vars|group)\b(?=\s*[.\[])'''
    r'''|([A-Za-z_]\w*)(?=\s*\()''',
    caseSensitive: false,
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => TextSpan(style: style, children: spans(text, colors));

  /// [text] in [colors].
  static List<TextSpan> spans(String text, _ScriptColors colors) {
    final List<TextSpan> out = <TextSpan>[];
    var at = 0;
    for (final RegExpMatch m in _token.allMatches(text)) {
      if (m.start > at) {
        out.add(TextSpan(text: text.substring(at, m.start)));
      }
      out.add(
        TextSpan(
          text: m[0],
          style: TextStyle(
            color: m[1] != null
                ? colors.comment
                : m[2] != null
                ? colors.string
                : m[3] != null
                ? colors.number
                : m[4] != null
                ? colors.keyword
                : m[5] != null
                ? colors.root
                : colors.function,
          ),
        ),
      );
      at = m.end;
    }
    if (at < text.length) {
      out.add(TextSpan(text: text.substring(at)));
    }
    return out;
  }
}
