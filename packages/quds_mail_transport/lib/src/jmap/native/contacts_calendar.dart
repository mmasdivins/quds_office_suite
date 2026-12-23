import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../../ews/calendar.dart';
import '../../ews/contacts.dart';
import '../configuration.dart';

const _jmapCoreCap = 'urn:ietf:params:jmap:core';
const _jmapContactsCap = 'urn:ietf:params:jmap:contacts';
const _jmapCalendarsCap = 'urn:ietf:params:jmap:calendars';

final class _JmapRpcHelper {
  _JmapRpcHelper({
    required this.configuration,
    required this.credentialStore,
    required this.limits,
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final MailJmapConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailJmapLimits limits;
  final HttpClient Function()? _httpClientFactory;

  Uri? _apiUrl;
  String? _primaryAccountId;

  Future<String> _authHeader() async {
    final res = await credentialStore.load(configuration.credential);
    final secret = switch (res) {
      MailSuccess(:final value?) => utf8.decode(value.opaqueData.bytes),
      _ => throw const _JmapRpcError(MailProblemCode.authenticationRequired),
    };
    return configuration.authentication == MailJmapAuthentication.bearer
        ? 'Bearer $secret'
        : 'Basic ${base64.encode(utf8.encode('${configuration.username}:$secret'))}';
  }

  Future<({Uri apiUrl, String accountId})> _ensureSession(
    String capability,
  ) async {
    if (_apiUrl != null && _primaryAccountId != null) {
      return (apiUrl: _apiUrl!, accountId: _primaryAccountId!);
    }
    final client = _httpClientFactory!();
    try {
      final req = await client
          .getUrl(configuration.sessionEndpoint)
          .timeout(limits.operationTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, await _authHeader());
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(limits.operationTimeout);
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw const _JmapRpcError(MailProblemCode.authenticationRequired);
      }
      if (resp.statusCode != 200) {
        throw const _JmapRpcError(MailProblemCode.providerFailure);
      }
      final body = await utf8.decoder.bind(resp).join();
      final json = jsonDecode(body) as Map<String, Object?>;
      final api = Uri.parse(json['apiUrl'] as String);
      final primaryAccounts =
          (json['primaryAccounts'] as Map?)?.cast<String, Object?>() ?? const {};
      final accountId =
          (primaryAccounts[capability] ??
                  primaryAccounts[_jmapCoreCap] ??
                  ((json['accounts'] as Map?)?.keys.firstOrNull))
              as String?;
      if (accountId == null || accountId.isEmpty) {
        throw const _JmapRpcError(MailProblemCode.unsupported);
      }
      _apiUrl = api;
      _primaryAccountId = accountId;
      return (apiUrl: api, accountId: accountId);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<List<Object?>>> call(
    String capability,
    List<List<Object?>> methodCalls,
  ) async {
    final session = await _ensureSession(capability);
    final client = _httpClientFactory!();
    try {
      final req = await client
          .postUrl(session.apiUrl)
          .timeout(limits.operationTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, await _authHeader());
      req.headers.contentType = ContentType.json;
      final payload = jsonEncode({
        'using': [_jmapCoreCap, capability],
        'methodCalls': [
          for (final mc in methodCalls)
            [
              mc[0],
              {
                'accountId': session.accountId,
                ...(mc[1] as Map<String, Object?>),
              },
              mc[2],
            ],
        ],
      });
      req.add(utf8.encode(payload));
      final resp = await req.close().timeout(limits.operationTimeout);
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw const _JmapRpcError(MailProblemCode.authenticationRequired);
      }
      if (resp.statusCode != 200) {
        throw const _JmapRpcError(MailProblemCode.providerFailure);
      }
      final body = await utf8.decoder.bind(resp).join();
      final decoded = jsonDecode(body) as Map<String, Object?>;
      final responses = decoded['methodResponses'] as List? ?? const [];
      return [
        for (final r in responses)
          if (r is List) r.cast<Object?>(),
      ];
    } finally {
      client.close(force: true);
    }
  }
}

final class _JmapRpcError implements Exception {
  const _JmapRpcError(this.code);
  final MailProblemCode code;
}

/// Native JMAP Contacts provider (RFC 9610 JSContact `ContactCard/*`)
/// implementing [EwsContactProvider].
final class NativeJmapContactProvider implements EwsContactProvider {
  NativeJmapContactProvider({
    required this.configuration,
    required this.credentialStore,
    this.limits = const MailJmapLimits(),
    HttpClient Function()? httpClientFactory,
  }) : _rpc = _JmapRpcHelper(
         configuration: configuration,
         credentialStore: credentialStore,
         limits: limits,
         httpClientFactory: httpClientFactory,
       );

  final MailJmapConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailJmapLimits limits;
  final _JmapRpcHelper _rpc;

  @override
  MailAccountId get account => configuration.account;

  Future<MailResult<T>> _guard<T>(
    MailOperationLease lease,
    Future<T> Function() work,
  ) async {
    if (!lease.isCurrent || lease.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.staleOperation));
    }
    try {
      return MailSuccess(await work());
    } on _JmapRpcError catch (e) {
      return MailFailure(MailProblem(e.code));
    } on SocketException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on Object {
      return const MailFailure(MailProblem(MailProblemCode.providerFailure));
    }
  }

