import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../calendar.dart';
import '../configuration.dart';
import '../contacts.dart';
import '../cursor.dart';
import '../errors.dart';
import '../notes.dart';
import '../soap.dart';
import '../tasks.dart';

import 'http_client.dart';
import 'time_zone.dart';

part 'calendar_reader.dart';
part 'contact_provider.dart';
part 'notes_reader.dart';
part 'task_reader.dart';
part 'provider_search.dart';

/// Internal transport seam; the public factory exposes no HTTP client/secret.
typedef EwsHttpClientFactory =
    EwsHttpClient Function({
      required MailEwsConfiguration configuration,
      required String secret,
      required MailEwsLimits limits,
    });

EwsHttpClient _client({
  required MailEwsConfiguration configuration,
  required String secret,
  required MailEwsLimits limits,
}) => NativeEwsHttpClient(
  configuration: configuration,
  secret: secret,
  limits: limits,
);

final class _Operation {
  _Operation(this.lease);
  final MailOperationLease lease;
  bool stopped = false;

  void check() {
    lease.checkCurrent();
    if (stopped) throw const EwsException(MailProblemCode.staleOperation);
  }

  Future<String> post(
    EwsHttpClient client,
    String action,
    String envelope, {
    bool mutation = false,
  }) async {
    check();
    final response = await client.post(action, envelope, mutation: mutation);
    check();
    return response;
  }
}

