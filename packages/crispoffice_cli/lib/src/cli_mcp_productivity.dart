part of 'cli.dart';

/// Builds read-only MCP productivity tools (accounts, mail, calendar,
/// contacts, tasks, notes) backed by the shared CrispOffice account catalog
/// and local S/MIME + OpenPGP keyring.
List<DocMcpTool> buildProductivityMcpTools({
  CredentialStores Function() stores = CredentialStores.forCurrentUser,
  SecretStore Function()? openStore,
  AskPassword? askPassword,
  CalendarClient Function(Account) connect = openCalendarClient,
  CliMailConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectMail =
      openMailClient,
  CliContactConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectContacts =
      openContactClient,
  CliRulesConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
        String? sieveHostOverride,
        int? sievePortOverride,
        MailTlsMode? sieveTlsOverride,
      })?
      connectRules,
  CliTasksClient Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectTasks =
      openTasksClient,
  CliNotesConnection Function(Account) connectNotes = openNotesClient,
  Future<MailResult<MailDiscoveryResult>> Function({
        required String emailAddress,
        Duration timeout,
        bool queryAutoconfig,
        bool queryAutodiscover,
        bool includeOutlookAutodiscover,
        bool querySrv,
      })
      discover =
      discoverMailServer,
  DateTime Function() now = DateTime.now,
}) {
  final ctx = _Context(
    StringBuffer(),
    StringBuffer(),
    stores,
    openStore,
    askPassword,
    connect,
    connectMail,
    connectContacts,
    openMailSubmissionClient,
    connectRules,
    connectTasks,
    connectNotes,
    discover,
    signInToCloud,
    now,
    _readStdin,
  );
  return _buildProductivityMcpTools(ctx);
}

