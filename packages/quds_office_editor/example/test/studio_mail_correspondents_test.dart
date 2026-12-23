import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_office_studio/studio_mail_correspondents.dart';

final _account = MailAccountId(
  'account',
  profile: MailProfileId('profile', hostId: 'host'),
);
final _sent = MailMailboxId('sent', account: _account);
final _inbox = MailMailboxId('inbox', account: _account);

final class _Provider extends Fake implements MailProvider {
  _Provider({this.failAt});
  final int? failAt;
  final requests = <(String, String?)>[];

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async {
    requests.add((mailbox.value, cursor?.value));
    if (requests.length == failAt) {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    }
    final page = int.parse(cursor?.value ?? '0');
    final id = '${mailbox.value}-$page';
    return MailSuccess(
      MailHeaderPage(
        messages: [
          MailHeaderRecord(
            id: MailMessageId(id),
            remote: MailOpaqueIdentity(
              account: _account,
              provider: MailProviderKind.ews,
              value: id,
            ),
            envelope: MailEnvelope(
              from: [MailAddress('from-$id@site.test')],
              to: [MailAddress('to-$id@site.test')],
              cc: [MailAddress('cc-$id@site.test')],
            ),
          ),
        ],
        next: MailCursor(mailbox: mailbox, value: '${page + 1}'),
      ),
    );
  }
}

void main() {
  Future<List<String>> people(_Provider provider) async => [
    for (final person in await loadStudioMailCorrespondents(
      provider: provider,
      session: MailAccountSession(_account),
      sent: _sent,
      inbox: _inbox,
      maxSent: 100,
      maxReceived: 50,
    ))
      person.mailbox.address,
  ];

  test('sent mail gives its recipients and received mail its sender', () async {
    final provider = _Provider();
    expect(await people(provider), [
      'to-sent-0@site.test',
      'cc-sent-0@site.test',
      'to-sent-1@site.test',
      'cc-sent-1@site.test',
      'from-inbox-0@site.test',
    ]);
    expect(provider.requests, [('sent', null), ('sent', '1'), ('inbox', null)]);
  });

  test('a failed page keeps the people already read', () async {
    expect(await people(_Provider(failAt: 2)), [
      'to-sent-0@site.test',
      'cc-sent-0@site.test',
      'from-inbox-0@site.test',
    ]);
  });
}
