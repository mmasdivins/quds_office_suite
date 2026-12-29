import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_keyboard_dialog.dart';
import 'studio_strings.dart';

typedef _T = String Function(String en, String de, String ar);

/// The frame of the small dialogs for sheets: a title, fields below each other,
/// and the buttons to give up or go on.
class _SheetDialog extends StatelessWidget {
  const _SheetDialog({
    required this.t,
    required this.title,
    required this.children,
    required this.action,
    required this.onAction,
    this.remove,
    this.busy = false,
    this.width = 400,
  });

  final _T t;
  final String title;
  final List<Widget> children;
  final String action;
  final VoidCallback? onAction;
  final Widget? remove;
  final bool busy;
  final double width;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(title),
    content: SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const SizedBox.shrink(),
          ...children,
          if (busy) const LinearProgressIndicator(),
        ],
      ),
    ),
    actions: [
      ?remove,
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: Text(t('Cancel', 'Abbrechen', 'إلغاء')),
      ),
      FilledButton(
        key: const ValueKey('sheet-dialog-apply'),
        onPressed: busy ? null : onAction,
        child: Text(action),
      ),
    ],
  );
}

InputDecoration _field(String label, {String? error, String? helper}) =>
    InputDecoration(
      counterText: '',
      labelText: label,
      errorText: error,
      errorMaxLines: 4,
      helperText: helper,
      helperMaxLines: 4,
      border: const OutlineInputBorder(),
      isDense: true,
    );

Widget _choice<V extends Object>({
  required String id,
  required String label,
  required V value,
  required Map<V, String> values,
  required ValueChanged<V> onChanged,
}) => DropdownButtonFormField<V>(
  key: ValueKey(id),
  initialValue: value,
  isExpanded: true,
  decoration: _field(label),
  items: [
    for (final MapEntry(:key, value: text) in values.entries)
      DropdownMenuItem(
        value: key,
        child: Text(text, overflow: TextOverflow.ellipsis),
      ),
  ],
  onChanged: (next) {
    if (next != null) onChanged(next);
  },
);

/// Edits which values the selected cells take.
Future<void> showStudioSheetValidation(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
}) => showStudioKeyboardDialog<void>(
  context: context,
  builder: (_) => _ValidationDialog(controller: controller, language: language),
);

class _ValidationDialog extends StatefulWidget {
  const _ValidationDialog({required this.controller, required this.language});

  final SheetEditorController controller;
  final StudioLanguage language;

  @override
  State<_ValidationDialog> createState() => _ValidationDialogState();
}

class _ValidationDialogState extends State<_ValidationDialog> {
  late final _T t = StudioStrings(widget.language).choose;
  late final _old = widget.controller.validationAt(
    widget.controller.activeCell,
  );
  late var _kind = _old?.kind ?? SmlValidationKind.list;
  late var _operator = _old?.operator ?? SmlValidationOperator.between;
  late var _blank = _old?.allowBlank ?? true;
  late var _style = _old == null || !_old.onlyWarns
      ? 'stop'
      : _old.errorStyle == 'information'
      ? 'information'
      : 'warning';
  late final _items = TextEditingController(text: _oldItems());
  late final _first = TextEditingController(text: _oldLimit(_old?.formula1));
  late final _second = TextEditingController(text: _oldLimit(_old?.formula2));
  late final _error = TextEditingController(text: _old?.error);
  late final _prompt = TextEditingController(text: _old?.prompt);
  String? _itemsError;
  String? _firstError;
  String? _secondError;

  bool get _twoLimits =>
      _operator == SmlValidationOperator.between ||
      _operator == SmlValidationOperator.notBetween;

  @override
  void dispose() {
    for (final text in [_items, _first, _second, _error, _prompt]) {
      text.dispose();
    }
    super.dispose();
  }

  String _oldItems() {
    final old = _old;
    if (old == null || old.kind != SmlValidationKind.list) return '';
    if (!old.hasListFormula) return old.listItems.join('\n');
    final source = old.formula1.trim();
    return source.startsWith('=') ? source : '=$source';
  }

  String _oldLimit(String? formula) {
    final old = _old;
    if (old == null || formula == null || old.kind == SmlValidationKind.list) {
      return '';
    }
    if (old.kind == SmlValidationKind.custom) {
      return formula.isEmpty || formula.startsWith('=') ? formula : '=$formula';
    }
    return widget.controller.validationLimitText(old.kind, formula);
  }

  /// The formula of the list, or null after saying what is wrong with it.
  String? _list() {
    final text = _items.text.trim();
    if (text.startsWith('=') && !text.contains('\n')) {
      final formula = widget.controller.readValidationLimit(_kind, text);
      if (formula != null && formula.isNotEmpty) return '=$formula';
      _itemsError = _noFormula;
      return null;
    }
    final items = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (items.isEmpty) {
      _itemsError = t(
        'Write at least one value.',
        'Geben Sie mindestens einen Wert ein.',
        'اكتب قيمة واحدة على الأقل.',
      );
      return null;
    }
    if (items.length > 1 &&
        items.any((item) => item.contains(RegExp('[,،]')))) {
      _itemsError = t(
        'The values cannot contain commas. Write them into cells, and refer to '
            'these here.',
        'Die Werte dürfen keine Kommas enthalten. Schreiben Sie sie in Zellen, '
            'und verweisen Sie hier auf diese.',
        'لا يمكن أن تحتوي القيم على فواصل. اكتبها في خلايا وأشر إليها هنا.',
      );
      return null;
    }
    final joined = items.join(',');
    // Excel calls a file with more damaged.
    if (joined.length > 255) {
      _itemsError = t(
        'The list is longer than 255 characters. Write the values into cells, '
            'and refer to these here.',
        'Die Liste ist länger als 255 Zeichen. Schreiben Sie die Werte in '
            'Zellen, und verweisen Sie hier auf diese.',
        'القائمة أطول من 255 حرفًا. اكتب القيم في خلايا وأشر إليها هنا.',
      );
      return null;
    }
    return joined;
  }

  String get _noFormula => t(
    'This formula cannot be read.',
    'Diese Formel ist nicht lesbar.',
    'لا يمكن قراءة هذه الصيغة.',
  );

