import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';

import '../ews/contacts.dart';
import 'configuration.dart';
import 'http.dart';

/// Google People API v1 contact & directory provider implementing
/// [EwsContactProvider] over `https://people.googleapis.com/v1`.
final class ApiGoogleContactProvider implements EwsContactProvider {
  ApiGoogleContactProvider({
    required this.account,
    required this.tokens,
    required this.transport,
    this.limits = const MailCloudLimits(),
  }) {
    limits.validate();
  }

  @override
  final MailAccountId account;
  final MailCloudTokenSource tokens;
  final MailCloudHttpTransport transport;
  final MailCloudLimits limits;

  static const _maxContacts = 2000;
  static const _personFields =
      'names,emailAddresses,phoneNumbers,organizations,metadata';
  static const _updateFields =
      'names,emailAddresses,phoneNumbers,organizations';

  void close() => transport.close();

  static bool _validResourceName(String value) =>
      RegExp(r'^people/[A-Za-z0-9._-]+$').hasMatch(value);

  Uri _uri(String path, [Map<String, String>? query]) => Uri(
    scheme: 'https',
    host: 'people.googleapis.com',
    path: '/v1/$path',
    queryParameters: query,
  );

  Future<MailResult<T>> _run<T>(
    MailOperationLease lease,
    Future<T> Function(String token) action,
  ) async {
    if (lease.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    try {
      lease.checkCurrent();
      final tokenResult = await tokens.accessToken(lease);
      lease.checkCurrent();
      if (tokenResult case MailFailure(:final problem)) {
        return MailFailure(problem);
      }
      final token = (tokenResult as MailSuccess<MailCloudAccessToken>).value;
      if (!token.expiresAt.isAfter(DateTime.now())) {
        return const MailFailure(
          MailProblem(MailProblemCode.authenticationRequired),
        );
      }
      try {
        return MailSuccess(await action(token.value));
      } on _GooglePeopleFailure catch (e) {
        if (e.status == 401) {
          final refreshed = await tokens.accessToken(lease, forceRefresh: true);
          lease.checkCurrent();
          if (refreshed case MailSuccess(:final value)) {
            return MailSuccess(await action(value.value));
          }
        }
        return MailFailure(e.problem);
      }
    } on _GooglePeopleFailure catch (e) {
      return MailFailure(e.problem);
    } on MailCloudException catch (e) {
      return MailFailure(e.problem);
    } on MailCancelled catch (e) {
      return MailFailure(
        MailProblem(
          e.reason == MailCancellationReason.user
              ? MailProblemCode.cancelled
              : MailProblemCode.staleOperation,
        ),
      );
    } on Object {
      return const MailFailure(MailProblem(MailProblemCode.providerFailure));
    }
  }

  Future<Map<String, Object?>> _sendJson(
    MailOperationLease lease,
    String token,
    String method,
    Uri uri, {
    Map<String, Object?>? body,
    bool allowEmpty = false,
  }) async {
    if (uri.scheme != 'https' ||
        uri.host != 'people.googleapis.com' ||
        uri.port != 443) {
      throw const _GooglePeopleFailure(
        MailProblem(MailProblemCode.invalidInput),
      );
    }
    final response = await transport.send(
      MailCloudHttpRequest(
        method: method,
        uri: uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
          if (body != null) 'Content-Type': 'application/json',
        },
        body: body == null ? const [] : utf8.encode(jsonEncode(body)),
      ),
      lease: lease,
      timeout: limits.operationTimeout,
      maxResponseBytes: limits.maxResponseBytes,
    );
    lease.checkCurrent();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final isEtagConflict =
          response.statusCode == 400 &&
          utf8.decode(response.body, allowMalformed: true).contains('etag');
      throw _GooglePeopleFailure(
        isEtagConflict
            ? const MailProblem(MailProblemCode.conflict)
            : _mapStatus(response.statusCode),
        status: response.statusCode,
      );
    }
    if (response.body.isEmpty) {
      if (allowEmpty) return const {};
      throw const _GooglePeopleFailure(
        MailProblem(MailProblemCode.providerFailure),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.body));
    if (decoded is! Map<String, Object?>) {
      throw const _GooglePeopleFailure(
        MailProblem(MailProblemCode.providerFailure),
      );
    }
    return decoded;
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) =>
      _run(lease, (token) async {
        final result = <EwsContact>[];
        String? pageToken;
        final seen = <String>{};
        while (result.length < _maxContacts) {
          final data = await _sendJson(
            lease,
            token,
            'GET',
            _uri('people/me/connections', {
              'personFields': _personFields,
              'pageSize': '100',
              'pageToken': ?pageToken,
            }),
          );
          final items = data['connections'];
          if (items is List<Object?>) {
            for (final raw in items) {
              if (raw is! Map<String, Object?>) continue;
              final parsed = _parsePerson(raw, editable: true);
              if (parsed != null) result.add(parsed);
              if (result.length >= _maxContacts) break;
            }
          }
          final next = data['nextPageToken'];
          if (next is! String || next.isEmpty || !seen.add(next)) break;
          pageToken = next;
        }
        result.sort(
          (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
        );
        return List.unmodifiable(result);
      });

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) {
    final trimmed = query.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final found = <EwsContact>[];
      final data = await _sendJson(
        lease,
        token,
        'GET',
        _uri('people:searchContacts', {
          'query': trimmed,
          'readMask': _updateFields,
          'pageSize': '25',
        }),
      );
      final items = data['results'];
      if (items is List<Object?>) {
        for (final entry in items) {
          if (entry is! Map<String, Object?>) continue;
          final person = entry['person'];
          if (person is Map<String, Object?>) {
            final parsed = _parsePerson(person, editable: false);
            if (parsed != null) found.add(parsed);
          }
        }
      }
      return List.unmodifiable(found);
    });
  }

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) {
    if (fields.values.every((v) => v.trim().isEmpty)) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final data = await _sendJson(
        lease,
        token,
        'POST',
        _uri('people:createContact', const {'personFields': _personFields}),
        body: _personPayload(fields),
      );
      final created = _parsePerson(data, editable: true);
      if (created == null) {
        throw const _GooglePeopleFailure(
          MailProblem(MailProblemCode.providerFailure),
        );
      }
      return created;
    });
  }

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) {
    final id = observed.id;
    if (id == null ||
        !_validResourceName(id) ||
        fields.values.every((v) => v.trim().isEmpty)) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final payload = _personPayload(fields, etag: observed.revision);
      final data = await _sendJson(
        lease,
        token,
        'PATCH',
        _uri('$id:updateContact', const {
          'updatePersonFields': _updateFields,
          'personFields': _personFields,
        }),
        body: payload,
      );
      final updated = _parsePerson(data, editable: true);
      if (updated == null) {
        throw const _GooglePeopleFailure(
          MailProblem(MailProblemCode.providerFailure),
        );
      }
      return updated;
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) {
    final id = observed.id;
    if (id == null || !_validResourceName(id)) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      await _sendJson(
        lease,
        token,
        'DELETE',
        _uri('$id:deleteContact'),
        allowEmpty: true,
      );
      return MailUnit.value;
    });
  }

  static Map<String, Object?> _personPayload(
    Map<EwsContactField, String> fields, {
    String? etag,
  }) {
    String? get(EwsContactField f) {
      final v = fields[f]?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    final given = get(EwsContactField.givenName);
    final family = get(EwsContactField.surname);
    final display = get(EwsContactField.displayName);
    final names = <Map<String, Object?>>[
      if (given != null || family != null || display != null)
        {
          'givenName': ?given,
          'familyName': ?family,
          if (given == null && family == null && display != null)
            'unstructuredName': display,
        },
    ];
    final emails = <Map<String, Object?>>[
      for (final f in const [
        EwsContactField.email1,
        EwsContactField.email2,
        EwsContactField.email3,
      ])
        if (get(f) case final value?) {'value': value},
    ];
    final phones = <Map<String, Object?>>[
      if (get(EwsContactField.businessPhone) case final v?)
        {'value': v, 'type': 'work'},
      if (get(EwsContactField.homePhone) case final v?)
        {'value': v, 'type': 'home'},
      if (get(EwsContactField.mobilePhone) case final v?)
        {'value': v, 'type': 'mobile'},
    ];
    final company = get(EwsContactField.company);
    final title = get(EwsContactField.jobTitle);
    final orgs = <Map<String, Object?>>[
      if (company != null || title != null) {'name': ?company, 'title': ?title},
    ];

    return {
      'etag': ?etag,
      'names': names,
      'emailAddresses': emails,
      'phoneNumbers': phones,
      'organizations': orgs,
    };
  }

  static EwsContact? _parsePerson(
    Map<String, Object?> raw, {
    required bool editable,
  }) {
    final resourceName = raw['resourceName'];
    if (editable && (resourceName is! String || resourceName.isEmpty)) {
      return null;
    }
    final fields = <EwsContactField, String>{};
    void put(EwsContactField f, Object? value) {
      if (value is String && value.trim().isNotEmpty) {
        fields[f] = value.trim();
      }
    }

    if (raw['names'] is List<Object?>) {
      final first = (raw['names']! as List<Object?>)
          .whereType<Map<String, Object?>>()
          .firstOrNull;
      if (first != null) {
        put(EwsContactField.displayName, first['displayName']);
        put(EwsContactField.givenName, first['givenName']);
        put(EwsContactField.surname, first['familyName']);
      }
    }
    if (raw['emailAddresses'] is List<Object?>) {
      final slots = const [
        EwsContactField.email1,
        EwsContactField.email2,
        EwsContactField.email3,
      ];
      var i = 0;
      for (final entry in raw['emailAddresses']! as List<Object?>) {
        if (i >= slots.length) break;
        if (entry is Map<String, Object?> && entry['value'] is String) {
          final addr = (entry['value']! as String).trim();
          if (addr.isNotEmpty) fields[slots[i++]] = addr;
        }
      }
    }
    if (raw['phoneNumbers'] is List<Object?>) {
      for (final entry in raw['phoneNumbers']! as List<Object?>) {
        if (entry is! Map<String, Object?>) continue;
        final value = entry['value'];
        final type = (entry['type'] as String? ?? '').toLowerCase();
        if (value is! String || value.trim().isEmpty) continue;
        if (type.contains('mobile') || type.contains('cell')) {
          fields.putIfAbsent(EwsContactField.mobilePhone, () => value.trim());
        } else if (type.contains('home')) {
          fields.putIfAbsent(EwsContactField.homePhone, () => value.trim());
        } else {
          fields.putIfAbsent(EwsContactField.businessPhone, () => value.trim());
        }
      }
    }
    if (raw['organizations'] is List<Object?>) {
      final first = (raw['organizations']! as List<Object?>)
          .whereType<Map<String, Object?>>()
          .firstOrNull;
      if (first != null) {
        put(EwsContactField.company, first['name']);
        put(EwsContactField.jobTitle, first['title']);
      }
    }

    final etag = raw['etag'] is String ? raw['etag']! as String : null;
    return EwsContact(
      id: editable ? resourceName as String : null,
      revision: editable ? etag : null,
      fields: fields,
    );
  }

  static MailProblem _mapStatus(int status) => MailProblem(switch (status) {
    400 => MailProblemCode.invalidInput,
    401 => MailProblemCode.authenticationRequired,
    403 => MailProblemCode.permissionDenied,
    404 || 409 || 412 => MailProblemCode.conflict,
    429 => MailProblemCode.quotaExceeded,
    >= 500 => MailProblemCode.unavailable,
    _ => MailProblemCode.providerFailure,
  });
}

final class _GooglePeopleFailure implements Exception {
  const _GooglePeopleFailure(this.problem, {this.status});
  final MailProblem problem;
  final int? status;
}
