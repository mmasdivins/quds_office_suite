import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import '../../configuration.dart';
import '../configuration.dart';

/// Creates a native POP3 (RFC 1939 + RFC 2595 TLS/STLS) [MailProvider].
MailProvider createMailPop3Provider({
  required MailPop3Configuration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailTransportLimits limits = const MailTransportLimits(),
  SecurityContext? securityContext,
}) {
  limits.validate();
  return NativeMailPop3Provider(
    configuration: configuration,
    credentialStore: credentialStore,
    codec: codec,
    limits: limits,
    securityContext: securityContext,
  );
}

final class NativeMailPop3Provider implements MailProvider {
  NativeMailPop3Provider({
    required this.configuration,
    required this.credentialStore,
    this.codec = const QudsMimeCodec(),
    this.limits = const MailTransportLimits(),
    this.securityContext,
  });

  final MailPop3Configuration configuration;
  final MailCredentialStore credentialStore;
  final MailCodec codec;
  final MailTransportLimits limits;
  final SecurityContext? securityContext;

  @override
  MailAccountId get account => configuration.account;

  Future<MailResult<T>> _withSession<T>(
    MailOperationLease lease,
    Future<T> Function(_Pop3Session conn) action,
  ) async {
    if (!lease.isCurrent || lease.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.staleOperation));
    }
    final credRes = await credentialStore.load(configuration.credential);
    final String password;
    switch (credRes) {
      case MailSuccess(:final value?):
        password = utf8.decode(value.opaqueData.bytes);
      default:
        return const MailFailure(
          MailProblem(MailProblemCode.authenticationRequired),
        );
    }
    _Pop3Session? session;
    try {
      session = await _Pop3Session.connect(
        configuration: configuration,
        password: password,
        timeout: limits.operationTimeout,
        securityContext: securityContext,
      );
      final res = await action(session);
      await session.quit();
      return MailSuccess(res);
    } on _Pop3Failure catch (e) {
      return MailFailure(MailProblem(e.code));
    } on SocketException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on HandshakeException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on TimeoutException {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    } on Object {
      return const MailFailure(MailProblem(MailProblemCode.providerFailure));
    } finally {
      await session?.close();
    }
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(
    MailCapabilities(const {MailCapability.mail, MailCapability.delete}),
  );

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) => _withSession(lease, (conn) async {
    final count = await conn.statCount();
    return [
      MailMailbox(
        id: MailMailboxId('INBOX', account: account),
        displayName: 'INBOX',
        isInbox: true,
        totalCount: count,
      ),
    ];
  });

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) => _withSession(lease, (conn) async {
    final uids = await conn.uidl();
    // Show newest messages first (highest message numbers)
    final entries = uids.entries.toList().reversed.take(limit);
    final records = <MailHeaderRecord>[];
    for (final entry in entries) {
      final headerBytes = await conn.topHeaders(entry.key);
      final parsed = codec.parse(
        headerBytes,
        budget: const MailReadBudget(),
      );
      final env =
          parsed.message?.envelope ??
          MailEnvelope(subject: '(No subject)');
      records.add(
        MailHeaderRecord(
          id: MailMessageId('pop3:${entry.value}'),
          remote: MailOpaqueIdentity(
            account: account,
            provider: MailProviderKind.pop3,
            value: entry.value,
          ),
          envelope: env,
        ),
      );
    }
    return MailHeaderPage(messages: records);
  });

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    if (identity is! MailOpaqueIdentity) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _withSession(lease, (conn) async {
      final uids = await conn.uidl();
      final msgNum = uids.entries
          .where((e) => e.value == identity.value)
          .map((e) => e.key)
          .firstOrNull;
      if (msgNum == null) {
        throw const _Pop3Failure(MailProblemCode.conflict);
      }
      final raw = await conn.retr(msgNum);
      final parsed = codec.parse(raw, budget: budget);
      final msg = parsed.message;
      if (msg == null) {
        throw const _Pop3Failure(MailProblemCode.providerFailure);
      }
      return MailMessage(
        localId: MailMessageId('pop3:${identity.value}'),
        remoteIdentity: identity,
        envelope: msg.envelope,
        body: msg.body,
        attachments: msg.attachments,
        cryptoStatus: msg.cryptoStatus,
        raw: msg.raw,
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
    final headers = await fetchHeaders(mailbox, limit: limit, lease: lease);
    return switch (headers) {
      MailSuccess(:final value) => MailSuccess(
        MailSyncPage(
          mailbox: mailbox,
          upserts: value.messages,
          tombstones: const [],
          next: MailCursor(
            mailbox: mailbox,
            value: 'pop3-${DateTime.now().millisecondsSinceEpoch}',
          ),
          hasMore: false,
        ),
      ),
      MailFailure(:final problem) => MailFailure(problem),
    };
  }

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async {
    if (operation is! MailDelete) {
      return const MailFailure(MailProblem(MailProblemCode.unsupported));
    }
    final remote = operation.message;
    if (remote is! MailOpaqueIdentity) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    return _withSession(lease, (conn) async {
      final uids = await conn.uidl();
      final msgNum = uids.entries
          .where((e) => e.value == remote.value)
          .map((e) => e.key)
          .firstOrNull;
      if (msgNum != null) {
        await conn.dele(msgNum);
      }
      return MailUnit.value;
    });
  }
}

final class _Pop3Failure implements Exception {
  const _Pop3Failure(this.code);
  final MailProblemCode code;
}

final class _Pop3Session {
  _Pop3Session._(this._socket, this._timeout) {
    _sub = _socket.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _wake();
      },
      onError: (_) {
        _eof = true;
        _wake();
      },
      onDone: () {
        _eof = true;
        _wake();
      },
    );
  }

  Socket _socket;
  final Duration _timeout;
  StreamSubscription<Uint8List>? _sub;
  final List<int> _buffer = [];
  Completer<void>? _waiter;
  bool _eof = false;

  void _wake() {
    final w = _waiter;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _waitMore() {
    if (_eof) throw const _Pop3Failure(MailProblemCode.unavailable);
    final w = Completer<void>();
    _waiter = w;
    return w.future.timeout(_timeout);
  }

  Future<String> _readLine() async {
    while (true) {
      final lf = _buffer.indexOf(0x0A);
      if (lf >= 0) {
        final end = (lf > 0 && _buffer[lf - 1] == 0x0D) ? lf - 1 : lf;
        final line = latin1.decode(_buffer.sublist(0, end));
        _buffer.removeRange(0, lf + 1);
        return line;
      }
      await _waitMore();
    }
  }

  Future<String> _expectOk() async {
    final line = await _readLine();
    if (!line.startsWith('+OK')) {
      throw const _Pop3Failure(MailProblemCode.providerFailure);
    }
    return line;
  }

  Future<List<String>> _readMultiline() async {
    await _expectOk();
    final lines = <String>[];
    while (true) {
      final line = await _readLine();
      if (line == '.') break;
      // RFC 1939 §3 byte-stuffing unescape
      lines.add(line.startsWith('..') ? line.substring(1) : line);
    }
    return lines;
  }

  Future<void> _send(String cmd) async {
    _socket.add(latin1.encode('$cmd\r\n'));
    await _socket.flush();
  }

  static Future<_Pop3Session> connect({
    required MailPop3Configuration configuration,
    required String password,
    required Duration timeout,
    SecurityContext? securityContext,
  }) async {
    final ep = configuration.endpoint;
    final Socket rawSocket = ep.tls == MailTlsMode.implicitTls
        ? await SecureSocket.connect(
            ep.host,
            ep.port,
            context: securityContext,
            timeout: timeout,
          )
        : await Socket.connect(ep.host, ep.port, timeout: timeout);
    final session = _Pop3Session._(rawSocket, timeout);
    await session._expectOk();
    if (ep.tls == MailTlsMode.startTls) {
      await session._send('STLS');
      await session._expectOk();
      await session._sub?.cancel();
      final secure = await SecureSocket.secure(
        session._socket,
        host: ep.host,
        context: securityContext,
      );
      session._socket = secure;
      session._sub = secure.listen(
        (chunk) {
          session._buffer.addAll(chunk);
          session._wake();
        },
        onError: (_) {
          session._eof = true;
          session._wake();
        },
        onDone: () {
          session._eof = true;
          session._wake();
        },
      );
    }
    try {
      await session._send('USER ${configuration.username}');
      await session._expectOk();
      await session._send('PASS $password');
      await session._expectOk();
    } on _Pop3Failure {
      throw const _Pop3Failure(MailProblemCode.authenticationRequired);
    }
    return session;
  }

  Future<int> statCount() async {
    await _send('STAT');
    final line = await _expectOk();
    final parts = line.split(RegExp(r'\s+'));
    return parts.length >= 2 ? (int.tryParse(parts[1]) ?? 0) : 0;
  }

  Future<Map<int, String>> uidl() async {
    await _send('UIDL');
    final lines = await _readMultiline();
    final map = <int, String>{};
    for (final line in lines) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        final num = int.tryParse(parts[0]);
        if (num != null) map[num] = parts[1];
      }
    }
    return map;
  }

  Future<Uint8List> topHeaders(int msgNum) async {
    await _send('TOP $msgNum 0');
    final lines = await _readMultiline();
    return Uint8List.fromList(latin1.encode('${lines.join('\r\n')}\r\n\r\n'));
  }

  Future<Uint8List> retr(int msgNum) async {
    await _send('RETR $msgNum');
    final lines = await _readMultiline();
    return Uint8List.fromList(latin1.encode('${lines.join('\r\n')}\r\n'));
  }

  Future<void> dele(int msgNum) async {
    await _send('DELE $msgNum');
    await _expectOk();
  }

  Future<void> quit() async {
    try {
      await _send('QUIT');
      await _expectOk();
    } on Object {/* ignore */}
  }

  Future<void> close() async {
    await _sub?.cancel();
    try {
      await _socket.close();
    } on Object {/* ignore */}
  }
}
