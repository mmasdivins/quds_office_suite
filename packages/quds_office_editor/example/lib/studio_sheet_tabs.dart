import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_strings.dart';

/// The names of the sheets below a workbook. A right click, a long press or
/// the arrow of the active one open a menu, a double click renames, and a mouse
/// can drag them to another place.
class StudioSheetTabs extends StatefulWidget {
  const StudioSheetTabs({
    super.key,
    required this.controller,
    required this.strings,
    required this.accent,
    required this.foreground,
    required this.dark,
    required this.enabled,
    required this.run,
  });

  final SheetEditorController controller;
  final StudioStrings strings;
  final Color accent;
  final Color foreground;
  final bool dark;

  /// Whether the file can be changed.
  final bool enabled;

  /// Runs what a user does, which the content of an open cell may prevent.
  final void Function(VoidCallback operation) run;

  @override
  State<StudioSheetTabs> createState() => _StudioSheetTabsState();
}

enum _TabAction {
  insert,
  duplicate,
  rename,
  left,
  right,
  color,
  hide,
  unhide,
  delete,
}

class _StudioSheetTabsState extends State<StudioSheetTabs> {
  final _scroll = ScrollController();
  final _activeKey = GlobalKey();
  SmlWorksheet? _shown;

  SheetEditorController get _c => widget.controller;
  List<SmlWorksheet> get _sheets => _c.workbook.sheets;
  bool get _canChange => widget.enabled && _c.allowsSheetChanges;

  /// The numbers of the sheets that are not hidden.
  List<int> get _visible => [
    for (final (index, sheet) in _sheets.indexed)
      if (!sheet.hidden) index,
  ];