  String get _noLimit => switch (_kind) {
    SmlValidationKind.date => t(
      'Write a date or a formula that begins with =.',
      'Geben Sie ein Datum oder eine Formel ein, die mit = beginnt.',
      'اكتب تاريخًا أو صيغة تبدأ بـ =.',
    ),
    SmlValidationKind.time => t(
      'Write a time or a formula that begins with =.',
      'Geben Sie eine Uhrzeit oder eine Formel ein, die mit = beginnt.',
      'اكتب وقتًا أو صيغة تبدأ بـ =.',
    ),
    SmlValidationKind.decimal => t(
      'Write a number or a formula that begins with =.',
      'Geben Sie eine Zahl oder eine Formel ein, die mit = beginnt.',
      'اكتب رقمًا أو صيغة تبدأ بـ =.',
    ),
    _ => t(
      'Write a whole number or a formula that begins with =.',
      'Geben Sie eine ganze Zahl oder eine Formel ein, die mit = beginnt.',
      'اكتب عددًا صحيحًا أو صيغة تبدأ بـ =.',
    ),
  };

  void _apply() {
    final controller = widget.controller;
    var first = '';
    var second = '';
    setState(() {
      _itemsError = _firstError = _secondError = null;
      switch (_kind) {
        case SmlValidationKind.any:
          break;
        case SmlValidationKind.list:
          first = _list() ?? '';
        case SmlValidationKind.custom:
          final text = _first.text.trim();
          first =
              controller.readValidationLimit(
                _kind,
                text.startsWith('=') ? text : '=$text',
              ) ??
              '';
          if (first.isEmpty) _firstError = _noFormula;
        default:
          first = controller.readValidationLimit(_kind, _first.text) ?? '';
          if (first.isEmpty) _firstError = _noLimit;
          if (_twoLimits) {
            second = controller.readValidationLimit(_kind, _second.text) ?? '';
            if (second.isEmpty) _secondError = _noLimit;
            final (low, high) = (
              double.tryParse(first),
              double.tryParse(second),
            );
            if (low != null && high != null && low > high) {
              _secondError = t(
                'This is less than the lower limit.',
                'Das ist weniger als die untere Grenze.',
                'هذا أقل من الحد الأدنى.',
              );
            }
          }
      }
    });
    if (_itemsError != null || _firstError != null || _secondError != null) {
      return;
    }
    final old = _old;
    final prompt = _prompt.text.trim();
    // Everything goes, and there is nothing to say: that is no rule.
    final rule = _kind == SmlValidationKind.any && prompt.isEmpty
        ? null
        : SmlDataValidation(
            range: controller.selection.range,
            kind: _kind,
            formula1: first,
            formula2: second,
            operator: _operator,
            allowBlank: _blank,
            promptTitle: prompt.isEmpty ? '' : old?.promptTitle ?? '',
            prompt: prompt,
            errorTitle: old?.errorTitle ?? '',
            error: _error.text.trim(),
            errorStyle: _style,
            // Without these, Excel neither shows the messages nor refuses.
            showInputMessage: true,
            showErrorMessage: true,
          );
    controller.setValidation(rule);
    Navigator.pop(context);
  }

  Widget _limit(
    String id,
    TextEditingController text,
    String label,
    String? error,
  ) => TextField(
    key: ValueKey(id),
    controller: text,
    onSubmitted: (_) => _apply(),
    decoration: _field(label, error: error),
  );

