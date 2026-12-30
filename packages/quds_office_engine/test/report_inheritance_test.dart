import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_office_engine/quds_office_engine.dart';
import 'package:test/test.dart';

/// A 1×1 PNG, with [tail] after its end so that pictures differ.
Uint8List png(int tail) => Uint8List.fromList(<int>[
  ...base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
  tail,
]);

String layout({
  String attributes = '',
  String settings =
      '<Margins top="10mm" bottom="10mm" left="10mm" right="10mm"/>'
      '<Colors primary="#112233"/>',
  String variables = '<Var name="company" value="Acme"/>',
  String header =
      '<Element type="Image" name="logo" x="10mm" y="2mm" width="30mm" height="10mm" src="logo"/>'
      '<Element type="Text" name="title" x="50mm" y="2mm" width="60mm" height="8mm" color="primary">{{Variables.company}}</Element>',
  String bands = '',
}) =>
    '<QudsReport name="Base" pageSize="A4" $attributes>'
    '<Settings>$settings</Settings>'
    '<Variables>$variables</Variables>'
    '<Bands><PageHeader height="20mm">$header</PageHeader>$bands</Bands>'
    '</QudsReport>';

Uint8List pack(String xml, {Map<String, Uint8List>? images}) =>
    ReportPackage(xml: xml, images: images).encode();

/// A report derived from [base], changed by [edit], as saved bytes.
Uint8List derived(
  Uint8List base, {
  String report = 'base',
  void Function(ReportTemplate t, Map<String, Uint8List> images)? edit,
}) {
  final QudsReportEngine engine = QudsReportEngine.fromPackage(
    ReportInheritance.derive(
      ReportPackage.decode(base),
      report: report,
      name: 'Child',
    ).encode(),
  );
  edit?.call(engine.template, engine.images);
  return engine.toPackage();
}

QudsReportEngine open(Uint8List bytes, Map<String, Uint8List> store) =>
    QudsReportEngine.fromPackage(
      bytes,
      baseResolver: (String report) => store[report],
    );

ReportTextElement text(ReportTemplate t, String name) =>
    t.elementNamed(name)!.$2 as ReportTextElement;

List<String?> names(ReportBand band) => <String?>[
  for (final ReportElement e in band.elements) e.name,
];

double mm(double v) => v * 72 / 25.4;

