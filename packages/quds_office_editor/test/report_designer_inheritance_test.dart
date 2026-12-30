import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

Uint8List base({String text = 'Acme', String x = '10mm'}) => ReportPackage(
  xml:
      '<QudsReport name="Base"><Bands><PageHeader height="20mm">'
      '<Element type="Text" name="title" x="$x" y="2mm" width="60mm" height="8mm">$text</Element>'
      '<Element type="Text" name="sub" x="10mm" y="12mm" width="60mm" height="6mm">Sub</Element>'
      '</PageHeader><Detail height="10mm"/></Bands></QudsReport>',
).encode();

void main() {
  late Map<String, Uint8List> store;
  late ReportDesignerController c;

  ReportElement named(String name) => c.template.elementNamed(name)!.$2;

  setUp(() {
    store = <String, Uint8List>{'base': base()};
    c = ReportDesignerController()
      ..baseResolver = ((String report) => store[report])
      ..loadDerived(store['base']!, report: 'base', name: 'Offer');
  });

  tearDown(() => c.dispose());

  test('changes and additions survive a new base', () {
    c
      ..select(named('title').id)
      ..setProperty('fontSize', '20');
    final ReportElement own = c.addElement(
      ReportDesignTool.text,
      ReportBandKind.detail,
      const ReportRect(10, 2, 80, 12),
    )!;
    expect(c.isInherited(named('title')), isTrue);
    expect(c.isInherited(own), isFalse);
    final Uint8List saved = c.toPackage();
    store['base'] = base(text: 'Acme Ltd', x: '15mm');
    c.loadPackage(saved);
    final ReportTextElement title = named('title') as ReportTextElement;
    expect(c.template.name, 'Offer');
    expect(title.text, 'Acme Ltd');
    expect(title.x, closeTo(15 * 72 / 25.4, 0.1));
    expect(title.style.fontSize, 20);
    expect(named(own.name!), isA<ReportTextElement>());
    expect(c.loadDiagnostics, isEmpty);

    final ReportDesignerController other = ReportDesignerController.fromPackage(
      saved,
      baseResolver: (String report) => store[report],
    );
    expect(other.toXml(), c.toXml());
    other.dispose();
  });

  test('inherited elements and bands cannot be deleted or renamed', () {
    final ReportElement own = c.addElement(
      ReportDesignTool.text,
      ReportBandKind.pageHeader,
      const ReportRect(100, 2, 80, 12),
    )!;
    c
      ..selectIds(<String>[named('title').id, own.id])
      ..deleteSelection();
    expect(c.template.findElement(own.id), isNull);
    expect(c.selection, <String>[named('title').id]);
    expect(c.notice, contains('cannot be deleted'));
    c.setProperty('name', 'other');
    expect(named('title'), isNotNull);
    expect(c.notice, contains('cannot be renamed'));
    c.removeBand(ReportBandKind.pageHeader);
    expect(c.template.band(ReportBandKind.pageHeader), isNotNull);
    expect(c.notice, contains('cannot be removed'));
    c
      ..select(named('title').id)
      ..duplicateSelection();
    expect(c.isInherited(c.primary!), isFalse);
  });

  test('reset to base and detach can be undone', () {
    Iterable<String> keys() => c.properties.map((ReportProperty p) => p.key);
    c.select(named('title').id);
    expect(keys(), isNot(contains('base.reset')));
    c.setProperty('x', '40mm');
    expect(c.overridesOf(c.primary!), <String>{'x'});
    expect(keys(), contains('base.reset'));
    c.setProperty('base.reset', '');
    expect(c.primary!.name, 'title');
    expect(c.primary!.x, closeTo(10 * 72 / 25.4, 0.1));
    expect(c.overridesOf(c.primary!), isEmpty);
    c.undo();
    expect(named('title').x, closeTo(40 * 72 / 25.4, 0.1));

    c
      ..select(null)
      ..setProperty('base.detach', '');
    expect(c.isInherited(named('title')), isFalse);
    expect(ReportPackage.decode(c.toPackage()).base, isNull);
    c.undo();
    expect(c.isInherited(named('title')), isTrue);
  });

  test('a missing base is listed with the problems', () {
    final Uint8List saved = c.toPackage();
    store.clear();
    c.loadPackage(saved);
    final ReportDiagnostic d = c.problems.singleWhere(
      (ReportDiagnostic d) => d.path == ReportInheritance.path,
    );
    expect(d.message, contains('is missing'));
    for (final ReportDesignerStrings s in <ReportDesignerStrings>[
      ReportDesignerStrings.german,
      ReportDesignerStrings.arabic,
    ]) {
      expect(s.diagnostic(d.summary), isNot(d.summary));
      expect(s.diagnostic(d.summary), contains('base'));
    }
  });

  testWidgets('the designer shows a derived report', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    c
      ..select(named('title').id)
      ..setProperty('x', '40mm');
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: QudsReportDesigner(controller: c))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Fonts that finish loading ask for one more frame.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  });
}