  @override
  Widget build(BuildContext context) {
    final compares = switch (_kind) {
      SmlValidationKind.any ||
      SmlValidationKind.list ||
      SmlValidationKind.custom => false,
      _ => true,
    };
    final range = widget.controller.selection.range;
    return _SheetDialog(
      t: t,
      title: t(
        'Allowed values: ${widget.controller.nameBoxText}',
        'Zulässige Werte: ${widget.controller.nameBoxText}',
        'القيم المسموح بها: ${widget.controller.nameBoxText}',
      ),
      action: t('Apply', 'Übernehmen', 'تطبيق'),
      onAction: _apply,
      remove: _old == null
          ? null
          : TextButton(
              key: const ValueKey('sheet-validation-remove'),
              onPressed: () {
                widget.controller.setValidation(null);
                Navigator.pop(context);
              },
              child: Text(t('Remove rule', 'Regel entfernen', 'إزالة القاعدة')),
            ),
      children: [
        _choice(
          id: 'sheet-validation-kind',
          label: t('Allow', 'Zulassen', 'السماح بـ'),
          value: _kind,
          values: {
            SmlValidationKind.any: t('Any value', 'Jeden Wert', 'أي قيمة'),
            SmlValidationKind.list: t(
              'Values from a list',
              'Werte aus einer Liste',
              'قيم من قائمة',
            ),
            SmlValidationKind.whole: t(
              'Whole numbers',
              'Ganze Zahlen',
              'أعداد صحيحة',
            ),
            SmlValidationKind.decimal: t('Numbers', 'Zahlen', 'أرقام'),
            SmlValidationKind.date: t('Dates', 'Datumswerte', 'تواريخ'),
            SmlValidationKind.time: t('Times', 'Uhrzeiten', 'أوقات'),
            SmlValidationKind.textLength: t(
              'Texts of a certain length',
              'Texte bestimmter Länge',
              'نصوص بطول معين',
            ),
            SmlValidationKind.custom: t(
              'What a formula accepts',
              'Was eine Formel zulässt',
              'ما تقبله صيغة',
            ),
          },
          onChanged: (kind) => setState(() {
            _kind = kind;
            _itemsError = _firstError = _secondError = null;
          }),
        ),
        if (_kind == SmlValidationKind.list)
          TextField(
            key: const ValueKey('sheet-validation-items'),
            controller: _items,
            autofocus: true,
            minLines: 3,
            maxLines: 8,
            decoration: _field(
              t('One value per line', 'Ein Wert je Zeile', 'قيمة في كل سطر'),
              error: _itemsError,
              helper: t(
                r'Or cells with the values, such as =$H$1:$H$9 or =Lists!A1:A9',
                r'Oder Zellen mit den Werten, etwa =$H$1:$H$9 oder =Listen!A1:A9',
                'أو خلايا تحتوي القيم مثل \u2066=\$H\$1:\$H\$9\u2069',
              ),
            ),
          ),
        if (_kind == SmlValidationKind.custom)
          _limit(
            'sheet-validation-first',
            _first,
            t(
              'Formula for ${range.start.a1}, such as =${range.start.a1}>0',
              'Formel für ${range.start.a1}, etwa =${range.start.a1}>0',
              'صيغة الخلية ${range.start.a1}',
            ),
            _firstError,
          ),
        if (compares) ...[
          _choice(
            id: 'sheet-validation-operator',
            label: _kind == SmlValidationKind.textLength
                ? t('Characters', 'Zeichen', 'عدد الأحرف')
                : t('Condition', 'Bedingung', 'الشرط'),
            value: _operator,
            values: {
              SmlValidationOperator.between: t('between', 'zwischen', 'بين'),
              SmlValidationOperator.notBetween: t(
                'not between',
                'nicht zwischen',
                'ليس بين',
              ),
              SmlValidationOperator.equal: t('equal to', 'gleich', 'يساوي'),
              SmlValidationOperator.notEqual: t(
                'not equal to',
                'ungleich',
                'لا يساوي',
              ),
              SmlValidationOperator.greaterThan: t(
                'greater than',
                'größer als',
                'أكبر من',
              ),
              SmlValidationOperator.lessThan: t(
                'less than',
                'kleiner als',
                'أصغر من',
              ),
              SmlValidationOperator.greaterThanOrEqual: t(
                'at least',
                'mindestens',
                'على الأقل',
              ),
              SmlValidationOperator.lessThanOrEqual: t(
                'at most',
                'höchstens',
                'على الأكثر',
              ),
            },
            onChanged: (value) => setState(() => _operator = value),
          ),
          _limit(
            'sheet-validation-first',
            _first,
            _twoLimits ? t('From', 'Von', 'من') : t('Value', 'Wert', 'القيمة'),
            _firstError,
          ),
          if (_twoLimits)
            _limit(
              'sheet-validation-second',
              _second,
              t('To', 'Bis', 'إلى'),
              _secondError,
            ),
        ],
        if (_kind != SmlValidationKind.any) ...[
          CheckboxListTile(
            key: const ValueKey('sheet-validation-blank'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              t(
                'The cell may be empty',
                'Die Zelle darf leer sein',
                'يمكن أن تكون الخلية فارغة',
              ),
            ),
            value: _blank,
            onChanged: (value) => setState(() => _blank = value!),
          ),
          _choice(
            id: 'sheet-validation-style',
            label: t('Other values', 'Andere Werte', 'القيم الأخرى'),
            value: _style,
            values: {
              'stop': t('Refuse', 'Ablehnen', 'رفض'),
              'warning': t(
                'Accept with a warning',
                'Mit Warnung annehmen',
                'قبول مع تحذير',
              ),
              if (_style == 'information')
                'information': t(
                  'Accept with a note',
                  'Mit Hinweis annehmen',
                  'قبول مع ملاحظة',
                ),
            },
            onChanged: (value) => setState(() => _style = value),
          ),
          TextField(
            key: const ValueKey('sheet-validation-error'),
            controller: _error,
            maxLength: 225,
            decoration: _field(
              t(
                'Message for these (optional)',
                'Meldung dabei (optional)',
                'رسالة للقيم الأخرى (اختياري)',
              ),
            ),
          ),
        ],
        TextField(
          key: const ValueKey('sheet-validation-prompt'),
          controller: _prompt,
          maxLength: 255,
          decoration: _field(
            t(
              'Note on the cell (optional)',
              'Hinweis zur Zelle (optional)',
              'ملاحظة عند تحديد الخلية (اختياري)',
            ),
          ),
        ),
      ],
    );
  }
}

SmlSheetProtection _hashPassword(String password) =>
    SmlSheetProtection.withPassword(password);

bool? _checkPassword((SmlSheetProtection, String) job) =>
    job.$1.isPassword(job.$2);

/// Protects the sheet, with a password if the user wants one, or takes the
/// protection off, after asking for the password that it has.
Future<void> showStudioSheetProtection(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
}) async {
  final protection = controller.sheet.protection;
  if (protection != null && protection.enabled && !protection.needsPassword) {
    controller.removeSheetProtection();
    return;
  }
  await showStudioKeyboardDialog<void>(
    context: context,
    builder: (_) =>
        _ProtectionDialog(controller: controller, language: language),
  );
}

class _ProtectionDialog extends StatefulWidget {
  const _ProtectionDialog({required this.controller, required this.language});

  final SheetEditorController controller;
  final StudioLanguage language;

  @override
  State<_ProtectionDialog> createState() => _ProtectionDialogState();
}

class _ProtectionDialogState extends State<_ProtectionDialog> {
  late final _T t = StudioStrings(widget.language).choose;
  late final _sheet = widget.controller.sheet;
  late final _removing = _sheet.protection?.enabled ?? false;
  final _password = TextEditingController();
  final _again = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;
  String? _againError;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final password = _password.text;
    if (!_removing && password != _again.text) {
      setState(
        () => _againError = t(
          'The passwords are not the same.',
          'Die Passwörter stimmen nicht überein.',
          'كلمتا المرور غير متطابقتين.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = _againError = null;
    });
    // Hashing is slow on purpose, so it runs beside the user interface.
    final SmlSheetProtection? made;
    final bool? right;
    if (_removing) {
      made = null;
      right = await compute(_checkPassword, (_sheet.protection!, password));
    } else {
      made = await compute(_hashPassword, password);
      right = true;
    }
    if (!mounted) return;
    final controller = widget.controller;
    if (right == true && identical(controller.sheet, _sheet)) {
      made == null
          ? controller.removeSheetProtection()
          : controller.setSheetProtection(made);
      Navigator.pop(context);
      return;
    }
    setState(() {
      _busy = false;
      _error = right == null
          ? t(
              'This kind of password cannot be checked here.',
              'Diese Art von Passwort lässt sich hier nicht prüfen.',
              'لا يمكن التحقق من هذا النوع من كلمات المرور هنا.',
            )
          : t(
              'Incorrect password.',
              'Das Passwort ist falsch.',
              'كلمة المرور غير صحيحة.',
            );
    });
    _focus.requestFocus();
  }

