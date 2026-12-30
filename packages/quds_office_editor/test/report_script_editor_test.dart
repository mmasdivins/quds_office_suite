import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

const String _xml = '''
<QudsReport name="R">
  <DataSchema><Table name="items"><Column name="total" type="number"/></Table></DataSchema>
  <Script><![CDATA[var running = 0;]]></Script>
  <Bands><Detail dataSet="items" height="10mm" afterPrint="running += item.total;">
    <Element type="Text" name="line" x="15mm" y="0mm" width="80mm" height="6mm">{{item.total}}</Element>
    <Element type="Shape" name="box" x="100mm" y="0mm" width="5mm" height="5mm"/>
  </Detail></Bands>
</QudsReport>''';

const String _line = 'Bands/Detail/Text "line"[0]@beforePrint';

void main() {
  late ReportDesignerController c;

  setUp(() => c = ReportDesignerController()..loadXml(_xml));
  tearDown(() => c.dispose());

  ReportTextElement line() =>
      c.template.elementNamed('line')!.$2 as ReportTextElement;

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QudsReportDesigner(controller: c, loadBundledFonts: false),
        ),
      ),
    );
    // The designer loads the fonts of its canvas.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    final Finder bar = find.byType(ReportToolbar);
    final RenderReportToolbar toolbar = tester.renderObject(bar);
    await tester.tapAt(
      tester.getTopLeft(bar) + toolbar.rectOf('scripts')!.center,
    );
    await tester.pumpAndSettle();
  }

  Finder code() => find.byWidgetPredicate(
    (Widget w) =>
        w is TextField && (w.key?.toString().contains('code') ?? false),
  );

  Finder slot(String path) => find.byKey(ValueKey<String>(path));

  testWidgets('lists the scripts, and writes one as one undo step', (
    WidgetTester tester,
  ) async {
    await open(tester);
    expect(slot('Script'), findsOneWidget);
    expect(slot('Bands/Detail@afterPrint'), findsOneWidget);
    expect(slot(_line), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(slot(_line));
    await tester.pumpAndSettle();
    await tester.enterText(code(), "this.colr = 'red';");
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('"this" has no property "colr"'), findsOneWidget);
    expect(line().beforePrint, isNull);

    await tester.enterText(code(), "this.color = 'red';");
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Check and run'));
    await tester.pumpAndSettle();
    expect(find.textContaining('without problems'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportScriptEditor), findsNothing);
    expect(line().beforePrint, "this.color = 'red';");
    expect(c.selection, <String>[line().id]);
    c.undo();
    expect(line().beforePrint, isNull);
    expect(c.canUndo, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('a run shows what only the data tells', (
    WidgetTester tester,
  ) async {
    c
      ..select(line().id)
      ..setProperty('beforePrint', "\nthis.color = 'reddish'; LOG('hello');");
    await open(tester);
    expect(find.textContaining('reddish" is not'), findsNothing);
    await tester.tap(find.text('Check and run'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('"reddish" is not a color'));
    await tester.pump();
    final TextEditingController text = tester
        .widget<TextField>(code())
        .controller!;
    expect(text.selection.textInside(text.text), contains('reddish'));
  });

  testWidgets('completes with the keyboard and indents', (
    WidgetTester tester,
  ) async {
    c
      ..select(line().id)
      ..setProperty('beforePrint', '//');
    await open(tester);
    await tester.enterText(code(), 'this.bol');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final TextEditingController text = tester
        .widget<TextField>(code())
        .controller!;
    expect(text.text, 'this.bold');
    await tester.enterText(code(), 'if (true) {');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(text.text, 'if (true) {\n  ');
  });

  testWidgets('asks before it drops the changes', (WidgetTester tester) async {
    await open(tester);
    await tester.enterText(code(), 'var running = 1;');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportScriptEditor), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportScriptEditor), findsNothing);
    expect(c.template.script, 'var running = 0;');
  });

  test('the check knows the functions and names of the scripts', () {
    final ReportTemplate draft = c.template.copy();
    final ReportScriptSlot of = ReportScriptSlot.of(
      draft,
    ).firstWhere((ReportScriptSlot s) => s.path == _line);
    of.write(draft, 'runing += SUMM(1);');
    expect(
      c.checkScripts(draft).map((ReportScriptProblem p) => p.message),
      <String>[
        'Unknown function SUMM()',
        '"runing" is not declared; write "var runing = …"',
      ],
    );
    expect(c.checkScripts(draft).first.path, of.path);
  });

  test('editable fields and check boxes', () {
    final ReportElement field = c.addElement(
      ReportDesignTool.field,
      ReportBandKind.detail,
      const ReportRect(10, 0, 100, 20),
    )!;
    expect(field.name, startsWith('field'));
    expect((field as ReportTextElement).editable, isTrue);
    final ReportElement box = c.template.elementNamed('box')!.$2;
    c.select(box.id);
    expect(
      c.properties.any((ReportProperty p) => p.key == 'checkedWhen'),
      isFalse,
    );
    c
      ..setProperty('editable', 'true')
      ..setProperty('checkedWhen', 'item.total > 5');
    expect(c.toXml(), contains('checkedWhen="item.total &gt; 5"'));
    c.undo();
    expect(
      (c.template.elementNamed('box')!.$2 as ReportShapeElement).checkedWhen,
      isNull,
    );
  });

  test('messages of the scripts are translated', () {
    for (final ReportDesignerStrings s in <ReportDesignerStrings>[
      ReportDesignerStrings.german,
      ReportDesignerStrings.arabic,
    ]) {
      for (final String text in <String>[
        'Line 2: Unknown function X()',
        'Line 1: f() takes 1 values, not 2',
        'Line 1: "x" is not declared; write "var x = …"',
        '"this" has no property "colr"',
      ]) {
        expect(s.diagnostic(text), isNot(text));
        expect(s.diagnostic(text), isNot(contains('Unknown')));
        expect(s.diagnostic(text), isNot(contains('takes')));
        expect(s.diagnostic(text), isNot(contains('declared')));
      }
    }
  });
}
