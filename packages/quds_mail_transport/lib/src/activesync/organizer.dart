import 'dart:math';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../ews/calendar.dart';
import '../ews/contacts.dart';
import '../ews/notes.dart';
import '../ews/tasks.dart';
import 'client.dart';
import 'mail.dart';
import 'wbxml.dart';

final class ActiveSyncCalendarReader
    implements
        EwsCalendarCategoryWriter,
        EwsCategoryListReader,
        EwsCalendarMeetingResponder {
  ActiveSyncCalendarReader(
    this.account,
    this.transport, {
    this.canDeleteAppointments = false,
  });

  final TaskAccountId account;
  final EasTransport transport;
  @override
  final bool canDeleteAppointments;
  final _seenCategories = <String>{};
  final _snapshots = <String, EasSnapshotCache>{};

  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(MailOperationLease lease) =>
      _tasksResult(
        () => transport.run(
          lease,
          (session) async => [
            for (final folder in await session.folders())
              if (folder.type == 8 || folder.type == 13)
                EwsCalendar(
                  id: TaskListId(folder.id, account: account),
                  name: folder.name,
                ),
          ],
        ),
      );

  @override
  Future<TaskResult<List<EwsCategory>>> categoryList(
    MailOperationLease lease,
  ) => _tasksResult(() async {
    lease.checkCurrent();
    final names = _seenCategories.toList()..sort();
    return [for (final name in names) (name: name, color: null)];
  });

  @override
  Future<TaskResult<List<EwsCalendarEvent>>> agenda(
    TaskListId calendar, {
    required DateTime start,
    required DateTime end,
    required MailOperationLease lease,
  }) => _tasksResult(() {
    if (calendar.account != account || !end.isAfter(start)) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      // The server can bound the history sent to the client. A 28-day month
      // is conservative so the filter always covers the requested start date.
      final now = DateTime.now();
      final filter = switch (now.difference(start).inDays) {
        < 14 => 4,
        < 28 => 5,
        < 84 => 6,
        < 168 => 7,
        _ => null,
      };
      final items = await session.incrementalSnapshot(
        calendar.value,
        cache: _snapshots.putIfAbsent(calendar.value, EasSnapshotCache.new),
        filterType: filter,
      );
      final events = <EwsCalendarEvent>[];
      for (final item in items.entries) {
        events.addAll(_expandEvent(item.key, item.value, start, end));
      }
      events.sort((first, second) => first.start.compareTo(second.start));
      return events;
    });
  });

  List<String> _categories(EasElement data) {
    final container = data.child(0x40e);
    if (container == null) return const [];
    final result = <String>[];
    for (final child in container.children) {
      if (child.tag != 0x40f) continue;
      final value = child.content == null
          ? null
          : EasElement(0, [child]).text(0x40f)?.trim();
      if (value != null && value.isNotEmpty) {
        result.add(value);
        _seenCategories.add(value);
      }
    }
    return result;
  }

  List<EwsCalendarEvent> _expandEvent(
    String id,
    EasElement data,
    DateTime from,
    DateTime to,
  ) {
    final allDay = data.text(0x406) == '1';
    final start = _calendarDate(data.text(0x427), allDay: allDay);
    final end = _calendarDate(data.text(0x412), allDay: allDay);
    if (start == null || end == null || end.isBefore(start)) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    final title = data.text(0x426) ?? '';
    final location = data.child(0x1120)?.text(0x1110) ?? data.text(0x417);
    final description = data.child(0x110a)?.text(0x110b);
    final categories = _categories(data);
    final meetingStatus = int.tryParse(data.text(0x418) ?? '') ?? 0;
    final isMeeting = meetingStatus != 0;
    // Organizer copy has bit 1 clear (0 = non-meeting, 1 = organizer meeting).
    final isOrganizer = (meetingStatus & 2) == 0;
    final recurrence = data.child(0x41b);

    if (recurrence == null) {
      final visibleStart = allDay ? _localMidnight(start) : start;
      final visibleEnd = allDay ? _localMidnight(end) : end;
      if (!visibleStart.isBefore(to) || !visibleEnd.isAfter(from)) {
        return const [];
      }
      return [
        EwsCalendarEvent(
          id: id,
          title: title,
          start: start,
          end: end,
          location: location,
          description: description,
          categories: categories,
          allDayStart: allDay ? start : null,
          allDayEnd: allDay ? end : null,
          appointmentRevision: isOrganizer ? id : null,
          isRecurring: false,
          isMeeting: isMeeting,
        ),
      ];
    }

    // Parse recurrence exceptions (Calendar:Exceptions 0x414 -> Exception 0x413).
    final exceptions = <DateTime, EasElement>{};
    final exceptionsNode = data.child(0x414);
    if (exceptionsNode != null) {
      for (final ex in exceptionsNode.children) {
        if (ex.tag != 0x413) continue;
        final exTime = _calendarDate(ex.text(0x416), allDay: allDay);
        if (exTime != null) exceptions[exTime] = ex;
      }
    }

    final duration = end.difference(start);
    final occurrences = _generateOccurrences(
      masterStart: start,
      recurrence: recurrence,
      windowEnd: to,
      allDay: allDay,
    );

    final result = <EwsCalendarEvent>[];
    final matchedExceptions = <DateTime>{};
    for (final occStart in occurrences) {
      final ex = _matchException(exceptions, occStart, allDay);
      if (ex != null) {
        matchedExceptions.add(ex.key);
        if (ex.value.text(0x415) == '1') continue; // Deleted occurrence.
        final exAllDay = ex.value.text(0x406) == null
            ? allDay
            : ex.value.text(0x406) == '1';
        final exStart =
            _calendarDate(ex.value.text(0x427), allDay: exAllDay) ?? occStart;
        final exEnd =
            _calendarDate(ex.value.text(0x412), allDay: exAllDay) ??
            exStart.add(duration);
        final visStart = exAllDay ? _localMidnight(exStart) : exStart;
        final visEnd = exAllDay ? _localMidnight(exEnd) : exEnd;
        if (!visStart.isBefore(to) || !visEnd.isAfter(from)) continue;
        final exCats = _categories(ex.value);
        result.add(
          EwsCalendarEvent(
            id: '$id#${exStart.toIso8601String()}',
            title: ex.value.text(0x426) ?? title,
            start: exStart,
            end: exEnd,
            location:
                ex.value.child(0x1120)?.text(0x1110) ??
                ex.value.text(0x417) ??
                location,
            description: ex.value.child(0x110a)?.text(0x110b) ?? description,
            categories: exCats.isEmpty ? categories : exCats,
            allDayStart: exAllDay ? exStart : null,
            allDayEnd: exAllDay ? exEnd : null,
            isRecurring: true,
            isMeeting: isMeeting,
          ),
        );
        continue;
      }
      final occEnd = occStart.add(duration);
      final visStart = allDay ? _localMidnight(occStart) : occStart;
      final visEnd = allDay ? _localMidnight(occEnd) : occEnd;
      if (!visStart.isBefore(to) || !visEnd.isAfter(from)) continue;
      result.add(
        EwsCalendarEvent(
          id: '$id#${occStart.toIso8601String()}',
          title: title,
          start: occStart,
          end: occEnd,
          location: location,
          description: description,
          categories: categories,
          allDayStart: allDay ? occStart : null,
          allDayEnd: allDay ? occEnd : null,
          isRecurring: true,
          isMeeting: isMeeting,
        ),
      );
    }

    // Include moved exceptions whose original date was outside generated range
    // but whose rescheduled start/end falls inside [from, to].
    for (final entry in exceptions.entries) {
      if (matchedExceptions.contains(entry.key)) continue;
      final ex = entry.value;
      if (ex.text(0x415) == '1') continue;
      final exAllDay = ex.text(0x406) == null ? allDay : ex.text(0x406) == '1';
      final exStart = _calendarDate(ex.text(0x427), allDay: exAllDay);
      final exEnd = _calendarDate(ex.text(0x412), allDay: exAllDay);
      if (exStart == null || exEnd == null || exEnd.isBefore(exStart)) continue;
      final visStart = exAllDay ? _localMidnight(exStart) : exStart;
      final visEnd = exAllDay ? _localMidnight(exEnd) : exEnd;
      if (!visStart.isBefore(to) || !visEnd.isAfter(from)) continue;
      final exCats = _categories(ex);
      result.add(
        EwsCalendarEvent(
          id: '$id#${exStart.toIso8601String()}',
          title: ex.text(0x426) ?? title,
          start: exStart,
          end: exEnd,
          location:
              ex.child(0x1120)?.text(0x1110) ?? ex.text(0x417) ?? location,
          description: ex.child(0x110a)?.text(0x110b) ?? description,
          categories: exCats.isEmpty ? categories : exCats,
          allDayStart: exAllDay ? exStart : null,
          allDayEnd: exAllDay ? exEnd : null,
          isRecurring: true,
          isMeeting: isMeeting,
        ),
      );
    }

    return result;
  }

  MapEntry<DateTime, EasElement>? _matchException(
    Map<DateTime, EasElement> exceptions,
    DateTime occStart,
    bool allDay,
  ) {
    final exact = exceptions[occStart];
    if (exact != null) return MapEntry(occStart, exact);
    for (final entry in exceptions.entries) {
      if (allDay &&
          entry.key.year == occStart.year &&
          entry.key.month == occStart.month &&
          entry.key.day == occStart.day) {
        return entry;
      }
      if (!allDay && entry.key.difference(occStart).abs().inHours < 12) {
        return entry;
      }
    }
    return null;
  }

  List<DateTime> _generateOccurrences({
    required DateTime masterStart,
    required EasElement recurrence,
    required DateTime windowEnd,
    required bool allDay,
  }) {
    final type = int.tryParse(recurrence.text(0x41c) ?? '');
    if (type == null) return [masterStart];
    final interval = (int.tryParse(recurrence.text(0x41f) ?? '') ?? 1).clamp(
      1,
      999,
    );
    final until = _calendarDate(recurrence.text(0x41d), allDay: false);
    final maxCount = int.tryParse(recurrence.text(0x41e) ?? '');
    final dayOfWeekMask = int.tryParse(recurrence.text(0x420) ?? '');
    final dayOfMonth = int.tryParse(recurrence.text(0x421) ?? '');
    final weekOfMonth = int.tryParse(recurrence.text(0x422) ?? '');
    final monthOfYear = int.tryParse(recurrence.text(0x423) ?? '');

    final limitEnd = until != null && until.isBefore(windowEnd)
        ? until.add(const Duration(days: 1))
        : windowEnd.add(const Duration(days: 1));
    final result = <DateTime>[];
    const maxIterations = 2500;

    bool addIfValid(DateTime candidate) {
      if (candidate.isBefore(masterStart)) return true;
      if (until != null && candidate.isAfter(until)) return false;
      if (!candidate.isBefore(limitEnd)) return false;
      result.add(candidate);
      if (maxCount != null && result.length >= maxCount) return false;
      return result.length < maxIterations;
    }

    int easDayBit(int dartWeekday) =>
        dartWeekday == DateTime.sunday ? 1 : (1 << dartWeekday);

    switch (type) {
      case 0: // Daily
        var cur = masterStart;
        for (var i = 0; i < maxIterations; i++) {
          if (dayOfWeekMask == null ||
              (dayOfWeekMask & easDayBit(cur.weekday)) != 0) {
            if (!addIfValid(cur)) break;
          }
          cur = DateTime.utc(
            cur.year,
            cur.month,
            cur.day + (dayOfWeekMask != null ? 1 : interval),
            cur.hour,
            cur.minute,
            cur.second,
          );
          if (!cur.isBefore(limitEnd)) break;
        }
      case 1: // Weekly
        final mask = dayOfWeekMask ?? easDayBit(masterStart.weekday);
        // Start of master's week (Sunday = 0).
        final sundayOffset = masterStart.weekday % 7;
        var weekStart = DateTime.utc(
          masterStart.year,
          masterStart.month,
          masterStart.day - sundayOffset,
          masterStart.hour,
          masterStart.minute,
          masterStart.second,
        );
        var done = false;
        for (var w = 0; w < maxIterations && !done; w++) {
          for (var d = 0; d < 7; d++) {
            if ((mask & (1 << d)) == 0) continue;
            final candidate = DateTime.utc(
              weekStart.year,
              weekStart.month,
              weekStart.day + d,
              masterStart.hour,
              masterStart.minute,
              masterStart.second,
            );
            if (!addIfValid(candidate)) {
              done = true;
              break;
            }
          }
          weekStart = DateTime.utc(
            weekStart.year,
            weekStart.month,
            weekStart.day + (7 * interval),
            masterStart.hour,
            masterStart.minute,
            masterStart.second,
          );
          if (!weekStart.isBefore(limitEnd)) break;
        }
      case 2: // Monthly by day of month
        final targetDay = dayOfMonth ?? masterStart.day;
        var y = masterStart.year;
        var m = masterStart.month;
        for (var i = 0; i < maxIterations; i++) {
          final clamped = targetDay.clamp(1, _daysInMonth(y, m));
          final candidate = DateTime.utc(
            y,
            m,
            clamped,
            masterStart.hour,
            masterStart.minute,
            masterStart.second,
          );
          if (!addIfValid(candidate)) break;
          final nextMonth = (y * 12 + (m - 1)) + interval;
          y = nextMonth ~/ 12;
          m = (nextMonth % 12) + 1;
        }
      case 3: // MonthlyNth
        final mask = dayOfWeekMask ?? easDayBit(masterStart.weekday);
        final week = weekOfMonth ?? 1;
        var y = masterStart.year;
        var m = masterStart.month;
        for (var i = 0; i < maxIterations; i++) {
          final day = _nthWeekdayInMonth(y, m, mask, week);
          if (day != null) {
            final candidate = DateTime.utc(
              y,
              m,
              day,
              masterStart.hour,
              masterStart.minute,
              masterStart.second,
            );
            if (!addIfValid(candidate)) break;
          }
          final nextMonth = (y * 12 + (m - 1)) + interval;
          y = nextMonth ~/ 12;
          m = (nextMonth % 12) + 1;
        }
      case 5: // Yearly by month + day
        final targetMonth = monthOfYear ?? masterStart.month;
        final targetDay = dayOfMonth ?? masterStart.day;
        for (var y = masterStart.year; y <= limitEnd.year; y += interval) {
          final clamped = targetDay.clamp(1, _daysInMonth(y, targetMonth));
          final candidate = DateTime.utc(
            y,
            targetMonth,
            clamped,
            masterStart.hour,
            masterStart.minute,
            masterStart.second,
          );
          if (!addIfValid(candidate)) break;
        }
      case 6: // YearlyNth
        final targetMonth = monthOfYear ?? masterStart.month;
        final mask = dayOfWeekMask ?? easDayBit(masterStart.weekday);
        final week = weekOfMonth ?? 1;
        for (var y = masterStart.year; y <= limitEnd.year; y += interval) {
          final day = _nthWeekdayInMonth(y, targetMonth, mask, week);
          if (day != null) {
            final candidate = DateTime.utc(
              y,
              targetMonth,
              day,
              masterStart.hour,
              masterStart.minute,
              masterStart.second,
            );
            if (!addIfValid(candidate)) break;
          }
        }
      default:
        result.add(masterStart);
    }
    return result;
  }

  @override
  Future<TaskResult<EwsCalendarEvent>> openAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease,
  ) => _tasksResult(() async {
    if (calendar.account != account || observed.isRecurring) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final items = await session.incrementalSnapshot(
        calendar.value,
        cache: _snapshots.putIfAbsent(calendar.value, EasSnapshotCache.new),
        persist: true,
      );
      final data = items[observed.id];
      if (data == null) throw const EasException(MailProblemCode.conflict);
      final expanded = _expandEvent(
        observed.id,
        data,
        DateTime.utc(1900),
        DateTime.utc(2999),
      );
      if (expanded.isEmpty) throw const EasException(MailProblemCode.conflict);
      return expanded.first;
    });
  });

  List<EasElement> _appointmentData(
    EwsAppointmentFields fields, {
    List<String>? categories,
    String? uid,
  }) {
    final start = fields.allDay
        ? _formatCompactUtc(
            DateTime.utc(
              fields.start.year,
              fields.start.month,
              fields.start.day,
            ),
          )
        : _formatCompactUtc(fields.start);
    final end = fields.allDay
        ? _formatCompactUtc(
            DateTime.utc(fields.end.year, fields.end.month, fields.end.day),
          )
        : _formatCompactUtc(fields.end);
    return [
      EasElement.value(0x406, fields.allDay ? '1' : '0'),
      EasElement.value(0x426, fields.title),
      EasElement.value(0x427, start),
      EasElement.value(0x412, end),
      if (fields.location != null && fields.location!.isNotEmpty)
        EasElement.value(0x417, fields.location!),
      if (fields.description != null)
        EasElement(0x110a, [
          EasElement.value(0x1106, '1'),
          EasElement.value(0x110b, fields.description!),
        ]),
      if (categories != null && categories.isNotEmpty)
        EasElement(0x40e, [
          for (final cat in categories)
            if (cat.trim().isNotEmpty) EasElement.value(0x40f, cat.trim()),
        ]),
      if (uid != null) EasElement.value(0x428, uid),
      EasElement.value(0x411, _formatCompactUtc(DateTime.now().toUtc())),
    ];
  }

  @override
  Future<TaskResult<TaskUnit>> createAppointment(
    TaskListId calendar,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
    List<String>? categories,
  }) => _tasksResult(() async {
    if (calendar.account != account || canWrite?.call() == false) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final clientId = _randomClientId();
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        calendar.value,
        EasElement(0x07, [
          EasElement.value(0x0c, clientId),
          EasElement(
            0x1d,
            _appointmentData(fields, categories: categories, uid: clientId),
          ),
        ]),
      );
      _snapshots.remove(calendar.value);
    });
    return TaskUnit.value;
  });

  @override
  Future<TaskResult<TaskUnit>> updateAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
    List<String>? categories,
  }) => _tasksResult(() async {
    if (calendar.account != account ||
        observed.isRecurring ||
        observed.appointmentRevision == null ||
        canWrite?.call() == false) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        calendar.value,
        EasElement(0x08, [
          EasElement.value(0x0d, observed.id),
          EasElement(
            0x1d,
            _appointmentData(
              fields,
              categories: categories ?? observed.categories,
            ),
          ),
        ]),
      );
      _snapshots.remove(calendar.value);
    });
    return TaskUnit.value;
  });

  @override
  Future<TaskResult<TaskUnit>> deleteAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) => _tasksResult(() async {
    if (!canDeleteAppointments) {
      throw const EasException(MailProblemCode.unsupported);
    }
    if (calendar.account != account ||
        observed.isRecurring ||
        canWrite?.call() == false) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        calendar.value,
        EasElement(0x09, [EasElement.value(0x0d, observed.id)]),
      );
      _snapshots.remove(calendar.value);
    });
    return TaskUnit.value;
  });

  /// Sends an ActiveSync MeetingResponse (1 = Accept, 2 = Tentative, 3 = Decline)
  /// for a meeting invite in [folderId] (e.g. Inbox or Calendar) and returns
  /// the resulting Calendar item ID when supplied by Exchange.
  Future<TaskResult<String?>> respondToMeeting({
    required String folderId,
    required String requestId,
    required int userResponse,
    String? instanceId,
    required MailOperationLease lease,
  }) => _tasksResult(
    () => transport.run(
      lease,
      (session) => session.respondToMeeting(
        folderId: folderId,
        requestId: requestId,
        userResponse: userResponse,
        instanceId: instanceId,
      ),
    ),
  );

  @override
  Future<TaskResult<String?>> respondToMeetingInvite(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsMeetingResponse response,
    MailOperationLease lease,
  ) => _tasksResult(() async {
    if (calendar.account != account || observed.id.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final code = switch (response) {
      EwsMeetingResponse.accept => 1,
      EwsMeetingResponse.tentative => 2,
      EwsMeetingResponse.decline => 3,
    };
    return transport.run(
      lease,
      (session) => session.respondToMeeting(
        folderId: calendar.value,
        requestId: observed.id,
        userResponse: code,
      ),
    );
  });
}

