import 'dart:convert';

import 'calendar_client.dart';
import 'secret_store.dart';

typedef IcsImport = ({
  List<CalendarDraft> events,

  /// Titles of repeating events that continue after the requested end.
  Set<String> cut,
});

/// Reads the events of an iCalendar file. Repeating events become single
/// entries between [from] and [until]; other events are always included.
/// Both limits are civil dates at midnight UTC, and [until] is inclusive.
IcsImport readIcs(
  String source, {
  required DateTime from,
  required DateTime until,
}) {
  final calendar = _Component.parse(source);
  final zones = {
    for (final zone in calendar.all('VTIMEZONE'))
      if (zone.one('TZID') case final id?) id.value: _Zone(zone),
  };
  final events = [
    for (final component in calendar.all('VEVENT')) _Event(component, zones),
  ];
  final overrides = <String, Set<DateTime>>{};
  for (final event in events) {
    if (event.recurrenceId case final id?) {
      (overrides[event.uid] ??= {}).add(id);
    }
  }
  final limit = DateTime.utc(until.year, until.month, until.day + 1);
  final result = <CalendarDraft>[];
  final cut = <String>{};
  for (final event in events) {
    if (event.cancelled) continue;
    if (!event.repeats) {
      result.add(event.at(event.start));
      continue;
    }
    final replaced = overrides[event.uid] ?? const <DateTime>{};
    for (final start in event.instances(limit)) {
      if (!start.isBefore(limit)) {
        cut.add(event.title);
        break;
      }
      final draft = event.at(start);
      if (replaced.contains(start) || !draft.end.isAfter(from)) continue;
      result.add(draft);
    }
  }
  return (events: result, cut: cut);
}

Never _unsupported(String what) =>
    throw CliException('The file uses $what, which cannot be imported.');

final class _Property {
  _Property(this.name, this.parameters, this.value);
  final String name;
  final Map<String, String> parameters;
  final String value;

  static _Property? parse(String line) {
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      if (line[i] == '"') quoted = !quoted;
      if (line[i] != ':' || quoted) continue;
      final head = RegExp(
        r'(?:[^;"]|"[^"]*")+',
      ).allMatches(line.substring(0, i)).map((match) => match[0]!).toList();
      if (head.isEmpty) return null;
      return _Property(head.first.toUpperCase(), {
        for (final part in head.skip(1))
          if (part.indexOf('=') case final at when at > 0)
            part.substring(0, at).toUpperCase(): part
                .substring(at + 1)
                .replaceAll('"', ''),
      }, line.substring(i + 1));
    }
    return null;
  }

  static String _unescape(String value) => value.replaceAllMapped(
    RegExp(r'\\(.)'),
    (match) => match[1]!.toLowerCase() == 'n' ? '\n' : match[1]!,
  );

  String get text => _unescape(value).trim();

  Iterable<String> get list => RegExp(r'(?:\\.|[^,\\])+')
      .allMatches(value)
      .map((match) => _unescape(match[0]!).trim())
      .where((text) => text.isNotEmpty);
}

final class _Component {
  _Component(this.name);
  final String name;
  final properties = <_Property>[];
  final children = <_Component>[];

  static _Component parse(String source) {
    const invalid = CliException('This is not a valid iCalendar file.');
    final root = _Component('');
    final stack = [root];
    // Long lines continue on the next line after one space or tab.
    final unfolded = source
        .replaceFirst('﻿', '')
        .replaceAll(RegExp(r'\r?\n[ \t]'), '');
    for (final line in const LineSplitter().convert(unfolded)) {
      if (line.trim().isEmpty) continue;
      final property = _Property.parse(line);
      if (property == null) throw invalid;
      switch (property.name) {
        case 'BEGIN':
          final child = _Component(property.value.trim().toUpperCase());
          stack.last.children.add(child);
          stack.add(child);
        case 'END':
          if (stack.length < 2 ||
              stack.removeLast().name != property.value.trim().toUpperCase()) {
            throw invalid;
          }
        default:
          stack.last.properties.add(property);
      }
    }
    if (stack.length != 1 || root.all('VCALENDAR').isEmpty) throw invalid;
    return root;
  }

  /// Components of this kind at any depth.
  Iterable<_Component> all(String kind) sync* {
    for (final child in children) {
      if (child.name == kind) yield child;
      yield* child.all(kind);
    }
  }

  Iterable<_Property> many(String name) =>
      properties.where((property) => property.name == name);
  _Property? one(String name) => many(name).firstOrNull;
}

