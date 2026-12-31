import 'package:quds_office_engine/quds_reports.dart';
import 'package:test/test.dart';

void main() {
  void spells(String language, Map<num, String> cases, {bool feminine = false}) {
    cases.forEach((num n, String words) {
      expect(
        NumberWords.spell(n, language, feminine: feminine),
        words,
        reason: '$n $language',
      );
    });
  }

  test('Catalan', () {
    spells('ca', <num, String>{
      0: 'zero',
      1: 'un',
      22: 'vint-i-dos',
      31: 'trenta-un',
      100: 'cent',
      245: 'dos-cents quaranta-cinc',
      1000: 'mil',
      1250.5: 'mil dos-cents cinquanta amb cinquanta',
      21001.05: 'vint-i-un mil un amb cinc',
      1000000: 'un milió',
      2300000: 'dos milions tres-cents mil',
      1200000000: 'mil dos-cents milions',
      -3: 'menys tres',
    });
    spells('ca', <num, String>{
      2221: 'dues mil dues-centes vint-i-una',
      2000200: 'dos milions dues-centes',
    }, feminine: true);
  });

  test('Spanish', () {
    spells('es', <num, String>{
      1: 'uno',
      16: 'dieciséis',
      21: 'veintiuno',
      45: 'cuarenta y cinco',
      100: 'cien',
      101: 'ciento uno',
      500: 'quinientos',
      777.77: 'setecientos setenta y siete con setenta y siete',
      21000: 'veintiún mil',
      31031: 'treinta y un mil treinta y uno',
      100000: 'cien mil',
      1000001: 'un millón uno',
      21000000: 'veintiún millones',
    });
    spells('es', <num, String>{
      201221: 'doscientas una mil doscientas veintiuna',
    }, feminine: true);
  });

  test('French, German, and English', () {
    spells('fr', <num, String>{
      21: 'vingt et un',
      71: 'soixante et onze',
      80: 'quatre-vingts',
      81: 'quatre-vingt-un',
      99: 'quatre-vingt-dix-neuf',
      200: 'deux cents',
      80200: 'quatre-vingt mille deux cents',
      1234.5: 'mille deux cent trente-quatre virgule cinquante',
      2000000: 'deux millions',
    });
    spells('de', <num, String>{
      1: 'eins',
      21: 'einundzwanzig',
      101: 'einhunderteins',
      1234: 'eintausendzweihundertvierunddreißig',
      1000000: 'eine Million',
      2000017: 'zwei Millionen siebzehn',
    });
    spells('en', <num, String>{42.5: 'forty-two and fifty'});
  });

  test('NUMBERWORDS takes a language, and is Arabic without one', () {
    final QudsReportEngine e = QudsReportEngine.fromXml(
      '<QudsReport><Bands><ReportHeader height="20mm">'
      '<Text x="0" y="0" width="100mm" height="5mm">'
      "{{NUMBERWORDS(Data.n, 'ca')}}|{{NUMBERWORDS(Data.none, 'es')}}"
      '</Text></ReportHeader></Bands></QudsReport>',
    );
    final String text = e
        .layout(<String, Object?>{'n': 1234.56})
        .pages
        .single
        .primitives
        .whereType<ReportTextPrimitive>()
        .map((ReportTextPrimitive t) => t.text)
        .join(' ');
    expect(text, 'mil dos-cents trenta-quatre amb cinquanta-sis|');
    expect(() => NumberWords.spell(1, 'xx'), throwsA(isA<TafqeetException>()));
  });

  test('a script changes the sides of a border', () {
    ReportDocumentLayout layout(String script) => QudsReportEngine.fromXml(
      '<QudsReport><Bands><ReportHeader height="20mm">'
      '<Text x="0" y="0" width="20mm" height="5mm" borderWidth="1pt" '
      'borderColor="#FF0000" beforePrint="$script">x</Text>'
      '</ReportHeader></Bands></QudsReport>',
    ).layout(const <String, Object?>{});
    int painted(String script) => layout(script)
        .pages
        .single
        .primitives
        .where((ReportPrimitive p) => p is! ReportTextPrimitive)
        .length;
    expect(painted("this.borderSides = 'top';"), 1);
    expect(painted("this.borderSides = 'left bottom';"), 2);
    expect(painted("this.borderSides = 'none';"), 0);
    expect(
      layout("this.borderSides = 'middle';").warnings.join(),
      contains('is not a side'),
    );
  });
}
