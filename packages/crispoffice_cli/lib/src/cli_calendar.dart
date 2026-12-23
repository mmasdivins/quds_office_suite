part of 'cli.dart';

/// Parses YYYY-MM-DD as a civil date at midnight UTC.
DateTime? parseDay(String value) {
  if (!RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(value)) return null;
  final day = DateTime.tryParse('${value}T00:00:00Z');
  return day != null && _day(day) == value ? day : null;
}

String _day(DateTime date) => date.toIso8601String().substring(0, 10);

String _when(CalendarDraft event) {
  if (event.allDay) {
    return event.lastDay.isAfter(event.start)
        ? '${_day(event.start)} – ${_day(event.lastDay)}'
        : _day(event.start);
  }
  String time(DateTime value) =>
      value.toLocal().toIso8601String().substring(0, 16).replaceAll('T', ' ');
  return '${time(event.start)} – ${time(event.end)}';
}

String _line(CalendarDraft event) => [
  _when(event),
  event.title,
  if (event.tags.isNotEmpty) '[${event.tags.join(', ')}]',
].join('  ');

Map<String, Object?> _eventJson(CalendarDraft event, [CalendarEntry? entry]) =>
    {
      'id': ?entry?.id,
      'title': event.title,
      'allDay': event.allDay,
      if (event.allDay) ...{
        'start': _day(event.start),
        'through': _day(event.lastDay),
      } else ...{
        'start': event.start.toIso8601String(),
        'end': event.end.toIso8601String(),
      },
      'tags': event.tags,
      'location': ?event.location,
      'description': ?event.description,
      'editable': ?entry?.editable,
    };

typedef _Open = ({CalendarClient client, CalendarInfo calendar});

abstract class _CalendarCommand extends _Command {
  _CalendarCommand(super.context, {bool choosesCalendar = true}) {
    argParser
      ..addOption('account', help: 'Label, login, mailbox, or ID.')
      ..addOption(
        'env-file',
        help: 'Use this account once without saving it. $_environmentHelp',
      );
    if (choosesCalendar) {
      argParser.addOption(
        'calendar',
        help: 'Calendar name or ID. Defaults to the primary calendar.',
      );
    }
  }

  late final Future<Account> _account = () async {
    final path = option('env-file');
    return path != null
        ? _accountFromFile(path)
        : (await context.catalog).find(option('account'));
  }();

  /// Adds the accompanying tags that the account asks for. An account from a
  /// file has no settings.
  Future<List<CalendarDraft>> _withTagRules(List<CalendarDraft> drafts) async {
    if (option('env-file') != null) return drafts;
    final rules = await (await context.catalog).tagRules(await _account);
    return [
      for (final draft in drafts)
        draft.copyWith(
          tags: {
            ...draft.tags,
            for (final tag in draft.tags) ...?rules[tag],
          }.toList(),
        ),
    ];
  }

  Future<T> connected<T>(Future<T> Function(CalendarClient) action) async {
    final client = context.connect(await _account);
    try {
      return await action(client);
    } finally {
      client.close();
    }
  }

  Future<T> open<T>(Future<T> Function(_Open) action) => connected((
    client,
  ) async {
    final calendars = await client.calendars();
    final wanted = option('calendar');
    final found = wanted == null
        ? calendars.take(1).toList()
        : calendars
              .where(
                (row) =>
                    row.id == wanted ||
                    row.name.toLowerCase() == wanted.toLowerCase(),
              )
              .toList();
    if (found.length != 1) {
      throw CliException(
        found.isEmpty
            ? 'The calendar was not found.'
            : 'Several calendars are named "$wanted". Use the ID.',
      );
    }
    return action((client: client, calendar: found.single));
  });

  void addRange({required String to}) => argParser
    ..addOption('from', help: 'First day (YYYY-MM-DD). Defaults to today.')
    ..addOption('to', help: 'Last day (YYYY-MM-DD). Defaults to $to.');

  DateTime day(String name, DateTime fallback) {
    final value = option(name);
    if (value == null) return fallback;
    return parseDay(value) ??
        usageException('--$name needs a valid YYYY-MM-DD date.');
  }