void main() {
  test('a derived report follows its base and keeps what it changed', () {
    final Uint8List child = derived(
      pack(layout()),
      edit: (ReportTemplate t, _) {
        text(t, 'title').style.fontSize = 20;
        t.ensureBand(ReportBandKind.detail).elements.add(
          ReportTextElement(name: 'line', width: 100, height: 12, text: 'own'),
        );
      },
    );
    final QudsReportEngine engine = open(child, <String, Uint8List>{
      'base': pack(
        layout(
          settings:
              '<Margins top="15mm" bottom="10mm" left="10mm" right="10mm"/>'
              '<Colors primary="#445566" accent="#FF0000"/>',
          variables:
              '<Var name="company" value="Acme Ltd"/><Var name="vat" value="X1"/>',
          header:
              '<Element type="Text" name="title" x="55mm" y="2mm" width="60mm" height="8mm" color="accent">Hi</Element>'
              '<Element type="Text" name="address" x="10mm" y="12mm" width="60mm" height="5mm">Street</Element>',
        ),
      ),
    });
    final ReportTemplate t = engine.template;
    expect(engine.diagnostics, isEmpty);
    expect(t.name, 'Child');
    expect(t.margins.top, closeTo(mm(15), 0.1));
    expect(t.colors, <String, String>{
      'primary': '#445566',
      'accent': '#FF0000',
    });
    expect(t.variables.map((ReportVariable v) => v.value), <String>[
      'Acme Ltd',
      'X1',
    ]);
    expect(names(t.band(ReportBandKind.pageHeader)!), <String>[
      'title',
      'address',
    ]);
    final ReportTextElement title = text(t, 'title');
    expect(title.x, closeTo(mm(55), 0.1));
    expect(title.text, 'Hi');
    expect(title.style.color, 'accent');
    expect(title.style.fontSize, 20);
    expect(text(t, 'line').text, 'own');
    expect(t.base!.overridesOf(t, title), <String>{'fontSize'});
    expect(t.base!.overridesOf(t, text(t, 'address')), isEmpty);
    expect(t.base!.inherits(text(t, 'line')), isFalse);
    expect(engine.exportToPdfSync(<String, Object?>{}), isNotEmpty);
  });

  test('without its base the report is as it was saved', () {
    final Uint8List child = derived(pack(layout()));
    final QudsReportEngine alone = QudsReportEngine.fromPackage(child);
    expect(alone.diagnostics, isEmpty);
    expect(text(alone.template, 'title').text, '{{Variables.company}}');
    final QudsReportEngine missing = open(child, <String, Uint8List>{});
    expect(missing.diagnostics.single.message, contains('is missing'));
    expect(missing.toXml(), alone.toXml());
    final QudsReportEngine damaged = open(child, <String, Uint8List>{
      'base': Uint8List.fromList(utf8.encode('<nope')),
    });
    expect(damaged.diagnostics.single.message, contains('is damaged'));
    expect(damaged.toXml(), alone.toXml());
  });

  test('saving and opening again keeps the changes apart', () {
    Uint8List child = derived(
      pack(layout()),
      edit: (ReportTemplate t, _) => text(t, 'title').text = 'Mine',
    );
    final Uint8List second = pack(
      layout(attributes: 'orientation="Landscape"'),
    );
    child = open(child, <String, Uint8List>{'base': second}).toPackage();
    final ReportTemplate t = open(child, <String, Uint8List>{
      'base': pack(layout(variables: '<Var name="company" value="New"/>')),
    }).template;
    expect(text(t, 'title').text, 'Mine');
    expect(t.orientation, ReportOrientation.portrait);
    expect(t.variables.single.value, 'New');
  });

  test('changes pass through several levels', () {
    final Uint8List root = pack(layout());
    final Uint8List middle = derived(
      root,
      report: 'root',
      edit: (ReportTemplate t, _) => text(t, 'title').style.bold = true,
    );
    final Uint8List leaf = derived(middle, report: 'middle');
    final Map<String, Uint8List> store = <String, Uint8List>{
      'middle': middle,
      'root': pack(layout(header: '<Element type="Text" name="title" x="1mm" y="1mm" width="60mm" height="8mm">Root 2</Element>')),
    };
    final ReportTextElement title = text(open(leaf, store).template, 'title');
    expect(title.text, 'Root 2');
    expect(title.style.bold, isTrue);
  });

  test('asynchronous stores load the whole chain', () async {
    final Uint8List middle = derived(pack(layout()), report: 'root');
    final List<String> asked = <String>[];
    final ReportResolution r = await ReportInheritance.resolveAsync(
      ReportPackage.decode(derived(middle, report: 'middle')),
      (String report) async {
        asked.add(report);
        return report == 'middle'
            ? middle
            : pack(layout(variables: '<Var name="company" value="Far"/>'));
      },
    );
    expect(asked, <String>['middle', 'root']);
    expect(r.diagnostics, isEmpty);
    expect(r.package.xml, contains('value="Far"'));
  });

  test('reports that inherit from each other still open', () {
    final Uint8List a = derived(pack(layout()), report: 'b');
    final Uint8List b = derived(pack(layout()), report: 'a');
    final QudsReportEngine engine = open(a, <String, Uint8List>{
      'a': a,
      'b': b,
    });
    expect(engine.diagnostics.single.message, contains('b → a → b'));
    expect(text(engine.template, 'title').text, isNotEmpty);
  });

  test('pictures follow the base unless they were replaced', () {
    final Uint8List base = pack(
      layout(),
      images: <String, Uint8List>{'logo': png(1), 'stamp': png(2)},
    );
    final Uint8List child = derived(
      base,
      edit: (_, Map<String, Uint8List> images) => images['stamp'] = png(9),
    );
    expect(
      ReportPackage.decode(child).base!.images.keys,
      <String>['logo'],
    );
    final QudsReportEngine engine = open(child, <String, Uint8List>{
      'base': pack(
        layout(),
        images: <String, Uint8List>{
          'logo': png(3),
          'stamp': png(4),
          'extra': png(5),
        },
      ),
    });
    expect(engine.images['logo'], png(3));
    expect(engine.images['stamp'], png(9));
    expect(engine.images['extra'], png(5));
  });

  test('a picture that left the base stays while it is used', () {
    final Uint8List child = derived(
      pack(layout(), images: <String, Uint8List>{'logo': png(1), 'old': png(2)}),
      edit: (ReportTemplate t, _) => t
          .ensureBand(ReportBandKind.detail)
          .elements
          .add(ReportImageElement(name: 'mine', source: 'logo', width: 9, height: 9)),
    );
    final QudsReportEngine engine = open(child, <String, Uint8List>{
      'base': pack(layout(header: '')),
    });
    expect(engine.images.keys, <String>['logo']);
    expect(names(engine.template.band(ReportBandKind.detail)!), <String>[
      'mine',
    ]);
  });

  test('new names and sections of the base do not replace those of the '
      'report', () {
    final Uint8List child = derived(
      pack(layout()),
      edit: (ReportTemplate t, _) => t
          .ensureBand(ReportBandKind.detail)
          .elements
          .add(ReportTextElement(name: 'note', text: 'own', width: 50, height: 12)),
    );
    final QudsReportEngine engine = open(child, <String, Uint8List>{
      'base': pack(
        layout(
          bands:
              '<Detail height="8mm"><Element type="Text" name="note" x="1mm" y="1mm" width="50mm" height="5mm">base</Element></Detail>',
        ),
      ),
    });
    final List<ReportSection> sections = engine.template.sections;
    expect(sections, hasLength(2));
    expect(
      (sections[0].detail!.elements.single as ReportTextElement).text,
      'base',
    );
    expect(
      (sections[1].detail!.elements.single as ReportTextElement).text,
      'own',
    );
    expect(engine.diagnostics.single.message, contains('"note" is now'));
  });

  test('elements keep their place in the painting order', () {
    String box(String name) =>
        '<Element type="Shape" kind="Rectangle" name="$name" x="1mm" y="1mm" width="5mm" height="5mm"/>';
    final Uint8List base = pack(layout(header: box('a') + box('b')));
    ReportBand header(ReportTemplate t) => t.band(ReportBandKind.pageHeader)!;
    final Uint8List child = derived(
      base,
      edit: (ReportTemplate t, _) => header(
        t,
      ).elements.insert(1, ReportShapeElement(name: 'own', width: 9, height: 9)),
    );
    final Map<String, Uint8List> store = <String, Uint8List>{
      'base': pack(layout(header: box('b') + box('c') + box('a'))),
    };
    expect(names(header(open(child, store).template)), <String>[
      'b',
      'c',
      'a',
      'own',
    ]);
    final Uint8List turned = derived(
      base,
      edit: (ReportTemplate t, _) =>
          header(t).elements.insert(0, header(t).elements.removeLast()),
    );
    expect(names(header(open(turned, store).template)), <String>[
      'b',
      'c',
      'a',
    ]);
  });

  test('an element moved to another band stays there', () {
    final Uint8List child = derived(
      pack(layout()),
      edit: (ReportTemplate t, _) {
        final (ReportBand band, ReportElement e) = t.elementNamed('title')!;
        band.elements.remove(e);
        t.ensureBand(ReportBandKind.pageFooter).elements.add(e);
      },
    );
    final ReportTemplate t = open(child, <String, Uint8List>{
      'base': pack(layout(header: layoutTitle('Moved'))),
    }).template;
    final (ReportBand band, ReportElement e) = t.elementNamed('title')!;
    expect(band.kind, ReportBandKind.pageFooter);
    expect((e as ReportTextElement).text, 'Moved');
    expect(t.base!.overridesOf(t, e), <String>{'band'});
  });

  test('the origin of the coordinates can change in the base', () {
    final Uint8List child = derived(
      pack(layout()),
      edit: (ReportTemplate t, _) => t
          .band(ReportBandKind.pageHeader)!
          .elements
          .add(ReportTextElement(name: 'own', x: mm(30), width: 50, height: 9)),
    );
    final ReportTemplate t = open(child, <String, Uint8List>{
      'base': pack(layout(attributes: 'coordinateOrigin="margin"')),
    }).template;
    expect(t.coordinateOrigin, ReportCoordinateOrigin.margin);
    expect(text(t, 'own').x, closeTo(mm(20), 0.1));
    expect(text(t, 'title').x, closeTo(mm(50), 0.1));
  });

  test('every ready-made template can be a base without changing', () {
    for (final ReportTemplateInfo info in ReportTemplates.all) {
      final ReportPackage base = info.package();
      final ReportPackage child = ReportInheritance.derive(base, report: 'b');
      final ReportResolution r = ReportInheritance.resolve(
        ReportPackage.decode(child.encode()),
        (_) => base.encode(),
      );
      expect(r.diagnostics, isEmpty, reason: info.id);
      expect(r.package.xml, child.xml, reason: info.id);
      final ReportTemplate t = QudsReportXmlParser()
          .parse(r.package.xml)
          .template;
      for (final (ReportBand _, ReportElement e) in t.allElements) {
        expect(r.package.base!.inherits(e), isTrue);
        expect(
          r.package.base!.overridesOf(t, e),
          isEmpty,
          reason: '${info.id}: ${e.displayName}',
        );
      }
    }
  });
}

String layoutTitle(String text) =>
    '<Element type="Text" name="title" x="50mm" y="2mm" width="60mm" height="8mm" color="primary">$text</Element>';
