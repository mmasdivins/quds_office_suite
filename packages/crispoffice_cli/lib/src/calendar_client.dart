import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_caldav/quds_tasks_caldav_native.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'accounts.dart';
import 'mail_contacts_client.dart';
import 'secret_store.dart';

/// Event content. [end] is exclusive. All-day bounds are civil dates at
/// midnight UTC; timed bounds are instants in UTC.
final class CalendarDraft {
  const CalendarDraft({
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.tags = const [],
    this.location,
    this.description,
  });

  /// An all-day entry from [first] through [last].
  factory CalendarDraft.days(
    String title,
    DateTime first,
    DateTime last, {
    List<String> tags = const [],
    String? location,
    String? description,
  }) => CalendarDraft(
    title: title,
    start: DateTime.utc(first.year, first.month, first.day),
    end: DateTime.utc(last.year, last.month, last.day + 1),
    allDay: true,
    tags: tags,
    location: location,
    description: description,
  );

  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final List<String> tags;
  final String? location;
  final String? description;

  DateTime get lastDay => DateTime.utc(end.year, end.month, end.day - 1);

  /// Entries with the same title and dates count as the same event.
  bool sameSlot(CalendarDraft other) =>
      title == other.title &&
      allDay == other.allDay &&
      start == other.start &&
      end == other.end;

  CalendarDraft copyWith({
    String? title,
    DateTime? start,
    DateTime? end,
    bool? allDay,
    List<String>? tags,
    String? location,
    String? description,
  }) => CalendarDraft(
    title: title ?? this.title,
    start: start ?? this.start,
    end: end ?? this.end,
    allDay: allDay ?? this.allDay,
    tags: tags ?? this.tags,
    location: location ?? this.location,
    description: description ?? this.description,
  );
}

/// An event read from the server.
final class CalendarEntry {
  const CalendarEntry(
    this.id,
    this.event, {
    required this.editable,
    this.source,
  });
  final String id;
  final CalendarDraft event;
  final bool editable;

  /// Provider object that carries the revision for a later write.
  final Object? source;
}

typedef CalendarInfo = ({String id, String name, bool canWrite});

abstract interface class CalendarClient {
  Future<List<CalendarInfo>> calendars();

  /// Tags that the account offers. Events can have others.
  Future<List<String>> tags();

  /// Events overlapping the range. Any length is allowed.
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  );
  Future<void> create(CalendarInfo calendar, CalendarDraft draft);
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  );
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry);
  void close();
}

/// [allowLoopbackHttp] permits an unencrypted server on this computer.
CalendarClient openCalendarClient(
  Account account, {
  bool allowLoopbackHttp = false,
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
}) => switch (account.provider) {
  'ews' => _EwsClient(account),
  'caldav' => _CalDavClient(account, allowLoopbackHttp: allowLoopbackHttp),
  'graph' || 'google' || 'jmap' => _CloudCalendarClient(
    account,
    refreshToken: refreshToken,
    saveRefreshToken: saveRefreshToken ?? (_) async {},
  ),
  final other => throw CliException('$other accounts have no calendar.'),
};

final class _CloudCalendarClient implements CalendarClient {
  _CloudCalendarClient(
    Account account, {
    required String? refreshToken,
    required Future<void> Function(String) saveRefreshToken,
  }) {
    final opened = openCloudCalendarReader(
      account,
      refreshToken: refreshToken,
      saveRefreshToken: saveRefreshToken,
    );
    _reader = opened.reader;
    _session = opened.session;
    _close = opened.close;
  }

  late final EwsCalendarWriter _reader;
  late final MailAccountSession _session;
  late final void Function() _close;
  final _ids = <String, TaskListId>{};

  @override
  Future<List<CalendarInfo>> calendars() async {
    final found = _value(await _reader.calendars(_session.begin()));
    return [
      for (final row in found)
        (
          id: (_ids[row.id.value] = row.id).value,
          name: row.name,
          canWrite: true,
        ),
    ];
  }

  @override
  Future<List<String>> tags() async => const [];

