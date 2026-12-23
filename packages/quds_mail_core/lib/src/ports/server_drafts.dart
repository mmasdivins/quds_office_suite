import '../model/bytes.dart';
import '../model/identity.dart';
import '../model/message.dart';
import '../model/parse.dart';
import '../model/result.dart';
import '../sync/cancellation.dart';
import '../sync/outbox.dart';

/// One unfinished message for the mailbox's own Drafts folder.
///
/// Recipients are optional and kept apart from [wire], which never has a Bcc
/// header.
final class MailServerDraftContent {
  MailServerDraftContent({
    required this.wire,
    required this.sender,
    List<String> to = const [],
    List<String> cc = const [],
    List<String> bcc = const [],
    this.fingerprint = '',
  }) : to = List.unmodifiable(to),
       cc = List.unmodifiable(cc),
       bcc = List.unmodifiable(bcc);

  final MailBytes wire;
  final String sender;
  final List<String> to;
  final List<String> cc;
  final List<String> bcc;

  /// Copied into the returned [MailDraftServerCopy]; never sent.
  final String fingerprint;
}

/// A draft read from the server together with the version that was read.
final class MailServerDraft {
  const MailServerDraft({required this.message, required this.copy});

  final MailMessage message;
  final MailDraftServerCopy copy;
}

/// Optional access to drafts that other mail programs can continue.
///
/// Saving always creates a new message. An older copy is removed separately,
/// and only while it is still the exact version this program last saw.
abstract interface class MailServerDraftProvider {
  MailAccountId get account;

  /// Fails with [MailProblemCode.conflict] when the message is not a draft.
  Future<MailResult<MailServerDraft>> loadServerDraft(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  });

  /// Stores a draft without sending it.
  Future<MailResult<MailDraftServerCopy>> createServerDraft(
    MailServerDraftContent content,
    MailOperationLease lease,
  );

  /// Moves an unchanged copy to Deleted Items. Returns false, and changes
  /// nothing, when the copy is gone, was sent or was edited elsewhere.
  Future<MailResult<bool>> removeServerDraft(
    MailDraftServerCopy copy,
    MailOperationLease lease,
  );
}
