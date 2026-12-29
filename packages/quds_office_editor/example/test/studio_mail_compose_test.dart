import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/studio_mail_compose.dart';
import 'package:quds_office_studio/studio_mail_rich_strings.dart';
import 'package:quds_office_studio/studio_mail_strings.dart';
import 'package:quds_office_studio/studio_mail_submission.dart';
import 'package:quds_office_studio/studio_mail_threading.dart';
import 'package:quds_office_studio/studio_strings.dart';

const strings = StudioStrings(StudioLanguage.en);
const sender = 'writer@example.invalid';

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _open(
  WidgetTester tester,
  ValueChanged<StudioMailDraft?> result, {
  StudioMailDraft? initial,
  bool uncertain = false,
  Size size = const Size(1100, 850),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result(
              await showDialog<StudioMailDraft>(
                context: context,
                builder: (_) => StudioMailComposeDialog(
                  strings: strings,
                  from: sender,
                  initialDraft: initial,
                  previousSubmissionUncertain: uncertain,
                ),
              ),
            ),
            child: const Text('Compose fixture'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Compose fixture'));
  await _pump(tester);
}

void main() {
  testWidgets('pasted HTML keeps color and the selected format survives send', (
    tester,
  ) async {
    StudioMailDraft? result;
    await _open(
      tester,
      (draft) => result = draft,
      initial: const StudioMailDraft(
        to: 'reply@example.test',
        subject: '',
        body: '',
      ),
    );
    const channel = MethodChannel('crispoffice/mail_pasteboard');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => const []);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final clipboard = OfficeClipboard.instance;
    final previousSystem = clipboard.useSystem;
    addTearDown(() {
      clipboard.clear();
      clipboard.useSystem = previousSystem;
    });
    clipboard.useSystem = false;
    clipboard.writeLocal(
      OfficeClipboardPayload.fromWordClipboard(
        html:
            '<p><span style="font-family:Georgia;color:rgb(162,37,35);font-size:14pt">Grüße</span> <a href="https://example.test" style="color:#287A83">link</a></p>',
      ),
    );
    final word = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
    final paste = word.onPasteOverride!(keepTextOnly: false);
    await _pump(tester);
    await paste;
    final runs = word.controller.document.paragraphs.single.inlines
        .whereType<WmlRun>()
        .toList();
    expect(runs.first.properties.color, 'A22523');
    expect(runs.first.properties.fontSizeHalfPoints, 28);
    expect(runs.last.properties.color, '287A83');
    expect(runs.last.hyperlink?.url, 'https://example.test');
    await tester.tap(find.byKey(const ValueKey('studio-mail-body-format')));
    await _pump(tester);
    await tester.tap(
      find.widgetWithText(
        CheckedPopupMenuItem<MailComposeFormat>,
        strings.mailFormatRtf,
      ),
    );
    await _pump(tester);
    await tester.tap(find.text(strings.send));
    await _pump(tester);
    expect(result?.format, MailComposeFormat.rtf);
    expect(result?.richBody?.html, contains('color:#A22523;font-size:14pt'));
    expect(result?.richBody?.html, contains('color:#287A83'));
  });

  testWidgets('reports typing and scroll frame timings with a long quoted mail', (
    tester,
  ) async {
    final quoted = List.generate(
      160,
      (index) =>
          '> Paragraph ${index + 1} of the original message. '
          'Scheduling details and working notes for the next discussion.',
    ).join('\n');
    await _open(
      tester,
      (_) {},
      initial: StudioMailDraft(to: '', subject: '', body: '\n$quoted'),
    );
    final editor = find.byType(QudsWordEditor);
    final body = tester.widget<QudsWordEditor>(editor).controller;
    body.moveCaretToBoundary(end: false, document: true);
    await tester.pump();

    Future<List<int>> measure(Future<void> Function(int) action) async {
      final samples = <int>[];
      for (var index = 0; index < 36; index++) {
        final time = Stopwatch()..start();
        await action(index);
        time.stop();
        if (index >= 6) samples.add(time.elapsedMicroseconds);
      }
      return samples..sort();
    }

    final typing = await measure((index) async {
      body.insertText(index.isEven ? 'a' : 'b');
      await tester.pump(const Duration(milliseconds: 16));
    });
    final origin = tester.getCenter(editor);
    final scroll = await measure((index) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: origin,
          scrollDelta: Offset(0, index < 18 ? 48 : -48),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
    });

    String percentiles(List<int> values) =>
        'p50 ${values[values.length ~/ 2]} µs, '
        'p95 ${values[(values.length * .95).ceil() - 1]} µs';
    // Report timing samples without machine-dependent pass thresholds.
    // ignore: avoid_print
    print(
      'Mail compose typing ${percentiles(typing)} · scroll ${percentiles(scroll)}',
    );
    expect(body.document.paragraphs.first.text, startsWith('abab'));
    expect(tester.takeException(), isNull);
  }, skip: !const bool.fromEnvironment('CRISP_MAIL_COMPOSE_BENCHMARK'));

  testWidgets('End and native End reach the current visual line', (
    tester,
  ) async {
    await _open(tester, (_) {});
    final editor = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
    final body = editor.controller;
    final first = List.filled(40, 'wrapped').join(' ');
    body.insertText('$first\nsecond paragraph');
    editor.focusNode!.requestFocus();
    await tester.pump();
    body.moveCaretToBoundary(end: false, document: true);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(body.caret.paragraphIndex, 0);
    final firstLineEnd = body.caret.logicalIndex;
    expect(firstLineEnd, greaterThan(0));
    expect(firstLineEnd, lessThan(first.length));

    body.moveCaretToBoundary(end: false, document: true);
    body.input.performSelector('scrollToEndOfDocument:');
    expect(body.caret.paragraphIndex, 0);
    expect(body.caret.logicalIndex, firstLineEnd);

    body.moveCaretToBoundary(end: false, document: true);
    body.input.performSelector('moveToEndOfDocumentAndModifySelection:');
    expect(body.caret.paragraphIndex, 0);
    expect(body.caret.logicalIndex, firstLineEnd);
    expect(body.caret.isCollapsed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'normal compose uses the remaining height and hides help behind one button',
    (tester) async {
      await _open(tester, (_) {}, size: const Size(900, 620));
      final editor = find.byType(QudsWordEditor);
      expect(tester.getSize(editor).height, greaterThan(300));
      final to = tester.getRect(_field(strings.to));
      final label = tester.getRect(find.text('${strings.to}:'));
      expect(label.right, lessThan(to.right));
      expect(label.center.dy, closeTo(to.center.dy, 1));
      expect(find.text(strings.mailRecipientListHint), findsNothing);
      expect(find.text(strings.mailRichHelp), findsNothing);
      await tester.tap(find.byKey(const ValueKey('studio-mail-compose-help')));
      await _pump(tester);
      expect(
        find.textContaining(strings.mailRecipientListHint),
        findsOneWidget,
      );
      expect(find.textContaining(strings.mailRichHelp), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final address in <String>[
    '',
    'a@example.invalid,,b@example.invalid',
    'Name <a@example.invalid>',
    'a@',
    '@example.invalid',
    'a..b@example.invalid',
    '.a@example.invalid',
    'a.@example.invalid',
    'a@-example.invalid',
    'a@exam ple.invalid',
    'a@example.invalid\r\nBcc: hidden@example.invalid',
    'مستخدم@example.invalid',
  ]) {
    test('rejects unsupported recipient ${jsonEncode(address)}', () {
      final draft = StudioMailDraft(
        to: address,
        subject: 'Subject',
        body: 'Body',
      );
      expect(draft.problem, StudioMailDraftProblem.recipient);
      expect(
        () => buildStudioMailMessage(draft, sender),
        throwsFormatException,
      );
    });
  }

  test(
    'accepts supported mailbox punctuation and rejects header injection',
    () {
      expect(
        StudioMailDraft.isSupportedAddress('first.last+tag@example.invalid'),
        isTrue,
      );
      const draft = StudioMailDraft(
        to: 'reader@example.invalid',
        subject: 'Normal\r\nBcc: hidden@example.invalid',
        body: 'Body',
      );
      expect(draft.problem, StudioMailDraftProblem.subject);
      expect(
        () => buildStudioMailMessage(draft, sender),
        throwsFormatException,
      );
    },
  );

  test('bounds encoded body size and rejects null characters', () {
    expect(
      const StudioMailDraft(to: sender, subject: '', body: 'a\u0000b').problem,
      StudioMailDraftProblem.body,
    );
    final boundary = 'ب' * (StudioMailDraft.maxBodyBytes ~/ 2);
    expect(
      StudioMailDraft(to: sender, subject: '', body: boundary).problem,
      isNull,
    );
    expect(
      StudioMailDraft(to: sender, subject: '', body: '$boundary\u0628').problem,
      StudioMailDraftProblem.body,
    );
  });

  test(
    'Arabic subject and body produce ASCII-safe MIME with exact decoded content',
    () {
      const draft = StudioMailDraft(
        to: 'reader@example.invalid',
        subject: 'رسالة اختبار',
        body: 'مرحبًا <reader> & أهلًا',
      );
      final message = buildStudioMailMessage(draft, sender);
      expect(
        message.renderMessage().codeUnits.every((unit) => unit < 128),
        isTrue,
      );
      expect(message.decodeSubject(), draft.subject);
      expect(message.decodeTextPlainPart(), draft.body);
      expect(message.decodeTextHtmlPart(), contains('&lt;reader&gt; &amp;'));
      expect(message.to!.single.email, draft.to);
      expect(message.bcc, isEmpty);
      expect(
        () => buildStudioMailMessage(draft, '$sender\r\nX-Extra: bad'),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'body uses the Word editor and snapshots undoable text before disposal',
    (tester) async {
      StudioMailDraft? snapshot;
      await _open(tester, (value) => snapshot = value);
      expect(find.byType(TextField), findsNWidgets(2));
      final body = tester
          .widget<QudsWordEditor>(find.byType(QudsWordEditor))
          .controller;
      await tester.enterText(_field(strings.to), 'reader@example.invalid');
      await tester.enterText(_field(strings.subject), 'Snapshot');
      body.insertText('Hello مرحبًا');
      body.undo();
      expect(body.document.paragraphs.single.text, isEmpty);
      body.redo();
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, strings.send));
      await _pump(tester);
      expect(snapshot?.body, 'Hello مرحبًا');
      expect(snapshot?.subject, 'Snapshot');
      expect(snapshot?.thread.inReplyTo, isNull);
      expect(snapshot?.thread.references, isNull);
      expect(body.isDisposed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('invalid recipient keeps the draft open with bounded feedback', (
    tester,
  ) async {
    StudioMailDraft? snapshot;
    await _open(tester, (value) => snapshot = value);
    await tester.enterText(_field(strings.to), 'not-an-address');
    await tester.tap(find.widgetWithText(FilledButton, strings.send));
    await tester.pump();
    expect(snapshot, isNull);
    expect(find.text(strings.mailInvalidRecipient), findsOneWidget);
    expect(find.byType(StudioMailComposeDialog), findsOneWidget);
    await tester.tap(find.text(strings.cancel));
    await _pump(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'uncertain draft is retained and requires explicit resend acknowledgement',
    (tester) async {
      final thread = StudioMailThread.replyTo(
        MailEnvelope(
          messageId: '<parent@example.invalid>',
          references: const ['<root@example.invalid>'],
        ),
      );
      final initial = StudioMailDraft(
        to: sender,
        cc: 'copy@example.invalid',
        bcc: 'hidden@example.invalid',
        subject: 'Retained',
        body: 'Do not lose this.',
        thread: thread,
      );
      StudioMailDraft? snapshot;
      await _open(
        tester,
        (value) => snapshot = value,
        initial: initial,
        uncertain: true,
      );
      final send = find.widgetWithText(FilledButton, strings.send);
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      expect(
        tester.widget<TextField>(_field(strings.to)).controller!.text,
        initial.to,
      );
      expect(
        tester.widget<TextField>(_field(strings.mailCc)).controller!.text,
        initial.cc,
      );
      expect(
        tester.widget<TextField>(_field(strings.mailBcc)).controller!.text,
        initial.bcc,
      );
      final body = tester
          .widget<QudsWordEditor>(find.byType(QudsWordEditor))
          .controller;
      expect(body.document.paragraphs.single.text, initial.body);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      expect(snapshot?.body, initial.body);
      expect(snapshot?.cc, initial.cc);
      expect(snapshot?.bcc, initial.bcc);
      expect(snapshot?.thread, same(thread));
      final message = buildStudioMailMessage(snapshot!, sender);
      expect(message.getHeaderValue('in-reply-to'), '<parent@example.invalid>');
      expect(
        message.getHeaderValue('references'),
        '<root@example.invalid> <parent@example.invalid>',
      );
      expect(body.isDisposed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('editing a reply preserves its immutable thread snapshot', (
    tester,
  ) async {
    final thread = StudioMailThread.replyTo(
      MailEnvelope(
        messageId: '<parent@example.invalid>',
        references: const ['<root@example.invalid>'],
      ),
    );
    final initial = StudioMailDraft(
      to: sender,
      cc: 'copy@example.invalid',
      bcc: 'hidden@example.invalid',
      subject: 'Re: Original subject',
      body: 'Initial body',
      thread: thread,
    );
    StudioMailDraft? snapshot;
    await _open(tester, (value) => snapshot = value, initial: initial);
    await tester.enterText(_field(strings.to), 'different@example.invalid');
    await tester.enterText(_field(strings.mailCc), 'new-copy@example.invalid');
    await tester.enterText(
      _field(strings.mailBcc),
      'new-hidden@example.invalid',
    );
    await tester.enterText(_field(strings.subject), 'Edited subject');
    final body = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    body.insertText('Added text ');
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, strings.send));
    await tester.tap(find.widgetWithText(FilledButton, strings.send));
    await _pump(tester);
    expect(snapshot?.to, 'different@example.invalid');
    expect(snapshot?.cc, 'new-copy@example.invalid');
    expect(snapshot?.bcc, 'new-hidden@example.invalid');
    expect(snapshot?.subject, 'Edited subject');
    expect(snapshot?.body, contains('Added text '));
    expect(snapshot?.thread, same(thread));
    expect(initial.to, sender);
    expect(initial.cc, 'copy@example.invalid');
    expect(initial.bcc, 'hidden@example.invalid');
    expect(initial.subject, 'Re: Original subject');
    expect(initial.body, 'Initial body');
    expect(body.isDisposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'composer fits a narrow window without substituting a body text field',
    (tester) async {
      await _open(tester, (_) {}, size: const Size(390, 720));
      expect(find.byType(QudsWordEditor), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(strings.cancel));
      await _pump(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Cc and Bcc remain editable and sendable in a narrow window', (
    tester,
  ) async {
    StudioMailDraft? snapshot;
    await _open(
      tester,
      (value) => snapshot = value,
      size: const Size(390, 720),
    );
    await tester.tap(find.text(strings.mailCopyRecipients));
    await _pump(tester);
    expect(find.byType(TextField), findsNWidgets(4));
    await tester.enterText(
      _field(strings.to),
      'one@example.invalid; two@example.invalid',
    );
    await tester.enterText(_field(strings.mailCc), 'copy@example.invalid');
    await tester.enterText(_field(strings.mailBcc), 'hidden@example.invalid');
    final body = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
    body.controller.insertText('Group message');
    // Finish the pending field/caret scroll before measuring the Send target.
    await _pump(tester);
    final send = find.widgetWithText(FilledButton, strings.send);
    await tester.ensureVisible(send);
    await _pump(tester);
    expect(send.hitTestable(), findsOneWidget);
    await tester.tap(send);
    await _pump(tester);
    expect(snapshot?.recipients.envelope, [
      'one@example.invalid',
      'two@example.invalid',
      'copy@example.invalid',
      'hidden@example.invalid',
    ]);
    expect(snapshot?.body, 'Group message');
    expect(body.controller.isDisposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'invalid hidden recipient blocks submission without losing input',
    (tester) async {
      StudioMailDraft? snapshot;
      await _open(tester, (value) => snapshot = value);
      await tester.tap(find.text(strings.mailCopyRecipients));
      await tester.pump();
      await tester.enterText(_field(strings.to), 'one@example.invalid');
      await tester.enterText(_field(strings.mailBcc), 'not-an-address');
      final send = find.widgetWithText(FilledButton, strings.send);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pump();
      expect(snapshot, isNull);
      expect(find.text(strings.mailInvalidRecipient), findsOneWidget);
      expect(
        tester.widget<TextField>(_field(strings.mailBcc)).controller!.text,
        'not-an-address',
      );
      await tester.enterText(_field(strings.mailBcc), 'hidden@example.invalid');
      await tester.ensureVisible(send);
      await tester.tap(send);
      await _pump(tester);
      expect(snapshot?.bcc, 'hidden@example.invalid');
      expect(tester.takeException(), isNull);
    },
  );

  for (final keyboard in <bool>[false, true]) {
    testWidgets(
      'uncertain composer scrolls in a short ${keyboard ? 'keyboard' : 'landscape'} window',
      (tester) async {
        StudioMailDraft? snapshot;
        await _open(
          tester,
          (value) => snapshot = value,
          initial: const StudioMailDraft(
            to: sender,
            subject: 'Keep the draft',
            body: 'Retained in the short window.',
          ),
          uncertain: true,
          size: keyboard ? const Size(390, 320) : const Size(640, 360),
        );
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        if (keyboard) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 120);
          addTearDown(tester.view.resetViewInsets);
        }
        await _pump(tester);
        expect(tester.takeException(), isNull);
        final body = tester.widget<QudsWordEditor>(find.byType(QudsWordEditor));
        expect(
          tester.getSize(find.byType(QudsWordEditor)).height,
          greaterThanOrEqualTo(180),
        );
        final acknowledgement = find.byType(CheckboxListTile);
        await tester.ensureVisible(acknowledgement);
        await _pump(tester);
        await tester.tap(acknowledgement);
        await _pump(tester);
        final send = find.widgetWithText(FilledButton, strings.send);
        await tester.ensureVisible(send);
        await _pump(tester);
        await tester.tap(send);
        await _pump(tester);
        expect(snapshot?.body, 'Retained in the short window.');
        expect(body.controller.isDisposed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('on a phone the text gets the window while it is written', (
    tester,
  ) async {
    StudioMailDraft? result;
    await _open(
      tester,
      (draft) => result = draft,
      size: const Size(360, 640),
      initial: const StudioMailDraft(
        to: 'reply@example.test',
        subject: 'Corrections',
        body: 'Short answer.',
      ),
    );
    final body = find.byKey(const ValueKey('studio-mail-compose-body'));
    final controller = tester.widget<QudsWordEditor>(body).controller;
    expect(controller.wrapsToWindow, isTrue);
    expect(tester.getSize(body).width, greaterThan(330));
    expect(tester.getSize(body).height, greaterThan(280));
    expect(find.text(strings.cancel).hitTestable(), findsOneWidget);

    await tester.tap(body);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await _pump(tester);
    expect(tester.takeException(), isNull);
    expect(_field(strings.to), findsNothing);
    expect(find.text('reply@example.test · Corrections'), findsOneWidget);
    expect(tester.getSize(body).height, greaterThan(200));
    final bold = find.byKey(const ValueKey('studio-mail-bold'));
    expect(bold.hitTestable(), findsOneWidget);

    // Without the keyboard, or to write in them, the fields are back.
    await tester.tap(find.byKey(const ValueKey('studio-mail-compose-fields')));
    await _pump(tester);
    expect(_field(strings.to).hitTestable(), findsOneWidget);
    controller.insertText('Yes. ');
    await _pump(tester);
    await tester.tap(find.widgetWithText(FilledButton, strings.send));
    await _pump(tester);
    expect(result?.body, contains('Yes. '));
    expect(result?.subject, 'Corrections');
  });
}
