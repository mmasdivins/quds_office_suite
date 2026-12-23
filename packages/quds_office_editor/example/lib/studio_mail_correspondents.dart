import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';

/// Reads the people of the newest sent and received messages for recipient
/// suggestions. Only headers are requested, and nothing is stored.
Future<List<MailRecentCorrespondent>> loadStudioMailCorrespondents({
  required MailProvider provider,
  required MailAccountSession session,
  MailMailboxId? sent,
  MailMailboxId? inbox,
  int maxSent = 300,
  int maxReceived = 200,
}) async {
  final people = <MailRecentCorrespondent>[];

  Future<void> read(
    MailMailboxId mailbox,
    int maximum,
    Iterable<MailAddress> Function(MailEnvelope envelope) addresses,
  ) async {
    const pageSize = 50;
    MailCursor? cursor;
    for (var read = 0; read < maximum; read += pageSize) {
      final result = await provider.fetchHeaders(
        mailbox,
        cursor: cursor,
        limit: pageSize,
        lease: session.begin(),
      );
      if (result is! MailSuccess<MailHeaderPage>) return;
      final page = result.value;
      for (final header in page.messages) {
        if (header.flags?.isDraft == true) continue;
        for (final address in addresses(header.envelope).take(100)) {
          people.add(MailRecentCorrespondent(address, header.envelope.sentAt));
        }
      }
      cursor = page.next;
      if (cursor == null || page.messages.isEmpty) return;
    }
  }

  try {
    if (sent != null) {
      await read(
        sent,
        maxSent,
        (envelope) => [...envelope.to, ...envelope.cc, ...envelope.bcc],
      );
    }
    if (inbox != null) {
      await read(inbox, maxReceived, (envelope) => envelope.from);
    }
  } on Object {
    // Suggestions are optional. Keep what was read before the failure.
  }
  return people;
}
