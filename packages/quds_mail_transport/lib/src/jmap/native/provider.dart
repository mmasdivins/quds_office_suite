import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import '../../ews/configuration.dart';
import '../configuration.dart';

const _capCore = 'urn:ietf:params:jmap:core';
const _capMail = 'urn:ietf:params:jmap:mail';
const _capSubmission = 'urn:ietf:params:jmap:submission';

final class _JmapError implements Exception {
  const _JmapError(this.code, {this.mutationMayHaveOccurred = false});
  final MailProblemCode code;
  final bool mutationMayHaveOccurred;
}

final class _JmapSession {
  const _JmapSession({
    required this.accountId,
    required this.apiUrl,
    required this.downloadUrlTemplate,
    required this.uploadUrlTemplate,
    required this.supportsSubmission,
    this.eventSourceUrlTemplate,
  });

  final String accountId;
  final Uri apiUrl;
  final String downloadUrlTemplate;
  final String uploadUrlTemplate;
  final bool supportsSubmission;
  final String? eventSourceUrlTemplate;
}

/// Native JMAP (RFC 8620 / RFC 8621) mail, search, folder management, and
/// submission provider over verified HTTPS.
final class NativeMailJmapProvider implements MailJmapProvider {
  NativeMailJmapProvider({
    required this.configuration,
    required this.credentialStore,
    required this.codec,
    this.limits = const MailJmapLimits(),
  }) {
    limits.validate();
  }

  final MailJmapConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailCodec codec;
  final MailJmapLimits limits;

  _JmapSession? _session;
  bool _busy = false;

  @override
  MailAccountId get account => configuration.account;

  @override
  Set<MailProviderSearchField> get searchFields => const {
    MailProviderSearchField.any,
    MailProviderSearchField.body,
    MailProviderSearchField.subject,
    MailProviderSearchField.from,
    MailProviderSearchField.to,
  };

  MailFailure<T> _failure<T>(
    MailProblemCode code, {
    bool mutationMayHaveOccurred = false,
  }) => MailFailure(
    MailProblem(
      code,
      mutationMayHaveOccurred: mutationMayHaveOccurred,
      retryAfter:
          code == MailProblemCode.unavailable ||
              code == MailProblemCode.providerFailure
          ? limits.retryAfter
          : null,
    ),
  );