  static EwsContact _parseCard(Map<String, Object?> raw) {
    final fields = <EwsContactField, String>{};
    final name = (raw['name'] as Map?)?.cast<String, Object?>();
    final full = name?['full'] as String?;
    if (full != null && full.trim().isNotEmpty) {
      fields[EwsContactField.displayName] = full.trim();
    }
    final components = (name?['components'] as List?) ?? const [];
    for (final c in components) {
      if (c is! Map) continue;
      final kind = c['kind'] as String?;
      final val = c['value'] as String?;
      if (val == null || val.trim().isEmpty) continue;
      if (kind == 'given') fields[EwsContactField.givenName] = val.trim();
      if (kind == 'surname') fields[EwsContactField.surname] = val.trim();
    }
    final emails = (raw['emails'] as Map?)?.values.toList() ?? const [];
    final emailSlots = [
      EwsContactField.email1,
      EwsContactField.email2,
      EwsContactField.email3,
    ];
    for (var i = 0; i < emails.length && i < emailSlots.length; i++) {
      final addr = (emails[i] as Map?)?['address'] as String?;
      if (addr != null && addr.trim().isNotEmpty) {
        fields[emailSlots[i]] = addr.trim();
      }
    }
    final phones = (raw['phones'] as Map?)?.values.toList() ?? const [];
    for (final p in phones) {
      if (p is! Map) continue;
      final num = p['number'] as String?;
      if (num == null || num.trim().isEmpty) continue;
      final features = (p['features'] as Map?) ?? const {};
      if (features['mobile'] == true) {
        fields.putIfAbsent(EwsContactField.mobilePhone, () => num.trim());
      } else {
        fields.putIfAbsent(EwsContactField.businessPhone, () => num.trim());
      }
    }
    final orgs = (raw['organizations'] as Map?)?.values.toList() ?? const [];
    if (orgs.isNotEmpty && orgs.first is Map) {
      final orgName = (orgs.first as Map)['name'] as String?;
      if (orgName != null && orgName.trim().isNotEmpty) {
        fields[EwsContactField.company] = orgName.trim();
      }
    }
    final titles = (raw['titles'] as Map?)?.values.toList() ?? const [];
    if (titles.isNotEmpty && titles.first is Map) {
      final titleName = (titles.first as Map)['name'] as String?;
      if (titleName != null && titleName.trim().isNotEmpty) {
        fields[EwsContactField.jobTitle] = titleName.trim();
      }
    }
    return EwsContact(
      id: raw['id'] as String?,
      revision: raw['uid'] as String?,
      fields: fields,
    );
  }

