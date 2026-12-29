import 'dart:convert';

import 'package:quds_mail_core/quds_mail_core.dart';

import 'studio_mail_attachment.dart';
import 'studio_mail_crypto_keyring.dart';
import 'studio_mail_recipients.dart';
import 'studio_mail_threading.dart';

export 'studio_mail_attachment.dart';

enum StudioMailDraftProblem { recipient, subject, body, sender }

/// The authored sender is frozen with the draft, independently of later edits
/// to account identities. It never changes the account used for authentication.
final class StudioMailSender {
  const StudioMailSender({
    required this.address,
    this.displayName = '',
    this.replyTo = '',
  });

  factory StudioMailSender.fromIdentity(MailSenderIdentity identity) =>
      StudioMailSender(
        address: identity.address,
        displayName: identity.displayName,
        replyTo: identity.replyTo,
      );

  final String address;
  final String displayName;
  final String replyTo;

  bool get isValid => MailSenderIdentity(
    id: 'draft-sender',
    name: 'Draft sender',
    address: address,
    displayName: displayName,
    replyTo: replyTo,
  ).isValid;

  @override
  bool operator ==(Object other) =>
      other is StudioMailSender &&
      address == other.address &&
      displayName == other.displayName &&
      replyTo == other.replyTo;

  @override
  int get hashCode => Object.hash(address, displayName, replyTo);

  @override
  String toString() => 'StudioMailSender(redacted)';
}

/// Immutable submission snapshot, owned by the current Mail session.
final class StudioMailDraft {
  const StudioMailDraft({
    required this.to,
    required this.subject,
    required this.body,
    this.richBody,
    this.format,
    this.cc = '',
    this.bcc = '',
    this.sender,
    this.thread = const StudioMailThread.empty(),
    this.attachments = const StudioMailAttachments.empty(),
    this.signMode = StudioMailCryptoMode.none,
    this.encryptMode = StudioMailCryptoMode.none,
  });

  final String to;
  final String cc;
  final String bcc;
  final String subject;
  final String body;

  /// Optional authored formatting. Both alternatives must describe exactly the
  /// same text; a stale rich snapshot must never be submitted or saved.
  final MailComposeBody? richBody;
  final MailComposeFormat? format;
  final StudioMailSender? sender;
  final StudioMailThread thread;
  final StudioMailAttachments attachments;
  final StudioMailCryptoMode signMode;
  final StudioMailCryptoMode encryptMode;

  bool get isProtected =>
      signMode != StudioMailCryptoMode.none ||
      encryptMode != StudioMailCryptoMode.none;

  static const maxBodyBytes = 1024 * 1024;

  static bool isSupportedAddress(String address) =>
      StudioMailRecipients.isSupportedAddress(address);

  StudioMailRecipients get recipients =>
      StudioMailRecipients.tryParse(to: to, cc: cc, bcc: bcc) ??
      (throw const FormatException('Invalid Studio Mail recipients.'));

  /// Existing unfinished plain drafts keep the repository's save/recovery
  /// limits, which are independent of the stricter submission limit below.
  bool get hasConsistentBody => richBody == null || richBody!.plainText == body;

  /// Submission validation is independent of recipients.
  bool get hasValidBody =>
      body.length <= maxBodyBytes &&
      !body.contains('\u0000') &&
      utf8.encode(body).length <= maxBodyBytes &&
      hasConsistentBody;

  StudioMailDraftProblem? get problem {
    if (sender != null && !sender!.isValid) {
      return StudioMailDraftProblem.sender;
    }
    if (StudioMailRecipients.tryParse(to: to, cc: cc, bcc: bcc) == null) {
      return StudioMailDraftProblem.recipient;
    }
    if (subject.length > 512 || subject.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return StudioMailDraftProblem.subject;
    }
    if (!hasValidBody) {
      return StudioMailDraftProblem.body;
    }
    return null;
  }
}
