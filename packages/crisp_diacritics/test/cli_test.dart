import 'package:crisp_diacritics/crisp_diacritics.dart';
import 'package:test/test.dart';

import '../bin/crisp_diacritics.dart' as cli;

void main() {
  test('help and unknown commands/options', () async {
    final out = StringBuffer(), err = StringBuffer();
    expect(await cli.runCli(['--help'], out: out, err: err), 0);
    expect(out.toString(), contains('Usage:'));
    expect(err.toString(), isEmpty);

    out.clear();
    expect(await cli.runCli(['bogus'], out: out, err: err), 2);
    expect(err.toString(), contains('Unknown command'));

    err.clear();
    expect(await cli.runCli(['hebrew', '--nope', 'שלום'], out: out, err: err), 2);
    expect(err.toString(), contains('Unknown option'));
  });

  test('diacritizes Hebrew, Greek, and Arabic with options', () async {
    Future<String> run(List<String> args, {List<String>? stdinLines}) async {
      final out = StringBuffer(), err = StringBuffer();
      final code = await cli.runCli(
        args,
        out: out,
        err: err,
        inputLines: stdinLines == null ? null : Stream.fromIterable(stdinLines),
      );
      expect(code, 0, reason: err.toString());
      return out.toString().trimRight();
    }

    expect(compose(await run(['hebrew', 'בראשית ברא אלהים'])), compose('בְּרֵאשִׁית בָּרָא אֱלֹהִים'));
    expect(compose(await run(['hebrew', '--bare-name', '--dots-only', 'יהוה שמע ישראל'])), compose('יהוה שׁמע ישׂראל'));
    expect(compose(await run(['hebrew', '--mishnah', 'רבי יהודה אומר'])), compose('רְבִּי יְהוּדָה אוֹמֵר'));
    expect(await run(['hebrew', '--strip', 'בְּרֵאשִׁית']), 'בראשית');

    expect(await run(['greek', 'Εν αρχη ην ο λογος']), 'Ἐν ἀρχῇ ἦν ὁ λόγος');
    expect(await run(['greek', '--no-grave', 'αυτον και θεον ειδεν']), 'αὐτόν καί θεόν εἶδεν');
    expect(await run(['greek', '--strip', 'Ἐν ἀρχῇ ἦν ὁ λόγος']), 'Εν αρχη ην ο λογος');

    expect(
      compose(await run(['arabic', '--reduced', 'ذهب الرجل إلى المدرسة'])),
      compose('ذَهَب الرَّجُل إِلَى الْمَدْرَسَة'),
    );

    expect(await run(['beta', 'mh=nin a)/eide']), 'μῆνιν ἄειδε');
    expect(await run(['beta', '--to-beta', 'μῆνιν ἄειδε']), 'mh=nin a)/eide');
    expect(await run(['latin', 'mar7aba keef 7alak']), 'مرحبا كيف حالك');

    expect(await run(['beta'], stdinLines: ['lo/gos', '*qe/os']), 'λόγος\nΘέος');
  });
}
