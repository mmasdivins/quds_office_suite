import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:quds_tasks_caldav/quds_tasks_caldav.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'studio_keyboard_dialog.dart';
import 'studio_calendar_categories.dart';
import 'studio_calendar_grid.dart';
import 'studio_calendar_strings.dart';
import 'studio_strings.dart';

typedef StudioCalendarSaveFailure = ({String message, bool retryable});

final class StudioCalendarEditor extends StatefulWidget {
  const StudioCalendarEditor({
    super.key,
    required this.initial,
    required this.calendarName,
    required this.save,
    this.event,
    this.language = StudioLanguage.en,
    this.requiresEnd = false,
    this.editHint,
    this.canEditCategories = true,
    this.categories = const [],
  });

  final DateTime initial;
  final String calendarName;
  final Future<StudioCalendarSaveFailure?> Function(CalDavEventFields) save;
  final CalDavEvent? event;
  final StudioLanguage language;
  final bool requiresEnd;
  final String? editHint;
  final bool canEditCategories;
  final List<StudioCalendarCategory> categories;

  @override
  State<StudioCalendarEditor> createState() => _StudioCalendarEditorState();
}

final class _StudioCalendarEditorState extends State<StudioCalendarEditor> {
  late final _title = TextEditingController(text: widget.event?.title);
  late final _location = TextEditingController(text: widget.event?.location);
  late final _description = TextEditingController(
    text: widget.event?.description,
  );

  late final _initialCategories = widget.event?.categories ?? const <String>[];
  late var _selectedCategories = [..._initialCategories];
  final _categories = TextEditingController();

  late bool _allDay = widget.event?.start.kind == CalDavDateKind.date;
  late bool _hasEnd =
      widget.requiresEnd || widget.event == null || widget.event!.end != null;
  late DateTime _startDay = _day(_initialStart);
  late TimeOfDay _startTime = TimeOfDay.fromDateTime(_initialStart);
  late DateTime _endDay = _day(
    _initialEnd,
    _allDay && widget.event?.end != null ? -1 : 0,
  );
  late TimeOfDay _endTime = TimeOfDay.fromDateTime(_initialEnd);
  DateTime get _initialStart => widget.event == null
      ? widget.initial
      : studioCalendarDisplayTime(widget.event!.start);
  DateTime get _initialEnd => widget.event?.end == null
      ? _initialStart.add(const Duration(hours: 1))
      : studioCalendarDisplayTime(widget.event!.end!);
  String? _error;
  bool _saving = false;
  bool _saveBlocked = false;
  StudioStrings get _strings => StudioStrings(widget.language);

