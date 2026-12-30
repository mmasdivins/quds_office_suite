import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// A one-text detail band over `items`, plus what the test adds.
String _report({
  String script = '',
  String bandAttrs = '',
  String textAttrs = '',
  String text = '{{item.name}}',
  String before = '',
  String after = '',
  String variables = '',
}) =>
    '''
<QudsReport name="R">
  <Variables>$variables</Variables>
  <Script><![CDATA[$script]]></Script>
  <Bands>
    $before
    <Detail dataSet="items" height="10mm" $bandAttrs>
      <Element type="Text" name="line" x="15mm" y="0mm" width="80mm" height="6mm" $textAttrs>$text</Element>
    </Detail>
    $after
  </Bands>
</QudsReport>''';

final Map<String, Object?> _items = <String, Object?>{
  'items': <Object?>[
    <String, Object?>{'name': 'one', 'total': 10},
    <String, Object?>{'name': 'two', 'total': -5},
    <String, Object?>{'name': 'three', 'total': 20},
  ],
};

QudsReportEngine _engine(
  String xml, {
  bool strict = false,
  Map<String, Object?>? variables,
}) => QudsReportEngine(
  QudsReportXmlParser().parse(xml).templateOrThrow,
  strict: strict,
  variables: variables,
  clock: () => DateTime(2026, 1, 2),
);

ReportDocumentLayout _layout(String xml, [Map<String, Object?>? data]) =>
    _engine(xml).layout(data ?? _items);

List<ReportTextPrimitive> _prints(ReportDocumentLayout l, [int? page]) =>
    <ReportTextPrimitive>[
      for (final ReportPageLayout p in l.pages)
        if (page == null || p.pageNumber == page)
          ...p.primitives.whereType<ReportTextPrimitive>(),
    ];

List<String> _texts(ReportDocumentLayout l, [int? page]) => <String>[
  for (final ReportTextPrimitive p in _prints(l, page)) p.text,
];

/// Without the one about fonts, which these tests do not register.
List<String> _warnings(ReportDocumentLayout l) => <String>[
  for (final String w in l.warnings)
    if (!w.startsWith('No font')) w,
];

/// What [script] returns, through a function.
String _value(String script) => _texts(
  _layout(
    _report(script: 'function f() { $script }', text: '{{f()}}'),
    <String, Object?>{
      'items': <Object?>[
        <String, Object?>{'name': 'x'},
      ],
    },
  ),
).join(' ');