  DateTime get today {
    final value = context.now();
    return DateTime.utc(value.year, value.month, value.day);
  }

  ({DateTime from, DateTime to}) range(DateTime Function(DateTime) end) {
    final from = day('from', today);
    final to = day('to', end(from));
    if (to.isBefore(from)) usageException('--to is before --from.');
    return (from: from, to: to);
  }

  /// Reads events that overlap the inclusive civil-date range.
  Future<List<CalendarEntry>> read(
    _Open target,
    DateTime from,
    DateTime to,
  ) async {
    final start = DateTime(from.year, from.month, from.day).toUtc();
    final end = DateTime(to.year, to.month, to.day + 1).toUtc();
    final entries = await target.client.events(target.calendar, start, end);
    return [
      for (final entry in entries)
        if (entry.event.allDay
            ? !entry.event.start.isAfter(to) && entry.event.end.isAfter(from)
            : entry.event.start.isBefore(end) && entry.event.end.isAfter(start))
          entry,
    ];
  }

  void addDryRun() => argParser.addFlag(
    'dry-run',
    negatable: false,
    help: 'Show the entries without writing them.',
  );

  /// Creates the drafts that are not in the calendar yet.
  Future<void> addAll(List<CalendarDraft> wanted) async {
    if (wanted.isEmpty) throw const CliException('There is nothing to add.');
    final drafts = await _withTagRules(wanted);
    final dryRun = argResults!.flag('dry-run');
    final added = <CalendarDraft>[];
    final present = <CalendarDraft>[];
    try {
      await open((target) async {
        if (!target.calendar.canWrite) {
          throw const CliException('This calendar is read-only.');
        }
        var first = drafts.first.start;
        var last = drafts.first.end;
        for (final draft in drafts) {
          if (draft.start.isBefore(first)) first = draft.start;
          if (draft.end.isAfter(last)) last = draft.end;
        }
        final existing = [
          for (final entry in await read(target, first, last)) entry.event,
        ];
        for (final draft in drafts) {
          if (existing.any(draft.sameSlot)) {
            present.add(draft);
            continue;
          }
          if (!dryRun) await target.client.create(target.calendar, draft);
          existing.add(draft);
          added.add(draft);
        }
      });
    } on CliException catch (error) {
      if (added.isEmpty || dryRun) rethrow;
      throw CliException(
        '$error ${added.length} of ${drafts.length} entries were added. '
        'Run the command again to add the rest.',
      );
    }
    if (asJson) {
      return context.json({
        'dryRun': dryRun,
        'added': [for (final event in added) _eventJson(event)],
        'alreadyPresent': [for (final event in present) _eventJson(event)],
      });
    }
    for (final event in added) {
      context.out.writeln('${dryRun ? 'Would add' : 'Added'}  ${_line(event)}');
    }
    context.out.writeln(
      '${added.length} ${dryRun ? 'to add' : 'added'}, '
      '${present.length} already present.',
    );
  }
}

final class _Calendars extends _CalendarCommand {
  _Calendars(super.context) : super(choosesCalendar: false);
  @override
  final name = 'calendars';
  @override
  final description = 'List the calendars of an account.';

  @override
  Future<void> run() async {
    final rows = await connected((client) => client.calendars());
    if (asJson) {
      return context.json([
        for (final row in rows)
          {'id': row.id, 'name': row.name, 'canWrite': row.canWrite},
      ]);
    }
    for (final row in rows) {
      context.out.writeln('${row.name}${row.canWrite ? '' : '  (read-only)'}');
    }
  }
}

final class _Tags extends _CalendarCommand {
  _Tags(super.context) {
    addRange(to: 'one year after --from');
  }
  @override
  final name = 'tags';
  @override
  final description =
      'List the tags of an account and those used by events in the range.';

  @override
  Future<void> run() async {
    final (:from, :to) = range(
      (from) => DateTime.utc(from.year + 1, from.month, from.day),
    );
    final tags = await open(
      (target) async => {
        ...await target.client.tags(),
        for (final entry in await read(target, from, to)) ...entry.event.tags,
      },
    );
    if (asJson) return context.json(tags.toList());
    tags.forEach(context.out.writeln);
  }
}

