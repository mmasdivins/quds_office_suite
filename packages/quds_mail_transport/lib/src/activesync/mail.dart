import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import '../ews/calendar.dart';
import '../ews/configuration.dart';
import 'client.dart';
import 'wbxml.dart';

final class ActiveSyncMailProvider
    implements
        MailEwsProvider,
        MailFlagObserver,
        MailMembershipObserver,
        MailMutationReceiptProvider,
        MailServerDraftProvider,
        MailFolderPushProvider,
        MailOofProvider,
        MailFolderManagementProvider,
        MailMeetingResponder,
        MailSmartComposeProvider,
        MailProviderSearch {
  ActiveSyncMailProvider(this.transport, this.codec);

  final EasTransport transport;
  final MailCodec codec;
  String? _deletedFolderId;
  String? _draftsFolderId;

  @override
  MailAccountId get account => transport.configuration.account;

  @override
  Set<MailProviderSearchField> get searchFields => const {
    MailProviderSearchField.body,
    MailProviderSearchField.subject,
    MailProviderSearchField.any,
  };

  @override
  Future<MailResult<MailCapabilities>> capabilities(MailOperationLease lease) =>
      easMailResult(() async {
        lease.checkCurrent();
        if (lease.account != account) {
          throw const EasException(MailProblemCode.invalidInput);
        }
        return MailCapabilities([
          MailCapability.mail,
          MailCapability.folders,
          MailCapability.calendar,
          MailCapability.contacts,
          MailCapability.search,
          MailCapability.move,
          MailCapability.delete,
          MailCapability.send,
        ]);
      });

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) => easMailResult(
    () => transport.run(lease, (session) async {
      final folders = await session.folders();
      for (final folder in folders) {
        if (folder.type == 3) _draftsFolderId = folder.id;
        if (folder.type == 4) _deletedFolderId = folder.id;
      }
      final result = <MailMailbox>[
        for (final folder in folders)
          if (const {1, 2, 3, 4, 5, 6, 12}.contains(folder.type))
            MailMailbox(
              id: MailMailboxId(folder.id, account: account),
              displayName: folder.name,
              isInbox: folder.type == 2,
            ),
      ];
      result.sort((a, b) {
        if (a.isInbox != b.isInbox) return a.isInbox ? -1 : 1;
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
      });
      return result;
    }),
  );

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) => easMailResult(() async {
    if (mailbox.account != account ||
        (cursor != null && cursor.mailbox != mailbox) ||
        limit < 1 ||
        limit > transport.limits.maxPageSize) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final page = await session.sync(
        mailbox.value,
        cursor?.value,
        limit.clamp(1, 100),
        headersOnly: true,
      );
      final messages = <MailHeaderRecord>[];
      for (final item in page.changes) {
        if (item.data case final node?) {
          messages.add(_parseHeader(mailbox.value, item.id, node));
        }
      }
      return MailHeaderPage(
        messages: messages,
        next: page.more ? MailCursor(mailbox: mailbox, value: page.key) : null,
      );
    });
  });

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(identity);
    budget.validate();
    return transport.run(
      lease,
      (session) => _fetchMessageInSession(
        session,
        identity,
        folder,
        serverId,
        budget,
        lease,
      ),
    );
  });

  Future<MailMessage> _fetchMessageInSession(
    EasSession session,
    MailRemoteIdentity identity,
    String folder,
    String serverId,
    MailReadBudget budget,
    MailOperationLease lease,
  ) async {
    final root = await session.command(
      'ItemOperations',
      EasElement(0x1405, [
        EasElement(0x1406, [
          EasElement.value(0x1407, 'Mailbox'),
          EasElement.value(0x12, folder),
          EasElement.value(0x0d, serverId),
          EasElement(0x1408, [
            EasElement.value(0x22, '2'),
            EasElement(0x1105, [
              EasElement.value(0x1106, '4'),
              EasElement.value(0x1107, budget.maxRawBytes.toString()),
              EasElement.value(0x1108, '1'),
            ]),
          ]),
        ]),
      ]),
    );
    EasSession.checkStatus(root?.text(0x140d));
    final result = root?.child(0x140e)?.child(0x1406);
    final itemStatus = result?.text(0x140d);
    if (itemStatus == '8') {
      throw const EasException(MailProblemCode.conflict);
    }
    EasSession.checkStatus(itemStatus);
    if (result?.text(0x12) != folder || result?.text(0x0d) != serverId) {
      throw const EasException(MailProblemCode.providerFailure);
    }
    final props = result?.child(0x140b);
    final content = props?.child(0x110a);
    if (content?.text(0x110d) == '1') {
      throw const EasException(MailProblemCode.quotaExceeded);
    }
    final bodyType = content?.text(0x1106);
    final mime = content?.child(0x110b)?.content;
    if (bodyType == '4' && mime != null) {
      final parsed = codec.parse(
        mime,
        budget: budget,
        cancellation: lease.cancellation,
      );
      lease.checkCurrent();
      final message = parsed.message;
      if (parsed.status != MailParseStatus.complete || message == null) {
        throw const EasException(MailProblemCode.providerFailure);
      }
      return MailMessage(
        raw: message.raw,
        envelope: message.envelope,
        body: message.body,
        attachments: message.attachments,
        localId: MailMessageId((identity as MailOpaqueIdentity).value),
        remoteIdentity: identity,
      );
    }
    if (props != null && (bodyType == '1' || bodyType == '2') && mime != null) {
      final text = utf8.decode(mime, allowMalformed: true);
      final header = _parseHeader(folder, serverId, props);
      return MailMessage(
        raw: MailBytes(Uint8List.fromList(mime)),
        envelope: header.envelope,
        body: MailBody(
          html: bodyType == '2' ? text : null,
          plainText: bodyType == '1' ? text : null,
        ),
        localId: MailMessageId((identity as MailOpaqueIdentity).value),
        remoteIdentity: identity,
      );
    }
    throw const EasException(MailProblemCode.unsupported);
  }

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) => easMailResult(() async {
    if (mailbox.account != account ||
        (cursor != null && cursor.mailbox != mailbox) ||
        limit < 1 ||
        limit > transport.limits.maxPageSize) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      EasPage page;
      var reset = false;
      try {
        page = await session.sync(
          mailbox.value,
          cursor?.value,
          limit.clamp(1, 100),
          headersOnly: true,
        );
      } on EasException catch (error) {
        if (cursor == null || error.code != MailProblemCode.conflict) rethrow;
        reset = true;
        page = await session.sync(
          mailbox.value,
          null,
          limit.clamp(1, 100),
          headersOnly: true,
        );
      }
      final upserts = <MailHeaderRecord>[];
      final tombstones = <MailRemoteIdentity>[];
      for (final item in page.changes) {
        if (item.data case final node?) {
          upserts.add(_parseHeader(mailbox.value, item.id, node));
        } else {
          tombstones.add(_opaqueIdentity(mailbox.value, item.id));
        }
      }
      return MailSyncPage(
        mailbox: mailbox,
        upserts: upserts,
        tombstones: tombstones,
        next: MailCursor(mailbox: mailbox, value: page.key),
        hasMore: page.more,
        resetRequired: reset,
      );
    });
  });

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async {
    final result = await applyWithReceipt(operation, lease);
    return switch (result) {
      MailSuccess() => const MailSuccess(MailUnit.value),
      MailFailure(:final problem) => MailFailure(problem),
    };
  }

  @override
  Future<MailResult<MailMutationReceipt>> applyWithReceipt(
    MailOperation operation,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(operation.message);
    if (operation is MailArchive) {
      throw const EasException(MailProblemCode.unsupported);
    }
    if (operation is MailMove &&
        (operation.destination.account != account ||
            operation.destination.value == folder)) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      switch (operation) {
        case MailSetRead(:final read):
          await session.mutateCollection(
            folder,
            EasElement(0x08, [
              EasElement.value(0x0d, serverId),
              EasElement(0x1d, [EasElement.value(0x215, read ? '1' : '0')]),
            ]),
          );
          return const MailMutationReceipt();
        case MailSetFlagged(:final flagged):
          final flagNode = flagged
              ? EasElement(0x23a, [EasElement.value(0x23b, '2')])
              : const EasElement(0x23a);
          await session.mutateCollection(
            folder,
            EasElement(0x08, [
              EasElement.value(0x0d, serverId),
              EasElement(0x1d, [flagNode]),
            ]),
          );
          return const MailMutationReceipt();
        case MailMove(:final destination):
          final dstId = await session.moveItem(
            sourceFolder: folder,
            sourceId: serverId,
            destinationFolder: destination.value,
          );
          if (dstId != null && dstId.isNotEmpty) {
            final destIdentity = _opaqueIdentity(destination.value, dstId);
            return MailMutationReceipt(
              identityTransition: MailMoveIdentityTransition(
                operationId: operation.id,
                source: operation.message,
                sourceMailbox: MailMailboxId(folder, account: account),
                destination: destIdentity,
                destinationMailbox: destination,
                destinationMessageId: MailMessageId(destIdentity.value),
              ),
            );
          }
          return const MailMutationReceipt();
        case MailDelete():
          await session.mutateCollection(
            folder,
            EasElement(0x09, [EasElement.value(0x0d, serverId)]),
            deletesAsMoves: true,
          );
          return const MailMutationReceipt();
        case MailArchive():
          throw const EasException(MailProblemCode.unsupported);
      }
    });
  });

  Future<String> _resolveDraftsFolder(EasSession session) async {
    if (_draftsFolderId case final id?) return id;
    final folders = await session.folders();
    for (final folder in folders) {
      if (folder.type == 3) _draftsFolderId = folder.id;
      if (folder.type == 4) _deletedFolderId = folder.id;
    }
    if (_draftsFolderId case final id?) return id;
    throw const EasException(MailProblemCode.unsupported);
  }

  @override
  Future<MailResult<MailServerDraft>> loadServerDraft(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(identity);
    budget.validate();
    final opaque = identity as MailOpaqueIdentity;
    return transport.run(lease, (session) async {
      final draftsFolder = await _resolveDraftsFolder(session);
      if (folder != draftsFolder) {
        throw const EasException(MailProblemCode.conflict);
      }
      final message = await _fetchMessageInSession(
        session,
        identity,
        folder,
        serverId,
        budget,
        lease,
      );
      final changeKey = sha256.convert(message.raw.bytes).toString();
      return MailServerDraft(
        message: message,
        copy: MailDraftServerCopy(itemId: opaque.value, changeKey: changeKey),
      );
    });
  });

  @override
  Future<MailResult<MailDraftServerCopy>> createServerDraft(
    MailServerDraftContent content,
    MailOperationLease lease,
  ) => easMailResult(() async {
    if (content.wire.length == 0) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final parsed = codec.parse(
      content.wire.bytes,
      cancellation: lease.cancellation,
    );
    lease.checkCurrent();
    final message = parsed.message;
    if (parsed.status != MailParseStatus.complete || message == null) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final clientId = sha256
        .convert([...content.wire.bytes, ...utf8.encode(content.fingerprint)])
        .toString()
        .substring(0, 32);
    final isHtml = message.body.html != null && message.body.html!.isNotEmpty;
    final bodyText = isHtml
        ? message.body.html!
        : (message.body.plainText ?? '');
    return transport.run(lease, (session) async {
      final draftsFolder = await _resolveDraftsFolder(session);
      final fields = <EasElement>[
        if (content.sender.isNotEmpty) EasElement.value(0x218, content.sender),
        if (content.to.isNotEmpty)
          EasElement.value(0x216, content.to.join(', ')),
        if (content.cc.isNotEmpty)
          EasElement.value(0x217, content.cc.join(', ')),
        EasElement.value(0x214, message.envelope.subject),
        EasElement.value(0x215, '1'),
        EasElement(0x110a, [
          EasElement.value(0x1106, isHtml ? '2' : '1'),
          EasElement.value(0x110b, bodyText),
        ]),
      ];
      final ({String syncKey, String? serverId}) created;
      try {
        created = await session.mutateCollection(
          draftsFolder,
          EasElement(0x07, [
            EasElement.value(0x0c, clientId),
            EasElement(0x1d, fields),
          ]),
        );
      } on EasException catch (error) {
        // Older EAS <16.0 servers reject Sync Add on Email/Drafts collections.
        if (error.code == MailProblemCode.providerFailure) {
          throw const EasException(MailProblemCode.unsupported);
        }
        rethrow;
      }
      final serverId = created.serverId;
      if (serverId == null || serverId.isEmpty) {
        throw const EasException(MailProblemCode.providerFailure);
      }
      final remote = _opaqueIdentity(draftsFolder, serverId);
      final changeKey = sha256.convert(content.wire.bytes).toString();
      return MailDraftServerCopy(
        itemId: remote.value,
        changeKey: changeKey,
        fingerprint: content.fingerprint,
      );
    });
  });

  @override
  Future<MailResult<bool>> removeServerDraft(
    MailDraftServerCopy copy,
    MailOperationLease lease,
  ) => easMailResult(() async {
    final identity = MailOpaqueIdentity(
      provider: MailProviderKind.ews,
      account: account,
      value: copy.itemId,
    );
    final (folder, serverId) = _decodeIdentity(identity);
    return transport.run(lease, (session) async {
      final draftsFolder = await _resolveDraftsFolder(session);
      if (folder != draftsFolder) return false;
      final MailMessage current;
      try {
        current = await _fetchMessageInSession(
          session,
          identity,
          folder,
          serverId,
          const MailReadBudget(),
          lease,
        );
      } on EasException catch (error) {
        if (error.code == MailProblemCode.conflict) return false;
        rethrow;
      }
      final currentKey = sha256.convert(current.raw.bytes).toString();
      if (currentKey != copy.changeKey) return false;
      await session.mutateCollection(
        draftsFolder,
        EasElement(0x09, [EasElement.value(0x0d, serverId)]),
        deletesAsMoves: true,
      );
      return true;
    });
  });

  /// Holds an ActiveSync Ping push wait on [folders].
  Future<MailResult<EasPingResult>> pingFolders(
    List<EasPingFolder> folders, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) => easMailResult(
    () => transport.run(
      lease,
      (session) => session.ping(folders, heartbeatSeconds: heartbeatSeconds),
      timeout: Duration(seconds: heartbeatSeconds + 30),
      exclusive: false,
    ),
  );

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async {
    if (mailbox.account != account) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    final result = await pingFolders(
      [(id: mailbox.value, itemClass: 'Email')],
      heartbeatSeconds: heartbeatSeconds,
      lease: lease,
    );
    return switch (result) {
      MailSuccess(:final value) => MailSuccess((
        hasChanges: value.status == 2 || value.status == 7,
        changedFolderIds: value.changedFolderIds,
        recommendedHeartbeatSeconds: value.heartbeatSeconds,
      )),
      MailFailure(:final problem) => MailFailure(problem),
    };
  }

  /// Creates a mail folder (FolderType 12 by default) via FolderCreate.
  Future<MailResult<MailMailbox>> createFolder({
    required String displayName,
    String parentId = '0',
    int type = 12,
    required MailOperationLease lease,
  }) => easMailResult(
    () => transport.run(lease, (session) async {
      final id = await session.createFolder(
        parentId: parentId,
        displayName: displayName,
        type: type,
      );
      return MailMailbox(
        id: MailMailboxId(id, account: account),
        displayName: displayName.trim(),
      );
    }),
  );

  /// Renames or moves a user-created mail folder via FolderUpdate.
  Future<MailResult<MailUnit>> updateFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) => easMailResult(() async {
    if (mailbox.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(
      lease,
      (session) => session.updateFolder(
        serverId: mailbox.value,
        parentId: parentId,
        displayName: displayName,
      ),
    );
    return MailUnit.value;
  });

  /// Deletes a user-created mail folder via FolderDelete.
  Future<MailResult<MailUnit>> deleteFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) => easMailResult(() async {
    if (mailbox.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    await transport.run(
      lease,
      (session) => session.deleteFolder(serverId: mailbox.value),
    );
    return MailUnit.value;
  });

  /// Fetches an attachment via ItemOperations using its AirSyncBase FileReference.
  Future<MailResult<({Uint8List bytes, String? contentType})>> fetchAttachment(
    String fileReference, {
    int? maxBytes,
    required MailOperationLease lease,
  }) => easMailResult(
    () => transport.run(
      lease,
      (session) => session.fetchAttachment(fileReference, maxBytes: maxBytes),
    ),
  );

  /// Sends a bandwidth-saving SmartReply or SmartForward referencing [source].
  @override
  Future<MailSubmissionResult> sendSmartReplyOrForward({
    required bool forward,
    required MailRemoteIdentity source,
    required MailPreparedMessage message,
    required String attemptId,
    required MailOperationLease lease,
    bool replaceMime = false,
  }) async {
    if (lease.account != account || attemptId.isEmpty) {
      return MailSubmissionResult(
        attemptId: attemptId.isEmpty ? 'invalid' : attemptId,
        outcome: MailSubmissionOutcome.rejected,
        problem: const MailProblem(MailProblemCode.invalidInput),
      );
    }
    final result = await easMailResult<MailUnit>(() async {
      final (sourceFolder, sourceItem) = _decodeIdentity(source);
      final cleaned = attemptId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
      final clientId = cleaned.isEmpty ? 'crispoffice' : cleaned;
      final boundedId = clientId.length > 40
          ? clientId.substring(0, 40)
          : clientId;
      await transport.run(
        lease,
        (session) => session.sendSmartCompose(
          forward: forward,
          clientId: boundedId,
          sourceFolderId: sourceFolder,
          sourceItemId: sourceItem,
          mime: message.wire.copyBytes(),
          replaceMime: replaceMime,
        ),
      );
      return MailUnit.value;
    });
    return switch (result) {
      MailSuccess() => MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.accepted,
        sentCopySaved: true,
      ),
      MailFailure(:final problem) => MailSubmissionResult(
        attemptId: attemptId,
        outcome: problem.mutationMayHaveOccurred == true
            ? MailSubmissionOutcome.uncertain
            : MailSubmissionOutcome.rejected,
        problem: problem,
      ),
    };
  }

  /// Reads mailbox Out-of-Office (OOF) settings via Settings.
  Future<MailResult<EasOofSettings>> readOofSettings({
    bool html = false,
    required MailOperationLease lease,
  }) => easMailResult(
    () =>
        transport.run(lease, (session) => session.readOofSettings(html: html)),
  );

  /// Updates mailbox Out-of-Office (OOF) settings via Settings.
  Future<MailResult<MailUnit>> updateOofSettings(
    EasOofSettings settings, {
    required MailOperationLease lease,
  }) => easMailResult(() async {
    await transport.run(
      lease,
      (session) => session.updateOofSettings(settings),
    );
    return MailUnit.value;
  });

  @override
  Future<MailResult<MailOofSettings>> getOutOfOffice({
    bool html = false,
    required MailOperationLease lease,
  }) async {
    final result = await readOofSettings(html: html, lease: lease);
    return switch (result) {
      MailSuccess(:final value) => MailSuccess((
        state: switch (value.state) {
          1 => MailOofState.enabled,
          2 => MailOofState.scheduled,
          _ => MailOofState.disabled,
        },
        startTime: value.startTime,
        endTime: value.endTime,
        internal: value.internal,
        externalKnown: value.externalKnown,
        externalUnknown: value.externalUnknown,
      )),
      MailFailure(:final problem) => MailFailure(problem),
    };
  }

  @override
  Future<MailResult<MailUnit>> setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  }) => updateOofSettings((
    state: switch (settings.state) {
      MailOofState.disabled => 0,
      MailOofState.enabled => 1,
      MailOofState.scheduled => 2,
    },
    startTime: settings.startTime,
    endTime: settings.endTime,
    internal: settings.internal,
    externalKnown: settings.externalKnown,
    externalUnknown: settings.externalUnknown,
  ), lease: lease);

  @override
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) => createFolder(
    displayName: displayName,
    parentId: parentId,
    type: 12,
    lease: lease,
  );

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) => updateFolder(
    mailbox: mailbox,
    displayName: displayName,
    parentId: parentId,
    lease: lease,
  );

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) => deleteFolder(mailbox: mailbox, lease: lease);

  @override
  Future<MailResult<String?>> respondToMeetingMessage(
    MailRemoteIdentity message,
    EwsMeetingResponse response, {
    required MailOperationLease lease,
  }) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(message);
    final code = switch (response) {
      EwsMeetingResponse.accept => 1,
      EwsMeetingResponse.tentative => 2,
      EwsMeetingResponse.decline => 3,
    };
    return transport.run(
      lease,
      (session) => session.respondToMeeting(
        folderId: folder,
        requestId: serverId,
        userResponse: code,
      ),
    );
  });

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    if (lease.account != account || attemptId.isEmpty) {
      return MailSubmissionResult(
        attemptId: attemptId.isEmpty ? 'invalid' : attemptId,
        outcome: MailSubmissionOutcome.rejected,
        problem: const MailProblem(MailProblemCode.invalidInput),
      );
    }
    final result = await easMailResult<MailUnit>(() async {
      final cleaned = attemptId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
      final clientId = (cleaned.isEmpty ? 'crispoffice' : cleaned);
      final boundedId = clientId.length > 40
          ? clientId.substring(0, 40)
          : clientId;
      await transport.run(lease, (session) async {
        final root = await session.command(
          'SendMail',
          EasElement(0x1505, [
            EasElement.value(0x1511, boundedId),
            const EasElement(0x1508), // SaveInSentItems
            EasElement.opaque(0x1510, message.wire.copyBytes()),
          ]),
          mutation: true,
        );
        if (root != null) {
          final status = root.text(0x1512);
          if (status != null) EasSession.checkStatus(status);
        }
      });
      return MailUnit.value;
    });

    return switch (result) {
      MailSuccess() => MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.accepted,
        sentCopySaved: true,
      ),
      MailFailure(:final problem) => MailSubmissionResult(
        attemptId: attemptId,
        outcome: problem.mutationMayHaveOccurred == true
            ? MailSubmissionOutcome.uncertain
            : MailSubmissionOutcome.rejected,
        problem: problem,
      ),
    };
  }

  @override
  Future<MailResult<MailFlagObservation>> observeFlags(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(identity);
    return transport.run(lease, (session) async {
      final props = await _fetchMetadata(session, folder, serverId);
      if (props == null) {
        return MailFlagObservation.missing(identity: identity);
      }
      final header = _parseHeader(folder, serverId, props);
      return MailFlagObservation.present(
        identity: identity,
        flags: header.flags ?? const MailMessageFlags(),
      );
    });
  });

  @override
  Future<MailResult<MailMembershipObservation>> observeMembership(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) => easMailResult(() async {
    final (folder, serverId) = _decodeIdentity(identity);
    final opaque = identity as MailOpaqueIdentity;
    return transport.run(lease, (session) async {
      final props = await _fetchMetadata(session, folder, serverId);
      if (props == null) {
        return MailMembershipObservation.missing(identity: opaque);
      }
      return MailMembershipObservation.folders(
        identity: opaque,
        mailboxes: [MailMailboxId(folder, account: account)],
        deletionMailbox: _deletedFolderId == null
            ? null
            : MailMailboxId(_deletedFolderId!, account: account),
      );
    });
  });

  Future<EasElement?> _fetchMetadata(
    EasSession session,
    String folder,
    String serverId,
  ) async {
    final root = await session.command(
      'ItemOperations',
      EasElement(0x1405, [
        EasElement(0x1406, [
          EasElement.value(0x1407, 'Mailbox'),
          EasElement.value(0x12, folder),
          EasElement.value(0x0d, serverId),
          EasElement(0x1408, [
            EasElement(0x1105, [
              EasElement.value(0x1106, '1'),
              EasElement.value(0x1107, '0'),
            ]),
          ]),
        ]),
      ]),
    );
    EasSession.checkStatus(root?.text(0x140d));
    final fetch = root?.child(0x140e)?.child(0x1406);
    final status = fetch?.text(0x140d);
    if (status == '8') return null;
    EasSession.checkStatus(status);
    return fetch?.child(0x140b);
  }

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) => easMailResult(() async {
    if (!searchFields.contains(request.field)) {
      throw const EasException(MailProblemCode.unsupported);
    }
    if (!request.isValid || request.mailbox.account != account) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return transport.run(lease, (session) async {
      final queryChildren = <EasElement>[
        EasElement.value(0x10, 'Email'),
        EasElement.value(0x12, request.mailbox.value),
        EasElement.value(0x0f15, request.query.trim()),
        if (request.receivedAfter != null)
          EasElement(0x0f1b, [
            const EasElement(0x20f),
            EasElement.value(0x0f12, _formatIso(request.receivedAfter!)),
          ]),
        if (request.receivedBefore != null)
          EasElement(0x0f1a, [
            const EasElement(0x20f),
            EasElement.value(0x0f12, _formatIso(request.receivedBefore!)),
          ]),
      ];
      final maxEnd = request.maxResults - 1;
      final root = await session.command(
        'Search',
        EasElement(0x0f05, [
          EasElement(0x0f07, [
            EasElement.value(0x0f08, 'Mailbox'),
            EasElement(0x0f09, [EasElement(0x0f13, queryChildren)]),
            EasElement(0x0f0a, [
              const EasElement(0x0f19), // RebuildResults
              EasElement.value(0x0f0b, '0-$maxEnd'),
              EasElement(0x1105, [
                EasElement.value(0x1106, '1'),
                EasElement.value(0x1107, '0'),
              ]),
            ]),
          ]),
        ]),
      );
      final topStatus = root?.text(0x0f0c);
      if (topStatus != null) EasSession.checkStatus(topStatus);
      final store = root?.child(0x0f0d)?.child(0x0f07);
      final storeStatus = store?.text(0x0f0c);
      if (storeStatus != null && storeStatus != '1' && storeStatus != '10') {
        EasSession.checkStatus(storeStatus);
      }
      final messages = <MailHeaderRecord>[];
      final seen = <String>{};
      for (final node in store?.children ?? const <EasElement>[]) {
        if (node.tag != 0x0f0e) continue;
        final colId = node.text(0x12) ?? request.mailbox.value;
        final sid = node.text(0x0d) ?? node.text(0x0f18);
        final props = node.child(0x0f0f);
        if (sid == null || sid.isEmpty || props == null) continue;
        final identityKey = jsonEncode([colId, sid]);
        if (!seen.add(identityKey)) continue;
        messages.add(_parseHeader(colId, sid, props));
        if (messages.length >= request.maxResults) break;
      }
      final total = int.tryParse(store?.text(0x0f10) ?? '');
      final validTotal = total != null && total >= messages.length
          ? total
          : null;
      final hasMore = validTotal != null
          ? validTotal > messages.length
          : messages.length >= request.maxResults;
      return MailProviderSearchResult(
        mailbox: request.mailbox,
        messages: messages,
        hasMore: hasMore,
        totalCount: validTotal,
        countPrecision: validTotal == null
            ? MailSearchCountPrecision.unknown
            : MailSearchCountPrecision.estimate,
      );
    });
  });

  MailOpaqueIdentity _opaqueIdentity(String folder, String serverId) =>
      MailOpaqueIdentity(
        account: account,
        provider: MailProviderKind.ews,
        value: jsonEncode([folder, serverId]),
      );

  (String folder, String serverId) _decodeIdentity(
    MailRemoteIdentity identity,
  ) {
    if (identity is! MailOpaqueIdentity ||
        identity.account != account ||
        identity.provider != MailProviderKind.ews) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    final decoded = jsonDecode(identity.value);
    if (decoded is! List ||
        decoded.length != 2 ||
        decoded[0] is! String ||
        decoded[1] is! String) {
      throw const EasException(MailProblemCode.invalidInput);
    }
    return (
      requiredValue(decoded[0] as String),
      requiredValue(decoded[1] as String),
    );
  }

  MailHeaderRecord _parseHeader(
    String folder,
    String serverId,
    EasElement node,
  ) {
    final remote = _opaqueIdentity(folder, serverId);
    return MailHeaderRecord(
      id: MailMessageId(remote.value),
      remote: remote,
      envelope: MailEnvelope(
        subject: node.text(0x214) ?? '',
        from: _addresses(node.text(0x218)),
        to: _addresses(node.text(0x216)),
        cc: _addresses(node.text(0x217)),
        replyTo: _addresses(node.text(0x219)),
        sentAt: DateTime.tryParse(node.text(0x20f) ?? '')?.toUtc(),
      ),
      flags: node.text(0x215) == null && folder != _draftsFolderId
          ? null
          : MailMessageFlags(
              isRead: node.text(0x215) == '1',
              isFlagged: node.child(0x23a)?.text(0x23b) == '2',
              isDraft: folder == _draftsFolderId,
            ),
    );
  }
}