  @override
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  ) => _windows(start, end, (from, to) async {
    final events = _value(
      await _reader.agenda(
        _ids[calendar.id]!,
        start: from,
        end: to,
        lease: _session.begin(),
      ),
    );
    return [
      for (final event in events)
        CalendarEntry(
          event.id,
          CalendarDraft(
            title: event.title,
            start: event.allDayStart ?? event.start,
            end: event.allDayEnd ?? event.end,
            allDay: event.allDayStart != null,
            tags: event.categories,
            location: event.location,
            description: event.description,
          ),
          editable: true,
          source: event,
        ),
    ];
  });

  EwsAppointmentFields _fields(CalendarDraft draft) => (
    title: draft.title,
    start: draft.start,
    end: draft.end,
    location: draft.location,
    description: draft.description,
    allDay: draft.allDay,
  );

  @override
  Future<void> create(CalendarInfo calendar, CalendarDraft draft) async {
    final writer = _reader;
    if (writer is EwsCalendarCategoryWriter) {
      _value(
        await writer.createAppointment(
          _ids[calendar.id]!,
          _fields(draft),
          _session.begin(),
          categories: draft.tags,
        ),
        write: true,
      );
    } else {
      _value(
        await writer.createAppointment(
          _ids[calendar.id]!,
          _fields(draft),
          _session.begin(),
        ),
        write: true,
      );
    }
  }

  @override
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  ) async {
    final writer = _reader;
    final observed = entry.source! as EwsCalendarEvent;
    if (writer is EwsCalendarCategoryWriter) {
      _value(
        await writer.updateAppointment(
          _ids[calendar.id]!,
          observed,
          _fields(draft),
          _session.begin(),
          categories: draft.tags,
        ),
        write: true,
      );
    } else {
      _value(
        await writer.updateAppointment(
          _ids[calendar.id]!,
          observed,
          _fields(draft),
          _session.begin(),
        ),
        write: true,
      );
    }
  }

  @override
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry) async {
    _value(
      await _reader.deleteAppointment(
        _ids[calendar.id]!,
        entry.source! as EwsCalendarEvent,
        _session.begin(),
      ),
      write: true,
    );
  }

  @override
  void close() => _close();
}

T _value<T>(TaskResult<T> result, {bool write = false}) {
  switch (result) {
    case TaskSuccess(:final value):
      return value;
    case TaskFailure(:final problem):
      final text = switch (problem.code) {
        TaskProblemCode.authenticationRequired =>
          'The server rejected the sign-in.',
        TaskProblemCode.permissionDenied =>
          'The server denied access to this calendar.',
        TaskProblemCode.unavailable => 'The server could not be reached.',
        TaskProblemCode.conflict => 'The event changed on the server.',
        TaskProblemCode.invalidInput => 'The request is invalid.',
        final code => 'The calendar operation failed (${code.name}).',
      };
      throw CliException(
        write && problem.mutationMayHaveOccurred != false
            ? '$text The change may still have been applied; check the calendar.'
            : text,
      );
  }
}

/// Calls [read] for windows the providers accept (at most 45 days).
Future<List<CalendarEntry>> _windows(
  DateTime start,
  DateTime end,
  Future<List<CalendarEntry>> Function(DateTime, DateTime) read,
) async {
  final found = <String, CalendarEntry>{};
  for (var from = start; from.isBefore(end);) {
    final next = from.add(const Duration(days: 45));
    final to = next.isBefore(end) ? next : end;
    for (final entry in await read(from, to)) {
      found.putIfAbsent(entry.id, () => entry);
    }
    from = to;
  }
  return found.values.toList()
    ..sort((a, b) => a.event.start.compareTo(b.event.start));
}

final class _EwsClient implements CalendarClient {
  _EwsClient(Account account) {
    final mail = MailAccountId(
      account.id,
      profile: MailProfileId('calendar', hostId: 'crispoffice'),
    );
    final reference = MailCredentialReference(
      account: mail,
      key: 'ews-calendar',
    );
    _session = MailAccountSession(mail);
    final MailEwsConfiguration configuration;
    try {
      configuration = cliEwsConfiguration(
        account,
        mailAccount: mail,
        credential: reference,
      );
    } on Object {
      throw const CliException(
        'The Exchange address, login, or mailbox is invalid.',
      );
    }
    _reader =
        createEwsCalendarReader(
              account: TaskAccountId(account.id, provider: 'ews'),
              configuration: configuration,
              credentialStore: _Password(reference, account.secret),
              enableDeletes: true,
            )
            as EwsCalendarCategoryWriter;
  }

  late final MailAccountSession _session;
  late final EwsCalendarCategoryWriter _reader;
  final _ids = <String, TaskListId>{};

