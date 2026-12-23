part of 'cli.dart';

T _mailValue<T>(MailResult<T> result, {bool write = false}) {
  switch (result) {
    case MailSuccess(:final value):
      return value;
    case MailFailure(:final problem):
      final message = switch (problem.code) {
        MailProblemCode.authenticationRequired =>
          'The server rejected the sign-in.',
        MailProblemCode.permissionDenied => 'The server denied access.',
        MailProblemCode.unavailable => 'The server could not be reached.',
        MailProblemCode.conflict => 'The item changed or conflicted.',
        MailProblemCode.invalidInput => 'The request is invalid.',
        MailProblemCode.unsupported =>
          'This account does not support that operation.',
        MailProblemCode.cancelled => 'The operation was cancelled.',
        MailProblemCode.quotaExceeded => 'The request exceeded a server limit.',
        final code => 'The mail operation failed (${code.name}).',
      };
      throw CliException(
        write && problem.mutationMayHaveOccurred != false
            ? '$message The change may still have been applied.'
            : message,
      );
  }
}

Future<T> _withMail<T>(
  _Context context,
  String? accountQuery,
  Future<T> Function(MailProvider provider, MailAccountSession session) action, {
  String? mailboxOverride,
}) async {
  final catalog = await context.catalog;
  var account = await catalog.findForService(accountQuery, 'mail');
  if (mailboxOverride != null && mailboxOverride.trim().isNotEmpty) {
    account = Account({
      ...account.record,
      'mailbox': mailboxOverride.trim(),
    });
  }
  final refresh = await catalog.refreshToken(account);
  final conn = context.connectMail(
    account,
    refreshToken: refresh,
    saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
  );
  try {
    return await action(conn.provider, conn.session);
  } finally {
    conn.close();
  }
}

Future<MailMailbox> _resolveMailFolder(
  MailProvider provider,
  MailAccountSession session,
  String query,
) async {
  final boxes = _mailValue(await provider.listMailboxes(session.begin()));
  final wanted = query.trim().toLowerCase();
  if (wanted == 'inbox') {
    final inbox = boxes
        .where((b) => b.isInbox || b.displayName.toLowerCase() == 'inbox')
        .firstOrNull;
    if (inbox != null) return inbox;
  }
  final exact = boxes
      .where(
        (b) =>
            b.id.value == query ||
            b.id.value.toLowerCase() == wanted ||
            b.displayName.toLowerCase() == wanted,
      )
      .firstOrNull;
  if (exact != null) return exact;
  throw CliException('No mail folder matches "$query".');
}

Map<String, Object?> _headerJson(MailHeaderRecord record) => {
  'id': record.id.value,
  'remoteId': switch (record.remote) {
    MailOpaqueIdentity(:final value) => value,
    MailImapIdentity(:final uid, :final uidValidity) => '$uidValidity:$uid',
  },
  'subject': record.envelope.subject,
  'from': [
    for (final a in record.envelope.from)
      {'address': a.address, 'displayName': ?a.displayName},
  ],
  'to': [
    for (final a in record.envelope.to)
      {'address': a.address, 'displayName': ?a.displayName},
  ],
  'sentAt': ?record.envelope.sentAt?.toUtc().toIso8601String(),
  if (record.flags case final f?)
    'flags': {
      'read': f.isRead,
      'flagged': f.isFlagged,
      'answered': f.isAnswered,
      'draft': f.isDraft,
    },
};

final class _MailFolders extends _Command {
  _MailFolders(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('mailbox', help: 'Delegated/shared mailbox SMTP address.')
      ..addFlag(
        'public-folders',
        negatable: false,
        help: 'List Exchange Public Folders instead of personal mailbox folders.',
      );
  }
  @override
  final name = 'folders';
  @override
  final description = 'List mail folders (or Exchange Public Folders) for an account.';

  @override
  Future<void> run() => _withMail(
    context,
    option('account'),
    mailboxOverride: option('mailbox'),
    (provider, session) async {
      final List<MailMailbox> boxes;
      if (argResults!.flag('public-folders')) {
        if (provider is! EwsPublicFolderProvider) {
          throw const CliException(
            'This account does not support Exchange Public Folders.',
          );
        }
        boxes = _mailValue(
          await (provider as EwsPublicFolderProvider).listPublicFolders(
            lease: session.begin(),
          ),
        );
      } else {
        boxes = _mailValue(await provider.listMailboxes(session.begin()));
      }
      if (asJson) {
        return context.json([
          for (final b in boxes)
            {
              'id': b.id.value,
              'name': b.displayName,
              'isInbox': b.isInbox,
              'totalCount': ?b.totalCount,
            },
        ]);
      }
      for (final b in boxes) {
        final count = b.totalCount == null ? '' : ' (${b.totalCount})';
        context.out.writeln('${b.displayName}$count  [${b.id.value}]');
      }
    },
  );
}