final class ActiveSyncContacts implements EwsContactProvider {
  ActiveSyncContacts(this.transport);
  final EasTransport transport;
  String? _defaultContactsFolderId;
  final _contactFolders = <String, String>{};
  final _snapshots = <String, EasSnapshotCache>{};

  @override
  MailAccountId get account => transport.configuration.account;

  static const _fields = {
    EwsContactField.fileAs: 0x11e,
    EwsContactField.givenName: 0x11f,
    EwsContactField.surname: 0x129,
    EwsContactField.company: 0x119,
    EwsContactField.email1: 0x11b,
    EwsContactField.email2: 0x11c,
    EwsContactField.email3: 0x11d,
    EwsContactField.businessPhone: 0x113,
    EwsContactField.homePhone: 0x127,
    EwsContactField.mobilePhone: 0x12b,
    EwsContactField.jobTitle: 0x128,
  };

  Future<String> _resolveContactsFolder(EasSession session) async {
    final cached = _defaultContactsFolderId;
    if (cached != null) return cached;
    final folders = await session.folders();
    final primary = folders.where((f) => f.type == 9).firstOrNull;
    if (primary == null) {
      throw const EasException(MailProblemCode.unavailable);
    }
    _defaultContactsFolderId = primary.id;
    return primary.id;
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) =>
      easMailResult(
        () => transport.run(lease, (session) async {
          final folders = await session.folders();
          final directory = <EwsContact>[];
          for (final folder in folders.where(
            (f) => f.type == 9 || f.type == 14,
          )) {
            if (folder.type == 9) _defaultContactsFolderId = folder.id;
            final items = await session.incrementalSnapshot(
              folder.id,
              cache: _snapshots.putIfAbsent(folder.id, EasSnapshotCache.new),
              persist: true,
            );
            for (final item in items.entries) {
              _contactFolders[item.key] = folder.id;
              directory.add(
                EwsContact(
                  id: item.key,
                  revision: item.key,
                  fields: {
                    for (final field in _fields.entries)
                      field.key: ?item.value.text(field.value),
                  },
                ),
              );
            }
          }
          return directory;
        }),
      );

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <EwsContact>[];
    return transport.run(lease, (session) async {
      final root = await session.command(
        'Search',
        EasElement(0x0f05, [
          EasElement(0x0f07, [
            EasElement.value(0x0f08, 'GAL'),
            EasElement.value(0x0f09, trimmed),
            EasElement(0x0f0a, [EasElement.value(0x0f0b, '0-49')]),
          ]),
        ]),
      );
      final topStatus = root?.text(0x0f0c);
      if (topStatus != null) EasSession.checkStatus(topStatus);
      final store = root?.child(0x0f0d)?.child(0x0f07);
      final storeStatus = store?.text(0x0f0c);
      if (storeStatus != null && storeStatus != '1' && storeStatus != '10') {
        EasSession.checkStatus(storeStatus);
      }
      final result = <EwsContact>[];
      for (final entry in store?.children ?? const <EasElement>[]) {
        if (entry.tag != 0x0f0e) continue;
        final props = entry.child(0x0f0f);
        if (props == null) continue;
        final fields = <EwsContactField, String>{
          EwsContactField.displayName: ?props.text(0x1005),
          EwsContactField.businessPhone: ?props.text(0x1006),
          EwsContactField.jobTitle: ?props.text(0x1008),
          EwsContactField.company: ?props.text(0x1009),
          EwsContactField.givenName: ?props.text(0x100b),
          EwsContactField.surname: ?props.text(0x100c),
          EwsContactField.homePhone: ?props.text(0x100d),
          EwsContactField.mobilePhone: ?props.text(0x100e),
          EwsContactField.email1: ?props.text(0x100f),
        };
        if (fields.isNotEmpty) {
          result.add(EwsContact(fields: fields));
        }
      }
      return result;
    });
  });

  List<EasElement> _contactNodes(Map<EwsContactField, String> fields) {
    final nodes = <EasElement>[];
    for (final entry in _fields.entries) {
      final value = fields[entry.key]?.trim();
      if (value != null && value.isNotEmpty) {
        nodes.add(EasElement.value(entry.value, value));
      }
    }
    if (!fields.containsKey(EwsContactField.fileAs)) {
      final fallback =
          fields[EwsContactField.displayName]?.trim() ??
          [
            fields[EwsContactField.givenName]?.trim(),
            fields[EwsContactField.surname]?.trim(),
          ].whereType<String>().where((s) => s.isNotEmpty).join(' ');
      if (fallback.isNotEmpty) {
        nodes.add(EasElement.value(0x11e, fallback));
      }
    }
    return nodes;
  }

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final nodes = _contactNodes(fields);
    if (nodes.isEmpty) throw const EasException(MailProblemCode.invalidInput);
    return transport.run(lease, (session) async {
      final folderId = await _resolveContactsFolder(session);
      final clientId = _randomClientId();
      final res = await session.mutateCollection(
        folderId,
        EasElement(0x07, [
          EasElement.value(0x0c, clientId),
          EasElement(0x1d, nodes),
        ]),
      );
      final id = res.serverId ?? clientId;
      _contactFolders[id] = folderId;
      _snapshots.remove(folderId);
      return EwsContact(id: id, revision: id, fields: fields);
    });
  });

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final id = observed.id;
    if (id == null || id.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final nodes = _contactNodes(fields);
    if (nodes.isEmpty) throw const EasException(MailProblemCode.invalidInput);
    return transport.run(lease, (session) async {
      final folderId =
          _contactFolders[id] ?? await _resolveContactsFolder(session);
      await session.mutateCollection(
        folderId,
        EasElement(0x08, [EasElement.value(0x0d, id), EasElement(0x1d, nodes)]),
      );
      _snapshots.remove(folderId);
      return EwsContact(id: id, revision: id, fields: fields);
    });
  });

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final id = observed.id;
    if (id == null || id.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      final folderId =
          _contactFolders[id] ?? await _resolveContactsFolder(session);
      await session.mutateCollection(
        folderId,
        EasElement(0x09, [EasElement.value(0x0d, id)]),
      );
      _snapshots.remove(folderId);
    });
    return MailUnit.value;
  });
}