  @override
  Future<List<CalendarInfo>> calendars() async {
    final found = _value(await _reader.calendars(_session.begin()));
    return [
      for (final row in found)
        (
          id: (_ids[row.id.value] = row.id).value,
          name: row.name,
          canWrite: true,
        ),
    ];
  }

  @override
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  ) => _windows(start, end, (from, to) async {
    final events = _value(
      await _reader.agenda(
        _ids[calendar.id]!,
        start: from,
        end: to,
        lease: _session.begin(),
      ),
    );
    return [
      for (final event in events)
        CalendarEntry(
          event.id,
          CalendarDraft(
            title: event.title,
            start: event.allDayStart ?? event.start,
            end: event.allDayEnd ?? event.end,
            allDay: event.allDayStart != null,
            tags: event.categories,
            location: event.location,
            description: event.description,
          ),
          editable: event.appointmentRevision != null,
          source: event,
        ),
    ];
  });

  @override
  Future<List<String>> tags() async => [
    for (final category in _value(
      await (_reader as EwsCategoryListReader).categoryList(_session.begin()),
    ))
      category.name,
  ];

  EwsAppointmentFields _fields(CalendarDraft draft) {
    // Exchange stores instants. An all-day event starts at local midnight.
    DateTime instant(DateTime value) => draft.allDay
        ? DateTime(value.year, value.month, value.day).toUtc()
        : value;
    return (
      title: draft.title,
      start: instant(draft.start),
      end: instant(draft.end),
      location: draft.location,
      description: draft.description,
      allDay: draft.allDay,
    );
  }

  @override
  Future<void> create(CalendarInfo calendar, CalendarDraft draft) async {
    _value(
      await _reader.createAppointment(
        _ids[calendar.id]!,
        _fields(draft),
        _session.begin(),
        categories: draft.tags,
      ),
      write: true,
    );
  }

  @override
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  ) async {
    final id = _ids[calendar.id]!;
    final current = _value(
      await _reader.openAppointment(
        id,
        entry.source! as EwsCalendarEvent,
        _session.begin(),
      ),
    );
    final wanted = _fields(
      // The agenda omits the body, so an unchanged one comes from the server.
      draft.description == null
          ? draft.copyWith(description: current.description)
          : draft,
    );
    final sameTime =
        draft.start == entry.event.start &&
        draft.end == entry.event.end &&
        draft.allDay == entry.event.allDay;
    _value(
      await _reader.updateAppointment(
        id,
        current,
        sameTime
            ? (
                title: wanted.title,
                start: current.start,
                end: current.end,
                location: wanted.location,
                description: wanted.description,
                allDay: wanted.allDay,
              )
            : wanted,
        _session.begin(),
        categories: draft.tags,
      ),
      write: true,
    );
  }

  @override
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry) async {
    _value(
      await _reader.deleteAppointment(
        _ids[calendar.id]!,
        entry.source! as EwsCalendarEvent,
        _session.begin(),
      ),
      write: true,
    );
  }

  @override
  void close() => _session.dispose();
}

final class _Password implements MailCredentialStore {
  const _Password(this.reference, this.secret);
  final MailCredentialReference reference;
  final String? secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference request,
  ) async => MailSuccess(
    secret == null ||
            request.account != reference.account ||
            request.key != reference.key
        ? null
        : MailCredentialRecord(
            reference: reference,
            opaqueData: MailBytes(Uint8List.fromList(utf8.encode(secret!))),
          ),
  );

  static const _unsupported = MailFailure<MailUnit>(
    MailProblem(MailProblemCode.unsupported),
  );

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      _unsupported;

  @override
  Future<MailResult<MailUnit>> delete(MailCredentialReference request) async =>
      _unsupported;

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      _unsupported;
}

/// Converts between drafts and iCalendar fields.
CalDavEventFields calDavFields(CalendarDraft draft) {
  CalDavDateValue date(DateTime value) => CalDavDateValue.fromTaskDate(
    draft.allDay
        ? TaskDate(value.year, value.month, value.day)
        : TaskDateTime(
            value.toUtc().toIso8601String().split('.').first,
            timeZone: 'UTC',
          ),
  );
  return CalDavEventFields(
    title: draft.title,
    start: date(draft.start),
    end: date(draft.end),
    location: draft.location,
    description: draft.description,
    categories: draft.tags,
  );
}

