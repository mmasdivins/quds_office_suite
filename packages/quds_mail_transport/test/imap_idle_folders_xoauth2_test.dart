import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/imap.dart' as imap;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/native/provider.dart';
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

NativeMailImapProvider _loopbackProvider({
  required MailAccountId account,
  required int port,
  required String secret,
  MailImapAuthentication authentication = MailImapAuthentication.password,
}) => NativeMailImapProvider(
  configuration: MailImapConfiguration(
    account: account,
    endpoint: MailServerEndpoint(
      host: '127.0.0.1',
      port: port,
      tls: MailTlsMode.implicitTls,
    ),
    username: 'alice@example.test',
    credential: MailCredentialReference(account: account, key: 'k1'),
    authentication: authentication,
  ),
  credentialStore: _Vault(secret),
  codec: const QudsMimeCodec(),
  clientFactory:
      ({
        required int maxLiteralBytes,
        required int maxResponseBytes,
        required MailTransportLimits limits,
      }) => imap.ImapClient(
        isLogEnabled: false,
        securityContext: localTlsTrustContext(),
        defaultResponseTimeout: limits.operationTimeout,
        defaultWriteTimeout: limits.operationTimeout,
        maxLiteralSize: maxLiteralBytes,
        maxProtocolLineBytes: limits.maxProtocolLineBytes,
        maxResponseBytes: maxResponseBytes,
      ),
);