final class ActiveSyncTasks implements EwsTaskProvider {
  const ActiveSyncTasks(
    this.account,
    this.transport, {
    this.enableWrites = false,
    this.enableDeletes = false,
  });
  final TaskAccountId account;
  final EasTransport transport;
  final bool enableWrites;
  final bool enableDeletes;

  TaskList _list(EasFolder folder) => TaskList(
    id: TaskListId(folder.id, account: account),
    name: folder.name,
    readOnly: !enableWrites,
  );

  @override
  Future<TaskResult<List<TaskList>>> taskLists(MailOperationLease lease) =>
      _tasksResult(
        () => transport.run(
          lease,
          (session) async => [
            for (final folder in await session.folders())
              if (folder.type == 7 || folder.type == 15) _list(folder),
          ],
        ),
      );

  @override
  Future<TaskResult<TaskList>> defaultTaskList(MailOperationLease lease) =>
      _tasksResult(
        () => transport.run(lease, (session) async {
          final folder = (await session.folders())
              .where((f) => f.type == 7)
              .firstOrNull;
          if (folder == null) {
            throw const EasException(MailProblemCode.unavailable);
          }
          return _list(folder);
        }),
      );

  @override
  Future<TaskResult<TaskSyncPage>> pullTasks(
    TaskListId list, {
    String? cursor,
    required MailOperationLease lease,
  }) => _tasksResult(() {
    if (list.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      EasPage page;
      var reset = false;
      try {
        page = await session.sync(list.value, cursor, 100);
      } on EasException catch (error) {
        if (cursor == null || error.code != MailProblemCode.conflict) rethrow;
        reset = true;
        page = await session.sync(list.value, null, 100);
      }
      final changes = {for (final entry in page.changes) entry.id: entry.data};
      return TaskSyncPage(
        list: list,
        upserts: [
          for (final entry in changes.entries)
            if (entry.value case final data?)
              _task(TaskId(entry.key, list: list), data),
        ],
        tombstones: [
          for (final entry in changes.entries)
            if (entry.value == null) TaskId(entry.key, list: list),
        ],
        nextCursor: page.more ? page.key : null,
        checkpoint: page.more ? null : page.key,
        resetRequired: reset,
      );
    });
  });

  RemoteTask _task(TaskId id, EasElement data) {
    final notes = data.child(0x110a)?.text(0x110b);
    return RemoteTask(
      id: id,
      revision: id.value,
      fields: TaskFields(
        title: data.text(0x920) ?? '',
        notes: notes == null ? null : TaskText(notes),
        status: data.text(0x90a) == '1'
            ? TaskStatus.completed
            : TaskStatus.notStarted,
        priority: switch (data.text(0x90e)) {
          '0' => TaskPriority.low,
          '2' => TaskPriority.high,
          _ => TaskPriority.normal,
        },
        start: _taskDate(data.text(0x91f)),
        due: _taskDate(data.text(0x90d)),
        completedAt: _taskDate(data.text(0x90b)),
      ),
    );
  }

  List<EasElement> _taskNodes(TaskFields fields) => [
    EasElement.value(0x920, fields.title),
    EasElement.value(0x90a, fields.status == TaskStatus.completed ? '1' : '0'),
    EasElement.value(0x90e, switch (fields.priority) {
      TaskPriority.low => '0',
      TaskPriority.normal => '1',
      TaskPriority.high => '2',
    }),
    if (fields.start case final start?)
      EasElement.value(0x91f, _formatTaskDate(start)),
    if (fields.due case final due?)
      EasElement.value(0x90d, _formatTaskDate(due)),
    if (fields.completedAt case final completed?)
      EasElement.value(0x90b, _formatTaskDate(completed)),
    if (fields.notes case final notes?)
      EasElement(0x110a, [
        EasElement.value(0x1106, '1'),
        EasElement.value(0x110b, notes.value),
      ]),
  ];

  @override
  Future<TaskResult<RemoteTask?>> readTask(
    TaskId id,
    MailOperationLease lease,
  ) => _tasksResult(() async {
    if (id.list.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final items = await session.snapshot(id.list.value);
      final data = items[id.value];
      return data == null ? null : _task(id, data);
    });
  });

  @override
  Future<TaskResult<RemoteTask>> createTask(
    TaskListId list,
    TaskFields fields, {
    required String operationId,
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (!enableWrites) throw const EasException(MailProblemCode.unsupported);
    if (list.account != account || operationId.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final clientId = operationId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final bounded = clientId.isEmpty
        ? _randomClientId()
        : (clientId.length > 40 ? clientId.substring(0, 40) : clientId);
    return transport.run(lease, (session) async {
      final res = await session.mutateCollection(
        list.value,
        EasElement(0x07, [
          EasElement.value(0x0c, bounded),
          EasElement(0x1d, _taskNodes(fields)),
        ]),
      );
      final serverId = res.serverId ?? bounded;
      return RemoteTask(
        id: TaskId(serverId, list: list),
        revision: serverId,
        fields: fields,
      );
    });
  });

  @override
  Future<TaskResult<RemoteTask>> updateTask(
    TaskId id,
    TaskPatch patch, {
    required String revision,
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (!enableWrites) throw const EasException(MailProblemCode.unsupported);
    if (id.list.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final items = await session.snapshot(id.list.value);
      final current = items[id.value];
      if (current == null) throw const EasException(MailProblemCode.conflict);
      final existing = _task(id, current).fields;
      final merged = TaskFields(
        title: patch.title.isChanged ? patch.title.value! : existing.title,
        notes: patch.notes.isChanged ? patch.notes.value : existing.notes,
        status: patch.status.isChanged ? patch.status.value! : existing.status,
        priority: patch.priority.isChanged
            ? patch.priority.value!
            : existing.priority,
        start: patch.start.isChanged ? patch.start.value : existing.start,
        due: patch.due.isChanged ? patch.due.value : existing.due,
        reminder: patch.reminder.isChanged
            ? patch.reminder.value
            : existing.reminder,
        completedAt: patch.completedAt.isChanged
            ? patch.completedAt.value
            : existing.completedAt,
      );
      await session.mutateCollection(
        id.list.value,
        EasElement(0x08, [
          EasElement.value(0x0d, id.value),
          EasElement(0x1d, _taskNodes(merged)),
        ]),
      );
      return RemoteTask(id: id, revision: id.value, fields: merged);
    });
  });

  @override
  Future<TaskResult<TaskUnit>> deleteTask(
    TaskId id, {
    required String revision,
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (!enableDeletes) throw const EasException(MailProblemCode.unsupported);
    if (id.list.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        id.list.value,
        EasElement(0x09, [EasElement.value(0x0d, id.value)]),
      );
    });
    return TaskUnit.value;
  });
}