/// Native Exchange Server mail adapter. One active operation owns one HTTPS
/// client and a fresh vault read. No operation, including send, is retried here.
final class NativeMailEwsProvider
    implements
        MailEwsProvider,
        MailFlagObserver,
        MailMembershipObserver,
        MailMutationReceiptProvider,
        MailServerDraftProvider,
        MailFolderManagementProvider,
        MailFolderPushProvider,
        MailOofProvider,
        MailMeetingResponder,
        MailServerRulesProvider,
        EwsPublicFolderProvider,
        MailProviderSearch {
  NativeMailEwsProvider({
    required this.configuration,
    required this.credentialStore,
    required this.codec,
    this.limits = const MailEwsLimits(),
    EwsHttpClientFactory? clientFactory,
  }) : _clientFactory = clientFactory ?? _client,
       _soap = EwsSoap(
         configuration: configuration,
         limits: limits,
         timeZone: deviceEwsTimeZone(),
       ) {
    limits.validate();
  }

  final MailEwsConfiguration configuration;
  final MailCredentialStore credentialStore;
  final MailCodec codec;
  final MailEwsLimits limits;
  final EwsHttpClientFactory _clientFactory;
  final EwsSoap _soap;
  bool _busy = false;

  @override
  MailAccountId get account => configuration.account;

  @override
  Set<MailProviderSearchField> get searchFields => const {
    MailProviderSearchField.body,
    MailProviderSearchField.subject,
    MailProviderSearchField.any,
  };

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) => _search(request, lease: lease);

  MailFailure<T> _failure<T>(
    MailProblemCode code, {
    Duration? retryAfter,
    bool mutationMayHaveOccurred = false,
  }) => MailFailure(
    MailProblem(
      code,
      mutationMayHaveOccurred: mutationMayHaveOccurred,
      retryAfter:
          code == MailProblemCode.unavailable ||
              code == MailProblemCode.providerFailure
          ? retryAfter ?? limits.retryAfter
          : null,
    ),
  );

  bool _validId(String value) =>
      value.isNotEmpty &&
      value.length <= 1024 &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f]'));

  bool _mailboxValid(MailMailboxId mailbox) =>
      mailbox.account == account && _validId(mailbox.value);

  bool _identityValid(MailRemoteIdentity identity) =>
      identity is MailOpaqueIdentity &&
      identity.account == account &&
      identity.provider == MailProviderKind.ews &&
      _validId(identity.value);

  bool _limitValid(int limit) => limit > 0 && limit <= limits.maxPageSize;

  MailOpaqueIdentity _identity(String id) => MailOpaqueIdentity(
    account: account,
    provider: MailProviderKind.ews,
    value: id,
  );

  MailHeaderRecord _record(EwsItem item) {
    final identity = _identity(item.id);
    return MailHeaderRecord(
      id: ewsMessageId(identity),
      remote: identity,
      envelope: item.envelope,
      flags: item.flags,
    );
  }

  Future<MailResult<T>> _run<T>(
    MailOperationLease lease,
    Future<T> Function(EwsHttpClient client, _Operation operation) action, {
    Duration? timeoutOverride,
  }) async {
    if (lease.account != account) return _failure(MailProblemCode.invalidInput);
    if (_busy) return _failure(MailProblemCode.unavailable);
    _busy = true;
    final operation = _Operation(lease);
    EwsHttpClient? client;
    Timer? poll;
    try {
      operation.check();
      final cancelled = Completer<T>();
      poll = Timer.periodic(limits.cancellationPollInterval, (_) {
        try {
          operation.check();
        } on Object catch (error, stack) {
          if (!cancelled.isCompleted) cancelled.completeError(error, stack);
        }
      });
      final work = () async {
        final stored = await credentialStore.load(configuration.credential);
        operation.check();
        if (stored case MailFailure<MailCredentialRecord?>(:final problem)) {
          throw EwsException(problem.code, retryAfter: problem.retryAfter);
        }
        final record = (stored as MailSuccess<MailCredentialRecord?>).value;
        if (record == null) {
          throw const EwsException(MailProblemCode.authenticationRequired);
        }
        if (record.reference.account != account ||
            record.reference.key != configuration.credential.key ||
            record.opaqueData.length < 1 ||
            record.opaqueData.length > limits.maxCredentialBytes) {
          throw const EwsException(MailProblemCode.invalidInput);
        }
        String secret;
        try {
          secret = utf8.decode(record.opaqueData.bytes);
        } on FormatException {
          throw const EwsException(MailProblemCode.invalidInput);
        }
        if (secret.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
          throw const EwsException(MailProblemCode.invalidInput);
        }
        operation.check();
        final effectiveTimeout = timeoutOverride ?? limits.operationTimeout;
        final effectiveLimits = timeoutOverride == null
            ? limits
            : MailEwsLimits(
                maxPageSize: limits.maxPageSize,
                maxMailboxes: limits.maxMailboxes,
                maxResponseBytes: limits.maxResponseBytes,
                maxRequestBytes: limits.maxRequestBytes,
                maxCredentialBytes: limits.maxCredentialBytes,
                maxHeaderBytes: limits.maxHeaderBytes,
                operationTimeout: effectiveTimeout,
                cancellationPollInterval: limits.cancellationPollInterval,
                retryAfter: limits.retryAfter,
              );
        final current = _clientFactory(
          configuration: configuration,
          secret: secret,
          limits: effectiveLimits,
        );
        client = current;
        final value = await action(current, operation);
        operation.check();
        return value;
      }();
      final result = await Future.any(<Future<T>>[
        work,
        cancelled.future,
      ]).timeout(timeoutOverride ?? limits.operationTimeout);
      operation.check();
      return MailSuccess(result);
    } on MailCancelled catch (error) {
      if (client?.mutationStarted ?? false) {
        return _failure(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return _failure(
        error.reason == MailCancellationReason.user ||
                error.reason == MailCancellationReason.budgetExpired
            ? MailProblemCode.cancelled
            : MailProblemCode.staleOperation,
      );
    } on EwsException catch (error) {
      if ((client?.mutationStarted ?? false) && !error.confirmedRejection) {
        return _failure(
          MailProblemCode.conflict,
          mutationMayHaveOccurred: true,
        );
      }
      return _failure(error.code, retryAfter: error.retryAfter);
    } on TimeoutException {
      return _failure(
        (client?.mutationStarted ?? false)
            ? MailProblemCode.conflict
            : MailProblemCode.unavailable,
        mutationMayHaveOccurred: client?.mutationStarted ?? false,
      );
    } on Object {
      return _failure(
        (client?.mutationStarted ?? false)
            ? MailProblemCode.conflict
            : MailProblemCode.providerFailure,
        mutationMayHaveOccurred: client?.mutationStarted ?? false,
      );
    } finally {
      operation.stopped = true;
      poll?.cancel();
      try {
        client?.abort();
      } on Object {
        // Cleanup cannot make a possibly accepted write safe to repeat.
      }
      _busy = false;
    }
  }

  EwsFolder? _inbox;

  Future<EwsFolder> _distinguishedInbox(
    EwsHttpClient client,
    _Operation operation,
  ) async {
    final xml = await operation.post(
      client,
      'GetFolder',
      _soap.getFolder('inbox', distinguished: true),
    );
    final inbox = _soap.folders(xml, 'GetFolder').folders.singleOrNull;
    if (inbox == null || !inbox.isMailFolder) {
      throw const EwsException(MailProblemCode.providerFailure);
    }
    return inbox;
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(MailOperationLease lease) =>
      _run(lease, (client, operation) async {
        _inbox = await _distinguishedInbox(client, operation);
        return MailCapabilities(const [
          MailCapability.mail,
          MailCapability.folders,
          MailCapability.move,
          MailCapability.delete,
          MailCapability.send,
        ]);
      });

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) => _run(lease, (client, operation) async {
    final inbox = _inbox ?? await _distinguishedInbox(client, operation);
    final folders = await _findFolders(client, operation);
    final mailboxes = [
      MailMailbox(
        id: MailMailboxId(inbox.id, account: account),
        displayName: inbox.displayName,
        isInbox: true,
        totalCount: inbox.totalCount,
      ),
      for (final folder in folders)
        if (folder.isMailFolder && folder.id != inbox.id)
          MailMailbox(
            id: MailMailboxId(folder.id, account: account),
            displayName: folder.displayName,
            totalCount: folder.totalCount,
          ),
    ];
    if (mailboxes.length > limits.maxMailboxes) {
      throw const EwsException(MailProblemCode.quotaExceeded);
    }
    return List.unmodifiable(mailboxes);
  });

  Future<List<EwsFolder>> _findFolders(
    EwsHttpClient client,
    _Operation operation, {
    String? folderClass,
  }) async {
    final result = <EwsFolder>[];
    final seen = <String>{};
    final count = math.min(limits.maxPageSize, limits.maxMailboxes);
    var offset = 0;
    var pages = 0;
    while (true) {
      final xml = await operation.post(
        client,
        'FindFolder',
        _soap.findFolders(
          offset: offset,
          limit: count,
          folderClass: folderClass,
        ),
      );
      final page = _soap.folders(xml, 'FindFolder');
      if (page.folders.length > count || ++pages > limits.maxMailboxes) {
        throw const EwsException(MailProblemCode.quotaExceeded);
      }
      for (final folder in page.folders) {
        if (!seen.add(folder.id)) {
          throw const EwsException(MailProblemCode.providerFailure);
        }
        if (seen.length > limits.maxMailboxes) {
          throw const EwsException(MailProblemCode.quotaExceeded);
        }
        result.add(folder);
      }
      if (page.lastPage) return result;
      final next = page.nextOffset;
      if (next == null || next <= offset || next > 0x7fffffff) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      offset = next;
    }
  }

  Future<List<EwsItem?>> _items(
    EwsHttpClient client,
    _Operation operation,
    List<String> ids, {
    bool mime = false,
    int? maxMimeBytes,
    bool allowMissing = false,
    bool requireFlags = false,
    bool requireMembership = false,
    bool includeMembership = false,
  }) async {
    if (ids.isEmpty) return const [];
    final xml = await operation.post(
      client,
      'GetItem',
      _soap.getItems(
        ids,
        mime: mime,
        flagsOnly: requireFlags,
        membershipOnly: requireMembership,
        includeMembership: includeMembership,
      ),
    );
    final result = _soap.items(
      xml,
      mime: mime,
      maxMimeBytes: maxMimeBytes,
      allowMissing: allowMissing,
      requireFlags: requireFlags,
      requireMembership: requireMembership || includeMembership,
    );
    if (result.length != ids.length) {
      throw const EwsException(MailProblemCode.providerFailure);
    }
    for (var i = 0; i < ids.length; i++) {
      if (result[i] != null && result[i]!.id != ids[i]) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
    }
    return result;
  }

  @override
  Future<MailResult<MailFlagObservation>> observeFlags(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async {
    if (!_identityValid(identity)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = identity as MailOpaqueIdentity;
    return _run(lease, (client, operation) async {
      final item = (await _items(
        client,
        operation,
        [remote.value],
        allowMissing: true,
        requireFlags: true,
      )).single;
      if (item == null) {
        return MailFlagObservation.missing(identity: identity);
      }
      final flags = item.flags;
      if (flags == null) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      return MailFlagObservation.present(identity: identity, flags: flags);
    });
  }

  @override
  Future<MailResult<MailMembershipObservation>> observeMembership(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async {
    if (!_identityValid(identity)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = identity as MailOpaqueIdentity;
    return _run(lease, (client, operation) async {
      final item = (await _items(
        client,
        operation,
        [remote.value],
        allowMissing: true,
        requireMembership: true,
      )).single;
      if (item == null) {
        // EWS may replace an item's ID on move. Missing the original ID cannot
        // establish the replacement ID, destination or historical outcome.
        return MailMembershipObservation.missing(identity: remote);
      }
      final parent = item.parentFolderId;
      if (parent == null) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      final folders = _soap
          .folders(
            await operation.post(
              client,
              'GetFolder',
              _soap.getFolder('deleteditems', distinguished: true),
            ),
            'GetFolder',
          )
          .folders;
      if (folders.length != 1 || !folders.single.isMailFolder) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      return MailMembershipObservation.folders(
        identity: remote,
        mailboxes: [MailMailboxId(parent, account: account)],
        deletionMailbox: MailMailboxId(folders.single.id, account: account),
      );
    });
  }

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox) || !_limitValid(limit)) {
      return _failure(MailProblemCode.invalidInput);
    }
    EwsHeaderCursor position;
    try {
      position = EwsHeaderCursor.decode(cursor, configuration, mailbox);
    } on EwsException catch (error) {
      return _failure(error.code);
    }
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'FindItem',
        _soap.findItems(mailbox.value, offset: position.offset, limit: limit),
      );
      final page = _soap.itemIdsPage(xml);
      if (page.items.length > limit) {
        throw const EwsException(MailProblemCode.quotaExceeded);
      }
      if (!page.lastPage &&
          (page.nextOffset == null ||
              page.nextOffset! <= position.offset ||
              page.nextOffset! > 0x7fffffff)) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      final items = await _items(
        client,
        operation,
        page.items.map((item) => item.id).toList(),
        allowMissing: true,
      );
      return MailHeaderPage(
        messages: [
          for (final item in items)
            if (item != null) _record(item),
        ],
        next: page.lastPage
            ? null
            : EwsHeaderCursor(page.nextOffset!).encode(configuration, mailbox),
      );
    });
  }

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox) || !_limitValid(limit)) {
      return _failure(MailProblemCode.invalidInput);
    }
    EwsSyncCursor? position;
    try {
      position = EwsSyncCursor.decode(cursor, configuration, mailbox, limits);
    } on EwsException catch (error) {
      return _failure(error.code);
    }
    return _run(lease, (client, operation) async {
      var reset = position == null;
      Future<EwsSyncChanges> sync(String? state) async => _soap.sync(
        await operation.post(
          client,
          'SyncFolderItems',
          _soap.syncFolderItems(mailbox.value, syncState: state, limit: limit),
        ),
      );
      EwsSyncChanges page;
      try {
        page = await sync(position?.state);
      } on EwsException catch (error) {
        if (!error.invalidSyncState || position == null) rethrow;
        // Restart only an explicitly invalid server SyncState, once, committing
        // the reset with its page. Other conflicts must preserve cached data.
        reset = true;
        page = await sync(null);
      }
      if (page.changes.length > limit ||
          (!page.includesLast && page.syncState == position?.state)) {
        throw const EwsException(MailProblemCode.providerFailure);
      }
      final next = EwsSyncCursor(
        state: page.syncState,
        revision: (position?.revision ?? 0) + 1,
      ).encode(configuration, mailbox, limits);
      final changes = <String, EwsSyncChange>{};
      for (final change in page.changes) {
        changes[change.id] = change;
      }
      final deleted = <String>{
        for (final change in changes.values)
          if (change.kind == EwsChangeKind.delete) change.id,
      };
      final ids = [
        for (final change in changes.values)
          if (change.kind != EwsChangeKind.delete) change.id,
      ];
      final items = await _items(client, operation, ids, allowMissing: true);
      final upserts = <MailHeaderRecord>[];
      for (var i = 0; i < ids.length; i++) {
        final item = items[i];
        if (item == null) {
          // ItemNotFound is a confirmed concurrent removal, not an omitted or
          // malformed GetItem response. Never invent deletions from omissions.
          deleted.add(ids[i]);
        } else {
          upserts.add(_record(item));
        }
      }
      return MailSyncPage(
        mailbox: mailbox,
        upserts: upserts,
        tombstones: deleted.map(_identity).toList(),
        next: next,
        hasMore: !page.includesLast,
        resetRequired: reset,
      );
    });
  }

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    if (!_identityValid(identity)) {
      return _failure(MailProblemCode.invalidInput);
    }
    try {
      budget.validate();
    } on ArgumentError {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = identity as MailOpaqueIdentity;
    return _run(
      lease,
      (client, operation) async => (await _message(
        client,
        operation,
        remote,
        budget: budget,
        lease: lease,
      )).$2,
    );
  }

  Future<(EwsItem, MailMessage)> _message(
    EwsHttpClient client,
    _Operation operation,
    MailOpaqueIdentity remote, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    final item = (await _items(
      client,
      operation,
      [remote.value],
      mime: true,
      maxMimeBytes: budget.maxRawBytes,
    )).single!;
    final mime = item.mimeBytes;
    if (mime == null) {
      throw const EwsException(MailProblemCode.providerFailure);
    }
    operation.check();
    final parsed = codec.parse(
      mime,
      budget: budget,
      cancellation: lease.cancellation,
    );
    operation.check();
    final message = _completeMessage(parsed);
    return (
      item,
      MailMessage(
        raw: message.raw,
        // Exchange's header properties supplement its generated MIME, which
        // can omit Bcc and other mailbox-only metadata.
        envelope: item.envelope,
        body: message.body,
        attachments: message.attachments,
        localId: ewsMessageId(remote),
        remoteIdentity: remote,
      ),
    );
  }

  MailMessage _completeMessage(MailParseResult parsed) {
    if (parsed.status == MailParseStatus.complete && parsed.message != null) {
      return parsed.message!;
    }
    throw EwsException(switch (parsed.status) {
      MailParseStatus.rejected => MailProblemCode.quotaExceeded,
      MailParseStatus.unsupported => MailProblemCode.unsupported,
      MailParseStatus.cancelled => MailProblemCode.cancelled,
      _ => MailProblemCode.providerFailure,
    });
  }

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation command,
    MailOperationLease lease,
  ) async => switch (await applyWithReceipt(command, lease)) {
    MailSuccess<MailMutationReceipt>() => const MailSuccess(MailUnit.value),
    MailFailure<MailMutationReceipt>(:final problem) => MailFailure(problem),
  };

  @override
  Future<MailResult<MailMutationReceipt>> applyWithReceipt(
    MailOperation command,
    MailOperationLease lease,
  ) async {
    if (!_identityValid(command.message) ||
        !_validId(command.id) ||
        (command is MailMove && !_mailboxValid(command.destination))) {
      return _failure(MailProblemCode.invalidInput);
    }
    if (command is MailArchive) return _failure(MailProblemCode.unsupported);
    final remote = command.message as MailOpaqueIdentity;
    return _run(lease, (client, operation) async {
      // ChangeKey is a concurrency token, not stable message identity. Always
      // get the current key, then use NeverOverwrite for a conditional update.
      final item = (await _items(client, operation, [
        remote.value,
      ], requireMembership: command is MailMove)).single!;
      String action;
      String envelope;
      switch (command) {
        case MailSetRead(:final read):
          if (item.flags?.isRead == read) return const MailMutationReceipt();
          action = 'UpdateItem';
          envelope = _soap.updateRead(item.id, item.changeKey, read);
        case MailSetFlagged(:final flagged):
          if (item.flags?.isFlagged == flagged) {
            return const MailMutationReceipt();
          }
          action = 'UpdateItem';
          envelope = _soap.updateFlagged(item.id, item.changeKey, flagged);
        case MailMove(:final destination):
          if (item.parentFolderId == destination.value) {
            throw const EwsException(MailProblemCode.invalidInput);
          }
          action = 'MoveItem';
          envelope = _soap.moveItem(item.id, item.changeKey, destination.value);
        case MailDelete():
          action = 'DeleteItem';
          envelope = _soap.deleteItem(item.id, item.changeKey);
        case MailArchive():
          throw const EwsException(MailProblemCode.unsupported);
      }
      final xml = await operation.post(
        client,
        action,
        envelope,
        mutation: true,
      );
      final changed = _soap.mutation(xml, action);
      if (action == 'UpdateItem' &&
          (changed.length != 1 || changed.single.id != item.id)) {
        throw const EwsException(MailProblemCode.conflict);
      }
      if (command is MailMove && changed.isNotEmpty) {
        // The acknowledged replacement ID is the only admissible lookup key.
        // Missing old IDs alone never establish a destination identity.
        final replacement = changed.single;
        if (replacement.id != item.id &&
            (await _items(
                  client,
                  operation,
                  [item.id],
                  allowMissing: true,
                  requireMembership: true,
                )).single !=
                null) {
          throw const EwsException(MailProblemCode.conflict);
        }
        final destination = (await _items(client, operation, [
          replacement.id,
        ], requireMembership: true)).single!;
        if (destination.parentFolderId != command.destination.value) {
          throw const EwsException(MailProblemCode.conflict);
        }
        final identity = _identity(replacement.id);
        return MailMutationReceipt(
          identityTransition: MailMoveIdentityTransition(
            operationId: command.id,
            source: remote,
            sourceMailbox: MailMailboxId(
              item.parentFolderId!,
              account: account,
            ),
            destination: identity,
            destinationMailbox: command.destination,
            destinationMessageId: ewsMessageId(identity),
          ),
        );
      }
      final confirmed = (await _items(client, operation, [
        item.id,
      ], allowMissing: true)).single;
      final observed = confirmed?.flags;
      final correct = switch (command) {
        MailSetRead(:final read) => observed?.isRead == read,
        MailSetFlagged(:final flagged) => observed?.isFlagged == flagged,
        MailMove() || MailDelete() => confirmed == null,
        MailArchive() => false,
      };
      if (!correct) throw const EwsException(MailProblemCode.conflict);
      return const MailMutationReceipt();
    });
  }

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    if (attemptId.isEmpty) {
      throw ArgumentError('Submission requires a persisted attempt identity.');
    }
    final result = await _submit(message, attemptId, lease);
    if (result is MailSuccess<MailUnit>) {
      // EWS supplies an aggregate submission acknowledgment, not per-recipient
      // SMTP responses or final delivery. Do not fabricate recipient outcomes.
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.accepted,
        sentCopySaved: true,
      );
    }
    final problem = (result as MailFailure<MailUnit>).problem;
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: switch (problem.code) {
        MailProblemCode.conflict => MailSubmissionOutcome.uncertain,
        MailProblemCode.unavailable ||
        MailProblemCode.providerFailure ||
        MailProblemCode.cancelled ||
        MailProblemCode.staleOperation =>
          MailSubmissionOutcome.retryableFailure,
        _ => MailSubmissionOutcome.rejected,
      },
      problem: problem,
    );
  }

  Future<MailResult<MailUnit>> _submit(
    MailPreparedMessage message,
    String attemptId,
    MailOperationLease lease,
  ) async {
    final addresses = message.envelope.recipients;
    if (message.account != account ||
        lease.account != account ||
        !_validId(attemptId) ||
        !validEwsAddress(message.envelope.sender) ||
        addresses.length > 1000 ||
        addresses.any((address) => !validEwsAddress(address))) {
      return _failure(MailProblemCode.invalidInput);
    }
    if (message.wire.length >
            const MailReadBudget(maxRawBytes: 48 * 1024 * 1024).maxRawBytes ||
        (message.wire.length + 2) ~/ 3 * 4 > limits.maxRequestBytes) {
      return _failure(MailProblemCode.quotaExceeded);
    }
    MailEnvelope headers;
    try {
      lease.checkCurrent();
      headers = _completeMessage(
        codec.parse(message.wire.bytes, cancellation: lease.cancellation),
      ).envelope;
      lease.checkCurrent();
    } on EwsException catch (error) {
      return _failure(error.code);
    } on MailCancelled {
      return _failure(MailProblemCode.cancelled);
    } on Object {
      return _failure(MailProblemCode.invalidInput);
    }
    final intended = addresses.toSet();
    final visible = <String>{};
    if (headers.bcc.isNotEmpty ||
        headers.from.length != 1 ||
        headers.from.single.address != message.envelope.sender) {
      return _failure(MailProblemCode.invalidInput);
    }
    for (final address in [...headers.to, ...headers.cc]) {
      if (!validEwsAddress(address.address) ||
          !intended.contains(address.address) ||
          !visible.add(address.address)) {
        return _failure(MailProblemCode.invalidInput);
      }
    }
    final bcc = [
      for (final address in addresses)
        if (!visible.contains(address)) address,
    ];
    return _run(lease, (client, operation) async {
      final envelope = _soap.createMessage(
        mime: message.wire.bytes,
        sender: message.envelope.sender,
        to: headers.to,
        cc: headers.cc,
        bcc: bcc,
      );
      final xml = await operation.post(
        client,
        'CreateItem',
        envelope,
        mutation: true,
      );
      _soap.mutation(xml, 'CreateItem');
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<MailServerDraft>> loadServerDraft(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    if (!_identityValid(identity)) {
      return _failure(MailProblemCode.invalidInput);
    }
    try {
      budget.validate();
    } on ArgumentError {
      return _failure(MailProblemCode.invalidInput);
    }
    final remote = identity as MailOpaqueIdentity;
    return _run(lease, (client, operation) async {
      final (item, message) = await _message(
        client,
        operation,
        remote,
        budget: budget,
        lease: lease,
      );
      if (item.flags?.isDraft != true) {
        throw const EwsException(MailProblemCode.conflict);
      }
      return MailServerDraft(
        message: message,
        copy: MailDraftServerCopy(itemId: item.id, changeKey: item.changeKey),
      );
    });
  }

  @override
  Future<MailResult<MailDraftServerCopy>> createServerDraft(
    MailServerDraftContent content,
    MailOperationLease lease,
  ) async {
    final recipients = [...content.to, ...content.cc, ...content.bcc];
    if (!validEwsAddress(content.sender) ||
        recipients.length > 1000 ||
        recipients.any((address) => !validEwsAddress(address)) ||
        content.wire.length == 0) {
      return _failure(MailProblemCode.invalidInput);
    }
    if ((content.wire.length + 2) ~/ 3 * 4 > limits.maxRequestBytes) {
      return _failure(MailProblemCode.quotaExceeded);
    }
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'CreateItem',
        _soap.createMessage(
          mime: content.wire.bytes,
          sender: content.sender,
          to: content.to.map(MailAddress.new).toList(),
          cc: content.cc.map(MailAddress.new).toList(),
          bcc: content.bcc,
          draft: true,
        ),
        mutation: true,
      );
      final saved = _soap.savedDraft(xml);
      return MailDraftServerCopy(
        itemId: saved.id,
        changeKey: saved.changeKey,
        fingerprint: content.fingerprint,
      );
    });
  }

  @override
  Future<MailResult<bool>> removeServerDraft(
    MailDraftServerCopy copy,
    MailOperationLease lease,
  ) => _run(lease, (client, operation) async {
    final item = (await _items(client, operation, [
      copy.itemId,
    ], allowMissing: true)).single;
    // Exchange does not check the change key of a deletion itself.
    if (item == null ||
        item.changeKey != copy.changeKey ||
        item.flags?.isDraft != true) {
      return false;
    }
    final xml = await operation.post(
      client,
      'DeleteItem',
      _soap.deleteItem(item.id, item.changeKey),
      mutation: true,
    );
    _soap.mutation(xml, 'DeleteItem');
    return true;
  });

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'CreateFolder',
        _soap.createFolder(trimmed, parentFolderId: parentId),
        mutation: true,
      );
      final created = _soap.createdFolder(xml);
      return MailMailbox(
        id: MailMailboxId(created.id, account: account),
        displayName: trimmed,
      );
    });
  }

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async {
    final trimmed = displayName.trim();
    if (!_mailboxValid(mailbox) ||
        trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, operation) async {
      final getXml = await operation.post(
        client,
        'GetFolder',
        _soap.getFolder(mailbox.value),
      );
      final current = _soap.folders(getXml, 'GetFolder').folders.singleOrNull;
      if (current == null) throw const EwsException(MailProblemCode.conflict);
      final xml = await operation.post(
        client,
        'UpdateFolder',
        _soap.renameFolder(current.id, current.changeKey, trimmed),
        mutation: true,
      );
      _soap.folderMutation(xml, 'UpdateFolder');
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox)) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'DeleteFolder',
        _soap.deleteFolder(mailbox.value),
        mutation: true,
      );
      _soap.folderMutation(xml, 'DeleteFolder');
      return MailUnit.value;
    });
  }

  Future<String> _oofMailboxAddress(
    EwsHttpClient client,
    _Operation operation,
  ) async {
    final explicit = configuration.mailboxAddress?.trim();
    if (explicit != null && explicit.contains('@')) return explicit;
    final user = configuration.username.trim();
    if (user.contains('@')) return user;
    final query = user.contains(r'\') ? user.split(r'\').last.trim() : user;
    if (query.isNotEmpty) {
      final xml = await operation.post(
        client,
        'ResolveNames',
        _soap.resolveNames(query),
      );
      final resolved = _soap.resolvedNames(xml);
      for (final contact in resolved) {
        final email = contact.fields[EwsContactField.email1]?.trim();
        if (email != null && email.contains('@')) return email;
      }
    }
    throw const EwsException(MailProblemCode.invalidInput);
  }

  @override
  Future<MailResult<MailOofSettings>> getOutOfOffice({
    bool html = false,
    required MailOperationLease lease,
  }) => _run(lease, (client, operation) async {
    final address = await _oofMailboxAddress(client, operation);
    final xml = await operation.post(
      client,
      'GetUserOofSettings',
      _soap.getUserOofSettings(address),
    );
    return _soap.oofSettings(xml);
  });

  @override
  Future<MailResult<MailUnit>> setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  }) async {
    if (settings.state == MailOofState.scheduled &&
        (settings.startTime == null ||
            settings.endTime == null ||
            !settings.endTime!.isAfter(settings.startTime!))) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, operation) async {
      final address = await _oofMailboxAddress(client, operation);
      final xml = await operation.post(
        client,
        'SetUserOofSettings',
        _soap.setUserOofSettings(address, settings),
        mutation: true,
      );
      _soap.setOofAck(xml);
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<String?>> respondToMeetingMessage(
    MailRemoteIdentity message,
    EwsMeetingResponse response, {
    required MailOperationLease lease,
  }) async {
    if (!_identityValid(message)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final id = (message as MailOpaqueIdentity).value;
    return _run(lease, (client, operation) async {
      final item = (await _items(client, operation, [
        id,
      ], allowMissing: true)).single;
      if (item == null) throw const EwsException(MailProblemCode.conflict);
      final xml = await operation.post(
        client,
        'CreateItem',
        _soap.respondToMeetingInvite(item.id, item.changeKey, response),
        mutation: true,
      );
      _soap.meetingResponseResult(xml);
      return null;
    });
  }

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    if (!_mailboxValid(mailbox)) {
      return _failure(MailProblemCode.invalidInput);
    }
    final minutes = (heartbeatSeconds / 60).ceil().clamp(1, 4);
    final effectiveTimeout = Duration(seconds: minutes * 60 + 20);
    return _run(lease, (client, operation) async {
      final subXml = await operation.post(
        client,
        'Subscribe',
        _soap.subscribeStreaming(mailbox.value),
      );
      final subId = _soap.subscriptionId(subXml);
      try {
        final eventsXml = await operation.post(
          client,
          'GetStreamingEvents',
          _soap.getStreamingEvents(subId, connectionTimeoutMinutes: minutes),
        );
        final parsed = _soap.streamingEvents(eventsXml);
        return (
          hasChanges: parsed.hasChanges,
          changedFolderIds: parsed.changedFolderIds.isEmpty && parsed.hasChanges
              ? [mailbox.value]
              : parsed.changedFolderIds,
          recommendedHeartbeatSeconds: minutes * 60,
        );
      } finally {
        // Best-effort cleanup so Exchange releases the streaming subscription.
        if (lease.isCurrent && !operation.stopped) {
          try {
            await client.post('Unsubscribe', _soap.unsubscribe(subId));
          } on Object {
            // Ignore cleanup errors on already-closed connections.
          }
        }
      }
    }, timeoutOverride: effectiveTimeout);
  }

  @override
  Future<MailResult<List<MailServerRule>>> listInboxRules({
    required MailOperationLease lease,
  }) => _run(lease, (client, operation) async {
    final xml = await operation.post(
      client,
      'GetInboxRules',
      _soap.getInboxRules(mailboxAddress: configuration.mailboxAddress),
    );
    return _soap.inboxRules(xml);
  });

  @override
  Future<MailResult<MailServerRule>> createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) async {
    final name = rule.displayName.trim();
    if (name.isEmpty ||
        name.length > 255 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return _failure(MailProblemCode.invalidInput);
    }
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'UpdateInboxRules',
        _soap.createInboxRule(
          rule,
          mailboxAddress: configuration.mailboxAddress,
        ),
        mutation: true,
      );
      _soap.updateInboxRulesAck(xml);
      final listed = await operation.post(
        client,
        'GetInboxRules',
        _soap.getInboxRules(mailboxAddress: configuration.mailboxAddress),
      );
      final rules = _soap.inboxRules(listed);
      return rules.where((r) => r.displayName == name).firstOrNull ?? rule;
    });
  }

  @override
  Future<MailResult<MailUnit>> deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) async {
    if (!_validId(ruleId)) return _failure(MailProblemCode.invalidInput);
    return _run(lease, (client, operation) async {
      final xml = await operation.post(
        client,
        'UpdateInboxRules',
        _soap.deleteInboxRule(
          ruleId,
          mailboxAddress: configuration.mailboxAddress,
        ),
        mutation: true,
      );
      _soap.updateInboxRulesAck(xml);
      return MailUnit.value;
    });
  }

  @override
  Future<MailResult<List<MailMailbox>>> listPublicFolders({
    String? parentFolderId,
    required MailOperationLease lease,
  }) => _run(lease, (client, operation) async {
    final result = <MailMailbox>[];
    var offset = 0;
    while (result.length < limits.maxMailboxes) {
      final xml = await operation.post(
        client,
        'FindFolder',
        _soap.findPublicFolders(
          parentFolderId: parentFolderId,
          offset: offset,
          limit: limits.maxPageSize,
        ),
      );
      final page = _soap.folders(xml, 'FindFolder');
      for (final folder in page.folders) {
        result.add(
          MailMailbox(
            id: MailMailboxId(folder.id, account: account),
            displayName: folder.displayName,
            totalCount: folder.totalCount,
          ),
        );
      }
      if (page.lastPage || page.nextOffset == null) break;
      offset = page.nextOffset!;
    }
    return List.unmodifiable(result);
  });

  @override
  Future<MailResult<MailHeaderPage>> fetchPublicFolderHeaders(
    MailMailboxId folder, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) => fetchHeaders(folder, cursor: cursor, limit: limit, lease: lease);
}
