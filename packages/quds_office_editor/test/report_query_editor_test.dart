import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

class _Connector implements ReportSqlConnector {
  final List<ReportSqlQuery> asked = <ReportSqlQuery>[];
  String? error;
  ReportSqlResult? result;

  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    asked.add(query);
    if (error case final String e) {
      throw ReportSqlException(e);
    }
    if (result case final ReportSqlResult r) {
      return r;
    }
    return const ReportSqlResult(
      columns: <({String name, ReportDataType type})>[
        (name: 'code', type: ReportDataType.text),
        (name: 'client_name', type: ReportDataType.text),
        (name: 'total', type: ReportDataType.number),
      ],
      rows: <Map<String, Object?>>[
        <String, Object?>{'code': 'A1', 'client_name': 'Ann', 'total': 7.5},
        <String, Object?>{'code': 'B2', 'client_name': 'Bob', 'total': 8},
      ],
    );
  }
}

void main() {
  testWidgets('the host can put its help in the window', (
    WidgetTester tester,
  ) async {
    final ReportDesignerController c = ReportDesignerController()
      ..sqlConnectors = <String, ReportSqlConnector>{'oracle': _Connector()};
    addTearDown(c.dispose);
    int asked = 0;
    Future<void> pump(void Function(BuildContext)? onHelp) =>
        tester.pumpWidget(
          MaterialApp(
            home: ReportQueryEditor(controller: c, onHelp: onHelp),
          ),
        );
    await pump(null);
    expect(find.text('Help'), findsNothing);
    await pump((_) => asked++);
    await tester.tap(find.text('Help'));
    expect(asked, 1);
  });

  late ReportDesignerController c;
  late _Connector oracle;

  setUp(() {
    oracle = _Connector();
    c = ReportDesignerController()
      ..loadXml(
        '<QudsReport name="R"><Bands><PageHeader height="10mm"/><Detail height="10mm"/></Bands></QudsReport>',
      )
      ..sqlConnectors = <String, ReportSqlConnector>{'oracle': oracle}
      ..mockData = <String, Object?>{'company': 5};
  });

  tearDown(() => c.dispose());

  Future<void> pump(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1500, 950)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: QudsReportDesigner(controller: c))),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey<String>(k));

  testWidgets('a SELECT becomes a table on the page', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('+ Table from SQL'));
    await tester.pumpAndSettle();
    await tester.enterText(
      key('query sql'),
      'SELECT code, client_name, total FROM shop.orders WHERE company = :company AND day > :from_date',
    );
    await tester.pumpAndSettle();
    // The company is in the data; the date is not.
    expect(key('parameter from_date'), findsOneWidget);
    expect(key('parameter company'), findsNothing);
    await tester.enterText(key('parameter from_date'), '2026-01-31');
    await tester.tap(find.text('Run query'));
    await tester.pumpAndSettle();
    expect(oracle.asked.single.parameters, <String, Object?>{
      'company': 5,
      'from_date': DateTime(2026, 1, 31),
    });
    expect(find.text('Ann'), findsOneWidget);
    expect(c.template.dataSchema.tables, isEmpty);
    await tester.tap(key('print code'));
    await tester.enterText(key('title client_name'), 'Client');
    await tester.tap(find.text('Create table'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportQueryEditor), findsNothing);
    expect(oracle.asked, hasLength(1));

    final ReportDataTable t = c.template.dataSchema.table('orders')!;
    expect(t.columns.map((ReportDataColumn x) => x.name), <String>[
      'code',
      'client_name',
      'total',
    ]);
    final ReportVariable v = c.template.variables.single;
    expect((v.name, v.type, v.value, v.prompt), (
      'from_date',
      ReportVariableType.date,
      '2026-01-31',
      true,
    ));
    // It goes into the empty band there is.
    final ReportBand band = c.template.bands
        .where((ReportBand b) => b.kind == ReportBandKind.detail)
        .single;
    final ReportTableElement table =
        band.elements.single as ReportTableElement;
    expect(table.columns.map((ReportTableColumn x) => x.header), <String>[
      'Client',
      'Total',
    ]);
    expect(table.cells.last.format, 'n2');
    expect(c.primary, table);
    expect(c.mockData['orders'], hasLength(2));
    c.undo();
    expect(c.template.dataSchema.tables, isEmpty);
    expect(c.template.variables, isEmpty);
    expect(c.template.bands.last.elements, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test('the page goes on under a text that leaves its band', () {
    final ReportTemplate t = c.template;
    final ReportTextElement e = ReportTextElement(
      y: 10,
      width: 10,
      height: 300,
    );
    t.bands.first.elements.add(e);
    final double grown = ReportDesignLayout.of(t).slots.last.body.top;
    e.overhang = true;
    final ReportDesignLayout l = ReportDesignLayout.of(t);
    expect(l.slots.last.body.top, lessThan(grown));
    expect(l.height, l.slots.first.body.top + 310);
    expect(l.hit(l.elementRect(l.slots.first, e).bottomLeft + const Offset(2, -2))?.$2, e);
  });

  testWidgets('a document is left out of the table, for a Rich Text', (
    WidgetTester tester,
  ) async {
    oracle.result = ReportSqlResult(
      columns: const <({String name, ReportDataType type})>[
        (name: 'code', type: ReportDataType.text),
        (name: 'notes', type: ReportDataType.text),
        (name: 'remarks', type: ReportDataType.text),
      ],
      rows: <Map<String, Object?>>[
        <String, Object?>{'code': 'A1', 'notes': null, 'remarks': null},
        <String, Object?>{
          'code': 'B2',
          'notes': Uint8List.fromList(<int>[0x50, 0x4B, 3, 4]),
          'remarks': r'{\rtf1 Hello}',
        },
      ],
    );
    await pump(tester);
    c.editQuery();
    await tester.pumpAndSettle();
    await tester.enterText(key('query sql'), 'SELECT * FROM orders');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create table'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportQueryEditor), findsNothing);
    expect(c.template.dataSchema.table('orders')!.columns, hasLength(3));
    final ReportTableElement table = c.primary! as ReportTableElement;
    expect(table.columns.map((ReportTableColumn x) => x.header), <String>[
      'Code',
    ]);
    // Dragging the field makes the element that prints it.
    expect(
      c.insertItem(const ReportDragColumn('orders', 'remarks')),
      isA<ReportWordElement>(),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Create runs the query by itself, and stays when it fails', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    c.editQuery();
    await tester.pumpAndSettle();
    await tester.enterText(key('query sql'), 'DELETE FROM orders');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create table'));
    await tester.pumpAndSettle();
    expect(oracle.asked, isEmpty);
    expect(find.textContaining('SELECT or WITH'), findsOneWidget);
    oracle.error = 'ORA-00942';
    await tester.enterText(key('query sql'), 'SELECT * FROM orders');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('ORA-00942'), findsOneWidget);
    oracle.error = null;
    await tester.tap(key('query place'));
    await tester.enterText(key('query name'), 'mine');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create table'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportQueryEditor), findsNothing);
    expect(c.template.dataSchema.table('mine')!.columns, hasLength(3));
    expect(c.template.bands.last.elements, isEmpty);
  });

  testWidgets('Edit SQL keeps formats, titles and calculated columns', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    c
      ..addQueryTable('orders')
      ..setQuery('orders', sql: 'SELECT code, total FROM orders');
    await c.runQuery('orders');
    c.template.dataSchema.table('orders')!
      ..column('total')!.format = 'n3'
      ..column('code')!.description = 'Number'
      ..columns.add(ReportDataColumn(name: 'twice', expression: 'total * 2'));
    c.editQuery('orders');
    await tester.pumpAndSettle();
    expect(find.text('Number'), findsOneWidget);
    expect(key('query name'), findsNothing);
    await tester.enterText(key('query sql'), 'SELECT * FROM orders');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final ReportDataTable t = c.template.dataSchema.table('orders')!;
    expect(t.sql, 'SELECT * FROM orders');
    expect(t.column('total')!.format, 'n3');
    expect(t.column('code')!.description, 'Number');
    expect(t.columns.last.name, 'twice');
    expect(tester.takeException(), isNull);
  });

  test('names a table after what it reads from', () {
    expect(c.queryTableName('select a from "OWN"."CLIENTS" c'), 'clients');
    expect(
      c.queryTableName(
        "select extract(year from d), '-- from x' from (select 1 from inner_t) i",
      ),
      isNot('d'),
    );
    expect(
      c.queryTableName(
        'select (select max(x) from other) from main_t where a in (select b from z)',
      ),
      'main_t',
    );
    expect(c.queryTableName('select 1'), 'query');
    c.addQueryTable('clients');
    expect(c.queryTableName('select a from clients'), 'clients2');
  });

  testWidgets('a turned text is designed and edited', (
    WidgetTester tester,
  ) async {
    c.loadXml(
      '<QudsReport name="R"><Bands><Detail height="60mm"><Text name="t" x="5mm" y="0" width="6mm" height="60mm">Registered</Text>'
      '<Barcode name="b" x="20mm" y="0" width="12mm" height="50mm" rotation="90" value="ABC"/></Detail></Bands></QudsReport>',
    );
    await pump(tester);
    final ReportElement e = c.template.bands.first.elements.first;
    c
      ..select(e.id)
      ..setProperty('rotation', '90');
    expect((c.primary! as ReportTextElement).rotation, 90);
    await tester.pumpAndSettle();
    c.beginTextEdit(e.id);
    await tester.pumpAndSettle();
    c
      ..commitTextEdit()
      ..select(null)
      ..setProperty('language', 'ca');
    expect(c.template.formats.language, 'ca');
    expect(tester.takeException(), isNull);
  });
}
