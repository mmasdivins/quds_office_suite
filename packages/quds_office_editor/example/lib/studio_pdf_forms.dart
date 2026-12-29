import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart'
    show OfficeFind, PdfFormField;

typedef _Translate = String Function(String, String, String);

Future<Map<String, String>?> showStudioPdfForms(
  BuildContext context, {
  required List<PdfFormField> fields,
  required bool canEdit,
  required String Function(String, String, String) t,
}) => showDialog<Map<String, String>>(
  context: context,
  builder: (_) => _PdfFormsDialog(fields: fields, canEdit: canEdit, t: t),
);

class _PdfFormsDialog extends StatefulWidget {
  const _PdfFormsDialog({
    required this.fields,
    required this.canEdit,
    required this.t,
  });

  final List<PdfFormField> fields;
  final bool canEdit;
  final _Translate t;

  @override
  State<_PdfFormsDialog> createState() => _PdfFormsDialogState();
}

class _PdfFormsDialogState extends State<_PdfFormsDialog> {
  final _changes = <String, String>{};
  final _invalid = <String>{};
  final _inputVersions = <PdfFormField, int>{};
  final _search = TextEditingController();
  late final _nameCounts = <String, int>{
    for (final field in widget.fields) field.name: 0,
  };
  var _query = '';

  @override
  void initState() {
    super.initState();
    for (final field in widget.fields) {
      _nameCounts.update(field.name, (count) => count + 1);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _canEdit(PdfFormField field) =>
      widget.canEdit &&
      field.canEdit &&
      field.name.isNotEmpty &&
      _nameCounts[field.name] == 1;

  String _value(PdfFormField field) =>
      _canEdit(field) ? _changes[field.name] ?? field.value : field.value;

  void _edit(PdfFormField field, String value, {bool replaceInput = false}) {
    setState(() => _stage(field, value, replaceInput: replaceInput));
  }

  void _stage(PdfFormField field, String value, {required bool replaceInput}) {
    if (replaceInput) {
      _inputVersions.update(field, (version) => version + 1, ifAbsent: () => 1);
    }
    if (value == field.value) {
      _changes.remove(field.name);
      _invalid.remove(field.name);
    } else {
      _changes[field.name] = value;
      if (field.acceptsValue(value)) {
        _invalid.remove(field.name);
      } else {
        _invalid.add(field.name);
      }
    }
  }

  String? _pendingReset(PdfFormField field) {
    final reset = _canEdit(field) ? field.resetValue : null;
    return reset == _value(field) ? null : reset;
  }

  void _resetForm() {
    setState(() {
      for (final field in widget.fields) {
        if (_pendingReset(field) case final String reset) {
          _stage(field, reset, replaceInput: true);
        }
      }
    });
  }

  bool get _canApply => _changes.isNotEmpty && _invalid.isEmpty;

  void _apply() {
    if (_canApply) {
      Navigator.pop(context, Map<String, String>.of(_changes));
    }
  }

  bool _matches(PdfFormField field) =>
      _query.isEmpty ||
      OfficeFind.contains(field.name, _query) ||
      OfficeFind.contains(field.label, _query);

  Widget _fieldRow(PdfFormField field) {
    final reset = _canEdit(field) ? field.resetValue : null;
    final t = widget.t;
    return Row(
      key: ObjectKey(field),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _fieldEditor(field)),
        if (reset != null)
          IconButton(
            tooltip: t('Reset field', 'Feld zurücksetzen', 'إعادة ضبط الحقل'),
            icon: const Icon(Icons.restart_alt),
            onPressed: reset == _value(field)
                ? null
                : () => _edit(field, reset, replaceInput: true),
          ),
      ],
    );
  }

  String _pageLabel(PdfFormField field) {
    final pages =
        (field.widgets.map((widget) => widget.pageIndex + 1).toSet()
              ..add(field.pageIndex + 1))
            .toList()
          ..sort();
    final numbers = pages.take(5).join(', ');
    final range = pages.length > 5 ? '$numbers…' : numbers;
    return pages.length == 1
        ? widget.t('Page $range', 'Seite $range', 'الصفحة $range')
        : widget.t('Pages $range', 'Seiten $range', 'الصفحات $range');
  }

