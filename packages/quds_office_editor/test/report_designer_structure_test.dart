import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

const String _child = '''
<QudsReport name="taxes"><Bands><Detail dataSet="items" height="5mm">
  <Text name="rate" x="0mm" y="0mm" width="25mm" height="5mm">{{item.rate}}</Text>
</Detail></Bands></QudsReport>''';

const String _xml = '''
<QudsReport name="Offer" pageSize="A4">
  <Bands>
    <PageHeader height="20mm">
      <Text name="right" x="90mm" y="5mm" width="50mm" height="6mm">Second</Text>
      <Text name="left" x="10mm" y="5mm" width="50mm" height="6mm" visibleWhen="1 = 1">First</Text>
    </PageHeader>
    <Section><GroupHeader groupBy="item.customer" height="6mm"/>
      <Detail dataSource="Data.orders" height="10mm" beforePrint="band.visible = true;">
        <Text name="number" x="10mm" y="2mm" width="50mm" height="6mm">{{item.number}}</Text>
      </Detail><GroupFooter height="6mm"/></Section>
    <Section><Detail dataSet="item.lines" level="1" height="10mm">
      <Table name="grid" x="10mm" y="0mm" width="100mm" height="10mm">
        <Columns><Column width="50mm" header="Code"/><Column width="50mm" header="Amount"/></Columns>
        <Row><Cell field="item.code"/><Cell field="item.amount"/></Row>
      </Table>
    </Detail></Section>
    <Section><Detail dataSource="Data.taxes" height="20mm">
      <Subreport name="sub" template="taxes" x="10mm" y="2mm" width="50mm" height="6mm"/></Detail></Section>
    <PageFooter height="15mm"/>
  </Bands>
</QudsReport>''';