final class _MailList extends _Command {
  _MailList(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addOption('limit', defaultsTo: '20', help: 'Maximum messages to list.');
  }
  @override
  final name = 'list';
  @override
  final description = 'List message headers in a mail folder.';

  @override
  Future<void> run() => _withMail(context, option('account'), (
    provider,
    session,
  ) async {
    final limit = int.tryParse(option('limit') ?? '20');
    if (limit == null || limit < 1 || limit > 100) {
      usageException('--limit must be between 1 and 100.');
    }
    final folder = await _resolveMailFolder(
      provider,
      session,
      option('folder')!,
    );
    final page = _mailValue(
      await provider.fetchHeaders(
        folder.id,
        limit: limit,
        lease: session.begin(),
      ),
    );
    if (asJson) {
      return context.json([for (final m in page.messages) _headerJson(m)]);
    }
    if (page.messages.isEmpty) {
      context.out.writeln('No messages in ${folder.displayName}.');
      return;
    }
    for (final m in page.messages) {
      final read = m.flags?.isRead == false ? '*' : ' ';
      final from = m.envelope.from.firstOrNull?.address ?? '';
      final date =
          m.envelope.sentAt?.toUtc().toIso8601String().substring(0, 16) ?? '';
      final rid = switch (m.remote) {
        MailOpaqueIdentity(:final value) => value,
        MailImapIdentity(:final uid, :final uidValidity) => '$uidValidity:$uid',
      };
      context.out.writeln('$read $date  $from  ${m.envelope.subject}  [$rid]');
    }
  });
}

final class _MailRead extends _Command {
  _MailRead(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addFlag(
        'verify',
        negatable: false,
        help: 'Verify S/MIME or OpenPGP signature using the local keyring.',
      )
      ..addFlag(
        'decrypt',
        negatable: false,
        help: 'Decrypt S/MIME or OpenPGP message using the local keyring.',
      );
  }
  @override
  final name = 'read';
  @override
  final description = 'Read a message body, attachments, and crypto status.';

  @override
  Future<void> run() => _withMail(context, option('account'), (
    provider,
    session,
  ) async {
    final wantedId = onlyArgument;
    final folder = await _resolveMailFolder(
      provider,
      session,
      option('folder')!,
    );
    final page = _mailValue(
      await provider.fetchHeaders(folder.id, limit: 50, lease: session.begin()),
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
    if ((argResults!.flag('verify') || argResults!.flag('decrypt')) &&
        msg.raw.bytes.isNotEmpty) {
      final stored = await _StoredCryptoKeyring.load(await context.store);
      final res = verifyAndDecryptMailMime(
        msg.raw.bytes,
        stored.toCryptoKeyring(),
      );
      if (res.status.kind != MailCryptoKind.none) {
        crypto = res.status;
      }
      if (res.decryptedMime case final dec?) {
        decryptedText = utf8.decode(dec, allowMalformed: true);
      }
    }
    if (asJson) {
      return context.json({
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
      });
    }
    context.out.writeln('Subject: ${msg.envelope.subject}');
    context.out.writeln(
      'From: ${msg.envelope.from.map((a) => a.address).join(', ')}',
    );
    if (crypto.kind != MailCryptoKind.none) {
      final state = crypto.verified ? 'verified' : 'unverified';
      context.out.writeln('Security: ${crypto.kind.name} ($state)');
    }
    if (msg.attachments.isNotEmpty) {
      context.out.writeln(
        'Attachments: ${msg.attachments.map((a) => a.displayName).join(', ')}',
      );
    }
    context.out.writeln();
    context.out.writeln(msg.body.plainText ?? '(no plain text body)');
  });
}

final class _MailSearch extends _Command {
  _MailSearch(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addOption(
        'field',
        defaultsTo: 'subject',
        allowed: [for (final f in MailProviderSearchField.values) f.name],
      )
      ..addOption('limit', defaultsTo: '20');
  }
  @override
  final name = 'search';
  @override
  final description = 'Search messages on the server.';