mixin _Filters on _CalendarCommand {
  void addFilters() {
    argParser
      ..addMultiOption('tag', help: 'Only events with this category.')
      ..addOption('title', help: 'Only events with exactly this title.')
      ..addOption('id', help: 'Only the event with this ID.');
    addRange(to: 'one year after --from');
  }

  bool get filtered =>
      argResults!.multiOption('tag').isNotEmpty ||
      option('title') != null ||
      option('id') != null;

  Future<List<CalendarEntry>> find(_Open target) async {
    final (:from, :to) = range(
      (from) => DateTime.utc(from.year + 1, from.month, from.day),
    );
    final tags = argResults!.multiOption('tag');
    final title = option('title');
    final id = option('id');
    return [
      for (final entry in await read(target, from, to))
        if (tags.every(entry.event.tags.contains) &&
            (title == null || entry.event.title == title) &&
            (id == null || entry.id == id))
          entry,
    ];
  }
}

final class _EventsList extends _CalendarCommand with _Filters {
  _EventsList(super.context) {
    addFilters();
  }
  @override
  final name = 'list';
  @override
  final description = 'List events, optionally by tag.';

  @override
  Future<void> run() async {
    final entries = await open(find);
    if (asJson) {
      return context.json([
        for (final entry in entries) _eventJson(entry.event, entry),
      ]);
    }
    for (final entry in entries) {
      context.out.writeln(_line(entry.event));
    }
  }
}

mixin _EventFields on _CalendarCommand {
  void addFields() => argParser
    ..addOption('title')
    ..addOption('date', help: 'First day of an all-day event (YYYY-MM-DD).')
    ..addOption('through', help: 'Last day of an all-day event.')
    ..addOption('start', help: 'Local start time (YYYY-MM-DDTHH:MM).')
    ..addOption('end', help: 'Local end time (YYYY-MM-DDTHH:MM).')
    ..addMultiOption(
      'tag',
      help: 'Category. Repeat it or separate with commas.',
    )
    ..addOption('location')
    ..addOption('description');

  DateTime _instant(String name) {
    final value = option(name)!;
    final time = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d$').hasMatch(value)
        ? DateTime.tryParse(value)
        : null;
    // DateTime normalizes impossible values and skipped daylight-saving times.
    if (time == null || !time.toIso8601String().startsWith(value)) {
      usageException('--$name needs a valid local YYYY-MM-DDTHH:MM time.');
    }
    return time.toUtc();
  }

  /// Null when no date option was given.
  ({DateTime start, DateTime end, bool allDay})? get bounds {
    final allDay = option('date') != null || option('through') != null;
    final timed = option('start') != null || option('end') != null;
    if (!allDay && !timed) return null;
    if (allDay && timed) {
      usageException('Use --date/--through or --start/--end, not both.');
    }
    if (allDay) {
      required('date');
      final first = day('date', today);
      final last = day('through', first);
      if (last.isBefore(first)) usageException('--through is before --date.');
      return (
        start: first,
        end: DateTime.utc(last.year, last.month, last.day + 1),
        allDay: true,
      );
    }
    required('start');
    required('end');
    final start = _instant('start');
    final end = _instant('end');
    if (!end.isAfter(start)) usageException('--end must be after --start.');
    return (start: start, end: end, allDay: false);
  }

  List<String> get tags => {
    for (final tag in argResults!.multiOption('tag'))
      if (tag.trim().isNotEmpty) tag.trim(),
  }.toList();
}

final class _EventsAdd extends _CalendarCommand with _EventFields {
  _EventsAdd(super.context) {
    addFields();
    addDryRun();
  }
  @override
  final name = 'add';
  @override
  final description = 'Add an event. An identical event is not added twice.';

  @override
  Future<void> run() async {
    final title = required('title').trim();
    final when = bounds ?? usageException('Set --date, or --start and --end.');
    await addAll([
      CalendarDraft(
        title: title,
        start: when.start,
        end: when.end,
        allDay: when.allDay,
        tags: tags,
        location: option('location'),
        description: option('description'),
      ),
    ]);
  }
}