List<DocMcpTool> _buildProductivityMcpTools(_Context context) {
  Future<DocOutcome> guarded(Future<Map<String, Object?>> Function() fn) async {
    try {
      return DocOutcome(await fn());
    } on CliException catch (error) {
      throw DocException(DocErrorCode.internal, error.message);
    } on FormatException catch (error) {
      throw DocException(DocErrorCode.usage, error.message);
    }
  }

  String? optString(Map<String, Object?> args, String key) {
    final v = args[key];
    if (v == null) return null;
    if (v is! String) {
      throw DocException(DocErrorCode.usage, '"$key" must be a string.');
    }
    final trimmed = v.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String reqString(Map<String, Object?> args, String key) =>
      optString(args, key) ??
      (throw DocException(DocErrorCode.usage, '"$key" is required.'));

  int optInt(Map<String, Object?> args, String key, int fallback, int max) {
    final v = args[key];
    if (v == null) return fallback;
    if (v is! int) {
      throw DocException(DocErrorCode.usage, '"$key" must be an integer.');
    }
    return v.clamp(1, max);
  }

  bool optBool(Map<String, Object?> args, String key, bool fallback) {
    final v = args[key];
    if (v == null) return fallback;
    if (v is! bool) {
      throw DocException(DocErrorCode.usage, '"$key" must be a boolean.');
    }
    return v;
  }

  return [
    // 1. Accounts
    DocMcpTool(
      'accounts_list',
      'List saved CrispOffice productivity accounts and their available services (secrets are never exposed).',
      const {'type': 'object', 'properties': <String, Object?>{}},
      (args) => guarded(() async {
        final catalog = await context.catalog;
        final loaded = await catalog.load();
        final rows = <Map<String, Object?>>[];
        for (final account in loaded.accounts) {
          final services = await catalog.services(account);
          rows.add(_accountJson(account, services));
        }
        return {'accounts': rows};
      }),
    ),
    DocMcpTool(
      'accounts_discover',
      'Auto-detect mail server endpoints for an email address over HTTPS Autoconfig / Autodiscover v2 / SRV.',
      const {
        'type': 'object',
        'required': ['email'],
        'properties': {
          'email': {'type': 'string', 'description': 'Email address to probe.'},
          'srv': {'type': 'boolean', 'description': 'Also probe DNS SRV.'},
        },
      },
      (args) => guarded(() async {
        final email = reqString(args, 'email');
        final res = _mailValue(
          await context.discover(
            emailAddress: email,
            querySrv: optBool(args, 'srv', false),
          ),
        );
        return {
          'email': email,
          'domain': res.domain,
          'displayName': ?res.displayName,
          'endpoints': [
            for (final ep in res.endpoints)
              {
                'protocol': ep.protocol.name,
                'tlsMode': ep.tlsMode.name,
                'host': ep.host,
                'port': ep.port,
                'url': ?ep.url?.toString(),
                'source': ep.source.name,
              },
          ],
        };
      }),
    ),

    // 2. Mail (read-only)
    DocMcpTool(
      'mail_folders',
      'List mail folders/mailboxes for a saved account (Exchange EWS/ActiveSync, IMAP, POP3, JMAP, Graph, Gmail).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string', 'description': 'Account ID, label, or login.'},
          'mailbox': {'type': 'string', 'description': 'Optional delegated shared mailbox SMTP address (EWS).'},
        },
      },
      (args) => guarded(
        () => _withMail(
          context,
          optString(args, 'account'),
          (provider, session) async {
            final boxes = _mailValue(
              await provider.listMailboxes(session.begin()),
            );
            return {
              'folders': [
                for (final b in boxes)
                  {
                    'id': b.id.value,
                    'name': b.displayName,
                    'isInbox': b.isInbox,
                    'isLabel': b.isLabel,
                    'totalCount': ?b.totalCount,
                  },
              ],
            };
          },
          mailboxOverride: optString(args, 'mailbox'),
        ),
      ),
    ),
    DocMcpTool(
      'mail_list',
      'List bounded message headers in a mail folder (read-only, max 50).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
          'folder': {'type': 'string', 'description': 'Folder name or ID (default INBOX).'},
          'limit': {'type': 'integer', 'description': 'Max headers (1..50, default 20).'},
          'mailbox': {'type': 'string', 'description': 'Optional delegated shared mailbox SMTP address (EWS).'},
        },
      },
      (args) => guarded(
        () => _withMail(
          context,
          optString(args, 'account'),
          (provider, session) async {
            final folder = await _resolveMailFolder(
              provider,
              session,
              optString(args, 'folder') ?? 'INBOX',
            );
            final limit = optInt(args, 'limit', 20, 50);
            final page = _mailValue(
              await provider.fetchHeaders(
                folder.id,
                limit: limit,
                lease: session.begin(),
              ),
            );
            return {
              'folder': folder.displayName,
              'messages': [for (final m in page.messages) _headerJson(m)],
            };
          },
          mailboxOverride: optString(args, 'mailbox'),
        ),
      ),
    ),
    DocMcpTool(
      'mail_read',
      'Read a single message by ID, with optional S/MIME & OpenPGP signature verification and decryption.',
      const {
        'type': 'object',
        'required': ['messageId'],
        'properties': {
          'account': {'type': 'string'},
          'folder': {'type': 'string', 'description': 'Folder name or ID (default INBOX).'},
          'messageId': {'type': 'string', 'description': 'Message ID from mail_list or mail_search.'},
          'verify': {'type': 'boolean', 'description': 'Verify S/MIME or OpenPGP signature using local keyring.'},
          'decrypt': {'type': 'boolean', 'description': 'Decrypt S/MIME or OpenPGP payload using local keyring.'},
          'mailbox': {'type': 'string'},
        },
      },
      (args) => guarded(
        () => _withMail(
          context,
          optString(args, 'account'),
          (provider, session) async {
            final folder = await _resolveMailFolder(
              provider,
              session,
              optString(args, 'folder') ?? 'INBOX',
            );
            final wantedId = reqString(args, 'messageId');
            final page = _mailValue(
              await provider.fetchHeaders(
                folder.id,
                limit: 100,
                lease: session.begin(),
              ),
            );
            final match = page.messages.where((m) {
              if (m.id.value == wantedId) return true;
              return switch (m.remote) {
                MailOpaqueIdentity(:final value) => value == wantedId,
                MailImapIdentity(:final uid, :final uidValidity) =>
                  '$uidValidity:$uid' == wantedId || '$uid' == wantedId,
              };
            }).firstOrNull;
            if (match == null) {
              throw CliException(
                'No message matching "$wantedId" in ${folder.displayName}.',
              );
            }
            final msg = _mailValue(
              await provider.fetchMessage(
                match.remote,
                budget: const MailReadBudget(),
                lease: session.begin(),
              ),
            );
            var crypto = msg.cryptoStatus;
            String? decryptedText;
            final doVerify = optBool(args, 'verify', true);
            final doDecrypt = optBool(args, 'decrypt', true);
            if ((doVerify || doDecrypt) && msg.raw.bytes.isNotEmpty) {
              final stored = await _StoredCryptoKeyring.load(
                await context.store,
              );
              final res = verifyAndDecryptMailMime(
                msg.raw.bytes,
                stored.toCryptoKeyring(),
              );
              if (res.status.kind != MailCryptoKind.none) {
                crypto = res.status;
              }
              if (doDecrypt) {
                if (res.decryptedMime case final dec?) {
                  decryptedText = utf8.decode(dec, allowMalformed: true);
                }
              }
            }
            return {
              'id': wantedId,
              'subject': msg.envelope.subject,
              'from': [for (final a in msg.envelope.from) a.address],
              'to': [for (final a in msg.envelope.to) a.address],
              'sentAt': ?msg.envelope.sentAt?.toUtc().toIso8601String(),
              'crypto': {
                'kind': crypto.kind.name,
                'verified': crypto.verified,
                'protocol': ?crypto.protocol,
                'micalg': ?crypto.micalg,
                'signerIdentity': ?crypto.signerIdentity,
                'keyId': ?crypto.keyId,
                'algorithm': ?crypto.algorithm,
                'details': ?crypto.details,
              },
              'attachments': [
                for (final a in msg.attachments)
                  {
                    'name': a.displayName,
                    'mediaType': a.mediaType,
                    'size': a.observedSize,
                  },
              ],
              'plainText': ?(decryptedText ?? msg.body.plainText),
            };
          },
          mailboxOverride: optString(args, 'mailbox'),
        ),
      ),
    ),
    DocMcpTool(
      'mail_search',
      'Search messages on the mail server (read-only).',
      const {
        'type': 'object',
        'required': ['query'],
        'properties': {
          'account': {'type': 'string'},
          'folder': {'type': 'string', 'description': 'Folder name or ID (default INBOX).'},
          'query': {'type': 'string', 'description': 'Search query text.'},
          'field': {
            'type': 'string',
            'description': 'Search field: subject, from, to, body, all (default subject).',
          },
          'limit': {'type': 'integer', 'description': 'Max results (1..50, default 20).'},
        },
      },
      (args) => guarded(
        () => _withMail(
          context,
          optString(args, 'account'),
          (provider, session) async {
            if (provider is! MailProviderSearch) {
              throw const CliException(
                'This account does not support server search.',
              );
            }
            final query = reqString(args, 'query');
            final fieldName = optString(args, 'field') ?? 'subject';
            final field = MailProviderSearchField.values
                    .where((f) => f.name == fieldName)
                    .firstOrNull ??
                (throw DocException(
                  DocErrorCode.usage,
                  'Invalid search field "$fieldName".',
                ));
            final folder = await _resolveMailFolder(
              provider,
              session,
              optString(args, 'folder') ?? 'INBOX',
            );
            final result = _mailValue(
              await (provider as MailProviderSearch).search(
                MailProviderSearchRequest(
                  mailbox: folder.id,
                  query: query,
                  field: field,
                  maxResults: optInt(args, 'limit', 20, 50),
                ),
                lease: session.begin(),
              ),
            );
            return {
              'folder': folder.displayName,
              'query': query,
              'messages': [for (final m in result.messages) _headerJson(m)],
            };
          },
        ),
      ),
    ),
    DocMcpTool(
      'mail_rules_list',
      'List server-side inbox rules (Exchange EWS, Microsoft Graph, or IMAP ManageSieve).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
        },
      },
      (args) => guarded(() async {
        final catalog = await context.catalog;
        final account = await catalog.findForService(
          optString(args, 'account'),
          'mail',
        );
        final refresh =
            account.provider == 'graph' || account.provider == 'google'
                ? await catalog.refreshToken(account)
                : null;
        Future<void> saveRefresh(String token) =>
            catalog.setRefreshToken(account, token);

        late final MailServerRulesProvider rulesProvider;
        late final MailAccountSession session;
        late final void Function() close;
        if (context.connectRules != null) {
          final conn = context.connectRules!(
            account,
            refreshToken: refresh,
            saveRefreshToken: saveRefresh,
          );
          rulesProvider = conn.provider;
          session = conn.session;
          close = conn.close;
        } else if (account.provider == 'imap') {
          final conn = openServerRulesClient(
            account,
            refreshToken: refresh,
            saveRefreshToken: saveRefresh,
          );
          rulesProvider = conn.provider;
          session = conn.session;
          close = conn.close;
        } else {
          final conn = context.connectMail(
            account,
            refreshToken: refresh,
            saveRefreshToken: saveRefresh,
          );
          if (conn.provider is! MailServerRulesProvider) {
            conn.close();
            throw const CliException(
              'This account does not support server-side inbox rules.',
            );
          }
          rulesProvider = conn.provider as MailServerRulesProvider;
          session = conn.session;
          close = conn.close;
        }
        try {
          final rules = _mailValue(
            await rulesProvider.listInboxRules(lease: session.begin()),
          );
          return {
            'rules': [
              for (final r in rules)
                {
                  'id': ?r.id,
                  'displayName': r.displayName,
                  'enabled': r.enabled,
                  'sequence': r.sequence,
                  'senderContains': r.senderContains,
                  'subjectContains': r.subjectContains,
                  'moveToFolderId': ?r.moveToFolderId,
                  'markAsRead': r.markAsRead,
                  'stopProcessingRules': r.stopProcessingRules,
                },
            ],
          };
        } finally {
          close();
        }
      }),
    ),

    // 3. Calendar (read-only)
    DocMcpTool(
      'calendar_list',
      'List calendars for a saved account (Exchange, CalDAV, Microsoft Graph, Google, JMAP).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
        },
      },
      (args) => guarded(() async {
        final catalog = await context.catalog;
        final account = await catalog.findForService(
          optString(args, 'account'),
          'calendar',
        );
        final client = context.connect(account);
        try {
          final cals = await client.calendars();
          return {
            'calendars': [
              for (final c in cals)
                {'id': c.id, 'name': c.name, 'canWrite': c.canWrite},
            ],
          };
        } finally {
          client.close();
        }
      }),
    ),
    DocMcpTool(
      'calendar_events',
      'List calendar events in a bounded ISO-8601 date window (max 90 days, read-only).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
          'calendar': {'type': 'string', 'description': 'Calendar ID or name (defaults to first).'},
          'start': {'type': 'string', 'description': 'ISO-8601 UTC start (defaults to today).'},
          'end': {'type': 'string', 'description': 'ISO-8601 UTC end (defaults to +14 days).'},
        },
      },
      (args) => guarded(() async {
        final nowUtc = context.now().toUtc();
        final startRaw = optString(args, 'start');
        final endRaw = optString(args, 'end');
        final start = startRaw != null
            ? DateTime.parse(startRaw).toUtc()
            : DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day);
        final end = endRaw != null
            ? DateTime.parse(endRaw).toUtc()
            : start.add(const Duration(days: 14));
        if (!start.isBefore(end) ||
            end.difference(start) > const Duration(days: 90)) {
          throw const DocException(
            DocErrorCode.usage,
            'Date window must be positive and at most 90 days.',
          );
        }
        final catalog = await context.catalog;
        final account = await catalog.findForService(
          optString(args, 'account'),
          'calendar',
        );
        final client = context.connect(account);
        try {
          final cals = await client.calendars();
          if (cals.isEmpty) return {'events': const <Object?>[]};
          final wantedCal = optString(args, 'calendar')?.toLowerCase();
          final cal = wantedCal == null
              ? cals.first
              : cals
                        .where(
                          (c) =>
                              c.id.toLowerCase() == wantedCal ||
                              c.name.toLowerCase() == wantedCal,
                        )
                        .firstOrNull ??
                    (throw CliException('No calendar matches "$wantedCal".'));
          final entries = await client.events(cal, start, end);
          return {
            'calendar': cal.name,
            'events': [
              for (final e in entries)
                {
                  'id': e.id,
                  'title': e.event.title,
                  'start': e.event.start.toUtc().toIso8601String(),
                  'end': e.event.end.toUtc().toIso8601String(),
                  'allDay': e.event.allDay,
                  'tags': e.event.tags,
                  'location': ?e.event.location,
                  'description': ?e.event.description,
                },
            ],
          };
        } finally {
          client.close();
        }
      }),
    ),

    // 4. Contacts (read-only)
    DocMcpTool(
      'contacts_list',
      'List contacts from Exchange, CardDAV, Microsoft Graph, Google People, or JMAP Contacts.',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
          'limit': {'type': 'integer', 'description': 'Max contacts (1..200, default 50).'},
        },
      },
      (args) => guarded(() async {
        final limit = optInt(args, 'limit', 50, 200);
        final catalog = await context.catalog;
        final account = await catalog.findForService(
          optString(args, 'account'),
          'contacts',
        );
        final refresh = await catalog.refreshToken(account);
        final conn =
            identical(context.connectContacts, openContactClient)
                ? openContactClient(
                    account,
                    refreshToken: refresh,
                    saveRefreshToken: (tok) =>
                        catalog.setRefreshToken(account, tok),
                    maxContacts: limit,
                  )
                : context.connectContacts(
                    account,
                    refreshToken: refresh,
                    saveRefreshToken: (tok) =>
                        catalog.setRefreshToken(account, tok),
                  );
        try {
          final contacts = _mailValue(
            await conn.provider.contacts(conn.session.begin()),
          );
          return {
            'contacts': [for (final c in contacts.take(limit)) _contactJson(c)],
          };
        } finally {
          conn.close();
        }
      }),
    ),
    DocMcpTool(
      'contacts_search',
      'Search contacts by name or email substring.',
      const {
        'type': 'object',
        'required': ['query'],
        'properties': {
          'account': {'type': 'string'},
          'query': {'type': 'string'},
          'limit': {'type': 'integer', 'description': 'Max contacts (1..100, default 30).'},
        },
      },
      (args) => guarded(
        () => _withContacts(
          context,
          optString(args, 'account'),
          (provider, session) async {
            final q = reqString(args, 'query').toLowerCase();
            final contacts = _mailValue(
              await provider.contacts(session.begin()),
            );
            final limit = optInt(args, 'limit', 30, 100);
            final matches = contacts
                .where(
                  (c) =>
                      c.label.toLowerCase().contains(q) ||
                      c.emails.any((e) => e.toLowerCase().contains(q)),
                )
                .take(limit);
            return {
              'query': q,
              'contacts': [for (final c in matches) _contactJson(c)],
            };
          },
        ),
      ),
    ),

    // 5. Tasks (read-only)
    DocMcpTool(
      'tasks_lists',
      'List task lists across CalDAV, Exchange, Microsoft To Do, or Google Tasks.',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
        },
      },
      (args) => guarded(
        () => _withTasks(context, optString(args, 'account'), (client) async {
          final lists = await client.lists();
          return {
            'lists': [
              for (final l in lists)
                {'id': l.id.value, 'name': l.name, 'readOnly': l.readOnly},
            ],
          };
        }),
      ),
    ),
    DocMcpTool(
      'tasks_list',
      'List tasks inside a task list (read-only).',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
          'list': {'type': 'string', 'description': 'Task list name or ID (defaults to first).'},
        },
      },
      (args) => guarded(
        () => _withTasks(context, optString(args, 'account'), (client) async {
          final list = await _resolveTaskList(client, optString(args, 'list'));
          final items = await client.listTasks(list.id);
          return {
            'list': list.name,
            'tasks': [for (final t in items) _taskJson(t)],
          };
        }),
      ),
    ),

    // 6. Notes (read-only)
    DocMcpTool(
      'notes_notebooks',
      'List Exchange / ActiveSync notebooks.',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
        },
      },
      (args) => guarded(
        () => _withNotes(context, optString(args, 'account'), (
          provider,
          session,
        ) async {
          final books = _notesValue(await provider.notebooks(session.begin()));
          return {
            'notebooks': [
              for (final b in books) {'id': b.id.value, 'name': b.name},
            ],
          };
        }),
      ),
    ),
    DocMcpTool(
      'notes_list',
      'List notes inside an Exchange / ActiveSync notebook.',
      const {
        'type': 'object',
        'properties': {
          'account': {'type': 'string'},
          'notebook': {'type': 'string', 'description': 'Notebook name or ID (defaults to first).'},
        },
      },
      (args) => guarded(
        () => _withNotes(context, optString(args, 'account'), (
          provider,
          session,
        ) async {
          final book = await _resolveNotebook(
            provider,
            session,
            optString(args, 'notebook'),
          );
          final notes = _notesValue(
            await provider.readNotes(book.id, session.begin()),
          );
          return {
            'notebook': book.name,
            'notes': [for (final n in notes) _noteJson(n)],
          };
        }),
      ),
    ),
    DocMcpTool(
      'notes_read',
      'Read a single Exchange / ActiveSync note by ID.',
      const {
        'type': 'object',
        'required': ['noteId'],
        'properties': {
          'account': {'type': 'string'},
          'notebook': {'type': 'string'},
          'noteId': {'type': 'string'},
        },
      },
      (args) => guarded(
        () => _withNotes(context, optString(args, 'account'), (
          provider,
          session,
        ) async {
          final book = await _resolveNotebook(
            provider,
            session,
            optString(args, 'notebook'),
          );
          final wanted = reqString(args, 'noteId');
          final notes = _notesValue(
            await provider.readNotes(book.id, session.begin()),
          );
          final found = notes.where((n) => n.id == wanted).firstOrNull;
          if (found == null) {
            throw CliException('No note matching "$wanted" in ${book.name}.');
          }
          return _noteJson(found);
        }),
      ),
    ),
  ];
}