  Widget _input(
    String id,
    TextEditingController text,
    String label, {
    FocusNode? focus,
    String? error,
  }) => studioSubmitOnEnter(
    controller: text,
    submit: _submit,
    child: TextField(
      key: ValueKey(id),
      controller: text,
      focusNode: focus,
      autofocus: focus != null,
      readOnly: _busy,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.visiblePassword,
      onSubmitted: (_) => _submit(),
      decoration: _field(label, error: error),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: _SheetDialog(
      t: t,
      busy: _busy,
      title: _removing
          ? t('Unprotect sheet', 'Blattschutz aufheben', 'إلغاء حماية الورقة')
          : t('Protect sheet', 'Blatt schützen', 'حماية الورقة'),
      action: _removing
          ? t('Unprotect', 'Aufheben', 'إلغاء الحماية')
          : t('Protect', 'Schützen', 'حماية'),
      onAction: _submit,
      children: [
        if (!_removing)
          Text(
            t(
              'Locked cells cannot be changed then. This prevents mistakes, but '
                  'keeps nothing secret: anyone can still read the file.',
              'Gesperrte Zellen lassen sich dann nicht ändern. Das verhindert '
                  'Versehen, hält aber nichts geheim: Lesen kann die Datei '
                  'weiterhin jeder.',
              'لن يمكن تغيير الخلايا المقفلة. هذا يمنع الأخطاء لكنه لا يخفي '
                  'شيئًا: يظل بإمكان أي شخص قراءة الملف.',
            ),
          ),
        _input(
          'sheet-password',
          _password,
          _removing
              ? t('Password', 'Passwort', 'كلمة المرور')
              : t(
                  'Password (optional)',
                  'Passwort (optional)',
                  'كلمة المرور (اختياري)',
                ),
          focus: _focus,
          error: _error,
        ),
        if (!_removing)
          _input(
            'sheet-password-again',
            _again,
            t('Repeat password', 'Passwort wiederholen', 'تكرار كلمة المرور'),
            error: _againError,
          ),
      ],
    ),
  );
}

/// Searches the value of a cell with which a formula gets the wanted result.
Future<void> showStudioGoalSeek(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
}) => showStudioKeyboardDialog<void>(
  context: context,
  builder: (_) => _GoalSeekDialog(controller: controller, language: language),
);

class _GoalSeekDialog extends StatefulWidget {
  const _GoalSeekDialog({required this.controller, required this.language});

  final SheetEditorController controller;
  final StudioLanguage language;

  @override
  State<_GoalSeekDialog> createState() => _GoalSeekDialogState();
}

class _GoalSeekDialogState extends State<_GoalSeekDialog> {
  late final _T t = StudioStrings(widget.language).choose;
  late final _target = TextEditingController(text: _formulaCell()?.a1);
  final _goal = TextEditingController();
  late final _changing = TextEditingController(text: _valueCell()?.a1);
  String? _targetError;
  String? _goalError;
  String? _changingError;

  /// The formula among the selected cells, and the value beside it.
  SmlCellRef? _formulaCell() => _selected((cell) => _hasFormula(cell));

  SmlCellRef? _valueCell() => _selected((cell) => !_hasFormula(cell));

  static bool _hasFormula(SmlCell? cell) => cell?.formula?.isNotEmpty ?? false;

  SmlCellRef? _selected(bool Function(SmlCell? cell) test) {
    final controller = widget.controller;
    if (test(controller.sheet.cellOrNull(controller.activeCell))) {
      return controller.activeCell;
    }
    for (final cell in controller.sheet.allCells) {
      if (controller.selection.contains(cell.ref) && test(cell)) {
        return cell.ref;
      }
    }
    return null;
  }

  @override
  void dispose() {
    _target.dispose();
    _goal.dispose();
    _changing.dispose();
    super.dispose();
  }

  SmlCellRef? _cell(String text) {
    final match = RegExp(
      r'^\$?([A-Za-z]{1,3})\$?([0-9]{1,7})$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    final ref = SmlCellRef.parse(
      '${match.group(1)!.toUpperCase()}${match.group(2)}',
    );
    return ref.row >= 0 &&
            ref.row < SmlWorksheet.excelRowCount &&
            ref.col < SmlWorksheet.excelColumnCount
        ? ref
        : null;
  }

  void _seek() {
    final controller = widget.controller;
    final target = _cell(_target.text);
    final changing = _cell(_changing.text);
    final goal = double.tryParse(
      controller.readValidationLimit(SmlValidationKind.decimal, _goal.text) ??
          '',
    );
    final noCell = t(
      'Write a cell, such as B4.',
      'Geben Sie eine Zelle an, etwa B4.',
      'اكتب خلية مثل B4.',
    );
    setState(() {
      _targetError = target == null
          ? noCell
          : _hasFormula(controller.sheet.cellOrNull(target))
          ? null
          : t(
              'This cell has no formula.',
              'Diese Zelle enthält keine Formel.',
              'لا تحتوي هذه الخلية على صيغة.',
            );
      _goalError = goal == null
          ? t('Write a number.', 'Geben Sie eine Zahl ein.', 'اكتب رقمًا.')
          : null;
      _changingError = changing == null
          ? noCell
          : _hasFormula(controller.sheet.cellOrNull(changing))
          ? t(
              'This cell has a formula, which would be lost.',
              'Diese Zelle enthält eine Formel, die verloren ginge.',
              'تحتوي هذه الخلية على صيغة ستُفقد.',
            )
          : null;
    });
    if (_targetError != null || _goalError != null || _changingError != null) {
      return;
    }
    controller.lastValidationError = null;
    if (controller.goalSeek(
      target: target!,
      changing: changing!,
      goal: goal!,
    )) {
      Navigator.pop(context);
      return;
    }
    final reason = controller.lastValidationError;
    setState(
      () => _goalError = reason != null
          ? studioSheetProblem(widget.language, reason)
          : t(
              'No value of ${changing.a1} was found that gives this result. '
                  'Nothing has changed.',
              'Es wurde kein Wert für ${changing.a1} gefunden, der dieses '
                  'Ergebnis liefert. Nichts wurde geändert.',
              'لم يُعثر على قيمة للخلية ${changing.a1} تعطي هذه النتيجة. '
                  'لم يتغير شيء.',
            ),
    );
  }

