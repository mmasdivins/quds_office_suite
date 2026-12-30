import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

class _Connector implements ReportSqlConnector {
  final List<ReportSqlQuery> asked = <ReportSqlQuery>[];

  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    asked.add(query);
    if (query.sql.contains('orders')) {
      return const ReportSqlResult(
        columns: <({String name, ReportDataType type})>[
          (name: 'number', type: ReportDataType.number),
        ],
        rows: <Map<String, Object?>>[
          <String, Object?>{'number': 1},
          <String, Object?>{'number': 2},
        ],
      );
    }
    final Object? n = query.parameters.values.first;
    return ReportSqlResult(
      columns: const <({String name, ReportDataType type})>[
        (name: 'lot', type: ReportDataType.text),
      ],
      rows: <Map<String, Object?>>[
        <String, Object?>{'lot': 'L$n'},
      ],
    );
  }
}

void main() {
  late ReportDesignerController c;
  late _Connector db;

  setUp(() {
    db = _Connector();
    c = ReportDesignerController()
      ..loadXml(
        '<QudsReport name="R"><Bands>'
        '<Detail dataSet="Data.lines" height="8mm"><Text name="ref" x="10mm" y="0" width="60mm" height="5mm">{{item.ref}}</Text></Detail>'
        '</Bands></QudsReport>',
      )
      ..sqlConnectors = <String, ReportSqlConnector>{'db': db}
      ..mockData = <String, Object?>{
        'lines': <Map<String, Object?>>[
          <String, Object?>{'ref': 'A'},
          <String, Object?>{'ref': 'B'},
        ],
      };
  });

  tearDown(() => c.dispose());

  List<Object?> lots(String table) => <Object?>[
    for (final Object? row in c.mockData[table]! as List<Object?>)
      for (final Object? lot
          in ((row! as Map<String, Object?>)['lots'] as List<Object?>? ??
              <Object?>[]))
        (lot! as Map<String, Object?>)['lot'],
  ];

  Finder key(String k) => find.byKey(ValueKey<String>(k));

  Future<void> pump(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1500, 950)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: QudsReportDesigner(controller: c))),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a query for each row goes inside of the band of the row', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    c.editQuery();
    await tester.pumpAndSettle();
    await tester.tap(key('query rows'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('lines').last);
    await tester.pumpAndSettle();
    await tester.enterText(key('query sql'), 'SELECT lot FROM lots WHERE r = ');
    await tester.pumpAndSettle();
    await tester.tap(key('insert ref'));
    await tester.pumpAndSettle();
    expect(find.textContaining('r = :ref'), findsOneWidget);
    expect(key('parameter ref'), findsNothing);
    await tester.tap(find.text('Create table'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportQueryEditor), findsNothing);
    expect(db.asked, hasLength(2));

    expect(c.template.dataSchema.tables.single.name, 'lines.lots');
    expect(c.template.variables, isEmpty);
    expect(lots('lines'), <String>['LA', 'LB']);
    final ReportBand inner = c.template.bands.last;
    expect((inner.level, inner.dataSet), (1, 'item.lots'));
    expect(inner.elements.single, isA<ReportTableElement>());
    c.undo();
    expect(c.template.bands, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a parameter can be an expression, and is edited again', (
    WidgetTester tester,
  ) async {
    c.template.dataSchema.tables.add(
      ReportDataTable(
        name: 'lines.lots',
        connection: 'db',
        sql: 'SELECT lot FROM lots WHERE r = :code',
        parameters: <String, String>{'code': 'LOWER(item.ref)'},
      ),
    );
    await pump(tester);
    c.editQuery('lines.lots');
    await tester.pumpAndSettle();
    expect(find.text('LOWER(item.ref)'), findsOneWidget);
    expect(find.text('La'), findsOneWidget);
    await tester.enterText(key('parameter code'), "CONCAT(item.ref, '1')");
    await tester.tap(find.text('Run query'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      c.template.dataSchema.tables.single.parameters,
      <String, String>{'code': "CONCAT(item.ref, '1')"},
    );
    expect(lots('lines'), <String>['LA1', 'LB1']);
    expect(tester.takeException(), isNull);
  });

  test('runs the queries around it first, and shows it in the data', () async {
    c
      ..addQueryTable('orders')
      ..setQuery('orders', sql: 'SELECT number FROM orders');
    c.template.dataSchema.tables.add(
      ReportDataTable(
        name: 'orders.lots',
        connection: 'db',
        sql: 'SELECT lot FROM lots WHERE n = :number',
      ),
    );
    expect(await c.runQuery('orders.lots'), isTrue);
    expect(lots('orders'), <String>['L1', 'L2']);
    expect(c.queryMessage('orders.lots'), isNull);
    c.selectDataTable('orders.lots');
    expect(c.dataTable.name, 'orders.lots');
    expect(c.dataTable.rows, hasLength(2));
    // New rows of the orders have no lots of the old ones.
    expect(await c.runQuery('orders'), isTrue);
    expect(lots('orders'), isEmpty);
    await c.loadQueries();
    expect(lots('orders'), <String>['L1', 'L2']);
    expect(c.unknownParameters('SELECT :number, :x', forEach: 'orders'), [
      'x',
    ]);
  });

  test('a list is not put inside of a table', () async {
    c.template.bands.single.elements
      ..clear()
      ..add(ReportTableElement(x: 0, y: 0, width: 100, height: 20));
    final ReportSqlResult r = await c.tryQuery(
      'SELECT lot FROM lots WHERE r = :ref',
      forEach: 'lines',
    );
    expect(
      c.saveQuery(
        'lines.lots',
        sql: 'SELECT lot FROM lots WHERE r = :ref',
        result: r,
        columns: <ReportDataColumn>[ReportDataColumn(name: 'lot')],
        print: <String>{'lot'},
      ),
      isTrue,
    );
    expect(c.template.bands, hasLength(1));
    expect(c.notice, contains('inside the rows of a table'));
  });
}
