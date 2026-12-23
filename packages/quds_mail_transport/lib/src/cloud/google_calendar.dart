import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../ews/calendar.dart';
import 'configuration.dart';
import 'http.dart';

/// Google Calendar API v3 reader, writer, and meeting RSVP provider over
/// `https://www.googleapis.com/calendar/v3`.
final class ApiGoogleCalendarReader
    implements EwsCalendarWriter, EwsCalendarMeetingResponder {
  ApiGoogleCalendarReader({
    required this.account,
    required this.mailAccount,
    required this.tokens,
    required this.transport,
    this.mailboxAddress,
    this.limits = const MailCloudLimits(),
  }) {
    limits.validate();
  }

  final TaskAccountId account;
  final MailAccountId mailAccount;
  final MailCloudTokenSource tokens;
  final MailCloudHttpTransport transport;
  final String? mailboxAddress;
  final MailCloudLimits limits;

  static const _maxEvents = 2000;

  @override
  bool get canDeleteAppointments => true;

  void close() => transport.close();

  static bool _validId(String value) =>
      value.isNotEmpty &&
      value.length <= 2048 &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f/]'));

  Uri _uri(List<String> segments, [Map<String, String>? query]) => Uri(
    scheme: 'https',
    host: 'www.googleapis.com',
    pathSegments: ['calendar', 'v3', ...segments],
    queryParameters: query,
  );

  Future<TaskResult<T>> _run<T>(
    MailOperationLease lease,
    Future<T> Function(String token) action,
  ) async {
    if (lease.account != mailAccount) {
      return const TaskFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    try {
      lease.checkCurrent();
      final tokenResult = await tokens.accessToken(lease);
      lease.checkCurrent();
      if (tokenResult case MailFailure(:final problem)) {
        return TaskFailure(_mapMailProblem(problem));
      }
      final token = (tokenResult as MailSuccess<MailCloudAccessToken>).value;
      if (!token.expiresAt.isAfter(DateTime.now())) {
        return const TaskFailure(
          TaskProblem(TaskProblemCode.authenticationRequired),
        );
      }
      try {
        return TaskSuccess(await action(token.value));
      } on _GoogleCalFailure catch (e) {
        if (e.status == 401) {
          final refreshed = await tokens.accessToken(lease, forceRefresh: true);
          lease.checkCurrent();
          if (refreshed case MailSuccess(:final value)) {
            return TaskSuccess(await action(value.value));
          }
        }
        return TaskFailure(e.problem);
      }
    } on _GoogleCalFailure catch (e) {
      return TaskFailure(e.problem);
    } on MailCloudException catch (e) {
      return TaskFailure(_mapMailProblem(e.problem));
    } on MailCancelled catch (e) {
      return TaskFailure(
        TaskProblem(
          e.reason == MailCancellationReason.user
              ? TaskProblemCode.cancelled
              : TaskProblemCode.staleOperation,
        ),
      );
    } on Object {
      return const TaskFailure(TaskProblem(TaskProblemCode.providerFailure));
    }
  }

  Future<Map<String, Object?>> _sendJson(
    MailOperationLease lease,
    String token,
    String method,
    Uri uri, {
    Map<String, Object?>? body,
    Map<String, String> extraHeaders = const {},
    bool allowEmpty = false,
  }) async {
    if (uri.scheme != 'https' ||
        uri.host != 'www.googleapis.com' ||
        uri.port != 443) {
      throw const _GoogleCalFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    final response = await transport.send(
      MailCloudHttpRequest(
        method: method,
        uri: uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
          if (body != null) 'Content-Type': 'application/json',
          ...extraHeaders,
        },
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      lease: lease,
      timeout: limits.operationTimeout,
      maxResponseBytes: limits.maxResponseBytes,
    );
    lease.checkCurrent();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _GoogleCalFailure(
        _mapStatus(response.statusCode),
        status: response.statusCode,
      );
    }
    if (response.body.isEmpty) {
      if (allowEmpty) return const {};
      throw const _GoogleCalFailure(
        TaskProblem(TaskProblemCode.providerFailure),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.body));
    if (decoded is! Map<String, Object?>) {
      throw const _GoogleCalFailure(
        TaskProblem(TaskProblemCode.providerFailure),
      );
    }
    return decoded;
  }

  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(MailOperationLease lease) =>
      _run(lease, (token) async {
        final result = <EwsCalendar>[];
        String? pageToken;
        final seen = <String>{};
        while (result.length < limits.maxMailboxes) {
          final data = await _sendJson(
            lease,
            token,
            'GET',
            _uri(
              ['users', 'me', 'calendarList'],
              {'maxResults': '100', 'pageToken': ?pageToken},
            ),
          );
          final items = data['items'];
          if (items is List<Object?>) {
            for (final raw in items) {
              if (raw is! Map<String, Object?>) continue;
              final id = raw['id'];
              final summary = raw['summary'];
              if (id is! String || !_validId(id)) continue;
              final name = summary is String && summary.trim().isNotEmpty
                  ? summary.trim()
                  : id;
              result.add(
                EwsCalendar(
                  id: TaskListId(id, account: account),
                  name: name,
                ),
              );
            }
          }
          final next = data['nextPageToken'];
          if (next is! String || next.isEmpty || !seen.add(next)) break;
          pageToken = next;
        }
        return List.unmodifiable(result);
      });

  @override
  Future<TaskResult<List<EwsCalendarEvent>>> agenda(
    TaskListId calendar, {
    required DateTime start,
    required DateTime end,
    required MailOperationLease lease,
  }) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        !end.isAfter(start)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final events = <EwsCalendarEvent>[];
      String? pageToken;
      final seen = <String>{};
      while (events.length < _maxEvents) {
        final data = await _sendJson(
          lease,
          token,
          'GET',
          _uri(
            ['calendars', calendar.value, 'events'],
            {
              'singleEvents': 'true',
              'orderBy': 'startTime',
              'timeMin': start.toUtc().toIso8601String(),
              'timeMax': end.toUtc().toIso8601String(),
              'maxResults': '250',
              'pageToken': ?pageToken,
            },
          ),
        );
        final items = data['items'];
        if (items is List<Object?>) {
          for (final raw in items) {
            if (raw is! Map<String, Object?>) continue;
            if (raw['status'] == 'cancelled') continue;
            final parsed = _parseEvent(raw);
            if (parsed != null) events.add(parsed);
            if (events.length >= _maxEvents) break;
          }
        }
        final next = data['nextPageToken'];
        if (next is! String || next.isEmpty || !seen.add(next)) break;
        pageToken = next;
      }
      events.sort((a, b) => a.start.compareTo(b.start));
      return List.unmodifiable(events);
    });
  }

  @override
  Future<TaskResult<EwsCalendarEvent>> openAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease,
  ) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        !_validId(observed.id)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final data = await _sendJson(
        lease,
        token,
        'GET',
        _uri(['calendars', calendar.value, 'events', observed.id]),
      );
      final parsed = _parseEvent(data);
      if (parsed == null) {
        throw const _GoogleCalFailure(
          TaskProblem(TaskProblemCode.providerFailure),
        );
      }
      return parsed;
    });
  }

  @override
  Future<TaskResult<TaskUnit>> createAppointment(
    TaskListId calendar,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        fields.title.trim().isEmpty ||
        !fields.end.isAfter(fields.start)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    if (canWrite != null && !canWrite()) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.permissionDenied)),
      );
    }
    return _run(lease, (token) async {
      await _sendJson(
        lease,
        token,
        'POST',
        _uri(['calendars', calendar.value, 'events']),
        body: _eventPayload(fields),
      );
      return TaskUnit.value;
    });
  }

  @override
  Future<TaskResult<TaskUnit>> updateAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        !_validId(observed.id) ||
        fields.title.trim().isEmpty ||
        !fields.end.isAfter(fields.start)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    if (canWrite != null && !canWrite()) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.permissionDenied)),
      );
    }
    return _run(lease, (token) async {
      final headers = <String, String>{
        if (observed.appointmentRevision != null &&
            observed.appointmentRevision!.isNotEmpty)
          'If-Match': observed.appointmentRevision!,
      };
      await _sendJson(
        lease,
        token,
        'PATCH',
        _uri(['calendars', calendar.value, 'events', observed.id]),
        body: _eventPayload(fields),
        extraHeaders: headers,
      );
      return TaskUnit.value;
    });
  }

  @override
  Future<TaskResult<TaskUnit>> deleteAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        !_validId(observed.id)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    if (canWrite != null && !canWrite()) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.permissionDenied)),
      );
    }
    return _run(lease, (token) async {
      final headers = <String, String>{
        if (observed.appointmentRevision != null &&
            observed.appointmentRevision!.isNotEmpty)
          'If-Match': observed.appointmentRevision!,
      };
      await _sendJson(
        lease,
        token,
        'DELETE',
        _uri(['calendars', calendar.value, 'events', observed.id]),
        extraHeaders: headers,
        allowEmpty: true,
      );
      return TaskUnit.value;
    });
  }

  @override
  Future<TaskResult<String?>> respondToMeetingInvite(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsMeetingResponse response,
    MailOperationLease lease,
  ) {
    if (calendar.account != account ||
        !_validId(calendar.value) ||
        !_validId(observed.id)) {
      return Future.value(
        const TaskFailure(TaskProblem(TaskProblemCode.invalidInput)),
      );
    }
    final status = switch (response) {
      EwsMeetingResponse.accept => 'accepted',
      EwsMeetingResponse.tentative => 'tentative',
      EwsMeetingResponse.decline => 'declined',
    };
    return _run(lease, (token) async {
      final existing = await _sendJson(
        lease,
        token,
        'GET',
        _uri(['calendars', calendar.value, 'events', observed.id]),
      );
      final rawAttendees = existing['attendees'];
      if (rawAttendees is! List<Object?> || rawAttendees.isEmpty) {
        throw const _GoogleCalFailure(TaskProblem(TaskProblemCode.conflict));
      }
      var updatedSelf = false;
      final patchedAttendees = <Map<String, Object?>>[];
      for (final item in rawAttendees) {
        if (item is! Map<String, Object?>) continue;
        final copy = Map<String, Object?>.from(item);
        final isSelf =
            copy['self'] == true ||
            (mailboxAddress != null &&
                copy['email'] is String &&
                (copy['email']! as String).toLowerCase() ==
                    mailboxAddress!.toLowerCase());
        if (isSelf) {
          copy['responseStatus'] = status;
          updatedSelf = true;
        }
        patchedAttendees.add(copy);
      }
      if (!updatedSelf) {
        throw const _GoogleCalFailure(TaskProblem(TaskProblemCode.conflict));
      }
      final etag = existing['etag'] is String
          ? existing['etag']! as String
          : null;
      await _sendJson(
        lease,
        token,
        'PATCH',
        _uri(
          ['calendars', calendar.value, 'events', observed.id],
          const {'sendUpdates': 'all'},
        ),
        body: {'attendees': patchedAttendees},
        extraHeaders: {'If-Match': ?etag},
      );
      return observed.id;
    });
  }

  static Map<String, Object?> _eventPayload(EwsAppointmentFields fields) {
    String fmtDate(DateTime dt) =>
        '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';

    final Map<String, Object?> start;
    final Map<String, Object?> end;
    if (fields.allDay) {
      final s = DateTime.utc(
        fields.start.year,
        fields.start.month,
        fields.start.day,
      );
      var e = DateTime.utc(fields.end.year, fields.end.month, fields.end.day);
      if (!e.isAfter(s)) e = s.add(const Duration(days: 1));
      start = {'date': fmtDate(s)};
      end = {'date': fmtDate(e)};
    } else {
      start = {'dateTime': fields.start.toUtc().toIso8601String()};
      end = {'dateTime': fields.end.toUtc().toIso8601String()};
    }
    return {
      'summary': fields.title.trim(),
      'start': start,
      'end': end,
      if (fields.location != null) 'location': fields.location!.trim(),
      if (fields.description != null) 'description': fields.description!,
    };
  }

  static EwsCalendarEvent? _parseEvent(Map<String, Object?> raw) {
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final startObj = raw['start'];
    final endObj = raw['end'];
    if (startObj is! Map<String, Object?> || endObj is! Map<String, Object?>) {
      return null;
    }

    DateTime? start;
    DateTime? end;
    DateTime? allDayStart;
    DateTime? allDayEnd;

    if (startObj['date'] is String && endObj['date'] is String) {
      allDayStart = _parseCivilDate(startObj['date']! as String);
      allDayEnd = _parseCivilDate(endObj['date']! as String);
      start = allDayStart;
      end = allDayEnd;
    } else {
      if (startObj['dateTime'] is String) {
        start = DateTime.tryParse(startObj['dateTime']! as String)?.toUtc();
      }
      if (endObj['dateTime'] is String) {
        end = DateTime.tryParse(endObj['dateTime']! as String)?.toUtc();
      }
    }
    if (start == null || end == null) return null;

    final summary = raw['summary'] is String
        ? (raw['summary']! as String).trim()
        : '';
    final location =
        raw['location'] is String &&
            (raw['location']! as String).trim().isNotEmpty
        ? (raw['location']! as String).trim()
        : null;
    final description =
        raw['description'] is String &&
            (raw['description']! as String).trim().isNotEmpty
        ? raw['description']! as String
        : null;
    final etag = raw['etag'] is String ? raw['etag']! as String : null;
    final isRecurring =
        raw['recurringEventId'] is String || raw['recurrence'] is List<Object?>;
    final attendees = raw['attendees'];
    final isMeeting = attendees is List<Object?> && attendees.isNotEmpty;

    return EwsCalendarEvent(
      id: id,
      title: summary,
      start: start,
      end: end,
      location: location,
      description: description,
      isRecurring: isRecurring,
      isMeeting: isMeeting,
      appointmentRevision: etag,
      allDayStart: allDayStart,
      allDayEnd: allDayEnd,
    );
  }

  static DateTime? _parseCivilDate(String raw) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
    if (match == null) return null;
    return DateTime.utc(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }

  static TaskProblem _mapStatus(int status) => TaskProblem(switch (status) {
    400 => TaskProblemCode.invalidInput,
    401 => TaskProblemCode.authenticationRequired,
    403 => TaskProblemCode.permissionDenied,
    404 || 409 || 412 => TaskProblemCode.conflict,
    429 => TaskProblemCode.throttled,
    >= 500 => TaskProblemCode.unavailable,
    _ => TaskProblemCode.providerFailure,
  });

  static TaskProblem _mapMailProblem(MailProblem problem) =>
      TaskProblem(switch (problem.code) {
        MailProblemCode.invalidInput => TaskProblemCode.invalidInput,
        MailProblemCode.authenticationRequired =>
          TaskProblemCode.authenticationRequired,
        MailProblemCode.permissionDenied => TaskProblemCode.permissionDenied,
        MailProblemCode.conflict => TaskProblemCode.conflict,
        MailProblemCode.cancelled => TaskProblemCode.cancelled,
        MailProblemCode.staleOperation => TaskProblemCode.staleOperation,
        MailProblemCode.quotaExceeded => TaskProblemCode.throttled,
        MailProblemCode.unavailable => TaskProblemCode.unavailable,
        MailProblemCode.unsupported => TaskProblemCode.unsupported,
        _ => TaskProblemCode.providerFailure,
      });
}

final class _GoogleCalFailure implements Exception {
  const _GoogleCalFailure(this.problem, {this.status});
  final TaskProblem problem;
  final int? status;
}
