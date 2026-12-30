import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_report_studio/src/report_document.dart';

void main() {
  test('a report follows its base file, also when the folder moves', () async {
    final Directory dir = Directory.systemTemp.createTempSync('quds_base');
    addTearDown(() => dir.deleteSync(recursive: true));
    final String sep = Platform.pathSeparator;
    Directory folder = Directory('${dir.path}${sep}a')..createSync();
    void writeBase(String text) =>
        File('${folder.path}${sep}base.qrep').writeAsBytesSync(
          ReportPackage(
            xml:
                '<QudsReport name="Base"><Bands><PageHeader height="20mm">'
                '<Element type="Text" name="title" x="1mm" y="1mm" width="60mm" height="8mm">$text</Element>'
                '</PageHeader></Bands></QudsReport>',
          ).encode(),
        );
    writeBase('One');
    final ReportDocument doc = ReportDocument();
    addTearDown(doc.dispose);
    String title() =>
        (doc.controller.template.elementNamed('title')!.$2 as ReportTextElement)
            .text;

    await doc.newFromBase('${folder.path}${sep}base.qrep');
    expect(doc.path, isNull);
    expect(title(), 'One');
    await doc.saveTo('${folder.path}${sep}offer.qrep');
    writeBase('Two');
    await doc.open('${folder.path}${sep}offer.qrep');
    expect(title(), 'Two');
    expect(doc.dirty, isFalse);

    folder = folder.renameSync('${dir.path}${sep}b');
    writeBase('Three');
    await doc.open('${folder.path}${sep}offer.qrep');
    expect(title(), 'Three');
  });
}