  static Map<String, Object?> _encodeCard(Map<EwsContactField, String> fields) {
    final components = <Map<String, Object?>>[
      if (fields[EwsContactField.givenName] case final g?)
        {'kind': 'given', 'value': g},
      if (fields[EwsContactField.surname] case final s?)
        {'kind': 'surname', 'value': s},
    ];
    final emails = <String, Object?>{};
    var idx = 1;
    for (final f in [
      EwsContactField.email1,
      EwsContactField.email2,
      EwsContactField.email3,
    ]) {
      if (fields[f] case final addr?) {
        emails['e${idx++}'] = {'@type': 'EmailAddress', 'address': addr};
      }
    }
    final phones = <String, Object?>{};
    if (fields[EwsContactField.mobilePhone] case final m?) {
      phones['p1'] = {
        '@type': 'Phone',
        'number': m,
        'features': {'mobile': true},
      };
    }
    if (fields[EwsContactField.businessPhone] case final b?) {
      phones['p2'] = {'@type': 'Phone', 'number': b};
    }
    return {
      '@type': 'Card',
      'version': '1.0',
      'name': {
        '@type': 'Name',
        'full': ?fields[EwsContactField.displayName],
        if (components.isNotEmpty) 'components': components,
      },
      if (emails.isNotEmpty) 'emails': emails,
      if (phones.isNotEmpty) 'phones': phones,
      if (fields[EwsContactField.company] case final org?)
        'organizations': {
          'o1': {'@type': 'Organization', 'name': org},
        },
      if (fields[EwsContactField.jobTitle] case final jt?)
        'titles': {
          't1': {'@type': 'Title', 'name': jt},
        },
    };
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) =>
      _guard(lease, () async {
        final res = await _rpc.call(_jmapContactsCap, [
          ['ContactCard/get', <String, Object?>{}, 'c0'],
        ]);
        final data = res.first[1] as Map<String, Object?>;
        final list = data['list'] as List? ?? const [];
        return [
          for (final item in list)
            if (item is Map) _parseCard(Map<String, Object?>.from(item)),
        ];
      });

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) => _guard(lease, () async {
    final q = query.trim().toLowerCase();
    final res = await _rpc.call(_jmapContactsCap, [
      ['ContactCard/get', <String, Object?>{}, 'c0'],
    ]);
    final data = res.first[1] as Map<String, Object?>;
    final list = data['list'] as List? ?? const [];
    return [
      for (final item in list)
        if (item is Map)
          () {
            final c = _parseCard(Map<String, Object?>.from(item));
            final hay = '${c.label} ${c.emails.join(' ')}'.toLowerCase();
            return q.isEmpty || hay.contains(q) ? c : null;
          }(),
    ].nonNulls.toList();
  });

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) => _guard(lease, () async {
    final res = await _rpc.call(_jmapContactsCap, [
      [
        'ContactCard/set',
        {
          'create': {'c1': _encodeCard(fields)},
        },
        'c0',
      ],
    ]);
    final data = res.first[1] as Map<String, Object?>;
    final created = (data['created'] as Map?)?['c1'] as Map?;
    return EwsContact(
      id: created?['id'] as String?,
      revision: created?['uid'] as String?,
      fields: fields,
    );
  });

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) => _guard(lease, () async {
    final id = observed.id;
    if (id == null || id.isEmpty) {
      throw const _JmapRpcError(MailProblemCode.invalidInput);
    }
    await _rpc.call(_jmapContactsCap, [
      [
        'ContactCard/set',
        {
          'update': {id: _encodeCard(fields)},
        },
        'c0',
      ],
    ]);
    return EwsContact(id: id, revision: observed.revision, fields: fields);
  });

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) => _guard(lease, () async {
    final id = observed.id;
    if (id == null || id.isEmpty) {
      throw const _JmapRpcError(MailProblemCode.invalidInput);
    }
    await _rpc.call(_jmapContactsCap, [
      [
        'ContactCard/set',
        {
          'destroy': [id],
        },
        'c0',
      ],
    ]);
    return MailUnit.value;
  });
}

