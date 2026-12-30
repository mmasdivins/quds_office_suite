import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

void main() {
  late ReportDesignerController c;

  void open(String element) {
    c = ReportDesignerController.fromXml(
      '<QudsReport name="t" pageSize="A4"><Bands><Detail height="20mm">$element</Detail></Bands></QudsReport>',
    );
    c.select(c.template.allElements.first.$2.id);
  }

  tearDown(() => c.dispose());

  String value(String key) =>
      c.properties.firstWhere((ReportProperty p) => p.key == key).value;
  Iterable<String> keys() => c.properties.map((ReportProperty p) => p.key);

  const String text =
      '<Text name="a" x="0" y="0" width="20mm" height="5mm">{{0}}</Text>';

  test('a side of the border is taken away, and undone', () {
    open(text);
    expect(value('borderSide.left'), 'true');
    c.setProperty('borderSide.left', 'false');
    expect(value('borderSide.left'), 'false');
    final ReportTextElement e = c.primary! as ReportTextElement;
    expect(e.borderSides, isNot(contains(ReportBorderSide.left)));
    // Choosing sides is asking for a border.
    expect(e.borderWidth, 0.5);
    expect(c.toXml(), contains('borderSides="top right bottom"'));
    c.undo();
    expect(value('borderSide.left'), 'true');
    expect(c.toXml(), isNot(contains('borderSides')));
  });

  test('texts have stretch and hide zeros', () {
    open(text);
    c
      ..setProperty('stretch', 'true')
      ..setProperty('hideZeros', 'true');
    expect(c.toXml(), contains('stretch="true" hideZeros="true"'));
    expect(
      c.previewLayout!.pages.single.primitives.whereType<ReportTextPrimitive>(),
      isEmpty,
    );
  });

  test('images and Rich Text have sides, and Rich Text stretches', () {
    open('<Image name="i" x="0" y="0" width="9mm" height="9mm" src="x"/>');
    c.setProperty('borderSide.top', 'false');
    expect(value('borderSide.top'), 'false');
    expect(keys(), isNot(contains('stretch')));
    c.dispose();
    open(
      '<WordDocument name="w" x="0" y="0" width="9mm" height="9mm" src="{{Data.x}}"/>',
    );
    c.setProperty('borderSide.top', 'false');
    expect(value('borderSide.top'), 'false');
    c.setProperty('stretch', 'true');
    expect(value('stretch'), 'true');
  });

  test('only vertical lines stretch', () {
    open('<Line name="l" x1="5mm" y1="0" x2="5mm" y2="9mm"/>');
    c.setProperty('stretch', 'true');
    expect(value('stretch'), 'true');
    c.dispose();
    open('<Line name="l" x1="5mm" y1="0" x2="50mm" y2="0"/>');
    expect(keys(), isNot(contains('stretch')));
  });

  test('a column of a table hides zeros', () {
    open(
      '<Table name="t" x="0" y="0" width="50mm"><Columns><Column header="A"/></Columns>'
      '<RowTemplate><Cell field="item.a"/></RowTemplate></Table>',
    );
    c.setProperty('cell.0.hideZeros', 'true');
    expect(value('cell.0.hideZeros'), 'true');
    expect(value('cell.0.hideZeros'), 'true');
    expect(c.toXml(), contains('hideZeros="true"'));
  });

  test('labels are translated', () {
    open(text);
    for (final String label in <String>[
      'Stretch to band', 'Hide zeros', 'Border left', 'Border top', //
      'Border right', 'Border bottom',
    ]) {
      for (final String language in <String>['de', 'ar']) {
        expect(
          ReportDesignerStrings.forLocale(Locale(language)).t(label),
          isNot(label),
          reason: '$language $label',
        );
      }
    }
  });

  testWidgets('sides and codes are painted as they print', (
    WidgetTester tester,
  ) async {
    open(
      '<Text name="a" x="0" y="0" width="40mm" height="15mm" borderWidth="3pt" borderColor="#FF0000" borderSides="left"/>',
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 900);
    addTearDown(tester.view.reset);
    final GlobalKey key = GlobalKey();
    Future<int> red() async {
      c.select(null);
      await tester.pump(const Duration(milliseconds: 300));
      late int n;
      await tester.runAsync(() async {
        final ui.Image image =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = (await image.toByteData())!;
        n = 0;
        for (int i = 0; i < bytes.lengthInBytes; i += 4) {
          if (bytes.getUint8(i) > 230 &&
              bytes.getUint8(i + 1) < 40 &&
              bytes.getUint8(i + 2) < 40) {
            n++;
          }
        }
      });
      return n;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: QudsReportDesigner(controller: c),
        ),
      ),
    );
    final int one = await red();
    c
      ..select(c.template.allElements.first.$2.id)
      ..setProperty('borderSide.bottom', 'true');
    final int two = await red();
    expect(one, greaterThan(40));
    // 40 mm more, over 15.
    expect(two, greaterThan(one * 3));
  });
}
