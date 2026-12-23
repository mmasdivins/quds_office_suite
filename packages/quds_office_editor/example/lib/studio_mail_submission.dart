import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'studio_mail_draft.dart';
import 'studio_mail_recipients.dart';
import 'studio_mail_rtf.dart';

/// Leaves room for private Bcc headers and the providers' outer base64 request
/// encoding beneath the default 32 MiB cloud request budget.
const studioMailMaxWireBytes = 150 * 1024 * 1024;

/// Constructs ASCII-safe MIME with visible To/Cc and no Bcc header.
/// The caller must use the envelope in [StudioMailDraft.recipients], including
/// hidden recipients, and must not combine SMTP with concurrent Sent filing.
///
/// An [unfinished] message may lack recipients. It is only for a Drafts folder
/// and must never be submitted.
mail.MimeMessage buildStudioMailMessage(
  StudioMailDraft draft,
  String sender, {
  bool unfinished = false,
}) {
  final problem = draft.problem;
  if (problem != null &&
          !(unfinished && problem == StudioMailDraftProblem.recipient) ||
      !StudioMailDraft.isSupportedAddress(sender)) {
    throw const FormatException('Invalid Studio Mail submission.');
  }
  final recipients = unfinished
      ? StudioMailRecipients.complete(
          to: draft.to,
          cc: draft.cc,
          bcc: draft.bcc,
        )
      : draft.recipients;
  final authored = draft.sender;
  // enough_mail inserts a CR into a rune list for each bare newline.
  // Canonicalize first so newline-heavy text is encoded in linear time.
  final wirePlain = draft.body.replaceAll(_wireLineBreak, '\r\n');
  final plainOnly = draft.format == MailComposeFormat.plain;
  final builder = draft.attachments.isNotEmpty
      ? mail.MessageBuilder.prepareMultipartMixedMessage()
      : plainOnly
      ? mail.MessageBuilder(
          text: wirePlain,
          transferEncoding: mail.TransferEncoding.quotedPrintable,
          characterSet: mail.CharacterSet.utf8,
          contentType: mail.ContentTypeHeader.from(
            mail.MediaSubtype.textPlain.mediaType,
            charset: 'utf-8',
          ),
        )
      : mail.MessageBuilder.prepareMultipartAlternativeMessage();
  if (plainOnly) {
    if (draft.attachments.isNotEmpty) {
      builder.addTextPlain(
        wirePlain,
        transferEncoding: mail.TransferEncoding.quotedPrintable,
      );
    }
  } else {
    final body = draft.attachments.isEmpty
        ? builder
        : builder.addPart(mediaSubtype: mail.MediaSubtype.multipartAlternative);
    // Each child's encoding must be set explicitly.
    body.addTextPlain(
      wirePlain,
      transferEncoding: mail.TransferEncoding.quotedPrintable,
    );
    if (draft.format == MailComposeFormat.rtf) {
      body.addText(
        writeStudioMailRtf(draft.body, draft.richBody),
        mediaType: mail.MediaType.fromText('text/rtf'),
        characterSet: mail.CharacterSet.ascii,
        transferEncoding: mail.TransferEncoding.quotedPrintable,
      );
    }
    body.addTextHtml(
      draft.richBody?.html ?? _plainHtml(draft.body),
      transferEncoding: mail.TransferEncoding.quotedPrintable,
    );
  }
  builder
    ..from = <mail.MailAddress>[
      mail.MailAddress(
        authored?.displayName ?? '',
        authored?.address ?? sender,
      ),
    ]
    ..to = [for (final address in recipients.to) mail.MailAddress('', address)]
    ..cc = [for (final address in recipients.cc) mail.MailAddress('', address)]
    ..subject = draft.subject;
  if (authored != null && authored.replyTo.isNotEmpty) {
    builder.setHeader('Reply-To', authored.replyTo);
  }
  for (final attachment in draft.attachments.items) {
    final filename = _rfc2231Filename(attachment.name);
    final disposition = mail.ContentDispositionHeader.attachment(
      size: attachment.length,
    )..parameters['filename*'] = filename;
    final mediaType = mail.MediaType.fromText(attachment.mediaType);
    final part = builder.addBinary(
      attachment.content.bytes,
      mediaType,
      disposition: disposition,
    );
    // Binary text/* files retain their original encoding. No guessed charset
    // and no raw user-provided filename may appear in either MIME header.
    part.contentType = mail.ContentTypeHeader.from(mediaType)
      ..parameters['name*'] = filename;
  }
  if (draft.thread.inReplyTo case final parent?) {
    builder
      ..setHeader('In-Reply-To', parent)
      ..setHeader('References', draft.thread.references);
  }
  final message = builder.buildMimeMessage();
  final wire = message.renderMessage();
  if (wire.length > studioMailMaxWireBytes) {
    throw const StudioMailAttachmentException(
      StudioMailAttachmentProblem.tooLarge,
    );
  }
  return message;
}