String _formatIso(DateTime value) {
  final u = value.toUtc();
  String p2(int n) => n.toString().padLeft(2, '0');
  String p4(int n) => n.toString().padLeft(4, '0');
  return '${p4(u.year)}-${p2(u.month)}-${p2(u.day)}T'
      '${p2(u.hour)}:${p2(u.minute)}:${p2(u.second)}.000Z';
}

/// Parses RFC-style ActiveSync address headers while preserving display names
/// and avoiding duplicates when display name equals the email address.
List<MailAddress> _addresses(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final parts = <String>[];
  final current = StringBuffer();
  var inQuotes = false;
  var inAngles = false;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '"' && (i == 0 || raw[i - 1] != r'\')) {
      inQuotes = !inQuotes;
      current.write(ch);
    } else if (!inQuotes && ch == '<') {
      inAngles = true;
      current.write(ch);
    } else if (!inQuotes && ch == '>') {
      inAngles = false;
      current.write(ch);
    } else if (!inQuotes && !inAngles && (ch == ',' || ch == ';')) {
      parts.add(current.toString());
      current.clear();
    } else {
      current.write(ch);
    }
  }
  if (current.isNotEmpty) parts.add(current.toString());

  final result = <MailAddress>[];
  for (final rawPart in parts) {
    final part = rawPart.trim();
    if (part.isEmpty) continue;
    final angleStart = part.lastIndexOf('<');
    final angleEnd = part.lastIndexOf('>');
    if (angleStart >= 0 && angleEnd > angleStart) {
      final email = part.substring(angleStart + 1, angleEnd).trim();
      var name = part.substring(0, angleStart).trim();
      if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) {
        name = name.substring(1, name.length - 1).trim();
      }
      if (email.isNotEmpty) {
        final display =
            name.isEmpty || name.toLowerCase() == email.toLowerCase()
            ? null
            : name;
        result.add(MailAddress(email, displayName: display));
      }
    } else {
      result.add(MailAddress(part));
    }
  }
  return result;
}

MailResult<T> easUnsupported<T>() => const MailFailure(
  MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
);

Future<MailResult<T>> easMailResult<T>(Future<T> Function() action) async {
  try {
    return MailSuccess(await action());
  } on EasException catch (error) {
    return MailFailure(
      MailProblem(
        error.code,
        mutationMayHaveOccurred: error.mutationMayHaveOccurred,
        requiredDeviceInactivityLock: error.requiredDeviceInactivityLock,
      ),
    );
  } on FormatException {
    return const MailFailure(MailProblem(MailProblemCode.providerFailure));
  } on ArgumentError {
    return const MailFailure(MailProblem(MailProblemCode.invalidInput));
  } on MailCancelled catch (error) {
    return MailFailure(
      MailProblem(
        error.reason == MailCancellationReason.user
            ? MailProblemCode.cancelled
            : MailProblemCode.staleOperation,
      ),
    );
  }
}
