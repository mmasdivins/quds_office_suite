import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../ews/calendar.dart';
import 'configuration.dart';
import 'http.dart';

/// Microsoft Graph Calendar reader, writer, category writer, and meeting
/// responder over `/v1.0/me/calendars`, `/calendarView`, and `/events`.
final class ApiGraphCalendarReader
    implements EwsCalendarCategoryWriter, EwsCalendarMeetingResponder {
  ApiGraphCalendarReader({
    required this.account,
    required this.mailAccount,
    required this.tokens,
    required this.transport,
    this.limits = const MailCloudLimits(),
  }) {
    limits.validate();
  }

  final TaskAccountId account;
  final MailAccountId mailAccount;
  final MailCloudTokenSource tokens;
  final MailCloudHttpTransport transport;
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
    host: 'graph.microsoft.com',
    pathSegments: ['v1.0', 'me', ...segments],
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
      } on _GraphCalendarFailure catch (e) {
        if (e.status == 401) {
          final refreshed = await tokens.accessToken(lease, forceRefresh: true);
          lease.checkCurrent();
          if (refreshed case MailSuccess(:final value)) {
            return TaskSuccess(await action(value.value));
          }
        }
        return TaskFailure(e.problem);
      }
    } on _GraphCalendarFailure catch (e) {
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
        uri.host != 'graph.microsoft.com' ||
        uri.port != 443) {
      throw const _GraphCalendarFailure(
        TaskProblem(TaskProblemCode.invalidInput),
      );
    }
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      ...extraHeaders,
    };
    final response = await transport.send(
      MailCloudHttpRequest(
        method: method,
        uri: uri,
        headers: headers,
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      lease: lease,
      timeout: limits.operationTimeout,
      maxResponseBytes: limits.maxResponseBytes,
    );
    lease.checkCurrent();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _GraphCalendarFailure(
        _mapStatus(response.statusCode),
        status: response.statusCode,
      );
    }
    if (response.body.isEmpty) {
      if (allowEmpty) return const {};
      throw const _GraphCalendarFailure(
        TaskProblem(TaskProblemCode.providerFailure),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.body));
    if (decoded is! Map<String, Object?>) {
      throw const _GraphCalendarFailure(
        TaskProblem(TaskProblemCode.providerFailure),
      );
    }
    return decoded;
  }

  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(MailOperationLease lease) =>
      _run(lease, (token) async {
        final result = <EwsCalendar>[];
        Uri? next = _uri(
          ['calendars'],
          {r'$select': 'id,name,isDefaultCalendar', r'$top': '100'},
        );
        final seen = <String>{};
        while (next != null && result.length < limits.maxMailboxes) {
          if (!seen.add(next.toString())) break;
          final data = await _sendJson(lease, token, 'GET', next);
          final items = data['value'];
          if (items is! List<Object?>) {
            throw const _GraphCalendarFailure(
              TaskProblem(TaskProblemCode.providerFailure),
            );
          }
          for (final entry in items) {
            if (entry is! Map<String, Object?>) continue;
            final id = entry['id'];
            final name = entry['name'];
            if (id is! String || !_validId(id) || name is! String) continue;
            result.add(
              EwsCalendar(
                id: TaskListId(id, account: account),
                name: name.trim().isEmpty ? 'Calendar' : name.trim(),
              ),
            );
          }
          final link = data['@odata.nextLink'];
          next = link is String && link.isNotEmpty ? Uri.tryParse(link) : null;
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
      Uri? next = _uri(
        ['calendars', calendar.value, 'calendarView'],
        {
          'startDateTime': start.toUtc().toIso8601String(),
          'endDateTime': end.toUtc().toIso8601String(),
          r'$top': '100',
          r'$select':
              'id,subject,start,end,isAllDay,location,body,bodyPreview,categories,type,attendees,changeKey',
        },
      );
      final seen = <String>{};
      while (next != null && events.length < _maxEvents) {
        if (!seen.add(next.toString())) break;
        final data = await _sendJson(
          lease,
          token,
          'GET',
          next,
          extraHeaders: const {'Prefer': 'outlook.timezone="UTC"'},
        );
        final items = data['value'];
        if (items is! List<Object?>) {
          throw const _GraphCalendarFailure(
            TaskProblem(TaskProblemCode.providerFailure),
          );
        }
        for (final raw in items) {
          if (raw is! Map<String, Object?>) continue;
          final parsed = _parseEvent(raw);
          if (parsed != null) events.add(parsed);
          if (events.length >= _maxEvents) break;
        }
        final link = data['@odata.nextLink'];
        next = link is String && link.isNotEmpty ? Uri.tryParse(link) : null;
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
        _uri(['events', observed.id]),
        extraHeaders: const {'Prefer': 'outlook.timezone="UTC"'},
      );
      final parsed = _parseEvent(data);
      if (parsed == null) {
        throw const _GraphCalendarFailure(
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
    List<String>? categories,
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
        body: _eventPayload(fields, categories: categories),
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
    List<String>? categories,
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
        _uri(['events', observed.id]),
        body: _eventPayload(fields, categories: categories),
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
      await _sendJson(
        lease,
        token,
        'DELETE',
        _uri(['events', observed.id]),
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
    final actionName = switch (response) {
      EwsMeetingResponse.accept => 'accept',
      EwsMeetingResponse.tentative => 'tentativelyAccept',
      EwsMeetingResponse.decline => 'decline',
    };
    return _run(lease, (token) async {
      await _sendJson(
        lease,
        token,
        'POST',
        _uri(['events', observed.id, actionName]),
        body: const {'sendResponse': true},
        allowEmpty: true,
      );
      return observed.id;
    });
  }

  static Map<String, Object?> _eventPayload(
    EwsAppointmentFields fields, {
    List<String>? categories,
  }) {
    final startUtc = fields.allDay
        ? DateTime.utc(fields.start.year, fields.start.month, fields.start.day)
        : fields.start.toUtc();
    var endUtc = fields.allDay
        ? DateTime.utc(fields.end.year, fields.end.month, fields.end.day)
        : fields.end.toUtc();
    if (fields.allDay && !endUtc.isAfter(startUtc)) {
      endUtc = startUtc.add(const Duration(days: 1));
    }
    String fmt(DateTime dt) {
      final iso = dt.toIso8601String();
      return iso.endsWith('Z') ? iso.substring(0, iso.length - 1) : iso;
    }

    return {
      'subject': fields.title.trim(),
      'isAllDay': fields.allDay,
      'start': {'dateTime': fmt(startUtc), 'timeZone': 'UTC'},
      'end': {'dateTime': fmt(endUtc), 'timeZone': 'UTC'},
      if (fields.location != null)
        'location': {'displayName': fields.location!.trim()},
      if (fields.description != null)
        'body': {'contentType': 'text', 'content': fields.description!},
      if (categories != null)
        'categories': [
          for (final c in categories)
            if (c.trim().isNotEmpty) c.trim(),
        ],
    };
  }

  static EwsCalendarEvent? _parseEvent(Map<String, Object?> raw) {
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final start = _parseGraphTime(raw['start']);
    final end = _parseGraphTime(raw['end']);
    if (start == null || end == null) return null;
    final subject = raw['subject'] is String
        ? (raw['subject']! as String).trim()
        : '';
    final isAllDay = raw['isAllDay'] == true;
    String? location;
    if (raw['location'] is Map<String, Object?>) {
      final dn = (raw['location']! as Map<String, Object?>)['displayName'];
      if (dn is String && dn.trim().isNotEmpty) location = dn.trim();
    }
    String? description;
    if (raw['body'] is Map<String, Object?>) {
      final content = (raw['body']! as Map<String, Object?>)['content'];
      if (content is String && content.trim().isNotEmpty) {
        description = content;
      }
    }
    description ??=
        raw['bodyPreview'] is String &&
            (raw['bodyPreview']! as String).trim().isNotEmpty
        ? raw['bodyPreview']! as String
        : null;
    final cats = <String>[
      if (raw['categories'] is List<Object?>)
        for (final c in raw['categories']! as List<Object?>)
          if (c is String && c.trim().isNotEmpty) c.trim(),
    ];
    final type = raw['type'] as String?;
    final isRecurring =
        type == 'occurrence' || type == 'seriesMaster' || type == 'exception';
    final attendees = raw['attendees'];
    final isMeeting = attendees is List<Object?> && attendees.isNotEmpty;
    final changeKey = raw['changeKey'] is String
        ? raw['changeKey']! as String
        : null;

    return EwsCalendarEvent(
      id: id,
      title: subject,
      start: start,
      end: end,
      location: location,
      description: description,
      categories: List.unmodifiable(cats),
      isRecurring: isRecurring,
      isMeeting: isMeeting,
      appointmentRevision: changeKey,
      allDayStart: isAllDay
          ? DateTime.utc(start.year, start.month, start.day)
          : null,
      allDayEnd: isAllDay ? DateTime.utc(end.year, end.month, end.day) : null,
    );
  }

  static DateTime? _parseGraphTime(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final dt = raw['dateTime'];
    if (dt is! String || dt.trim().isEmpty) return null;
    final trimmed = dt.trim();
    if (trimmed.endsWith('Z') ||
        RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(trimmed)) {
      return DateTime.tryParse(trimmed)?.toUtc();
    }
    return DateTime.tryParse('${trimmed}Z')?.toUtc();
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

final class _GraphCalendarFailure implements Exception {
  const _GraphCalendarFailure(this.problem, {this.status});
  final TaskProblem problem;
  final int? status;
}
