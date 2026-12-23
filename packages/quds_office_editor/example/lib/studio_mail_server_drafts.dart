import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart' show buildMailBodyPresentation;

import 'studio_mail_draft.dart';
import 'studio_mail_draft_store.dart';
import 'studio_mail_recipients.dart';
import 'studio_mail_submission.dart';
import 'studio_mail_threading.dart';

/// Digest of what the user wrote. The sender and delivery format are left out,
/// because the composer fills those in by itself when a draft is opened.
String studioMailDraftFingerprint(StudioMailDraft draft) {
  final rich = draft.richBody;
  return sha256
      .convert(
        utf8.encode(
          jsonEncode([
            draft.to.trim(),
            draft.cc.trim(),
            draft.bcc.trim(),
            draft.subject,
            draft.body.trimRight(),
            if (rich != null && rich.hasFormatting) rich.html else '',
            draft.thread.references ?? '',
            for (final file in draft.attachments.items)
              [file.name, file.mediaType, file.content.sha256],
          ]),
        ),
      )
      .toString();
}

bool isStudioMailDraftBlank(StudioMailDraft draft) =>
    draft.to.trim().isEmpty &&
    draft.cc.trim().isEmpty &&
    draft.bcc.trim().isEmpty &&
    draft.subject.trim().isEmpty &&
    draft.attachments.isEmpty;

/// Whether closing the composer has to save a new copy to the mailbox.
///
/// [opened] is the content the editor showed before the first edit, or null
/// when that is unknown. [fresh] marks a message that was started just now.
bool studioMailDraftNeedsUpload({
  required StudioMailDraft draft,
  required StudioMailDraft? opened,
  required bool fresh,
  required bool syncedWhenOpened,
  required MailDraftServerCopy? copy,
}) {
  final current = studioMailDraftFingerprint(draft);
  final unchanged =
      opened != null && studioMailDraftFingerprint(opened) == current;
  if (copy != null) {
    return copy.fingerprint != current && !(unchanged && syncedWhenOpened);
  }
  if (isStudioMailDraftBlank(draft) &&
      (unchanged || draft.body.trim().isEmpty)) {
    return false;
  }
  return !(unchanged && fresh);
}

/// Returns null when the draft cannot be written as a message yet.
MailServerDraftContent? buildStudioMailServerDraft(
  StudioMailDraft draft,
  String sender,
) {
  try {
    final recipients = StudioMailRecipients.complete(
      to: draft.to,
      cc: draft.cc,
      bcc: draft.bcc,
    );
    return MailServerDraftContent(
      wire: MailBytes(
        utf8.encode(
          buildStudioMailMessage(
            draft,
            sender,
            unfinished: true,
          ).renderMessage(),
        ),
      ),
      sender: draft.sender?.address ?? sender,
      to: recipients.to,
      cc: recipients.cc,
      bcc: recipients.bcc,
      fingerprint: studioMailDraftFingerprint(draft),
    );
  } on Object {
    return null;
  }
}

/// Saves [draft] to the mailbox and links it to the local draft.
///
/// The new copy is created before the previous one is removed, so a failure in
/// between leaves two copies rather than none. A copy that was edited elsewhere
/// is never removed. Throws when no linked copy was saved.
Future<void> saveStudioMailServerDraft({
  required MailServerDraftProvider provider,
  required StudioMailServerDraftStore store,
  required String draftId,
  required StudioMailDraft draft,
  required String sender,
  required MailAccountSession session,
}) async {
  final content = buildStudioMailServerDraft(draft, sender);
  if (content == null) {
    throw const StudioMailDraftStoreException(MailProblemCode.invalidInput);
  }
  final previous = await store.loadServerCopy(draftId);
  final created = await provider.createServerDraft(content, session.begin());
  final copy = switch (created) {
    MailSuccess<MailDraftServerCopy>(:final value) => value,
    MailFailure<MailDraftServerCopy>(:final problem) =>
      throw StudioMailDraftStoreException(problem.code),
  };
  var linked = false;
  try {
    linked = await store.linkServerCopy(draftId, copy);
  } finally {
    // Sent, discarded or not recorded: nothing would ever clean it up later.
    if (!linked) await provider.removeServerDraft(copy, session.begin());
  }
  if (linked && previous != null) {
    await provider.removeServerDraft(previous, session.begin());
  }
}