  @override
  Future<void> run() => _withMail(context, option('account'), (
    provider,
    session,
  ) async {
    if (provider is! MailProviderSearch) {
      throw const CliException('This account does not support server search.');
    }
    final query = onlyArgument;
    final limit = int.tryParse(option('limit') ?? '20') ?? 20;
    final field = MailProviderSearchField.values.byName(option('field')!);
    final folder = await _resolveMailFolder(
      provider,
      session,
      option('folder')!,
    );
    final result = _mailValue(
      await (provider as MailProviderSearch).search(
        MailProviderSearchRequest(
          mailbox: folder.id,
          query: query,
          field: field,
          maxResults: limit.clamp(1, 100),
        ),
        lease: session.begin(),
      ),
    );
    if (asJson) {
      return context.json([for (final m in result.messages) _headerJson(m)]);
    }
    if (result.messages.isEmpty) {
      context.out.writeln('No matches for "$query".');
      return;
    }
    for (final m in result.messages) {
      context.out.writeln(
        '${m.envelope.from.firstOrNull?.address ?? ''}  ${m.envelope.subject}',
      );
    }
  });
}

final class _MailOof extends _Command {
  _MailOof(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'oof';
  @override
  final description = 'Show Out-of-Office (Automatic Replies) settings.';

  @override
  Future<void> run() => _withMail(context, option('account'), (
    provider,
    session,
  ) async {
    if (provider is! MailOofProvider) {
      throw const CliException('This account does not support Out-of-Office.');
    }
    final settings = _mailValue(
      await (provider as MailOofProvider).getOutOfOffice(
        lease: session.begin(),
      ),
    );
    if (asJson) {
      return context.json({
        'state': settings.state.name,
        'startTime': ?settings.startTime?.toUtc().toIso8601String(),
        'endTime': ?settings.endTime?.toUtc().toIso8601String(),
        'internal': ?settings.internal?.body,
        'externalKnown': ?settings.externalKnown?.body,
        'externalUnknown': ?settings.externalUnknown?.body,
      });
    }
    context.out.writeln('Out-of-Office: ${settings.state.name}');
    if (settings.startTime != null && settings.endTime != null) {
      context.out.writeln(
        'Window: ${settings.startTime!.toUtc().toIso8601String()} -> '
        '${settings.endTime!.toUtc().toIso8601String()}',
      );
    }
  });
}

final class _MailFolderCreate extends _Command {
  _MailFolderCreate(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('parent', defaultsTo: '0', help: 'Parent folder ID.');
  }
  @override
  final name = 'folder-create';
  @override
  final description = 'Create a new mail folder.';

  @override
  Future<void> run() =>
      _withMail(context, option('account'), (provider, session) async {
        if (provider is! MailFolderManagementProvider) {
          throw const CliException(
            'This account does not support folder management.',
          );
        }
        final created = _mailValue(
          await (provider as MailFolderManagementProvider).createMailFolder(
            displayName: onlyArgument,
            parentId: option('parent') ?? '0',
            lease: session.begin(),
          ),
          write: true,
        );
        if (asJson) {
          return context.json({
            'id': created.id.value,
            'name': created.displayName,
          });
        }
        context.out.writeln(
          'Created ${created.displayName} [${created.id.value}].',
        );
      });
}

final class _MailFolderRename extends _Command {
  _MailFolderRename(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'folder-rename';
  @override
  final description =
      'Rename a mail folder: folder-rename <folder> <new-name>.';

  @override
  Future<void> run() =>
      _withMail(context, option('account'), (provider, session) async {
        if (provider is! MailFolderManagementProvider) {
          throw const CliException(
            'This account does not support folder management.',
          );
        }
        final rest = argResults!.rest;
        if (rest.length != 2) {
          usageException('Expected <folder> <new-name>.');
        }
        final folder = await _resolveMailFolder(provider, session, rest[0]);
        _mailValue(
          await (provider as MailFolderManagementProvider).renameMailFolder(
            mailbox: folder.id,
            displayName: rest[1],
            lease: session.begin(),
          ),
          write: true,
        );
        if (asJson) {
          return context.json({'renamed': folder.id.value, 'name': rest[1]});
        }
        context.out.writeln('Renamed ${folder.displayName} to ${rest[1]}.');
      });
}

final class _MailFolderDelete extends _Command {
  _MailFolderDelete(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'folder-delete';
  @override
  final description = 'Delete a mail folder.';

  @override
  Future<void> run() => _withMail(context, option('account'), (
    provider,
    session,
  ) async {
    if (provider is! MailFolderManagementProvider) {
      throw const CliException(
        'This account does not support folder management.',
      );
    }
    final folder = await _resolveMailFolder(provider, session, onlyArgument);
    _mailValue(
      await (provider as MailFolderManagementProvider).deleteMailFolder(
        mailbox: folder.id,
        lease: session.begin(),
      ),
      write: true,
    );
    if (asJson) {
      return context.json({'deleted': folder.id.value});
    }
    context.out.writeln('Deleted ${folder.displayName}.');
  });
}

final class _MailWatch extends _Command {
  _MailWatch(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addOption(
        'timeout',
        defaultsTo: '30',
        help: 'Heartbeat wait in seconds (1-240).',
      );
  }
  @override
  final name = 'watch';
  @override
  final description =
      'Wait for one push notification (IMAP IDLE, ActiveSync Ping, EWS Streaming, or JMAP).';