int _daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

int? _nthWeekdayInMonth(int year, int month, int easDayMask, int weekOfMonth) {
  final days = _daysInMonth(year, month);
  final matches = <int>[];
  for (var d = 1; d <= days; d++) {
    final wd = DateTime.utc(year, month, d).weekday;
    final bit = wd == DateTime.sunday ? 1 : (1 << wd);
    if ((easDayMask & bit) != 0) matches.add(d);
  }
  if (matches.isEmpty) return null;
  if (weekOfMonth >= 5) return matches.last;
  final idx = (weekOfMonth - 1).clamp(0, matches.length - 1);
  return matches[idx];
}

String _formatCompactUtc(DateTime value) {
  final u = value.toUtc();
  String p2(int n) => n.toString().padLeft(2, '0');
  String p4(int n) => n.toString().padLeft(4, '0');
  return '${p4(u.year)}${p2(u.month)}${p2(u.day)}T'
      '${p2(u.hour)}${p2(u.minute)}${p2(u.second)}Z';
}

String _formatTaskDate(TaskDateValue value) => switch (value) {
  TaskDate(:final year, :final month, :final day) =>
    '${year.toString().padLeft(4, '0')}-'
        '${month.toString().padLeft(2, '0')}-'
        '${day.toString().padLeft(2, '0')}T00:00:00.000Z',
  TaskDateTime(:final localDateTime) => '${localDateTime}Z',
};