CalendarDraft draftFromCalDav(CalDavEvent event) {
  DateTime date(CalDavDateValue value) {
    final (year, month, day) = (
      int.parse(value.value.substring(0, 4)),
      int.parse(value.value.substring(4, 6)),
      int.parse(value.value.substring(6, 8)),
    );
    if (value.kind == CalDavDateKind.date) {
      return DateTime.utc(year, month, day);
    }
    final (hour, minute, second) = (
      int.parse(value.value.substring(9, 11)),
      int.parse(value.value.substring(11, 13)),
      int.parse(value.value.substring(13, 15)),
    );
    // A named zone needs its VTIMEZONE rules. This machine's zone is used,
    // which is exact for events created in the same zone.
    return value.kind == CalDavDateKind.utc
        ? DateTime.utc(year, month, day, hour, minute, second)
        : DateTime(year, month, day, hour, minute, second).toUtc();
  }

  final allDay = event.start.kind == CalDavDateKind.date;
  final start = date(event.start);
  return CalendarDraft(
    title: event.title,
    start: start,
    end: event.end == null
        ? (allDay ? start.add(const Duration(days: 1)) : start)
        : date(event.end!),
    allDay: allDay,
    tags: event.categories,
    location: event.location,
    description: event.description,
  );
}

const davProfiles = [
  CalDavServerProfile.generic,
  CalDavServerProfile.mailboxOrg,
  CalDavServerProfile.openXchange,
  CalDavServerProfile.nextcloud,
  CalDavServerProfile.owncloud,
];

final class _CalDavClient implements CalendarClient {
  _CalDavClient(Account account, {required bool allowLoopbackHttp}) {
    _provider = CalDavCalendarProvider(
      account: TaskAccountId(account.id, provider: 'caldav'),
      settings: CalDavConnectionSettings(
        profile: davProfiles.firstWhere(
          (profile) => profile.id == account.record['davProfile'],
          orElse: () => CalDavServerProfile.generic,
        ),
        username: account.login,
        discoveryUrl: Uri.parse(account.url),
        allowLoopbackHttp: allowLoopbackHttp,
      ),
      client: _http,
      appPassword: () async => account.secret,
    );
  }

  final _http = createNativeCalDavClient();
  late final CalDavCalendarProvider _provider;
  final _calendars = <String, CalDavCalendar>{};

  // CalDAV has no list of categories.
  @override
  Future<List<String>> tags() async => const [];

  @override
  Future<List<CalendarInfo>> calendars() async => [
    for (final row in _value(await _provider.discoverCalendars()))
      () {
        _calendars['${row.url}'] = row;
        return (id: '${row.url}', name: row.name, canWrite: row.canCreate);
      }(),
  ];

  @override
  Future<List<CalendarEntry>> events(
    CalendarInfo calendar,
    DateTime start,
    DateTime end,
  ) => _windows(start, end, (from, to) async {
    final target = _calendars[calendar.id]!;
    final agenda = _value(await _provider.agenda(target, start: from, end: to));
    return [
      for (final event in agenda.events)
        CalendarEntry(
          [event.uid, ?event.recurrenceId?.value].join('#'),
          draftFromCalDav(event),
          editable: _provider.hasEventRevision(target, event),
          source: event,
        ),
    ];
  });

  @override
  Future<void> create(CalendarInfo calendar, CalendarDraft draft) async {
    final random = Random.secure();
    _value(
      await _provider.createEvent(
        _calendars[calendar.id]!,
        operationId: List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join(),
        fields: calDavFields(draft),
        timestamp: DateTime.now().toUtc(),
      ),
      write: true,
    );
  }

  Future<CalDavEditableEvent> _open(
    CalendarInfo calendar,
    CalendarEntry entry,
  ) async => _value(
    await _provider.openEvent(
      _calendars[calendar.id]!,
      entry.source! as CalDavEvent,
    ),
  );

  @override
  Future<void> update(
    CalendarInfo calendar,
    CalendarEntry entry,
    CalendarDraft draft,
  ) async => _value(
    await _provider.updateEvent(
      await _open(calendar, entry),
      fields: calDavFields(draft),
      timestamp: DateTime.now().toUtc(),
    ),
    write: true,
  );

  @override
  Future<void> delete(CalendarInfo calendar, CalendarEntry entry) async =>
      _value(
        await _provider.deleteEvent(await _open(calendar, entry)),
        write: true,
      );

  @override
  void close() => _http.close();
}
