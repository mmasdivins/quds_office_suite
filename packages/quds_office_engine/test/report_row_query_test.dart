import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// Answers with the rows that [answer] gives for the parameters of a query.
class _Connector implements ReportSqlConnector {
  _Connector(this.answer);

  final List<Map<String, Object?>> Function(ReportSqlQuery q) answer;
  final List<ReportSqlQuery> asked = <ReportSqlQuery>[];

  @override
  Future<ReportSqlResult> run(ReportSqlQuery query) async {
    asked.add(query);
    final List<Map<String, Object?>> rows = answer(query);
    return ReportSqlResult(
      columns: <({String name, ReportDataType type})>[
        for (final String k in rows.firstOrNull?.keys ?? const <String>[])
          (name: k, type: ReportDataType.text),
      ],
      rows: rows,
    );
  }
}

class _Batches extends _Connector implements ReportSqlBatchConnector {
  _Batches(super.answer);

  final List<int> sizes = <int>[];

  @override
  Future<List<ReportSqlResult>> runAll(List<ReportSqlQuery> queries) async {
    sizes.add(queries.length);
    return <ReportSqlResult>[
      for (final ReportSqlQuery q in queries) await run(q),
    ];
  }
}

QudsReportEngine engine(
  String tables, {
  String bands = '<Detail height="5mm"/>',
}) => QudsReportEngine.fromXml(
  '<QudsReport name="R" pageSize="A4">'
  '<Variables><Var name="year" type="number" value="2026"/></Variables>'
  '<DataSchema>$tables</DataSchema><Bands>$bands</Bands></QudsReport>',
);

const String _lots =
    '<Table name="lines.lots" connection="db" '
    'sql="SELECT lot FROM lots WHERE ref = :ref AND year = :year"/>';

Map<String, Object?> lines(List<String> refs) => <String, Object?>{
  'lines': <Map<String, Object?>>[
    for (final String r in refs) <String, Object?>{'ref': r, 'qty': '2'},
  ],
};

List<Map<String, Object?>> _twoLots(ReportSqlQuery q) => <Map<String, Object?>>[
  for (int i = 1; i <= 2; i++)
    <String, Object?>{'lot': '${q.parameters['ref']}-$i'},
];