  @override
  Future<void> run() =>
      _withMail(context, option('account'), (provider, session) async {
        if (provider is! MailFolderPushProvider) {
          throw const CliException(
            'This account does not support push notifications.',
          );
        }
        final seconds = int.tryParse(option('timeout') ?? '30');
        if (seconds == null || seconds < 1 || seconds > 240) {
          usageException('--timeout must be between 1 and 240.');
        }
        final folder = await _resolveMailFolder(
          provider,
          session,
          option('folder')!,
        );
        final note = _mailValue(
          await (provider as MailFolderPushProvider).waitForFolderChanges(
            folder.id,
            heartbeatSeconds: seconds,
            lease: session.begin(),
          ),
        );
        if (asJson) {
          return context.json({
            'hasChanges': note.hasChanges,
            'changedFolderIds': note.changedFolderIds,
            'recommendedHeartbeatSeconds': ?note.recommendedHeartbeatSeconds,
          });
        }
        context.out.writeln(
          note.hasChanges
              ? 'Changes detected in: ${note.changedFolderIds.join(', ')}'
              : 'No changes within ${seconds}s.',
        );
      });
}

final class _MailRules extends _Command {
  _MailRules(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('delete', help: 'Delete server inbox rule by ID.')
      ..addOption('create-name', help: 'Create a server inbox rule with this name.')
      ..addOption('sender', help: 'Match sender substring when creating a rule.')
      ..addOption('subject', help: 'Match subject substring when creating a rule.')
      ..addOption('move-to', help: 'Move matching messages to this folder.')
      ..addFlag(
        'mark-read',
        negatable: false,
        help: 'Mark matching messages as read when creating a rule.',
      )
      ..addOption('sieve-host', help: 'Override ManageSieve host for IMAP accounts.')
      ..addOption('sieve-port', help: 'Override ManageSieve port (default 4190).');
  }
  @override
  final name = 'rules';
  @override
  final description =
      'List, create, or delete server-side inbox rules (EWS, Graph, or IMAP ManageSieve).';