final class _EventsEdit extends _CalendarCommand with _EventFields {
  _EventsEdit(super.context) {
    addFields();
    argParser
      ..addOption('id', help: 'Event ID from "calendar list --json".')
      ..addOption('on', help: 'A day on which the event takes place.');
  }
  @override
  final name = 'edit';
  @override
  final description = 'Change the given fields of one event.';

  @override
  Future<void> run() async {
    final id = required('id');
    required('on');
    final on = day('on', today);
    final when = bounds;
    await open((target) async {
      final entries = await read(target, on, on);
      final entry = entries.where((row) => row.id == id).firstOrNull;
      if (entry == null) throw const CliException('The event was not found.');
      if (!entry.editable) {
        throw const CliException('This event cannot be edited.');
      }
      await target.client.update(
        target.calendar,
        entry,
        entry.event.copyWith(
          title: option('title'),
          start: when?.start,
          end: when?.end,
          allDay: when?.allDay,
          tags: argResults!.wasParsed('tag') ? tags : null,
          location: option('location'),
          description: option('description'),
        ),
      );
    });
    if (asJson) return context.json({'updated': id});
    context.out.writeln('Updated the event.');
  }
}

final class _EventsDelete extends _CalendarCommand with _Filters {
  _EventsDelete(super.context) {
    addFilters();
    argParser
      ..addOption(
        'expect-revision',
        help: 'Only delete the exact set from a previous JSON preview.',
      )
      ..addFlag(
        'yes',
        abbr: 'y',
        negatable: false,
        help: 'Delete the listed events. Without it they are only shown.',
      );
  }
  @override
  final name = 'delete';
  @override
  final description = 'Delete events by tag, title, or ID.';

  @override
  Future<void> run() async {
    if (!filtered) usageException('Set --tag, --title, or --id.');
    final confirmed = argResults!.flag('yes');
    final removed = <CalendarEntry>[];
    late final String revision;
    await open((target) async {
      removed.addAll((await find(target)).where((entry) => entry.editable));
      final ordered = [...removed]..sort((a, b) => a.id.compareTo(b.id));
      revision =
          'sha256:${sha256.convert(utf8.encode(jsonEncode({
            'calendar': target.calendar.id,
            'events': [
              for (final entry in ordered) {
                  ..._eventJson(entry.event, entry),
                  'tags': [...entry.event.tags]..sort(),
                },
            ],
          })))}';
      final expected = option('expect-revision');
      if (expected != null && expected != revision) {
        throw const CliException(
          'The calendar matches changed. Review a new preview.',
        );
      }
      if (confirmed) {
        for (final entry in removed) {
          await target.client.delete(target.calendar, entry);
        }
      }
    });
    if (asJson) {
      return context.json({
        'deleted': confirmed,
        'revision': revision,
        'events': [for (final entry in removed) _eventJson(entry.event, entry)],
      });
    }
    for (final entry in removed) {
      context.out.writeln(
        '${confirmed ? 'Deleted' : 'Would delete'}  ${_line(entry.event)}',
      );
    }
    context.out.writeln(
      confirmed
          ? '${removed.length} deleted.'
          : '${removed.length} match. Add --yes to delete them.',
    );
  }
}

final class _EventsImport extends _CalendarCommand {
  _EventsImport(super.context) {
    argParser
      ..addMultiOption('tag', help: 'Category added to every event.')
      ..addOption(
        'from',
        help: 'Add repeating events from this day. Defaults to today.',
      )
      ..addOption(
        'until',
        help: 'Add repeating events through this day. Defaults to 2 years.',
      );
    addDryRun();
  }
  @override
  final name = 'import';
  @override
  final description =
      'Add the events of an iCalendar (.ics) file. '
      'Repeating events are added as single entries.';
  @override
  String get invocation => 'crispoffice calendar import <file.ics>';

