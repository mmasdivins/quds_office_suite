import 'package:flutter/material.dart';
import 'package:quds_office_engine/quds_office_engine.dart' show OfficeFind;

import 'studio_strings.dart';
import 'studio_calendar_strings.dart';

/// A category to choose from. Without a [color], one is derived from the name.
typedef StudioCalendarCategory = ({String name, Color? color});

/// Outlook's category colors by the index that Exchange stores.
const studioOutlookCategoryColors = [
  Color(0xffe7a1a2), Color(0xfff9ba89), Color(0xfff7dd8f), Color(0xfffcfa90),
  Color(0xff78d168), Color(0xff9fdcc9), Color(0xffc6d2b0), Color(0xff9db7e8),
  Color(0xffb5a1e2), Color(0xffdaaec2), Color(0xffdad9dc), Color(0xff6b7994),
  Color(0xffbfbfbf), Color(0xff6f6f6f), Color(0xff4f4f4f), Color(0xffc11a25),
  Color(0xffe2620d), Color(0xffc79930), Color(0xffb9b300), Color(0xff368f2b),
  Color(0xff329b7a), Color(0xff778b45), Color(0xff2858a5), Color(0xff5c3fa3),
  Color(0xff93446b), //
];

Color studioCategoryColor(StudioCalendarCategory category) {
  if (category.color case final color?) return color;
  final hue = category.name.toLowerCase().codeUnits.fold(
    0,
    (hash, value) => (hash * 31 + value) % 360,
  );
  return HSLColor.fromAHSL(1, hue.toDouble(), 0.64, 0.46).toColor();
}

/// Chooses categories from [choices], or adds one by typing its name.
final class StudioCalendarCategoryPicker extends StatefulWidget {
  const StudioCalendarCategoryPicker({
    super.key,
    required this.choices,
    required this.selected,
    required this.onChanged,
    required this.controller,
    required this.language,
    this.enabled = true,
  });

  final List<StudioCalendarCategory> choices;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  /// Text that filters the choices and can become a new category.
  final TextEditingController controller;
  final StudioLanguage language;
  final bool enabled;

  /// [selected] with the typed names. Known categories keep their spelling.
  static List<String> withTyped(
    List<String> selected,
    String typed,
    List<StudioCalendarCategory> choices,
  ) {
    final result = [...selected];
    for (final part in typed.split(RegExp(r'[,\r\n]'))) {
      final name = part.trim();
      if (name.isEmpty || result.any((value) => _same(value, name))) continue;
      result.add(
        choices.where((choice) => _same(choice.name, name)).firstOrNull?.name ??
            name,
      );
    }
    return result;
  }

  static bool _same(String first, String second) =>
      first.toLowerCase() == second.toLowerCase();

  @override
  State<StudioCalendarCategoryPicker> createState() =>
      _StudioCalendarCategoryPickerState();
}

final class _StudioCalendarCategoryPickerState
    extends State<StudioCalendarCategoryPicker> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _addTyped() {
    final next = StudioCalendarCategoryPicker.withTyped(
      widget.selected,
      widget.controller.text,
      widget.choices,
    );
    widget.controller.clear();
    _focus.requestFocus();
    if (next.length != widget.selected.length) widget.onChanged(next);
  }

  void _toggle(String name, bool on) {
    widget.controller.clear();
    widget.onChanged([
      for (final value in widget.selected)
        if (!StudioCalendarCategoryPicker._same(value, name)) value,
      if (on) name,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final strings = StudioStrings(widget.language);
    bool selected(String name) => widget.selected.any(
      (value) => StudioCalendarCategoryPicker._same(value, name),
    );
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final typed = widget.controller.text.trim();
        final shown = [
          for (final choice in [
            ...widget.choices,
            for (final name in widget.selected)
              if (!widget.choices.any(
                (choice) =>
                    StudioCalendarCategoryPicker._same(choice.name, name),
              ))
                (name: name, color: null),
          ])
            if (selected(choice.name) ||
                OfficeFind.contains(choice.name, typed))
              choice,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: widget.controller,
              focusNode: _focus,
              readOnly: !widget.enabled,
              onSubmitted: (_) => _addTyped(),
              decoration: InputDecoration(
                labelText: strings.calendarCategories,
                hintText: strings.calendarCategoryHint,
                suffixIcon: typed.isEmpty
                    ? null
                    : IconButton(
                        tooltip: strings.calendarAddCategory,
                        icon: const Icon(Icons.add),
                        onPressed: widget.enabled ? _addTyped : null,
                      ),
              ),
            ),
            if (shown.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 144),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final choice in shown)
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          avatar: selected(choice.name)
                              ? null
                              : CircleAvatar(
                                  backgroundColor: studioCategoryColor(choice),
                                ),
                          label: Text(choice.name),
                          selected: selected(choice.name),
                          selectedColor: Color.alphaBlend(
                            studioCategoryColor(choice).withValues(alpha: 0.35),
                            Theme.of(context).colorScheme.surface,
                          ),
                          onSelected: widget.enabled
                              ? (on) => _toggle(choice.name, on)
                              : null,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
