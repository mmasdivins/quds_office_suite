import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';

import '../../configuration.dart';
import '../configuration.dart';

final class _SmtpError implements Exception {
  const _SmtpError(this.code);
  final MailProblemCode code;
}

/// Native RFC 5321 / 4954 / 7628 SMTP submission provider over verified TLS
/// or STARTTLS with `PLAIN`, `XOAUTH2`, and `OAUTHBEARER` authentication.
final class NativeMailSmtpSubmissionProvider implements MailSubmissionProvider {
  NativeMailSmtpSubmissionProvider({
    required this.configuration,
    required this.credentialStore,
    this.limits = const MailTransportLimits(),
    this.securityContext,
  }) {
    limits.validate();
  }

  final MailSmtpConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailTransportLimits limits;

  /// Optional custom trust store for loopback TLS unit tests.
  final SecurityContext? securityContext;

  @override
  MailAccountId get account => configuration.account;

  static bool _validEnvelopeAddress(String value) =>
      value.isNotEmpty &&
      value.length <= 320 &&
      !value.contains(RegExp(r'[\s<>()\x00-\x1f\x7f]')) &&
      value.contains('@');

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
        !_validEnvelopeAddress(message.envelope.sender) ||
        message.envelope.recipients.isEmpty ||
        message.envelope.recipients.length > 500 ||
        message.envelope.recipients.any((r) => !_validEnvelopeAddress(r))) {
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.rejected,
        problem: const MailProblem(MailProblemCode.invalidInput),
      );
    }

    var dataStarted = false;
    Socket? socket;
    try {
      lease.checkCurrent();
      final credRes = await credentialStore.load(configuration.credential);
      lease.checkCurrent();
      if (credRes case MailFailure(:final problem)) {
        return _failResult(attemptId, problem);
      }
      final record = (credRes as MailSuccess<MailCredentialRecord?>).value;
      if (record == null || record.reference != configuration.credential) {
        return _failResult(
          attemptId,
          const MailProblem(MailProblemCode.authenticationRequired),
        );
      }
      final rawSecret = record.opaqueData.bytes;
      if (rawSecret.isEmpty || rawSecret.length > limits.maxCredentialBytes) {
        return _failResult(
          attemptId,
          const MailProblem(MailProblemCode.invalidInput),
        );
      }
      final secret = utf8.decode(rawSecret);
      if (secret.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        return _failResult(
          attemptId,
          const MailProblem(MailProblemCode.invalidInput),
        );
      }

      final ep = configuration.endpoint;
      final timeout = limits.operationTimeout;
      if (ep.tls == MailTlsMode.implicitTls) {
        socket = await SecureSocket.connect(
          ep.host,
          ep.port,
          context: securityContext,
          timeout: timeout,
        );
      } else {
        socket = await Socket.connect(ep.host, ep.port, timeout: timeout);
      }

      var session = _SmtpLineReader(socket, timeout);
      final greeting = await session.readReply();
      if (greeting.code != 220) {
        throw const _SmtpError(MailProblemCode.providerFailure);
      }

      var ehlo = await session.command('EHLO ${configuration.ehloDomain}');
      if (ehlo.code != 250) {
        throw const _SmtpError(MailProblemCode.providerFailure);
      }

      if (ep.tls == MailTlsMode.startTls) {
        if (!ehlo.hasCapability('STARTTLS')) {
          throw const _SmtpError(MailProblemCode.permissionDenied);
        }
        final startReply = await session.command('STARTTLS');
        if (startReply.code != 220) {
          throw const _SmtpError(MailProblemCode.permissionDenied);
        }
        await session.detach();
        socket = await SecureSocket.secure(
          socket,
          host: ep.host,
          context: securityContext,
        ).timeout(timeout);
        session = _SmtpLineReader(socket, timeout);
        ehlo = await session.command('EHLO ${configuration.ehloDomain}');
        if (ehlo.code != 250) {
          throw const _SmtpError(MailProblemCode.providerFailure);
        }
      }

      lease.checkCurrent();
      await _authenticate(session, ehlo, secret);
      lease.checkCurrent();

      final mailFrom = await session.command(
        'MAIL FROM:<${message.envelope.sender}>',
      );
      if (mailFrom.code != 250) {
        throw _SmtpError(_codeFromSmtp(mailFrom.code));
      }
      for (final rcpt in message.envelope.recipients) {
        final r = await session.command('RCPT TO:<$rcpt>');
        if (r.code != 250 && r.code != 251) {
          throw _SmtpError(_codeFromSmtp(r.code));
        }
      }

      final dataReply = await session.command('DATA');
      if (dataReply.code != 354) {
        throw _SmtpError(_codeFromSmtp(dataReply.code));
      }
      dataStarted = true;
      final stuffed = _dotStuff(message.wire.bytes);
      socket.add(stuffed);
      socket.add(const [13, 10, 46, 13, 10]); // \r\n.\r\n
      await socket.flush().timeout(timeout);

      final finalReply = await session.readReply();
      if (finalReply.code != 250) {
        throw _SmtpError(_codeFromSmtp(finalReply.code));
      }
      try {
        await session.command('QUIT');
      } on Object {
        // Message already accepted by server.
      }
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.accepted,
      );
    } on MailCancelled catch (e) {
      return _failResult(
        attemptId,
        MailProblem(
          dataStarted
              ? MailProblemCode.conflict
              : e.reason == MailCancellationReason.user
              ? MailProblemCode.cancelled
              : MailProblemCode.staleOperation,
          mutationMayHaveOccurred: dataStarted,
        ),
      );
    } on _SmtpError catch (e) {
      return _failResult(
        attemptId,
        MailProblem(
          dataStarted ? MailProblemCode.conflict : e.code,
          mutationMayHaveOccurred: dataStarted,
        ),
      );
    } on TimeoutException {
      return _failResult(
        attemptId,
        MailProblem(
          dataStarted ? MailProblemCode.conflict : MailProblemCode.unavailable,
          mutationMayHaveOccurred: dataStarted,
        ),
      );
    } on IOException {
      return _failResult(
        attemptId,
        MailProblem(
          dataStarted ? MailProblemCode.conflict : MailProblemCode.unavailable,
          mutationMayHaveOccurred: dataStarted,
        ),
      );
    } on Object {
      return _failResult(
        attemptId,
        MailProblem(
          dataStarted
              ? MailProblemCode.conflict
              : MailProblemCode.providerFailure,
          mutationMayHaveOccurred: dataStarted,
        ),
      );
    } finally {
      socket?.destroy();
    }
  }

  Future<void> _authenticate(
    _SmtpLineReader session,
    _SmtpReply ehlo,
    String secret,
  ) async {
    switch (configuration.authentication) {
      case MailImapAuthentication.password:
        final plain = base64Encode(
          utf8.encode('\x00${configuration.username}\x00$secret'),
        );
        final res = await session.command('AUTH PLAIN $plain');
        if (res.code != 235) {
          throw const _SmtpError(MailProblemCode.authenticationRequired);
        }
      case MailImapAuthentication.xoauth2:
        if (!ehlo.supportsAuth('XOAUTH2')) {
          throw const _SmtpError(MailProblemCode.unsupported);
        }
        final sasl = base64Encode(
          utf8.encode(
            'user=${configuration.username}\x01auth=Bearer $secret\x01\x01',
          ),
        );
        final res = await session.command('AUTH XOAUTH2 $sasl');
        if (res.code == 334) {
          await session.command('');
          throw const _SmtpError(MailProblemCode.authenticationRequired);
        }
        if (res.code != 235) {
          throw const _SmtpError(MailProblemCode.authenticationRequired);
        }
      case MailImapAuthentication.oauthBearer:
        if (!ehlo.supportsAuth('OAUTHBEARER')) {
          throw const _SmtpError(MailProblemCode.unsupported);
        }
        final ep = configuration.endpoint;
        final sasl = base64Encode(
          utf8.encode(
            'n,a=${configuration.username},\x01host=${ep.host}\x01port=${ep.port}\x01auth=Bearer $secret\x01\x01',
          ),
        );
        final res = await session.command('AUTH OAUTHBEARER $sasl');
        if (res.code == 334) {
          await session.command('\x01');
          throw const _SmtpError(MailProblemCode.authenticationRequired);
        }
        if (res.code != 235) {
          throw const _SmtpError(MailProblemCode.authenticationRequired);
        }
    }
  }

  static MailProblemCode _codeFromSmtp(int code) => switch (code) {
    535 || 530 => MailProblemCode.authenticationRequired,
    550 || 551 || 553 => MailProblemCode.invalidInput,
    552 => MailProblemCode.quotaExceeded,
    >= 400 && < 500 => MailProblemCode.unavailable,
    _ => MailProblemCode.providerFailure,
  };

  static MailSubmissionResult _failResult(
    String attemptId,
    MailProblem problem,
  ) => MailSubmissionResult(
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

  /// RFC 5321 §4.5.2 dot-stuffing and CRLF normalization.
  static Uint8List _dotStuff(Uint8List raw) {
    final out = BytesBuilder(copy: false);
    var atLineStart = true;
    for (var i = 0; i < raw.length; i++) {
      final b = raw[i];
      if (atLineStart && b == 46) {
        out.addByte(46); // Extra leading dot
      }
      if (b == 13) {
        out.addByte(13);
        if (i + 1 < raw.length && raw[i + 1] == 10) {
          out.addByte(10);
          i++;
        } else {
          out.addByte(10);
        }
        atLineStart = true;
      } else if (b == 10) {
        out.addByte(13);
        out.addByte(10);
        atLineStart = true;
      } else {
        out.addByte(b);
        atLineStart = false;
      }
    }
    return out.takeBytes();
  }
}