  @override
  Future<void> run() async {
    final catalog = await context.catalog;
    final account = await catalog.findForService(option('account'), 'mail');
    final refresh = account.provider == 'graph' || account.provider == 'google'
        ? await catalog.refreshToken(account)
        : null;
    Future<void> saveRefresh(String token) =>
        catalog.setRefreshToken(account, token);

    final sieveHost = option('sieve-host');
    final sievePort = int.tryParse(option('sieve-port') ?? '');

    late final MailServerRulesProvider rulesProvider;
    late final MailAccountSession session;
    late final void Function() close;

    if (context.connectRules != null) {
      final conn = context.connectRules!(
        account,
        refreshToken: refresh,
        saveRefreshToken: saveRefresh,
        sieveHostOverride: sieveHost,
        sievePortOverride: sievePort,
      );
      rulesProvider = conn.provider;
      session = conn.session;
      close = conn.close;
    } else if (account.provider == 'imap') {
      final conn = openServerRulesClient(
        account,
        refreshToken: refresh,
        saveRefreshToken: saveRefresh,
        sieveHostOverride: sieveHost,
        sievePortOverride: sievePort,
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
      if (option('delete') case final id?) {
        _mailValue(
          await rulesProvider.deleteInboxRule(id, lease: session.begin()),
          write: true,
        );
        if (asJson) return context.json({'deleted': id});
        context.out.writeln('Deleted inbox rule $id.');
        return;
      }
      if (option('create-name') case final createName?) {
        final created = _mailValue(
          await rulesProvider.createInboxRule(
            MailServerRule(
              displayName: createName,
              senderContains: [
                if (option('sender') case final s? when s.trim().isNotEmpty)
                  s.trim(),
              ],
              subjectContains: [
                if (option('subject') case final s? when s.trim().isNotEmpty)
                  s.trim(),
              ],
              moveToFolderId: option('move-to'),
              markAsRead: argResults!.flag('mark-read'),
            ),
            lease: session.begin(),
          ),
          write: true,
        );
        if (asJson) {
          return context.json({
            'id': ?created.id,
            'displayName': created.displayName,
            'enabled': created.enabled,
          });
        }
        context.out.writeln(
          'Created inbox rule "${created.displayName}" [${created.id ?? ''}].',
        );
        return;
      }
      final rules = _mailValue(
        await rulesProvider.listInboxRules(lease: session.begin()),
      );
      if (asJson) {
        return context.json([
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
        ]);
      }
      if (rules.isEmpty) {
        context.out.writeln('No server-side inbox rules configured.');
        return;
      }
      for (final r in rules) {
        final state = r.enabled ? 'on ' : 'off';
        context.out.writeln(
          '${r.sequence}. [$state] ${r.displayName}  [${r.id ?? ''}]',
        );
      }
    } finally {
      close();
    }
  }
}

List<String> _parseAddressList(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  return [
    for (final part in raw.split(RegExp(r'[,;]')))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

String _sanitizeHeaderValue(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

Uint8List _buildSimpleMime({
  required String from,
  required List<String> to,
  List<String> cc = const [],
  required String subject,
  required String body,
  String? inReplyTo,
  String? references,
}) {
  final now = DateTime.now().toUtc();
  final msgId = '<crispoffice-${now.microsecondsSinceEpoch}@local>';
  final buf = StringBuffer()
    ..write('From: ${_sanitizeHeaderValue(from)}\r\n')
    ..write('To: ${to.map(_sanitizeHeaderValue).join(', ')}\r\n');
  if (cc.isNotEmpty) {
    buf.write('Cc: ${cc.map(_sanitizeHeaderValue).join(', ')}\r\n');
  }
  buf
    ..write('Subject: ${_sanitizeHeaderValue(subject)}\r\n')
    ..write('Message-ID: $msgId\r\n');
  if (inReplyTo != null && inReplyTo.trim().isNotEmpty) {
    buf.write('In-Reply-To: ${_sanitizeHeaderValue(inReplyTo)}\r\n');
  }
  if (references != null && references.trim().isNotEmpty) {
    buf.write('References: ${_sanitizeHeaderValue(references)}\r\n');
  }
  buf
    ..write('MIME-Version: 1.0\r\n')
    ..write('Content-Type: text/plain; charset=UTF-8\r\n')
    ..write('Content-Transfer-Encoding: 8bit\r\n\r\n')
    ..write(body.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'));
  if (!body.endsWith('\n')) buf.write('\r\n');
  return Uint8List.fromList(utf8.encode(buf.toString()));
}

Future<T> _withSubmission<T>(
  _Context context,
  String? accountQuery, {
  String? smtpHost,
  int? smtpPort,
  bool? smtpStartTls,
  required Future<T> Function(
    MailSubmissionProvider provider,
    MailAccountSession session,
    String sender,
  )
  action,
}) async {
  final catalog = await context.catalog;
  final account = await catalog.findForService(accountQuery, 'mail');
  final refresh = await catalog.refreshToken(account);
  final conn = context.connectSubmission(
    account,
    refreshToken: refresh,
    saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
    smtpHostOverride: smtpHost,
    smtpPortOverride: smtpPort,
    smtpStartTlsOverride: smtpStartTls,
  );
  try {
    return await action(conn.provider, conn.session, conn.sender);
  } finally {
    conn.close();
  }
}

final class _MailSend extends _Command {
  _MailSend(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('to', mandatory: true, help: 'Comma-separated To recipients.')
      ..addOption('cc', help: 'Comma-separated Cc recipients.')
      ..addOption('bcc', help: 'Comma-separated Bcc recipients.')
      ..addOption('from', help: 'Override From address.')
      ..addOption('subject', mandatory: true, help: 'Message subject.')
      ..addOption('body', defaultsTo: '', help: 'Plain-text body.')
      ..addOption('smtp-host', help: 'Override SMTP host for IMAP accounts.')
      ..addOption('smtp-port', help: 'Override SMTP port for IMAP accounts.')
      ..addFlag(
        'smtp-starttls',
        negatable: false,
        help: 'Use STARTTLS instead of implicit TLS for SMTP.',
      )
      ..addOption(
        'sign',
        allowed: const ['smime', 'pgp'],
        help: 'Sign outbound MIME with a local S/MIME or OpenPGP identity.',
      )
      ..addOption(
        'encrypt',
        allowed: const ['smime', 'pgp'],
        help: 'Encrypt outbound MIME for the first --to recipient.',
      );
  }
  @override
  final name = 'send';
  @override
  final description =
      'Send an email via SMTP/XOAUTH2, EWS, ActiveSync, Graph, Gmail, or JMAP.';

  @override
  Future<void> run() async {
    final to = _parseAddressList(option('to'));
    final cc = _parseAddressList(option('cc'));
    final bcc = _parseAddressList(option('bcc'));
    if (to.isEmpty) usageException('Provide at least one --to address.');
    final smtpPort = option('smtp-port') == null
        ? null
        : int.tryParse(option('smtp-port')!);
    if (option('smtp-port') != null && smtpPort == null) {
      usageException('--smtp-port must be an integer.');
    }
    await _withSubmission(
      context,
      option('account'),
      smtpHost: option('smtp-host'),
      smtpPort: smtpPort,
      smtpStartTls: argResults!.flag('smtp-starttls') ? true : null,
      action: (provider, session, defaultSender) async {
        final from = (option('from') ?? defaultSender).trim();
        final subject = option('subject')!.trim();
        final body = option('body') ?? '';
        final signMode = option('sign');
        final encryptMode = option('encrypt');
        Uint8List wire;
        if (signMode != null || encryptMode != null) {
          final stored = await _StoredCryptoKeyring.load(await context.store);
          final ring = stored.toCryptoKeyring();
          var payload = Uint8List.fromList(
            utf8.encode(
              'Content-Type: text/plain; charset=UTF-8\r\n\r\n'
              '${body.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n')}',
            ),
          );
          if (signMode == 'smime') {
            final id =
                ring.smimeIdentities
                    .where(
                      (i) =>
                          i.certificate.identity.toLowerCase() ==
                          from.toLowerCase(),
                    )
                    .firstOrNull ??
                ring.smimeIdentities.firstOrNull ??
                (throw const CliException(
                  'No S/MIME identity in keyring. Run "mail keys generate --type smime".',
                ));
            payload = signSmimeMime(
              payload,
              identity: id,
              from: encryptMode == null ? from : null,
              to: encryptMode == null ? to.join(', ') : null,
              subject: encryptMode == null ? subject : null,
            );
          } else if (signMode == 'pgp') {
            final id =
                ring.pgpIdentities
                    .where(
                      (i) => i.publicKey.userId.toLowerCase().contains(
                        from.toLowerCase(),
                      ),
                    )
                    .firstOrNull ??
                ring.pgpIdentities.firstOrNull ??
                (throw const CliException(
                  'No OpenPGP identity in keyring. Run "mail keys generate --type pgp".',
                ));
            payload = signOpenPgpMime(
              payload,
              identity: id,
              from: encryptMode == null ? from : null,
              to: encryptMode == null ? to.join(', ') : null,
              subject: encryptMode == null ? subject : null,
            );
          }
          if (encryptMode == 'smime') {
            final rcpt = to.first.toLowerCase();
            final cert =
                ring.trustedCertificates
                    .where((c) => c.identity.toLowerCase() == rcpt)
                    .firstOrNull ??
                (throw CliException(
                  'No trusted S/MIME certificate found for $rcpt.',
                ));
            payload = encryptSmimeMime(
              payload,
              recipientCert: cert,
              from: from,
              to: to.join(', '),
              subject: subject,
            );
          } else if (encryptMode == 'pgp') {
            final rcpt = to.first.toLowerCase();
            final pub =
                ring.pgpPublicKeys
                    .where((k) => k.userId.toLowerCase().contains(rcpt))
                    .firstOrNull ??
                (throw CliException(
                  'No trusted OpenPGP public key found for $rcpt.',
                ));
            payload = encryptOpenPgpMime(
              payload,
              recipientKey: pub,
              from: from,
              to: to.join(', '),
              subject: subject,
            );
          }
          wire = payload;
        } else {
          wire = _buildSimpleMime(
            from: from,
            to: to,
            cc: cc,
            subject: subject,
            body: body,
          );
        }
        final prepared = MailPreparedMessage(
          account: provider.account,
          draftId: 'cli-send-${DateTime.now().microsecondsSinceEpoch}',
          draftRevision: 1,
          wire: MailBytes(wire),
          envelope: MailTransportEnvelope(
            sender: from,
            recipients: [...to, ...cc, ...bcc],
          ),
        );
        final result = await provider.submit(
          prepared,
          attemptId: 'cli-send-${DateTime.now().microsecondsSinceEpoch}',
          lease: session.begin(),
        );
        if (result.outcome != MailSubmissionOutcome.accepted) {
          throw CliException(
            'Message submission failed (${result.outcome.name}).',
          );
        }
        if (asJson) {
          return context.json({
            'outcome': result.outcome.name,
            'sentCopySaved': ?result.sentCopySaved,
            'to': to,
            'subject': subject,
          });
        }
        context.out.writeln('Sent message "$subject" to ${to.join(', ')}.');
      },
    );
  }
}

final class _MailReply extends _Command {
  _MailReply(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addOption('body', mandatory: true, help: 'Plain-text reply body.')
      ..addOption('subject', help: 'Override reply subject.')
      ..addFlag('all', negatable: false, help: 'Reply to all recipients.');
  }
  @override
  final name = 'reply';
  @override
  final description = 'Reply to an existing message with threading headers.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one message ID to reply to.');
    final targetId = rest.single;
    final replyAll = argResults!.flag('all');
    final catalog = await context.catalog;
    final account = await catalog.findForService(option('account'), 'mail');
    final refresh = await catalog.refreshToken(account);
    final mailConn = context.connectMail(
      account,
      refreshToken: refresh,
      saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
    );
    late final MailMessage original;
    try {
      final folder = await _resolveMailFolder(
        mailConn.provider,
        mailConn.session,
        option('folder')!,
      );
      final page = _mailValue(
        await mailConn.provider.fetchHeaders(
          folder.id,
          limit: 50,
          lease: mailConn.session.begin(),
        ),
      );
      final header =
          page.messages
              .where(
                (m) =>
                    m.id.value == targetId ||
                    (m.remote is MailOpaqueIdentity &&
                        (m.remote as MailOpaqueIdentity).value == targetId),
              )
              .firstOrNull ??
          (throw CliException('No message matches "$targetId".'));
      original = _mailValue(
        await mailConn.provider.fetchMessage(
          header.remote,
          budget: const MailReadBudget(),
          lease: mailConn.session.begin(),
        ),
      );
    } finally {
      mailConn.close();
    }

    final subConn = context.connectSubmission(
      account,
      refreshToken: refresh,
      saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
    );
    try {
      final self = subConn.sender.trim().toLowerCase();
      final replyToList = [
        for (final a in original.envelope.from)
          if (a.address.trim().isNotEmpty) a.address.trim(),
      ];
      if (replyToList.isEmpty) {
        throw const CliException('Original message has no From address.');
      }
      final ccList = <String>[];
      if (replyAll) {
        for (final a in [...original.envelope.to, ...original.envelope.cc]) {
          final addr = a.address.trim();
          if (addr.isEmpty) continue;
          final lower = addr.toLowerCase();
          if (lower == self ||
              replyToList.any((r) => r.toLowerCase() == lower) ||
              ccList.any((r) => r.toLowerCase() == lower)) {
            continue;
          }
          ccList.add(addr);
        }
      }
      final baseSubject = original.envelope.subject;
      final subject =
          option('subject')?.trim() ??
          (baseSubject.toLowerCase().startsWith('re:')
              ? baseSubject
              : 'Re: $baseSubject');
      final parentId = original.envelope.messageId;
      final wire = _buildSimpleMime(
        from: subConn.sender,
        to: replyToList,
        cc: ccList,
        subject: subject,
        body: option('body')!,
        inReplyTo: parentId,
        references: parentId,
      );
      final prepared = MailPreparedMessage(
        account: subConn.provider.account,
        draftId: 'cli-reply-${DateTime.now().microsecondsSinceEpoch}',
        draftRevision: 1,
        wire: MailBytes(wire),
        envelope: MailTransportEnvelope(
          sender: subConn.sender,
          recipients: [...replyToList, ...ccList],
        ),
      );
      final result = await subConn.provider.submit(
        prepared,
        attemptId: 'cli-reply-${DateTime.now().microsecondsSinceEpoch}',
        lease: subConn.session.begin(),
      );
      if (result.outcome != MailSubmissionOutcome.accepted) {
        throw CliException('Reply submission failed (${result.outcome.name}).');
      }
      if (asJson) {
        return context.json({
          'outcome': result.outcome.name,
          'to': replyToList,
          'cc': ccList,
          'subject': subject,
        });
      }
      context.out.writeln('Replied "$subject" to ${replyToList.join(', ')}.');
    } finally {
      subConn.close();
    }
  }
}

final class _MailRsvp extends _Command {
  _MailRsvp(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('folder', defaultsTo: 'INBOX', help: 'Folder name or ID.')
      ..addOption(
        'response',
        mandatory: true,
        allowed: const ['accept', 'tentative', 'decline'],
        help: 'Meeting response: accept, tentative, or decline.',
      );
  }
  @override
  final name = 'rsvp';
  @override
  final description =
      'Respond to a meeting invitation (Exchange/Graph native or .ics iTIP).';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one message ID to RSVP to.');
    final targetId = rest.single;
    final respName = option('response')!;
    final catalog = await context.catalog;
    final account = await catalog.findForService(option('account'), 'mail');
    final refresh = await catalog.refreshToken(account);
    final mailConn = context.connectMail(
      account,
      refreshToken: refresh,
      saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
    );
    MailHeaderRecord? header;
    MailMessage? message;
    var usedNative = false;
    try {
      final folder = await _resolveMailFolder(
        mailConn.provider,
        mailConn.session,
        option('folder')!,
      );
      final page = _mailValue(
        await mailConn.provider.fetchHeaders(
          folder.id,
          limit: 50,
          lease: mailConn.session.begin(),
        ),
      );
      header =
          page.messages
              .where(
                (m) =>
                    m.id.value == targetId ||
                    (m.remote is MailOpaqueIdentity &&
                        (m.remote as MailOpaqueIdentity).value == targetId),
              )
              .firstOrNull ??
          (throw CliException('No message matches "$targetId".'));
      if (mailConn.provider is MailMeetingResponder) {
        final mapped = switch (respName) {
          'accept' => EwsMeetingResponse.accept,
          'tentative' => EwsMeetingResponse.tentative,
          _ => EwsMeetingResponse.decline,
        };
        _mailValue(
          await (mailConn.provider as MailMeetingResponder)
              .respondToMeetingMessage(
                header.remote,
                mapped,
                lease: mailConn.session.begin(),
              ),
          write: true,
        );
        usedNative = true;
      } else {
        message = _mailValue(
          await mailConn.provider.fetchMessage(
            header.remote,
            budget: const MailReadBudget(),
            lease: mailConn.session.begin(),
          ),
        );
      }
    } finally {
      mailConn.close();
    }