  @override
  Future<void> run() async {
    final from = day('from', today);
    final until = day(
      'until',
      DateTime.utc(from.year + 2, from.month, from.day),
    );
    if (until.isBefore(from)) usageException('--until is before --from.');
    final (:events, :cut) = readIcs(
      await File(onlyArgument).readAsString(),
      from: from,
      until: until,
    );
    if (events.length > 2000) {
      throw CliException(
        'The file has ${events.length} entries. Choose a shorter range with '
        '--from and --until.',
      );
    }
    final extra = argResults!.multiOption('tag');
    await addAll([
      for (final event in events)
        event.copyWith(tags: {...event.tags, ...extra}.toList()),
    ]);
    if (asJson || cut.isEmpty) return;
    context.out.writeln(
      'These events repeat beyond ${_day(until)}: ${cut.join(', ')}.',
    );
  }
}

/// Writes all drafts as one iCalendar file.
String encodeCalendar(List<CalendarDraft> drafts, DateTime timestamp) {
  final buffer = StringBuffer(
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//CrispOffice//CLI//EN\r\n',
  );
  for (final (index, draft) in drafts.indexed) {
    final source = CalDavEventDocument.create(
      uid: 'export-${timestamp.microsecondsSinceEpoch}-$index@crispoffice',
      fields: calDavFields(draft),
      timestamp: timestamp,
    );
    final start = source.indexOf('BEGIN:VEVENT');
    buffer.write(source.substring(start, source.lastIndexOf('END:VCALENDAR')));
  }
  buffer.write('END:VCALENDAR\r\n');
  return buffer.toString();
}

final class _EventsExport extends _CalendarCommand with _Filters {
  _EventsExport(super.context) {
    addFilters();
  }
  @override
  final name = 'export';
  @override
  final description = 'Write events to an iCalendar (.ics) file.';
  @override
  String get invocation => 'crispoffice calendar export <file.ics>';

  @override
  Future<void> run() async {
    final path = onlyArgument;
    if (await File(path).exists()) {
      throw CliException('$path already exists.');
    }
    final events = [
      for (final entry in await open(find))
        if (entry.event.end.isAfter(entry.event.start)) entry.event,
    ];
    await File(
      path,
    ).writeAsString(encodeCalendar(events, context.now().toUtc()));
    if (asJson) return context.json({'exported': events.length, 'file': path});
    context.out.writeln('Exported ${events.length} events.');
  }
}

final class _Holidays extends _CalendarCommand {
  _Holidays(super.context) {
    argParser
      ..addMultiOption(
        'set',
        allowed: [for (final set in HolidaySet.values) set.name],
        defaultsTo: [for (final set in HolidaySet.values) set.name],
        allowedHelp: {
          'public': 'Statutory holidays in Baden-Württemberg [Feiertag]',
          'school':
              'School holidays in Baden-Württemberg until '
              '${_day(schoolDataEnd)} [Schulferien]',
          'university':
              'Lecture-free periods in Tübingen until '
              '${_day(tuebingenDataEnd)} [Semesterferien]',
        },
      )
      ..addMultiOption('tag', help: 'Extra category for every entry.');
    addRange(to: '31 December of the next year');
    addDryRun();
  }
  @override
  final name = 'holidays';
  @override
  final description =
      'Add public, school, and university holidays for Baden-Württemberg.';

  @override
  Future<void> run() async {
    final (:from, :to) = range((from) => DateTime.utc(from.year + 1, 12, 31));
    final sets = {
      for (final name in argResults!.multiOption('set'))
        HolidaySet.values.byName(name),
    };
    final extra = argResults!.multiOption('tag');
    await addAll([
      for (final entry in holidaysBetween(from, to, sets))
        entry.copyWith(tags: {...entry.tags, ...extra}.toList()),
    ]);
    if (asJson) return;
    for (final (set, end, label) in [
      (HolidaySet.school, schoolDataEnd, 'School holidays'),
      (HolidaySet.university, tuebingenDataEnd, 'Tübingen semester dates'),
    ]) {
      if (sets.contains(set) && to.isAfter(end)) {
        context.out.writeln('$label are only published until ${_day(end)}.');
      }
    }
  }
}
