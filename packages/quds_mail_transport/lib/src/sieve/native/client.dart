import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';

import '../../configuration.dart';
import '../../ews/configuration.dart';
import '../configuration.dart';

/// Creates a native RFC 5804 ManageSieve client over verified TLS/STARTTLS.
MailSieveClient createMailSieveClient({
  required MailSieveConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailTransportLimits limits = const MailTransportLimits(),
  SecurityContext? securityContext,
}) {
  limits.validate();
  return NativeMailSieveClient(
    configuration: configuration,
    credentialStore: credentialStore,
    limits: limits,
    securityContext: securityContext,
  );
}

final class NativeMailSieveClient implements MailSieveClient {
  NativeMailSieveClient({
    required this.configuration,
    required this.credentialStore,
    this.limits = const MailTransportLimits(),
    this.securityContext,
  });

  final MailSieveConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailTransportLimits limits;
  final SecurityContext? securityContext;

  static const _managedScriptName = 'crispoffice';

  @override
  MailAccountId get account => configuration.account;

  Future<MailResult<T>> _withSession<T>(
    MailOperationLease lease,
    Future<T> Function(_SieveConnection conn) action,
  ) async {
    if (!lease.isCurrent || lease.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.staleOperation));
    }
    final credRes = await credentialStore.load(configuration.credential);
    final String secret;
    switch (credRes) {
      case MailSuccess(:final value?):
        secret = utf8.decode(value.opaqueData.bytes);
      default:
        return const MailFailure(
          MailProblem(MailProblemCode.authenticationRequired),
        );
    }
    _SieveConnection? conn;
    try {
      conn = await _SieveConnection.connect(
        configuration: configuration,
        secret: secret,
        timeout: limits.operationTimeout,
        securityContext: securityContext,
      );
      final res = await action(conn);
      await conn.logout();
      return MailSuccess(res);
    } on _SieveFailure catch (e) {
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
      await conn?.close();
    }
  }

  @override
  Future<MailResult<List<MailSieveScript>>> listScripts({
    required MailOperationLease lease,
  }) => _withSession(lease, (c) => c.listScripts());

  @override
  Future<MailResult<String>> getScript(
    String name, {
    required MailOperationLease lease,
  }) => _withSession(lease, (c) => c.getScript(name));

  @override
  Future<MailResult<MailUnit>> putScript(
    String name,
    String content, {
    bool activate = false,
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    await c.putScript(name, content);
    if (activate) await c.setActive(name);
    return MailUnit.value;
  });

  @override
  Future<MailResult<MailUnit>> setActiveScript(
    String? name, {
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    await c.setActive(name);
    return MailUnit.value;
  });

  @override
  Future<MailResult<MailUnit>> deleteScript(
    String name, {
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    await c.deleteScript(name);
    return MailUnit.value;
  });

  // --- MailServerRulesProvider translation to/from RFC 5228 Sieve ---

  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    final scripts = await c.listScripts();
    if (!scripts.any((s) => s.name == _managedScriptName)) return const [];
    final content = await c.getScript(_managedScriptName);
    return parseSieveRules(content);
  });

  @override
  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    final scripts = await c.listScripts();
    final existing = scripts.any((s) => s.name == _managedScriptName)
        ? parseSieveRules(await c.getScript(_managedScriptName))
        : <MailServerRule>[];
    final created = MailServerRule(
      id: rule.id ?? 'sieve-${existing.length + 1}',
      displayName: rule.displayName,
      enabled: rule.enabled,
      sequence: existing.length + 1,
      senderContains: rule.senderContains,
      subjectContains: rule.subjectContains,
      moveToFolderId: rule.moveToFolderId,
      markAsRead: rule.markAsRead,
      stopProcessingRules: rule.stopProcessingRules,
    );
    final updated = [...existing, created];
    await c.putScript(_managedScriptName, renderSieveRules(updated));
    await c.setActive(_managedScriptName);
    return created;
  });

  @override
  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) => _withSession(lease, (c) async {
    final scripts = await c.listScripts();
    if (!scripts.any((s) => s.name == _managedScriptName)) {
      return MailUnit.value;
    }
    final existing = parseSieveRules(await c.getScript(_managedScriptName));
    final next = [
      for (final r in existing)
        if (r.id != ruleId) r,
    ];
    await c.putScript(_managedScriptName, renderSieveRules(next));
    await c.setActive(_managedScriptName);
    return MailUnit.value;
  });

  /// Renders a list of [MailServerRule] entries into a standards-compliant
  /// RFC 5228 Sieve script with structured comment markers for lossless parsing.
  static String renderSieveRules(List<MailServerRule> rules) {
    final needsFileinto = rules.any(
      (r) => r.moveToFolderId != null && r.moveToFolderId!.isNotEmpty,
    );
    final needsFlags = rules.any((r) => r.markAsRead);
    final requires = <String>[
      if (needsFileinto) '"fileinto"',
      if (needsFlags) '"imap4flags"',
    ];
    final buf = StringBuffer();
    if (requires.isNotEmpty) {
      buf.write('require [${requires.join(', ')}];\r\n\r\n');
    }
    for (var i = 0; i < rules.length; i++) {
      final r = rules[i];
      final id = r.id ?? 'sieve-${i + 1}';
      final meta = jsonEncode({
        'id': id,
        'name': r.displayName,
        'enabled': r.enabled,
        'from': r.senderContains,
        'subject': r.subjectContains,
        'moveTo': r.moveToFolderId,
        'markAsRead': r.markAsRead,
        'stop': r.stopProcessingRules,
      });
      buf.write('# crispoffice-rule: $meta\r\n');
      if (!r.enabled) continue;
      final tests = <String>[];
      if (r.senderContains.isNotEmpty) {
        final vals = r.senderContains.map(_sieveStr).join(', ');
        tests.add('header :contains "From" [$vals]');
      }
      if (r.subjectContains.isNotEmpty) {
        final vals = r.subjectContains.map(_sieveStr).join(', ');
        tests.add('header :contains "Subject" [$vals]');
      }
      if (tests.isEmpty) continue;
      final cond = tests.length == 1
          ? tests.single
          : 'allof (${tests.join(', ')})';
      buf.write('if $cond {\r\n');
      if (r.markAsRead) buf.write('  addflag "\\\\Seen";\r\n');
      if (r.moveToFolderId != null && r.moveToFolderId!.isNotEmpty) {
        buf.write('  fileinto ${_sieveStr(r.moveToFolderId!)};\r\n');
      }
      if (r.stopProcessingRules) buf.write('  stop;\r\n');
      buf.write('}\r\n');
    }
    return buf.toString();
  }

  static List<MailServerRule> parseSieveRules(String script) {
    final out = <MailServerRule>[];
    var seq = 1;
    for (final rawLine in script.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.startsWith('# crispoffice-rule:')) continue;
      final jsonPart = line.substring('# crispoffice-rule:'.length).trim();
      try {
        final map = jsonDecode(jsonPart) as Map<String, Object?>;
        out.add(
          MailServerRule(
            id: map['id'] as String? ?? 'sieve-$seq',
            displayName: map['name'] as String? ?? 'Rule $seq',
            enabled: map['enabled'] != false,
            sequence: seq++,
            senderContains: [
              for (final s in (map['from'] as List? ?? const []))
                if (s is String) s,
            ],
            subjectContains: [
              for (final s in (map['subject'] as List? ?? const []))
                if (s is String) s,
            ],
            moveToFolderId: map['moveTo'] as String?,
            markAsRead: map['markAsRead'] == true,
            stopProcessingRules: map['stop'] == true,
          ),
        );
      } on Object {/* skip malformed marker */}
    }
    return out;
  }

  static String _sieveStr(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

final class _SieveFailure implements Exception {
  const _SieveFailure(this.code);
  final MailProblemCode code;
}

final class _SieveConnection {
  _SieveConnection._(this._socket, this._timeout) {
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
    if (_eof) throw const _SieveFailure(MailProblemCode.unavailable);
    final w = Completer<void>();
    _waiter = w;
    return w.future.timeout(_timeout);
  }

  Future<String> _readLine() async {
    while (true) {
      final lf = _buffer.indexOf(0x0A);
      if (lf >= 0) {
        final end = (lf > 0 && _buffer[lf - 1] == 0x0D) ? lf - 1 : lf;
        final line = utf8.decode(_buffer.sublist(0, end), allowMalformed: true);
        _buffer.removeRange(0, lf + 1);
        return line;
      }
      await _waitMore();
    }
  }

  Future<Uint8List> _readExact(int n) async {
    while (_buffer.length < n) {
      await _waitMore();
    }
    final out = Uint8List.fromList(_buffer.sublist(0, n));
    _buffer.removeRange(0, n);
    return out;
  }

  Future<List<String>> _readUntilResponse() async {
    final lines = <String>[];
    while (true) {
      final line = await _readLine();
      if (line.startsWith('OK')) return lines;
      if (line.startsWith('NO') || line.startsWith('BYE')) {
        throw const _SieveFailure(MailProblemCode.providerFailure);
      }
      lines.add(line);
    }
  }

  Future<void> _send(String cmd) async {
    _socket.add(utf8.encode('$cmd\r\n'));
    await _socket.flush();
  }

  static Future<_SieveConnection> connect({
    required MailSieveConfiguration configuration,
    required String secret,
    required Duration timeout,
    SecurityContext? securityContext,
  }) async {
    final ep = configuration.endpoint;
    Socket rawSocket;
    if (ep.tls == MailTlsMode.implicitTls) {
      rawSocket = await SecureSocket.connect(
        ep.host,
        ep.port,
        context: securityContext,
        timeout: timeout,
      );
    } else {
      rawSocket = await Socket.connect(ep.host, ep.port, timeout: timeout);
    }
    final conn = _SieveConnection._(rawSocket, timeout);
    await conn._readUntilResponse(); // server capabilities greeting
    if (ep.tls == MailTlsMode.startTls) {
      await conn._send('STARTTLS');
      await conn._readUntilResponse();
      await conn._sub?.cancel();
      final secure = await SecureSocket.secure(
        conn._socket,
        host: ep.host,
        context: securityContext,
      );
      conn._socket = secure;
      conn._sub = secure.listen(
        (chunk) {
          conn._buffer.addAll(chunk);
          conn._wake();
        },
        onError: (_) {
          conn._eof = true;
          conn._wake();
        },
        onDone: () {
          conn._eof = true;
          conn._wake();
        },
      );
      await conn._readUntilResponse(); // post-STARTTLS capabilities
    }
    final plain = base64.encode(
      utf8.encode('\u0000${configuration.username}\u0000$secret'),
    );
    try {
      await conn._send('AUTHENTICATE "PLAIN" "$plain"');
      await conn._readUntilResponse();
    } on _SieveFailure {
      throw const _SieveFailure(MailProblemCode.authenticationRequired);
    }
    return conn;
  }

  Future<List<MailSieveScript>> listScripts() async {
    await _send('LISTSCRIPTS');
    final lines = await _readUntilResponse();
    final out = <MailSieveScript>[];
    for (final line in lines) {
      final m = RegExp(r'^"((?:[^"\\]|\\.)*)"(\s+ACTIVE)?$').firstMatch(line.trim());
      if (m != null) {
        final name = m.group(1)!.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
        out.add(MailSieveScript(name: name, active: m.group(2) != null));
      }
    }
    return out;
  }

  Future<String> getScript(String name) async {
    await _send('GETSCRIPT ${_quote(name)}');
    final header = await _readLine();
    if (header.startsWith('NO') || header.startsWith('BYE')) {
      throw const _SieveFailure(MailProblemCode.providerFailure);
    }
    final lit = RegExp(r'^\{(\d+)\+?\}$').firstMatch(header.trim());
    if (lit != null) {
      final len = int.parse(lit.group(1)!);
      final bytes = await _readExact(len);
      await _readLine(); // trailing CRLF after literal
      await _readUntilResponse();
      return utf8.decode(bytes, allowMalformed: true);
    }
    await _readUntilResponse();
    return header;
  }

  Future<void> putScript(String name, String content) async {
    final bytes = utf8.encode(content);
    _socket.add(utf8.encode('PUTSCRIPT ${_quote(name)} {${bytes.length}+}\r\n'));
    _socket.add(bytes);
    _socket.add(const [0x0D, 0x0A]);
    await _socket.flush();
    await _readUntilResponse();
  }

  Future<void> setActive(String? name) async {
    await _send('SETACTIVE ${_quote(name ?? '')}');
    await _readUntilResponse();
  }

  Future<void> deleteScript(String name) async {
    await _send('DELETESCRIPT ${_quote(name)}');
    await _readUntilResponse();
  }

  Future<void> logout() async {
    try {
      await _send('LOGOUT');
      await _readUntilResponse();
    } on Object {/* best-effort */}
  }

  Future<void> close() async {
    await _sub?.cancel();
    try {
      await _socket.close();
    } on Object {/* ignore */}
  }

  static String _quote(String s) =>
      '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}