void main() {
  test(
    'IMAP IDLE receives EXISTS notification, sends DONE, and supports cancellation',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(server.close);

      var sawDone = false;
      var emitExists = true;
      final sub = server.listen((socket) {
        socket.write('* OK [CAPABILITY IMAP4rev1 IDLE] Ready\r\n');
        String? idleTag;
        var buffer = '';
        socket.listen((bytes) {
          buffer += utf8.decode(bytes);
          while (buffer.contains('\r\n')) {
            final idx = buffer.indexOf('\r\n');
            final line = buffer.substring(0, idx);
            buffer = buffer.substring(idx + 2);
            if (idleTag != null && line.trim().toUpperCase() == 'DONE') {
              sawDone = true;
              socket.write('$idleTag OK IDLE terminated\r\n');
              idleTag = null;
              continue;
            }
            final parts = line.split(' ');
            if (parts.length < 2) continue;
            final tag = parts[0];
            final cmd = parts[1].toUpperCase();
            switch (cmd) {
              case 'CAPABILITY':
                socket.write('* CAPABILITY IMAP4rev1 IDLE\r\n');
                socket.write('$tag OK CAPABILITY completed\r\n');
              case 'LOGIN':
                socket.write('$tag OK LOGIN completed\r\n');
              case 'LIST':
                socket.write('* LIST (\\HasNoChildren) "/" "INBOX"\r\n');
                socket.write('$tag OK LIST completed\r\n');
              case 'SELECT':
                socket.write('* 1 EXISTS\r\n');
                socket.write('* OK [UIDVALIDITY 10] ok\r\n');
                socket.write('* OK [UIDNEXT 2] ok\r\n');
                socket.write('$tag OK [READ-WRITE] SELECT completed\r\n');
              case 'IDLE':
                idleTag = tag;
                socket.write('+ idling\r\n');
                if (emitExists) {
                  Future<void>.delayed(const Duration(milliseconds: 50), () {
                    if (idleTag != null) {
                      socket.write('* 2 EXISTS\r\n');
                    }
                  });
                }
              case 'LOGOUT':
                socket.write('* BYE\r\n$tag OK LOGOUT\r\n');
              default:
                socket.write('$tag OK\r\n');
            }
          }
        });
      });
      addTearDown(sub.cancel);

      final acct = MailAccountId(
        'imap-idle',
        profile: MailProfileId('imap', hostId: '127.0.0.1'),
      );
      final provider = _loopbackProvider(
        account: acct,
        port: server.port,
        secret: 'pw',
      );
      final session = MailAccountSession(acct);
      final res = await provider.waitForFolderChanges(
        MailMailboxId('INBOX', account: acct),
        heartbeatSeconds: 5,
        lease: session.begin(),
      );
      expect(res, isA<MailSuccess<MailPushNotification>>());
      final note = (res as MailSuccess<MailPushNotification>).value;
      expect(note.hasChanges, isTrue);
      expect(note.changedFolderIds, ['INBOX']);
      expect(sawDone, isTrue);

      // Cancellation during quiet IDLE returns MailProblemCode.cancelled promptly.
      emitExists = false;
      final cancel = MailCancellationSource();
      final lease = session.begin(cancellation: cancel.token);
      Future<void>.delayed(const Duration(milliseconds: 120), cancel.cancel);
      final cancelledRes = await provider.waitForFolderChanges(
        MailMailboxId('INBOX', account: acct),
        heartbeatSeconds: 10,
        lease: lease,
      );
      expect(
        (cancelledRes as MailFailure).problem.code,
        MailProblemCode.cancelled,
      );
    },
  );

  test(
    'IMAP folder management supports CREATE, RENAME, DELETE and protects INBOX',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(server.close);

      final boxes = <String>{'INBOX'};
      final commands = <String>[];
      final sub = server.listen((socket) {
        socket.write('* OK [CAPABILITY IMAP4rev1] Ready\r\n');
        var buffer = '';
        socket.listen((bytes) {
          buffer += utf8.decode(bytes);
          while (buffer.contains('\r\n')) {
            final idx = buffer.indexOf('\r\n');
            final line = buffer.substring(0, idx);
            buffer = buffer.substring(idx + 2);
            final parts = line.split(' ');
            if (parts.length < 2) continue;
            final tag = parts[0];
            final cmd = parts[1].toUpperCase();
            commands.add(line.substring(tag.length + 1));
            switch (cmd) {
              case 'CAPABILITY':
                socket.write('* CAPABILITY IMAP4rev1\r\n');
                socket.write('$tag OK CAPABILITY completed\r\n');
              case 'LOGIN':
                socket.write('$tag OK LOGIN completed\r\n');
              case 'LIST':
                final rest = line.substring(line.indexOf('LIST ') + 5);
                final args = RegExp(r'"([^"]*)"|(\S+)')
                    .allMatches(rest)
                    .map((m) => m.group(1) ?? m.group(2)!)
                    .toList();
                final ref = args.isNotEmpty ? args[0] : '';
                final pattern = args.length >= 2 ? args[1] : '*';
                for (final b in boxes) {
                  final matchesRef =
                      ref.isEmpty || b == ref || b.startsWith('$ref/');
                  final matchesPat =
                      pattern.isEmpty ||
                      pattern == '*' ||
                      pattern == '%' ||
                      b == pattern;
                  if (matchesRef && matchesPat) {
                    socket.write('* LIST (\\HasNoChildren) "/" "$b"\r\n');
                  }
                }
                socket.write('$tag OK LIST completed\r\n');
              case 'CREATE':
                final name = line
                    .substring(line.indexOf('CREATE ') + 7)
                    .replaceAll('"', '')
                    .trim();
                boxes.add(name);
                socket.write('$tag OK CREATE completed\r\n');
              case 'SUBSCRIBE':
                socket.write('$tag OK SUBSCRIBE completed\r\n');
              case 'RENAME':
                final rest = line.substring(line.indexOf('RENAME ') + 7);
                final matches = RegExp(r'"([^"]+)"|(\S+)')
                    .allMatches(rest)
                    .map((m) => m.group(1) ?? m.group(2)!)
                    .toList();
                if (matches.length == 2) {
                  boxes.remove(matches[0]);
                  boxes.add(matches[1]);
                }
                socket.write('$tag OK RENAME completed\r\n');
              case 'DELETE':
                final name = line
                    .substring(line.indexOf('DELETE ') + 7)
                    .replaceAll('"', '')
                    .trim();
                boxes.remove(name);
                socket.write('$tag OK DELETE completed\r\n');
              default:
                socket.write('$tag OK\r\n');
            }
          }
        });
      });
      addTearDown(sub.cancel);

      final acct = MailAccountId(
        'imap-folders',
        profile: MailProfileId('imap', hostId: '127.0.0.1'),
      );
      final provider = _loopbackProvider(
        account: acct,
        port: server.port,
        secret: 'pw',
      );
      final session = MailAccountSession(acct);

      // Protect INBOX from rename and delete.
      final renameInbox = await provider.renameMailFolder(
        mailbox: MailMailboxId('INBOX', account: acct),
        displayName: 'Other',
        lease: session.begin(),
      );
      expect(
        (renameInbox as MailFailure).problem.code,
        MailProblemCode.permissionDenied,
      );
      final deleteInbox = await provider.deleteMailFolder(
        mailbox: MailMailboxId('INBOX', account: acct),
        lease: session.begin(),
      );
      expect(
        (deleteInbox as MailFailure).problem.code,
        MailProblemCode.permissionDenied,
      );

      final created =
          (await provider.createMailFolder(
                    displayName: 'Projects',
                    lease: session.begin(),
                  )
                  as MailSuccess<MailMailbox>)
              .value;
      expect(created.id.value, 'Projects');
      expect(boxes, contains('Projects'));

      expect(
        await provider.renameMailFolder(
          mailbox: created.id,
          displayName: 'Archive2027',
          lease: session.begin(),
        ),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(boxes, contains('Archive2027'));
      expect(boxes, isNot(contains('Projects')));

      expect(
        await provider.deleteMailFolder(
          mailbox: MailMailboxId('Archive2027', account: acct),
          lease: session.begin(),
        ),
        isA<MailSuccess<MailUnit>>(),
      );
      expect(boxes, isNot(contains('Archive2027')));
    },
  );

  test(
    'IMAP XOAUTH2 SASL handshake transmits bearer token and succeeds',
    () async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(server.close);

      String? receivedAuthPayload;
      final sub = server.listen((socket) {
        socket.write(
          '* OK [CAPABILITY IMAP4rev1 AUTH=XOAUTH2 SASL-IR] Ready\r\n',
        );
        var buffer = '';
        socket.listen((bytes) {
          buffer += utf8.decode(bytes);
          while (buffer.contains('\r\n')) {
            final idx = buffer.indexOf('\r\n');
            final line = buffer.substring(0, idx);
            buffer = buffer.substring(idx + 2);
            final parts = line.split(' ');
            if (parts.length < 2) continue;
            final tag = parts[0];
            final cmd = parts[1].toUpperCase();
            switch (cmd) {
              case 'CAPABILITY':
                socket.write('* CAPABILITY IMAP4rev1 AUTH=XOAUTH2 SASL-IR\r\n');
                socket.write('$tag OK CAPABILITY completed\r\n');
              case 'AUTHENTICATE':
                if (parts.length >= 4 && parts[2].toUpperCase() == 'XOAUTH2') {
                  receivedAuthPayload = utf8.decode(base64Decode(parts[3]));
                  socket.write('$tag OK AUTHENTICATE completed\r\n');
                } else {
                  socket.write('$tag NO unsupported\r\n');
                }
              case 'LIST':
                socket.write('* LIST (\\HasNoChildren) "/" "INBOX"\r\n');
                socket.write('$tag OK LIST completed\r\n');
              default:
                socket.write('$tag OK\r\n');
            }
          }
        });
      });
      addTearDown(sub.cancel);

      final acct = MailAccountId(
        'imap-xoauth2',
        profile: MailProfileId('imap', hostId: '127.0.0.1'),
      );
      final provider = _loopbackProvider(
        account: acct,
        port: server.port,
        secret: 'ya29.access-token',
        authentication: MailImapAuthentication.xoauth2,
      );
      final session = MailAccountSession(acct);
      final boxes = await provider.listMailboxes(session.begin());
      expect(boxes, isA<MailSuccess<List<MailMailbox>>>());
      expect(
        receivedAuthPayload,
        'user=alice@example.test\x01auth=Bearer ya29.access-token\x01\x01',
      );
    },
  );

  test(
    'Live read-only IMAP list + IDLE/DONE smoke test against imap.mailbox.org (opt-in)',
    () async {
      final login = Platform.environment['MBOX_LOGIN'] ?? '';
      final pw = Platform.environment['MBOX_PW'] ?? '';
      final acct = MailAccountId(
        'live-imap',
        profile: MailProfileId('imap', hostId: 'imap.mailbox.org'),
      );
      final provider = createMailImapProvider(
        configuration: MailImapConfiguration(
          account: acct,
          endpoint: MailServerEndpoint(
            host: 'imap.mailbox.org',
            port: 993,
            tls: MailTlsMode.implicitTls,
          ),
          username: login,
          credential: MailCredentialReference(account: acct, key: 'live'),
        ),
        credentialStore: _Vault(pw),
      );
      final session = MailAccountSession(acct);
      final boxesRes = await provider.listMailboxes(session.begin());
      expect(boxesRes, isA<MailSuccess<List<MailMailbox>>>());
      final boxes = (boxesRes as MailSuccess<List<MailMailbox>>).value;
      expect(boxes.any((b) => b.id.value.toUpperCase() == 'INBOX'), isTrue);

      final push = provider as MailFolderPushProvider;
      final idleRes = await push.waitForFolderChanges(
        MailMailboxId('INBOX', account: acct),
        heartbeatSeconds: 2,
        lease: session.begin(),
      );
      expect(idleRes, isA<MailSuccess<MailPushNotification>>());
    },
    skip:
        Platform.environment['CRISPOFFICE_LIVE_TESTS'] != '1' ||
            (Platform.environment['MBOX_LOGIN'] ?? '').isEmpty ||
            (Platform.environment['MBOX_PW'] ?? '').isEmpty
        ? 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live IMAP test'
        : false,
  );
}
