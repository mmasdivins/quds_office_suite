import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_mail_compose.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_drafts_dialog.dart';
import 'package:quds_office_studio/studio_mail_drafts_strings.dart';
import 'package:quds_office_studio/studio_mail_ews.dart';
import 'package:quds_office_studio/studio_mail_server_drafts.dart';
import 'package:quds_office_studio/studio_mail_strings.dart';
import 'package:quds_office_studio/studio_strings.dart';

import 'support/mail_outbox_store.dart';

const _strings = StudioStrings(StudioLanguage.en);
const _sender = 'reader@example.test';
const _endpoint = 'https://mail.example.test/EWS/Exchange.asmx';

final _identity = StudioMailDraftAccount(
  provider: 'ews',
  endpoint: _endpoint,
  login: jsonEncode(['', _sender]),
  sender: _sender,
);

final class _Item {
  _Item(this.content, this.changeKey);
  MailServerDraftContent content;
  String changeKey;
}

/// The Drafts folder, shared by every connection of one test.
final class _Server {
  final items = <String, _Item>{};
  final removed = <String>[];
  var created = 0;
  var submitted = 0;
  var offline = false;

  String add(MailServerDraftContent content) {
    final id = 'draft-${++created}';
    items[id] = _Item(content, '$id-key');
    return id;
  }

  /// Another mail program saved the draft.
  void edit(String id, String html) {
    final old = items[id]!.content;
    items[id] = _Item(
      MailServerDraftContent(
        wire: _htmlWire(html),
        sender: old.sender,
        to: old.to,
        cc: old.cc,
        bcc: old.bcc,
      ),
      '$id-edited',
    );
  }
}

MailBytes _htmlWire(String html) => MailBytes(
  utf8.encode(
    'From: $_sender\r\nSubject: Edited elsewhere\r\nMIME-Version: 1.0\r\n'
    'Content-Type: text/html; charset=utf-8\r\n\r\n$html\r\n',
  ),
);

final class _Provider extends Fake
    implements MailEwsProvider, MailServerDraftProvider {
  _Provider(this.configuration, this.server);
  final MailEwsConfiguration configuration;
  final _Server server;

  @override
  MailAccountId get account => configuration.account;

  MailOpaqueIdentity _remote(String id) => MailOpaqueIdentity(
    account: account,
    provider: MailProviderKind.ews,
    value: id,
  );

  MailMessage _message(String id) {
    final content = server.items[id]!.content;
    final parsed = const QudsMimeCodec().parse(content.wire.bytes).message!;
    List<MailAddress> addresses(List<String> values) =>
        values.map(MailAddress.new).toList();
    return MailMessage(
      raw: parsed.raw,
      envelope: MailEnvelope(
        subject: parsed.envelope.subject,
        from: parsed.envelope.from,
        to: addresses(content.to),
        cc: addresses(content.cc),
        bcc: addresses(content.bcc),
      ),
      body: parsed.body,
      attachments: parsed.attachments,
      remoteIdentity: _remote(id),
      localId: MailMessageId(id),
    );
  }

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => MailSuccess(
    MailCapabilities(const [
      MailCapability.mail,
      MailCapability.folders,
      MailCapability.send,
    ]),
  );

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => MailSuccess([
    MailMailbox(
      id: MailMailboxId('drafts', account: account),
      displayName: 'Drafts',
    ),
  ]);

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => MailSuccess(
    MailHeaderPage(
      messages: [
        for (final id in server.items.keys)
          MailHeaderRecord(
            id: MailMessageId(id),
            remote: _remote(id),
            envelope: _message(id).envelope,
            flags: const MailMessageFlags(isRead: true, isDraft: true),
          ),
      ],
    ),
  );

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => MailSuccess(_message((identity as MailOpaqueIdentity).value));

  @override
  Future<MailResult<MailServerDraft>> loadServerDraft(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async {
    final id = (identity as MailOpaqueIdentity).value;
    return MailSuccess(
      MailServerDraft(
        message: _message(id),
        copy: MailDraftServerCopy(
          itemId: id,
          changeKey: server.items[id]!.changeKey,
        ),
      ),
    );
  }

  @override
  Future<MailResult<MailDraftServerCopy>> createServerDraft(
    MailServerDraftContent content,
    MailOperationLease lease,
  ) async {
    if (server.offline) {
      return const MailFailure(MailProblem(MailProblemCode.unavailable));
    }
    final id = server.add(content);
    return MailSuccess(
      MailDraftServerCopy(
        itemId: id,
        changeKey: server.items[id]!.changeKey,
        fingerprint: content.fingerprint,
      ),
    );
  }

  @override
  Future<MailResult<bool>> removeServerDraft(
    MailDraftServerCopy copy,
    MailOperationLease lease,
  ) async {
    if (server.items[copy.itemId]?.changeKey != copy.changeKey) {
      return const MailSuccess(false);
    }
    server.items.remove(copy.itemId);
    server.removed.add(copy.itemId);
    return const MailSuccess(true);
  }

  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async {
    server.submitted++;
    return MailSubmissionResult(
      attemptId: attemptId,
      outcome: MailSubmissionOutcome.accepted,
      sentCopySaved: true,
    );
  }
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

/// Draft copies are written in the background through a real database.
Future<void> _settle(WidgetTester tester) async {
  for (var turn = 0; turn < 25; turn++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
  }
}

Future<SqliteOutboxFixture> _open(WidgetTester tester, _Server server) async {
  final fixture = await awaitOutboxOperation(
    tester,
    SqliteOutboxFixture.create(_identity),
  );
  addTearDown(() => awaitOutboxOperation(tester, fixture.close()));
  await tester.binding.setSurfaceSize(const Size(1440, 1050));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => StudioMailEwsDialog(
                strings: _strings,
                providerFactory: (configuration, _) =>
                    _Provider(configuration, server),
                draftStoreFactory: fixture.open,
              ),
            ),
            child: const Text('Open Mail'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open Mail'));
  await _settle(tester);
  for (final (key, value) in [
    ('ews-endpoint', _endpoint),
    ('ews-mailbox', _sender),
    ('ews-login', _sender),
    ('ews-password', 'session-fixture'),
  ]) {
    await tester.enterText(find.byKey(ValueKey(key)), value);
  }
  await tester.ensureVisible(find.byKey(const ValueKey('ews-connect')));
  await tester.tap(find.byKey(const ValueKey('ews-connect')));
  await _settle(tester);
  return fixture;
}

Future<void> _write(WidgetTester tester, {String subject = 'Plan'}) async {
  await tester.tap(find.byTooltip(_strings.compose));
  await _settle(tester);
  await tester.enterText(_field(_strings.to), 'to@example.test, unfinished');
  await tester.enterText(_field(_strings.subject), subject);
  tester
      .widget<QudsWordEditor>(find.byType(QudsWordEditor))
      .controller
      .insertText('First thoughts.');
  await tester.pump();
}

Future<void> _saveAndClose(WidgetTester tester) async {
  await tester.tap(
    find.widgetWithText(TextButton, _strings.mailDraftSaveClose),
  );
  await _settle(tester);
  expect(find.byType(StudioMailComposeDialog), findsNothing);
}

Future<void> _continue(WidgetTester tester, String subject) async {
  await tester.tap(find.text(subject).first);
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('studio-mail-continue-draft')));
  await _settle(tester);
}