  String _t(String en, String de, String ar) =>
      widget.strings.choose(en, de, ar);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sheet = _c.sheet;
    if (!identical(sheet, _shown)) {
      _shown = sheet;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tab = _activeKey.currentContext;
        if (tab != null && tab.mounted) {
          Scrollable.ensureVisible(
            tab,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
          Scrollable.ensureVisible(
            tab,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          );
        }
      });
    }
    final visible = _visible;
    return Material(
      color: widget.dark ? const Color(0xFF252525) : const Color(0xFFEEEEEE),
      child: SizedBox(
        height: 34,
        child: Row(
          children: [
            Flexible(
              child: ReorderableListView.builder(
                scrollController: _scroll,
                scrollDirection: Axis.horizontal,
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: visible.length,
                onReorderItem: (from, to) =>
                    widget.run(() => _c.moveSheet(visible[from], visible[to])),
                itemBuilder: (context, at) => _MouseReorder(
                  key: ObjectKey(_sheets[visible[at]]),
                  index: at,
                  enabled: _canChange,
                  child: _tab(visible[at]),
                ),
              ),
            ),
            if (_canChange)
              IconButton(
                tooltip: _t('New sheet', 'Neues Blatt', 'ورقة جديدة'),
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                color: widget.accent,
                onPressed: () => widget.run(_add),
                icon: const Icon(Icons.add),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tab(int index) {
    final sheet = _sheets[index];
    final active = index == _c.activeSheetIndex;
    final color = switch (sheet.tabColorRgb) {
      final rgb? => Color(0xFF000000 | (int.tryParse(rgb, radix: 16) ?? 0)),
      null => null,
    };
    return Builder(
      key: active ? _activeKey : null,
      builder: (context) => InkWell(
        onTap: () => _tap(index),
        onLongPress: () => _openMenu(context, index),
        onSecondaryTapUp: (details) =>
            _openMenu(context, index, at: details.globalPosition),
        child: Container(
          padding: EdgeInsetsDirectional.only(start: 14, end: active ? 4 : 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? (widget.dark ? const Color(0xFF1E1E1E) : Colors.white)
                : Colors.transparent,
            border: Border(
              top: BorderSide(
                color: active ? widget.accent : Colors.transparent,
                width: 2,
              ),
              bottom: BorderSide(color: color ?? Colors.transparent, width: 4),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                sheet.name,
                style: TextStyle(
                  fontSize: 12,
                  color: active ? widget.accent : widget.foreground,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              if (active)
                Tooltip(
                  message: _t('Sheet menu', 'Blattmenü', 'قائمة الورقة'),
                  child: InkResponse(
                    radius: 16,
                    onTap: () => _openMenu(context, index),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 5,
                      ),
                      child: Icon(
                        Icons.arrow_drop_down,
                        size: 18,
                        color: widget.accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  SmlWorksheet? _tapped;
  DateTime _tappedAt = DateTime(0);

  /// Shows a sheet, and renames it when tapped twice. A double tap of the
  /// framework would hold back the first one.
  void _tap(int index) {
    final sheet = _sheets[index];
    final now = DateTime.now();
    final twice =
        identical(sheet, _tapped) &&
        now.difference(_tappedAt) < kDoubleTapTimeout;
    _tapped = twice ? null : sheet;
    _tappedAt = now;
    if (twice && _canChange && identical(sheet, _c.sheet)) {
      _rename(index);
    } else {
      widget.run(() => _c.setActiveSheet(index));
    }
  }

  void _add() => _c.addSheet(baseName: _t('Sheet', 'Tabelle', 'ورقة'));

  Future<void> _openMenu(BuildContext tab, int index, {Offset? at}) async {
    if (!_canChange) return;
    final sheet = _sheets[index];
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final box = tab.findRenderObject()! as RenderBox;
    final place = overlay.globalToLocal(at ?? box.localToGlobal(Offset.zero));
    final visible = _visible;
    final position = visible.indexOf(index);
    final hidden = _sheets.any((sheet) => sheet.hidden);
    PopupMenuItem<_TabAction> item(
      _TabAction action,
      IconData icon,
      String text, {
      bool enabled = true,
    }) => PopupMenuItem(
      value: action,
      enabled: enabled,
      height: 40,
      child: Row(
        children: [Icon(icon, size: 18), const SizedBox(width: 12), Text(text)],
      ),
    );
    final action = await showMenu<_TabAction>(
      context: context,
      position: RelativeRect.fromRect(
        place & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        item(
          _TabAction.insert,
          Icons.add,
          _t('New sheet', 'Neues Blatt', 'ورقة جديدة'),
        ),
        item(
          _TabAction.duplicate,
          Icons.copy,
          _t('Duplicate', 'Duplizieren', 'تكرار'),
        ),
        item(
          _TabAction.rename,
          Icons.edit_outlined,
          _t('Rename…', 'Umbenennen…', 'إعادة تسمية…'),
        ),
        item(
          _TabAction.left,
          Icons.arrow_back,
          _t('Move forward', 'Nach vorn', 'نقل إلى الأمام'),
          enabled: position > 0,
        ),
        item(
          _TabAction.right,
          Icons.arrow_forward,
          _t('Move back', 'Nach hinten', 'نقل إلى الخلف'),
          enabled: position < visible.length - 1,
        ),
        item(
          _TabAction.color,
          Icons.palette_outlined,
          _t('Tab color…', 'Registerfarbe…', 'لون التبويب…'),
        ),
        item(
          _TabAction.hide,
          Icons.visibility_off_outlined,
          _t('Hide', 'Ausblenden', 'إخفاء'),
          enabled: _c.canRemoveSheet(index),
        ),
        if (hidden)
          item(
            _TabAction.unhide,
            Icons.visibility_outlined,
            _t('Show hidden…', 'Einblenden…', 'إظهار المخفي…'),
          ),
        item(
          _TabAction.delete,
          Icons.delete_outline,
          _t('Delete', 'Löschen', 'حذف'),
          enabled: _c.canRemoveSheet(index),
        ),
      ],
    );
    if (!mounted || action == null) return;
    // The menu was open for a while.
    final now = _sheets.indexOf(sheet);
    if (now < 0) return;
    switch (action) {
      case _TabAction.insert:
        widget.run(
          () => _c.addSheet(
            baseName: _t('Sheet', 'Tabelle', 'ورقة'),
            index: now + 1,
          ),
        );
      case _TabAction.duplicate:
        widget.run(() => _c.duplicateSheet(now));
      case _TabAction.rename:
        await _rename(now);
      case _TabAction.left:
        widget.run(() => _c.moveSheet(now, _visible[position - 1]));
      case _TabAction.right:
        widget.run(() => _c.moveSheet(now, _visible[position + 1]));
      case _TabAction.color:
        await _color(sheet);
      case _TabAction.hide:
        widget.run(() => _c.setSheetHidden(now, true));
      case _TabAction.unhide:
        await _unhide();
      case _TabAction.delete:
        widget.run(() => _c.deleteSheet(now));
    }
  }

  Future<void> _rename(int index) async {
    final sheet = _sheets[index];
    final name = await showDialog<String>(
      context: context,
      builder: (context) =>
          _RenameDialog(controller: _c, sheet: sheet, strings: widget.strings),
    );
    if (name == null || !mounted) return;
    final now = _sheets.indexOf(sheet);
    if (now < 0) return;
    try {
      widget.run(() => _c.renameSheet(name, sheetIndex: now));
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'This file refers to the sheet in a way that cannot be renamed.',
              'Diese Datei verweist so auf das Blatt, dass es nicht umbenannt werden kann.',
              'يشير هذا الملف إلى الورقة بطريقة لا تسمح بإعادة تسميتها.',
            ),
          ),
        ),
      );
    }
  }

  static const _colors = [
    'C00000', 'FF0000', 'ED7D31', 'FFC000', 'FFFF00', '92D050', //
    '00B050', '00B0F0', '0070C0', '002060', '7030A0', '7F7F7F',
  ];

  Future<void> _color(SmlWorksheet sheet) async {
    final color = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(_t('Tab color', 'Registerfarbe', 'لون التبويب')),
        contentPadding: const EdgeInsets.all(20),
        children: [
          SizedBox(
            width: 240,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final rgb in _colors)
                  InkWell(
                    onTap: () => Navigator.pop(context, rgb),
                    borderRadius: BorderRadius.circular(4),
                    child: Semantics(
                      button: true,
                      label: rgb,
                      selected: rgb == sheet.tabColorRgb,
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(0xFF000000 | int.parse(rgb, radix: 16)),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outline,
                            width: rgb == sheet.tabColorRgb ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(_t('No color', 'Keine Farbe', 'بلا لون')),
          ),
        ],
      ),
    );
    final now = _sheets.indexOf(sheet);
    if (color == null || !mounted || now < 0) return;
    widget.run(() => _c.setSheetTabColor(now, color.isEmpty ? null : color));
  }

  Future<void> _unhide() async {
    final hidden = [
      for (final sheet in _sheets)
        if (sheet.hidden) sheet,
    ];
    final sheet = hidden.length == 1
        ? hidden.single
        : await showDialog<SmlWorksheet>(
            context: context,
            builder: (context) => SimpleDialog(
              title: Text(
                _t('Hidden sheets', 'Ausgeblendete Blätter', 'الأوراق المخفية'),
              ),
              children: [
                for (final sheet in hidden)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, sheet),
                    child: Text(sheet.name),
                  ),
              ],
            ),
          );
    if (sheet == null || !mounted) return;
    final now = _sheets.indexOf(sheet);
    if (now >= 0) widget.run(() => _c.setSheetHidden(now, false));
  }
}

/// Starts to move a tab with a mouse at once. With a finger, the tabs scroll.
class _MouseReorder extends ReorderableDragStartListener {
  const _MouseReorder({
    super.key,
    required super.index,
    required super.child,
    super.enabled,
  });

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      ImmediateMultiDragGestureRecognizer(
        debugOwner: this,
        supportedDevices: const {PointerDeviceKind.mouse},
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({
    required this.controller,
    required this.sheet,
    required this.strings,
  });

  final SheetEditorController controller;
  final SmlWorksheet sheet;
  final StudioStrings strings;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.sheet.name)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.sheet.name.length,
    );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _check() {
    final name = _name.text.trim();
    final book = widget.controller.workbook;
    if (SmlSheets.isFreeName(book, name, except: widget.sheet)) {
      Navigator.pop(context, name);
      return;
    }
    final taken = book.sheets.any(
      (sheet) =>
          !identical(sheet, widget.sheet) &&
          sheet.name.toLowerCase() == name.toLowerCase(),
    );
    setState(
      () => _error = taken
          ? widget.strings.choose(
              'Another sheet has this name.',
              'Ein anderes Blatt heißt schon so.',
              'توجد ورقة أخرى بهذا الاسم.',
            )
          : widget.strings.choose(
              r'1 to 31 characters, without \ / ? * : [ ]',
              r'1 bis 31 Zeichen, ohne \ / ? * : [ ]',
              r'من 1 إلى 31 حرفًا، دون \ / ? * : [ ]',
            ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.strings.choose(
        'Rename sheet',
        'Blatt umbenennen',
        'إعادة تسمية الورقة',
      ),
    ),
    content: TextField(
      controller: _name,
      autofocus: true,
      onSubmitted: (_) => _check(),
      decoration: InputDecoration(errorText: _error, errorMaxLines: 2),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.strings.cancel),
      ),
      FilledButton(
        onPressed: _check,
        child: Text(
          widget.strings.choose('Rename', 'Umbenennen', 'إعادة تسمية'),
        ),
      ),
    ],
  );
}
