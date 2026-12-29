import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_studio/main.dart';
import 'package:quds_office_studio/studio_chrome.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 100));
}

void _resize(WidgetTester tester, Size size) => tester.view.physicalSize = size;

Future<void> _open(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  _resize(tester, size);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const QudsOfficeStudioApp());
  await _settle(tester);
}

Future<void> _switchTo(WidgetTester tester, String app) async {
  await tester.tap(find.byKey(const ValueKey('studio-app-menu')));
  await _settle(tester);
  await tester.tap(find.text(app).last);
  await _settle(tester);
}

void main() {
  const phone = Size(360, 640);

  testWidgets('a document fills the width of a phone', (tester) async {
    await _open(tester, phone);
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    final page = word.documentLaidOut.maxPageWidth * 96 / 72;
    double shown() => page * word.viewport.scale;
    expect(shown(), inInclusiveRange(300, 344));

    // It follows when the phone is turned, but not a zoom the user chose.
    _resize(tester, const Size(500, 360));
    await _settle(tester);
    expect(shown(), inInclusiveRange(440, 484));
    await tester.tap(find.byKey(const ValueKey('studio-status-zoom')));
    _resize(tester, phone);
    await _settle(tester);
    expect(word.viewport.scale, 1);
    await tester.tap(find.byKey(const ValueKey('studio-status-zoom')));
    await _settle(tester);
    expect(shown(), inInclusiveRange(300, 344));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the text of a document is wrapped to a phone', (tester) async {
    await _open(tester, phone);
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    final pages = word.pageCount;
    double shown() =>
        word.documentLaidOut.maxPageWidth * 96 / 72 * word.viewport.scale;
    expect(find.textContaining('Page 1 of'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('studio-status-wrap')));
    await _settle(tester);
    expect(word.viewport.scale, 1);
    expect(shown(), inInclusiveRange(300, 344));
    expect(find.textContaining('Page 1 of'), findsNothing);
    for (final page in word.documentLaidOut.pages) {
      for (final line in page.lines) {
        expect(line.x + line.width, lessThanOrEqualTo(page.width + 0.5));
      }
    }

    // Larger letters, still in the window.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byIcon(Icons.add).last);
    }
    await _settle(tester);
    expect(word.viewport.scale, closeTo(1.3, 0.001));
    expect(shown(), inInclusiveRange(300, 344));

    await tester.tap(find.byKey(const ValueKey('studio-status-wrap')));
    await _settle(tester);
    expect(word.pageCount, pages);
    expect(word.viewport.scale, lessThan(0.7));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide window keeps the actual size', (tester) async {
    await _open(tester, const Size(1280, 800));
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    expect(word.viewport.scale, 1);
    expect(find.byKey(const ValueKey('studio-app-menu')), findsNothing);
    expect(find.byKey(const ValueKey('studio-ribbon-all')), findsNothing);
    expect(find.byKey(const ValueKey('studio-more-menu')), findsNothing);
  });

  testWidgets('one menu switches between the apps on a phone', (tester) async {
    await _open(tester, phone);
    expect(find.byTooltip('Undo'), findsOneWidget);
    await _switchTo(tester, 'Presentations');
    expect(find.byType(QudsSlideEditor), findsOneWidget);
    // The animations do not cover the slide.
    expect(find.text('Animation pane'), findsNothing);
    expect(
      tester.getSize(find.byType(QudsSlideEditor)).width,
      greaterThan(300),
    );

    await tester.tap(find.byKey(const ValueKey('studio-more-menu')));
    await _settle(tester);
    expect(find.text('Settings'), findsOneWidget);
    await tester.tap(find.text('Deutsch'));
    await _settle(tester);
    expect(find.byTooltip('App wechseln'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the commands for the selection come first on a phone', (
    tester,
  ) async {
    await _open(tester, phone);
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    final strip = find.byType(StudioRibbonStrip);
    Finder first(String tooltip) =>
        find.descendant(of: strip, matching: find.byTooltip(tooltip));
    expect(first('Bold').hitTestable(), findsOneWidget);
    expect(first('Bullets').hitTestable(), findsNothing);

    // Even when the row was scrolled away before.
    await tester.drag(strip, const Offset(-300, 0));
    await _settle(tester);
    expect(first('Bold').hitTestable(), findsNothing);
    word.insertTable(rows: 2, columns: 2, focusFirstCell: true);
    await _settle(tester);
    expect(first('Row below').hitTestable(), findsOneWidget);
    await tester.tap(first('Row below'));
    await _settle(tester);
    expect(word.tableAtCaret!.table.rows, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('all commands of a tab unfold on a phone', (tester) async {
    await _open(tester, phone);
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    final button = find.byKey(const ValueKey('studio-ribbon-all'));
    final panel = find.byKey(const ValueKey('studio-ribbon-unfolded'));
    expect(find.byTooltip('More commands'), findsNothing);
    await tester.tap(button);
    await _settle(tester);
    expect(panel, findsOneWidget);
    // The page can still be seen.
    expect(
      tester.getSize(find.byType(QudsWordEditor)).height,
      greaterThan(200),
    );

    final numbering = find.descendant(
      of: panel,
      matching: find.byTooltip('Numbering'),
    );
    await tester.ensureVisible(numbering);
    await _settle(tester);
    expect(tester.getSize(numbering).height, greaterThanOrEqualTo(44));
    await tester.tap(numbering);
    await _settle(tester);
    expect(word.canUndo, isTrue);

    // It stays for the next command and in the next tab, with names.
    await tester.tap(find.byKey(const ValueKey('ribbon-tab-insert')));
    await _settle(tester);
    expect(
      find.descendant(of: panel, matching: find.text('Picture')),
      findsOneWidget,
    );
    await tester.tap(button);
    await _settle(tester);
    expect(panel, findsNothing);
    expect(find.byType(StudioRibbonStrip), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the menu of mail accounts keeps within a phone', (tester) async {
    await _open(tester, phone);
    await _switchTo(tester, 'Mail');
    await tester.tap(find.byKey(const ValueKey('studio-mail-account-menu')));
    await _settle(tester);
    final texts = find.descendant(
      of: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_MenuPanel'),
      matching: find.byType(Text),
    );
    expect(texts, findsAtLeastNWidgets(2));
    for (final text in texts.evaluate()) {
      final box = tester.getRect(find.byWidget(text.widget));
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(phone.width));
    }

    // In the overview of the inboxes, the state is not squeezed by a button.
    await tester.tap(
      find.byKey(const ValueKey('studio-mail-unified-inbox-menu')),
    );
    await _settle(tester);
    await tester.tap(find.byTooltip('Inbox coverage'));
    await _settle(tester);
    expect(
      tester.getTopLeft(find.widgetWithText(TextButton, 'Open account')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('Inbox unavailable')).dy,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('undo in the title bar belongs to the PDF that is shown', (
    tester,
  ) async {
    await _open(tester, phone);
    final word = tester
        .widget<QudsWordEditor>(find.byType(QudsWordEditor))
        .controller;
    word.insertText('Kept');
    expect(word.canUndo, isTrue);
    await _switchTo(tester, 'PDF');
    final undo = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.undo),
        matching: find.byType(IconButton),
      ),
    );
    expect(undo.onPressed, isNull);
    expect(word.canUndo, isTrue);
  });

  testWidgets('the function guide opens a function in its list', (
    tester,
  ) async {
    await _open(tester, phone);
    await _switchTo(tester, 'Spreadsheets');
    final tab = find.byKey(const ValueKey('ribbon-tab-formulas'));
    await tester.ensureVisible(tab);
    await tester.pump();
    await tester.tap(tab);
    await _settle(tester);
    final commands = [
      ...tester.widgetList(find.byType(StudioCmd, skipOffstage: false)),
      for (final menu in tester.widgetList<StudioCommandMenu>(
        find.byType(StudioCommandMenu, skipOffstage: false),
      ))
        ...menu.commands,
    ].whereType<StudioCmd>();
    commands.firstWhere((c) => c.label == 'Function guide').onPressed!();
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Spreadsheet function guide'), findsOneWidget);
    expect(find.textContaining('SUM(number1'), findsOneWidget);
  });

  testWidgets('dialogs use the width of a phone', (tester) async {
    await _open(tester, phone);
    double margin() =>
        Theme.of(
          tester.element(find.byType(QudsWordEditor)),
        ).dialogTheme.insetPadding?.horizontal ??
        80;
    expect(margin(), 24);
    _resize(tester, const Size(900, 700));
    await _settle(tester);
    expect(margin(), 80);
  });
}