  Widget _input(
    String id,
    TextEditingController text,
    String label,
    String? error, {
    bool autofocus = false,
  }) => TextField(
    key: ValueKey(id),
    controller: text,
    autofocus: autofocus,
    onSubmitted: (_) => _seek(),
    decoration: _field(label, error: error),
  );

  @override
  Widget build(BuildContext context) => _SheetDialog(
    t: t,
    title: t('Goal seek', 'Zielwertsuche', 'البحث عن هدف'),
    action: t('Search', 'Suchen', 'بحث'),
    onAction: _seek,
    children: [
      _input(
        'sheet-goal-target',
        _target,
        t('Cell with the formula', 'Zelle mit der Formel', 'خلية الصيغة'),
        _targetError,
      ),
      _input(
        'sheet-goal-value',
        _goal,
        t('Wanted result', 'Gewünschtes Ergebnis', 'النتيجة المطلوبة'),
        _goalError,
        autofocus: true,
      ),
      _input(
        'sheet-goal-changing',
        _changing,
        t('Cell to change', 'Zu ändernde Zelle', 'الخلية المراد تغييرها'),
        _changingError,
      ),
    ],
  );
}

/// Shows how a text file is divided into cells before it is written into the
/// sheet, from the active cell on.
Future<void> showStudioCsvImport(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
  required Uint8List bytes,
  required String name,
}) => showStudioKeyboardDialog<void>(
  context: context,
  builder: (_) => _CsvDialog(
    controller: controller,
    language: language,
    bytes: bytes,
    name: name,
  ),
);

class _CsvDialog extends StatefulWidget {
  const _CsvDialog({
    required this.controller,
    required this.language,
    required this.bytes,
    required this.name,
  });

  final SheetEditorController controller;
  final StudioLanguage language;
  final Uint8List bytes;
  final String name;

  @override
  State<_CsvDialog> createState() => _CsvDialogState();
}

class _CsvDialogState extends State<_CsvDialog> {
  late final _T t = StudioStrings(widget.language).choose;
  late final _marked = OfficeTextEncoding.marked(widget.bytes);
  late var _encoding = OfficeTextEncoding.isUtf8(widget.bytes)
      ? OfficeTextEncoding.utf8
      : widget.language == StudioLanguage.ar
      ? OfficeTextEncoding.arabic
      : OfficeTextEncoding.western;

