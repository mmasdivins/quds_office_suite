import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crispoffice_cli/crispoffice_cli.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:test/test.dart';

final class _MemoryStore implements SecretStore {
  final _data = <String, String>{};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> update(Map<String, String?> values) async {
    for (final entry in values.entries) {
      if (entry.value == null) {
        _data.remove(entry.key);
      } else {
        _data[entry.key] = entry.value!;
      }
    }
  }

  void close() {}
}

final class _FakeMailProvider
    implements
        MailProvider,
        MailProviderSearch,
        MailOofProvider,
        MailFolderManagementProvider,
        MailFolderPushProvider {
  _FakeMailProvider(this.account);

  @override
  final MailAccountId account;

  final folders = <MailMailbox>[];
  String? renamedTo;
  String? deletedFolderId;

  @override
  Set<MailProviderSearchField> get searchFields => const {
    MailProviderSearchField.subject,
    MailProviderSearchField.body,
  };

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(
    MailCapabilities(const [
      MailCapability.mail,
      MailCapability.folders,
      MailCapability.search,
    ]),
  );

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(
      id: MailMailboxId('inbox-1', account: account),
      displayName: 'Inbox',
      isInbox: true,
      totalCount: 1,
    ),
    ...folders,
  ]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    final id = MailOpaqueIdentity(
      account: account,
      provider: MailProviderKind.jmap,
      value: 'msg-1',
    );
    return MailSuccess(
      MailHeaderPage(
        messages: [
          MailHeaderRecord(
            id: MailMessageId('local-1'),
            remote: id,
            envelope: MailEnvelope(
              subject: 'Signed Welcome',
              from: const [MailAddress('alice@example.test')],
              to: const [MailAddress('bob@example.test')],
              sentAt: DateTime.utc(2026, 12, 20, 10, 0),
            ),
            flags: const MailMessageFlags(isRead: false),
          ),
        ],
      ),
    );
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailMessage(
      raw: MailBytes(Uint8List.fromList(utf8.encode('raw'))),
      envelope: MailEnvelope(
        subject: 'Signed Welcome',
        from: const [MailAddress('alice@example.test')],
        to: const [MailAddress('bob@example.test')],
        sentAt: DateTime.utc(2026, 12, 20, 10, 0),
      ),
      body: const MailBody(plainText: 'Hello CLI mail!'),
      cryptoStatus: const MailCryptoStatus(
        kind: MailCryptoKind.smimeSigned,
        verified: false,
        protocol: 'application/pkcs7-signature',
        micalg: 'sha-256',
      ),
      remoteIdentity: identity,
    ),
  );

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async {
    final page =
        (await fetchHeaders(request.mailbox, limit: 10, lease: lease)
                as MailSuccess<MailHeaderPage>)
            .value;
    return MailSuccess(
      MailProviderSearchResult(
        mailbox: request.mailbox,
        messages: page.messages,
        hasMore: false,
        totalCount: page.messages.length,
        countPrecision: MailSearchCountPrecision.exact,
      ),
    );
  }

  @override
  Future<MailResult<MailOofSettings>> getOutOfOffice({
    bool html = false,
    required MailOperationLease lease,
  }) async => MailSuccess((
    state: MailOofState.enabled,
    startTime: null,
    endTime: null,
    internal: (enabled: true, body: 'Out today', html: false),
    externalKnown: null,
    externalUnknown: null,
  ));

  @override
  Future<MailResult<MailUnit>> setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  }) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    final box = MailMailbox(
      id: MailMailboxId('fld-new', account: account),
      displayName: displayName,
    );
    folders.add(box);
    return MailSuccess(box);
  }

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    renamedTo = displayName;
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async {
    deletedFolderId = mailbox.value;
    folders.removeWhere((f) => f.id == mailbox);
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async => MailSuccess((
    hasChanges: true,
    changedFolderIds: [mailbox.value],
    recommendedHeartbeatSeconds: heartbeatSeconds,
  ));
}

final class _FakeContactProvider implements EwsContactProvider {
  _FakeContactProvider(this.account);
  @override
  final MailAccountId account;