/// A date or wall-clock time, held as if it were UTC.
typedef _Time = ({DateTime wall, bool isDate, bool isUtc});

_Time _time(String value, {bool date = false}) {
  final match = RegExp(
    r'^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d)(\d\d)(Z?))?$',
  ).firstMatch(value.trim());
  if (match == null || (date && match[4] != null)) {
    throw CliException('"$value" is not a valid iCalendar date.');
  }
  int at(int index) => int.parse(match[index] ?? '0');
  return (
    wall: DateTime.utc(at(1), at(2), at(3), at(4), at(5), at(6)),
    isDate: match[4] == null,
    isUtc: match[7] == 'Z',
  );
}

/// The offsets that a VTIMEZONE in the file defines.
final class _Zone {
  _Zone(_Component zone) {
    for (final part in zone.children) {
      final start = part.one('DTSTART');
      final from = part.one('TZOFFSETFROM');
      final to = part.one('TZOFFSETTO');
      if (start == null || from == null || to == null) continue;
      _observances.add((
        start: _time(start.value).wall,
        from: _offset(from.value),
        to: _offset(to.value),
        rule: switch (part.one('RRULE')) {
          final rule? => _Rule(rule.value),
          null => null,
        },
        dates: [
          for (final property in part.many('RDATE'))
            for (final value in property.value.split(',')) _time(value).wall,
        ],
      ));
    }
  }

  final _observances =
      <
        ({
          DateTime start,
          Duration from,
          Duration to,
          _Rule? rule,
          List<DateTime> dates,
        })
      >[];

  static Duration _offset(String value) {
    final match = RegExp(r'^([+-])(\d\d)(\d\d)').firstMatch(value.trim());
    if (match == null) {
      throw const CliException('The file has an invalid time zone.');
    }
    final minutes = int.parse(match[2]!) * 60 + int.parse(match[3]!);
    return Duration(minutes: match[1] == '-' ? -minutes : minutes);
  }

  /// The offset of the last change before [wall] applies.
  DateTime toUtc(DateTime wall) {
    DateTime? latest;
    Duration? offset;
    for (final row in _observances) {
      final onsets = [
        row.start,
        ...row.dates,
        ...?row.rule?.expand(
          row.start,
          wall.add(const Duration(days: 1)),
          (date) => date.subtract(row.from),
        ),
      ];
      for (final onset in onsets) {
        if (!onset.isAfter(wall) && (latest == null || onset.isAfter(latest))) {
          latest = onset;
          offset = row.to;
        }
      }
    }
    offset ??= _observances.isEmpty ? null : _observances.first.from;
    return offset == null ? _local(wall) : wall.subtract(offset);
  }
}

DateTime _local(DateTime wall) => DateTime(
  wall.year,
  wall.month,
  wall.day,
  wall.hour,
  wall.minute,
  wall.second,
).toUtc();

final class _Event {
  _Event(this.component, this.zones) {
    final property = component.one('DTSTART');
    if (property == null) {
      throw const CliException('The file has an event without a start.');
    }
    final value = _read(property);
    start = value.wall;
    allDay = value.isDate;
    _isUtc = value.isUtc;
    _zone = property.parameters['TZID'];
    final id = component.one('RECURRENCE-ID');
    if (id?.parameters['RANGE'] != null) {
      _unsupported('a change to all following events');
    }
    recurrenceId = id == null ? null : _toOwnWall(id, id.value);
  }

  final _Component component;
  final Map<String, _Zone> zones;
  late final DateTime start;
  late final bool allDay;
  late final bool _isUtc;
  late final String? _zone;
  late final DateTime? recurrenceId;

  String get uid => component.one('UID')?.value ?? '';
  String get title => component.one('SUMMARY')?.text ?? '';
  bool get cancelled =>
      component.one('STATUS')?.value.trim().toUpperCase() == 'CANCELLED';
  bool get repeats =>
      component.one('RRULE') != null || component.one('RDATE') != null;

  static _Time _read(_Property property, [String? value]) => _time(
    value ?? property.value,
    date: property.parameters['VALUE']?.toUpperCase() == 'DATE',
  );

  DateTime _instant(DateTime wall, {required bool isUtc, String? zone}) =>
      isUtc ? wall : (zones[zone]?.toUtc(wall) ?? _local(wall));

  DateTime _own(DateTime wall) =>
      allDay ? wall : _instant(wall, isUtc: _isUtc, zone: _zone);

