import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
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
  test(
    'JMAP provider discovers session, lists, syncs delta, searches, mutates, manages folders, and submits mail',
    () async {
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        localTlsServerContext(),
      );
      addTearDown(() => server.close(force: true));

      final baseUrl = 'https://127.0.0.1:${server.port}';
      final mailboxes = <String, Map<String, Object?>>{
        'mb-inbox': {
          'id': 'mb-inbox',
          'name': 'Inbox',
          'role': 'inbox',
          'totalEmails': 2,
        },
        'mb-drafts': {'id': 'mb-drafts', 'name': 'Drafts', 'role': 'drafts'},
        'mb-sent': {'id': 'mb-sent', 'name': 'Sent', 'role': 'sent'},
        'mb-trash': {'id': 'mb-trash', 'name': 'Trash', 'role': 'trash'},
        'mb-archive': {
          'id': 'mb-archive',
          'name': 'Archive',
          'role': 'archive',
        },
      };
      final emails = <String, Map<String, Object?>>{
        'em-1': {
          'id': 'em-1',
          'blobId': 'blob-1',
          'subject': 'Welcome JMAP',
          'from': [
            {'name': 'Alice', 'email': 'alice@example.test'},
          ],
          'to': [
            {'email': 'bob@example.test'},
          ],
          'sentAt': '2026-12-20T10:00:00Z',
          'receivedAt': '2026-12-20T10:00:00Z',
          'messageId': ['<m1@example.test>'],
          'keywords': <String, Object?>{r'$seen': false},
          'mailboxIds': <String, Object?>{'mb-inbox': true},
        },
      };
      const rawEml =
          'From: Alice <alice@example.test>\r\n'
          'To: bob@example.test\r\n'
          'Subject: Welcome JMAP\r\n'
          'Content-Type: text/plain; charset=utf-8\r\n'
          '\r\n'
          'Hello over JMAP!\r\n';

      var uploadedBytes = 0;
      var submittedCount = 0;

      server.listen((request) async {
        final path = request.uri.path;
        final auth = request.headers.value(HttpHeaders.authorizationHeader);
        if (auth != 'Bearer jmap-token-1') {
          request.response.statusCode = 401;
          await request.response.close();
          return;
        }
        if (request.method == 'GET' && path == '/.well-known/jmap') {
          request.response.statusCode = 301;
          request.response.headers.set('Location', '/jmap/session');
          await request.response.close();
          return;
        }
        if (request.method == 'GET' && path == '/jmap/session') {
          request.response.statusCode = 200;
          request.response.write(
            jsonEncode({
              'capabilities': {
                'urn:ietf:params:jmap:core': const <String, Object?>{},
                'urn:ietf:params:jmap:mail': const <String, Object?>{},
                'urn:ietf:params:jmap:submission': const <String, Object?>{},
              },
              'primaryAccounts': {'urn:ietf:params:jmap:mail': 'u123'},
              'apiUrl': '$baseUrl/jmap/api/',
              'downloadUrl':
                  '$baseUrl/jmap/download/{accountId}/{blobId}/{name}?type={type}',
              'uploadUrl': '$baseUrl/jmap/upload/{accountId}/',
            }),
          );
          await request.response.close();
          return;
        }
        if (request.method == 'GET' && path.startsWith('/jmap/download/')) {
          request.response.statusCode = 200;
          request.response.write(rawEml);
          await request.response.close();
          return;
        }
        if (request.method == 'POST' && path == '/jmap/upload/u123/') {
          final raw = await request.fold<List<int>>(
            <int>[],
            (a, b) => a..addAll(b),
          );
          uploadedBytes = raw.length;
          request.response.statusCode = 201;
          request.response.write(
            jsonEncode({'accountId': 'u123', 'blobId': 'blob-up-1'}),
          );
          await request.response.close();
          return;
        }
        if (request.method == 'POST' && path == '/jmap/api/') {
          final body = utf8.decode(
            await request.fold<List<int>>(<int>[], (a, b) => a..addAll(b)),
          );
          final decoded = jsonDecode(body) as Map<String, Object?>;
          final calls = (decoded['methodCalls']! as List<Object?>)
              .cast<List<Object?>>();
          final responses = <List<Object?>>[];
          List<String> lastQueryIds = const [];

          for (final call in calls) {
            final method = call[0]! as String;
            final args = call[1]! as Map<String, Object?>;
            final callId = call[2]! as String;
            switch (method) {
              case 'Mailbox/get':
                responses.add([
                  'Mailbox/get',
                  {
                    'accountId': 'u123',
                    'state': 'mb-s1',
                    'list': mailboxes.values.toList(),
                  },
                  callId,
                ]);
              case 'Mailbox/set':
                final created = <String, Object?>{};
                final updated = <String, Object?>{};
                final destroyed = <String>[];
                if (args['create'] is Map<String, Object?>) {
                  final map = args['create']! as Map<String, Object?>;
                  for (final e in map.entries) {
                    final spec = e.value! as Map<String, Object?>;
                    mailboxes['mb-custom'] = {
                      'id': 'mb-custom',
                      'name': spec['name'],
                    };
                    created[e.key] = {'id': 'mb-custom'};
                  }
                }
                if (args['update'] is Map<String, Object?>) {
                  final map = args['update']! as Map<String, Object?>;
                  for (final e in map.entries) {
                    final spec = e.value! as Map<String, Object?>;
                    mailboxes[e.key]?['name'] = spec['name'];
                    updated[e.key] = null;
                  }
                }
                if (args['destroy'] is List<Object?>) {
                  for (final id
                      in (args['destroy']! as List<Object?>).cast<String>()) {
                    mailboxes.remove(id);
                    destroyed.add(id);
                  }
                }
                responses.add([
                  'Mailbox/set',
                  {
                    'accountId': 'u123',
                    'created': created,
                    'updated': updated,
                    'destroyed': destroyed,
                  },
                  callId,
                ]);
              case 'Email/query':
                final filter = args['filter'] as Map<String, Object?>? ?? {};
                final mb = filter['inMailbox'] as String?;
                final subj = (filter['subject'] as String?)?.toLowerCase();
                lastQueryIds = [
                  for (final em in emails.values)
                    if ((mb == null ||
                            (em['mailboxIds']! as Map<String, Object?>)[mb] ==
                                true) &&
                        (subj == null ||
                            (em['subject']! as String).toLowerCase().contains(
                              subj,
                            )))
                      em['id']! as String,
                ];
                responses.add([
                  'Email/query',
                  {
                    'accountId': 'u123',
                    'queryState': 'qs1',
                    'position': args['position'] ?? 0,
                    'total': lastQueryIds.length,
                    'ids': lastQueryIds,
                  },
                  callId,
                ]);
              case 'Email/get':
                final reqIds = args['ids'] is List<Object?>
                    ? (args['ids']! as List<Object?>).cast<String>()
                    : lastQueryIds;
                final list = [for (final id in reqIds) ?emails[id]];
                final notFound = [
                  for (final id in reqIds)
                    if (!emails.containsKey(id)) id,
                ];
                responses.add([
                  'Email/get',
                  {
                    'accountId': 'u123',
                    'state': 'em-s1',
                    'list': list,
                    'notFound': notFound,
                  },
                  callId,
                ]);
              case 'Email/changes':
                final since = args['sinceState'] as String?;
                if (since == 'expired-state') {
                  responses.add([
                    'error',
                    {'type': 'cannotCalculateChanges'},
                    callId,
                  ]);
                } else {
                  responses.add([
                    'Email/changes',
                    {
                      'accountId': 'u123',
                      'oldState': since,
                      'newState': 'em-s2',
                      'hasMoreChanges': false,
                      'created': ['em-1'],
                      'updated': const <String>[],
                      'destroyed': ['em-deleted'],
                    },
                    callId,
                  ]);
                }
              case 'Email/set':
                final updateMap = args['update'] as Map<String, Object?>? ?? {};
                for (final e in updateMap.entries) {
                  final target = emails[e.key];
                  final patch = e.value! as Map<String, Object?>;
                  if (target != null) {
                    if (patch.containsKey(r'keywords/$seen')) {
                      final kw = target['keywords']! as Map<String, Object?>;
                      if (patch[r'keywords/$seen'] == true) {
                        kw[r'$seen'] = true;
                      } else {
                        kw.remove(r'$seen');
                      }
                    }
                    if (patch.containsKey('mailboxIds')) {
                      target['mailboxIds'] = patch['mailboxIds'];
                    }
                  }
                }
                responses.add([
                  'Email/set',
                  {
                    'accountId': 'u123',
                    'updated': {for (final k in updateMap.keys) k: null},
                  },
                  callId,
                ]);
              case 'Identity/get':
                responses.add([
                  'Identity/get',
                  {
                    'accountId': 'u123',
                    'list': [
                      {'id': 'id-1', 'email': 'bob@example.test'},
                    ],
                  },
                  callId,
                ]);
              case 'Email/import':
                responses.add([
                  'Email/import',
                  {
                    'accountId': 'u123',
                    'created': {
                      'draft1': {'id': 'em-draft-1'},
                    },
                  },
                  callId,
                ]);
              case 'EmailSubmission/set':
                submittedCount++;
                responses.add([
                  'EmailSubmission/set',
                  {
                    'accountId': 'u123',
                    'created': {
                      'sub1': {'id': 'es-1'},
                    },
                  },
                  callId,
                ]);
            }
          }
          request.response.statusCode = 200;
          request.response.write(jsonEncode({'methodResponses': responses}));
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final acct = MailAccountId(
        'jmap-1',
        profile: MailProfileId('jmap', hostId: '127.0.0.1'),
      );
      final provider = createMailJmapProvider(
        configuration: MailJmapConfiguration(
          account: acct,
          sessionEndpoint: Uri.parse('$baseUrl/.well-known/jmap'),
          username: 'bob@example.test',
          credential: MailCredentialReference(account: acct, key: 'tok'),
        ),
        credentialStore: _Vault('jmap-token-1'),
      );
      final session = MailAccountSession(acct);
      final inboxId = MailMailboxId('mb-inbox', account: acct);

      final clients = List.generate(
        30,
        (_) => HttpClient(context: localTlsTrustContext()),
      ).iterator;

      await HttpOverrides.runZoned(
        () async {
          final capsRes = await provider.capabilities(session.begin());
          expect(
            capsRes,
            isA<MailSuccess<MailCapabilities>>(),
            reason: '$capsRes',
          );
          final caps = (capsRes as MailSuccess<MailCapabilities>).value;
          expect(caps.supports(MailCapability.send), isTrue);
          expect(caps.supports(MailCapability.move), isTrue);

          final boxes =
              (await provider.listMailboxes(session.begin())
                      as MailSuccess<List<MailMailbox>>)
                  .value;
          expect(
            boxes.any((b) => b.isInbox && b.id.value == 'mb-inbox'),
            isTrue,
          );

          final headers =
              (await provider.fetchHeaders(
                        inboxId,
                        limit: 20,
                        lease: session.begin(),
                      )
                      as MailSuccess<MailHeaderPage>)
                  .value;
          expect(headers.messages.single.envelope.subject, 'Welcome JMAP');
          expect(headers.messages.single.flags?.isRead, isFalse);

          // Initial sync + delta sync + expired-state reset.
          final sync1 =
              (await provider.pullChanges(
                        inboxId,
                        limit: 20,
                        lease: session.begin(),
                      )
                      as MailSuccess<MailSyncPage>)
                  .value;
          expect(sync1.resetRequired, isTrue);
          expect(sync1.next.value, 'em-s1');

          final sync2 =
              (await provider.pullChanges(
                        inboxId,
                        cursor: sync1.next,
                        limit: 20,
                        lease: session.begin(),
                      )
                      as MailSuccess<MailSyncPage>)
                  .value;
          expect(sync2.resetRequired, isFalse);
          expect(sync2.next.value, 'em-s2');
          expect(sync2.tombstones, hasLength(1));

          final syncReset =
              (await provider.pullChanges(
                        inboxId,
                        cursor: MailCursor(
                          mailbox: inboxId,
                          value: 'expired-state',
                        ),
                        limit: 20,
                        lease: session.begin(),
                      )
                      as MailSuccess<MailSyncPage>)
                  .value;
          expect(syncReset.resetRequired, isTrue);

          // Fetch raw message via blob download.
          final fetched =
              (await provider.fetchMessage(
                        headers.messages.single.remote,
                        budget: const MailReadBudget(),
                        lease: session.begin(),
                      )
                      as MailSuccess<MailMessage>)
                  .value;
          expect(fetched.body.plainText?.trim(), 'Hello over JMAP!');

          // Search.
          final search =
              (await provider.search(
                        MailProviderSearchRequest(
                          mailbox: inboxId,
                          query: 'Welcome',
                          field: MailProviderSearchField.subject,
                        ),
                        lease: session.begin(),
                      )
                      as MailSuccess<MailProviderSearchResult>)
                  .value;
          expect(search.messages.single.envelope.subject, 'Welcome JMAP');

          // Mutations: read + archive.
          expect(
            await provider.apply(
              MailSetRead(
                id: 'op-1',
                message: headers.messages.single.remote,
                read: true,
              ),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            (emails['em-1']!['keywords']! as Map<String, Object?>)[r'$seen'],
            isTrue,
          );
          expect(
            await provider.apply(
              MailArchive(id: 'op-2', message: headers.messages.single.remote),
              session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(
            (emails['em-1']!['mailboxIds']!
                as Map<String, Object?>)['mb-archive'],
            isTrue,
          );

          // Folder CRUD + Inbox protection.
          final delInbox = await provider.deleteMailFolder(
            mailbox: inboxId,
            lease: session.begin(),
          );
          expect(
            (delInbox as MailFailure).problem.code,
            MailProblemCode.permissionDenied,
          );

          final createdBox =
              (await provider.createMailFolder(
                        displayName: 'Receipts',
                        lease: session.begin(),
                      )
                      as MailSuccess<MailMailbox>)
                  .value;
          expect(createdBox.id.value, 'mb-custom');

          expect(
            await provider.renameMailFolder(
              mailbox: createdBox.id,
              displayName: 'Tax Receipts',
              lease: session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(mailboxes['mb-custom']?['name'], 'Tax Receipts');

          expect(
            await provider.deleteMailFolder(
              mailbox: createdBox.id,
              lease: session.begin(),
            ),
            isA<MailSuccess<MailUnit>>(),
          );
          expect(mailboxes.containsKey('mb-custom'), isFalse);

          // Submission via blob upload + Email/import + EmailSubmission/set.
          final wire = utf8.encode(
            'From: bob@example.test\r\n'
            'To: alice@example.test\r\n'
            'Subject: Reply\r\n'
            '\r\n'
            'Thanks!\r\n',
          );
          final submission = await provider.submit(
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
            attemptId: 'att-1',
            lease: session.begin(),
          );
          expect(submission.outcome, MailSubmissionOutcome.accepted);
          expect(uploadedBytes, wire.length);
          expect(submittedCount, 1);
        },
        createHttpClient: (_) {
          expect(clients.moveNext(), isTrue);
          return clients.current;
        },
      );
    },
  );
}