  final items = <EwsContact>[
    EwsContact(
      id: 'c-1',
      revision: '"e1"',
      fields: const {
        EwsContactField.displayName: 'Ada Lovelace',
        EwsContactField.email1: 'ada@example.test',
      },
    ),
  ];

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => MailSuccess(List.unmodifiable(items));

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => MailSuccess(
    items
        .where((c) => c.label.toLowerCase().contains(query.toLowerCase()))
        .toList(),
  );

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async {
    final created = EwsContact(id: 'c-2', revision: '"e2"', fields: fields);
    items.add(created);
    return MailSuccess(created);
  }

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => MailSuccess(observed);

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async {
    items.removeWhere((c) => c.id == observed.id);
    return const MailSuccess(MailUnit.value);
  }
}

void main() {
  test(
    'CLI accounts discover, mail, and contacts commands work end-to-end with JSON output',
    () async {
      final store = _MemoryStore();
      final catalog = AccountCatalog(store);
      final jmapAcct = Account.jmap(
        url: 'https://jmap.example.test/.well-known/jmap',
        login: 'bob@example.test',
        secret: 'tok-1',
        label: 'Work JMAP',
      );
      final carddavAcct = Account.carddav(
        url: 'https://dav.example.test/',
        login: 'bob@example.test',
        password: 'pw',
        label: 'Personal CardDAV',
      );
      await catalog.save(jmapAcct);
      await catalog.save(carddavAcct);

      final fakeMail = _FakeMailProvider(
        MailAccountId(
          jmapAcct.id,
          profile: MailProfileId('jmap', hostId: 'jmap.example.test'),
        ),
      );
      final fakeContacts = _FakeContactProvider(
        MailAccountId(
          carddavAcct.id,
          profile: MailProfileId('carddav', hostId: 'dav.example.test'),
        ),
      );

      Future<({int code, String out, String err})> run(
        List<String> args,
      ) async {
        final out = StringBuffer();
        final err = StringBuffer();
        final code = await runCrispOffice(
          args,
          output: out,
          errors: err,
          openStore: () => store,
          connectMail: (acct, {refreshToken, saveRefreshToken}) {
            final session = MailAccountSession(fakeMail.account);
            return (
              provider: fakeMail,
              session: session,
              close: session.dispose,
            );
          },
          connectContacts: (acct, {refreshToken, saveRefreshToken}) {
            final session = MailAccountSession(fakeContacts.account);
            return (
              provider: fakeContacts,
              session: session,
              close: session.dispose,
            );
          },
          discover:
              ({
                required String emailAddress,
                Duration timeout = const Duration(seconds: 10),
                bool queryAutoconfig = true,
                bool queryAutodiscover = true,
                bool includeOutlookAutodiscover = true,
                bool querySrv = false,
              }) async => MailSuccess(
                MailDiscoveryResult(
                  emailAddress: emailAddress,
                  domain: 'example.test',
                  displayName: 'Example Mail',
                  endpoints: const [
                    MailDiscoveredEndpoint(
                      protocol: MailDiscoveredProtocol.imap,
                      host: 'imap.example.test',
                      port: 993,
                      tlsMode: MailDiscoveredTlsMode.implicitTls,
                      source: MailDiscoverySource.autoconfigXml,
                    ),
                  ],
                  sourcesConsulted: const {MailDiscoverySource.autoconfigXml},
                ),
              ),
        );
        return (code: code, out: out.toString(), err: err.toString());
      }

      // 1. accounts discover --json
      final disc = await run([
        '--json',
        'accounts',
        'discover',
        'bob@example.test',
      ]);
      expect(disc.code, 0, reason: disc.err);
      final discJson = jsonDecode(disc.out) as Map<String, Object?>;
      expect(discJson['displayName'], 'Example Mail');
      expect((discJson['endpoints']! as List).length, 1);

      // 2. mail folders / list / read (with cryptoStatus) / search / oof / folder CRUD / watch
      final folders = await run(['--json', 'mail', 'folders']);
      expect(folders.code, 0, reason: folders.err);
      expect((jsonDecode(folders.out) as List).single['name'], 'Inbox');

      final list = await run(['--json', 'mail', 'list', '--folder', 'Inbox']);
      expect(list.code, 0, reason: list.err);
      expect(
        (jsonDecode(list.out) as List).single['subject'],
        'Signed Welcome',
      );

      final read = await run(['--json', 'mail', 'read', 'msg-1']);
      expect(read.code, 0, reason: read.err);
      final readJson = jsonDecode(read.out) as Map<String, Object?>;
      expect(readJson['plainText'], 'Hello CLI mail!');
      expect((readJson['crypto']! as Map)['kind'], 'smimeSigned');
      expect((readJson['crypto']! as Map)['verified'], isFalse);

      final search = await run(['--json', 'mail', 'search', 'Welcome']);
      expect(search.code, 0, reason: search.err);
      expect((jsonDecode(search.out) as List).length, 1);

      final oof = await run(['--json', 'mail', 'oof']);
      expect(oof.code, 0, reason: oof.err);
      expect((jsonDecode(oof.out) as Map)['state'], 'enabled');

      final createFld = await run([
        '--json',
        'mail',
        'folder-create',
        'Projects',
      ]);
      expect(createFld.code, 0, reason: createFld.err);
      final renameFld = await run([
        '--json',
        'mail',
        'folder-rename',
        'Projects',
        'Projects2027',
      ]);
      expect(renameFld.code, 0, reason: renameFld.err);
      expect(fakeMail.renamedTo, 'Projects2027');
      final delFld = await run(['--json', 'mail', 'folder-delete', 'fld-new']);
      expect(delFld.code, 0, reason: delFld.err);
      expect(fakeMail.deletedFolderId, 'fld-new');

      final watch = await run(['--json', 'mail', 'watch', '--timeout', '5']);
      expect(watch.code, 0, reason: watch.err);
      expect((jsonDecode(watch.out) as Map)['hasChanges'], isTrue);

      // 3. contacts list / search / add / delete
      final cList = await run(['--json', 'contacts', 'list']);
      expect(cList.code, 0, reason: cList.err);
      expect((jsonDecode(cList.out) as List).single['label'], 'Ada Lovelace');

      final cSearch = await run(['--json', 'contacts', 'search', 'Ada']);
      expect(cSearch.code, 0, reason: cSearch.err);
      expect((jsonDecode(cSearch.out) as List).length, 1);

      final cAdd = await run([
        '--json',
        'contacts',
        'add',
        '--name',
        'Grace Hopper',
        '--email',
        'grace@example.test',
      ]);
      expect(cAdd.code, 0, reason: cAdd.err);
      expect((jsonDecode(cAdd.out) as Map)['id'], 'c-2');

      final cDel = await run(['--json', 'contacts', 'delete', 'c-2']);
      expect(cDel.code, 0, reason: cDel.err);
      expect(fakeContacts.items, hasLength(1));
    },
  );

  test(
    'Live read-only CLI smoke test: discover + IMAP mail + CardDAV contacts (opt-in)',
    () async {
      final login = Platform.environment['MBOX_LOGIN'] ?? '';
      final pw = Platform.environment['MBOX_PW'] ?? '';
      final store = _MemoryStore();
      final catalog = AccountCatalog(store);
      await catalog.save(
        Account.imap(
          host: 'imap.mailbox.org',
          login: login,
          password: pw,
          label: 'Live IMAP',
        ),
      );
      await catalog.save(
        Account.carddav(
          url: 'https://dav.mailbox.org/',
          login: login,
          password: pw,
          label: 'Live CardDAV',
        ),
      );

      final discOut = StringBuffer();
      expect(
        await runCrispOffice(
          ['--json', 'accounts', 'discover', login],
          output: discOut,
          openStore: () => store,
        ),
        0,
      );
      expect(
        ((jsonDecode(discOut.toString()) as Map)['endpoints']! as List),
        isNotEmpty,
      );

      final mailOut = StringBuffer();
      expect(
        await runCrispOffice(
          ['--json', 'mail', 'folders'],
          output: mailOut,
          openStore: () => store,
        ),
        0,
      );
      expect(
        (jsonDecode(mailOut.toString()) as List).any(
          (f) => ((f as Map)['name'] as String).toUpperCase() == 'INBOX',
        ),
        isTrue,
      );

      final watchOut = StringBuffer();
      expect(
        await runCrispOffice(
          ['--json', 'mail', 'watch', '--timeout', '2'],
          output: watchOut,
          openStore: () => store,
        ),
        0,
      );
      expect(jsonDecode(watchOut.toString()), isA<Map<String, Object?>>());
    },
    skip:
        Platform.environment['CRISPOFFICE_LIVE_TESTS'] != '1' ||
            (Platform.environment['MBOX_LOGIN'] ?? '').isEmpty ||
            (Platform.environment['MBOX_PW'] ?? '').isEmpty
        ? 'Set CRISPOFFICE_LIVE_TESTS=1, MBOX_LOGIN, MBOX_PW to run live CLI test'
        : false,
  );
}