/// A server draft has parts that the composer cannot show or write back.
bool studioMailServerDraftLosesFormatting(MailMessage message) {
  final html = message.body.html;
  return message.attachments.any((attachment) => attachment.inline) ||
      html != null &&
          RegExp(
            r'<(?:img|table|ul|ol|h[1-6]|hr|object)\b',
            caseSensitive: false,
          ).hasMatch(html);
}

/// Opens a message from the Drafts folder in the composer. Bold, italic and
/// links are kept; pictures become attachments.
///
/// Throws when the text or the attachments cannot be taken over completely.
StudioMailDraft buildStudioMailDraftFromServer(MailMessage message) {
  final envelope = message.envelope;
  final presentation =
      message.body.plainText == null && message.body.html == null
      ? null
      : buildMailBodyPresentation(message.body, preferHtml: true);
  if (presentation?.rejected == true) {
    throw const FormatException('The draft text is unavailable.');
  }
  final text = (presentation?.bodyText ?? '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trimRight();
  MailComposeBody? rich;
  if (presentation != null && presentation.usedHtml) {
    try {
      rich = _richBody(presentation.bodyText.trimRight(), [
        for (final run in presentation.runs)
          (
            start: run.start,
            end: run.end,
            bold: run.bold,
            italic: run.italic,
            link: run.link?.toString(),
          ),
      ]);
    } on FormatException {
      // The text alone is still complete.
    }
    if (rich != null && rich.plainText != text) rich = null;
  }
  String list(List<MailAddress> addresses) =>
      addresses.map((address) => address.address).join(', ');
  return StudioMailDraft(
    to: list(envelope.to),
    cc: list(envelope.cc),
    bcc: list(envelope.bcc),
    subject: envelope.subject,
    body: text,
    richBody: rich,
    format: message.body.html == null
        ? MailComposeFormat.plain
        : MailComposeFormat.html,
    thread: envelope.inReplyTo == null
        ? const StudioMailThread.empty()
        : StudioMailThread.replyTo(
            MailEnvelope(
              messageId: envelope.inReplyTo,
              references: envelope.references,
            ),
          ),
    attachments: message.attachments.isEmpty
        ? const StudioMailAttachments.empty()
        : StudioMailAttachments.forwarded(message.attachments),
  );
}

typedef _Run = ({int start, int end, bool bold, bool italic, String? link});

MailComposeBody _richBody(String text, List<_Run> runs) {
  final ordered = [...runs]..sort((a, b) => a.start.compareTo(b.start));
  final paragraphs = <List<MailComposeRun>>[[]];
  void add(int start, int end, _Run? style) {
    if (start >= end) return;
    final lines = text.substring(start, end).split('\n');
    for (var index = 0; index < lines.length; index++) {
      if (index > 0) paragraphs.add([]);
      if (lines[index].isEmpty) continue;
      final link = style?.link;
      paragraphs.last.add(
        MailComposeRun(
          text: lines[index],
          bold: style?.bold ?? false,
          italic: style?.italic ?? false,
          link: link != null && MailComposeRun.isSupportedLink(link)
              ? link
              : null,
        ),
      );
    }
  }

  var position = 0;
  for (final run in ordered) {
    final start = run.start.clamp(position, text.length);
    final end = run.end.clamp(start, text.length);
    add(position, start, null);
    add(start, end, run);
    position = end;
  }
  add(position, text.length, null);
  return MailComposeBody(
    paragraphs: [
      for (final runs in paragraphs) MailComposeParagraph(runs: runs),
    ],
  );
}