/// One Exchange Notes item synced via ActiveSync code page 23 (Notes).
typedef ActiveSyncNote = EwsNote;

/// ActiveSync Notes folder reader/writer (FolderType 10 default, 17 user).
final class ActiveSyncNotesReader implements EwsNotesProvider {
  ActiveSyncNotesReader(this.account, this.transport);

  @override
  final TaskAccountId account;
  final EasTransport transport;
  final _snapshots = <String, EasSnapshotCache>{};

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(MailOperationLease lease) =>
      _tasksResult(
        () => transport.run(
          lease,
          (session) async => [
            for (final folder in await session.folders())
              if (folder.type == 10 || folder.type == 17)
                (
                  id: TaskListId(folder.id, account: account),
                  name: folder.name,
                ),
          ],
        ),
      );

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) => _tasksResult(() async {
    if (notebook.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final items = await session.incrementalSnapshot(
        notebook.value,
        cache: _snapshots.putIfAbsent(notebook.value, EasSnapshotCache.new),
        persist: true,
      );
      return [
        for (final entry in items.entries)
          (
            id: entry.key,
            subject: entry.value.text(0x1705) ?? '',
            body: entry.value.child(0x110a)?.text(0x110b) ?? '',
            categories: [
              for (final cat
                  in entry.value.child(0x1708)?.children ??
                      const <EasElement>[])
                if (cat.tag == 0x1709 && cat.content != null)
                  EasElement(0, [cat]).text(0x1709)!.trim(),
            ].where((c) => c.isNotEmpty).toList(),
            lastModified: _date(entry.value.text(0x1707)),
          ),
      ];
    });
  });

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (notebook.account != account || subject.trim().isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final res = await session.mutateCollection(
        notebook.value,
        EasElement(0x07, [
          EasElement.value(0x0c, _randomClientId()),
          EasElement(0x1d, _noteData(subject, body, categories)),
        ]),
      );
      _snapshots.remove(notebook.value);
      return res.serverId;
    });
  });

  @override
  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (notebook.account != account || id.isEmpty || subject.trim().isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        notebook.value,
        EasElement(0x08, [
          EasElement.value(0x0d, id),
          EasElement(0x1d, _noteData(subject, body, categories)),
        ]),
      );
      _snapshots.remove(notebook.value);
    });
    return TaskUnit.value;
  });

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) => _tasksResult(() async {
    if (notebook.account != account || id.isEmpty) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(lease, (session) async {
      await session.mutateCollection(
        notebook.value,
        EasElement(0x09, [EasElement.value(0x0d, id)]),
      );
      _snapshots.remove(notebook.value);
    });
    return TaskUnit.value;
  });

  List<EasElement> _noteData(
    String subject,
    String body,
    List<String> categories,
  ) => [
    EasElement.value(0x1705, subject.trim()),
    EasElement.value(0x1706, 'IPM.StickyNote'),
    if (categories.isNotEmpty)
      EasElement(0x1708, [
        for (final cat in categories)
          if (cat.trim().isNotEmpty) EasElement.value(0x1709, cat.trim()),
      ]),
    EasElement(0x110a, [
      EasElement.value(0x1106, '1'),
      EasElement.value(0x110b, body),
    ]),
  ];
}