  /// Exceptions are usually written in the zone of the event. Others are
  /// matched by their instant.
  DateTime _toOwnWall(_Property property, String text) {
    final value = _read(property, text);
    final zone = property.parameters['TZID'];
    if (allDay || value.isDate || (value.isUtc == _isUtc && zone == _zone)) {
      return value.wall;
    }
    final instant = _instant(value.wall, isUtc: value.isUtc, zone: zone);
    for (var minutes = -14 * 60; minutes <= 14 * 60; minutes += 15) {
      final wall = instant.add(Duration(minutes: minutes));
      if (_own(wall) == instant) return wall;
    }
    return value.wall;
  }

  late final Duration _length = () {
    if (component.one('DTEND') case final end?) {
      final value = _read(end);
      final length = allDay
          ? value.wall.difference(start)
          : _instant(
              value.wall,
              isUtc: value.isUtc,
              zone: end.parameters['TZID'],
            ).difference(_own(start));
      return length.isNegative ? Duration.zero : length;
    }
    if (component.one('DURATION')?.value case final text?) {
      final match = RegExp(
        r'^\+?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
      ).firstMatch(text.trim());
      if (match == null) _unsupported('the duration "$text"');
      int at(int index) => int.parse(match[index] ?? '0');
      return Duration(
        days: at(1) * 7 + at(2),
        hours: at(3),
        minutes: at(4),
        seconds: at(5),
      );
    }
    return allDay ? const Duration(days: 1) : Duration.zero;
  }();

  CalendarDraft at(DateTime wall) {
    final start = _own(wall);
    final length = allDay && _length < const Duration(days: 1)
        ? const Duration(days: 1)
        : _length;
    String? text(String name) {
      final value = component.one(name)?.text;
      return value == null || value.isEmpty ? null : value;
    }

    return CalendarDraft(
      title: title,
      start: start,
      end: start.add(length),
      allDay: allDay,
      tags: {
        for (final property in component.many('CATEGORIES')) ...property.list,
      }.toList(),
      location: text('LOCATION'),
      description: text('DESCRIPTION'),
    );
  }

  /// Starts in order. The last one may be at or after [limit].
  Iterable<DateTime> instances(DateTime limit) {
    if (component.one('EXRULE') != null) _unsupported('an exclusion rule');
    if (component.many('RRULE').length > 1) _unsupported('several rules');
    Set<DateTime> dates(String name) => {
      for (final property in component.many(name))
        if (property.parameters['VALUE']?.toUpperCase() == 'PERIOD')
          _unsupported('a list of periods')
        else
          for (final value in property.value.split(','))
            _toOwnWall(property, value),
    };
    final excluded = dates('EXDATE');
    final rule = component.one('RRULE');
    final all = {
      start,
      ...dates('RDATE'),
      if (rule != null) ..._Rule(rule.value).expand(start, limit, _own),
    }.toList()..sort();
    return all.where((date) => !excluded.contains(date));
  }
}

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// A recurrence rule (RFC 5545) with a daily or longer frequency.
final class _Rule {
  _Rule(this.source) {
    final fields = <String, String>{
      for (final part in source.trim().toUpperCase().split(';'))
        if (part.split('=') case [final key, final value]) key: value,
    };
    List<int> numbers(String key) => [
      for (final value in fields.remove(key)?.split(',') ?? const <String>[])
        int.tryParse(value) ?? _unsupported('the rule "$source"'),
    ];
    frequency = fields.remove('FREQ') ?? '';
    interval = numbers('INTERVAL').firstOrNull ?? 1;
    count = numbers('COUNT').firstOrNull;
    until = switch (fields.remove('UNTIL')) {
      final value? => _time(value),
      null => null,
    };
    months = numbers('BYMONTH');
    monthDays = numbers('BYMONTHDAY');
    positions = numbers('BYSETPOS');
    weekStart = _weekdays.indexOf(fields.remove('WKST') ?? 'MO') + 1;
    for (final value
        in fields.remove('BYDAY')?.split(',') ?? const <String>[]) {
      final match = RegExp(r'^([+-]?\d+)?([A-Z]{2})$').firstMatch(value);
      final day = _weekdays.indexOf(match?[2] ?? '') + 1;
      if (day == 0) _unsupported('the rule "$source"');
      days.add((ordinal: int.parse(match![1] ?? '0'), weekday: day));
    }
    if (fields.isNotEmpty ||
        interval < 1 ||
        weekStart == 0 ||
        !const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(frequency)) {
      _unsupported('the rule "$source"');
    }
  }

  final String source;
  late final String frequency;
  late final int interval;
  late final int? count;
  late final _Time? until;
  late final List<int> months;
  late final List<int> monthDays;
  late final List<int> positions;
  late final int weekStart;
  final days = <({int ordinal, int weekday})>[];

