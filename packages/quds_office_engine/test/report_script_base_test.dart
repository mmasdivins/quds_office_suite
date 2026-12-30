import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

const String _base = '''
<QudsReport name="R">
  <Script><![CDATA[
var log = 'A';
function tax(amount, rate) { return amount * rate; }
function twice(x) { return plus(x) * 2; }
function plus(x) { return x + 1; }
]]></Script>
  <Bands>
    <Detail dataSet="items" height="10mm" beforePrint="band.background = '#EEEEEE';">
      <Element type="Text" name="line" x="15mm" y="0mm" width="80mm" height="6mm" beforePrint="this.bold = true; this.text = 'A' + this.text;">{{item.name}}</Element>
      <Element type="Text" name="plain" x="100mm" y="0mm" width="80mm" height="6mm">x</Element>
    </Detail>
    <Child height="8mm" beforePrint="band.background = '#111111';">
      <Element type="Text" name="below" x="15mm" y="0mm" width="80mm" height="6mm">b</Element>
    </Child>
  </Bands>
</QudsReport>''';

final Map<String, Object?> _items = <String, Object?>{
  'items': <Object?>[
    <String, Object?>{'name': 'one'},
    <String, Object?>{'name': 'two'},
  ],
};

QudsReportEngine _derive(Uint8List base, String key) =>
    QudsReportEngine.fromPackage(
      ReportInheritance.derive(
        ReportPackage.decode(base),
        report: key,
      ).encode(),
    );

ReportTextElement _text(QudsReportEngine e, String name) =>
    e.template.elementNamed(name)!.$2 as ReportTextElement;

List<ReportTextPrimitive> _prints(QudsReportEngine e) => <ReportTextPrimitive>[
  for (final ReportPageLayout p in e.layout(_items).pages)
    ...p.primitives.whereType<ReportTextPrimitive>(),
];

List<String> _texts(QudsReportEngine e) => <String>[
  for (final ReportTextPrimitive p in _prints(e)) p.text,
];

List<String> _warnings(QudsReportEngine e) => <String>[
  for (final String w in e.layout(_items).warnings)
    if (!w.startsWith('No font')) w,
];

List<String> _errors(QudsReportEngine e) => <String>[
  for (final ReportDiagnostic d in e.validate()) '${d.path}: ${d.message}',
];

