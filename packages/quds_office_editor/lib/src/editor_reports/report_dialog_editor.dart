import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:quds_office_engine/quds_reports.dart';

import '../embed/office_theme.dart';
import 'report_designer_controller.dart';
import 'report_designer_strings.dart';
import 'report_parameters_dialog.dart';
import 'report_script_editor.dart';

/// Opens the window that designs the dialog of the report: what it asks before
/// it prints, with the dialog itself in the middle. Nothing in the report
/// changes until it is saved, which is one undo step.
Future<void> showReportDialogEditor(
  BuildContext context,
  ReportDesignerController controller, {
  OfficeTheme theme = OfficeTheme.light,
  ReportDesignerStrings strings = ReportDesignerStrings.english,
  ReportParametersTexts texts = const ReportParametersTexts(),
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (BuildContext context) => reportWindowTheme(
    theme,
    strings,
    ReportDialogEditor(controller: controller, strings: strings, texts: texts),
  ),
);

/// Content of [showReportDialogEditor].
class ReportDialogEditor extends StatefulWidget {
  /// ReportDialogEditor API.
  const ReportDialogEditor({
    super.key,
    required this.controller,
    this.strings = ReportDesignerStrings.english,
    this.texts = const ReportParametersTexts(),
  });

  /// controller API.
  final ReportDesignerController controller;

  /// strings API.
  final ReportDesignerStrings strings;

  /// Texts that the dialog has when it prints.
  final ReportParametersTexts texts;

  @override
  State<ReportDialogEditor> createState() => _ReportDialogEditorState();
}

enum _Kind {
  yesNo('Yes / no', Icons.check_box_outlined, ReportVariableType.boolean),
  text('Text', Icons.short_text, ReportVariableType.text),
  number('Number', Icons.pin_outlined, ReportVariableType.number),
  date('Date', Icons.event, ReportVariableType.date),
  one(
    'Choose one',
    Icons.arrow_drop_down_circle_outlined,
    ReportVariableType.text,
  ),
  several('Choose several', Icons.checklist, ReportVariableType.list);

  const _Kind(this.title, this.icon, this.type);

  final String title;
  final IconData icon;
  final ReportVariableType type;
}

class _Entry {
  _Entry(this.v, {this.oldName, required this.kind})
    : fromData = v.optionsFrom.isNotEmpty && v.options.isEmpty;

  final ReportVariable v;

  /// Name that the report knows it by; null for a new one, whose name follows
  /// its label.
  final String? oldName;
  _Kind kind;
  bool fromData;
}

class _ReportDialogEditorState extends State<ReportDialogEditor> {
  late final List<_Entry> _all = <_Entry>[
    for (final ReportVariable v in _c.template.variables)
      _Entry(v.copy(), oldName: v.name, kind: _kindOf(v)),
  ];
  late String _title = _c.template.dialogTitle;
  late final Map<String, Object?> _data = _c.mockData;
  late final List<String> _sources = ReportParameters.sources(_data);
  late _Entry? _selected = _asked.firstOrNull;
  String? _problem;

  ReportDesignerController get _c => widget.controller;

  Iterable<_Entry> get _asked => _all.where((_Entry e) => e.v.prompt);

  Iterable<_Entry> get _silent => _all.where(
    (_Entry e) => !e.v.prompt && e.v.type != ReportVariableType.expression,
  );

  String _t(String english) => widget.strings.t(english);

  static _Kind _kindOf(ReportVariable v) => switch (v.type) {
    ReportVariableType.boolean => _Kind.yesNo,
    ReportVariableType.date => _Kind.date,
    ReportVariableType.list => _Kind.several,
    _ when v.options.isNotEmpty || v.optionsFrom.isNotEmpty => _Kind.one,
    ReportVariableType.number => _Kind.number,
    _ => _Kind.text,
  };

  void _change(VoidCallback edit) => setState(() {
    edit();
    _problem = null;
  });

  // ------------------------------------------------------------ operations

  void _add(_Kind kind) => _change(() {
    final _Entry e = _Entry(
      ReportVariable(
        name: _freeName(_t(kind.title)),
        type: kind.type,
        value: _firstValue(kind),
        description: _t(kind.title),
        prompt: true,
        options: kind == _Kind.one || kind == _Kind.several ? 'A;B;C' : '',
      ),
      kind: kind,
    );
    _all.add(e);
    _selected = e;
  });

  static String _firstValue(_Kind kind) => switch (kind) {
    _Kind.yesNo => 'false',
    _Kind.number => '0',
    _Kind.date => 'today',
    _ => '',
  };

  /// A name for scripts and expressions out of a label: `Show prices` is
  /// `showPrices`.
  String _freeName(String label, {_Entry? self}) {
    const String from = 'àáâäãçèéêëìíîïñòóôöõùúûüý';
    const String to = 'aaaaaceeeeiiiinooooouuuuy';
    final String plain = label.toLowerCase().split('').map((String c) {
      final int at = from.indexOf(c);
      return at < 0 ? c : to[at];
    }).join();
    final List<String> words = RegExp(
      '[a-z0-9]+',
    ).allMatches(plain).map((Match m) => m[0]!).take(5).toList();
    final String base = words.isEmpty || !RegExp('^[a-z]').hasMatch(words.first)
        ? 'option${words.join()}'
        : words.first +
              words
                  .skip(1)
                  .map((String w) => w[0].toUpperCase() + w.substring(1))
                  .join();
    bool taken(String name) => _all.any((_Entry o) {
      final String a = o.v.name.toLowerCase();
      final String b = name.toLowerCase();
      return !identical(o, self) &&
          (a == b || a.startsWith('$b.') || b.startsWith('$a.'));
    });
    var name = base;
    for (int n = 2; taken(name); n++) {
      name = '$base$n';
    }
    return name;
  }

  void _rename(_Entry e, String name) {
    for (final _Entry o in _all) {
      if (o.v.optionsBy == e.v.name) {
        o.v.optionsBy = name;
      }
    }
    e.v.name = name;
  }

  void _setKind(_Entry e, _Kind kind) => _change(() {
    e
      ..kind = kind
      ..v.type = kind.type;
    if (kind != _Kind.one && kind != _Kind.several) {
      e.v
        ..options = ''
        ..optionsFrom = ''
        ..optionsBy = '';
    } else if (e.v.options.isEmpty && e.v.optionsFrom.isEmpty) {
      e.v.options = 'A;B;C';
    }
    e.v.value = _firstValue(kind);
  });

  void _move(int from, int to) => _change(() {
    final List<_Entry> asked = _asked.toList();
    final _Entry moved = asked.removeAt(from);
    asked.insert(to > from ? to - 1 : to, moved);
    // The variables that are not asked keep their place.
    final Iterator<_Entry> next = asked.iterator;
    for (int i = 0; i < _all.length; i++) {
      if (_all[i].v.prompt) {
        next.moveNext();
        _all[i] = next.current;
      }
    }
  });

  void _ask(_Entry e, bool on) => _change(() {
    e.v.prompt = on;
    if (!on) {
      e.v.required = false;
    }
    _selected = on ? e : _asked.firstOrNull;
  });

  bool _isUsed(_Entry e) =>
      e.oldName != null &&
      RegExp(
        '\\b(?:Variables|Vars|Var)\\.${RegExp.escape(e.oldName!)}(?![A-Za-z0-9_])',
        caseSensitive: false,
      ).hasMatch(_c.toXml());

  void _delete(_Entry e) {
    if (_isUsed(e)) {
      setState(
        () => _problem = _t(
          'The report uses it, so it cannot be deleted. It can stop being asked.',
        ),
      );
      return;
    }
    _change(() {
      _all.remove(e);
      for (final _Entry o in _all) {
        if (o.v.optionsBy == e.v.name) {
          o.v.optionsBy = '';
        }
      }
      _selected = _asked.firstOrNull;
    });
  }

  /// Table of a question that takes its answers from the data.
  static String _tableOf(ReportVariable v) {
    final int dot = v.optionsFrom.lastIndexOf('.');
    return dot < 0 ? '' : v.optionsFrom.substring(0, dot);
  }

  void _save() {
    for (final _Entry e in _all) {
      final String? wrong = e.v.error;
      if (wrong != null && e.v.type != ReportVariableType.expression) {
        setState(() {
          _selected = e;
          _problem = '${e.v.description}: ${widget.strings.message(wrong)}';
        });
        return;
      }
    }
    _c.setDialog(
      title: _title.trim(),
      variables: <ReportVariable>[for (final _Entry e in _all) e.v],
      renamed: <String, String>{
        for (final _Entry e in _all)
          if (e.oldName != null && e.oldName != e.v.name) e.oldName!: e.v.name,
      },
    );
    Navigator.of(context).pop();
  }

  void _try() => unawaited(
    showReportParametersDialog(
      context,
      variables: <ReportVariable>[for (final _Entry e in _asked) e.v],
      data: _data,
      title: _title.trim(),
      texts: widget.texts,
    ),
  );

  // ----------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: math.min(1180, screen.width - 40),
        height: math.min(760, screen.height - 40),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                _t('Dialog before printing'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                _t(
                  'What the report asks before it prints. Each answer is a variable that texts, conditions and scripts can use.',
                ),
                style: TextStyle(color: colors.outline),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(width: 270, child: _list(colors)),
                    const SizedBox(width: 12),
                    Expanded(child: _preview(colors)),
                    const SizedBox(width: 12),
                    SizedBox(width: 290, child: _properties(colors)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _problem ?? '',
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(_t('Cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _save, child: Text(_t('Save'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(_t(text), style: Theme.of(context).textTheme.labelLarge),
  );

  Widget _list(ColorScheme colors) {
    final List<_Entry> asked = _asked.toList();
    final List<_Entry> silent = _silent.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _heading('Add a question'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final _Kind k in _Kind.values)
              ActionChip(
                key: ValueKey<String>('add ${k.name}'),
                avatar: Icon(k.icon, size: 16),
                label: Text(_t(k.title)),
                onPressed: () => _add(k),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _heading('Questions'),
        Expanded(
          child: Material(
            type: MaterialType.transparency,
            child: CustomScrollView(
              slivers: <Widget>[
                SliverReorderableList(
                  itemCount: asked.length,
                  onReorder: _move,
                  itemBuilder: (BuildContext context, int i) =>
                      ReorderableDragStartListener(
                        key: ObjectKey(asked[i]),
                        index: i,
                        child: _tile(asked[i], colors),
                      ),
                ),
                if (silent.isNotEmpty) ...<Widget>[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          _heading('Not asked'),
                          Text(
                            _t('They keep their value. Tick one to ask for it.'),
                            style: TextStyle(
                              color: colors.outline,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: silent.length,
                    itemBuilder: (BuildContext context, int i) =>
                        _tile(silent[i], colors),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tile(_Entry e, ColorScheme colors) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    selected: identical(e, _selected),
    selectedTileColor: colors.secondaryContainer,
    leading: Checkbox(
      key: ValueKey<String>('asked ${e.v.name}'),
      value: e.v.prompt,
      onChanged: (bool? on) => _ask(e, on!),
    ),
    title: Text(
      e.v.description.isEmpty ? e.v.name : e.v.description,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: Text(
      _t(e.kind.title),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: e.v.prompt ? const Icon(Icons.drag_indicator, size: 18) : null,
    onTap: () => setState(() => _selected = e),
  );

  Widget _preview(ColorScheme colors) {
    final List<ReportVariable> asked = <ReportVariable>[
      for (final _Entry e in _asked) e.v,
    ];
    return Container(
      color: colors.surfaceContainerHighest,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: TextFormField(
                  key: const ValueKey<String>('dialog title'),
                  initialValue: _title,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: colors.surface,
                    border: const OutlineInputBorder(),
                    labelText: _t('Title of the dialog'),
                    hintText: widget.texts.title,
                  ),
                  onChanged: (String v) => _change(() => _title = v),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: asked.isEmpty ? null : _try,
                icon: const Icon(Icons.play_arrow),
                label: Text(_t('Try it')),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: asked.isEmpty
                ? Center(
                    child: Text(
                      _t(
                        'The report asks nothing, so it prints without a dialog. Add a question on the left.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  )
                : SingleChildScrollView(
                    child: Center(
                      child: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(28),
                        color: colors.surfaceContainerHigh,
                        child: Container(
                          width: ReportParametersForm.width + 48,
                          padding: const EdgeInsets.all(24),
                          child: _dialog(asked, colors),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _dialog(List<ReportVariable> asked, ColorScheme colors) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      Text(
        _title.trim().isEmpty ? widget.texts.title : _title,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 20),
      ReportParametersForm(
        variables: asked,
        data: _data,
        answers: <String, Object?>{
          for (final ReportVariable v in asked)
            v.name: ReportParametersForm.initial(v),
        },
        texts: widget.texts,
        decorate: (ReportVariable v, Widget child) {
          final bool on = identical(v, _selected?.v);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(
              () => _selected = _all.firstWhere(
                (_Entry e) => identical(e.v, v),
              ),
            ),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
                foregroundDecoration: BoxDecoration(
                  border: Border.all(
                    color: on ? colors.primary : Colors.transparent,
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                padding: const EdgeInsets.all(5),
                child: IgnorePointer(
                  child: ExcludeFocus(
                    // A text field keeps its first value.
                    child: KeyedSubtree(
                      key: ValueKey<String>('${v.type} ${v.value}'),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 10),
      IgnorePointer(
        child: ExcludeFocus(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              TextButton(onPressed: () {}, child: Text(widget.texts.cancel)),
              const SizedBox(width: 8),
              FilledButton(onPressed: () {}, child: Text(widget.texts.accept)),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _input(
    _Entry e,
    String id,
    String label,
    String value,
    ValueChanged<String> set, {
    String? help,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      key: ValueKey<String>('$id ${identityHashCode(e)} ${e.kind}'),
      initialValue: value,
      minLines: lines,
      maxLines: lines,
      decoration: InputDecoration(
        isDense: true,
        border: const OutlineInputBorder(),
        labelText: _t(label),
        helperText: help == null ? null : _t(help),
        helperMaxLines: 3,
      ),
      onChanged: (String v) => _change(() => set(v)),
    ),
  );

  Widget _choice<T>(
    String id,
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> set,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: DropdownButtonFormField<T>(
      key: ValueKey<String>(
        '$id ${identityHashCode(_selected)} $value ${options.length}',
      ),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        isDense: true,
        border: const OutlineInputBorder(),
        labelText: _t(label),
      ),
      items: <DropdownMenuItem<T>>[
        for (final MapEntry<T, String> o in options.entries)
          DropdownMenuItem<T>(
            value: o.key,
            child: Text(o.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (T? v) => _change(() => set(v as T)),
    ),
  );

  Widget _tick(String id, String label, bool value, ValueChanged<bool> set) =>
      CheckboxListTile(
        key: ValueKey<String>(id),
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(_t(label)),
        value: value,
        onChanged: (bool? on) => _change(() => set(on!)),
      );

  Widget _properties(ColorScheme colors) {
    final _Entry? e = _selected;
    if (e == null) {
      return const SizedBox.shrink();
    }
    final ReportVariable v = e.v;
    final bool chooses = e.kind == _Kind.one || e.kind == _Kind.several;
    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _input(e, 'label', 'Question', v.description, (String text) {
              v.description = text.trim();
              if (e.oldName == null && text.trim().isNotEmpty) {
                _rename(e, _freeName(text, self: e));
              }
            }),
            _choice<_Kind>('kind', 'Kind', e.kind, <_Kind, String>{
              for (final _Kind k in _Kind.values) k: _t(k.title),
            }, (_Kind k) => _setKind(e, k)),
            if (chooses) ..._options(e),
            if (e.kind == _Kind.yesNo)
              _tick(
                'ticked',
                'Ticked at first',
                ReportParametersForm.initial(v) == true,
                (bool on) => v.value = '$on',
              )
            else
              _input(
                e,
                'value',
                'First value',
                v.value,
                (String text) => v.value = text.trim(),
                help: switch (e.kind) {
                  _Kind.date => 'today, a date as 2026-12-31, or nothing',
                  _Kind.several => 'Separate the values with ;',
                  _ => null,
                },
              ),
            if (e.kind != _Kind.yesNo)
              _tick(
                'required',
                'It cannot be empty',
                v.required,
                (bool on) => v.required = on,
              ),
            _tick(
              'half',
              'Half of the width',
              v.half,
              (bool on) => v.half = on,
            ),
            const SizedBox(height: 8),
            _input(
              e,
              'section',
              'Title above it',
              v.section,
              (String text) => v.section = text.trim(),
            ),
            _heading('How to use the answer'),
            SelectableText(
              e.kind == _Kind.yesNo ? 'Variables.${v.name}' : v.placeholder,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: <String>['Courier New', 'monospace'],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _t(
                e.kind == _Kind.yesNo
                    ? 'Write it in "Visible when" of a text or a band, or in a script.'
                    : 'Write it in a text. In a condition or a script, without the braces.',
              ),
              style: TextStyle(color: colors.outline, fontSize: 12),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () => _delete(e),
              icon: const Icon(Icons.delete_outline),
              label: Text(_t('Delete question')),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _options(_Entry e) {
    final ReportVariable v = e.v;
    final List<_Entry> parents = <_Entry>[
      for (final _Entry o in _asked)
        if (!identical(o, e) &&
            o.v.optionsFrom.isNotEmpty &&
            _tableOf(o.v) == _tableOf(v) &&
            o.v.optionsBy != v.name)
          o,
    ];
    return <Widget>[
      if (_sources.isNotEmpty || e.fromData)
        _choice<bool>(
          'source',
          'Answers to choose from',
          e.fromData,
          <bool, String>{
            false: _t('I write them'),
            true: _t('From the data of the report'),
          },
          (bool fromData) {
            e.fromData = fromData;
            v
              ..options = fromData ? '' : 'A;B;C'
              ..optionsFrom = fromData ? _sources.firstOrNull ?? '' : ''
              ..optionsBy = '';
          },
        ),
      if (e.fromData) ...<Widget>[
        _choice<String>('from', 'Field', v.optionsFrom, <String, String>{
          if (!_sources.contains(v.optionsFrom)) v.optionsFrom: v.optionsFrom,
          for (final String s in _sources) s: s,
        }, (String s) {
          v
            ..optionsFrom = s
            ..optionsBy = '';
        }),
        if (parents.isNotEmpty)
          _choice<String>(
            'by',
            'Only those of',
            parents.any((_Entry o) => o.v.name == v.optionsBy)
                ? v.optionsBy
                : '',
            <String, String>{
              '': _t('(all)'),
              for (final _Entry o in parents) o.v.name: o.v.description,
            },
            (String by) => v.optionsBy = by,
          ),
      ] else
        _input(
          e,
          'options',
          'Answers, one per line',
          v.optionItems
              .map((o) => o.value == o.label ? o.value : '${o.value}=${o.label}')
              .join('\n'),
          (String text) => v.options = text
              .split('\n')
              .map((String s) => s.replaceAll(';', ',').trim())
              .where((String s) => s.isNotEmpty)
              .join(';'),
          help: 'With value=text, the report gets the value and the user sees the text.',
          lines: 5,
        ),
    ];
  }
}
