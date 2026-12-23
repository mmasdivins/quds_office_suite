import 'bytes.dart';
import 'identity.dart';

/// An observed snapshot of the durable standard message flags.
///
/// All false is an observed empty flag set, not an unknown state. A provider
/// omits the nullable header snapshot when it did not fetch flags. Transient
/// session flags (such as IMAP Recent) and provider keywords are not represented.
final class MailMessageFlags {
  const MailMessageFlags({
    this.isRead = false,
    this.isFlagged = false,
    this.isAnswered = false,
    this.isDraft = false,
    this.isDeleted = false,
  });

  final bool isRead;
  final bool isFlagged;
  final bool isAnswered;
  final bool isDraft;
  final bool isDeleted;

  @override
  bool operator ==(Object other) =>
      other is MailMessageFlags &&
      isRead == other.isRead &&
      isFlagged == other.isFlagged &&
      isAnswered == other.isAnswered &&
      isDraft == other.isDraft &&
      isDeleted == other.isDeleted;

  @override
  int get hashCode =>
      Object.hash(isRead, isFlagged, isAnswered, isDraft, isDeleted);
}

/// A decoded display address; transport validation happens when preparing send.
final class MailAddress {
  const MailAddress(this.address, {this.displayName});
  final String address;
  final String? displayName;
}

/// Header projection. This is deliberately separate from the SMTP envelope.
final class MailEnvelope {
  MailEnvelope({
    this.subject = '',
    List<MailAddress> from = const [],
    List<MailAddress> to = const [],
    List<MailAddress> cc = const [],
    List<MailAddress> bcc = const [],
    List<MailAddress> replyTo = const [],
    this.sentAt,
    this.messageId,
    this.inReplyTo,
    List<String> references = const [],
  }) : from = List.unmodifiable(from),
       to = List.unmodifiable(to),
       cc = List.unmodifiable(cc),
       bcc = List.unmodifiable(bcc),
       replyTo = List.unmodifiable(replyTo),
       references = List.unmodifiable(references);

  final String subject;
  final List<MailAddress> from;
  final List<MailAddress> to;
  final List<MailAddress> cc;
  final List<MailAddress> bcc;
  final List<MailAddress> replyTo;
  final DateTime? sentAt;
  final String? messageId;
  final String? inReplyTo;
  final List<String> references;
}

/// Selected MIME alternatives. HTML is untrusted until a renderer sanitizes it.
final class MailBody {
  const MailBody({
    this.plainText,
    this.html,
    this.plainPartPath,
    this.htmlPartPath,
    this.rtfHtml,
    this.rtfPartPath,
  });
  final String? plainText;
  final String? html;
  final String? plainPartPath;
  final String? htmlPartPath;

  /// Bounded and inert HTML projected from an RTF body alternative.
  /// The original RTF bytes remain available only in the raw message.
  final String? rtfHtml;
  final String? rtfPartPath;
}

/// A bounded decoded attachment snapshot, never a writable path to its source.
final class MailAttachment {
  const MailAttachment({
    required this.partPath,
    required this.mediaType,
    required this.displayName,
    required this.content,
    this.contentId,
    this.declaredSize,
    this.inline = false,
  });
  final String partPath;
  final String mediaType;
  final String displayName;
  final MailBytes content;
  final String? contentId;
  final int? declaredSize;
  final bool inline;
  int get observedSize => content.length;
}

/// Cryptographic envelope classification observed in a MIME message.
///
/// Inspection classifies the wire MIME structure honestly without claiming
/// cryptographic signature verification or key trust (which require a dedicated
/// key/certificate store and verification pass).
enum MailCryptoKind {
  none,
  smimeSigned,
  smimeEncrypted,
  pgpMimeSigned,
  pgpMimeEncrypted,
  pgpInlineSigned,
  pgpInlineEncrypted,
}

/// Cryptographic metadata observed during bounded MIME inspection.
final class MailCryptoStatus {
  const MailCryptoStatus({
    this.kind = MailCryptoKind.none,
    this.verified = false,
    this.protocol,
    this.micalg,
    this.partPath,
    this.signerIdentity,
    this.keyId,
    this.algorithm,
    this.details,
  });

  static const none = MailCryptoStatus();

  final MailCryptoKind kind;

  /// Always `false` for pure MIME structure inspection until a cryptographic
  /// verifier validates the signature against a trusted key/certificate store.
  final bool verified;

  /// Observed `protocol` parameter on `multipart/signed` / `multipart/encrypted`.
  final String? protocol;

  /// Observed `micalg` parameter on `multipart/signed` (e.g. `sha-256`).
  final String? micalg;

  /// MIME part path where the cryptographic envelope was observed.
  final String? partPath;

  /// Observed signer identity from embedded X.509 certificate CN/email (S/MIME)
  /// or OpenPGP issuer metadata, when present. Never implies CA/WoT trust.
  final String? signerIdentity;

  /// Observed OpenPGP Key ID / fingerprint hex (or certificate identifier).
  final String? keyId;

  /// Observed digest or public-key algorithm (e.g. `SHA-256`, `RSA/SHA-256`).
  final String? algorithm;

  /// Human-readable cryptographic verification or decryption summary.
  final String? details;

  bool get isSigned =>
      kind == MailCryptoKind.smimeSigned ||
      kind == MailCryptoKind.pgpMimeSigned ||
      kind == MailCryptoKind.pgpInlineSigned;

  bool get isEncrypted =>
      kind == MailCryptoKind.smimeEncrypted ||
      kind == MailCryptoKind.pgpMimeEncrypted ||
      kind == MailCryptoKind.pgpInlineEncrypted;
}

final class MailMessage {
  MailMessage({
    required this.raw,
    required this.envelope,
    this.body = const MailBody(),
    List<MailAttachment> attachments = const [],
    this.cryptoStatus = MailCryptoStatus.none,
    this.localId,
    this.remoteIdentity,
  }) : attachments = List.unmodifiable(attachments);

  final MailBytes raw;
  final MailEnvelope envelope;
  final MailBody body;
  final List<MailAttachment> attachments;
  final MailCryptoStatus cryptoStatus;
  final MailMessageId? localId;
  final MailRemoteIdentity? remoteIdentity;
}