void main() {
  late ReportDesignerController c;

  Future<void> pump(WidgetTester tester, {Size size = const Size(1400, 900)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        home: QudsReportDesigner(controller: c, loadBundledFonts: false),
      ),
    );
  }

  setUp(() {
    c = ReportDesignerController.fromXml(_xml);
    c.template.subreports['taxes'] = _child;
  });
  tearDown(() => c.dispose());

  final Finder panel = find.byType(ReportStructurePanel);
  Finder row(String label) => find.descendant(
    of: panel,
    matching: find.textContaining(label, findRichText: true),
  );
  List<String> rows(WidgetTester tester) => <String>[
    for (final RichText t in tester.widgetList<RichText>(
      find.descendant(
        of: find.descendant(of: panel, matching: find.byType(ListView)),
        matching: find.byType(RichText),
      ),
    ))
      if (t.text.toPlainText() case final String s
          when s.length > 1 && s.codeUnitAt(0) < 0xE000)
        s,
  ];
  String id(String name) => c.template.elementNamed(name)!.$2.id;
  Future<void> open(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey<String>('open $key')));
    await tester.pump();
  }

  testWidgets('the tree follows the order in which the report prints', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    expect(rows(tester), <String>[
      'Report  Offer',
      'Page Header',
      'left  First',
      'right  Second',
      'Group Header  item.customer',
      'Detail  Data.orders',
      'number  {{item.number}}',
      'Detail  item.lines',
      'grid',
      'Group Footer',
      'Detail  Data.taxes',
      'sub',
      'Page Footer',
    ]);
    expect(
      tester.getTopLeft(row('item.lines')).dx,
      greaterThan(tester.getTopLeft(row('Data.orders')).dx),
    );
    await open(tester, 'e:${id('grid')}');
    await open(tester, 'e:${id('sub')}');
    expect(
      rows(tester),
      containsAllInOrder(<String>[
        'grid',
        'Code  {{item.code}}',
        'Amount  {{item.amount}}',
        'Group Footer',
        'sub',
        'Detail  items',
        'rate  {{item.rate}}',
        'Page Footer',
      ]),
    );
    await open(tester, 'b:detail:0');
    expect(row('item.lines'), findsNothing);
    expect(row('number'), findsNothing);
    expect(row('Data.taxes'), findsOneWidget);
    // The fonts of the system may still come in.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('a click selects, and the canvas selects in the tree', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    final int before = c.revealSerial;
    await tester.tap(row('Data.taxes'));
    await tester.pump();
    expect(c.selection, isEmpty);
    expect(c.currentBand!.dataSet, 'Data.taxes');
    expect((c.revealSerial, c.revealSection), (before + 1, 2));

    await tester.tap(row('left'));
    await tester.pump();
    expect(c.selection, <String>[id('left')]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(row('right'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(c.selection, hasLength(2));
    // One of several that are selected stays alone.
    await tester.tap(row('left'));
    await tester.pump();
    expect(c.selection, <String>[id('left')]);

    // A column selects its table.
    await open(tester, 'e:${id('grid')}');
    await tester.tap(row('Amount'));
    await tester.pump();
    expect(c.selection, <String>[id('grid')]);

    // Selected elsewhere, it opens what it is in.
    await open(tester, 'b:detail:0');
    expect(row('number'), findsNothing);
    c.select(id('number'));
    await tester.pumpAndSettle();
    expect(row('number'), findsOneWidget);

    await tester.tap(row('Offer'));
    await tester.pump();
    expect(c.selection, isEmpty);
    expect(c.selectedBand, isNull);
  });

  testWidgets('a double click edits; a right click opens the menu', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    await tester.tap(row('left'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(row('left'));
    await tester.pump();
    expect(c.editingId, id('left'));
    c.cancelTextEdit();

    await tester.tap(row('right'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(c.selection, <String>[id('right')]);
    expect(find.text('Bring to front'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(row('right'), findsNothing);

    await tester.tap(row('sub'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(row('sub'));
    await tester.pumpAndSettle();
    expect(c.subreport, isNotNull);
    expect(row('rate'), findsOneWidget);
    c.closeSubreport();
    await tester.pumpAndSettle();
  });

  testWidgets('the search keeps the keys, and shows where things are', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    await tester.tap(row('left'));
    await tester.pump();
    final Finder find_ = find.byKey(const ValueKey<String>('findStructure'));
    await tester.tap(find_, warnIfMissed: false);
    await tester.pump();
    await tester.enterText(find_, 'amount');
    await tester.pump();
    expect(rows(tester), <String>[
      'Report  Offer',
      'Detail  Data.orders',
      'Detail  item.lines',
      'grid',
      'Amount  {{item.amount}}',
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(c.template.elementNamed('left'), isNotNull);
  });

  testWidgets('scripts, conditions and what is inherited have a mark', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    Finder mark(String kind, String key) =>
        find.byKey(ValueKey<String>('$kind $key'));
    expect(mark('visible', 'e:${id('left')}'), findsOneWidget);
    expect(mark('visible', 'e:${id('right')}'), findsNothing);
    await tester.tap(mark('script', 'b:detail:0'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportScriptEditor), findsOneWidget);
    expect(find.text('band.visible = true;'), findsOneWidget);

    final Uint8List base = ReportPackage(xml: _xml).encode();
    c.dispose();
    c = ReportDesignerController()
      ..baseResolver = ((_) => base)
      ..loadDerived(base, report: 'base', name: 'Derived');
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    final Finder number = mark('inherited', 'e:${id('number')}');
    expect(tester.widget<Icon>(number).icon, Icons.link);
    expect(mark('inherited', 'b:detail:0'), findsOneWidget);
    c
      ..select(id('number'))
      ..setProperty('fontSize', '20');
    await tester.pump();
    expect(tester.widget<Icon>(number).icon, Icons.edit);
  });

  testWidgets('narrow windows open it with its button', (
    WidgetTester tester,
  ) async {
    await pump(tester, size: const Size(1100, 800));
    expect(panel, findsNothing);
    await pump(tester);
    await tester.pump();
    expect(panel, findsOneWidget);
    expect(find.byType(ReportFieldPanel), findsOneWidget);
  });
}