  bool _validId(String value) =>
      value.isNotEmpty &&
      value.length <= 1024 &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f]'));

  bool _mailboxValid(MailMailboxId mailbox) =>
      mailbox.account == account && _validId(mailbox.value);

  bool _identityValid(MailRemoteIdentity identity) =>
      identity is MailOpaqueIdentity &&
      identity.account == account &&
      identity.provider == MailProviderKind.jmap &&
      _validId(identity.value);

  MailOpaqueIdentity _identity(String emailId) => MailOpaqueIdentity(
    account: account,
    provider: MailProviderKind.jmap,
    value: emailId,
  );

  MailMessageId _messageId(MailOpaqueIdentity identity) => MailMessageId(
    'jmap:${sha256.convert(utf8.encode('${account.value}|${identity.value}')).toString()}',
  );

  Future<MailResult<T>> _run<T>(
    MailOperationLease lease,
    Future<T> Function(HttpClient client, String authHeader) action, {
    Duration? timeoutOverride,
  }) async {
    if (lease.account != account) return _failure(MailProblemCode.invalidInput);
    if (_busy) return _failure(MailProblemCode.unavailable);
    _busy = true;
    try {
      lease.checkCurrent();
      final credRes = await credentialStore.load(configuration.credential);
      lease.checkCurrent();
      if (credRes case MailFailure(:final problem)) {
        return MailFailure(problem);
      }
      final record = (credRes as MailSuccess<MailCredentialRecord?>).value;
      if (record == null || record.reference != configuration.credential) {
        return _failure(MailProblemCode.authenticationRequired);
      }
      final bytes = record.opaqueData.bytes;
      if (bytes.isEmpty || bytes.length > limits.maxCredentialBytes) {
        return _failure(MailProblemCode.invalidInput);
      }
      final secret = utf8.decode(bytes);
      if (secret.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        return _failure(MailProblemCode.invalidInput);
      }
      final authHeader = switch (configuration.authentication) {
        MailJmapAuthentication.bearer => () {
          if (secret.contains(RegExp(r'[\x00-\x20\x7f]'))) {
            throw const _JmapError(MailProblemCode.invalidInput);
          }
          return 'Bearer $secret';
        }(),
        MailJmapAuthentication.basic =>
          'Basic ${base64Encode(utf8.encode('${configuration.username}:$secret'))}',
      };

      final effectiveTimeout = timeoutOverride ?? limits.operationTimeout;
      final client = HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionTimeout = effectiveTimeout
        ..idleTimeout = effectiveTimeout;
      final poll = Timer.periodic(limits.cancellationPollInterval, (_) {
        if (!lease.isCurrent) client.close(force: true);
      });
      final deadline = Timer(effectiveTimeout, () => client.close(force: true));
      try {
        final value = await action(
          client,
          authHeader,
        ).timeout(effectiveTimeout);
        lease.checkCurrent();
        return MailSuccess(value);
      } finally {
        poll.cancel();
        deadline.cancel();
        client.close(force: true);
      }
    } on MailCancelled catch (error) {
      return _failure(
        error.reason == MailCancellationReason.user
            ? MailProblemCode.cancelled
            : MailProblemCode.staleOperation,
      );
    } on _JmapError catch (error) {
      return _failure(
        error.code,
        mutationMayHaveOccurred: error.mutationMayHaveOccurred,
      );
    } on TimeoutException {
      return _failure(MailProblemCode.unavailable);
    } on IOException {
      return _failure(MailProblemCode.unavailable);
    } on Object {
      return _failure(MailProblemCode.providerFailure);
    } finally {
      _busy = false;
    }
  }

  static bool _isSecureUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.hasAuthority &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  Future<({int status, Uint8List bytes})> _httpSend(
    HttpClient client,
    String authHeader,
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    bool allowRedirect = false,
    bool mutation = false,
    int? maxResponseBytes,
  }) async {
    var current = uri;
    final cap = maxResponseBytes ?? limits.maxResponseBytes;
    for (var hop = 0; ; hop++) {
      if (!_isSecureUri(current)) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final req = await client.openUrl(method, current);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      req.headers.set(HttpHeaders.userAgentHeader, 'CrispOffice JMAP');
      if (contentType != null) {
        req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      }
      if (body != null) {
        if (body.length > limits.maxRequestBytes) {
          throw const _JmapError(MailProblemCode.quotaExceeded);
        }
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close();
      final code = res.statusCode;
      if (allowRedirect &&
          const {301, 302, 307, 308}.contains(code) &&
          hop < 3) {
        await res.drain<void>();
        final loc = res.headers.value(HttpHeaders.locationHeader);
        if (loc != null && loc.isNotEmpty) {
          final next = current.resolve(loc);
          if (_isSecureUri(next) &&
              next.host.toLowerCase() == current.host.toLowerCase()) {
            current = next;
            continue;
          }
        }
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (builder.length + chunk.length > cap) {
          throw _JmapError(
            MailProblemCode.quotaExceeded,
            mutationMayHaveOccurred: mutation,
          );
        }
        builder.add(chunk);
      }
      if (code == 401) {
        throw _JmapError(
          MailProblemCode.authenticationRequired,
          mutationMayHaveOccurred: mutation,
        );
      }
      if (code == 403) {
        throw _JmapError(
          MailProblemCode.permissionDenied,
          mutationMayHaveOccurred: mutation,
        );
      }
      if (code == 429) {
        throw _JmapError(
          MailProblemCode.quotaExceeded,
          mutationMayHaveOccurred: mutation,
        );
      }
      if (code >= 500) {
        throw _JmapError(
          MailProblemCode.unavailable,
          mutationMayHaveOccurred: mutation,
        );
      }
      return (status: code, bytes: builder.takeBytes());
    }
  }

  Future<_JmapSession> _ensureSession(
    HttpClient client,
    String authHeader,
  ) async {
    final existing = _session;
    if (existing != null) return existing;

    final res = await _httpSend(
      client,
      authHeader,
      'GET',
      configuration.sessionEndpoint,
      allowRedirect: true,
    );
    if (res.status != 200) {
      throw const _JmapError(MailProblemCode.providerFailure);
    }
    final decoded = jsonDecode(utf8.decode(res.bytes));
    if (decoded is! Map<String, Object?>) {
      throw const _JmapError(MailProblemCode.providerFailure);
    }
    final capabilities = decoded['capabilities'];
    final caps = capabilities is Map<String, Object?>
        ? capabilities
        : const <String, Object?>{};
    if (!caps.containsKey(_capCore) || !caps.containsKey(_capMail)) {
      throw const _JmapError(MailProblemCode.unsupported);
    }
    final primary = decoded['primaryAccounts'];
    final accountId = primary is Map<String, Object?>
        ? primary[_capMail] as String?
        : null;
    final apiUrlStr = decoded['apiUrl'] as String?;
    final downloadUrl = decoded['downloadUrl'] as String?;
    final uploadUrl = decoded['uploadUrl'] as String?;
    final apiUri = apiUrlStr == null ? null : Uri.tryParse(apiUrlStr);
    if (accountId == null ||
        accountId.isEmpty ||
        apiUri == null ||
        !_isSecureUri(apiUri) ||
        downloadUrl == null ||
        downloadUrl.isEmpty ||
        uploadUrl == null ||
        uploadUrl.isEmpty) {
      throw const _JmapError(MailProblemCode.providerFailure);
    }
    final eventSourceUrl = decoded['eventSourceUrl'] as String?;
    final session = _JmapSession(
      accountId: accountId,
      apiUrl: apiUri,
      downloadUrlTemplate: downloadUrl,
      uploadUrlTemplate: uploadUrl,
      supportsSubmission: caps.containsKey(_capSubmission),
      eventSourceUrlTemplate:
          eventSourceUrl != null && eventSourceUrl.isNotEmpty
          ? eventSourceUrl
          : null,
    );
    _session = session;
    return session;
  }

  Future<List<List<Object?>>> _call(
    HttpClient client,
    String authHeader,
    _JmapSession session,
    List<List<Object?>> methodCalls, {
    List<String> using = const [_capCore, _capMail],
    bool mutation = false,
  }) async {
    final payload = utf8.encode(
      jsonEncode({'using': using, 'methodCalls': methodCalls}),
    );
    final res = await _httpSend(
      client,
      authHeader,
      'POST',
      session.apiUrl,
      body: payload,
      contentType: 'application/json',
      mutation: mutation,
    );
    if (res.status != 200) {
      throw _JmapError(
        MailProblemCode.providerFailure,
        mutationMayHaveOccurred: mutation,
      );
    }
    final decoded = jsonDecode(utf8.decode(res.bytes));
    if (decoded is! Map<String, Object?> ||
        decoded['methodResponses'] is! List<Object?>) {
      throw _JmapError(
        MailProblemCode.providerFailure,
        mutationMayHaveOccurred: mutation,
      );
    }
    return [
      for (final item in decoded['methodResponses']! as List<Object?>)
        if (item is List<Object?>) item,
    ];
  }

  static Map<String, Object?> _expectMethod(
    List<List<Object?>> responses,
    String callId,
    String expectedName, {
    bool mutation = false,
  }) {
    for (final resp in responses) {
      if (resp.length >= 3 && resp[2] == callId) {
        final name = resp[0];
        final args = resp[1];
        if (name == 'error') {
          final type = args is Map<String, Object?> ? args['type'] : null;
          if (type == 'cannotCalculateChanges') {
            throw const _JmapCannotCalculateChanges();
          }
          if (type == 'forbidden') {
            throw _JmapError(
              MailProblemCode.permissionDenied,
              mutationMayHaveOccurred: mutation,
            );
          }
          throw _JmapError(
            type == 'invalidArguments'
                ? MailProblemCode.invalidInput
                : MailProblemCode.providerFailure,
            mutationMayHaveOccurred: mutation,
          );
        }
        if (name == expectedName && args is Map<String, Object?>) {
          return args;
        }
      }
    }
    throw _JmapError(
      MailProblemCode.providerFailure,
      mutationMayHaveOccurred: mutation,
    );
  }

  static const _emailHeaderProperties = [
    'id',
    'subject',
    'from',
    'to',
    'cc',
    'bcc',
    'replyTo',
    'sentAt',
    'receivedAt',
    'messageId',
    'inReplyTo',
    'references',
    'keywords',
    'mailboxIds',
  ];

  MailHeaderRecord _parseEmailHeader(Map<String, Object?> raw) {
    final id = raw['id'] as String? ?? '';
    if (!_validId(id)) {
      throw const _JmapError(MailProblemCode.providerFailure);
    }
    List<MailAddress> addrs(Object? value) {
      if (value is! List<Object?>) return const [];
      return [
        for (final item in value)
          if (item is Map<String, Object?> &&
              item['email'] is String &&
              (item['email']! as String).trim().isNotEmpty)
            MailAddress(
              (item['email']! as String).trim(),
              displayName:
                  item['name'] is String &&
                      (item['name']! as String).trim().isNotEmpty
                  ? (item['name']! as String).trim()
                  : null,
            ),
      ];
    }

    String? firstString(Object? value) {
      if (value is List<Object?>) {
        final first = value.whereType<String>().firstOrNull?.trim();
        return first == null || first.isEmpty ? null : first;
      }
      if (value is String && value.trim().isNotEmpty) return value.trim();
      return null;
    }

    final sentStr = (raw['sentAt'] ?? raw['receivedAt']) as String?;
    final sentAt = sentStr == null ? null : DateTime.tryParse(sentStr)?.toUtc();
    final kw = raw['keywords'] is Map<String, Object?>
        ? raw['keywords']! as Map<String, Object?>
        : const <String, Object?>{};
    final identity = _identity(id);

    return MailHeaderRecord(
      id: _messageId(identity),
      remote: identity,
      envelope: MailEnvelope(
        subject: (raw['subject'] as String?) ?? '',
        from: addrs(raw['from']),
        to: addrs(raw['to']),
        cc: addrs(raw['cc']),
        bcc: addrs(raw['bcc']),
        replyTo: addrs(raw['replyTo']),
        sentAt: sentAt,
        messageId: firstString(raw['messageId']),
        inReplyTo: firstString(raw['inReplyTo']),
        references: raw['references'] is List<Object?>
            ? (raw['references']! as List<Object?>).whereType<String>().toList()
            : const [],
      ),
      flags: MailMessageFlags(
        isRead: kw[r'$seen'] == true,
        isFlagged: kw[r'$flagged'] == true,
        isAnswered: kw[r'$answered'] == true,
        isDraft: kw[r'$draft'] == true,
      ),
    );
  }

  Future<List<Map<String, Object?>>> _rawMailboxes(
    HttpClient client,
    String authHeader,
    _JmapSession session,
  ) async {
    final responses = await _call(client, authHeader, session, [
      [
        'Mailbox/get',
        {'accountId': session.accountId, 'ids': null},
        'm0',
      ],
    ]);
    final args = _expectMethod(responses, 'm0', 'Mailbox/get');
    final list = args['list'];
    if (list is! List<Object?>) {
      throw const _JmapError(MailProblemCode.providerFailure);
    }
    return list.whereType<Map<String, Object?>>().toList();
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(MailOperationLease lease) =>
      _run(lease, (client, authHeader) async {
        final session = await _ensureSession(client, authHeader);
        return MailCapabilities([
          MailCapability.mail,
          MailCapability.folders,
          MailCapability.search,
          MailCapability.move,
          MailCapability.delete,
          MailCapability.archive,
          MailCapability.drafts,
          if (session.supportsSubmission) MailCapability.send,
        ]);
      });

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) => _run(lease, (client, authHeader) async {
    final session = await _ensureSession(client, authHeader);
    final raw = await _rawMailboxes(client, authHeader, session);
    final boxes = <MailMailbox>[];
    for (final m in raw) {
      final id = m['id'];
      final name = m['name'];
      if (id is! String || !_validId(id) || name is! String) continue;
      final role = (m['role'] as String?)?.toLowerCase();
      final total = m['totalEmails'] is int ? m['totalEmails']! as int : null;
      boxes.add(
        MailMailbox(
          id: MailMailboxId(id, account: account),
          displayName: name,
          isInbox: role == 'inbox',
          totalCount: total,
        ),
      );
      if (boxes.length >= limits.maxMailboxes) break;
    }
    return List.unmodifiable(boxes);
  });

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox) || limit < 1 || limit > limits.maxPageSize) {
      return _failure(MailProblemCode.invalidInput);
    }
    var position = 0;
    if (cursor != null) {
      if (cursor.mailbox != mailbox) {
        return _failure(MailProblemCode.invalidInput);
      }
      final parsed = int.tryParse(cursor.value);
      if (parsed == null || parsed < 0) {
        return _failure(MailProblemCode.invalidInput);
      }
      position = parsed;
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final responses = await _call(client, authHeader, session, [
        [
          'Email/query',
          {
            'accountId': session.accountId,
            'filter': {'inMailbox': mailbox.value},
            'sort': [
              {'property': 'receivedAt', 'isAscending': false},
            ],
            'position': position,
            'limit': limit,
          },
          'q0',
        ],
        [
          'Email/get',
          {
            'accountId': session.accountId,
            '#ids': {'resultOf': 'q0', 'name': 'Email/query', 'path': '/ids'},
            'properties': _emailHeaderProperties,
          },
          'g0',
        ],
      ]);
      final q = _expectMethod(responses, 'q0', 'Email/query');
      final g = _expectMethod(responses, 'g0', 'Email/get');
      final ids = (q['ids'] as List<Object?>? ?? const []).whereType<String>();
      final byId = <String, Map<String, Object?>>{
        for (final item
            in (g['list'] as List<Object?>? ?? const [])
                .whereType<Map<String, Object?>>())
          if (item['id'] is String) item['id']! as String: item,
      };
      final records = <MailHeaderRecord>[
        for (final id in ids)
          if (byId[id] case final item?) _parseEmailHeader(item),
      ];
      final total = q['total'] is int ? q['total']! as int : null;
      final nextPos = position + records.length;
      final hasMore = total != null ? nextPos < total : records.length >= limit;
      return MailHeaderPage(
        messages: records,
        next: hasMore ? MailCursor(mailbox: mailbox, value: '$nextPos') : null,
      );
    });
  }

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox) || limit < 1 || limit > limits.maxPageSize) {
      return _failure(MailProblemCode.invalidInput);
    }
    if (cursor != null && cursor.mailbox != mailbox) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);

      Future<MailSyncPage> fullSnapshot() async {
        final responses = await _call(client, authHeader, session, [
          [
            'Email/query',
            {
              'accountId': session.accountId,
              'filter': {'inMailbox': mailbox.value},
              'sort': [
                {'property': 'receivedAt', 'isAscending': false},
              ],
              'limit': limit,
            },
            'q0',
          ],
          [
            'Email/get',
            {
              'accountId': session.accountId,
              '#ids': {'resultOf': 'q0', 'name': 'Email/query', 'path': '/ids'},
              'properties': _emailHeaderProperties,
            },
            'g0',
          ],
        ]);
        final g = _expectMethod(responses, 'g0', 'Email/get');
        final state = g['state'] as String? ?? '';
        if (state.isEmpty) {
          throw const _JmapError(MailProblemCode.providerFailure);
        }
        final upserts = [
          for (final item
              in (g['list'] as List<Object?>? ?? const [])
                  .whereType<Map<String, Object?>>())
            _parseEmailHeader(item),
        ];
        return MailSyncPage(
          mailbox: mailbox,
          upserts: upserts,
          tombstones: const [],
          next: MailCursor(mailbox: mailbox, value: state),
          hasMore: false,
          resetRequired: true,
        );
      }

      if (cursor == null || cursor.value.isEmpty) {
        return fullSnapshot();
      }

      try {
        final responses = await _call(client, authHeader, session, [
          [
            'Email/changes',
            {
              'accountId': session.accountId,
              'sinceState': cursor.value,
              'maxChanges': limit,
            },
            'c0',
          ],
        ]);
        final c = _expectMethod(responses, 'c0', 'Email/changes');
        final newState = c['newState'] as String? ?? '';
        if (newState.isEmpty) {
          throw const _JmapError(MailProblemCode.providerFailure);
        }
        final created = (c['created'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList();
        final updated = (c['updated'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList();
        final destroyed = (c['destroyed'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList();
        final hasMore = c['hasMoreChanges'] == true;

        final fetchIds = <String>{...created, ...updated}.toList();
        final upserts = <MailHeaderRecord>[];
        final tombstones = <MailRemoteIdentity>[
          for (final id in destroyed) _identity(id),
        ];

        if (fetchIds.isNotEmpty) {
          final getResponses = await _call(client, authHeader, session, [
            [
              'Email/get',
              {
                'accountId': session.accountId,
                'ids': fetchIds,
                'properties': _emailHeaderProperties,
              },
              'g0',
            ],
          ]);
          final g = _expectMethod(getResponses, 'g0', 'Email/get');
          for (final item
              in (g['list'] as List<Object?>? ?? const [])
                  .whereType<Map<String, Object?>>()) {
            final idsMap = item['mailboxIds'];
            final inBox =
                idsMap is Map<String, Object?> && idsMap[mailbox.value] == true;
            if (inBox) {
              upserts.add(_parseEmailHeader(item));
            } else if (item['id'] is String && updated.contains(item['id'])) {
              tombstones.add(_identity(item['id']! as String));
            }
          }
          for (final missing
              in (g['notFound'] as List<Object?>? ?? const [])
                  .whereType<String>()) {
            tombstones.add(_identity(missing));
          }
        }

        return MailSyncPage(
          mailbox: mailbox,
          upserts: upserts,
          tombstones: tombstones,
          next: MailCursor(mailbox: mailbox, value: newState),
          hasMore: hasMore,
          resetRequired: false,
        );
      } on _JmapCannotCalculateChanges {
        return fullSnapshot();
      }
    });
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    budget.validate();
    if (!_identityValid(identity)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = identity as MailOpaqueIdentity;
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final responses = await _call(client, authHeader, session, [
        [
          'Email/get',
          {
            'accountId': session.accountId,
            'ids': [remote.value],
            'properties': ['id', 'blobId'],
          },
          'g0',
        ],
      ]);
      final g = _expectMethod(responses, 'g0', 'Email/get');
      final list = (g['list'] as List<Object?>? ?? const [])
          .whereType<Map<String, Object?>>();
      final item = list.firstOrNull;
      final blobId = item?['blobId'] as String?;
      if (blobId == null || blobId.isEmpty) {
        throw const _JmapError(MailProblemCode.conflict);
      }
      final urlStr = session.downloadUrlTemplate
          .replaceAll('{accountId}', Uri.encodeComponent(session.accountId))
          .replaceAll('{blobId}', Uri.encodeComponent(blobId))
          .replaceAll('{name}', 'message.eml')
          .replaceAll('{type}', Uri.encodeComponent('message/rfc822'));
      final downloadUri = Uri.tryParse(urlStr);
      if (downloadUri == null || !_isSecureUri(downloadUri)) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final rawRes = await _httpSend(
        client,
        authHeader,
        'GET',
        downloadUri,
        maxResponseBytes: budget.maxRawBytes,
      );
      if (rawRes.status != 200) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final parsed = codec.parse(
        rawRes.bytes,
        budget: budget,
        cancellation: lease.cancellation,
      );
      final msg = parsed.message;
      if (msg == null) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      return MailMessage(
        raw: msg.raw,
        envelope: msg.envelope,
        body: msg.body,
        attachments: msg.attachments,
        cryptoStatus: msg.cryptoStatus,
        localId: _messageId(remote),
        remoteIdentity: remote,
      );
    });
  }

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async {
    if (!_identityValid(operation.message) || !_validId(operation.id)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = operation.message as MailOpaqueIdentity;
    if (operation is MailMove && !_mailboxValid(operation.destination)) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      Map<String, Object?>? patch;
      List<String>? destroy;

      switch (operation) {
        case MailSetRead(:final read):
          patch = {r'keywords/$seen': read ? true : null};
        case MailSetFlagged(:final flagged):
          patch = {r'keywords/$flagged': flagged ? true : null};
        case MailMove(:final destination):
          patch = {
            'mailboxIds': {destination.value: true},
          };
        case MailDelete():
          final boxes = await _rawMailboxes(client, authHeader, session);
          final trash = boxes
              .where((m) => (m['role'] as String?)?.toLowerCase() == 'trash')
              .firstOrNull;
          final trashId = trash?['id'] as String?;
          if (trashId != null && trashId.isNotEmpty) {
            patch = {
              'mailboxIds': {trashId: true},
            };
          } else {
            destroy = [remote.value];
          }
        case MailArchive():
          final boxes = await _rawMailboxes(client, authHeader, session);
          final archive = boxes
              .where((m) => (m['role'] as String?)?.toLowerCase() == 'archive')
              .firstOrNull;
          final archiveId = archive?['id'] as String?;
          if (archiveId == null || archiveId.isEmpty) {
            throw const _JmapError(MailProblemCode.unsupported);
          }
          patch = {
            'mailboxIds': {archiveId: true},
          };
      }

      final responses = await _call(client, authHeader, session, [
        [
          'Email/set',
          {
            'accountId': session.accountId,
            if (patch != null) 'update': {remote.value: patch},
            'destroy': ?destroy,
          },
          's0',
        ],
      ], mutation: true);
      final s = _expectMethod(responses, 's0', 'Email/set', mutation: true);
      final notUpdated = s['notUpdated'];
      final notDestroyed = s['notDestroyed'];
      if ((notUpdated is Map && notUpdated.containsKey(remote.value)) ||
          (notDestroyed is Map && notDestroyed.containsKey(remote.value))) {
        throw const _JmapError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async {
    if (!request.isValid || !_mailboxValid(request.mailbox)) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final filter = <String, Object?>{
        'inMailbox': request.mailbox.value,
        switch (request.field) {
          MailProviderSearchField.any => 'text',
          MailProviderSearchField.body => 'body',
          MailProviderSearchField.subject => 'subject',
          MailProviderSearchField.from => 'from',
          MailProviderSearchField.to => 'to',
        }: request.query,
        if (request.receivedAfter case final after?)
          'after': after.toUtc().toIso8601String(),
        if (request.receivedBefore case final before?)
          'before': before.toUtc().toIso8601String(),
      };
      final responses = await _call(client, authHeader, session, [
        [
          'Email/query',
          {
            'accountId': session.accountId,
            'filter': filter,
            'sort': [
              {'property': 'receivedAt', 'isAscending': false},
            ],
            'limit': request.maxResults,
            'calculateTotal': true,
          },
          'q0',
        ],
        [
          'Email/get',
          {
            'accountId': session.accountId,
            '#ids': {'resultOf': 'q0', 'name': 'Email/query', 'path': '/ids'},
            'properties': _emailHeaderProperties,
          },
          'g0',
        ],
      ]);
      final q = _expectMethod(responses, 'q0', 'Email/query');
      final g = _expectMethod(responses, 'g0', 'Email/get');
      final ids = (q['ids'] as List<Object?>? ?? const []).whereType<String>();
      final byId = <String, Map<String, Object?>>{
        for (final item
            in (g['list'] as List<Object?>? ?? const [])
                .whereType<Map<String, Object?>>())
          if (item['id'] is String) item['id']! as String: item,
      };
      final records = [
        for (final id in ids)
          if (byId[id] case final item?) _parseEmailHeader(item),
      ];
      final total = q['total'] is int ? q['total']! as int : null;
      return MailProviderSearchResult(
        mailbox: request.mailbox,
        messages: records,
        hasMore: total != null ? records.length < total : false,
        totalCount: total,
        countPrecision: total != null
            ? MailSearchCountPrecision.exact
            : MailSearchCountPrecision.unknown,
      );
    });
  }

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return _failure(MailProblemCode.invalidInput);
    }
    final hasParent = parentId.isNotEmpty && parentId != '0';
    if (hasParent && !_validId(parentId)) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final responses = await _call(client, authHeader, session, [
        [
          'Mailbox/set',
          {
            'accountId': session.accountId,
            'create': {
              'new-mb': {
                'name': trimmed,
                'parentId': hasParent ? parentId : null,
              },
            },
          },
          'mb0',
        ],
      ], mutation: true);
      final res = _expectMethod(
        responses,
        'mb0',
        'Mailbox/set',
        mutation: true,
      );
      final created = res['created'];
      final entry = created is Map<String, Object?> ? created['new-mb'] : null;
      final id = entry is Map<String, Object?> ? entry['id'] as String? : null;
      if (id == null || !_validId(id)) {
        throw const _JmapError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return MailMailbox(
        id: MailMailboxId(id, account: account),
        displayName: trimmed,
      );
    });
  }

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    final trimmed = displayName.trim();
    if (!_mailboxValid(mailbox) ||
        trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final boxes = await _rawMailboxes(client, authHeader, session);
      final target = boxes.where((m) => m['id'] == mailbox.value).firstOrNull;
      if ((target?['role'] as String?)?.toLowerCase() == 'inbox') {
        throw const _JmapError(MailProblemCode.permissionDenied);
      }
      final responses = await _call(client, authHeader, session, [
        [
          'Mailbox/set',
          {
            'accountId': session.accountId,
            'update': {
              mailbox.value: {
                'name': trimmed,
                if (parentId.isNotEmpty && parentId != '0')
                  'parentId': parentId,
              },
            },
          },
          'mb0',
        ],
      ], mutation: true);
      final res = _expectMethod(
        responses,
        'mb0',
        'Mailbox/set',
        mutation: true,
      );
      final notUpdated = res['notUpdated'];
      if (notUpdated is Map && notUpdated.containsKey(mailbox.value)) {
        throw const _JmapError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox)) return _failure(MailProblemCode.invalidInput);
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final boxes = await _rawMailboxes(client, authHeader, session);
      final target = boxes.where((m) => m['id'] == mailbox.value).firstOrNull;
      if ((target?['role'] as String?)?.toLowerCase() == 'inbox') {
        throw const _JmapError(MailProblemCode.permissionDenied);
      }
      final responses = await _call(client, authHeader, session, [
        [
          'Mailbox/set',
          {
            'accountId': session.accountId,
            'destroy': [mailbox.value],
          },
          'mb0',
        ],
      ], mutation: true);
      final res = _expectMethod(
        responses,
        'mb0',
        'Mailbox/set',
        mutation: true,
      );
      final notDestroyed = res['notDestroyed'];
      if (notDestroyed is Map && notDestroyed.containsKey(mailbox.value)) {
        throw const _JmapError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox)) return _failure(MailProblemCode.invalidInput);
    final clamped = heartbeatSeconds.clamp(1, 240);
    return _run(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      final tpl = session.eventSourceUrlTemplate;
      if (tpl == null) {
        throw const _JmapError(MailProblemCode.unsupported);
      }
      final urlStr = tpl
          .replaceAll('{types}', 'Email')
          .replaceAll('{closeafter}', 'state')
          .replaceAll('{ping}', '$clamped');
      final uri = Uri.tryParse(urlStr);
      if (uri == null || !_isSecureUri(uri)) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      req.headers.set(HttpHeaders.userAgentHeader, 'CrispOffice JMAP');
      final res = await req.close();
      if (res.statusCode == 401) {
        throw const _JmapError(MailProblemCode.authenticationRequired);
      }
      if (res.statusCode == 403) {
        throw const _JmapError(MailProblemCode.permissionDenied);
      }
      if (res.statusCode != 200) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }

      var hasChanges = false;
      var currentEvent = '';
      final dataBuf = StringBuffer();
      final done = Completer<bool>();
      late final StreamSubscription<String> sub;
      sub = res
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (done.isCompleted) return;
              if (line.isEmpty) {
                if (currentEvent == 'state' && dataBuf.isNotEmpty) {
                  try {
                    final obj = jsonDecode(dataBuf.toString());
                    if (obj is Map<String, Object?> &&
                        obj['changed'] is Map<String, Object?>) {
                      final acctChanges =
                          (obj['changed']!
                              as Map<String, Object?>)[session.accountId];
                      if (acctChanges is Map<String, Object?> &&
                          acctChanges.containsKey('Email')) {
                        hasChanges = true;
                        done.complete(true);
                      }
                    }
                  } on Object {
                    // Ignore malformed SSE frame.
                  }
                }
                currentEvent = '';
                dataBuf.clear();
                return;
              }
              if (line.startsWith('event:')) {
                currentEvent = line.substring(6).trim();
              } else if (line.startsWith('data:')) {
                dataBuf.writeln(line.substring(5).trim());
              }
            },
            onDone: () {
              if (!done.isCompleted) done.complete(hasChanges);
            },
            onError: (Object err) {
              if (!done.isCompleted) done.completeError(err);
            },
            cancelOnError: true,
          );
      try {
        final changed = await done.future.timeout(
          Duration(seconds: clamped),
          onTimeout: () => false,
        );
        return (
          hasChanges: changed,
          changedFolderIds: changed ? [mailbox.value] : const <String>[],
          recommendedHeartbeatSeconds: clamped,
        );
      } finally {
        await sub.cancel();
      }
    }, timeoutOverride: Duration(seconds: clamped + 15));
  }

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    if (attemptId.isEmpty) {
      throw ArgumentError('Submission requires a persisted attempt identity.');
    }
    if (message.account != account ||
        lease.account != account ||
        !_validId(attemptId) ||
        message.envelope.recipients.isEmpty) {
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.rejected,
        problem: const MailProblem(MailProblemCode.invalidInput),
      );
    }

    final res = await _run<MailUnit>(lease, (client, authHeader) async {
      final session = await _ensureSession(client, authHeader);
      if (!session.supportsSubmission) {
        throw const _JmapError(MailProblemCode.unsupported);
      }
      final uploadUrlStr = session.uploadUrlTemplate.replaceAll(
        '{accountId}',
        Uri.encodeComponent(session.accountId),
      );
      final uploadUri = Uri.tryParse(uploadUrlStr);
      if (uploadUri == null || !_isSecureUri(uploadUri)) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final uploadRes = await _httpSend(
        client,
        authHeader,
        'POST',
        uploadUri,
        body: message.wire.bytes,
        contentType: 'message/rfc822',
      );
      if (uploadRes.status < 200 || uploadRes.status >= 300) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }
      final uploadJson = jsonDecode(utf8.decode(uploadRes.bytes));
      final blobId = uploadJson is Map<String, Object?>
          ? uploadJson['blobId'] as String?
          : null;
      if (blobId == null || blobId.isEmpty) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }

      // Fetch Identity + Mailboxes (Drafts / Sent) to build RFC 8621 submission.
      final metaResponses = await _call(
        client,
        authHeader,
        session,
        [
          [
            'Identity/get',
            {'accountId': session.accountId, 'ids': null},
            'i0',
          ],
          [
            'Mailbox/get',
            {'accountId': session.accountId, 'ids': null},
            'm0',
          ],
        ],
        using: const [_capCore, _capMail, _capSubmission],
      );
      final idArgs = _expectMethod(metaResponses, 'i0', 'Identity/get');
      final mbArgs = _expectMethod(metaResponses, 'm0', 'Mailbox/get');
      final identities = (idArgs['list'] as List<Object?>? ?? const [])
          .whereType<Map<String, Object?>>()
          .toList();
      final senderLower = message.envelope.sender.toLowerCase();
      final matchedIdentity =
          identities
              .where(
                (i) => (i['email'] as String?)?.toLowerCase() == senderLower,
              )
              .firstOrNull ??
          identities.firstOrNull;
      final identityId = matchedIdentity?['id'] as String?;
      if (identityId == null || identityId.isEmpty) {
        throw const _JmapError(MailProblemCode.permissionDenied);
      }

      final boxes = (mbArgs['list'] as List<Object?>? ?? const [])
          .whereType<Map<String, Object?>>()
          .toList();
      String? roleId(String role) =>
          boxes
                  .where((m) => (m['role'] as String?)?.toLowerCase() == role)
                  .firstOrNull?['id']
              as String?;
      final draftsId = roleId('drafts') ?? boxes.firstOrNull?['id'] as String?;
      final sentId = roleId('sent');
      if (draftsId == null || draftsId.isEmpty) {
        throw const _JmapError(MailProblemCode.providerFailure);
      }

      final submitResponses = await _call(
        client,
        authHeader,
        session,
        [
          [
            'Email/import',
            {
              'accountId': session.accountId,
              'emails': {
                'draft1': {
                  'blobId': blobId,
                  'mailboxIds': {draftsId: true},
                  'keywords': {r'$draft': true, r'$seen': true},
                },
              },
            },
            'e0',
          ],
          [
            'EmailSubmission/set',
            {
              'accountId': session.accountId,
              'create': {
                'sub1': {
                  'identityId': identityId,
                  'emailId': '#draft1',
                  'envelope': {
                    'mailFrom': {'email': message.envelope.sender},
                    'rcptTo': [
                      for (final rcpt in message.envelope.recipients)
                        {'email': rcpt},
                    ],
                  },
                },
              },
              'onSuccessUpdateEmail': ?(sentId == null
                  ? null
                  : {
                      '#sub1': {
                        'mailboxIds/$draftsId': null,
                        'mailboxIds/$sentId': true,
                        r'keywords/$draft': null,
                      },
                    }),
            },
            's0',
          ],
        ],
        using: const [_capCore, _capMail, _capSubmission],
        mutation: true,
      );
      _expectMethod(submitResponses, 'e0', 'Email/import', mutation: true);
      final s = _expectMethod(
        submitResponses,
        's0',
        'EmailSubmission/set',
        mutation: true,
      );
      final notCreated = s['notCreated'];
      if (notCreated is Map && notCreated.containsKey('sub1')) {
        throw const _JmapError(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return MailUnit.value;
    });

    if (res is MailSuccess<MailUnit>) {
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.accepted,
      );
    }
    final problem = (res as MailFailure<MailUnit>).problem;
    return MailSubmissionResult(
      attemptId: attemptId,
      problem: problem,
      outcome: switch (problem.code) {
        MailProblemCode.conflict => MailSubmissionOutcome.uncertain,
        MailProblemCode.unavailable ||
        MailProblemCode.providerFailure ||
        MailProblemCode.cancelled ||
        MailProblemCode.staleOperation ||
        MailProblemCode.quotaExceeded => MailSubmissionOutcome.retryableFailure,
        _ => MailSubmissionOutcome.rejected,
      },
    );
  }
}

final class _JmapCannotCalculateChanges implements Exception {
  const _JmapCannotCalculateChanges();
}
