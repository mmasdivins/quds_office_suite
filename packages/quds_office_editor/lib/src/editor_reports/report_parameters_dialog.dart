import 'package:flutter/material.dart';
import 'package:quds_office_engine/quds_reports.dart';

/// Texts of the dialog that asks for the values of a report, in the language
/// of the application.
class ReportParametersTexts {
  /// ReportParametersTexts API.
  const ReportParametersTexts({
    this.title = 'Options of the report',
    this.accept = 'Continue',
    this.cancel = 'Cancel',
    this.required = 'It cannot be empty',
    this.notANumber = 'It has to be a number',
    this.all = '(all)',
    this.separator = 'Separate the values with ;',
  });

  /// Title when the report has none ([ReportTemplate.dialogTitle]).
  final String title;

  /// accept API.
  final String accept;

  /// cancel API.
  final String cancel;

  /// required API.
  final String required;

  /// notANumber API.
  final String notANumber;

  /// Choice that leaves a list of values empty.
  final String all;

  /// Under a list without values to choose from.
  final String separator;
}

/// Asks for [variables] and gives the answers by name, or null when the user
/// cancels. [data] has the lists that the questions choose from
/// ([ReportVariable.optionsFrom]); [answers] are those of the last time.
Future<Map<String, Object?>?> showReportParametersDialog(
  BuildContext context, {
  required List<ReportVariable> variables,
  Map<String, Object?> data = const <String, Object?>{},
  Map<String, Object?> answers = const <String, Object?>{},
  String title = '',
  ReportParametersTexts texts = const ReportParametersTexts(),
}) => showDialog<Map<String, Object?>>(
  context: context,
  builder: (BuildContext context) => _ReportParametersDialog(
    variables: variables,
    data: data,
    answers: answers,
    title: title,
    texts: texts,
  ),
);

class _ReportParametersDialog extends StatefulWidget {
  const _ReportParametersDialog({
    required this.variables,
    required this.data,
    required this.answers,
    required this.title,
    required this.texts,
  });

  final List<ReportVariable> variables;
  final Map<String, Object?> data;
  final Map<String, Object?> answers;
  final String title;
  final ReportParametersTexts texts;

  @override
  State<_ReportParametersDialog> createState() =>
      _ReportParametersDialogState();
}

class _ReportParametersDialogState extends State<_ReportParametersDialog> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  late final Map<String, Object?> _answers = <String, Object?>{
    for (final ReportVariable v in widget.variables)
      v.name: widget.answers[v.name] ?? ReportParametersForm.initial(v),
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title.isEmpty ? widget.texts.title : widget.title),
    content: SizedBox(
      width: ReportParametersForm.width,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Padding(
            // The label of a field goes over its border.
            padding: const EdgeInsets.only(top: 6),
            child: ReportParametersForm(
              variables: widget.variables,
              data: widget.data,
              answers: _answers,
              texts: widget.texts,
              onChanged: (String name, Object? value) =>
                  setState(() => _answers[name] = value),
            ),
          ),
        ),
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(widget.texts.cancel),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.of(context).pop(_answers);
          }
        },
        child: Text(widget.texts.accept),
      ),
    ],
  );
}

/// The questions of a report. The dialog and the window that designs it show
/// this same widget. It needs a [Form] around it to check the answers.
class ReportParametersForm extends StatelessWidget {
  /// ReportParametersForm API.
  const ReportParametersForm({
    super.key,
    required this.variables,
    required this.answers,
    this.data = const <String, Object?>{},
    this.texts = const ReportParametersTexts(),
    this.onChanged,
    this.decorate,
  });

  /// Width of the questions in the dialog.
  static const double width = 480;

  /// variables API.
  final List<ReportVariable> variables;

  /// Answer of each question by name, that [onChanged] updates.
  final Map<String, Object?> answers;

  /// data API.
  final Map<String, Object?> data;

  /// texts API.
  final ReportParametersTexts texts;

  /// onChanged API.
  final void Function(String name, Object? value)? onChanged;

  /// Goes around each question, for the window that designs the dialog.
  final Widget Function(ReportVariable variable, Widget child)? decorate;

  /// Answer that [v] proposes.
  static Object? initial(ReportVariable v) => switch (v.type) {
    ReportVariableType.boolean => switch (v.literal()) {
      ReportBool(:final bool value) => value,
      _ => false,
    },
    ReportVariableType.number => switch (v.literal()) {
      ReportNumber(:final num value) => value,
      _ => 0,
    },
    ReportVariableType.date => switch (v.literal()) {
      ReportDate(:final DateTime value) => value,
      _ => null,
    },
    ReportVariableType.list => v.listItems,
    ReportVariableType.text || ReportVariableType.expression => v.value,
  };