void main() {
  group('language', () {
    test('conditions, loops, and functions', () {
      expect(
        _value('var s = 0; for (var i = 1; i <= 4; i++) s += i; return s;'),
        '10',
      );
      expect(
        _value('''
          var s = '';               // text
          foreach (var r in items) { s += r.name; }
          /* nothing ; } */
          var i = 0;
          while (true) {
            i++;
            if (i == 2) { continue; }
            if (i > 4) { break; } else s += i;
          }
          return s + ';}';'''),
        'x134;}',
      );
      expect(_value('var n; n += 2; n *= 6; n -= 2; n /= 4; return n;'), '2.5');
    });

    test('functions call each other and themselves', () {
      final String xml = _report(
        script: '''
          function fact(n) { if (n < 2) { return 1; } return n * fact(n - 1); }
          function label(n) { return 'f=' + fact(n); }''',
        text: '{{label(5)}}',
      );
      expect(_texts(_layout(xml)).first, 'f=120');
    });

    test('mistakes give the line', () {
      String? problem(String s) => ReportScriptCode.check(s)?.toString();
      expect(problem('var a = 1;\nif (a > 0 { a = 2; }'), startsWith('Line 2'));
      expect(problem('var a = 1;\n\na = (2 + ;'), startsWith('Line 3'));
      expect(problem('var a = 1;\na == 2;'), startsWith('Line 2'));
      expect(problem('break;'), contains('loops'));
      expect(problem('item.total = 3;'), contains('data'));
      expect(problem('function SUM(a) { }'), contains('function of the'));
      expect(problem('function f() { \n'), contains('}'));
      expect(problem('var item = 3;'), contains('reserved'));
      expect(problem('if (1) { '), startsWith('Line 1'));
      expect(problem('else { }'), contains('else'));
      expect(problem('var a = "x;'), startsWith('Line 1'));
      expect(
        ReportScriptCode.check('function f() {}', allowFunctions: false),
        isNotNull,
      );
    });

    test('a script that does not end is stopped', () {
      final ReportDocumentLayout l = _layout(
        _report(bandAttrs: 'beforePrint="while (true) { }"'),
      );
      expect(_warnings(l).single, contains('too long'));
      expect(_texts(l), <String>['one', 'two', 'three']);
      final ReportDocumentLayout deep = _layout(
        _report(script: 'function f() { return f(); }', text: '{{f()}}'),
      );
      expect(_warnings(deep).first, contains('too often'));
      final ReportDocumentLayout big = _layout(
        _report(script: "var s = 'abcdefgh'; while (true) { s += s; }"),
      );
      expect(_warnings(big).single, contains('too long'));
    });
  });

  group('elements', () {
    test('a change is for that row only', () {
      final ReportDocumentLayout l = _layout(
        _report(
          textAttrs:
              'beforePrint="if (item.total &lt; 0) '
              "{ this.color = '#C00000'; this.bold = true; this.x = 30; }\"",
        ),
      );
      expect(_warnings(l), isEmpty);
      final List<ReportTextPrimitive> p = _prints(l);
      expect(p[1].color, const ReportColor(0xFFC00000));
      expect(p[0].color, isNot(p[1].color));
      expect(p[2].color, p[0].color);
      expect(
        p[1].bounds.left - p[0].bounds.left,
        closeTo(ReportUnits.parse('15mm'), 0.01),
      );
      expect(p[2].bounds.left, p[0].bounds.left);
    });

    test('reads and writes the text', () {
      final ReportDocumentLayout l = _layout(
        _report(
          textAttrs:
              "beforePrint=\"this.text = this.text + '!'; "
              "if (line.text == 'two!') line.text = 'a {{b}} c';\"",
        ),
      );
      expect(_warnings(l), isEmpty);
      expect(_texts(l), <String>['one!', 'a {{b}} c', 'three!']);
    });

    test('a number stays a number in Excel', () {
      final ReportFlowBand row =
          _layout(
                _report(
                  textAttrs: 'beforePrint="this.value = item.total * 2;"',
                ),
              ).flow.first
              as ReportFlowBand;
      expect(
        (row.items.single as ReportFlowText).value,
        const ReportNumber(20),
      );
    });

    test('hides elements and rows', () {
      expect(
        _texts(
          _layout(
            _report(
              textAttrs: 'beforePrint="this.visible = item.total &gt; 0;"',
            ),
          ),
        ),
        <String>['one', 'three'],
      );
      final ReportDocumentLayout l = _layout(
        _report(bandAttrs: 'beforePrint="band.visible = item.total &gt; 0;"'),
      );
      expect(_texts(l), <String>['one', 'three']);
      // The row takes no room either.
      final List<ReportTextPrimitive> p = _prints(l);
      expect(
        p[1].bounds.top - p[0].bounds.top,
        closeTo(ReportUnits.parse('10mm'), 0.01),
      );
    });

    test('data wins over an element with the same name', () {
      final ReportDocumentLayout l = _layout(
        _report(textAttrs: 'beforePrint="this.text = line.text;"'),
        <String, Object?>{
          'line': <String, Object?>{'text': 'data'},
          'items': _items['items'],
        },
      );
      expect(_texts(l).toSet(), <String>{'data'});
    });

    test('unknown names, properties, and values are reported once', () {
      final ReportDocumentLayout l = _layout(
        _report(
          bandAttrs: 'beforePrint="nobody.color = \'red\';"',
          textAttrs: 'beforePrint="\n\nthis.color = \'reddish\';"',
        ),
      );
      expect(_warnings(l), hasLength(2));
      expect(_warnings(l)[0], contains('nobody'));
      expect(_warnings(l)[1], contains('Text "line"'));
      expect(_warnings(l)[1], contains('reddish'));
      expect(_texts(l), <String>['one', 'two', 'three']);
      expect(
        () => _engine(
          _report(bandAttrs: 'beforePrint="total = 1;"'),
          strict: true,
        ).layout(_items),
        throwsA(isA<ReportExpressionException>()),
      );
    });

    test('the report script changes the design; the template stays', () {
      final QudsReportEngine engine = _engine(
        _report(script: "line.color = '#00FF00'; log('ran');"),
      );
      final String before = const QudsReportXmlWriter().write(engine.template);
      final ReportDocumentLayout l = engine.layout(_items);
      expect(_warnings(l), <String>['ran']);
      expect(
        _prints(l).map((ReportTextPrimitive p) => p.color).toSet(),
        <ReportColor>{const ReportColor(0xFF00FF00)},
      );
      expect(const QudsReportXmlWriter().write(engine.template), before);
    });
  });

  group('tables', () {
    String table(String event) =>
        '''
<QudsReport name="T"><Bands>
  <Detail dataSet="items" height="20mm">
    <Element type="Table" name="grid" x="15mm" y="0mm" width="100mm" height="10mm" $event>
      <Columns><Column width="50mm" header="Name"/><Column width="50mm" header="Total"/></Columns>
      <Row><Cell field="item.name"/><Cell field="item.total"/></Row>
    </Element>
  </Detail>
</Bands></QudsReport>''';

    test('the script runs for each row', () {
      final ReportDocumentLayout l = _layout(
        table(
          "beforePrint=\"if (item.total &lt; 0) { this.cells[1].color = 'red'; "
          "this.cells[0].text = this.cells[0].text + '*'; } "
          "if (item.name == 'three') this.visible = false;\"",
        ),
      );
      expect(_warnings(l), isEmpty);
      expect(_texts(l), <String>['Name', 'Total', 'one', '10', 'two*', '-5']);
      final List<ReportTextPrimitive> p = _prints(l);
      expect(p[5].color, ReportColor.tryParse('red'));
      expect(p[3].color, isNot(p[5].color));
    });

    test('the example of the README', () {
      final QudsReportEngine engine = _engine(
        table(
              'beforePrint="if (item.cancelled) { this.visible = false; } '
              'if (item.total &gt; 15) '
              "{ this.cells[1].background = '#FFF2CC'; }\" "
              'afterPrint="running += item.total;"',
            )
            .replaceFirst('<Bands>', '''
<Script>
var running = 0;
function level(amount) {
  if (amount &gt; 1000) { return 'high'; }
  return 'normal';
}</Script><Bands>''')
            .replaceFirst(
              '</Bands>',
              '''
<PageFooter height="8mm"><Element type="Text" x="15mm" y="0mm" width="80mm" height="6mm">Carried over: {{running}} {{level(running)}}</Element></PageFooter></Bands>''',
            ),
      );
      final Map<String, Object?> data = <String, Object?>{
        'items': <Object?>[
          <String, Object?>{'name': 'a', 'total': 20, 'cancelled': false},
          <String, Object?>{'name': 'b', 'total': 7, 'cancelled': true},
          <String, Object?>{'name': 'c', 'total': 1, 'cancelled': false},
        ],
      };
      expect(engine.validate(), isEmpty);
      final ReportDocumentLayout l = engine.layout(data);
      expect(_warnings(l), isEmpty);
      expect(_texts(l), <String>[
        'Name', 'Total', 'a', '20', 'c', '1', 'Carried over: 21 normal', //
      ]);
      expect(engine.exportToPdfSync(data), isNotEmpty);
      expect(
        utf8.decode(
          OpcPackage.openBytes(
            engine.exportToWordSync(data),
          ).getPart('/word/footer1.xml')!.bytesView,
        ),
        contains('Carried over: 21 normal'),
      );
    });

    test('a table can be hidden, and a wrong cell is reported', () {
      final ReportDocumentLayout l = _layout(
        table('').replaceFirst(
          'height="20mm"',
          'height="20mm" beforePrint="grid.visible = false;"',
        ),
      );
      expect(_warnings(l), isEmpty);
      expect(_texts(l), isEmpty);
      expect(
        _warnings(_layout(table('beforePrint="this.cells[7].text = 1;"'))),
        hasLength(1),
      );
    });
  });

  group('variables', () {
    const String footer =
        '<PageFooter height="8mm"><Element type="Text" x="15mm" y="0mm" '
        'width="80mm" height="6mm">carried {{running}}</Element></PageFooter>';
    final Map<String, Object?> many = <String, Object?>{
      'items': <Object?>[
        for (int i = 0; i < 60; i++)
          <String, Object?>{'name': '$i', 'total': 1},
      ],
    };

    test('a running total is right in every page footer', () {
      final ReportDocumentLayout l = _layout(
        _report(
          script: 'var running = 0;',
          bandAttrs: 'afterPrint="running += item.total;"',
          after: footer,
        ),
        many,
      );
      expect(l.pages.length, greaterThan(2));
      var rows = 0;
      for (int i = 1; i <= l.pages.length; i++) {
        final List<String> texts = _texts(l, i);
        rows += texts.length - 1;
        expect(texts.last, 'carried $rows');
      }
      expect(rows, 60);
    });

    test('they start again when the pages are counted', () {
      final ReportDocumentLayout l = _layout(
        _report(
          script: 'var running = 0;',
          bandAttrs: 'afterPrint="running += item.total;"',
          after: footer.replaceFirst('carried', '{{System.TotalPages}}:'),
        ),
        many,
      );
      expect(_texts(l).last, '${l.pages.length}: 60');
    });

    test('a script that reads the page count gets the real one', () {
      final ReportDocumentLayout l = _layout(
        _report(textAttrs: 'beforePrint="this.text = System.TotalPages;"'),
        many,
      );
      expect(l.pages.length, greaterThan(1));
      expect(_texts(l).toSet(), <String>{'${l.pages.length}'});
    });

    test('changes report variables, not those of the host', () {
      final Map<String, ReportValue> fields = <String, ReportValue>{
        'name': const ReportText('host'),
      };
      final QudsReportEngine engine = _engine(
        _report(
          variables:
              '<Var name="n" type="number" value="5"/>'
              '<Var name="stats.max" type="number" value="0"/>',
          bandAttrs:
              'beforePrint="Variables.n += 1; '
              'if (item.total &gt; Variables.stats.max) '
              "Variables.stats.max = item.total; Variables.who.name = 'me';\"",
          text:
              '{{Variables.n}} {{Variables.stats.max}} '
              '{{Variables.who.name}}',
        ),
        variables: <String, Object?>{'who': ReportRecord(fields)},
      );
      final ReportDocumentLayout l = engine.layout(_items);
      expect(_warnings(l), isEmpty);
      expect(_texts(l), <String>['6 10 me', '7 10 me', '8 20 me']);
      expect(fields['name'], const ReportText('host'));
    });

    test('a group header that moves to the next page counts once', () {
      final ReportDocumentLayout l = _layout(
        _report(
          script: 'var n = 0; function next() { n += 1; return n; }',
          before:
              '<GroupHeader groupBy="item.name" height="10mm"><Element '
              'type="Text" x="15mm" y="0mm" width="80mm" height="6mm">'
              'group {{next()}}</Element></GroupHeader>',
        ),
        many,
      );
      expect(l.pages.length, greaterThan(2));
      expect(
        _texts(l).where((String s) => s.startsWith('group')).toList(),
        <String>[for (int i = 1; i <= 60; i++) 'group $i'],
      );
    });

    test('the report script can call functions for the variables', () {
      expect(
        _texts(
          _layout(
            _report(
              script: 'function twice(n) { return n * 2; }',
              variables: '<Var name="v" type="expression" value="twice(4)"/>',
              text: '{{Variables.v}}',
            ),
          ),
        ).first,
        '8',
      );
    });
  });

  group('files', () {
    final String xml = _report(
      script: "// a <b>\nvar a = 1;\nfunction f() { return a && 'x'; }",
      bandAttrs: 'beforePrint="// first&#10;a += 1;"',
      textAttrs: 'afterPrint="log(1);"',
    );

    test('scripts keep their lines through XML and copies', () {
      final ReportTemplate t = QudsReportXmlParser().parse(xml).templateOrThrow;
      expect(t.script.split('\n'), hasLength(3));
      expect(t.detail!.beforePrint, '// first\na += 1;');
      expect(t.detail!.elements.single.extraAttributes, isEmpty);
      final String written = const QudsReportXmlWriter().write(t.copy());
      expect(written, contains('// first&#10;a += 1;'));
      final ReportTemplate again = QudsReportXmlParser()
          .parse(written)
          .templateOrThrow;
      expect(again.script, t.script);
      expect(again.detail!.beforePrint, t.detail!.beforePrint);
      expect(again.detail!.elements.single.afterPrint, 'log(1);');
      t.script = "var a = ']]>';";
      expect(
        QudsReportXmlParser()
            .parse(const QudsReportXmlWriter().write(t))
            .templateOrThrow
            .script,
        "var a = ']]>';",
      );
    });

    test('problems point at the script', () {
      final ReportParseResult r = QudsReportXmlParser().parse(
        _report(script: 'var;', textAttrs: 'beforePrint="this.color = ;"'),
      );
      final List<ReportDiagnostic> errors = r.diagnostics
          .where((ReportDiagnostic d) => d.isError)
          .toList();
      expect(errors, hasLength(2));
      expect(errors[0].target.place, ReportDiagnosticPlace.script);
      expect(errors[1].target.element, 0);
      expect(errors[1].target.attribute, 'beforePrint');

      final List<ReportDiagnostic> found = _engine(
        _report(
          script: 'function ok() { return 1; }',
          bandAttrs: 'beforePrint="ok();&#10;missing(2);"',
          text: '{{ok()}}{{other()}}',
        ),
      ).validate();
      expect(found, hasLength(2));
      expect(found[0].message, 'Line 2: Unknown function MISSING()');
      expect(found[1].message, contains('OTHER()'));
    });

    test('finds what fails without running it', () {
      List<String> found({
        String script = '',
        String band = '',
        String text = '',
        String variables = '',
      }) => <String>[
        for (final ReportDiagnostic d in _engine(
          _report(
            script: script,
            bandAttrs: 'beforePrint="$band"',
            textAttrs: 'beforePrint="$text"',
            variables: variables,
          ),
        ).validate())
          d.message,
      ];

      expect(found(text: "this.colr = 'red';"), <String>[
        'Line 1: "this" has no property "colr"',
      ]);
      expect(found(text: 'if (this.nothing) { band.bold = true; }'), <String>[
        'Line 1: "this" has no property "nothing"',
        'Line 1: "band" has no property "bold"',
      ]);
      expect(found(text: "var a;&#10;nobody.color = 'red';"), <String>[
        'Line 2: There is no element "nobody"',
      ]);
      expect(found(band: 'total += 1;'), <String>[
        'Line 1: "total" is not declared; write "var total = …"',
      ]);
      expect(
        found(
          band: 'x = 1;',
          variables: '<Var name="x" type="number" value="0"/>',
        ),
        <String>['Line 1: To change the variable, write "Variables.x = …"'],
      );
      expect(
        found(script: 'function f(a) { return a; }', band: 'f(1, 2);'),
        <String>['Line 1: f() takes 1 values, not 2'],
      );
      expect(found(text: "line.cells[0].text = 'x';"), <String>[
        'Line 1: There is no table "line"',
      ]);
      expect(found(script: "this.color = 'red';"), <String>[
        'Line 1: There is no "this" in the report script',
      ]);
    });

    test('finds nothing in a correct script', () {
      expect(
        _engine(
          _report(
            script: '''
var total = 0;
function add(n) { total += n; this.color = 'red'; return total; }
line.bold = true;
Detail.background = '#EEEEEE';
for (r in Data.items) { total += r.total; }
''',
            bandAttrs:
                'beforePrint="var i = 0; for (i = 0; i &lt; 3; i++) { add(i); }'
                ' band.newPageBefore = false; Variables.x = 1;'
                ' if (oferta.total > 1) { LOG(\'x\'); }"',
            textAttrs:
                'beforePrint="this.left = 1; this.value = 2;'
                ' LINE.Color = this.color; Group.any = 1;"',
          ).replaceAll(' Group.any = 1;', ''),
        ).validate(),
        isEmpty,
      );
    });

    test('Word gets the page header the scripts made', () {
      final Uint8List bytes = _engine(
        _report(
          script: "function who() { return 'Quds'; }",
          before:
              '<PageHeader height="10mm"><Element type="Text" name="h" '
              'x="15mm" y="0mm" width="80mm" height="6mm" '
              "beforePrint=\"this.color = '#123456';\">"
              'By {{who()}} {{System.PageNumber}}</Element></PageHeader>',
        ),
      ).exportToWordSync(_items);
      final String header = utf8.decode(
        OpcPackage.openBytes(bytes).getPart('/word/header1.xml')!.bytesView,
      );
      expect(header, contains('By Quds'));
      expect(header, contains('123456'));
      expect(header, contains('PAGE'));
    });

    test('inherited reports merge the script by function', () {
      final QudsReportEngine base = _engine(
        _report(
          script:
              'var a = 1;\nfunction f() { return 1; }\n'
              'function g() { return 1; }',
          textAttrs: 'beforePrint="this.bold = true;"',
        ),
      );
      final QudsReportEngine mine = QudsReportEngine.fromPackage(
        ReportInheritance.derive(
          ReportPackage.decode(base.toPackage()),
          report: 'base',
        ).encode(),
      );
      mine.template.script =
          'var a = 1;\nfunction f() { return 2; }\n'
          'function g() { return 1; }';
      final Uint8List saved = mine.toPackage();
      base.template.script =
          'var a = 5;\nfunction f() { return 1; }\n'
          'function g() { return 3; }\nfunction h() { return 4; }';
      base.template.detail!.elements.single.beforePrint = 'this.italic = true;';
      final Uint8List now = base.toPackage();
      final ReportTemplate out = QudsReportEngine.fromPackage(
        saved,
        baseResolver: (String _) => now,
      ).template;
      final ReportScriptCode code = ReportScriptCode.parse(out.script);
      expect(code.main, 'var a = 5;');
      expect(code.functions['f']!.source, contains('return 2'));
      expect(code.functions['g']!.source, contains('return 3'));
      expect(code.functions, contains('h'));
      expect(out.detail!.elements.single.beforePrint, 'this.italic = true;');
    });
  });
}
