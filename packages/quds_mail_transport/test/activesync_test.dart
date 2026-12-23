@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/src/activesync/client.dart';
import 'package:quds_mail_transport/src/activesync/mail.dart';
import 'package:quds_mail_transport/src/activesync/organizer.dart';
import 'package:quds_mail_transport/src/activesync/wbxml.dart';
import 'package:quds_mail_transport/src/ews/calendar.dart';
import 'package:quds_mail_transport/src/ews/configuration.dart';
import 'package:quds_mail_transport/src/ews/contacts.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:test/test.dart';

import 'support/tls_server.dart';

final _account = MailAccountId(
  'exchange',
  profile: MailProfileId('activesync-test', hostId: 'office.test'),
);

final class _Vault implements MailCredentialStore {
  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(
    MailCredentialRecord(
      reference: reference,
      opaqueData: MailBytes(
        Uint8List.fromList(utf8.encode('fixture-password')),
      ),
    ),
  );

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) =>
      throw UnsupportedError('Fixture is read-only');

  @override
  Future<MailResult<MailUnit>> delete(MailCredentialReference reference) =>
      throw UnsupportedError('Fixture is read-only');

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) =>
      throw UnsupportedError('Fixture is read-only');
}

void main() {
  for (final compliance in <bool?>[null, false, true]) {
    final requiresDeviceLock = compliance != null;
    final canEnroll = compliance != false;
    test(
      switch (compliance) {
        false => 'stops before acknowledgement if Windows cannot verify lock',
        true =>
          'enrolls and rechecks the verified device lock on each operation',
        null => 'acknowledges a permissive policy and uses the permanent key',
      },
      () async {
        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          localTlsServerContext(),
        );
        addTearDown(() => server.close(force: true));
        final calls = <(String?, String?, String?)>[];
        server.listen((request) async {
          final bytes = await request.fold(
            BytesBuilder(),
            (buffer, chunk) => buffer..add(chunk),
          );
          final body = decodeEas(bytes.takeBytes(), maxDepth: 16, maxNodes: 64);
          final command = request.uri.queryParameters['Cmd'];
          final key = request.headers.value('X-MS-PolicyKey');
          final policy = body.child(0xe06)?.child(0xe07);
          final proposedKey = policy?.text(0xe09);
          calls.add((command, key, policy?.text(0xe0b)));
          final EasElement response;
          if (command == 'FolderSync' && key == '0') {
            response = EasElement(0x716, [EasElement.value(0x70c, '142')]);
          } else if (command == 'Provision') {
            response = EasElement(0xe05, [
              EasElement.value(0xe0b, '1'),
              EasElement(0xe06, [
                EasElement(0xe07, [
                  EasElement.value(0xe08, EasSession.policyType),
                  EasElement.value(0xe0b, '1'),
                  EasElement.value(0xe09, proposedKey == '17' ? '42' : '17'),
                  if (proposedKey == null)
                    EasElement(0xe0a, [
                      EasElement(0xe0d, [
                        EasElement.value(0xe0e, '0'),
                        if (requiresDeviceLock) EasElement.value(0xe15, '900'),
                      ]),
                    ]),
                ]),
              ]),
            ]);
          } else if (command == 'Sync') {
            final collection = body.child(0x1c)?.child(0x0f);
            final initial = collection?.text(0x0b) == '0';
            response = EasElement(0x05, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0e, '1'),
                  EasElement.value(0x0b, initial ? 'first' : 'next'),
                  EasElement.value(0x12, 'cal-1'),
                  if (!initial)
                    EasElement(0x16, [
                      EasElement(0x07, [
                        EasElement.value(0x0d, 'event-1'),
                        EasElement(0x1d, [
                          EasElement.value(0x406, '1'),
                          EasElement.value(0x427, '20261219'),
                          EasElement.value(0x412, '20261220'),
                          EasElement.value(0x426, 'All-day event'),
                        ]),
                      ]),
                    ]),
                ]),
              ]),
            ]);
          } else {
            response = EasElement(0x716, [
              EasElement.value(0x70c, '1'),
              EasElement(0x70e, [
                EasElement(0x70f, [
                  EasElement.value(0x707, 'Inbox'),
                  EasElement.value(0x708, 'mail-1'),
                  EasElement.value(0x70a, '2'),
                ]),
              ]),
            ]);
          }
          request.response.headers.contentType = ContentType(
            'application',
            'vnd.ms-sync.wbxml',
          );
          request.response.add(encodeEas(response));
          await request.response.close();
        });
        final verifiedTimeouts = <Duration>[];
        final transport = EasTransport(
          MailEwsConfiguration(
            account: _account,
            endpoint: Uri.parse(
              'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
            ),
            username: 'fixture-user',
            credential: MailCredentialReference(account: _account, key: 'test'),
            verifyActiveSyncInactivityLock: (timeout) async {
              verifiedTimeouts.add(timeout);
              return compliance == true;
            },
          ),
          _Vault(),
          const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
        );
        final clients = [
          for (var index = 0; index < (canEnroll ? 2 : 1); index++)
            HttpClient(context: localTlsTrustContext()),
        ].iterator;
        final session = MailAccountSession(_account);
        final organizerAccount = TaskAccountId('exchange', provider: 'ews');
        final request = HttpOverrides.runZoned(
          () async {
            final folders = await transport.run(
              session.begin(),
              (connection) => connection.folders(),
            );
            expect(folders, [(id: 'mail-1', name: 'Inbox', type: 2)]);
            final reader = ActiveSyncCalendarReader(
              organizerAccount,
              transport,
            );
            final result = await reader.agenda(
              TaskListId('cal-1', account: organizerAccount),
              start: DateTime(2026, 12, 19),
              end: DateTime(2026, 12, 20),
              lease: session.begin(),
            );
            expect(result, isA<TaskSuccess<Object>>());
            if (result case TaskSuccess(:final value)) {
              expect(value.single.allDayStart, DateTime.utc(2026, 12, 19));
              expect(value.single.allDayEnd, DateTime.utc(2026, 12, 20));
            }
          },
          createHttpClient: (_) {
            expect(clients.moveNext(), isTrue);
            return clients.current;
          },
        );
        if (!canEnroll) {
          await expectLater(
            request,
            throwsA(
              isA<EasException>()
                  .having(
                    (error) => error.code,
                    'code',
                    MailProblemCode.permissionDenied,
                  )
                  .having(
                    (error) => error.requiredDeviceInactivityLock,
                    'requiredDeviceInactivityLock',
                    const Duration(seconds: 900),
                  ),
            ),
          );
        } else {
          await request;
        }
        expect(calls, [
          ('FolderSync', '0', null),
          ('Provision', '0', null),
          if (canEnroll) ...[
            ('Provision', '0', '1'),
            ('FolderSync', '42', null),
            ('Sync', '42', null),
            ('Sync', '42', null),
          ],
        ]);
        expect(verifiedTimeouts, [
          if (requiresDeviceLock) const Duration(seconds: 900),
          if (compliance == true) const Duration(seconds: 900),
        ]);
      },
    );
  }

  test('WBXML opaque elements round-trip binary bytes including NUL', () {
    final payload = Uint8List.fromList([0, 1, 2, 0x0d, 0x0a, 0xff, 0, 42]);
    final root = EasElement(0x1505, [
      EasElement.value(0x1511, 'attempt-1'),
      const EasElement(0x1508),
      EasElement.opaque(0x1510, payload),
    ]);
    final encoded = encodeEas(root);
    final decoded = decodeEas(encoded, maxDepth: 16, maxNodes: 64);
    expect(decoded.tag, 0x1505);
    expect(decoded.text(0x1511), 'attempt-1');
    expect(decoded.child(0x1508), isNotNull);
    expect(decoded.child(0x1510)?.content, payload);
  });

  test(
    'ActiveSync mail supports send, mutations, search, delta sync, and clean addresses',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));
      final commands = <String>[];
      Uint8List? sentMime;
      server.listen((request) async {
        final bytes = await request.fold(
          BytesBuilder(),
          (buffer, chunk) => buffer..add(chunk),
        );
        final body = decodeEas(bytes.takeBytes(), maxDepth: 16, maxNodes: 128);
        final cmd = request.uri.queryParameters['Cmd'] ?? '';
        commands.add(cmd);
        EasElement? response;
        if (cmd == 'Provision') {
          response = EasElement(0xe05, [
            EasElement.value(0xe0b, '1'),
            EasElement(0xe06, [
              EasElement(0xe07, [
                EasElement.value(0xe08, EasSession.policyType),
                EasElement.value(0xe0b, '2'), // No policy needed
              ]),
            ]),
          ]);
        } else if (cmd == 'Sync') {
          final col = body.child(0x1c)?.child(0x0f);
          final key = col?.text(0x0b);
          final hasCmds = col?.child(0x16) != null;
          if (key == '0') {
            response = EasElement(0x05, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0e, '1'),
                  EasElement.value(0x0b, 'sk-1'),
                  EasElement.value(0x12, col?.text(0x12) ?? '150'),
                ]),
              ]),
            ]);
          } else if (hasCmds) {
            final firstCmd = col!.child(0x16)!.children.first;
            response = EasElement(0x05, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0e, '1'),
                  EasElement.value(0x0b, 'sk-2'),
                  EasElement.value(0x12, col.text(0x12) ?? '150'),
                  EasElement(0x06, [
                    EasElement(firstCmd.tag, [
                      EasElement.value(0x0d, firstCmd.text(0x0d) ?? '150:1'),
                      EasElement.value(0x0e, '1'),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          } else {
            response = EasElement(0x05, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0e, '1'),
                  EasElement.value(0x0b, 'sk-2'),
                  EasElement.value(0x12, col?.text(0x12) ?? '150'),
                  EasElement(0x16, [
                    EasElement(0x07, [
                      EasElement.value(0x0d, '150:1'),
                      EasElement(0x1d, [
                        EasElement.value(0x214, 'Hello'),
                        EasElement.value(
                          0x218,
                          '"alice@example.test" <alice@example.test>',
                        ),
                        EasElement.value(
                          0x216,
                          '"Bob Smith" <bob@example.test>',
                        ),
                        EasElement.value(0x20f, '2026-12-19T20:00:00.000Z'),
                        EasElement.value(0x215, '0'),
                      ]),
                    ]),
                    EasElement(0x09, [EasElement.value(0x0d, '150:old')]),
                  ]),
                ]),
              ]),
            ]);
          }
        } else if (cmd == 'MoveItems') {
          response = EasElement(0x505, [
            EasElement(0x50a, [
              EasElement.value(0x507, '150:1'),
              EasElement.value(0x50b, '3'),
              EasElement.value(0x50c, '15:99'),
            ]),
          ]);
        } else if (cmd == 'SendMail') {
          sentMime = body.child(0x1510)?.content;
          response = null; // Empty 200 OK on success
        } else if (cmd == 'Search') {
          final storeName = body.child(0x0f07)?.text(0x0f08);
          if (storeName == 'GAL') {
            response = EasElement(0x0f05, [
              EasElement.value(0x0f0c, '1'),
              EasElement(0x0f0d, [
                EasElement(0x0f07, [
                  EasElement.value(0x0f0c, '1'),
                  EasElement(0x0f0e, [
                    EasElement(0x0f0f, [
                      EasElement.value(0x1005, 'Ada Lovelace'),
                      EasElement.value(0x100f, 'ada@example.test'),
                      EasElement.value(0x1009, 'Analytical Corp'),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          } else {
            response = EasElement(0x0f05, [
              EasElement.value(0x0f0c, '1'),
              EasElement(0x0f0d, [
                EasElement(0x0f07, [
                  EasElement.value(0x0f0c, '1'),
                  EasElement.value(0x0f10, '1'),
                  EasElement(0x0f0e, [
                    EasElement.value(0x12, '150'),
                    EasElement.value(0x0d, '150:1'),
                    EasElement(0x0f0f, [
                      EasElement.value(0x214, 'Found Subject'),
                      EasElement.value(0x218, '"Ada" <ada@example.test>'),
                      EasElement.value(0x215, '1'),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          }
        }
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.ms-sync.wbxml',
        );
        if (response != null) request.response.add(encodeEas(response));
        await request.response.close();
      });

      final acct = MailAccountId(
        'eas-full',
        profile: MailProfileId('activesync-full', hostId: 'office.test'),
      );
      final transport = EasTransport(
        MailEwsConfiguration(
          account: acct,
          endpoint: Uri.parse(
            'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
          ),
          username: 'fixture-user',
          credential: MailCredentialReference(account: acct, key: 'test'),
        ),
        _Vault(),
        const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
      );
      final mail = ActiveSyncMailProvider(transport, const QudsMimeCodec());
      final contacts = ActiveSyncContacts(transport);
      final session = MailAccountSession(acct);
      final inbox = MailMailboxId('150', account: acct);
      final archive = MailMailboxId('15', account: acct);

      final clients = [
        for (var i = 0; i < 16; i++)
          HttpClient(context: localTlsTrustContext()),
      ].iterator;
      await HttpOverrides.runZoned(
        () async {
          final caps = await mail.capabilities(session.begin());
          expect(
            (caps as MailSuccess<MailCapabilities>).value.supports(
              MailCapability.send,
            ),
            isTrue,
          );
          expect(caps.value.supports(MailCapability.move), isTrue);
          expect(caps.value.supports(MailCapability.search), isTrue);

          final delta = await mail.pullChanges(
            inbox,
            limit: 10,
            lease: session.begin(),
          );
          final page = (delta as MailSuccess<MailSyncPage>).value;
          expect(page.upserts.length, 1);
          expect(page.tombstones.length, 1);
          // Display name equal to email should not duplicate or keep redundant label.
          expect(page.upserts.single.envelope.from.length, 1);
          expect(
            page.upserts.single.envelope.from.single.address,
            'alice@example.test',
          );
          expect(page.upserts.single.envelope.from.single.displayName, isNull);
          expect(
            page.upserts.single.envelope.to.single.displayName,
            'Bob Smith',
          );
          expect(
            page.upserts.single.envelope.to.single.address,
            'bob@example.test',
          );

          final id = page.upserts.single.remote;
          expect(
            await mail.apply(
              MailSetRead(id: 'op1', message: id, read: true),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            await mail.apply(
              MailSetFlagged(id: 'op2', message: id, flagged: true),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            await mail.apply(
              MailMove(id: 'op3', message: id, destination: archive),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            await mail.apply(
              MailDelete(id: 'op4', message: id),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );

          final rawWire = Uint8List.fromList(
            utf8.encode('From: a@b\r\nTo: c@d\r\n\r\nHi'),
          );
          final prepared = MailPreparedMessage(
            account: acct,
            draftId: 'draft-1',
            draftRevision: 1,
            envelope: MailTransportEnvelope(sender: 'a@b', recipients: ['c@d']),
            wire: MailBytes(rawWire),
          );
          final sent = await mail.submit(
            prepared,
            attemptId: 'attempt-42',
            lease: session.begin(),
          );
          expect(sent.outcome, MailSubmissionOutcome.accepted);
          expect(sent.sentCopySaved, isTrue);
          expect(sentMime, rawWire);

          final searchRes = await mail.search(
            MailProviderSearchRequest(mailbox: inbox, query: 'Found'),
            lease: session.begin(),
          );
          final sr = (searchRes as MailSuccess<MailProviderSearchResult>).value;
          expect(sr.messages.single.envelope.subject, 'Found Subject');

          final galRes = await contacts.searchDirectory('Ada', session.begin());
          final gal = (galRes as MailSuccess<List<EwsContact>>).value;
          expect(gal.single.label, 'Ada Lovelace');
          expect(gal.single.emails, ['ada@example.test']);
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );

      expect(
        commands,
        containsAll(['Sync', 'MoveItems', 'SendMail', 'Search']),
      );
    },
  );

  test(
    'ActiveSync calendar expands weekly recurrences and honors exceptions',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final bytes = await request.fold(
          BytesBuilder(),
          (buffer, chunk) => buffer..add(chunk),
        );
        final body = decodeEas(bytes.takeBytes(), maxDepth: 16, maxNodes: 128);
        final col = body.child(0x1c)?.child(0x0f);
        final initial = col?.text(0x0b) == '0';
        final response = EasElement(0x05, [
          EasElement(0x1c, [
            EasElement(0x0f, [
              EasElement.value(0x0e, '1'),
              EasElement.value(0x0b, initial ? 'sk-1' : 'sk-2'),
              EasElement.value(0x12, 'cal-1'),
              if (!initial)
                EasElement(0x16, [
                  EasElement(0x07, [
                    EasElement.value(0x0d, 'rec-1'),
                    EasElement(0x1d, [
                      EasElement.value(0x406, '0'),
                      EasElement.value(0x427, '20261201T090000Z'), // Tue Dec 1
                      EasElement.value(0x412, '20261201T100000Z'),
                      EasElement.value(0x426, 'Weekly Standup'),
                      EasElement(0x40e, [EasElement.value(0x40f, 'Team')]),
                      EasElement(0x41b, [
                        EasElement.value(0x41c, '1'), // Weekly
                        EasElement.value(0x41f, '1'), // Every 1 week
                        EasElement.value(0x420, '4'), // Tuesday (bit 2 = 4)
                      ]),
                      EasElement(0x414, [
                        // Delete Dec 8 occurrence
                        EasElement(0x413, [
                          EasElement.value(0x415, '1'),
                          EasElement.value(0x416, '20261208T090000Z'),
                        ]),
                        // Rename Dec 15 occurrence
                        EasElement(0x413, [
                          EasElement.value(0x416, '20261215T090000Z'),
                          EasElement.value(0x427, '20261215T110000Z'),
                          EasElement.value(0x412, '20261215T120000Z'),
                          EasElement.value(0x426, 'Standup (Moved)'),
                        ]),
                      ]),
                    ]),
                  ]),
                ]),
            ]),
          ]),
        ]);
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.ms-sync.wbxml',
        );
        request.response.add(encodeEas(response));
        await request.response.close();
      });

      final acct = MailAccountId(
        'eas-cal-rec',
        profile: MailProfileId('activesync-rec', hostId: 'office.test'),
      );
      final taskAcct = TaskAccountId('eas-cal-rec', provider: 'ews');
      final transport = EasTransport(
        MailEwsConfiguration(
          account: acct,
          endpoint: Uri.parse(
            'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
          ),
          username: 'fixture-user',
          credential: MailCredentialReference(account: acct, key: 'test'),
        ),
        _Vault(),
        const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
      );
      final reader = ActiveSyncCalendarReader(taskAcct, transport);
      final session = MailAccountSession(acct);

      final calClients = [
        for (var i = 0; i < 4; i++) HttpClient(context: localTlsTrustContext()),
      ].iterator;
      await HttpOverrides.runZoned(
        () async {
          final res = await reader.agenda(
            TaskListId('cal-1', account: taskAcct),
            start: DateTime.utc(2026, 12, 1),
            end: DateTime.utc(2026, 12, 24),
            lease: session.begin(),
          );
          final events = (res as TaskSuccess<List<EwsCalendarEvent>>).value;
          // Tuesdays in Dec 1..23: Dec 1, Dec 8 (deleted), Dec 15 (moved), Dec 22 -> 3 events.
          expect(events.length, 3);
          expect(events[0].start, DateTime.utc(2026, 12, 1, 9));
          expect(events[0].categories, ['Team']);
          expect(events[1].start, DateTime.utc(2026, 12, 15, 11));
          expect(events[1].title, 'Standup (Moved)');
          expect(events[2].start, DateTime.utc(2026, 12, 22, 9));
        },
        createHttpClient: (_) {
          expect(calClients.moveNext(), isTrue);
          return calClients.current;
        },
      );
    },
  );

  test(
    'ActiveSync supports move receipts, server drafts, Ping, folders, SmartReply/Forward, attachments, OOF, MeetingResponse, and Notes',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));
      final seenCommands = <String>[];
      final draftMime = utf8.encode(
        'From: a@example.test\r\n'
        'To: b@example.test\r\n'
        'Subject: Draft Note\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        'Draft body text',
      );
      var draftDeleted = false;
      final attachmentBytes = Uint8List.fromList([
        0x25,
        0x50,
        0x44,
        0x46,
        0x2d,
      ]);

      server.listen((request) async {
        final cmd = request.uri.queryParameters['Cmd'] ?? '';
        seenCommands.add(cmd);
        final bytes = await request.fold(
          BytesBuilder(),
          (buffer, chunk) => buffer..add(chunk),
        );
        final body = decodeEas(bytes.takeBytes(), maxDepth: 32, maxNodes: 512);
        EasElement? response;

        if (cmd == 'Provision') {
          response = EasElement(0xe05, [
            EasElement.value(0xe0b, '1'),
            EasElement(0xe06, [
              EasElement(0xe07, [
                EasElement.value(0xe08, EasSession.policyType),
                EasElement.value(0xe0b, '2'),
              ]),
            ]),
          ]);
        } else if (cmd == 'FolderSync') {
          response = EasElement(0x716, [
            EasElement.value(0x70c, '1'),
            EasElement.value(0x712, 'fsk-1'),
            EasElement(0x70e, [
              EasElement(0x70f, [
                EasElement.value(0x708, '150'),
                EasElement.value(0x707, 'Inbox'),
                EasElement.value(0x70a, '2'),
              ]),
              EasElement(0x70f, [
                EasElement.value(0x708, '30'),
                EasElement.value(0x707, 'Drafts'),
                EasElement.value(0x70a, '3'),
              ]),
              EasElement(0x70f, [
                EasElement.value(0x708, '40'),
                EasElement.value(0x707, 'Deleted Items'),
                EasElement.value(0x70a, '4'),
              ]),
              EasElement(0x70f, [
                EasElement.value(0x708, '90'),
                EasElement.value(0x707, 'Notes'),
                EasElement.value(0x70a, '10'),
              ]),
            ]),
          ]);
        } else if (cmd == 'MoveItems') {
          response = EasElement(0x505, [
            EasElement(0x50a, [
              EasElement.value(0x507, '150:1'),
              EasElement.value(0x50b, '3'),
              EasElement.value(0x50c, '15:77'),
            ]),
          ]);
        } else if (cmd == 'Sync') {
          final col = body.child(0x1c)!.child(0x0f)!;
          final key = col.text(0x0b);
          final folderId = col.text(0x12)!;
          final cmds = col.child(0x16);
          if (key == '0') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'sk-1'),
                  EasElement.value(0x12, folderId),
                  EasElement.value(0x0e, '1'),
                ]),
              ]),
            ]);
          } else if (cmds != null) {
            final op = cmds.children.first;
            if (op.tag == 0x07) {
              final assignedId = folderId == '30' ? '30:9' : '90:2';
              response = EasElement(5, [
                EasElement(0x1c, [
                  EasElement(0x0f, [
                    EasElement.value(0x0b, 'sk-2'),
                    EasElement.value(0x12, folderId),
                    EasElement.value(0x0e, '1'),
                    EasElement(0x06, [
                      EasElement(0x07, [
                        EasElement.value(0x0c, op.text(0x0c) ?? 'c1'),
                        EasElement.value(0x0d, assignedId),
                        EasElement.value(0x0e, '1'),
                      ]),
                    ]),
                  ]),
                ]),
              ]);
            } else {
              if (folderId == '30' && op.tag == 0x09) draftDeleted = true;
              response = EasElement(5, [
                EasElement(0x1c, [
                  EasElement(0x0f, [
                    EasElement.value(0x0b, 'sk-2'),
                    EasElement.value(0x12, folderId),
                    EasElement.value(0x0e, '1'),
                  ]),
                ]),
              ]);
            }
          } else if (folderId == '90') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'sk-notes'),
                  EasElement.value(0x12, '90'),
                  EasElement.value(0x0e, '1'),
                  EasElement(0x16, [
                    EasElement(7, [
                      EasElement.value(0x0d, '90:1'),
                      EasElement(0x1d, [
                        EasElement.value(0x1705, 'Project Ideas'),
                        EasElement.value(0x1707, '2026-12-19T12:00:00.000Z'),
                        EasElement(0x1708, [EasElement.value(0x1709, 'Work')]),
                        EasElement(0x110a, [
                          EasElement.value(0x1106, '1'),
                          EasElement.value(0x110b, 'First note body'),
                        ]),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          }
        } else if (cmd == 'ItemOperations') {
          final fetch = body.child(0x1406)!;
          final fileRef = fetch.text(0x1111);
          if (fileRef != null) {
            response = EasElement(0x1405, [
              EasElement.value(0x140d, '1'),
              EasElement(0x140e, [
                EasElement(0x1406, [
                  EasElement.value(0x140d, '1'),
                  EasElement.value(0x1111, fileRef),
                  EasElement(0x140b, [
                    EasElement.value(0x1117, 'application/pdf'),
                    EasElement.value(0x140c, base64Encode(attachmentBytes)),
                  ]),
                ]),
              ]),
            ]);
          } else if (draftDeleted) {
            response = EasElement(0x1405, [
              EasElement.value(0x140d, '1'),
              EasElement(0x140e, [
                EasElement(0x1406, [EasElement.value(0x140d, '8')]),
              ]),
            ]);
          } else {
            response = EasElement(0x1405, [
              EasElement.value(0x140d, '1'),
              EasElement(0x140e, [
                EasElement(0x1406, [
                  EasElement.value(0x140d, '1'),
                  EasElement.value(0x12, fetch.text(0x12)!),
                  EasElement.value(0x0d, fetch.text(0x0d)!),
                  EasElement(0x140b, [
                    EasElement(0x110a, [
                      EasElement.value(0x1106, '4'),
                      EasElement.opaque(0x110b, Uint8List.fromList(draftMime)),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          }
        } else if (cmd == 'Ping') {
          response = EasElement(0xd05, [
            EasElement.value(0xd07, '2'),
            EasElement(0xd09, [EasElement.value(0xd0a, '150')]),
          ]);
        } else if (cmd == 'FolderCreate') {
          response = EasElement(0x713, [
            EasElement.value(0x70c, '1'),
            EasElement.value(0x712, 'fsk-2'),
            EasElement.value(0x708, '201'),
          ]);
        } else if (cmd == 'FolderUpdate') {
          response = EasElement(0x715, [
            EasElement.value(0x70c, '1'),
            EasElement.value(0x712, 'fsk-3'),
          ]);
        } else if (cmd == 'FolderDelete') {
          response = EasElement(0x714, [
            EasElement.value(0x70c, '1'),
            EasElement.value(0x712, 'fsk-4'),
          ]);
        } else if (cmd == 'SmartReply' || cmd == 'SmartForward') {
          response = null; // 200 OK empty body on success.
        } else if (cmd == 'Settings') {
          final oof = body.child(0x1209)!;
          if (oof.child(0x1207) != null) {
            response = EasElement(0x1205, [
              EasElement.value(0x1206, '1'),
              EasElement(0x1209, [
                EasElement.value(0x1206, '1'),
                EasElement(0x1207, [
                  EasElement.value(0x120a, '2'),
                  EasElement.value(0x120b, '2026-12-20T08:00:00.000Z'),
                  EasElement.value(0x120c, '2026-12-27T18:00:00.000Z'),
                  EasElement(0x120d, [
                    const EasElement(0x120e),
                    EasElement.value(0x1211, '1'),
                    EasElement.value(0x1212, 'Out on holiday'),
                    EasElement.value(0x1213, 'Text'),
                  ]),
                ]),
              ]),
            ]);
          } else {
            response = EasElement(0x1205, [
              EasElement.value(0x1206, '1'),
              EasElement(0x1209, [EasElement.value(0x1206, '1')]),
            ]);
          }
        } else if (cmd == 'MeetingResponse') {
          response = EasElement(0x807, [
            EasElement(0x80a, [
              EasElement.value(0x808, '150:42'),
              EasElement.value(0x80b, '1'),
              EasElement.value(0x805, 'cal-1:99'),
            ]),
          ]);
        }

        request.response.headers.contentType = ContentType(
          'application',
          'vnd.ms-sync.wbxml',
        );
        if (response != null) request.response.add(encodeEas(response));
        await request.response.close();
      });

      final acct = MailAccountId(
        'eas-complete',
        profile: MailProfileId('activesync-complete', hostId: 'office.test'),
      );
      final taskAcct = TaskAccountId('eas-complete', provider: 'ews');
      final transport = EasTransport(
        MailEwsConfiguration(
          account: acct,
          endpoint: Uri.parse(
            'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
          ),
          username: 'fixture-user',
          credential: MailCredentialReference(account: acct, key: 'test'),
        ),
        _Vault(),
        const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
      );
      final mail = ActiveSyncMailProvider(transport, const QudsMimeCodec());
      final calendar = ActiveSyncCalendarReader(taskAcct, transport);
      final notes = ActiveSyncNotesReader(taskAcct, transport);
      final session = MailAccountSession(acct);

      final clients = [
        for (var i = 0; i < 32; i++)
          HttpClient(context: localTlsTrustContext()),
      ].iterator;
      await HttpOverrides.runZoned(
        () async {
          // 1. Move receipt with authoritative DstMsgId transition.
          final srcId = MailOpaqueIdentity(
            provider: MailProviderKind.ews,
            account: acct,
            value: jsonEncode(['150', '150:1']),
          );
          final destFolder = MailMailboxId('15', account: acct);
          final receiptRes = await mail.applyWithReceipt(
            MailMove(id: 'mv-1', message: srcId, destination: destFolder),
            session.begin(),
          );
          final transition = (receiptRes as MailSuccess<MailMutationReceipt>)
              .value
              .identityTransition!;
          expect(transition.destinationMailbox, destFolder);
          expect(
            (transition.destination as MailOpaqueIdentity).value,
            jsonEncode(['15', '15:77']),
          );

          // 2. Server drafts: create -> load -> remove.
          final createdDraft = await mail.createServerDraft(
            MailServerDraftContent(
              wire: MailBytes(Uint8List.fromList(draftMime)),
              sender: 'a@example.test',
              to: ['b@example.test'],
              fingerprint: 'fp-1',
            ),
            session.begin(),
          );
          final draftCopy =
              (createdDraft as MailSuccess<MailDraftServerCopy>).value;
          expect(draftCopy.itemId, jsonEncode(['30', '30:9']));

          final loadedDraft = await mail.loadServerDraft(
            MailOpaqueIdentity(
              provider: MailProviderKind.ews,
              account: acct,
              value: draftCopy.itemId,
            ),
            budget: const MailReadBudget(),
            lease: session.begin(),
          );
          final loaded = (loadedDraft as MailSuccess<MailServerDraft>).value;
          expect(loaded.message.envelope.subject, 'Draft Note');
          expect(loaded.copy.changeKey, draftCopy.changeKey);

          final removed = await mail.removeServerDraft(
            draftCopy,
            session.begin(),
          );
          expect((removed as MailSuccess<bool>).value, isTrue);
          final removedAgain = await mail.removeServerDraft(
            draftCopy,
            session.begin(),
          );
          expect((removedAgain as MailSuccess<bool>).value, isFalse);

          // 3. Ping push notification.
          final pingRes = await mail.pingFolders(
            const [(id: '150', itemClass: 'Email')],
            heartbeatSeconds: 60,
            lease: session.begin(),
          );
          final ping = (pingRes as MailSuccess<EasPingResult>).value;
          expect(ping.status, 2);
          expect(ping.changedFolderIds, ['150']);

          // 4. Folder management: create -> update -> delete.
          final createdFolder = await mail.createFolder(
            displayName: 'Projects',
            lease: session.begin(),
          );
          final projectBox = (createdFolder as MailSuccess<MailMailbox>).value;
          expect(projectBox.id.value, '201');
          expect(
            await mail.updateFolder(
              mailbox: projectBox.id,
              displayName: 'Projects 2026',
              lease: session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            await mail.deleteFolder(
              mailbox: projectBox.id,
              lease: session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );

          // 5. SmartReply & SmartForward.
          final prepared = MailPreparedMessage(
            account: acct,
            draftId: 'd-smart',
            draftRevision: 1,
            envelope: MailTransportEnvelope(
              sender: 'a@example.test',
              recipients: ['b@example.test'],
            ),
            wire: MailBytes(Uint8List.fromList(draftMime)),
          );
          final smartReply = await mail.sendSmartReplyOrForward(
            forward: false,
            source: srcId,
            message: prepared,
            attemptId: 'smart-reply-1',
            lease: session.begin(),
          );
          expect(smartReply.outcome, MailSubmissionOutcome.accepted);
          final smartFwd = await mail.sendSmartReplyOrForward(
            forward: true,
            source: srcId,
            message: prepared,
            attemptId: 'smart-fwd-1',
            lease: session.begin(),
          );
          expect(smartFwd.outcome, MailSubmissionOutcome.accepted);

          // 6. ItemOperations attachment fetch.
          final attRes = await mail.fetchAttachment(
            '150:1:0',
            maxBytes: 1024,
            lease: session.begin(),
          );
          final att =
              (attRes as MailSuccess<({Uint8List bytes, String? contentType})>)
                  .value;
          expect(att.contentType, 'application/pdf');
          expect(att.bytes, attachmentBytes);

          // 7. Settings Out-of-Office read & update.
          final oofRes = await mail.readOofSettings(lease: session.begin());
          final oof = (oofRes as MailSuccess<EasOofSettings>).value;
          expect(oof.state, 2);
          expect(oof.internal?.enabled, isTrue);
          expect(oof.internal?.body, 'Out on holiday');
          expect(
            await mail.updateOofSettings(oof, lease: session.begin()),
            isA<MailSuccess<MailUnit>>(),
          );

          // 8. MeetingResponse (Accept via Calendar and MailMeetingResponder).
          final mrRes = await calendar.respondToMeeting(
            folderId: '150',
            requestId: '150:42',
            userResponse: 1,
            lease: session.begin(),
          );
          expect((mrRes as TaskSuccess<String?>).value, 'cal-1:99');
          final mailMrRes = await mail.respondToMeetingMessage(
            srcId,
            EwsMeetingResponse.accept,
            lease: session.begin(),
          );
          expect((mailMrRes as MailSuccess<String?>).value, 'cal-1:99');

          // 9. Notes: list notebooks, read, create, update, delete.
          final booksRes = await notes.notebooks(session.begin());
          final books =
              (booksRes as TaskSuccess<List<({TaskListId id, String name})>>)
                  .value;
          expect(books.single.id.value, '90');
          final noteList =
              (await notes.readNotes(books.single.id, session.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(noteList.single.subject, 'Project Ideas');
          expect(noteList.single.categories, ['Work']);
          final newNoteId =
              (await notes.createNote(
                        books.single.id,
                        subject: 'New Note',
                        body: 'Hello',
                        lease: session.begin(),
                      )
                      as TaskSuccess<String?>)
                  .value;
          expect(newNoteId, '90:2');
          expect(
            await notes.updateNote(
              books.single.id,
              id: '90:2',
              subject: 'Updated Note',
              body: 'World',
              lease: session.begin(),
            ),
            isA<TaskSuccess<TaskUnit>>(),
          );
          expect(
            await notes.deleteNote(
              books.single.id,
              id: '90:2',
              lease: session.begin(),
            ),
            isA<TaskSuccess<TaskUnit>>(),
          );

          expect(
            seenCommands,
            containsAll([
              'MoveItems',
              'FolderSync',
              'Sync',
              'ItemOperations',
              'Ping',
              'FolderCreate',
              'FolderUpdate',
              'FolderDelete',
              'SmartReply',
              'SmartForward',
              'Settings',
              'MeetingResponse',
            ]),
          );
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
    },
  );

  test(
    'ActiveSync incremental organizer snapshot reuses SyncKey and recovers from expired key',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));
      final sentKeys = <String>[];
      var expireNext = false;

      server.listen((request) async {
        final cmd = request.uri.queryParameters['Cmd'] ?? '';
        final bytes = await request.fold(
          BytesBuilder(),
          (buffer, chunk) => buffer..add(chunk),
        );
        final body = decodeEas(bytes.takeBytes(), maxDepth: 16, maxNodes: 256);
        EasElement? response;
        if (cmd == 'Provision') {
          response = EasElement(0xe05, [
            EasElement.value(0xe0b, '1'),
            EasElement(0xe06, [
              EasElement(0xe07, [
                EasElement.value(0xe08, EasSession.policyType),
                EasElement.value(0xe0b, '2'),
              ]),
            ]),
          ]);
        } else if (cmd == 'Sync') {
          final col = body.child(0x1c)!.child(0x0f)!;
          final key = col.text(0x0b)!;
          sentKeys.add(key);
          if (expireNext && key == 'sk-2') {
            expireNext = false;
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, '0'),
                  EasElement.value(0x12, '90'),
                  EasElement.value(0x0e, '3'), // Expired SyncKey
                ]),
              ]),
            ]);
          } else if (key == '0') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'sk-init'),
                  EasElement.value(0x12, '90'),
                  EasElement.value(0x0e, '1'),
                ]),
              ]),
            ]);
          } else if (key == 'sk-init') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'sk-1'),
                  EasElement.value(0x12, '90'),
                  EasElement.value(0x0e, '1'),
                  EasElement(0x16, [
                    EasElement(7, [
                      EasElement.value(0x0d, '90:1'),
                      EasElement(0x1d, [
                        EasElement.value(0x1705, 'Initial Note'),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          } else if (key == 'sk-1') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'sk-2'),
                  EasElement.value(0x12, '90'),
                  EasElement.value(0x0e, '1'),
                  EasElement(0x16, [
                    EasElement(7, [
                      EasElement.value(0x0d, '90:2'),
                      EasElement(0x1d, [
                        EasElement.value(0x1705, 'Delta Note'),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          }
        }
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.ms-sync.wbxml',
        );
        if (response != null) request.response.add(encodeEas(response));
        await request.response.close();
      });

      final acct = MailAccountId(
        'eas-delta-org',
        profile: MailProfileId('activesync-delta', hostId: 'office.test'),
      );
      final taskAcct = TaskAccountId('eas-delta-org', provider: 'ews');
      final transport = EasTransport(
        MailEwsConfiguration(
          account: acct,
          endpoint: Uri.parse(
            'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
          ),
          username: 'fixture-user',
          credential: MailCredentialReference(account: acct, key: 'test'),
        ),
        _Vault(),
        const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
      );
      final notes = ActiveSyncNotesReader(taskAcct, transport);
      final session = MailAccountSession(acct);
      final nb = TaskListId('90', account: taskAcct);

      final clients = [
        for (var i = 0; i < 12; i++)
          HttpClient(context: localTlsTrustContext()),
      ].iterator;
      await HttpOverrides.runZoned(
        () async {
          final first =
              (await notes.readNotes(nb, session.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(first.map((n) => n.subject).toList(), ['Initial Note']);

          // Second read reuses sk-1 without restarting at 0.
          final second =
              (await notes.readNotes(nb, session.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(second.map((n) => n.subject).toList(), [
            'Initial Note',
            'Delta Note',
          ]);
          expect(sentKeys, ['0', 'sk-init', 'sk-1']);

          // Third read hits Status=3 expired key on sk-2 and transparently resyncs.
          expireNext = true;
          final third =
              (await notes.readNotes(nb, session.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(third.map((n) => n.subject).toList(), ['Initial Note']);
          expect(sentKeys, ['0', 'sk-init', 'sk-1', 'sk-2', '0', 'sk-init']);
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
    },
  );

  test(
    'ActiveSync persists PolicyKey and organizer SyncKey snapshots across restarts',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));

      var provisionCalls = 0;
      var policyKeyCounter = 5500;
      var rejectKeyOnce = false;
      final sentSyncKeys = <String>[];

      server.listen((request) async {
        final bytes = Uint8List.fromList(
          await request.fold<List<int>>(<int>[], (all, chunk) {
            all.addAll(chunk);
            return all;
          }),
        );
        final root = bytes.isEmpty
            ? null
            : decodeEas(bytes, maxDepth: 64, maxNodes: 10000);
        final cmd = request.uri.queryParameters['Cmd'];
        final policyKey = request.headers.value('X-MS-PolicyKey') ?? '0';
        EasElement? response;

        if (cmd == 'Provision') {
          provisionCalls++;
          final ackKey = root?.child(0xe06)?.child(0xe07)?.text(0xe09);
          if (ackKey == null) {
            response = EasElement(0xe05, [
              EasElement.value(0xe0b, '1'),
              EasElement(0xe06, [
                EasElement(0xe07, [
                  EasElement.value(0xe08, 'MS-EAS-Provisioning-WBXML'),
                  EasElement.value(0xe09, '1111'),
                  EasElement.value(0xe0b, '1'),
                  EasElement(0xe0a, [
                    EasElement(0xe0d, [EasElement.value(0xe15, '900')]),
                  ]),
                ]),
              ]),
            ]);
          } else {
            policyKeyCounter++;
            response = EasElement(0xe05, [
              EasElement.value(0xe0b, '1'),
              EasElement(0xe06, [
                EasElement(0xe07, [
                  EasElement.value(0xe08, 'MS-EAS-Provisioning-WBXML'),
                  EasElement.value(0xe09, '$policyKeyCounter'),
                  EasElement.value(0xe0b, '1'),
                ]),
              ]),
            ]);
          }
        } else if (policyKey != '$policyKeyCounter' || rejectKeyOnce) {
          rejectKeyOnce = false;
          request.response.statusCode = 449;
          await request.response.close();
          return;
        } else if (cmd == 'Sync') {
          final col = root?.child(0x1c)?.child(0x0f);
          final key = col?.text(0x0b) ?? '0';
          sentSyncKeys.add(key);
          if (key == '0') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'pk-init'),
                  EasElement.value(0x12, '91'),
                  EasElement.value(0x0e, '1'),
                ]),
              ]),
            ]);
          } else if (key == 'pk-init') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'pk-1'),
                  EasElement.value(0x12, '91'),
                  EasElement.value(0x0e, '1'),
                  EasElement(0x16, [
                    EasElement(7, [
                      EasElement.value(0x0d, '91:1'),
                      EasElement(0x1d, [
                        EasElement.value(0x1705, 'Persisted Note'),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          } else if (key == 'pk-1') {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, 'pk-2'),
                  EasElement.value(0x12, '91'),
                  EasElement.value(0x0e, '1'),
                  EasElement(0x16, [
                    EasElement(7, [
                      EasElement.value(0x0d, '91:2'),
                      EasElement(0x1d, [
                        EasElement.value(0x1705, 'Delta After Restart'),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]);
          } else {
            response = EasElement(5, [
              EasElement(0x1c, [
                EasElement(0x0f, [
                  EasElement.value(0x0b, key),
                  EasElement.value(0x12, '91'),
                  EasElement.value(0x0e, '1'),
                ]),
              ]),
            ]);
          }
        }
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.ms-sync.wbxml',
        );
        if (response != null) request.response.add(encodeEas(response));
        await request.response.close();
      });

      final stateStore = _MemoryActiveSyncStateStore();
      var lockChecks = 0;
      final acct = MailAccountId(
        'eas-persist-org',
        profile: MailProfileId('activesync-persist', hostId: 'office.test'),
      );
      final taskAcct = TaskAccountId('eas-persist-org', provider: 'ews');
      MailEwsConfiguration makeConfig() => MailEwsConfiguration(
        account: acct,
        endpoint: Uri.parse(
          'https://127.0.0.1:${server.port}/Microsoft-Server-ActiveSync',
        ),
        username: 'fixture-user',
        credential: MailCredentialReference(account: acct, key: 'test'),
        verifyActiveSyncInactivityLock: (timeout) async {
          lockChecks++;
          expect(timeout, const Duration(seconds: 900));
          return true;
        },
        activeSyncStateStore: stateStore,
      );

      final nb = TaskListId('91', account: taskAcct);
      final clients = [
        for (var i = 0; i < 12; i++)
          HttpClient(context: localTlsTrustContext()),
      ].iterator;

      await HttpOverrides.runZoned(
        () async {
          // Cold launch: provisions PolicyKey + performs initial Sync.
          final firstNotes = ActiveSyncNotesReader(
            taskAcct,
            EasTransport(
              makeConfig(),
              _Vault(),
              const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
            ),
          );
          final session1 = MailAccountSession(acct);
          final cold =
              (await firstNotes.readNotes(nb, session1.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(cold.map((n) => n.subject).toList(), ['Persisted Note']);
          expect(provisionCalls, 2); // initial + acknowledge
          expect(lockChecks, 1);

          // Simulate full app restart: clear in-memory policies and create a
          // fresh EasTransport + ActiveSyncNotesReader sharing stateStore.
          EasTransport.clearCachedPolicies();
          final restartedNotes = ActiveSyncNotesReader(
            taskAcct,
            EasTransport(
              makeConfig(),
              _Vault(),
              const MailEwsLimits(operationTimeout: Duration(seconds: 5)),
            ),
          );
          final session2 = MailAccountSession(acct);
          final warm =
              (await restartedNotes.readNotes(nb, session2.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(warm.map((n) => n.subject).toList(), [
            'Persisted Note',
            'Delta After Restart',
          ]);
          // Zero additional Provision calls; lock STILL verified; delta SyncKey used!
          expect(provisionCalls, 2);
          expect(lockChecks, 2);
          expect(sentSyncKeys, ['0', 'pk-init', 'pk-1']);

          // Server invalidates persisted PolicyKey (HTTP 449) -> clears & re-provisions.
          rejectKeyOnce = true;
          final after449 =
              (await restartedNotes.readNotes(nb, session2.begin())
                      as TaskSuccess<List<ActiveSyncNote>>)
                  .value;
          expect(after449.length, 2);
          expect(provisionCalls, 4);
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
    },
  );
}

final class _MemoryActiveSyncStateStore implements ActiveSyncStateStore {
  final _data = <String, String>{};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);
}
