import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_reports.dart';

ReportDesignerController open(String bands) => ReportDesignerController(
  template: QudsReportXmlParser()
      .parse('<QudsReport><Bands>$bands</Bands></QudsReport>')
      .template,
);

const String detail = '<Detail dataSet="items" height="10mm"/>';
const String header = '<GroupHeader height="10mm" groupBy="item.a"/>';

List<(String, int)> bands(ReportDesignerController c) => <(String, int)>[
  for (final ReportBand b in c.template.bands) (b.kind.xmlName, b.level),
];

void main() {
  test('groups are added inside and around those of a list', () {
    final ReportDesignerController c = open('$header$detail');
    c.selectBand(ReportBandKind.detail);
    final ReportBand inner = c.addGroup()!;
    expect(identical(c.currentBand, inner), isTrue);
    c.setProperty('groupBy', 'item.b');
    // The footer of the group that is selected.
    c.addBand(ReportBandKind.groupFooter);
    expect(c.currentBand!.level, 1);
    c.addBand(ReportBandKind.groupFooter);
    expect(c.currentBand!.level, 0);
    final ReportBand titles = c.addGroup(around: true)!;
    expect(titles.groupBy, isNull);
    expect(bands(c), <(String, int)>[
      ('GroupHeader', 0),
      ('GroupHeader', 1),
      ('GroupHeader', 2),
      ('Detail', 0),
      ('GroupFooter', 2),
      ('GroupFooter', 1),
    ]);
    expect(c.template.bands.map((ReportBand b) => b.groupBy).take(3), <String?>[
      null,
      'item.a',
      'item.b',
    ]);
    c.undo();
    expect(bands(c), hasLength(5));
    expect(c.template.groupsIn(0), hasLength(2));
  });

  test('a group changes place with its header and footer', () {
    final ReportDesignerController c = open(
      '$header<GroupHeader level="1" height="10mm" groupBy="item.b"/>$detail'
      '<GroupFooter level="1" height="7mm"/>',
    );
    c.selectBand(ReportBandKind.groupHeader, section: 0, level: 1);
    expect(c.currentBand!.groupBy, 'item.b');
    final ReportProperty number = c.properties.firstWhere(
      (ReportProperty p) => p.key == 'groupLevel',
    );
    expect(number.value, '2');
    expect(number.options, <String>['1', '2']);
    c.setProperty('groupLevel', '1');
    expect(c.currentBand!.groupBy, 'item.b');
    expect(
      c.template.bands.map((ReportBand b) => (b.level, b.groupBy)),
      <Object>[(0, 'item.b'), (1, 'item.a'), (0, null), (0, null)],
    );
  });

  test('selection, height, removal and scripts are those of one group', () {
    final ReportDesignerController c = open(
      '$header<GroupHeader level="1" height="10mm" groupBy="item.b"/>$detail',
    );
    c
      ..beginGesture()
      ..gestureSetBandHeight(
        ReportBandKind.groupHeader,
        50,
        section: 0,
        level: 1,
      )
      ..endGesture();
    expect(c.template.bands[1].height, 50);
    expect(c.template.bands[0].height, isNot(50));
    final List<ReportScriptSlot> slots = ReportScriptSlot.of(c.template);
    expect(
      slots.map((ReportScriptSlot s) => s.key).toSet().length,
      slots.length,
    );
    c.removeBand(ReportBandKind.groupHeader, section: 0, level: 1);
    expect(c.template.bands.first.groupBy, 'item.a');
    expect(c.template.bands, hasLength(2));
  });

  test('a group header dropped on a list that has one goes inside', () {
    final ReportDesignerController c = open('$header$detail');
    c.insertItem(
      const ReportDragBand(ReportBandKind.groupHeader),
      section: 0,
      position: 0,
    );
    expect(c.currentBand!.level, 1);
    // From the toolbox it shows the one that is there.
    c.addBand(ReportBandKind.groupHeader);
    expect(c.template.groupsIn(0), hasLength(2));
  });

  test('the captions tell the groups apart', () {
    final ReportDesignerController c = open(
      '$header<GroupHeader level="1" height="10mm"/>$detail',
    );
    expect(
      c.template.bands.take(2).map(RenderReportDesigner.captionOf),
      <Object>[startsWith('Group Header  ·'), 'Group Header 2'],
    );
  });
}