StudioMailDraft _opened(WidgetTester tester) => tester
    .widget<StudioMailComposeDialog>(find.byType(StudioMailComposeDialog))
    .initialDraft!;

void main() {
  testWidgets('closing the composer keeps one current copy in the mailbox', (
    tester,
  ) async {
    final server = _Server();
    await _open(tester, server);
    await _write(tester);
    expect(server.items, isEmpty, reason: 'autosaves stay on this device');
    await _saveAndClose(tester);

    final first = server.items.values.single.content;
    expect(first.to, ['to@example.test']);
    final message = const QudsMimeCodec().parse(first.wire.bytes).message!;
    expect(message.envelope.subject, 'Plan');
    expect(message.body.plainText, contains('First thoughts.'));

    // Looking at it again changes nothing.
    await tester.tap(find.byTooltip(_strings.compose));
    await _settle(tester);
    expect(_opened(tester).to, 'to@example.test, unfinished');
    await _saveAndClose(tester);
    expect(server.created, 1);

    await tester.tap(find.byTooltip(_strings.compose));
    await _settle(tester);
    await tester.enterText(_field(_strings.subject), 'Better plan');
    await _saveAndClose(tester);
    expect(server.created, 2);
    expect(server.removed, ['draft-1']);
    expect(server.items.keys, ['draft-2']);
    expect(server.submitted, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an untouched new message leaves no copy', (tester) async {
    final server = _Server();
    await _open(tester, server);
    await tester.tap(find.byTooltip(_strings.compose));
    await _settle(tester);
    await _saveAndClose(tester);
    expect(server.created, 0);
  });

  testWidgets('sending or discarding a draft removes its copy', (tester) async {
    final server = _Server();
    await _open(tester, server);
    for (final send in [true, false]) {
      await _write(tester);
      await _saveAndClose(tester);
      expect(server.items, hasLength(1));
      await tester.tap(find.byTooltip(_strings.compose));
      await _settle(tester);
      if (send) {
        await tester.enterText(_field(_strings.to), 'to@example.test');
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, _strings.send));
      } else {
        await tester.tap(
          find.byKey(const ValueKey('studio-mail-compose-discard')),
        );
        await _settle(tester);
        await tester.tap(
          find.byKey(const ValueKey('studio-mail-compose-confirm-discard')),
        );
      }
      await _settle(tester);
      expect(find.byType(StudioMailComposeDialog), findsNothing);
      expect(server.items, isEmpty);
      expect(server.submitted, 1);
    }
  });

  testWidgets('deleting a draft from the list removes its copy', (
    tester,
  ) async {
    final server = _Server();
    await _open(tester, server);
    await _write(tester);
    await _saveAndClose(tester);
    await tester.tap(find.byTooltip(_strings.mailDrafts).first);
    await _settle(tester);
    expect(find.byType(StudioMailDraftsDialog), findsOneWidget);
    await tester.tap(find.byTooltip(_strings.mailDraftDelete));
    await _settle(tester);
    expect(
      find.text(_strings.mailDraftDeleteLinkedExplanation),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('studio-mail-confirm-delete-draft')),
    );
    await _settle(tester);
    expect(server.items, isEmpty);
  });

  testWidgets('a draft changed elsewhere continues with that version', (
    tester,
  ) async {
    final server = _Server();
    final fixture = await _open(tester, server);
    await _write(tester);
    await _saveAndClose(tester);
    server.edit('draft-1', '<p>Now <b>bold</b> elsewhere.</p>');
    await tester.tap(find.byTooltip(_strings.refresh).first);
    await _settle(tester);

    await _continue(tester, 'Edited elsewhere');
    final opened = _opened(tester);
    expect(opened.body, 'Now bold elsewhere.');
    expect(opened.richBody!.paragraphs.single.runs[1].bold, isTrue);
    expect(opened.to, 'to@example.test');
    await _saveAndClose(tester);
    expect(server.created, 1, reason: 'it was only opened');

    // The older local version held nothing that the server did not have.
    final store = fixture.adapters.last;
    final drafts = await awaitOutboxOperation(tester, store.listDrafts());
    expect(drafts.drafts.single.subject, 'Edited elsewhere');
    expect(drafts.drafts.single.serverCopy!.changeKey, 'draft-1-edited');
  });

  testWidgets('changes on both sides keep both versions', (tester) async {
    final server = _Server();
    final fixture = await _open(tester, server);
    await _write(tester);
    await _saveAndClose(tester);
    server
      ..edit('draft-1', '<p>Theirs.</p>')
      ..offline = true;
    await tester.tap(find.byTooltip(_strings.compose));
    await _settle(tester);
    await tester.enterText(_field(_strings.subject), 'Mine');
    await _saveAndClose(tester);
    expect(find.text(_strings.mailDraftServerSaveFailed), findsOneWidget);

    server.offline = false;
    await tester.tap(find.byTooltip(_strings.refresh).first);
    await _settle(tester);
    await _continue(tester, 'Edited elsewhere');
    expect(_opened(tester).body, 'Theirs.');
    await _saveAndClose(tester);
    final drafts = await awaitOutboxOperation(
      tester,
      fixture.adapters.last.listDrafts(),
    );
    expect(drafts.drafts.map((draft) => draft.subject).toSet(), {
      'Mine',
      'Edited elsewhere',
    });
    expect(server.items['draft-1']!.changeKey, 'draft-1-edited');
    expect(server.removed, isEmpty);
  });

  testWidgets('a draft with pictures or tables asks before simplifying', (
    tester,
  ) async {
    final server = _Server();
    server.add(
      MailServerDraftContent(
        wire: _htmlWire('<table><tr><td>Cell</td></tr></table>'),
        sender: _sender,
      ),
    );
    await _open(tester, server);
    await _continue(tester, 'Edited elsewhere');
    expect(find.text(_strings.mailDraftContinueSimplified), findsOneWidget);
    expect(find.byType(StudioMailComposeDialog), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('studio-mail-continue-simplified')),
    );
    await _settle(tester);
    expect(_opened(tester).body, contains('Cell'));
    expect(server.items, hasLength(1));
  });

  test('a server draft keeps paragraphs, links, thread and Bcc', () {
    final parsed = const QudsMimeCodec()
        .parse(
          _htmlWire(
            '<p>See <a href="https://example.test/a">this</a></p>'
            '<p><i>Second</i></p>',
          ).bytes,
        )
        .message!;
    final draft = buildStudioMailDraftFromServer(
      MailMessage(
        raw: parsed.raw,
        envelope: MailEnvelope(
          subject: 'Re: Plan',
          bcc: [const MailAddress('hidden@example.test')],
          inReplyTo: '<parent@example.test>',
          references: const ['<root@example.test>', '<parent@example.test>'],
        ),
        body: parsed.body,
      ),
    );
    expect(draft.bcc, 'hidden@example.test');
    expect(draft.thread.inReplyTo, '<parent@example.test>');
    expect(
      draft.thread.references,
      '<root@example.test> <parent@example.test>',
    );
    final runs = draft.richBody!.paragraphs.expand((item) => item.runs);
    expect(
      runs.singleWhere((run) => run.text == 'this').link,
      'https://example.test/a',
    );
    expect(runs.singleWhere((run) => run.text == 'Second').italic, isTrue);
    expect(draft.hasConsistentBody, isTrue);
  });
}
