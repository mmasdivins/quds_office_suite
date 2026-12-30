import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

const String _xml = '''
<QudsReport name="R">
  <DataSchema><Table name="items"><Column name="total" type="number"/></Table></DataSchema>
  <Script><![CDATA[var running = 0;
function level(n) { return n; }]]></Script>
  <Bands><Detail dataSet="items" height="10mm">
    <Element type="Text" name="line" x="15mm" y="0mm" width="80mm" height="6mm">x</Element>
  </Detail></Bands>
</QudsReport>''';

void main() {
  late ReportDesignerController c;

  ReportElement line() => c.template.elementNamed('line')!.$2;

  setUp(() {
    c = ReportDesignerController()..loadXml(_xml);
  });

  tearDown(() => c.dispose());

  test('edits the scripts of the report, a band, and an element', () {
    c
      ..select(line().id)
      ..setProperty('beforePrint', "this.color = 'red';")
      ..selectBand(ReportBandKind.detail)
      ..setProperty('afterPrint', 'running += item.total;');
    expect(line().beforePrint, "this.color = 'red';");
    expect(c.template.detail!.afterPrint, 'running += item.total;');
    c
      ..select(null)
      ..setProperty('script', 'var running = 5;');
    expect(c.template.script, 'var running = 5;');
    c.undo();
    expect(c.template.script, contains('level'));
    expect(c.toXml(), contains('running += item.total;'));
  });

  test('a mistake is listed and leads to the script', () {
    c
      ..select(line().id)
      ..setProperty('beforePrint', 'this.color = ;')
      ..select(null);
    final ReportDiagnostic d = c.validate().single;
    expect(c.revealDiagnostic(d), isTrue);
    expect(c.selection, <String>[line().id]);
    expect(c.highlightProperty, 'beforePrint');
    c
      ..setProperty('beforePrint', '')
      ..select(null)
      ..setProperty('script', 'var;');
    expect(c.revealDiagnostic(c.validate().single), isTrue);
    expect(c.highlightProperty, 'script');
  });

  test('completes names and properties, not in comments or texts', () {
    c
      ..select(line().id)
      ..beginPropertyEdit('beforePrint');
    List<String> at(String text) {
      c.propertyEditor.replaceRange(
        0,
        c.propertyEditor.formulaBar.length,
        text,
      );
      return <String>[
        for (final ReportCompletionItem i
            in c.completion?.items ?? const <ReportCompletionItem>[])
          i.insert,
      ];
    }

    expect(at('this.bo'), containsAll(<String>['bold', 'borderColor']));
    expect(at('band.newP'), contains('newPageBefore'));
    expect(at('var mine = 1;\nmi'), contains('mine'));
    expect(at('runn'), contains('running'));
    expect(at('lev'), contains('level()'));
    expect(at('x = item.to'), contains('total'));
    expect(at('// this.bo'), isEmpty);
    expect(at("x = 'this.bo"), isEmpty);
    expect(at("// it's\nthis.bo"), contains('bold'));
  });

  test('renaming a data column updates the scripts', () {
    c
      ..select(line().id)
      ..setProperty('beforePrint', 'this.text = item.total;')
      ..renameDataColumn('total', 'amount', table: 'items');
    expect(line().beforePrint, 'this.text = item.amount;');
  });

  testWidgets('a long script scrolls with the caret', (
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
    c
      ..select(null)
      ..beginPropertyEdit('script');
    final String long = <String>[
      for (int i = 0; i < 40; i++) 'var v$i = $i;',
    ].join('\n');
    c.propertyEditor.replaceRange(0, c.propertyEditor.formulaBar.length, long);
    await tester.pump();
    final RenderReportInspector inspector = tester.allRenderObjects
        .whereType<RenderReportInspector>()
        .single;
    final Offset end = inspector.editCaret!;
    expect(end.dy, lessThan(inspector.size.height));
    c.propertyEditor.setCaret(0);
    await tester.pump();
    final Offset start = inspector.editCaret!;
    expect(start.dy, lessThan(end.dy));
    expect(end.dy - start.dy, lessThan(20 * 20));
    c.commitPropertyEdit();
    expect(c.template.script, long);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
