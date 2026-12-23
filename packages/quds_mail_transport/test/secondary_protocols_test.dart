import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_transport/src/jmap/native/contacts_calendar.dart';
import 'package:quds_mail_transport/src/pop3/native/provider.dart';
import 'package:quds_mail_transport/src/sieve/native/client.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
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
  test('Task 23a: ManageSieve TLS script CRUD and MailServerRulesProvider round-trip', () async {
    final scripts = <String, String>{};
    String? activeScript;

    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      localTlsServerContext(),
    );
    addTearDown(server.close);

    server.listen((socket) {
      final buf = <int>[];
      int? expectLiteralBytes;
      String? pendingScriptName;

      void sendLine(String line) => socket.add(utf8.encode('$line\r\n'));

      sendLine('"IMPLEMENTATION" "CrispOffice MockSieve"');
      sendLine('"SASL" "PLAIN"');
      sendLine('OK');

      socket.listen((chunk) {
        buf.addAll(chunk);
        while (true) {
          if (expectLiteralBytes != null) {
            if (buf.length < expectLiteralBytes! + 2) return;
            final content = utf8.decode(buf.sublist(0, expectLiteralBytes!));
            buf.removeRange(0, expectLiteralBytes! + 2);
            scripts[pendingScriptName!] = content;
            expectLiteralBytes = null;
            pendingScriptName = null;
            sendLine('OK');
            continue;
          }
          final lf = buf.indexOf(0x0A);
          if (lf < 0) return;
          final end = (lf > 0 && buf[lf - 1] == 0x0D) ? lf - 1 : lf;
          final line = utf8.decode(buf.sublist(0, end));
          buf.removeRange(0, lf + 1);

          if (line.startsWith('AUTHENTICATE')) {
            sendLine('OK');
          } else if (line == 'LISTSCRIPTS') {
            for (final name in scripts.keys) {
              final suffix = name == activeScript ? ' ACTIVE' : '';
              sendLine('"$name"$suffix');
            }
            sendLine('OK');
          } else if (line.startsWith('GETSCRIPT ')) {
            final name = line.substring('GETSCRIPT '.length).replaceAll('"', '');
            final body = scripts[name];
            if (body == null) {
              sendLine('NO "Not found"');
            } else {
              final bytes = utf8.encode(body);
              sendLine('{${bytes.length}}');
              socket.add(bytes);
              sendLine('');
              sendLine('OK');
            }
          } else if (line.startsWith('PUTSCRIPT ')) {
            final m = RegExp(r'^PUTSCRIPT "([^"]+)" \{(\d+)\+?\}$').firstMatch(line);
            if (m != null) {
              pendingScriptName = m.group(1)!;
              expectLiteralBytes = int.parse(m.group(2)!);
            }
          } else if (line.startsWith('SETACTIVE ')) {
            final name = line.substring('SETACTIVE '.length).replaceAll('"', '');
            activeScript = name.isEmpty ? null : name;
            sendLine('OK');
          } else if (line.startsWith('DELETESCRIPT ')) {
            final name = line.substring('DELETESCRIPT '.length).replaceAll('"', '');
            scripts.remove(name);
            sendLine('OK');
          } else if (line == 'LOGOUT') {
            sendLine('OK');
            socket.close();
          }
        }
      });
    });

    final account = MailAccountId(
      'sieve-1',
      profile: MailProfileId('imap', hostId: '127.0.0.1'),
    );
    final ref = MailCredentialReference(account: account, key: 'sieve');
    final client = NativeMailSieveClient(
      configuration: MailSieveConfiguration(
        account: account,
        endpoint: MailServerEndpoint(
          host: '127.0.0.1',
          port: server.port,
          tls: MailTlsMode.implicitTls,
        ),
        username: 'alice',
        credential: ref,
      ),
      credentialStore: _Vault('secret-pw'),
      securityContext: localTlsTrustContext(),
    );
    final session = MailAccountSession(account);
    addTearDown(session.dispose);

    // Create rule via MailServerRulesProvider -> writes active RFC 5228 script
    final createdRes = await client.createInboxRule(
      MailServerRule(
        displayName: 'Auto-file CI',
        senderContains: const ['ci@example.com'],
        moveToFolderId: 'CI',
        markAsRead: true,
        stopProcessingRules: true,
      ),
      lease: session.begin(),
    );
    expect(createdRes, isA<MailSuccess<MailServerRule>>());
    expect(activeScript, 'crispoffice');
    expect(scripts['crispoffice'], contains('fileinto "CI";'));
    expect(scripts['crispoffice'], contains('addflag "\\\\Seen";'));

    // List rules back via MailServerRulesProvider
    final listed = await client.listInboxRules(lease: session.begin());
    expect(listed, isA<MailSuccess<List<MailServerRule>>>());
    final rules = (listed as MailSuccess<List<MailServerRule>>).value;
    expect(rules, hasLength(1));
    expect(rules.single.displayName, 'Auto-file CI');
    expect(rules.single.moveToFolderId, 'CI');

    // Delete rule
    final deleted = await client.deleteInboxRule(
      rules.single.id!,
      lease: session.begin(),
    );
    expect(deleted, isA<MailSuccess<MailUnit>>());
    final after =
        (await client.listInboxRules(lease: session.begin())
                as MailSuccess<List<MailServerRule>>)
            .value;
    expect(after, isEmpty);
  });

  test('Task 23b: POP3 over TLS lists INBOX, fetches headers/message, and deletes', () async {
    final deletedNums = <int>{};
    const msg1 =
        'From: Alice <alice@example.com>\r\n'
        'To: Bob <bob@example.com>\r\n'
        'Subject: Hello POP3\r\n'
        'Date: Sun, 20 Dec 2026 12:00:00 +0000\r\n'
        '\r\n'
        'POP3 message body.\r\n'
        '..dot-stuffed line';

    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      localTlsServerContext(),
    );
    addTearDown(server.close);

    server.listen((socket) {
      final buf = <int>[];
      void send(String s) => socket.add(latin1.encode('$s\r\n'));
      send('+OK POP3 ready');
      socket.listen((chunk) {
        buf.addAll(chunk);
        while (true) {
          final lf = buf.indexOf(0x0A);
          if (lf < 0) return;
          final end = (lf > 0 && buf[lf - 1] == 0x0D) ? lf - 1 : lf;
          final line = latin1.decode(buf.sublist(0, end)).trim();
          buf.removeRange(0, lf + 1);
          final upper = line.toUpperCase();
          if (upper.startsWith('USER ') || upper.startsWith('PASS ')) {
            send('+OK');
          } else if (upper == 'STAT') {
            send('+OK ${deletedNums.contains(1) ? 0 : 1} 200');
          } else if (upper == 'UIDL') {
            send('+OK');
            if (!deletedNums.contains(1)) send('1 uid-pop-1');
            send('.');
          } else if (upper.startsWith('TOP 1')) {
            send('+OK');
            send(msg1.split('\r\n\r\n').first);
            send('.');
          } else if (upper == 'RETR 1') {
            send('+OK');
            send(msg1);
            send('.');
          } else if (upper == 'DELE 1') {
            deletedNums.add(1);
            send('+OK deleted');
          } else if (upper == 'QUIT') {
            send('+OK bye');
            socket.close();
          }
        }
      });
    });

    final account = MailAccountId(
      'pop3-1',
      profile: MailProfileId('imap', hostId: '127.0.0.1'),
    );
    final ref = MailCredentialReference(account: account, key: 'pop');
    final provider = NativeMailPop3Provider(
      configuration: MailPop3Configuration(
        account: account,
        endpoint: MailServerEndpoint(
          host: '127.0.0.1',
          port: server.port,
          tls: MailTlsMode.implicitTls,
        ),
        username: 'bob',
        credential: ref,
      ),
      credentialStore: _Vault('pw'),
      securityContext: localTlsTrustContext(),
    );
    final session = MailAccountSession(account);
    addTearDown(session.dispose);

    final boxes =
        (await provider.listMailboxes(session.begin())
                as MailSuccess<List<MailMailbox>>)
            .value;
    expect(boxes.single.displayName, 'INBOX');
    expect(boxes.single.totalCount, 1);

    final headers =
        (await provider.fetchHeaders(
                  boxes.single.id,
                  limit: 10,
                  lease: session.begin(),
                )
                as MailSuccess<MailHeaderPage>)
            .value;
    expect(headers.messages, hasLength(1));
    expect(headers.messages.single.envelope.subject, 'Hello POP3');

    final msg =
        (await provider.fetchMessage(
                  headers.messages.single.remote,
                  budget: const MailReadBudget(),
                  lease: session.begin(),
                )
                as MailSuccess<MailMessage>)
            .value;
    expect(msg.body.plainText, contains('POP3 message body.'));
    expect(msg.body.plainText, contains('.dot-stuffed line'));

    final delRes = await provider.apply(
      MailDelete(id: 'del-1', message: headers.messages.single.remote),
      session.begin(),
    );
    expect(delRes, isA<MailSuccess<MailUnit>>());
    expect(deletedNums, contains(1));
  });

  test('Task 23c: JMAP Contacts (RFC 9610) and JMAP Calendars (RFC 8984) CRUD', () async {
    final cards = <String, Map<String, Object?>>{
      'card-1': {
        'id': 'card-1',
        'uid': 'u-card-1',
        'name': {
          'full': 'Ada Lovelace',
          'components': [
            {'kind': 'given', 'value': 'Ada'},
            {'kind': 'surname', 'value': 'Lovelace'},
          ],
        },
        'emails': {
          'e1': {'address': 'ada@example.com'},
        },
      },
    };
    final events = <String, Map<String, Object?>>{
      'ev-1': {
        'id': 'ev-1',
        'title': 'JMAP Standup',
        'start': '2026-12-21T09:00:00',
        'duration': 'PT30M',
        'locations': {
          'l1': {'name': 'Room 42'},
        },
      },
    };

    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      localTlsServerContext(),
    );
    addTearDown(() => server.close(force: true));
    final baseUrl = 'https://127.0.0.1:${server.port}';

    server.listen((req) async {
      if (req.uri.path == '/jmap/session') {
        req.response.statusCode = 200;
        req.response.write(
          jsonEncode({
            'capabilities': {
              'urn:ietf:params:jmap:core': const <String, Object?>{},
              'urn:ietf:params:jmap:contacts': const <String, Object?>{},
              'urn:ietf:params:jmap:calendars': const <String, Object?>{},
            },
            'primaryAccounts': {
              'urn:ietf:params:jmap:core': 'u1',
              'urn:ietf:params:jmap:contacts': 'u1',
              'urn:ietf:params:jmap:calendars': 'u1',
            },
            'apiUrl': '$baseUrl/jmap/api',
          }),
        );
        await req.response.close();
        return;
      }
      final body = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(body) as Map<String, Object?>;
      final calls = decoded['methodCalls'] as List;
      final responses = <List<Object?>>[];
      for (final rawCall in calls) {
        final c = rawCall as List;
        final method = c[0] as String;
        final args = (c[1] as Map).cast<String, Object?>();
        final callId = c[2] as String;
        switch (method) {
          case 'ContactCard/get':
            responses.add([
              'ContactCard/get',
              {'list': cards.values.toList()},
              callId,
            ]);
          case 'ContactCard/set':
            final created = <String, Object?>{};
            final toCreate = (args['create'] as Map?)?.cast<String, Object?>();
            if (toCreate != null) {
              for (final entry in toCreate.entries) {
                final newId = 'card-${cards.length + 1}';
                final payload = Map<String, Object?>.from(entry.value as Map)
                  ..['id'] = newId
                  ..['uid'] = 'u-$newId';
                cards[newId] = payload;
                created[entry.key] = {'id': newId, 'uid': 'u-$newId'};
              }
            }
            final destroy = (args['destroy'] as List?)?.cast<String>();
            if (destroy != null) {
              for (final id in destroy) {
                cards.remove(id);
              }
            }
            responses.add([
              'ContactCard/set',
              {'created': created},
              callId,
            ]);
          case 'Calendar/get':
            responses.add([
              'Calendar/get',
              {
                'list': [
                  {'id': 'cal-1', 'name': 'Personal'},
                ],
              },
              callId,
            ]);
          case 'CalendarEvent/query':
            responses.add([
              'CalendarEvent/query',
              {'ids': events.keys.toList()},
              callId,
            ]);
          case 'CalendarEvent/get':
            responses.add([
              'CalendarEvent/get',
              {'list': events.values.toList()},
              callId,
            ]);
          case 'CalendarEvent/set':
            final toCreate = (args['create'] as Map?)?.cast<String, Object?>();
            if (toCreate != null) {
              for (final entry in toCreate.entries) {
                final id = 'ev-${events.length + 1}';
                events[id] = Map<String, Object?>.from(entry.value as Map)
                  ..['id'] = id;
              }
            }
            final destroy = (args['destroy'] as List?)?.cast<String>();
            if (destroy != null) {
              for (final id in destroy) {
                events.remove(id);
              }
            }
            responses.add(['CalendarEvent/set', const <String, Object?>{}, callId]);
        }
      }
      req.response.statusCode = 200;
      req.response.write(jsonEncode({'methodResponses': responses}));
      await req.response.close();
    });

    final mailAcct = MailAccountId(
      'jmap-cc-1',
      profile: MailProfileId('jmap', hostId: '127.0.0.1'),
    );
    final taskAcct = TaskAccountId('jmap-cc-1', provider: 'jmap');
    final ref = MailCredentialReference(account: mailAcct, key: 'tok');
    final config = MailJmapConfiguration(
      account: mailAcct,
      sessionEndpoint: Uri.parse('$baseUrl/jmap/session'),
      username: 'ada@example.com',
      credential: ref,
    );
    HttpClient makeClient() => HttpClient(context: localTlsTrustContext());

    final contactProvider = NativeJmapContactProvider(
      configuration: config,
      credentialStore: _Vault('tok-1'),
      httpClientFactory: makeClient,
    );
    final calReader = NativeJmapCalendarReader(
      taskAccount: taskAcct,
      configuration: config,
      credentialStore: _Vault('tok-1'),
      httpClientFactory: makeClient,
    );
    final session = MailAccountSession(mailAcct);
    addTearDown(session.dispose);

    // Contacts CRUD
    final list1 =
        (await contactProvider.contacts(session.begin())
                as MailSuccess<List<EwsContact>>)
            .value;
    expect(list1.single.label, 'Ada Lovelace');
    expect(list1.single.emails, ['ada@example.com']);

    final created =
        (await contactProvider.createContact(
                  const {
                    EwsContactField.displayName: 'Grace Hopper',
                    EwsContactField.email1: 'grace@example.com',
                  },
                  session.begin(),
                )
                as MailSuccess<EwsContact>)
            .value;
    expect(created.id, 'card-2');
    await contactProvider.deleteContact(created, session.begin());
    expect(cards.keys, ['card-1']);

    // Calendars CRUD
    final cals =
        (await calReader.calendars(session.begin())
                as TaskSuccess<List<EwsCalendar>>)
            .value;
    expect(cals.single.name, 'Personal');

    final evs =
        (await calReader.agenda(
                  cals.single.id,
                  start: DateTime.utc(2026, 12, 20),
                  end: DateTime.utc(2026, 12, 25),
                  lease: session.begin(),
                )
                as TaskSuccess<List<EwsCalendarEvent>>)
            .value;
    expect(evs.single.title, 'JMAP Standup');
    expect(evs.single.location, 'Room 42');
    expect(evs.single.end.difference(evs.single.start), const Duration(minutes: 30));

    await calReader.createAppointment(
      cals.single.id,
      (
        title: 'Launch Review',
        start: DateTime.utc(2026, 12, 22, 15),
        end: DateTime.utc(2026, 12, 22, 16),
        location: 'HQ',
        description: 'Final signoff',
        allDay: false,
      ),
      session.begin(),
    );
    expect(events, hasLength(2));
  });
}
