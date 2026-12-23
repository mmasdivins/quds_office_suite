import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_studio/studio_mail_recipient_field.dart';

void main() {
  test('recent contacts validate addresses and preserve recent ordering', () {
    final contacts = studioComposeRecentAddresses(const [
      MailRecentCorrespondent(MailAddress('Owner@site.test'), null),
      MailRecentCorrespondent(MailAddress('bad\n@site.test'), null),
      MailRecentCorrespondent(MailAddress('bea@Site.test'), null),
      MailRecentCorrespondent(
        MailAddress('bea@site.test', displayName: ' Bea\u202e '),
        null,
      ),
      MailRecentCorrespondent(MailAddress('BOB@site.test'), null),
    ], 'owner@site.test');
    expect(contacts.map((x) => x.address), ['bea@site.test', 'BOB@site.test']);
    expect(contacts.first.displayName, 'Bea');
  });

  test('recipient matching continues through a partial DNS domain', () {
    final token = StudioMailRecipientToken.fromValue(
      const TextEditingValue(
        text: 'bea@site',
        selection: TextSelection.collapsed(offset: 8),
      ),
    );
    expect(token?.matches(const MailAddress('bea@site.test')), isTrue);
    expect(token?.matches(const MailAddress('bea@site')), isFalse);
  });

  testWidgets('recent addresses follow the caret and preserve separators', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: StudioMailRecipientField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'To'),
                loadRecent: () async {
                  loads++;
                  return const [
                    MailAddress('bea@site.test', displayName: 'Bea Smith'),
                    MailAddress('becca@site.test'),
                    MailAddress('bob@site.test'),
                  ];
                },
              ),
            ),
          ),
        ),
      ),
    );

    const input = 'bob@site.test, be; later@site.test';
    await tester.tap(find.byType(TextField));
    controller.value = const TextEditingValue(
      text: input,
      selection: TextSelection.collapsed(offset: 17),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bea Smith · bea@site.test'), findsOneWidget);
    expect(find.text('bob@site.test'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text, 'bob@site.test, becca@site.test; later@site.test');
    expect(controller.selection.extentOffset, 30);
    expect(find.text('Bea Smith · bea@site.test'), findsNothing);

    controller.value = const TextEditingValue(
      text: input,
      selection: TextSelection.collapsed(offset: 17),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bea Smith · bea@site.test'));
    await tester.pumpAndSettle();
    expect(controller.text, 'bob@site.test, bea@site.test; later@site.test');
    expect(controller.selection.extentOffset, 28);
    expect(loads, 1);
  });

  testWidgets('Tab enters the suggestion or the typed address', (tester) async {
    final controller = StudioMailRecipientController();
    final next = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(next.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              StudioMailRecipientField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'To'),
                loadRecent: () async => const [
                  MailAddress('robea@site.test'),
                  MailAddress('bea@site.test', displayName: 'Bea Smith'),
                ],
              ),
              TextField(focusNode: next),
            ],
          ),
        ),
      ),
    );
    Future<void> type(String text) async {
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byType(TextField).first);
    await type('be');
    expect(
      tester.getTopLeft(find.text('Bea Smith · bea@site.test')).dy,
      lessThan(tester.getTopLeft(find.text('robea@site.test')).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(controller.text, 'bea@site.test; ');
    expect(next.hasFocus, isFalse);

    await type('bea@site.test; new@other.test');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(controller.text, 'bea@site.test; new@other.test; ');
    expect(controller.selection.extentOffset, controller.text.length);
    expect(next.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(controller.text, 'bea@site.test; new@other.test; ');
    expect(next.hasFocus, isTrue);

    await tester.tap(find.byType(TextField).first);
    await type('not an address');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(controller.text, 'not an address');
    expect(next.hasFocus, isTrue);
  });

  testWidgets('entered recipients are marked and the typed one is not', (
    tester,
  ) async {
    final controller = StudioMailRecipientController(
      text: 'bea@site.test; broken@; bob@site.test',
    );
    addTearDown(controller.dispose);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      ),
    );
    Map<String, TextStyle?> styles() => {
      for (final span
          in controller
              .buildTextSpan(context: context, withComposing: false)
              .children!
              .cast<TextSpan>())
        span.text!: span.style,
    };
    final colors = Theme.of(context).colorScheme;
    expect(styles()['bea@site.test']?.backgroundColor, isNotNull);
    expect(styles()['broken@']?.color, colors.error);
    expect(styles()['bob@site.test']?.backgroundColor, isNotNull);
    controller.typing = true;
    expect(styles()['bea@site.test']?.backgroundColor, isNotNull);
    expect(styles()['bob@site.test'], isNull);
  });
}