  Widget _fieldEditor(PdfFormField field) {
    final t = widget.t;
    final value = _value(field);
    final name = field.label.trim().isNotEmpty ? field.label : field.name;
    final label = field.isRequired ? '$name *' : name;
    final pages = _pageLabel(field);
    final decoration = InputDecoration(
      labelText: label,
      helperText: pages,
      errorText: _invalid.contains(field.name)
          ? t('Invalid value.', 'Ungültiger Wert.', 'قيمة غير صالحة.')
          : null,
      border: const OutlineInputBorder(),
      isDense: true,
    );
    final key = ValueKey(_inputVersions[field] ?? 0);
    if (!_canEdit(field)) {
      final displayed = field.isPassword && value.isNotEmpty ? '••••••' : value;
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(displayed.isEmpty ? pages : '$pages · $displayed'),
        trailing: Tooltip(
          message: t('Read only', 'Schreibgeschützt', 'للقراءة فقط'),
          child: const Icon(Icons.lock_outline, size: 18),
        ),
      );
    }
    if (field.type == 'Btn') {
      final states = field.buttonValues;
      if (!field.isRadio && states.length == 1) {
        final on = states.single;
        return CheckboxListTile(
          key: key,
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle: Text(pages),
          value: value == on,
          onChanged: (checked) => _edit(field, checked == true ? on : 'Off'),
        );
      }
      return _choices(
        field,
        {
          if (field.acceptsValue('Off') || value == 'Off')
            'Off': t('None', 'Keine Auswahl', 'بلا اختيار'),
          for (final state in states)
            if (state != 'Off') state: state,
        },
        decoration,
        key,
        value,
      );
    }
    if (field.type == 'Ch' && !field.allowsCustomChoice) {
      return _choices(
        field,
        {
          '': t('None', 'Keine Auswahl', 'بلا اختيار'),
          for (final (index, option) in field.options.indexed)
            if (index < field.optionValues.length)
              field.optionValues[index]: option,
        },
        decoration,
        key,
        value,
      );
    }
    final isMultiline = field.multiline && !field.isPassword;
    return TextFormField(
      key: key,
      initialValue: value,
      obscureText: field.isPassword,
      autocorrect: !field.isPassword,
      enableSuggestions: !field.isPassword,
      maxLines: isMultiline ? 3 : 1,
      textInputAction: isMultiline
          ? TextInputAction.newline
          : TextInputAction.done,
      onFieldSubmitted: isMultiline ? null : (_) => _apply(),
      decoration: field.allowsCustomChoice && field.options.isNotEmpty
          ? decoration.copyWith(
              suffixIcon: PopupMenuButton<String>(
                tooltip: t('Choices', 'Auswahl', 'الخيارات'),
                onSelected: (choice) =>
                    _edit(field, choice, replaceInput: true),
                itemBuilder: (_) => [
                  for (final (index, option) in field.options.indexed)
                    if (index < field.optionValues.length)
                      PopupMenuItem(
                        value: field.optionValues[index],
                        child: Text(option),
                      ),
                ],
              ),
            )
          : decoration,
      onChanged: (value) => _edit(field, value),
    );
  }

  Widget _choices(
    PdfFormField field,
    Map<String, String> choices,
    InputDecoration decoration,
    Key key,
    String value,
  ) => DropdownButtonFormField<String>(
    key: key,
    initialValue: choices.containsKey(value) ? value : null,
    isExpanded: true,
    decoration: decoration,
    items: [
      for (final entry in choices.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(entry.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (next) {
      if (next != null) _edit(field, next);
    },
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final fields = widget.fields.where(_matches).toList(growable: false);
    final filteredError =
        _invalid.isNotEmpty &&
        !fields.any((field) => _invalid.contains(field.name));
    return AlertDialog(
      title: Text(t('Form fields', 'Formularfelder', 'حقول النموذج')),
      content: SizedBox(
        width: 520,
        height: 440,
        child: Column(
          children: [
            if (widget.fields.length > 5)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: t(
                      'Find fields',
                      'Felder suchen',
                      'البحث عن الحقول',
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (value) => setState(() => _query = value.trim()),
                ),
              ),
            if (filteredError)
              TextButton(
                onPressed: () {
                  _search.clear();
                  setState(() => _query = '');
                },
                child: Text(
                  t(
                    'Show fields with errors',
                    'Felder mit Fehlern anzeigen',
                    'اعرض الحقول التي تحتوي على أخطاء',
                  ),
                ),
              ),
            Expanded(
              child: fields.isEmpty
                  ? Center(
                      child: Text(
                        t(
                          'No matching fields.',
                          'Keine passenden Felder.',
                          'لا توجد حقول مطابقة.',
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.only(top: 6),
                      itemCount: fields.length,
                      itemBuilder: (_, index) => _fieldRow(fields[index]),
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.canEdit)
          TextButton(
            onPressed:
                widget.fields.any((field) => _pendingReset(field) != null)
                ? _resetForm
                : null,
            child: Text(
              t('Reset form', 'Formular zurücksetzen', 'إعادة ضبط النموذج'),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            widget.canEdit
                ? t('Cancel', 'Abbrechen', 'إلغاء')
                : t('Close', 'Schließen', 'إغلاق'),
          ),
        ),
        if (widget.canEdit)
          FilledButton(
            autofocus: true,
            onPressed: _canApply ? _apply : null,
            child: Text(t('Apply', 'Übernehmen', 'تطبيق')),
          ),
      ],
    );
  }
}