    if (usedNative) {
      if (asJson) {
        return context.json({
          'id': targetId,
          'response': respName,
          'mode': 'native',
        });
      }
      context.out.writeln('Sent $respName response for $targetId.');
      return;
    }

    final invite = message == null ? null : extractCalendarInvite(message);
    if (invite == null ||
        invite.organizerEmail == null ||
        invite.organizerEmail!.trim().isEmpty) {
      throw const CliException(
        'Message does not contain a parseable .ics invitation with an organizer.',
      );
    }
    final subConn = context.connectSubmission(
      account,
      refreshToken: refresh,
      saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
    );
    try {
      final mapped = switch (respName) {
        'accept' => MailCalendarInviteResponse.accept,
        'tentative' => MailCalendarInviteResponse.tentative,
        _ => MailCalendarInviteResponse.decline,
      };
      final wire = buildCalendarInviteReplyMime(
        invite,
        attendeeEmail: subConn.sender,
        response: mapped,
      );
      final prepared = MailPreparedMessage(
        account: subConn.provider.account,
        draftId: 'cli-rsvp-${DateTime.now().microsecondsSinceEpoch}',
        draftRevision: 1,
        wire: MailBytes(wire),
        envelope: MailTransportEnvelope(
          sender: subConn.sender,
          recipients: [invite.organizerEmail!.trim()],
        ),
      );
      final result = await subConn.provider.submit(
        prepared,
        attemptId: 'cli-rsvp-${DateTime.now().microsecondsSinceEpoch}',
        lease: subConn.session.begin(),
      );
      if (result.outcome != MailSubmissionOutcome.accepted) {
        throw CliException('RSVP submission failed (${result.outcome.name}).');
      }
      if (asJson) {
        return context.json({
          'id': targetId,
          'response': respName,
          'mode': 'itip',
          'organizer': invite.organizerEmail,
        });
      }
      context.out.writeln(
        'Sent iTIP $respName response to ${invite.organizerEmail}.',
      );
    } finally {
      subConn.close();
    }
  }
}