/// Native JMAP Calendars provider (RFC 8984 JSCalendar `Calendar/*` &
/// `CalendarEvent/*`) implementing [EwsCalendarWriter].
final class NativeJmapCalendarReader implements EwsCalendarWriter {
  NativeJmapCalendarReader({
    required this.taskAccount,
    required this.configuration,
    required this.credentialStore,
    this.limits = const MailJmapLimits(),
    HttpClient Function()? httpClientFactory,
  }) : _rpc = _JmapRpcHelper(
         configuration: configuration,
         credentialStore: credentialStore,
         limits: limits,
         httpClientFactory: httpClientFactory,
       );

  final TaskAccountId taskAccount;
  final MailJmapConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailJmapLimits limits;
  final _JmapRpcHelper _rpc;

  @override
  bool get canDeleteAppointments => true;

  Future<TaskResult<T>> _guard<T>(
    MailOperationLease lease,
    Future<T> Function() work,
  ) async {
    if (!lease.isCurrent || lease.account != configuration.account) {
      return const TaskFailure(TaskProblem(TaskProblemCode.cancelled));
    }
    try {
      return TaskSuccess(await work());
    } on _JmapRpcError catch (e) {
      final code = switch (e.code) {
        MailProblemCode.authenticationRequired =>
          TaskProblemCode.authenticationRequired,
        MailProblemCode.permissionDenied => TaskProblemCode.permissionDenied,
        MailProblemCode.unsupported => TaskProblemCode.unsupported,
        _ => TaskProblemCode.providerFailure,
      };
      return TaskFailure(TaskProblem(code));
    } on SocketException {
      return const TaskFailure(TaskProblem(TaskProblemCode.unavailable));
    } on Object {
      return const TaskFailure(TaskProblem(TaskProblemCode.providerFailure));
    }
  }

  static EwsCalendarEvent _parseEvent(Map<String, Object?> raw) {
    final id = raw['id'] as String? ?? '';
    final title = raw['title'] as String? ?? '';
    final startStr = raw['start'] as String? ?? '';
    final start =
        DateTime.tryParse(startStr.endsWith('Z') ? startStr : '${startStr}Z')
            ?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final duration = _parseIsoDuration(raw['duration'] as String?);
    final end = start.add(duration);
    final allDay = raw['showWithoutTime'] == true;
    final locs = (raw['locations'] as Map?)?.values.toList() ?? const [];
    final location = locs.isNotEmpty && locs.first is Map
        ? (locs.first as Map)['name'] as String?
        : null;
    return EwsCalendarEvent(
      id: id,
      title: title,
      start: start,
      end: end,
      location: location,
      description: raw['description'] as String?,
      allDayStart: allDay ? DateTime.utc(start.year, start.month, start.day) : null,
      allDayEnd: allDay ? DateTime.utc(end.year, end.month, end.day) : null,
      appointmentRevision: raw['updated'] as String? ?? id,
    );
  }

  static Duration _parseIsoDuration(String? iso) {
    if (iso == null || iso.isEmpty) return const Duration(hours: 1);
    final m = RegExp(
      r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
    ).firstMatch(iso);
    if (m == null) return const Duration(hours: 1);
    return Duration(
      days: int.tryParse(m.group(1) ?? '0') ?? 0,
      hours: int.tryParse(m.group(2) ?? '0') ?? 0,
      minutes: int.tryParse(m.group(3) ?? '0') ?? 0,
      seconds: int.tryParse(m.group(4) ?? '0') ?? 0,
    );
  }

  static String _formatIsoDuration(Duration d) {
    final secs = d.inSeconds <= 0 ? 3600 : d.inSeconds;
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    return 'PT${h > 0 ? '${h}H' : ''}${m > 0 ? '${m}M' : ''}${s > 0 || (h == 0 && m == 0) ? '${s}S' : ''}';
  }

