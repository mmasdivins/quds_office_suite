import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/smtp/native/provider.dart';
import 'package:test/test.dart';

import 'support/tls_server.dart';

final class _Vault implements MailCredentialStore {
  _Vault(this._secret);
  final String _secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(Uint8List.fromList(utf8.encode(_secret))),
    ),
  );

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}

void main() {
  test('JMAP EventSource SSE push delivers Email state changes cleanly', () async {
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      localTlsServerContext(),
    );
    addTearDown(() => server.close(force: true));

    final baseUrl = 'https://127.0.0.1:${server.port}';
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/jmap/session') {
        request.response.statusCode = 200;
        request.response.write(
          jsonEncode({
            'capabilities': {
              'urn:ietf:params:jmap:core': const <String, Object?>{},
              'urn:ietf:params:jmap:mail': const <String, Object?>{},
            },
            'primaryAccounts': {'urn:ietf:params:jmap:mail': 'u1'},
            'apiUrl': '$baseUrl/jmap/api/',
            'downloadUrl': '$baseUrl/dl/{accountId}/{blobId}/{name}?t={type}',
            'uploadUrl': '$baseUrl/up/{accountId}/',
            'eventSourceUrl':
                '$baseUrl/jmap/events?types={types}&closeafter={closeafter}&ping={ping}',
          }),
        );
        await request.response.close();
        return;
      }
      if (path == '/jmap/events') {
        request.response.statusCode = 200;
        request.response.headers.set('Content-Type', 'text/event-stream');
        request.response.write(
          'event: state\n'
          'data: {"@type":"StateChange","changed":{"u1":{"Email":"s99"}}}\n\n',
        );
        await request.response.flush();
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    final acct = MailAccountId(
      'jmap-sse',
      profile: MailProfileId('jmap', hostId: '127.0.0.1'),
    );
    final provider = createMailJmapProvider(
      configuration: MailJmapConfiguration(
        account: acct,
        sessionEndpoint: Uri.parse('$baseUrl/jmap/session'),
        username: 'bob@example.test',
        credential: MailCredentialReference(account: acct, key: 'tok'),
      ),
      credentialStore: _Vault('tok-1'),
    );
    final session = MailAccountSession(acct);
    final clients = [
      HttpClient(context: localTlsTrustContext()),
      HttpClient(context: localTlsTrustContext()),
    ].iterator;

    await HttpOverrides.runZoned(
      () async {
        final res = await provider.waitForFolderChanges(
          MailMailboxId('mb-inbox', account: acct),
          heartbeatSeconds: 5,
          lease: session.begin(),
        );
        expect(res, isA<MailSuccess<MailPushNotification>>());
        final note = (res as MailSuccess<MailPushNotification>).value;
        expect(note.hasChanges, isTrue);
        expect(note.changedFolderIds, ['mb-inbox']);
      },
      createHttpClient: (_) {
        expect(clients.moveNext(), isTrue);
        return clients.current;
      },
    );
  });

  test(
    'Native SMTP submission supports implicit TLS with XOAUTH2 and dot-stuffed DATA',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(server.close);

      String? authDecoded;
      final receivedData = StringBuffer();
      final sub = server.listen((socket) {
        socket.write('220 smtp.example.test ESMTP ready\r\n');
        var buf = '';
        var inData = false;
        socket.listen((chunk) {
          buf += utf8.decode(chunk);
          while (buf.contains('\r\n')) {
            final idx = buf.indexOf('\r\n');
            final line = buf.substring(0, idx);
            buf = buf.substring(idx + 2);
            if (inData) {
              if (line == '.') {
                inData = false;
                socket.write('250 2.0.0 Queued\r\n');
              } else {
                receivedData.writeln(line);
              }
              continue;
            }
            final upper = line.toUpperCase();
            if (upper.startsWith('EHLO')) {
              socket.write('250-smtp.example.test\r\n');
              socket.write('250-AUTH PLAIN XOAUTH2 OAUTHBEARER\r\n');
              socket.write('250 OK\r\n');
            } else if (upper.startsWith('AUTH XOAUTH2 ')) {
              authDecoded = utf8.decode(
                base64Decode(line.substring('AUTH XOAUTH2 '.length).trim()),
              );
              socket.write('235 2.7.0 Authentication successful\r\n');
            } else if (upper.startsWith('MAIL FROM:') ||
                upper.startsWith('RCPT TO:')) {
              socket.write('250 2.1.0 OK\r\n');
            } else if (upper == 'DATA') {
              inData = true;
              socket.write('354 End data with <CR><LF>.<CR><LF>\r\n');
            } else if (upper == 'QUIT') {
              socket.write('221 Bye\r\n');
            } else {
              socket.write('500 Unknown command\r\n');
            }
          }
        });
      });
      addTearDown(sub.cancel);

      final acct = MailAccountId(
        'smtp-1',
        profile: MailProfileId('smtp', hostId: '127.0.0.1'),
      );
      final provider = NativeMailSmtpSubmissionProvider(
        configuration: MailSmtpConfiguration(
          account: acct,
          endpoint: MailServerEndpoint(
            host: '127.0.0.1',
            port: server.port,
            tls: MailTlsMode.implicitTls,
          ),
          username: 'bob@example.test',
          credential: MailCredentialReference(account: acct, key: 'oauth'),
          authentication: MailImapAuthentication.xoauth2,
        ),
        credentialStore: _Vault('ya29.smtp-token'),
        securityContext: localTlsTrustContext(),
      );

      final wire = utf8.encode(
        'From: bob@example.test\r\n'
        'To: alice@example.test\r\n'
        'Subject: Hello\r\n'
        '\r\n'
        '.leading dot line\r\n',
      );
      final session = MailAccountSession(acct);
      final result = await provider.submit(
        MailPreparedMessage(
          account: acct,
          draftId: 'd-1',
          draftRevision: 1,
          envelope: MailTransportEnvelope(
            sender: 'bob@example.test',
            recipients: const ['alice@example.test'],
          ),
          wire: MailBytes(Uint8List.fromList(wire)),
        ),
        attemptId: 'att-smtp-1',
        lease: session.begin(),
      );
      expect(result.outcome, MailSubmissionOutcome.accepted);
      expect(
        authDecoded,
        'user=bob@example.test\x01auth=Bearer ya29.smtp-token\x01\x01',
      );
      expect(receivedData.toString(), contains('..leading dot line'));
    },
  );
}
