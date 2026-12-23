import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';

import '../ews/contacts.dart';
import 'configuration.dart';
import 'http.dart';

/// Microsoft Graph Contacts & People directory provider implementing
/// [EwsContactProvider] over `/v1.0/me/contacts` and `/v1.0/me/people`
/// (with `/v1.0/users` fallback for tenant directory lookup).
final class ApiGraphContactProvider implements EwsContactProvider {
  ApiGraphContactProvider({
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

  void close() => transport.close();

  static bool _validId(String value) =>
      value.isNotEmpty &&
      value.length <= 2048 &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f/]'));

  Uri _uri(List<String> segments, [Map<String, String>? query]) => Uri(
    scheme: 'https',
    host: 'graph.microsoft.com',
    pathSegments: ['v1.0', ...segments],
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
      } on _GraphContactFailure catch (e) {
        if (e.status == 401) {
          final refreshed = await tokens.accessToken(lease, forceRefresh: true);
          lease.checkCurrent();
          if (refreshed case MailSuccess(:final value)) {
            return MailSuccess(await action(value.value));
          }
        }
        return MailFailure(e.problem);
      }
    } on _GraphContactFailure catch (e) {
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
    Map<String, String> extraHeaders = const {},
    bool allowEmpty = false,
  }) async {
    if (uri.scheme != 'https' ||
        uri.host != 'graph.microsoft.com' ||
        uri.port != 443) {
      throw const _GraphContactFailure(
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
      throw _GraphContactFailure(
        _mapStatus(response.statusCode),
        status: response.statusCode,
      );
    }
    if (response.body.isEmpty) {
      if (allowEmpty) return const {};
      throw const _GraphContactFailure(
        MailProblem(MailProblemCode.providerFailure),
      );
    }
    final decoded = jsonDecode(utf8.decode(response.body));
    if (decoded is! Map<String, Object?>) {
      throw const _GraphContactFailure(
        MailProblem(MailProblemCode.providerFailure),
      );
    }
    return decoded;
  }

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) => _run(lease, (token) async {
    final result = <EwsContact>[];
    Uri? next = _uri(
      ['me', 'contacts'],
      {
        r'$top': '100',
        r'$select':
            'id,changeKey,fileAs,displayName,givenName,surname,companyName,jobTitle,emailAddresses,businessPhones,homePhones,mobilePhone',
      },
    );
    final seen = <String>{};
    while (next != null && result.length < _maxContacts) {
      if (!seen.add(next.toString())) break;
      final data = await _sendJson(lease, token, 'GET', next);
      final items = data['value'];
      if (items is! List<Object?>) {
        throw const _GraphContactFailure(
          MailProblem(MailProblemCode.providerFailure),
        );
      }
      for (final raw in items) {
        if (raw is! Map<String, Object?>) continue;
        final parsed = _parseContact(raw);
        if (parsed != null) result.add(parsed);
        if (result.length >= _maxContacts) break;
      }
      final link = data['@odata.nextLink'];
      next = link is String && link.isNotEmpty ? Uri.tryParse(link) : null;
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
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f"]'))) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      // Primary: Graph People API (/me/people?$search="..."), which searches
      // both organization directory and relevant contacts under People.Read.
      try {
        final data = await _sendJson(
          lease,
          token,
          'GET',
          _uri(
            ['me', 'people'],
            {
              r'$search': '"$trimmed"',
              r'$top': '25',
              r'$select':
                  'displayName,givenName,surname,companyName,jobTitle,scoredEmailAddresses,phones',
            },
          ),
        );
        final items = data['value'];
        if (items is List<Object?>) {
          return List.unmodifiable([
            for (final raw in items)
              if (raw is Map<String, Object?>) _parsePerson(raw),
          ]);
        }
      } on _GraphContactFailure catch (e) {
        if (e.status != 403 && e.status != 404) rethrow;
      }

      // Secondary: tenant /v1.0/users directory lookup when People.Read is absent.
      final escaped = trimmed.replaceAll("'", "''");
      final data = await _sendJson(
        lease,
        token,
        'GET',
        _uri(
          ['users'],
          {
            r'$filter':
                "startsWith(displayName,'$escaped') or startsWith(mail,'$escaped')",
            r'$top': '25',
            r'$select':
                'displayName,givenName,surname,companyName,jobTitle,mail,businessPhones,mobilePhone',
          },
        ),
      );
      final items = data['value'];
      if (items is! List<Object?>) return const [];
      return List.unmodifiable([
        for (final raw in items)
          if (raw is Map<String, Object?>) _parseUser(raw),
      ]);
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
        _uri(['me', 'contacts']),
        body: _contactPayload(fields),
      );
      final created = _parseContact(data);
      if (created == null) {
        throw const _GraphContactFailure(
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
        !_validId(id) ||
        fields.values.every((v) => v.trim().isEmpty)) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final headers = <String, String>{
        if (observed.revision != null && observed.revision!.isNotEmpty)
          'If-Match': observed.revision!,
      };
      final data = await _sendJson(
        lease,
        token,
        'PATCH',
        _uri(['me', 'contacts', id]),
        body: _contactPayload(fields),
        extraHeaders: headers,
      );
      final updated = _parseContact(data);
      if (updated == null) {
        throw const _GraphContactFailure(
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
    if (id == null || !_validId(id)) {
      return Future.value(
        const MailFailure(MailProblem(MailProblemCode.invalidInput)),
      );
    }
    return _run(lease, (token) async {
      final headers = <String, String>{
        if (observed.revision != null && observed.revision!.isNotEmpty)
          'If-Match': observed.revision!,
      };
      await _sendJson(
        lease,
        token,
        'DELETE',
        _uri(['me', 'contacts', id]),
        extraHeaders: headers,
        allowEmpty: true,
      );
      return MailUnit.value;
    });
  }

  static Map<String, Object?> _contactPayload(
    Map<EwsContactField, String> fields,
  ) {
    String? get(EwsContactField f) {
      final v = fields[f]?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    final emails = <Map<String, String>>[
      for (final f in const [
        EwsContactField.email1,
        EwsContactField.email2,
        EwsContactField.email3,
      ])
        if (get(f) case final address?)
          {
            'address': address,
            'name': get(EwsContactField.displayName) ?? address,
          },
    ];
    return {
      'fileAs': ?get(EwsContactField.fileAs),
      'displayName': ?get(EwsContactField.displayName),
      'givenName': ?get(EwsContactField.givenName),
      'surname': ?get(EwsContactField.surname),
      'companyName': ?get(EwsContactField.company),
      'jobTitle': ?get(EwsContactField.jobTitle),
      'emailAddresses': emails,
      'businessPhones': [?get(EwsContactField.businessPhone)],
      'homePhones': [?get(EwsContactField.homePhone)],
      'mobilePhone': get(EwsContactField.mobilePhone),
    };
  }

  static EwsContact? _parseContact(Map<String, Object?> raw) {
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final fields = <EwsContactField, String>{};
    void put(EwsContactField f, Object? value) {
      if (value is String && value.trim().isNotEmpty) {
        fields[f] = value.trim();
      }
    }

    put(EwsContactField.fileAs, raw['fileAs']);
    put(EwsContactField.displayName, raw['displayName']);
    put(EwsContactField.givenName, raw['givenName']);
    put(EwsContactField.surname, raw['surname']);
    put(EwsContactField.company, raw['companyName']);
    put(EwsContactField.jobTitle, raw['jobTitle']);
    put(EwsContactField.mobilePhone, raw['mobilePhone']);

    if (raw['emailAddresses'] is List<Object?>) {
      final slots = const [
        EwsContactField.email1,
        EwsContactField.email2,
        EwsContactField.email3,
      ];
      var i = 0;
      for (final entry in raw['emailAddresses']! as List<Object?>) {
        if (i >= slots.length) break;
        if (entry is Map<String, Object?> && entry['address'] is String) {
          final addr = (entry['address']! as String).trim();
          if (addr.isNotEmpty) fields[slots[i++]] = addr;
        }
      }
    }
    if (raw['businessPhones'] is List<Object?>) {
      final first = (raw['businessPhones']! as List<Object?>)
          .whereType<String>()
          .firstOrNull;
      put(EwsContactField.businessPhone, first);
    }
    if (raw['homePhones'] is List<Object?>) {
      final first = (raw['homePhones']! as List<Object?>)
          .whereType<String>()
          .firstOrNull;
      put(EwsContactField.homePhone, first);
    }

    final changeKey = raw['changeKey'] is String
        ? raw['changeKey']! as String
        : null;
    return EwsContact(id: id, revision: changeKey, fields: fields);
  }

  static EwsContact _parsePerson(Map<String, Object?> raw) {
    final fields = <EwsContactField, String>{};
    void put(EwsContactField f, Object? value) {
      if (value is String && value.trim().isNotEmpty) {
        fields[f] = value.trim();
      }
    }

    put(EwsContactField.displayName, raw['displayName']);
    put(EwsContactField.givenName, raw['givenName']);
    put(EwsContactField.surname, raw['surname']);
    put(EwsContactField.company, raw['companyName']);
    put(EwsContactField.jobTitle, raw['jobTitle']);
    if (raw['scoredEmailAddresses'] is List<Object?>) {
      final slots = const [
        EwsContactField.email1,
        EwsContactField.email2,
        EwsContactField.email3,
      ];
      var i = 0;
      for (final entry in raw['scoredEmailAddresses']! as List<Object?>) {
        if (i >= slots.length) break;
        if (entry is Map<String, Object?> && entry['address'] is String) {
          final addr = (entry['address']! as String).trim();
          if (addr.isNotEmpty) fields[slots[i++]] = addr;
        }
      }
    }
    if (raw['phones'] is List<Object?>) {
      for (final entry in raw['phones']! as List<Object?>) {
        if (entry is! Map<String, Object?>) continue;
        final num = entry['number'];
        final type = (entry['type'] as String? ?? '').toLowerCase();
        if (num is! String || num.trim().isEmpty) continue;
        if (type == 'mobile') {
          fields.putIfAbsent(EwsContactField.mobilePhone, () => num.trim());
        } else if (type == 'home') {
          fields.putIfAbsent(EwsContactField.homePhone, () => num.trim());
        } else {
          fields.putIfAbsent(EwsContactField.businessPhone, () => num.trim());
        }
      }
    }
    return EwsContact(fields: fields);
  }

  static EwsContact _parseUser(Map<String, Object?> raw) {
    final fields = <EwsContactField, String>{};
    void put(EwsContactField f, Object? value) {
      if (value is String && value.trim().isNotEmpty) {
        fields[f] = value.trim();
      }
    }

    put(EwsContactField.displayName, raw['displayName']);
    put(EwsContactField.givenName, raw['givenName']);
    put(EwsContactField.surname, raw['surname']);
    put(EwsContactField.company, raw['companyName']);
    put(EwsContactField.jobTitle, raw['jobTitle']);
    put(EwsContactField.email1, raw['mail']);
    put(EwsContactField.mobilePhone, raw['mobilePhone']);
    if (raw['businessPhones'] is List<Object?>) {
      final first = (raw['businessPhones']! as List<Object?>)
          .whereType<String>()
          .firstOrNull;
      put(EwsContactField.businessPhone, first);
    }
    return EwsContact(fields: fields);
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

final class _GraphContactFailure implements Exception {
  const _GraphContactFailure(this.problem, {this.status});
  final MailProblem problem;
  final int? status;
}