String _randomClientId() {
  final rng = Random.secure();
  return List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

DateTime? _date(String? value) => DateTime.tryParse(value ?? '')?.toUtc();

DateTime? _calendarDate(String? value, {required bool allDay}) {
  if (!allDay || value == null) return _date(value);
  final day = RegExp(r'^\d{8}$').hasMatch(value)
      ? _date('${value}T000000Z')
      : _date(value);
  return day == null ? null : DateTime.utc(day.year, day.month, day.day);
}

DateTime _localMidnight(DateTime day) => DateTime(day.year, day.month, day.day);

TaskDateTime? _taskDate(String? value) {
  final time = _date(value);
  if (time == null) return null;
  final iso = time.toIso8601String();
  return TaskDateTime(iso.substring(0, iso.length - 1), timeZone: 'UTC');
}

Future<TaskResult<T>> _tasksResult<T>(Future<T> Function() action) async {
  final result = await easMailResult(action);
  return switch (result) {
    MailSuccess(:final value) => TaskSuccess(value),
    MailFailure(:final problem) => TaskFailure(
      TaskProblem(switch (problem.code) {
        MailProblemCode.authenticationRequired =>
          TaskProblemCode.authenticationRequired,
        MailProblemCode.permissionDenied => TaskProblemCode.permissionDenied,
        MailProblemCode.invalidInput => TaskProblemCode.invalidInput,
        MailProblemCode.cancelled => TaskProblemCode.cancelled,
        MailProblemCode.staleOperation => TaskProblemCode.staleOperation,
        MailProblemCode.conflict => TaskProblemCode.conflict,
        MailProblemCode.quotaExceeded => TaskProblemCode.quotaExceeded,
        MailProblemCode.unsupported => TaskProblemCode.unsupported,
        MailProblemCode.unavailable => TaskProblemCode.unavailable,
        _ => TaskProblemCode.providerFailure,
      }, mutationMayHaveOccurred: problem.mutationMayHaveOccurred),
    ),
  };
}
