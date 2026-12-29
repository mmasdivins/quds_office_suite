import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_office_studio/studio_mail_crypto_keyring.dart';
import 'package:quds_office_studio/studio_mail_draft.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_mail_outbox.dart';
import 'package:quds_office_studio/studio_mail_submission.dart';

import 'support/mail_outbox_store.dart';

const _alice = 'alice@example.test';
const _bob = 'bob@example.test';
final _account = StudioMailDraftAccount(
  provider: 'imap',
  endpoint: 'imaps://imap.example.test:993',
  login: _alice,
  sender: _alice,
);
const _secret = 'The secret text, grüße.';

void main() {
  late MailCryptoKeyring alice;
  late MailCryptoKeyring both;

  setUpAll(() async {
    Future<MailCryptoKeyring> keys(List<String> emails) async {
      final store = StudioMailCryptoKeyringStore();
      for (final email in emails) {
        for (final mode in [
          StudioMailCryptoMode.smime,
          StudioMailCryptoMode.pgp,
        ]) {
          await store.generateIdentity(
            mode: mode,
            email: email,
            displayName: email.split('@').first,
            bitLength: 1024,
          );
        }
      }
      return store.toCryptoKeyring();
    }

    alice = await keys([_alice]);
    both = await keys([_alice, _bob]);
  });

  StudioMailDraft draft({
    String to = _bob,
    String cc = '',
    String bcc = '',
    StudioMailCryptoMode sign = StudioMailCryptoMode.none,
    StudioMailCryptoMode encrypt = StudioMailCryptoMode.none,
  }) => StudioMailDraft(
    to: to,
    cc: cc,
    bcc: bcc,
    subject: 'Grüße',
    body: _secret,
    signMode: sign,
    encryptMode: encrypt,
    attachments: StudioMailAttachments.from([
      StudioMailAttachment(
        name: 'plan.bin',
        bytes: Uint8List.fromList([0, 13, 10, 128, 255]),
      ),
    ]),
  );

  Matcher refuses(MailProtectionProblem problem) => throwsA(
    isA<MailProtectionException>().having(
      (error) => error.problem,
      'problem',
      problem,
    ),
  );

  for (final mode in [StudioMailCryptoMode.smime, StudioMailCryptoMode.pgp]) {
    for (final sign in [false, true]) {
      test('${mode.name} encryption, signed: $sign, is queued encrypted and '
          'comes back whole', () async {
        final fixture = await SqliteOutboxFixture.create(_account);
        addTearDown(fixture.close);
        final store = await fixture.openLoaded();
        final queued = await store.enqueueOutbox(
          draft(sign: sign ? mode : StudioMailCryptoMode.none, encrypt: mode),
          _alice,
          keyring: () async => both,
        );
        final wire = queued.prepared.wire.bytes;
        final text = latin1.decode(wire);
        expect(isMailMimeProtected(queued.prepared.wire), isTrue);
        for (final readable in ['secret', 'plan.bin', 'text/html']) {
          expect(text, isNot(contains(readable)));
        }
        // The identity of the message stays outside.
        final envelope = const QudsMimeCodec().parse(wire).message!.envelope;
        expect(envelope.subject, 'Grüße');
        expect(envelope.messageId, isNotNull);
        expect(envelope.from.single.address, _alice);
        expect(envelope.to.single.address, _bob);
        expect('MIME-Version'.allMatches(text), hasLength(1));
        // The native client may send only what it reproduces exactly.
        expect(mail.MimeMessage.parseFromText(text).renderMessage(), text);

        final opened = verifyOrDecryptStudioMessage(
          const QudsMimeCodec().parse(wire).message!,
          both,
        );
        expect(opened.body.plainText, contains(_secret));
        // A signature is listed after the files of the message.
        expect(opened.attachments, hasLength(sign ? 2 : 1));
        expect(opened.attachments.first.displayName, 'plan.bin');
        expect(opened.attachments.first.content.bytes, [0, 13, 10, 128, 255]);
        if (sign) expect(opened.cryptoStatus.verified, isTrue);
      });
    }

    test('a ${mode.name} signature covers the text and the attachment, and '
        'shows no hidden recipient', () {
      final value = draft(
        cc: 'copy@example.test',
        bcc: 'hidden@example.test',
        sign: mode,
      );
      final wire = protectMailMime(
        plainMime: utf8.encode(
          buildStudioMailMessage(value, _alice).renderMessage(),
        ),
        keyring: alice,
        sender: _alice,
        recipients: value.recipients.envelope,
        signMode: mode,
      );
      final text = latin1.decode(wire);
      expect(text, isNot(contains('hidden@example.test')));
      expect(mail.MimeMessage.parseFromText(text).renderMessage(), text);
      final message = const QudsMimeCodec().parse(wire).message!;
      expect(message.envelope.cc.single.address, 'copy@example.test');
      final opened = verifyOrDecryptStudioMessage(message, alice);
      expect(opened.cryptoStatus.verified, isTrue);
      expect(opened.body.plainText, contains(_secret));

      final changed = utf8.encode(text.replaceFirst('secret', 'public'));
      final altered = verifyOrDecryptStudioMessage(
        const QudsMimeCodec().parse(changed).message!,
        alice,
      );
      expect(altered.cryptoStatus.verified, isFalse);
    });
  }

  test(
    'a message that cannot be protected stays a draft and is not queued',
    () async {
      final fixture = await SqliteOutboxFixture.create(_account);
      addTearDown(fixture.close);
      final store = await fixture.openLoaded();
      final outbox = store as StudioMailOutboxStore;
      const smime = StudioMailCryptoMode.smime;
      const pgp = StudioMailCryptoMode.pgp;
      final cases = [
        // No keys at all, and no source of keys.
        (draft(encrypt: smime), null, MailProtectionProblem.recipientKey),
        (draft(sign: pgp), null, MailProtectionProblem.signingKey),
        (draft(encrypt: pgp), alice, MailProtectionProblem.recipientKey),
        // A key of a longer address is not a key of this one.
        (
          draft(to: 'ob@example.test', encrypt: pgp),
          both,
          MailProtectionProblem.recipientKey,
        ),
        // Nobody else could read it.
        for (final hidden in [false, true])
          (
            draft(
              cc: hidden ? '' : _alice,
              bcc: hidden ? _alice : '',
              encrypt: smime,
            ),
            both,
            MailProtectionProblem.severalRecipients,
          ),
      ];
      for (final (value, keys, problem) in cases) {
        await expectLater(
          outbox.enqueueOutbox(
            value,
            _alice,
            keyring: keys == null ? null : () async => keys,
          ),
          refuses(problem),
        );
        expect(await outbox.loadOutbox(), isEmpty);
        final kept = (await store.load())!.draft;
        expect(kept.body, _secret);
        expect(kept.signMode, value.signMode);
        expect(kept.encryptMode, value.encryptMode);
      }
    },
  );

  test('another identity never signs for the sender', () {
    expect(
      () => protectMailMime(
        plainMime: utf8.encode('Content-Type: text/plain\r\n\r\ntext'),
        keyring: alice,
        sender: _bob,
        recipients: const [_alice],
        signMode: StudioMailCryptoMode.smime,
      ),
      refuses(MailProtectionProblem.signingKey),
    );
  });

  test('an ordinary message is not taken for a protected one', () {
    final wire = utf8.encode(
      buildStudioMailMessage(draft(), _alice).renderMessage(),
    );
    expect(isMailMimeProtected(MailBytes(wire)), isFalse);
  });
}