final _wireLineBreak = RegExp(r'\r?\n');

String _plainHtml(String text) =>
    '<p>${text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\n', '<br>')}</p>';

String _rfc2231Filename(String name) =>
    "utf-8''${utf8.encode(name).map((byte) => '%${byte.toRadixString(16).padLeft(2, '0').toUpperCase()}').join()}";

/// Factory seam for tests and hosts to inject an explicit SMTP submission
/// transport instead of opening live network sockets.
typedef StudioSmtpSubmissionFactory =
    MailSubmissionProvider Function({
      required MailSmtpConfiguration configuration,
      required MailCredentialStore credentialStore,
    });

/// Ephemeral in-memory credential store scoped to a single SMTP submission.
final class _SmtpSingleSecretStore implements MailCredentialStore {
  _SmtpSingleSecretStore(this._record);

  MailCredentialRecord? _record;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async {
    final record = _record;
    if (record == null || record.reference != reference) {
      return const MailSuccess<MailCredentialRecord?>(null);
    }
    return MailSuccess<MailCredentialRecord?>(record);
  }

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async {
    _record = record;
    return const MailSuccess<MailUnit>(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> delete(MailCredentialReference reference) async {
    if (_record?.reference == reference) _record = null;
    return const MailSuccess<MailUnit>(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async {
    if (_record?.reference.account == account) _record = null;
    return const MailSuccess<MailUnit>(MailUnit.value);
  }

  void clear() {
    _record = null;
  }
}

/// Submits a prepared message over CrispOffice's verified TLS/STARTTLS SMTP
/// transport (`AUTH PLAIN`, `XOAUTH2`, or `OAUTHBEARER`), optionally filing a
/// Sent copy via [client] when [sentMailbox] is provided.
Future<MailSubmissionResult> submitStudioMailSmtpOutbox(
  MailPreparedMessage prepared, {
  required MailSmtpConfiguration configuration,
  required MailCredentialStore credentialStore,
  required String attemptId,
  StudioSmtpSubmissionFactory? smtpFactory,
  mail.MailClient? client,
  mail.Mailbox? sentMailbox,
  bool providerFilesSent = false,
}) async {
  final provider =
      smtpFactory?.call(
        configuration: configuration,
        credentialStore: credentialStore,
      ) ??
      createMailSmtpSubmissionProvider(
        configuration: configuration,
        credentialStore: credentialStore,
      );
  final session = MailAccountSession(configuration.account);
  try {
    final result = await provider.submit(
      prepared,
      attemptId: attemptId,
      lease: session.begin(),
    );
    if (result.outcome != MailSubmissionOutcome.accepted) {
      return result;
    }
    if (providerFilesSent || sentMailbox == null || client == null) {
      return MailSubmissionResult(
        attemptId: result.attemptId,
        outcome: MailSubmissionOutcome.accepted,
        sentCopySaved: providerFilesSent ? null : false,
      );
    }
    bool sentSaved = false;
    try {
      final wire = ascii.decode(prepared.wire.bytes);
      final parsed = mail.MimeMessage.parseFromText(wire);
      await client.appendMessage(
        parsed,
        sentMailbox,
        flags: const [mail.MessageFlags.seen],
      );
      sentSaved = true;
    } on Object {
      sentSaved = false;
    }
    return MailSubmissionResult(
      attemptId: result.attemptId,
      outcome: MailSubmissionOutcome.accepted,
      sentCopySaved: sentSaved,
    );
  } finally {
    session.dispose();
  }
}

/// Builds a [MailSmtpConfiguration] and ephemeral credential store when the
/// outgoing [mail.MailAccount] uses OAuth (`XOAUTH2`) authentication, or when
/// an explicit [smtpConfiguration] is passed.
({MailSmtpConfiguration configuration, _SmtpSingleSecretStore store})?
_oauthSmtpFromAccount(mail.MailAccount account, MailAccountId accountId) {
  final outgoing = account.outgoing;
  final auth = outgoing.authentication;
  if (auth is! mail.OauthAuthentication) return null;
  final accessToken = auth.token.accessToken;
  final userName = auth.userName;
  if (accessToken.isEmpty || userName.isEmpty) return null;
  final config = outgoing.serverConfig;
  final tls = config.socketType == mail.SocketType.ssl
      ? MailTlsMode.implicitTls
      : MailTlsMode.startTls;
  final ref = MailCredentialReference(
    account: accountId,
    key: 'smtp-xoauth2',
  );
  final smtpConfig = MailSmtpConfiguration(
    account: accountId,
    endpoint: MailServerEndpoint(
      host: config.hostname,
      port: config.port,
      tls: tls,
    ),
    username: userName,
    credential: ref,
    authentication: MailImapAuthentication.xoauth2,
  );
  final store = _SmtpSingleSecretStore(
    MailCredentialRecord(
      reference: ref,
      opaqueData: MailBytes(utf8.encode(accessToken)),
    ),
  );
  return (configuration: smtpConfig, store: store);
}

/// Replays frozen ASCII MIME without rebuilding Date, Message-ID, boundaries or
/// attachments. The explicit envelope retains Bcc without adding a wire header.
///
/// When [smtpConfiguration] + [smtpCredentials] are supplied, or when the
/// underlying outgoing account uses OAuth (`XOAUTH2`), submission is routed
/// through [createMailSmtpSubmissionProvider] over verified TLS/STARTTLS.
Future<MailSubmissionResult> submitStudioMailNativeOutbox(
  mail.MailClient client,
  MailPreparedMessage prepared, {
  required String attemptId,
  mail.Mailbox? sentMailbox,
  bool providerFilesSent = false,
  MailSmtpConfiguration? smtpConfiguration,
  MailCredentialStore? smtpCredentials,
  StudioSmtpSubmissionFactory? smtpFactory,
}) async {
  if (smtpConfiguration != null && smtpCredentials != null) {
    return submitStudioMailSmtpOutbox(
      prepared,
      configuration: smtpConfiguration,
      credentialStore: smtpCredentials,
      attemptId: attemptId,
      smtpFactory: smtpFactory,
      client: client,
      sentMailbox: sentMailbox,
      providerFilesSent: providerFilesSent,
    );
  }
  final oauthSmtp = _oauthSmtpFromAccount(client.account, prepared.account);
  if (oauthSmtp != null) {
    try {
      return await submitStudioMailSmtpOutbox(
        prepared,
        configuration: oauthSmtp.configuration,
        credentialStore: oauthSmtp.store,
        attemptId: attemptId,
        smtpFactory: smtpFactory,
        client: client,
        sentMailbox: sentMailbox,
        providerFilesSent: providerFilesSent,
      );
    } finally {
      oauthSmtp.store.clear();
    }
  }
  final mail.MimeMessage message;
  try {
    final wire = ascii.decode(prepared.wire.bytes);
    message = mail.MimeMessage.parseFromText(wire);
    if (message.renderMessage() != wire) throw const FormatException();
  } on Object {
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.rejected,
    );
  }
  try {
    await client.sendMessage(
      message,
      from: mail.MailAddress('', prepared.envelope.sender),
      appendToSent: sentMailbox != null,
      sentMailbox: sentMailbox,
      recipients: [
        for (final address in prepared.envelope.recipients)
          mail.MailAddress('', address),
      ],
    );
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
      sentCopySaved: providerFilesSent ? null : sentMailbox != null,
    );
  } on mail.MailSendPostSubmissionException catch (error) {
    final accepted = identical(error.mailClient, client);
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: accepted
          ? MailSubmissionOutcome.accepted
          : MailSubmissionOutcome.uncertain,
      sentCopySaved: !accepted || providerFilesSent
          ? null
          : sentMailbox != null && error.sentCopyError == null,
    );
  } on Object {
    // The aggregate native API cannot prove whether DATA was accepted after
    // arbitrary connection failures. Do not convert them to safe auto-retries.
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.uncertain,
    );
  }
}