  /// Instances from [start], ending with the first one at or after [limit].
  Iterable<DateTime> expand(
    DateTime start,
    DateTime limit,
    DateTime Function(DateTime) toUtc,
  ) sync* {
    var found = 0;
    for (var step = 0; ; step += interval) {
      final (:first, :dates) = _period(start, step);
      for (final day in _select(dates)) {
        final date = DateTime.utc(
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
          start.second,
        );
        if (date.isBefore(start)) continue;
        if (until case final end?) {
          final last = end.isDate
              ? end.wall.add(const Duration(days: 1, seconds: -1))
              : end.wall;
          if ((end.isUtc ? toUtc(date) : date).isAfter(last)) return;
        }
        if (count != null && found >= count!) return;
        found++;
        yield date;
        if (!date.isBefore(limit)) return;
      }
      // A rule such as 30 February never matches.
      if (first.isAfter(limit)) return;
    }
  }

  List<DateTime> _select(List<DateTime> dates) {
    dates.sort();
    if (positions.isEmpty) return dates;
    return {
      for (final position in positions)
        if (position > 0 && position <= dates.length)
          dates[position - 1]
        else if (position < 0 && -position <= dates.length)
          dates[dates.length + position],
    }.toList()..sort();
  }

  /// The matching days of the day, week, month, or year that is [step] after
  /// the one of [start].
  ({DateTime first, List<DateTime> dates}) _period(DateTime start, int step) {
    bool inMonth(DateTime date) =>
        months.isEmpty || months.contains(date.month);
    bool onWeekday(DateTime date) =>
        days.isEmpty || days.any((day) => day.weekday == date.weekday);
    switch (frequency) {
      case 'DAILY':
        final date = DateTime.utc(start.year, start.month, start.day + step);
        return (
          first: date,
          dates: [
            if (inMonth(date) && onWeekday(date) && _onMonthDay(date)) date,
          ],
        );
      case 'WEEKLY':
        final first = DateTime.utc(
          start.year,
          start.month,
          start.day - (start.weekday - weekStart) % 7 + step * 7,
        );
        final week = [for (var i = 0; i < 7; i++) first.add(Duration(days: i))];
        return (
          first: first,
          dates: [
            for (final date in week)
              if (inMonth(date) &&
                  (days.isEmpty
                      ? date.weekday == start.weekday
                      : onWeekday(date)))
                date,
          ],
        );
      case 'MONTHLY':
        final first = DateTime.utc(start.year, start.month + step);
        return (
          first: first,
          dates: inMonth(first) ? _month(first, start) : [],
        );
      default:
        final first = DateTime.utc(start.year + step);
        // Without a month, an ordinal weekday counts within the year.
        if (months.isEmpty && monthDays.isEmpty && days.isNotEmpty) {
          return (
            first: first,
            dates: _span(first, DateTime.utc(first.year + 1), start),
          );
        }
        final chosen = months.isNotEmpty
            ? months
            : monthDays.isNotEmpty
            ? [for (var month = 1; month <= 12; month++) month]
            : [start.month];
        return (
          first: first,
          dates: [
            for (final month in chosen)
              ..._month(DateTime.utc(first.year, month), start),
          ],
        );
    }
  }

  bool _onMonthDay(DateTime date) {
    if (monthDays.isEmpty) return true;
    final length = DateTime.utc(date.year, date.month + 1, 0).day;
    return monthDays.contains(date.day) ||
        monthDays.contains(date.day - length - 1);
  }

  List<DateTime> _month(DateTime first, DateTime start) =>
      _span(first, DateTime.utc(first.year, first.month + 1), start);

  /// Matching days from [first] up to [end]. Ordinal weekdays count from
  /// either side of this span.
  List<DateTime> _span(DateTime first, DateTime end, DateTime start) {
    final length = end.difference(first).inDays;
    bool matches(int index, DateTime date) {
      if (days.isEmpty && monthDays.isEmpty) return date.day == start.day;
      if (!_onMonthDay(date)) return false;
      return days.isEmpty ||
          days.any(
            (day) =>
                day.weekday == date.weekday &&
                (day.ordinal == 0 ||
                    day.ordinal == index ~/ 7 + 1 ||
                    -day.ordinal == (length - 1 - index) ~/ 7 + 1),
          );
    }

    return [
      for (var i = 0; i < length; i++)
        if (first.add(Duration(days: i)) case final date when matches(i, date))
          date,
    ];
  }
}