final class _SmtpReply {
  const _SmtpReply(this.code, this.lines);
  final int code;
  final List<String> lines;

  bool hasCapability(String name) {
    final upper = name.toUpperCase();
    return lines.any(
      (l) => l.toUpperCase() == upper || l.toUpperCase().startsWith('$upper '),
    );
  }

  bool supportsAuth(String mech) {
    final upper = mech.toUpperCase();
    for (final line in lines) {
      final u = line.toUpperCase();
      if (u.startsWith('AUTH ') || u.startsWith('AUTH=')) {
        final tokens = u.substring(5).split(RegExp(r'[\s=]+'));
        if (tokens.contains(upper)) return true;
      }
    }
    return false;
  }
}

final class _SmtpLineReader {
  _SmtpLineReader(this._socket, this._timeout) {
    _sub = _socket.listen(
      (chunk) {
        _buf.addAll(chunk);
        _drainLines();
      },
      onError: (Object err) {
        _error = err;
        _flushWaiter();
      },
      onDone: () {
        _closed = true;
        _flushWaiter();
      },
      cancelOnError: true,
    );
  }

  final Socket _socket;
  final Duration _timeout;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = <int>[];
  final _lines = <String>[];
  Completer<void>? _waiter;
  Object? _error;
  bool _closed = false;

