import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

String xml(String bands) =>
    '<QudsReport name="t" pageSize="A4"><DataSchema><Table name="items"><Column name="n" type="number"/><Column name="note"/></Table></DataSchema><Bands>$bands</Bands></QudsReport>';

void main() {
  late ReportDesignerController c;

  void open(String bands, {Map<String, Object?>? data}) =>
      c = ReportDesignerController.fromXml(xml(bands), mockData: data);

  tearDown(() => c.dispose());

  String value(String key) =>
      c.properties.firstWhere((ReportProperty p) => p.key == key).value;
  Iterable<String> keys() => c.properties.map((ReportProperty p) => p.key);
  List<String> bands() => <String>[
    for (final ReportBand b in c.template.bands)
      '${b.kind.name}${b.height.round()}',
  ];

  const String two =
      '<Section><Detail dataSet="items" height="20pt"/></Section><Section><Detail dataSet="items" height="30pt"/></Section>';

  test('a child band goes below the band and is undone', () {
    open(two);
    final ReportBand first = c.template.detail!;
    final ReportBand child = c.addChildBand(first);
    expect(bands(), <String>['detail20', 'child28', 'detail30']);
    expect(identical(c.currentBand, child), isTrue);
    expect(keys(), isNot(contains('newPageBefore')));
    c
      ..setProperty('height', '12pt')
      ..addBand(ReportBandKind.child);
    expect(bands(), <String>['detail20', 'child12', 'child28', 'detail30']);
    c.addSection();
    expect(c.currentBand!.section, 2);
    c
      ..undo()
      ..undo();
    expect(bands(), <String>['detail20', 'child12', 'detail30']);
    c.selectBand(ReportBandKind.detail, section: 0);
    expect(value('printChildWhenHidden'), 'false');
    c.setProperty('printChildWhenHidden', 'true');
    expect(c.toXml(), contains('printChildWhenHidden="true"'));
    c.selectBand(ReportBandKind.detail, section: 1);
    expect(keys(), isNot(contains('printChildWhenHidden')));
  });

  test('child bands move, and go with their host', () {
    open(two);
    final ReportBand child = c.addChildBand(c.template.detail!);
    expect(c.moveBand(child.kind, child.section, 1), isFalse);
    expect(c.moveBand(child.kind, child.section, 2), isTrue);
    expect(bands(), <String>['detail20', 'detail30', 'child28']);
    expect(c.moveBand(ReportBandKind.detail, 1, 0), isTrue);
    expect(bands(), <String>['detail30', 'child28', 'detail20']);
    c.removeBand(ReportBandKind.detail, section: 0);
    expect(bands(), <String>['detail20']);
    expect(c.currentBand, isNull);
    c.undo();
    expect(bands(), hasLength(3));
  });

  test('a column dropped on a child band is a field of the row', () {
    open('<Detail dataSet="items" height="20pt"/>');
    final ReportBand child = c.addChildBand(c.template.detail!);
    final ReportElement? e = c.insertItem(
      const ReportDragColumn('items', 'note'),
      band: child.kind,
      section: child.section,
      left: 50,
      top: 2,
    );
    expect((e! as ReportTextElement).text, '{{item.note}}');
    expect(identical(c.template.findElement(e.id)!.$1, child), isTrue);
    expect(c.notice, isNull);
  });

  test('a band is dragged from the fields to below another', () {
    open(two);
    c.insertItem(const ReportDragBand(ReportBandKind.child), position: 0);
    expect(bands(), <String>['detail20', 'child28', 'detail30']);
  });

  test('child bands of the base stay first and cannot be removed', () {
    c = ReportDesignerController.fromPackage(
      ReportInheritance.derive(
        ReportPackage(
          xml: xml(
            '<Detail dataSet="items" height="20pt"/><Child height="9pt"><Text name="a" x="0" y="0" width="50pt" height="9pt">a</Text></Child>',
          ),
        ),
        report: 'base',
        name: 'own',
      ).encode(),
    );
    c.addChildBand(c.template.detail!);
    expect(bands(), <String>['detail20', 'child9', 'child28']);
    expect(c.isInheritedBand(ReportBandKind.child, section: 0), isTrue);
    expect(c.isInheritedBand(ReportBandKind.child, section: 1), isFalse);
    c.removeBand(ReportBandKind.child, section: 0);
    expect(bands(), hasLength(3));
    c.select(c.template.elementNamed('a')!.$2.id);
    c.setProperty('text', 'b');
    c.resetToBase();
    expect((c.template.elementNamed('a')!.$2 as ReportTextElement).text, 'a');
    expect(c.template.elementNamed('a')!.$1.height, closeTo(9, 0.1));
  });

  test('columns are set, checked and undone', () {
    open('<Detail dataSet="items" height="20pt"/>');
    c.selectBand(ReportBandKind.detail);
    expect(value('columns'), '1');
    expect(keys(), isNot(contains('columnGap')));
    c
      ..setProperty('columns', '3')
      ..setProperty('columnGap', '5mm')
      ..setProperty('columnWidth', '40mm')
      ..setProperty('columnOrder', 'down')
      ..setProperty('columns', '0');
    expect(
      c.toXml(),
      contains(
        'columns="3" columnWidth="40mm" columnGap="5mm" columnOrder="down"',
      ),
    );
    c.setProperty('columnWidth', '');
    expect(c.toXml(), isNot(contains('columnWidth')));
    c.undo();
    expect(c.toXml(), contains('columnWidth'));
  });

  test('totals are sent to the bottom of the page', () {
    open(
      '<PageHeader height="5pt"/><Detail height="20pt"/><ReportSummary height="20pt"/>',
    );
    c.selectBand(ReportBandKind.pageHeader);
    expect(keys(), isNot(contains('printAtBottom')));
    c
      ..selectBand(ReportBandKind.reportSummary)
      ..setProperty('printAtBottom', 'true');
    expect(value('printAtBottom'), 'true');
    expect(c.toXml(), contains('printAtBottom="true"'));
    c.undo();
    expect(value('printAtBottom'), 'false');
  });

  test('a field with RTF gets a Rich Text, and .rtf files are embedded', () {
    const String rtf = r'{\rtf1\ansi Hola\par}';
    open(
      '<Detail dataSet="items" height="20pt"/>',
      data: <String, Object?>{
        'items': <Object?>[
          <String, Object?>{'n': 1, 'note': rtf},
        ],
      },
    );
    final ReportElement? e = c.insertItem(
      const ReportDragColumn('items', 'note'),
      band: ReportBandKind.detail,
      section: 0,
      left: 50,
      top: 2,
    );
    expect(e, isA<ReportWordElement>());
    expect((e! as ReportWordElement).source, '{{item.note}}');
    expect(
      c.previewLayout!.pages.single.primitives
          .whereType<ReportTextPrimitive>()
          .map((ReportTextPrimitive t) => t.text)
          .join(),
      contains('Hola'),
    );
    expect(
      c.addDocument('terms.rtf', Uint8List.fromList(latin1.encode(rtf))),
      'terms',
    );
    expect(c.addDocument('x.rtf', Uint8List.fromList(utf8.encode('no'))), null);
  });
}