Matcher fails(String text) => throwsA(
  isA<ReportSqlException>().having(
    (ReportSqlException e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  test('runs once for each value, and gives each row its own rows', () async {
    final _Connector db = _Connector(_twoLots);
    final Map<String, Object?> data = lines(<String>['A', 'B', 'A']);
    final Map<String, Object?> out = await engine(_lots).loadQueries(
      <String, ReportSqlConnector>{'db': db},
      data: data,
    );
    expect(
      db.asked.map((ReportSqlQuery q) => q.parameters),
      <Map<String, Object?>>[
        <String, Object?>{'ref': 'A', 'year': 2026},
        <String, Object?>{'ref': 'B', 'year': 2026},
      ],
    );
    final List<Object?> rows = out['lines']! as List<Object?>;
    List<Object?> lots(int i) =>
        (rows[i]! as Map<String, Object?>)['lots']! as List<Object?>;
    expect((lots(1).last! as Map<String, Object?>)['lot'], 'B-2');
    expect(lots(0), lots(2));
    expect(identical(lots(0).first, lots(2).first), isFalse);
    // What the host gave stays as it was.
    expect((data['lines']! as List<Object?>).first, isNot(contains('lots')));
  });

  test('prints the rows inside of their row, with totals', () async {
    final QudsReportEngine e = engine(
      '<Table name="lines"><Column name="qty" type="number"/></Table>'
      '<Table name="lines.lots" connection="db" sql="SELECT 1 FROM t WHERE r = :ref">'
      '<Column name="kg" type="number"/>'
      '<Column name="all" type="number" expression="item.kg * Parent.qty"/></Table>',
      bands:
          '<Section dataSet="lines"><Detail height="5mm">'
          '<Text name="a" x="0mm" y="0mm" width="90mm" height="5mm">{{item.ref}}: {{SUM(item.lots.kg)}}</Text></Detail></Section>'
          '<Section dataSet="item.lots"><Detail level="1" height="5mm">'
          '<Text name="b" x="0mm" y="0mm" width="90mm" height="5mm">{{item.lot}} {{item.all}}</Text></Detail></Section>',
    );
    final _Connector db = _Connector(
      (ReportSqlQuery q) => q.parameters['ref'] == 'B'
          ? <Map<String, Object?>>[]
          : <Map<String, Object?>>[
              <String, Object?>{'lot': 'x', 'kg': '3'},
              <String, Object?>{'lot': 'y', 'kg': '4'},
            ],
    );
    final Map<String, Object?> data = await e.loadQueries(
      <String, ReportSqlConnector>{'db': db},
      data: lines(<String>['A', 'B']),
    );
    expect(
      <String>[
        for (final ReportTextPrimitive t
            in e
                .layout(data)
                .pages
                .single
                .primitives
                .whereType<ReportTextPrimitive>())
          t.text,
      ],
      <String>['A: 7', 'x 6', 'y 8', 'B: 0'],
    );
  });

  test('queries over several levels, in the order they need', () async {
    final _Connector db = _Connector(
      (ReportSqlQuery q) => switch (q.sql) {
        'SELECT orders' => <Map<String, Object?>>[
          <String, Object?>{'id': 1},
          <String, Object?>{'id': 2},
        ],
        'SELECT head' => <Map<String, Object?>>[
          <String, Object?>{'client': 'Ann'},
        ],
        'SELECT :id' => <Map<String, Object?>>[
          <String, Object?>{'line': 'L${q.parameters['id']}'},
        ],
        _ => <Map<String, Object?>>[
          <String, Object?>{'got': q.parameters.values.join('/')},
        ],
      },
    );
    final Map<String, Object?> out =
        await engine(
          '<Table name="orders.lines.lots" sql="SELECT :line, :id, :client, :both">'
          '<Param name="client" value="Data.head[0].client"/>'
          '<Param name="both" value="CONCAT(LOWER(item.line), Parent.id)"/></Table>'
          '<Table name="orders.lines" sql="SELECT :id"/>'
          '<Table name="orders" sql="SELECT orders"/>'
          '<Table name="head" sql="SELECT head"/>',
        ).loadQueries(<String, ReportSqlConnector>{'db': db});
    final List<String> got = <String>[];
    for (final Object? o in out['orders']! as List<Object?>) {
      for (final Object? l
          in (o! as Map<String, Object?>)['lines']! as List<Object?>) {
        for (final Object? x
            in (l! as Map<String, Object?>)['lots']! as List<Object?>) {
          got.add('${(x! as Map<String, Object?>)['got']}');
        }
      }
    }
    expect(got, <String>['L1/1/Ann/l11', 'L2/2/Ann/l22']);
  });

  test('a calculated column is a parameter, and data of the engine', () async {
    final _Connector db = _Connector(_twoLots);
    final QudsReportEngine e = engine(
      '<Table name="lines"><Column name="code" expression="UPPER(item.ref)"/></Table>'
      '<Table name="lines.lots" sql="SELECT :code"/>',
    )..data.values.addAll(lines(<String>['a']));
    final Map<String, Object?> out = await e.loadQueries(
      <String, ReportSqlConnector>{'db': db},
    );
    expect(db.asked.single.parameters, <String, Object?>{'code': 'A'});
    expect(out['lines'], hasLength(1));
    expect((e.data.values['lines']! as List<Object?>).single, hasLength(2));
  });

  test('a parameter with an expression also works at the top', () async {
    final _Connector db = _Connector(_twoLots);
    await engine(
      '<Table name="t" sql="SELECT :ref"><Param name="REF" value="Data.head.number"/></Table>',
    ).loadQueries(
      <String, ReportSqlConnector>{'db': db},
      data: <String, Object?>{
        'head': <String, Object?>{'number': 'N7'},
      },
    );
    expect(db.asked.single.parameters, <String, Object?>{'ref': 'N7'});
  });

  test('batches, limits and problems', () async {
    final _Batches db = _Batches(_twoLots);
    final Map<String, ReportSqlConnector> on = <String, ReportSqlConnector>{
      'db': db,
    };
    await engine(_lots).loadQueries(
      on,
      data: lines(<String>[for (int i = 0; i < 450; i++) 'R$i']),
    );
    expect(db.sizes, <int>[200, 200, 50]);
    await expectLater(
      engine(_lots).loadQueries(
        on,
        data: lines(<String>[for (int i = 0; i < 5001; i++) 'R$i']),
      ),
      fails('lines.lots: The query would run more than 5000 times'),
    );
    final Map<String, Object?> three = lines(<String>['A', 'B', 'C']);
    await expectLater(
      engine(_lots).loadQueries(on, data: three, maxRows: 5),
      fails('more than 5 rows'),
    );
    final List<String> cut = <String>[];
    await engine(
      _lots,
    ).loadQueries(on, data: three, maxRows: 5, onTruncated: cut.add);
    expect(cut, <String>['lines.lots']);
    await expectLater(
      engine(
        '<Table name="lines.lots" sql="SELECT :other"/>',
      ).loadQueries(on, data: three),
      fails(':other is not a column of the row'),
    );
    // No rows, nothing to ask.
    db.asked.clear();
    await engine(_lots).loadQueries(on, data: lines(<String>[]));
    expect(db.asked, isEmpty);

    final QudsReportEngine e = engine(_lots);
    final ReportRowQueryResult first = await e.runRowQuery(
      e.template.dataSchema.tables.single,
      on,
      data: lines(<String>['A', 'A', 'B']),
      maxParents: 2,
    );
    expect((first.runs, first.byRow.length, first.all.rows.length), (1, 2, 4));
    await expectLater(
      e.runQuery(e.template.dataSchema.tables.single, on, data: lines([])),
      fails('"lines" has no rows'),
    );
  });

  test('parameters are saved, checked and inherited', () {
    const String table =
        '<Table name="a.b" sql="SELECT :x, :y"><Param name="x" value="item.x"/><Param name="y" value="1"/></Table>';
    final ReportTemplate t = engine(table).template;
    final ReportTemplate again = QudsReportEngine.fromXml(
      const QudsReportXmlWriter().write(t),
    ).template;
    expect(again.dataSchema.tables.single.parameters, <String, String>{
      'x': 'item.x',
      'y': '1',
    });
    expect(again.dataSchema.tables.single.columns, isEmpty);
    expect(
      () => engine(table.replaceAll('item.x', 'item.(')),
      throwsA(isA<Object>()),
    );
  });
}