  void _drainLines() {
    while (true) {
      final lf = _buf.indexOf(10);
      if (lf < 0) break;
      var end = lf;
      if (end > 0 && _buf[end - 1] == 13) end--;
      _lines.add(utf8.decode(_buf.sublist(0, end), allowMalformed: true));
      _buf.removeRange(0, lf + 1);
    }
    _flushWaiter();
  }

  void _flushWaiter() {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.complete();
    }
  }

  Future<String> _nextLine() async {
    while (_lines.isEmpty) {
      if (_error != null) throw _error!;
      if (_closed) throw const _SmtpError(MailProblemCode.unavailable);
      final w = Completer<void>();
      _waiter = w;
      await w.future.timeout(_timeout);
    }
    return _lines.removeAt(0);
  }

  Future<_SmtpReply> readReply() async {
    final collected = <String>[];
    while (true) {
      final line = await _nextLine();
      if (line.length < 3) {
        throw const _SmtpError(MailProblemCode.providerFailure);
      }
      final code = int.tryParse(line.substring(0, 3));
      if (code == null) {
        throw const _SmtpError(MailProblemCode.providerFailure);
      }
      final sep = line.length > 3 ? line[3] : ' ';
      collected.add(line.length > 4 ? line.substring(4) : '');
      if (sep == ' ') return _SmtpReply(code, collected);
    }
  }

  Future<_SmtpReply> command(String cmd) async {
    _socket.add(utf8.encode('$cmd\r\n'));
    await _socket.flush().timeout(_timeout);
    return readReply();
  }

  Future<void> detach() => _sub.cancel();
}