void main() {
  late QudsReportEngine base;
  late QudsReportEngine mine;

  setUp(() {
    base = QudsReportEngine(QudsReportXmlParser().parse(_base).templateOrThrow);
    mine = _derive(base.toPackage(), 'base');
  });

  test('an element runs the script it replaces', () {
    _text(mine, 'line').beforePrint = "base();\nthis.text = this.text + '!';";
    expect(_errors(mine), isEmpty);
    expect(_warnings(mine), isEmpty);
    expect(_texts(mine), containsAll(<String>['Aone!', 'Atwo!']));

    // Before, after, or only sometimes.
    _text(mine, 'line').beforePrint =
        "this.text = this.text + '!'; if (item.name == 'two') { base(); }";
    expect(_texts(mine), containsAll(<String>['one!', 'Atwo!']));

    _text(mine, 'line').beforePrint = "this.text = 'none';";
    expect(_texts(mine).where((String t) => t == 'none'), hasLength(2));
  });

  test('variables and return of the base stay in it', () {
    _text(base, 'line').beforePrint =
        "var x = 'base'; if (item.name == 'one') { return; } this.text = x;";
    mine = _derive(base.toPackage(), 'base');
    _text(mine, 'line').beforePrint =
        "var x = 'mine'; base(); this.text = this.text + x;";
    expect(_warnings(mine), isEmpty);
    expect(_texts(mine), containsAll(<String>['onemine', 'basemine']));
  });

  test('bands, and child bands by their place', () {
    mine.template.detail!.beforePrint = "base(); LOG(band.background);";
    mine.template.bands
            .firstWhere((ReportBand b) => b.kind == ReportBandKind.child)
            .beforePrint =
        "base(); LOG(band.background);";
    expect(_errors(mine), isEmpty);
    expect(_warnings(mine), <String>[
      for (int i = 0; i < 2; i++) ...<String>['#EEEEEE', '#111111'],
    ]);
  });

  test('functions get the result of the base', () {
    // Only what changes: the other functions are those of the base.
    mine.template.script = '''
base();
var mine = log + 'B';
function tax(amount, rate) { return base() + base(amount, 2); }
function plus(x) { return base(x) + 10; }''';
    _text(mine, 'line').beforePrint = null;
    _text(mine, 'line').text = '{{mine}} {{tax(10, 0.5)}} {{twice(1)}}';
    expect(_errors(mine), isEmpty);
    expect(_warnings(mine), isEmpty);
    expect(_texts(mine), contains('AB 25 24'));
  });

  test('over several levels, saved, and with a base that changes', () {
    _text(mine, 'line').beforePrint = "base(); this.text = 'B' + this.text;";
    mine.template.script = mine.template.script.replaceFirst(
      'return x + 1;',
      'return base(x) + 10;',
    );
    // The third one leaves both as they are, and the fourth changes them.
    final QudsReportEngine same = _derive(mine.toPackage(), 'mine');
    final QudsReportEngine last = _derive(same.toPackage(), 'same');
    _text(last, 'line')
      ..beforePrint = "base(); this.text = 'D' + this.text;"
      ..text = '{{item.name}}{{plus(1)}}';
    last.template.script += '\nfunction plus(x) { return base(x) + 100; }';
    last.template.script = last.template.script.replaceFirst(
      'function plus(x) { return base(x) + 10; }',
      '',
    );
    expect(_errors(last), isEmpty);
    expect(_texts(last), contains('DBAone112'));

    final Uint8List saved = last.toPackage();
    expect(_texts(QudsReportEngine.fromPackage(saved)), contains('DBAone112'));

    _text(base, 'line').beforePrint = "this.text = 'Z' + this.text;";
    final Map<String, Uint8List> store = <String, Uint8List>{
      'base': base.toPackage(),
      'mine': mine.toPackage(),
      'same': same.toPackage(),
    };
    final QudsReportEngine now = QudsReportEngine.fromPackage(
      saved,
      baseResolver: (String key) => store[key],
    );
    expect(_texts(now), contains('DBZone112'));
    // The copy it holds is that of the last time.
    expect(
      _texts(QudsReportEngine.fromPackage(now.toPackage())),
      contains('DBZone112'),
    );
  });

  test('a base() without a script to run is found', () {
    _text(mine, 'plain').beforePrint = 'base();';
    mine.template.detail!.elements.add(
      ReportTextElement(name: 'own', text: 'y', afterPrint: 'base();')
        ..width = 50
        ..height = 10,
    );
    mine.template.script += '\nfunction other() { return base(); }';
    _text(mine, 'line').beforePrint = 'base(1);';
    expect(_errors(mine), <Matcher>[
      endsWith('The base report has no script here'),
      endsWith('base() takes 0 values, not 1'),
      endsWith('The base report has no script here'),
      endsWith('The base report has no script here'),
    ]);
    // One that the base no longer has does nothing.
    expect(_warnings(mine).join('\n'), isNot(contains('"plain"')));

    _text(base, 'line').beforePrint = 'base();';
    expect(_errors(base), <Matcher>[
      endsWith('base() is for reports that inherit from another one'),
    ]);
    expect(
      ReportScriptCode.check('function base() { return 1; }')!.message,
      '"base" is a reserved name',
    );
    // A variable can have the name.
    expect(ReportScriptCode.check('var base = 1; base += 2;'), isNull);
  });

  test('a mistake of the base says its line', () {
    _text(base, 'line').beforePrint = "// Red\nthis.color = 'reddish';";
    mine = _derive(base.toPackage(), 'base');
    _text(mine, 'line').beforePrint = '\n\nbase();';
    expect(
      _warnings(mine).single,
      allOf(contains('line 3: '), contains('(base(), line 2)')),
    );
  });

  test('a page count that only the base reads is right', () {
    _text(base, 'line').beforePrint = 'this.text = System.TotalPages;';
    mine = _derive(base.toPackage(), 'base');
    _text(mine, 'line').beforePrint = 'base();';
    mine.template.detail!.newPageAfter = true;
    expect(_texts(mine), contains('${mine.layout(_items).pages.length}'));
    expect(mine.layout(_items).pages.length, greaterThan(1));
  });

  test('completion offers base() and what is inherited', () {
    mine.template.script = 'base();';
    List<String> at(QudsReportEngine e, String text) =>
        ReportCompleter(template: e.template, data: _items)
            .completeScript(text, text.length)
            ?.items
            .map((ReportCompletionItem i) => i.insert)
            .toList() ??
        const <String>[];
    expect(at(mine, 'ba'), contains('base()'));
    expect(at(mine, 'twi'), contains('twice()'));
    expect(at(base, 'ba'), isNot(contains('base()')));
  });
}