  /// Empty as long as the file decides.
  String _delimiter = '';
  bool _typed = true;
  List<List<String>> _rows = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _read();
  }

  void _read() {
    _error = null;
    try {
      _rows = ReportCsv.parse(
        _marked ?? _encoding.decode(widget.bytes),
        delimiter: _delimiter.isEmpty ? null : _delimiter,
        keepEmptyRows: true,
      );
      if (_rows.every((row) => row.every((cell) => cell.isEmpty))) {
        _rows = const [];
        _error = t('The file is empty.', 'Die Datei ist leer.', 'الملف فارغ.');
      }
    } on Exception {
      _rows = const [];
      _error = t(
        'A quotation mark in the file is not closed.',
        'Ein Anführungszeichen in der Datei wird nicht geschlossen.',
        'توجد علامة اقتباس غير مغلقة في الملف.',
      );
    }
  }

  void _import() {
    final controller = widget.controller..lastValidationError = null;
    if (controller.importRows(_rows, typed: _typed)) {
      Navigator.pop(context);
      return;
    }
    setState(
      () => _error = studioSheetProblem(
        widget.language,
        controller.lastValidationError ??
            SheetEditorController.protectedMessage,
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final columns = _rows
        .take(8)
        .fold(0, (most, row) => row.length > most ? row.length : most)
        .clamp(1, 12);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        key: const ValueKey('sheet-csv-preview'),
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(color: Theme.of(context).dividerColor),
        children: [
          for (final row in _rows.take(8))
            TableRow(
              children: [
                for (var i = 0; i < columns; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        i < row.length ? row[i] : '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _SheetDialog(
    t: t,
    width: 520,
    title: t('Import a table', 'Tabelle einfügen', 'استيراد جدول'),
    action: t('Insert', 'Einfügen', 'إدراج'),
    onAction: _rows.isEmpty ? null : _import,
    children: [
      Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      if (_marked == null)
        _choice(
          id: 'sheet-csv-encoding',
          label: t('Characters', 'Zeichensatz', 'ترميز الأحرف'),
          value: _encoding,
          values: {
            OfficeTextEncoding.utf8: 'Unicode (UTF-8)',
            OfficeTextEncoding.western: t(
              'Western European',
              'Westeuropäisch',
              'أوروبي غربي',
            ),
            OfficeTextEncoding.greek: t('Greek', 'Griechisch', 'يوناني'),
            OfficeTextEncoding.hebrew: t('Hebrew', 'Hebräisch', 'عبري'),
            OfficeTextEncoding.arabic: t(
              'Arabic and Persian',
              'Arabisch und Persisch',
              'عربي وفارسي',
            ),
          },
          onChanged: (value) => setState(() {
            _encoding = value;
            _read();
          }),
        ),
      _choice(
        id: 'sheet-csv-delimiter',
        label: t('Columns are divided by', 'Spalten getrennt durch', 'الفاصل'),
        value: _delimiter,
        values: {
          '': t('Find out', 'Automatisch erkennen', 'تحديد تلقائي'),
          ',': t('Comma', 'Komma', 'فاصلة'),
          ';': t('Semicolon', 'Semikolon', 'فاصلة منقوطة'),
          '\t': t('Tab', 'Tabulator', 'علامة جدولة'),
          '|': '|',
        },
        onChanged: (value) => setState(() {
          _delimiter = value;
          _read();
        }),
      ),
      CheckboxListTile(
        key: const ValueKey('sheet-csv-typed'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          t(
            'Read numbers and dates',
            'Zahlen und Datumswerte erkennen',
            'التعرف على الأرقام والتواريخ',
          ),
        ),
        value: _typed,
        onChanged: (value) => setState(() => _typed = value!),
      ),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        )
      else
        _preview(context),
      if (_rows.isNotEmpty)
        Text(
          t(
            '${_rows.length} rows from ${widget.controller.activeCell.a1} on. '
                'What these cells contain now is replaced.',
            '${_rows.length} Zeilen ab ${widget.controller.activeCell.a1}. Der '
                'bisherige Inhalt dieser Zellen wird ersetzt.',
            '${_rows.length} من الصفوف بدءًا من '
                '${widget.controller.activeCell.a1}. سيُستبدل محتوى هذه '
                'الخلايا.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ],
  );
}

/// Adds up a column of the selected table for each of the words in another.
Future<void> showStudioSheetSummary(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
}) => showStudioKeyboardDialog<void>(
  context: context,
  builder: (_) => _SummaryDialog(controller: controller, language: language),
);

class _SummaryDialog extends StatefulWidget {
  const _SummaryDialog({required this.controller, required this.language});

  final SheetEditorController controller;
  final StudioLanguage language;

  @override
  State<_SummaryDialog> createState() => _SummaryDialogState();
}

class _SummaryDialogState extends State<_SummaryDialog> {
  late final _T t = StudioStrings(widget.language).choose;

  /// The one that the dialog changes, if there is one already.
  late final SmlPivotTable? _pivot = widget.controller.activePivot;
  late final (SmlWorksheet, SmlRange)? _source = _findSource();
  late int _label = _pivot?.rowField ?? 0;
  late int _across = _pivot?.columnField ?? -1;
  late int _value = _pivot?.dataField ?? _firstNumbers();
  late SmlPivotFunction _function = _pivot?.function ?? SmlPivotFunction.sum;
  String? _error;

  (SmlWorksheet, SmlRange)? _findSource() {
    final controller = widget.controller;
    if (_pivot case final pivot?) {
      return pivot.sourceIn(controller.workbook, controller.sheet);
    }
    final cells = _table();
    return cells == null ? null : (controller.sheet, cells);
  }

  /// The table around the active cell, or the selected cells that have
  /// something in them.
  SmlRange? _table() {
    final controller = widget.controller;
    var selected = controller.selection.range;
    if (selected.isSingleCell) {
      if (controller.activeTable case final table?) return table.filterRange;
      selected = SmlAnalysis.region(controller.sheet, selected.start);
    }
    var rows = 0;
    var columns = 0;
    for (final cell in controller.sheet.allCells) {
      if (!cell.hasContent || !selected.containsRef(cell.ref)) continue;
      if (cell.ref.row - selected.minRow > rows) {
        rows = cell.ref.row - selected.minRow;
      }
      if (cell.ref.col - selected.minCol > columns) {
        columns = cell.ref.col - selected.minCol;
      }
    }
    if (rows == 0 || columns == 0) return null;
    return SmlRange(
      selected.start,
      SmlCellRef(selected.minCol + columns, selected.minRow + rows),
    );
  }

  int _firstNumbers() {
    final source = _source;
    if (source == null) return 0;
    final (sheet, range) = source;
    for (var c = range.minCol; c <= range.maxCol; c++) {
      final below = sheet.cellOrNull(SmlCellRef(c, range.minRow + 1));
      if (below?.asNumber != null) return c - range.minCol;
    }
    return range.maxCol - range.minCol;
  }

  Map<int, String> get _columns {
    final (_, range) = _source!;
    return {
      for (var c = range.minCol; c <= range.maxCol; c++)
        c - range.minCol: _heading(c),
    };
  }

  String _heading(int column) {
    final (sheet, range) = _source!;
    final cell = sheet.cellOrNull(SmlCellRef(column, range.minRow));
    final text = cell == null ? '' : widget.controller.cellDisplayText(cell);
    return text.isEmpty
        ? '${t('Column', 'Spalte', 'العمود')} '
              '${SmlCellRef(column, 0).a1.replaceAll(RegExp('[0-9]'), '')}'
        : text;
  }

  Map<SmlPivotFunction, String> get _functions => {
    SmlPivotFunction.sum: t('Sum', 'Summe', 'المجموع'),
    SmlPivotFunction.count: t('Count', 'Anzahl', 'العدد'),
    SmlPivotFunction.average: t('Average', 'Mittelwert', 'المتوسط'),
    SmlPivotFunction.max: t('Largest value', 'Größter Wert', 'أكبر قيمة'),
    SmlPivotFunction.min: t('Smallest value', 'Kleinster Wert', 'أصغر قيمة'),
    if (_pivot?.function case final other?
        when !const {
          SmlPivotFunction.sum,
          SmlPivotFunction.count,
          SmlPivotFunction.average,
          SmlPivotFunction.max,
          SmlPivotFunction.min,
        }.contains(other))
      other: other == SmlPivotFunction.product
          ? t('Product', 'Produkt', 'حاصل الضرب')
          : t('Count of numbers', 'Anzahl der Zahlen', 'عدد الأرقام'),
  };

  String get _title {
    final heading = _columns[_value]!;
    return switch (_function) {
      SmlPivotFunction.sum => t(
        'Sum of $heading',
        'Summe von $heading',
        'مجموع $heading',
      ),
      SmlPivotFunction.count || SmlPivotFunction.countNums => t(
        'Count of $heading',
        'Anzahl von $heading',
        'عدد $heading',
      ),
      SmlPivotFunction.average => t(
        'Average of $heading',
        'Mittelwert von $heading',
        'متوسط $heading',
      ),
      _ => '${_functions[_function]}: $heading',
    };
  }

  void _apply() {
    final controller = widget.controller..lastValidationError = null;
    final across = _across < 0 ? null : _across;
    if (_pivot case final pivot?) {
      final same = pivot.function == _function && pivot.dataField == _value;
      if (controller.changePivot(
        pivot,
        (copy) => copy
          ..rowField = _label
          ..columnField = across
          ..dataField = _value
          ..function = _function
          ..dataName = same ? pivot.dataName : _title,
      )) {
        Navigator.pop(context);
        return;
      }
    } else {
      final range = _source!.$2;
      SmlPivotTable? made;
      // Beside the table, with an empty column between, and where nothing is.
      for (
        var column = range.maxCol + 2;
        made == null && column < range.maxCol + 200;
        column++
      ) {
        controller.lastValidationError = null;
        made = controller.insertPivot(
          source: range,
          rowField: _label,
          columnField: across,
          dataField: _value,
          function: _function,
          origin: SmlCellRef(column, range.minRow),
          dataName: _title,
          totalLabel: t('Grand total', 'Gesamtergebnis', 'الإجمالي'),
          blankLabel: t('(blank)', '(leer)', '(فارغ)'),
        );
        if (controller.lastValidationError !=
            SheetEditorController.occupiedMessage) {
          break;
        }
      }
      if (made != null) {
        controller.moveSelectionTo(made.range!.start);
        Navigator.pop(context);
        return;
      }
    }
    setState(
      () => _error = studioSheetProblem(
        widget.language,
        controller.lastValidationError ?? SheetEditorController.occupiedMessage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _SheetDialog(
    t: t,
    title: _pivot == null
        ? t('Summarize a table', 'Tabelle zusammenfassen', 'تلخيص جدول')
        : t('Pivot table', 'Pivot-Tabelle', 'جدول محوري'),
    action: _pivot == null
        ? t('Insert', 'Einfügen', 'إدراج')
        : t('Apply', 'Anwenden', 'تطبيق'),
    onAction: _source == null || _pivot?.canRefresh == false ? null : _apply,
    remove: _pivot == null
        ? null
        : TextButton(
            key: const ValueKey('sheet-summary-remove'),
            onPressed: () {
              widget.controller.removePivot(_pivot);
              Navigator.pop(context);
            },
            child: Text(t('Remove', 'Entfernen', 'إزالة')),
          ),
    children: [
      if (_pivot?.canRefresh == false)
        Text(
          studioSheetProblem(
            widget.language,
            SheetEditorController.pivotUnknownMessage,
          ),
        )
      else if (_source == null)
        Text(
          _pivot != null
              ? studioSheetProblem(
                  widget.language,
                  SheetEditorController.pivotSourceMessage,
                )
              : t(
                  'First select a table with headings and at least two columns.',
                  'Markieren Sie zuerst eine Tabelle mit Überschriften und '
                      'mindestens zwei Spalten.',
                  'حدد أولًا جدولًا بعناوين وعمودين على الأقل.',
                ),
        )
      else ...[
        _choice(
          id: 'sheet-summary-label',
          label: t('One row for each', 'Eine Zeile je', 'صف لكل'),
          value: _label,
          values: _columns,
          onChanged: (value) => setState(() => _label = value),
        ),
        _choice(
          id: 'sheet-summary-across',
          label: t('One column for each', 'Eine Spalte je', 'عمود لكل'),
          value: _across,
          values: {-1: t('(none)', '(keine)', '(لا شيء)'), ..._columns},
          onChanged: (value) => setState(() => _across = value),
        ),
        _choice(
          id: 'sheet-summary-function',
          label: t('Calculate', 'Berechnen', 'الحساب'),
          value: _function,
          values: _functions,
          onChanged: (value) => setState(() => _function = value),
        ),
        _choice(
          id: 'sheet-summary-value',
          label: t('From the values of', 'Aus den Werten von', 'من قيم'),
          value: _value,
          values: _columns,
          onChanged: (value) => setState(() => _value = value),
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ],
  );
}

/// Name, colors and totals of the table that the active cell is in.
Future<void> showStudioSheetTable(
  BuildContext context, {
  required SheetEditorController controller,
  required StudioLanguage language,
}) {
  final table = controller.activeTable;
  if (table == null) return Future.value();
  return showStudioKeyboardDialog<void>(
    context: context,
    builder: (_) =>
        _TableDialog(controller: controller, language: language, table: table),
  );
}

class _TableDialog extends StatefulWidget {
  const _TableDialog({
    required this.controller,
    required this.language,
    required this.table,
  });

  final SheetEditorController controller;
  final StudioLanguage language;
  final SmlTable table;

  @override
  State<_TableDialog> createState() => _TableDialogState();
}

class _TableDialogState extends State<_TableDialog> {
  late final _T t = StudioStrings(widget.language).choose;
  late final _name = TextEditingController(text: widget.table.name);
  late final _next = widget.table.copy();
  late var _totals = widget.table.totalsRow;
  String? _nameError;
  String? _error;

  late final _styles = {
    for (final (kind, first) in [('Light', 1), ('Medium', 1), ('Medium', 8)])
      for (var index = 0; index < 7; index++) 'TableStyle$kind${first + index}',
    null,
    // One from the file that is not among these.
    widget.table.styleName,
  }.toList();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _apply() {
    final controller = widget.controller..lastValidationError = null;
    final table = widget.table;
    final name = _name.text.trim();
    setState(() {
      _error = null;
      _nameError = SmlTables.isFreeName(controller.workbook, name, table)
          ? null
          : SmlTables.isName(name)
          ? t(
              'This name is taken.',
              'Dieser Name ist vergeben.',
              'هذا الاسم مستخدم.',
            )
          : t(
              'A name begins with a letter, has no spaces, and is no cell '
                  'such as B4.',
              'Ein Name beginnt mit einem Buchstaben, hat keine Leerzeichen '
                  'und ist keine Zelle wie B4.',
              'يبدأ الاسم بحرف، بلا مسافات، وليس خلية مثل B4.',
            );
    });
    if (_nameError != null) return;
    if (controller.setTableTotals(
          table,
          _totals,
          label: t('Total', 'Summe', 'المجموع'),
        ) &&
        controller.changeTable(
          table,
          (copy) => copy
            ..name = name
            ..styleName = _next.styleName
            ..bandedRows = _next.bandedRows
            ..bandedColumns = _next.bandedColumns
            ..emphasizesFirstColumn = _next.emphasizesFirstColumn
            ..emphasizesLastColumn = _next.emphasizesLastColumn,
        )) {
      Navigator.pop(context);
      return;
    }
    setState(
      () => _error = studioSheetProblem(
        widget.language,
        controller.lastValidationError ??
            SheetEditorController.protectedMessage,
      ),
    );
  }

  Widget _check(
    String id,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => CheckboxListTile(
    key: ValueKey('sheet-table-$id'),
    contentPadding: EdgeInsets.zero,
    dense: true,
    controlAffinity: ListTileControlAffinity.leading,
    title: Text(label),
    value: value,
    onChanged: (value) => setState(() => onChanged(value!)),
  );

  String _styleLabel(String? style) {
    if (style == null) return t('No colors', 'Ohne Farben', 'بلا ألوان');
    final match = RegExp(
      r'^TableStyle(Light|Medium|Dark)(\d+)$',
    ).firstMatch(style);
    if (match == null) return style;
    final kind = switch (match[1]) {
      'Light' => t('Light', 'Hell', 'فاتح'),
      'Medium' => t('Medium', 'Mittel', 'متوسط'),
      _ => t('Dark', 'Dunkel', 'داكن'),
    };
    return '$kind ${match[2]}';
  }

  Widget _swatch(String? style) {
    final colors = Theme.of(context).colorScheme;
    final selected = style == _next.styleName;
    return Semantics(
      button: true,
      selected: selected,
      label: _styleLabel(style),
      child: Tooltip(
        message: _styleLabel(style),
        excludeFromSemantics: true,
        child: InkWell(
          key: ValueKey('sheet-table-style-${style ?? 'none'}'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _next.styleName = style),
          child: Container(
            width: 48,
            height: 40,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: selected ? colors.primary : colors.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: CustomPaint(
              painter: _TableStylePainter(
                SmlTable(
                  name: '_',
                  range: SmlRange(
                    const SmlCellRef(0, 0),
                    const SmlCellRef(2, 4),
                  ),
                  styleName: style,
                  bandedRows: _next.bandedRows,
                  bandedColumns: _next.bandedColumns,
                ),
                widget.controller.workbook.styles?.themeColors ?? const [],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _SheetDialog(
    t: t,
    title: t('Table', 'Tabelle', 'جدول'),
    action: t('Apply', 'Anwenden', 'تطبيق'),
    onAction: _apply,
    width: 410,
    remove: TextButton(
      key: const ValueKey('sheet-table-remove'),
      onPressed: () {
        widget.controller.removeTable(widget.table);
        Navigator.pop(context);
      },
      child: Text(
        t('Turn into cells', 'In Zellen umwandeln', 'تحويل إلى خلايا'),
      ),
    ),
    children: [
      TextField(
        key: const ValueKey('sheet-table-name'),
        controller: _name,
        maxLength: 255,
        onSubmitted: (_) => _apply(),
        decoration: _field(
          t('Name in formulas', 'Name in Formeln', 'الاسم في الصيغ'),
          error: _nameError,
        ),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [for (final style in _styles) _swatch(style)],
      ),
      Column(
        children: [
          _check(
            'totals',
            t('Row with totals', 'Ergebniszeile', 'صف المجموع'),
            _totals,
            (value) => _totals = value,
          ),
          _check(
            'rows',
            t('Banded rows', 'Gebänderte Zeilen', 'صفوف متناوبة'),
            _next.bandedRows,
            (value) => _next.bandedRows = value,
          ),
          _check(
            'columns',
            t('Banded columns', 'Gebänderte Spalten', 'أعمدة متناوبة'),
            _next.bandedColumns,
            (value) => _next.bandedColumns = value,
          ),
          _check(
            'first',
            t('First column bold', 'Erste Spalte fett', 'العمود الأول عريض'),
            _next.emphasizesFirstColumn,
            (value) => _next.emphasizesFirstColumn = value,
          ),
          _check(
            'last',
            t('Last column bold', 'Letzte Spalte fett', 'العمود الأخير عريض'),
            _next.emphasizesLastColumn,
            (value) => _next.emphasizesLastColumn = value,
          ),
        ],
      ),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );
}

/// A small table with the colors of its style.
class _TableStylePainter extends CustomPainter {
  _TableStylePainter(this.table, this.themeColors);

  final SmlTable table;
  final List<String> themeColors;

  @override
  void paint(Canvas canvas, Size size) {
    Color? color(String rgb) =>
        rgb.isEmpty ? null : Color(0xFF000000 | int.parse(rgb, radix: 16));
    final formats = SmlTableFormats(
      SmlWorksheet(name: '_', sheetId: 1)..tables.add(table),
      SmlStyleSheet(themeColors: themeColors.isEmpty ? null : themeColors),
    );
    final range = table.range;
    final width = size.width / (range.maxCol + 1);
    final height = size.height / (range.maxRow + 1);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    for (var row = 0; row <= range.maxRow; row++) {
      final lines = formats.linesAt(0, row);
      for (var col = 0; col <= range.maxCol; col++) {
        final cell = Rect.fromLTWH(col * width, row * height, width, height);
        if (color(formats.fillAt(col, row)) case final fill?) {
          canvas.drawRect(cell, Paint()..color = fill);
        }
        final text = formats.textOf(SmlCell(ref: SmlCellRef(col, row)));
        canvas.drawLine(
          cell.centerLeft + Offset(width * 0.25, 0),
          cell.centerRight - Offset(width * 0.25, 0),
          Paint()
            ..color = color(text?.color ?? '') ?? const Color(0xFF666666)
            ..strokeWidth = text?.bold ?? false ? 2 : 1,
        );
      }
      for (final (line, y) in [
        (lines.top, row * height),
        (lines.bottom, (row + 1) * height),
      ]) {
        if (color(line) case final line?) {
          canvas.drawLine(
            Offset(0, y),
            Offset(size.width, y),
            Paint()..color = line,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_TableStylePainter old) => true;
}
