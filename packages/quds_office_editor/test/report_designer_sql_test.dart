import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

class _Connector implements ReportSqlConnector {
  final List<ReportSqlQuery> asked = <ReportSqlQuery>[];
  String? error;
  bool truncated = false;
  List<({String name, ReportDataType type})> columns =
      <({String name, ReportDataType type})>[
        (name: 'code', type: ReportDataType.text),
        (name: 'total', type: ReportDataType.number),
      ];

  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    asked.add(query);
    if (error case final String e) {
      throw ReportSqlException(e);
    }
    return ReportSqlResult(
      columns: columns,
      rows: <Map<String, Object?>>[
        <String, Object?>{'code': 'SECRET', 'total': 7},
        <String, Object?>{'code': 'OTHER', 'total': 8},
      ],
      truncated: truncated,
    );
  }
}

const String _xml = '''
<QudsReport name="R">
  <Variables><Var name="min" type="number" value="5"/></Variables>
  <Bands><Detail dataSet="orders" height="10mm">
    <Element type="Text" name="line" x="15mm" y="0mm" width="80mm" height="6mm">{{orders.code}}</Element>
  </Detail></Bands>
</QudsReport>''';

void main() {
  late ReportDesignerController c;
  late _Connector oracle;

  Set<String> keys() => <String>{
    for (final ReportProperty p in c.properties) p.key,
  };

  setUp(() {
    oracle = _Connector();
    c = ReportDesignerController()
      ..loadXml(_xml)
      ..sqlConnectors = <String, ReportSqlConnector>{'oracle': oracle};
  });

  tearDown(() => c.dispose());

  Future<void> addOrders() async {
    c
      ..addQueryTable('orders')
      ..setQuery('orders', sql: 'SELECT code, total FROM o WHERE t > :min');
    expect(await c.runQuery('orders'), isTrue);
  }

  test('a query gives the columns and rows of its table', () async {
    await addOrders();
    final ReportDataTable t = c.template.dataSchema.table('orders')!;
    expect(t.connection, 'oracle');
    expect(
      t.columns.map((ReportDataColumn x) => '${x.name}:${x.type.name}'),
      <String>['code:text', 'total:number'],
    );
    expect(oracle.asked.single.parameters, <String, Object?>{'min': 5});
    expect(c.mockData['orders'], hasLength(2));
    c.undo();
    expect(c.template.dataSchema.table('orders')!.columns, isEmpty);
  });

  test('running again keeps formats and calculated columns', () async {
    await addOrders();
    final ReportDataTable t = c.template.dataSchema.table('orders')!;
    t.column('total')!.format = 'n2';
    t.columns.add(ReportDataColumn(name: 'double', expression: 'total * 2'));
    oracle.columns = <({String name, ReportDataType type})>[
      (name: 'total', type: ReportDataType.number),
      (name: 'day', type: ReportDataType.date),
    ];
    expect(await c.runQuery('orders'), isTrue);
    final ReportDataTable now = c.template.dataSchema.table('orders')!;
    expect(now.columns.map((ReportDataColumn x) => x.name), <String>[
      'total',
      'day',
      'double',
    ]);
    expect(now.column('total')!.format, 'n2');
  });

  test('rows of the database are not saved nor edited', () async {
    await addOrders();
    bool saved() =>
        latin1.decode(c.toPackage()).contains('SECRET') ||
        '${ReportPackage.decode(c.toPackage()).sampleData}'.contains('SECRET');
    expect(saved(), isFalse);
    c.selectDataTable('orders');
    expect(c.canEditDataCell(0, 0), isFalse);
    expect(c.addDataRow(table: 'orders'), isFalse);
    expect(c.removeDataRows(<int>[0], table: 'orders'), isFalse);
    expect(c.addDataTable('notes'), isTrue);
    expect(c.addDataRow(table: 'notes'), isTrue);
    expect(saved(), isFalse);
    expect(c.mockData['orders'], hasLength(2));
    c.loadXml(_xml);
    expect('${c.mockData}', isNot(contains('SECRET')));
  });

  test('explains a failure, and that rows are missing', () async {
    c.addQueryTable('orders');
    c.setQuery('orders', sql: 'DELETE FROM o');
    expect(c.notice, contains('SELECT or WITH'));
    expect(await c.runQuery('orders'), isFalse);
    expect(oracle.asked, isEmpty);
    c.setQuery('orders', sql: 'SELECT 1 FROM o');
    oracle.error = 'ORA-00942';
    expect(await c.runQuery('orders'), isFalse);
    expect(c.notice, 'ORA-00942');
    expect(c.queryMessage('orders'), 'ORA-00942');
    oracle
      ..error = null
      ..truncated = true;
    expect(await c.runQuery('orders'), isTrue);
    expect(c.notice, 'Showing the first 2 rows');
    expect(c.queryMessage('orders'), isNull);
    await expectLater(c.loadQueries(), throwsA(isA<ReportSqlException>()));
  });

  test('without connectors there is no SQL', () {
    c
      ..mode = ReportDesignMode.data
      ..addDataTable('notes');
    expect(keys(), contains('data.query+'));
    c.sqlConnectors = const <String, ReportSqlConnector>{};
    expect(keys(), isNot(contains('data.query+')));
    expect(c.addQueryTable('more'), isFalse);
  });

  testWidgets('the data panel edits the query, the preview runs it', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: QudsReportDesigner(controller: c)),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    c.mode = ReportDesignMode.data;
    await tester.pumpAndSettle();
    c.setProperty('data.query+', 'orders');
    await tester.pumpAndSettle();
    expect(keys(), containsAll(<String>['data.connection', 'data.sql']));
    expect(keys(), isNot(contains('data.row+')));
    // The new table asks for its query right away.
    c.propertyEditor.replaceRange(
      0,
      c.propertyEditor.formulaBar.length,
      'SELECT code\nFROM o WHERE t > :min',
    );
    c.commitPropertyEdit();
    await tester.pumpAndSettle();
    expect(
      keys(),
      containsAll(<String>['data.sql.parameters', 'data.sql.run']),
    );
    c.setProperty('data.sql.run', '');
    await tester.pumpAndSettle();
    expect(oracle.asked, hasLength(1));
    c.setProperty('data.sql.run', '');
    await tester.pumpAndSettle();
    final int asked = oracle.asked.length;
    oracle.error = 'ORA-00942';
    c.mode = ReportDesignMode.design;
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(ReportDesignerCanvas)));
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(c.mode, isNot(ReportDesignMode.preview));
    oracle.error = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(c.mode, ReportDesignMode.preview);
    expect(oracle.asked, hasLength(asked + 2));
    expect(oracle.asked.last.maxRows, isNull);
    expect(tester.takeException(), isNull);
  });
}