  static DateTime _day(DateTime date, [int offset = 0]) =>
      DateTime(date.year, date.month, date.day + offset);

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _description.dispose();
    _categories.dispose();
    super.dispose();
  }

  Widget _localizePicker(BuildContext context, Widget? child) =>
      Localizations.override(
        context: context,
        locale: Locale(widget.language.name),
        delegates: GlobalMaterialLocalizations.delegates,
        child: child,
      );

  Future<void> _pickDay(bool start) async {
    final current = start ? _startDay : _endDay;
    final first = DateTime(1900);
    final last = DateTime(2200, 12, 31);
    final result = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first)
          ? first
          : current.isAfter(last)
          ? last
          : current,
      firstDate: first,
      lastDate: last,
      helpText: start ? _strings.calendarStartDate : _strings.calendarEndDate,
      cancelText: _strings.cancel,
      builder: _localizePicker,
    );
    if (!mounted || result == null) return;
    setState(() {
      if (start) {
        final shift = DateTime.utc(result.year, result.month, result.day)
            .difference(
              DateTime.utc(_startDay.year, _startDay.month, _startDay.day),
            )
            .inDays;
        _startDay = result;
        _endDay = _day(_endDay, shift);
      } else {
        _endDay = result;
      }
      if (!_saveBlocked) _error = null;
    });
  }

  Future<void> _pickTime(bool start) async {
    final result = await showTimePicker(
      context: context,
      initialTime: start ? _startTime : _endTime,
      initialEntryMode: TimePickerEntryMode.input,
      cancelText: _strings.cancel,
      builder: _localizePicker,
    );
    if (!mounted || result == null) return;
    setState(() {
      if (start) {
        final minutes =
            result.hour * 60 +
            result.minute -
            (_startTime.hour * 60 + _startTime.minute);
        final shiftedEnd = DateTime.utc(
          _endDay.year,
          _endDay.month,
          _endDay.day,
          _endTime.hour,
          _endTime.minute + minutes,
        );
        _startTime = result;
        _endDay = _day(shiftedEnd);
        _endTime = TimeOfDay.fromDateTime(shiftedEnd);
      } else {
        _endTime = result;
      }
      if (!_saveBlocked) _error = null;
    });
  }

  CalDavDateValue _date(DateTime day, [int offset = 0]) {
    final civil = DateTime.utc(day.year, day.month, day.day + offset);
    return CalDavDateValue.fromTaskDate(
      TaskDate(civil.year, civil.month, civil.day),
    );
  }

  CalDavDateValue _timed(
    DateTime day,
    TimeOfDay time,
    CalDavDateValue? original,
  ) {
    bool matches(DateTime value) =>
        value.year == day.year &&
        value.month == day.month &&
        value.day == day.day &&
        value.hour == time.hour &&
        value.minute == time.minute;
    if (original?.kind == CalDavDateKind.utc &&
        matches(studioCalendarDisplayTime(original!))) {
      return original;
    }
    final chosen = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    if (!matches(chosen)) {
      throw FormatException(_strings.calendarTimeSkipped);
    }
    final utc = chosen.toUtc();
    for (final offset in [-1, 1]) {
      final nearbyZone = utc
          .add(Duration(days: offset))
          .toLocal()
          .timeZoneOffset;
      final shift = chosen.timeZoneOffset - nearbyZone;
      if (shift != Duration.zero && matches(utc.add(shift).toLocal())) {
        throw FormatException(_strings.calendarTimeRepeated);
      }
    }
    return CalDavDateValue.fromTaskDate(
      TaskDateTime(utc.toIso8601String().split('.').first, timeZone: 'UTC'),
    );
  }

  void _saveIfReady() {
    if (!_saving && !_saveBlocked) _submit();
  }

  void _cancelIfReady() {
    if (!_saving) Navigator.pop(context);
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = _strings.calendarTitleRequired);
      return;
    }
    final CalDavEventFields fields;
    try {
      final start = _allDay
          ? _date(_startDay)
          : _timed(_startDay, _startTime, widget.event?.start);
      final end = !_hasEnd
          ? null
          : _allDay
          ? _date(_endDay, 1)
          : _timed(_endDay, _endTime, widget.event?.end);
      if (end != null && end.value.compareTo(start.value) <= 0) {
        setState(
          () => _error = _allDay
              ? _strings.calendarEndDayInvalid
              : _strings.calendarEndTimeInvalid,
        );
        return;
      }
      String? optionalText(String draft, String? original) =>
          draft.isEmpty && original != '' ? null : draft;
      // Text that was typed but not confirmed counts as well.
      final chosen = StudioCalendarCategoryPicker.withTyped(
        _selectedCategories,
        _categories.text,
        widget.categories,
      );
      final categories = listEquals(chosen, _initialCategories) ? null : chosen;
      if (categories != null &&
          (categories.length > 32 ||
              categories.any(
                (category) =>
                    category.length > 255 ||
                    category.contains(RegExp(r'[\x00-\x1f\x7f\ufffe\uffff]')),
              ))) {
        throw FormatException(_strings.calendarCategoryLimit);
      }
      fields = CalDavEventFields(
        title: _title.text == widget.event?.title
            ? _title.text
            : _title.text.trim(),
        start: start,
        end: end,
        location: optionalText(_location.text, widget.event?.location),
        description: optionalText(_description.text, widget.event?.description),
        categories: categories,
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    } on ArgumentError {
      setState(() => _error = _strings.calendarInvalidDate);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    StudioCalendarSaveFailure? result;
    try {
      result = await widget.save(fields);
    } on Exception {
      result = (message: _strings.calendarUncertainEdit, retryable: false);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = result?.message;
      _saveBlocked = result?.retryable == false;
    });
    if (result == null) Navigator.pop(context);
  }

  Widget _dateRow(bool start) {
    final title = start
        ? _strings.calendarStarts
        : _allDay
        ? _strings.calendarThrough
        : _strings.calendarEnds;
    final date = start ? _startDay : _endDay;
    final time = start ? _startTime : _endTime;
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 72, child: Text(title)),
        Tooltip(
          message: start
              ? _strings.calendarStartDate
              : _strings.calendarEndDate,
          child: OutlinedButton(
            onPressed: _saving ? null : () => _pickDay(start),
            child: Text(_strings.calendarDateLabel(date)),
          ),
        ),
        if (!_allDay)
          OutlinedButton(
            onPressed: _saving ? null : () => _pickTime(start),
            child: Text(
              _strings.calendarTimeLabel(
                DateTime(2000, 1, 1, time.hour, time.minute),
                use24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
              ),
            ),
          ),
        if (!start && !widget.requiresEnd)
          IconButton(
            tooltip: _strings.calendarRemoveEnd,
            icon: const Icon(Icons.clear),
            onPressed: _saving ? null : () => setState(() => _hasEnd = false),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dialog = AlertDialog(
      scrollable: true,
      title: Text(
        widget.event == null
            ? _strings.calendarNewEvent
            : _strings.calendarEditEvent,
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.calendarName),
            if (_saving) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _saveIfReady,
                const SingleActivator(LogicalKeyboardKey.numpadEnter):
                    _saveIfReady,
              },
              child: TextField(
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _saveIfReady(),
                controller: _title,
                readOnly: _saving,
                decoration: InputDecoration(
                  labelText: _strings.productivity('Title'),
                ),
              ),
            ),
            if (widget.editHint case final hint?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(hint),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_strings.calendarAllDay),
              value: _allDay,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _allDay = value;
                      if (!value &&
                          _startTime.hour == 0 &&
                          _startTime.minute == 0 &&
                          _startTime == _endTime) {
                        _startTime = const TimeOfDay(hour: 9, minute: 0);
                        _endTime = const TimeOfDay(hour: 10, minute: 0);
                      }
                      if (!_saveBlocked) _error = null;
                    }),
            ),
            _dateRow(true),
            const SizedBox(height: 8),
            if (_hasEnd)
              _dateRow(false)
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _saving
                      ? null
                      : () => setState(() {
                          _hasEnd = true;
                          if (!_saveBlocked) _error = null;
                        }),
                  child: Text(_strings.calendarAddEnd),
                ),
              ),
            const SizedBox(height: 12),
            studioSubmitOnEnter(
              controller: _location,
              submit: _saveIfReady,
              child: TextField(
                controller: _location,
                readOnly: _saving,
                decoration: InputDecoration(
                  labelText: _strings.calendarLocation,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _description,
              readOnly: _saving,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _strings.calendarDescription,
              ),
            ),
            if (widget.canEditCategories) ...[
              const SizedBox(height: 8),
              StudioCalendarCategoryPicker(
                controller: _categories,
                choices: widget.categories,
                selected: _selectedCategories,
                onChanged: (value) => setState(() {
                  _selectedCategories = value;
                  if (!_saveBlocked) _error = null;
                }),
                language: widget.language,
                enabled: !_saving,
              ),
            ],
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : _cancelIfReady,
          child: Text(_saveBlocked ? _strings.close : _strings.cancel),
        ),
        FilledButton(
          onPressed: _saving || _saveBlocked ? null : _submit,
          child: Text(
            _saving ? _strings.calendarSavingEvent : _strings.calendarSaveEvent,
          ),
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _cancelIfReady,
      },
      child: PopScope(canPop: !_saving, child: dialog),
    );
  }
}