  @override
  Widget build(BuildContext context) {
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < variables.length; i++) {
      final ReportVariable v = variables[i];
      if (v.section.isNotEmpty) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6, bottom: 12),
            child: Text(
              v.section,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        );
      }
      final bool pair =
          v.half &&
          i + 1 < variables.length &&
          variables[i + 1].half &&
          variables[i + 1].section.isEmpty;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: v.half
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: _question(context, v)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: pair
                          ? _question(context, variables[i + 1])
                          : const SizedBox.shrink(),
                    ),
                  ],
                )
              : _question(context, v),
        ),
      );
      if (pair) {
        i++;
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _question(BuildContext context, ReportVariable v) {
    final Widget field = KeyedSubtree(
      key: ValueKey<String>('ask ${v.name}'),
      child: _field(context, v),
    );
    return decorate?.call(v, field) ?? field;
  }

  void _answer(ReportVariable v, Object? value) {
    onChanged?.call(v.name, value);
    // What was chosen may not be there for the new answer.
    for (final ReportVariable o in variables) {
      if (o.optionsBy == v.name && o.name != v.name) {
        onChanged?.call(
          o.name,
          o.type == ReportVariableType.list ? <String>[] : '',
        );
      }
    }
  }

  InputDecoration _decoration(ReportVariable v, {Widget? icon, String? help}) =>
      InputDecoration(
        labelText: _label(v),
        helperText: help,
        suffixIcon: icon,
        isDense: true,
        border: const OutlineInputBorder(),
      );

  static String _label(ReportVariable v) =>
      '${v.description.isEmpty ? v.name : v.description}'
      '${v.required ? ' *' : ''}';

  Widget _field(BuildContext context, ReportVariable v) {
    final Object? answer = answers[v.name];
    if (v.type == ReportVariableType.boolean) {
      return CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          _label(v),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        value: answer == true,
        onChanged: (bool? on) => _answer(v, on ?? false),
      );
    }
    final List<({String value, String label})> options =
        ReportParameters.optionsOf(
          v,
          variables: variables,
          data: data,
          answers: answers,
        );
    if (options.isNotEmpty) {
      return v.type == ReportVariableType.list
          ? _several(context, v, options)
          : _one(v, options);
    }
    if (v.type == ReportVariableType.date) {
      return _date(context, v, answer as DateTime?);
    }
    final bool number = v.type == ReportVariableType.number;
    final bool list = v.type == ReportVariableType.list;
    return TextFormField(
      initialValue: switch (answer) {
        null => '',
        final List<Object?> many => many.join('; '),
        final Object one => '$one',
      },
      keyboardType: number ? TextInputType.number : null,
      decoration: _decoration(v, help: list ? texts.separator : null),
      onChanged: (String text) => _answer(
        v,
        number
            ? _number(text) ?? 0
            : list
            ? <String>[
                for (final String s in text.split(';'))
                  if (s.trim().isNotEmpty) s.trim(),
              ]
            : text,
      ),
      validator: (String? text) => _missing(v, text ?? '')
          ? texts.required
          : number && text!.trim().isNotEmpty && _number(text) == null
          ? texts.notANumber
          : null,
    );
  }

  static num? _number(String text) =>
      num.tryParse(text.trim().replaceAll(',', '.'));

  static bool _missing(ReportVariable v, String text) =>
      v.required && text.trim().isEmpty;

  Widget _one(
    ReportVariable v,
    List<({String value, String label})> options,
  ) {
    final String now = '${answers[v.name] ?? ''}';
    final bool known = options.any((o) => o.value == now);
    return DropdownButtonFormField<String>(
      // The answer can change from outside, and the field keeps its first one.
      key: ValueKey<String>(
        '${v.name} $now ${options.map((o) => o.value).join(';')}',
      ),
      initialValue: known ? now : (v.required ? null : ''),
      isExpanded: true,
      decoration: _decoration(v),
      items: <DropdownMenuItem<String>>[
        if (!v.required && !options.any((o) => o.value.isEmpty))
          DropdownMenuItem<String>(value: '', child: Text(texts.all)),
        for (final ({String value, String label}) o in options)
          DropdownMenuItem<String>(
            value: o.value,
            child: Text(o.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (String? value) => _answer(
        v,
        v.type == ReportVariableType.number
            ? _number(value ?? '') ?? 0
            : value ?? '',
      ),
      validator: (String? value) =>
          _missing(v, value ?? '') ? texts.required : null,
    );
  }

  Widget _several(
    BuildContext context,
    ReportVariable v,
    List<({String value, String label})> options,
  ) {
    final List<String> chosen = <String>[
      for (final Object? x in answers[v.name] as List<Object?>? ?? const [])
        '$x',
    ];
    return FormField<List<String>>(
      validator: (_) => v.required && chosen.isEmpty ? texts.required : null,
      builder: (FormFieldState<List<String>> state) => InputDecorator(
        decoration: _decoration(v).copyWith(errorText: state.errorText),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 130),
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final ({String value, String label}) o in options)
                  FilterChip(
                    label: Text(o.label),
                    selected: chosen.contains(o.value),
                    onSelected: (bool on) => _answer(v, <String>[
                      for (final String c in chosen)
                        if (c != o.value) c,
                      if (on) o.value,
                    ]),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _date(BuildContext context, ReportVariable v, DateTime? now) {
    return FormField<DateTime>(
      validator: (_) => v.required && now == null ? texts.required : null,
      builder: (FormFieldState<DateTime> state) => InkWell(
        onTap: () async {
          final DateTime? day = await showDatePicker(
            context: context,
            initialDate: now ?? DateTime.now(),
            firstDate: DateTime(1990),
            lastDate: DateTime(2100),
          );
          if (day != null) {
            _answer(v, day);
          }
        },
        child: InputDecorator(
          isEmpty: now == null,
          decoration: _decoration(
            v,
            icon: now == null || v.required
                ? const Icon(Icons.event)
                : IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => _answer(v, null),
                  ),
          ).copyWith(errorText: state.errorText),
          child: Text(
            now == null
                ? ''
                : MaterialLocalizations.of(context).formatCompactDate(now),
          ),
        ),
      ),
    );
  }
}