  static Map<String, Object?> _encodeEvent(
    TaskListId calendar,
    EwsAppointmentFields fields,
  ) => {
    '@type': 'Event',
    'calendarIds': {calendar.value: true},
    'title': fields.title,
    'start': fields.start.toUtc().toIso8601String().replaceFirst('Z', ''),
    'timeZone': 'Etc/UTC',
    'duration': _formatIsoDuration(fields.end.difference(fields.start)),
    'showWithoutTime': fields.allDay,
    if (fields.description != null) 'description': fields.description,
    if (fields.location != null && fields.location!.isNotEmpty)
      'locations': {
        'l1': {'@type': 'Location', 'name': fields.location},
      },
  };

  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(MailOperationLease lease) =>
      _guard(lease, () async {
        final res = await _rpc.call(_jmapCalendarsCap, [
          ['Calendar/get', <String, Object?>{}, 'c0'],
        ]);
        final data = res.first[1] as Map<String, Object?>;
        final list = data['list'] as List? ?? const [];
        return [
          for (final item in list)
            if (item is Map)
              EwsCalendar(
                id: TaskListId(
                  item['id'] as String? ?? 'default',
                  account: taskAccount,
                ),
                name: item['name'] as String? ?? 'Calendar',
              ),
        ];
      });

  @override
  Future<TaskResult<List<EwsCalendarEvent>>> agenda(
    TaskListId calendar, {
    required DateTime start,
    required DateTime end,
    required MailOperationLease lease,
  }) => _guard(lease, () async {
    final res = await _rpc.call(_jmapCalendarsCap, [
      [
        'CalendarEvent/query',
        {
          'filter': {
            'inCalendars': [calendar.value],
            'after': start.toUtc().toIso8601String(),
            'before': end.toUtc().toIso8601String(),
          },
        },
        'q0',
      ],
      [
        'CalendarEvent/get',
        {
          '#ids': {'resultOf': 'q0', 'name': 'CalendarEvent/query', 'path': '/ids'},
        },
        'g0',
      ],
    ]);
    final getResp = res.where((r) => r[0] == 'CalendarEvent/get').firstOrNull;
    final data = (getResp?[1] as Map?)?.cast<String, Object?>() ?? const {};
    final list = data['list'] as List? ?? const [];
    return [
      for (final item in list)
        if (item is Map) _parseEvent(Map<String, Object?>.from(item)),
    ];
  });

  @override
  Future<TaskResult<EwsCalendarEvent>> openAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease,
  ) => _guard(lease, () async {
    final res = await _rpc.call(_jmapCalendarsCap, [
      [
        'CalendarEvent/get',
        {
          'ids': [observed.id],
        },
        'g0',
      ],
    ]);
    final data = res.first[1] as Map<String, Object?>;
    final list = data['list'] as List? ?? const [];
    if (list.isEmpty || list.first is! Map) {
      throw const _JmapRpcError(MailProblemCode.conflict);
    }
    return _parseEvent(Map<String, Object?>.from(list.first as Map));
  });

  @override
  Future<TaskResult<TaskUnit>> createAppointment(
    TaskListId calendar,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) => _guard(lease, () async {
    if (canWrite != null && !canWrite()) {
      throw const _JmapRpcError(MailProblemCode.cancelled);
    }
    await _rpc.call(_jmapCalendarsCap, [
      [
        'CalendarEvent/set',
        {
          'create': {'e1': _encodeEvent(calendar, fields)},
        },
        's0',
      ],
    ]);
    return TaskUnit.value;
  });

  @override
  Future<TaskResult<TaskUnit>> updateAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) => _guard(lease, () async {
    if (canWrite != null && !canWrite()) {
      throw const _JmapRpcError(MailProblemCode.cancelled);
    }
    await _rpc.call(_jmapCalendarsCap, [
      [
        'CalendarEvent/set',
        {
          'update': {observed.id: _encodeEvent(calendar, fields)},
        },
        's0',
      ],
    ]);
    return TaskUnit.value;
  });

  @override
  Future<TaskResult<TaskUnit>> deleteAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) => _guard(lease, () async {
    if (canWrite != null && !canWrite()) {
      throw const _JmapRpcError(MailProblemCode.cancelled);
    }
    await _rpc.call(_jmapCalendarsCap, [
      [
        'CalendarEvent/set',
        {
          'destroy': [observed.id],
        },
        's0',
      ],
    ]);
    return TaskUnit.value;
  });
}
