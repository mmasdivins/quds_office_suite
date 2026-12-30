import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

class _Connector implements ReportSqlConnector {
  _Connector(this.result);

  ReportSqlResult result;
  final List<ReportSqlQuery> asked = <ReportSqlQuery>[];

  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    asked.add(query);
    return result;
  }
}

ReportSqlResult rows(int count, {bool truncated = false}) => ReportSqlResult(
  columns: const <({String name, ReportDataType type})>[
    (name: 'code', type: ReportDataType.text),
    (name: 'total', type: ReportDataType.number),
  ],
  rows: <Map<String, Object?>>[
    for (var i = 1; i <= count; i++)
      <String, Object?>{'code': 'C$i', 'total': i * 10},
  ],
  truncated: truncated,
);

String xml({
  String sql = 'SELECT code, total FROM orders WHERE total &gt; :min',
  String connection = 'connection="oracle"',
  String variables = '<Var name="min" type="number" value="5"/>',
}) =>
    '<QudsReport name="R" pageSize="A4">'
    '<Variables>$variables</Variables>'
    '<DataSchema><Table name="orders" $connection sql="$sql">'
    '<Column name="code"/><Column name="total" type="number"/>'
    '</Table></DataSchema>'
    '<Bands><Detail dataSet="orders" height="10mm">'
    '<Element type="Text" name="line" x="0mm" y="0mm" width="80mm" '
    'height="6mm">{{orders.code}}</Element></Detail></Bands></QudsReport>';

Matcher fails(String text) => throwsA(
  isA<ReportSqlException>().having(
    (ReportSqlException e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  test('finds parameters outside texts, comments and quoted names', () {
    expect(
      ReportSql.parameters('''
SELECT ':a', q'[it's :b]', nq'!:c!', "x:d", t.e -- :f
/* :g */ FROM t WHERE x = :one AND y = :Two OR z = :ONE'''),
      <String>['one', 'Two'],
    );
  });

  test('only accepts one query that reads', () {
    for (final String ok in <String>[
      'select 1 from dual',
      '-- note\n WITH a AS (SELECT 1 n FROM dual) SELECT * FROM a;  ',
      "SELECT 'delete; from x' \"update\" FROM t",
      'select updated, deleted_at from t',
    ]) {
      expect(ReportSql.check(ok), isNull, reason: ok);
    }
    for (final String bad in <String>[
      '',
      '-- nothing',
      'delete from t',
      'begin null; end;',
      'select 1 from dual; delete from t',
      'select * from t for update',
      'with a as (select 1 from dual) insert into t select * from a',
      'select s.nextval from dual',
    ]) {
      expect(ReportSql.check(bad), isNotNull, reason: bad);
    }
  });

  test('a list gives one parameter for each item', () {
    final ReportSqlQuery q = ReportSql.bind(
      'SELECT 1 FROM t WHERE a IN (:codes) AND b IN (:none) AND c = :p1_codes '
      'OR a IN (:CODES)',
      (String n) => switch (n.toLowerCase()) {
        'codes' => <Object?>['x', 'y'],
        'none' => <Object?>[],
        _ => 'z',
      },
    );
    expect(
      q.sql,
      'SELECT 1 FROM t WHERE a IN (:p2_codes, :p3_codes) AND b IN (NULL) '
      'AND c = :p1_codes OR a IN (:p2_codes, :p3_codes)',
    );
    expect(q.parameters, <String, Object?>{
      'p2_codes': 'x',
      'p3_codes': 'y',
      'p1_codes': 'z',
    });
  });

  test('connection and query survive a save', () {
    final QudsReportEngine engine = QudsReportEngine.fromPackage(
      QudsReportEngine.fromXml(xml()).toPackage(),
    );
    final ReportDataTable t = engine.template.dataSchema.tables.single;
    expect(t.connection, 'oracle');
    expect(t.sql, 'SELECT code, total FROM orders WHERE total > :min');
  });

  test('line breaks and quotes of the query survive a save', () {
    final QudsReportEngine engine = QudsReportEngine.fromXml(xml());
    const String sql = "SELECT 'a \"b\" <c>' code -- note\nFROM t\n\tWHERE 1=1";
    engine.template.dataSchema.tables.single.sql = sql;
    expect(
      QudsReportEngine.fromPackage(
        engine.toPackage(),
      ).template.dataSchema.tables.single.sql,
      sql,
    );
  });

  test('fills the tables with the rows of the queries', () async {
    final QudsReportEngine engine = QudsReportEngine.fromXml(xml());
    final _Connector oracle = _Connector(rows(3));
    final Map<String, Object?> host = <String, Object?>{'title': 'T'};
    final Map<String, Object?> data = await engine.loadQueries(
      <String, ReportSqlConnector>{'Oracle': oracle},
      data: host,
      maxRows: 100,
    );
    expect(oracle.asked.single.parameters, <String, Object?>{'min': 5});
    expect(oracle.asked.single.maxRows, 100);
    expect(data['title'], 'T');
    expect(data['orders'], hasLength(3));
    expect(host.keys, <String>['title']);
    expect(await engine.exportToPdf(data), isNotEmpty);
  });

  test('explains what is wrong', () async {
    Future<Object?> load(String x, [ReportSqlResult? r]) =>
        QudsReportEngine.fromXml(x).loadQueries(<String, ReportSqlConnector>{
          'oracle': _Connector(r ?? rows(1)),
        });
    await expectLater(
      load(xml(variables: '')),
      fails('orders: Parameter :min'),
    );
    await expectLater(
      load(xml(connection: 'connection="other"')),
      fails('Unknown connection "other"'),
    );
    expect(await load(xml(connection: '')), isNotNull);
    await expectLater(
      load(xml(), rows(2, truncated: true)),
      fails('more than 2 rows'),
    );
    await expectLater(
      load(
        xml(),
        const ReportSqlResult(
          columns: <({String name, ReportDataType type})>[
            (name: 'COUNT(*)', type: ReportDataType.number),
          ],
          rows: <Map<String, Object?>>[],
        ),
      ),
      fails('needs an alias'),
    );
  });

  test('uses the first rows when the host accepts it', () async {
    final List<String> cut = <String>[];
    final Map<String, Object?> data = await QudsReportEngine.fromXml(xml())
        .loadQueries(<String, ReportSqlConnector>{
          'oracle': _Connector(rows(2, truncated: true)),
        }, onTruncated: cut.add);
    expect(cut, <String>['orders']);
    expect(data['orders'], hasLength(2));
  });

  test('a query that writes is a problem of the report', () {
    expect(
      () => QudsReportEngine.fromXml(xml(sql: 'DELETE FROM orders')),
      throwsA(predicate((Object e) => '$e'.contains('SELECT or WITH'))),
    );
  });

  test('a derived report takes the query of its base', () {
    final QudsReportEngine base = QudsReportEngine.fromXml(xml());
    final ReportPackage child = ReportInheritance.derive(
      ReportPackage.decode(base.toPackage()),
      report: 'base',
      name: 'Child',
    );
    base.template.dataSchema.tables.single.sql = 'SELECT code FROM other';
    final QudsReportEngine opened = QudsReportEngine.fromPackage(
      child.encode(),
      baseResolver: (String _) => base.toPackage(),
    );
    expect(
      opened.template.dataSchema.tables.single.sql,
      'SELECT code FROM other',
    );
  });
}
