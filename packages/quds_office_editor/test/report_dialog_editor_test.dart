import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

const _xml = '''
<QudsReport name="R" pageSize="A4">
  <Variables>
    <Var name="prices" type="boolean" value="true" description="Show the prices"/>
    <Var name="total" type="expression" value="1 + 1"/>
  </Variables>
  <Bands><Detail height="20mm">
    <Text name="t" x="0" y="0" width="50mm" height="6mm" visibleWhen="Variables.prices">Price</Text>
  </Detail></Bands>
</QudsReport>''';

void main() {
  late ReportDesignerController c;

  setUp(
    () => c = ReportDesignerController()
      ..loadXml(_xml)
      ..mockData = <String, Object?>{
        'lines': <Map<String, Object?>>[
          <String, Object?>{'code': 'P1', 'family': 'Paint'},
          <String, Object?>{'code': 'W1', 'family': 'Wood'},
        ],
      },
  );
  tearDown(() => c.dispose());

  Finder key(String k) => find.byKey(ValueKey<String>(k));
  Finder field(String label) => find.widgetWithText(TextFormField, label);
  Finder choice(String label) => find.byWidgetPredicate(
    (Widget w) =>
        w is DropdownButtonFormField && w.decoration.labelText == label,
  );

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String label, String value) async {
    await tap(tester, choice(label));
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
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
    await _openDialog(tester);
  }

  testWidgets('what was not asked is asked, and new questions get a name', (
    WidgetTester tester,
  ) async {
    await open(tester);
    expect(find.textContaining('prints without a dialog'), findsOneWidget);
    await tap(tester, key('asked prices'));
    expect(find.text('Show the prices'), findsWidgets);

    await tap(tester, key('add one'));
    await tester.enterText(field('Question'), 'Família del producte');
    await tester.pumpAndSettle();
    await choose(tester, 'Answers to choose from', 'From the data of the report');
    await choose(tester, 'Field', 'lines.family');
    await tap(tester, key('add several'));
    await tester.enterText(field('Question'), 'Codes');
    await tester.pumpAndSettle();
    await choose(tester, 'Answers to choose from', 'From the data of the report');
    await choose(tester, 'Only those of', 'Família del producte');
    await tester.enterText(key('dialog title'), 'What to print');
    await tester.pumpAndSettle();

    // The dialog itself, with one list that follows the other.
    await tap(tester, find.text('Try it'));
    final Finder dialog = find.byType(AlertDialog);
    Finder inside(Finder f) => find.descendant(of: dialog, matching: f);
    expect(inside(find.text('What to print')), findsOneWidget);
    expect(inside(find.byType(FilterChip)), findsNWidgets(2));
    await tester.tap(inside(find.byType(DropdownButtonFormField<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wood').last);
    await tester.pumpAndSettle();
    expect(inside(find.byType(FilterChip)), findsOneWidget);
    expect(inside(find.text('W1')), findsOneWidget);
    await tester.tap(inside(find.text('Cancel')));
    await tester.pumpAndSettle();

    await tap(tester, find.text('Save'));
    expect(find.byType(ReportDialogEditor), findsNothing);
    expect(c.template.dialogTitle, 'What to print');
    expect(c.promptVariables.map((ReportVariable v) => v.name), <String>[
      'prices',
      'familiaDelProducte',
      'codes',
    ]);
    expect(c.template.variables.last.optionsBy, 'familiaDelProducte');
    expect(c.template.variables, hasLength(4));
    c.undo();
    expect(c.promptVariables, isEmpty);
    expect(c.template.dialogTitle, isEmpty);
  });

  testWidgets('what the report uses cannot be deleted, and a bad value is told', (
    WidgetTester tester,
  ) async {
    await open(tester);
    await tap(tester, key('asked prices'));
    await tap(tester, find.text('Delete question'));
    expect(find.textContaining('The report uses it'), findsOneWidget);

    await tap(tester, key('add number'));
    await tester.enterText(field('First value'), 'abc');
    await tap(tester, find.text('Save'));
    expect(find.textContaining('"abc"'), findsOneWidget);
    expect(find.byType(ReportDialogEditor), findsOneWidget);
    await tap(tester, find.text('Delete question'));
    await tap(tester, find.text('Save'));
    expect(c.promptVariables.single.name, 'prices');
  });

  testWidgets('the answers', (WidgetTester tester) async {
    Map<String, Object?>? answers;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () async => answers = await showReportParametersDialog(
              context,
              variables: <ReportVariable>[
                ReportVariable(name: 'note', required: true),
                ReportVariable(
                  name: 'min',
                  type: ReportVariableType.number,
                  value: '5',
                ),
                ReportVariable(
                  name: 'copy',
                  type: ReportVariableType.boolean,
                  value: 'true',
                ),
                ReportVariable(name: 'state', options: 'P=Pending;D=Done'),
              ],
            ),
            child: const Text('ask'),
          ),
        ),
      ),
    );
    await tap(tester, find.text('ask'));
    await tap(tester, find.text('Continue'));
    expect(find.text('It cannot be empty'), findsOneWidget);
    await tester.enterText(field('note *'), 'hello');
    await tester.enterText(field('min'), '7,5');
    await tap(tester, choice('state'));
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Continue'));
    expect(answers, <String, Object?>{
      'note': 'hello',
      'min': 7.5,
      'copy': true,
      'state': 'D',
    });
  });
}

Future<void> _openDialog(WidgetTester tester) async {
  final Finder bar = find.byType(ReportToolbar);
  final RenderReportToolbar toolbar = tester.renderObject(bar);
  await tester.tapAt(
    tester.getTopLeft(bar) + toolbar.rectOf('dialog')!.center,
  );
  await tester.pumpAndSettle();
}
