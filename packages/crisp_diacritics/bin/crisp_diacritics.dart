import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crisp_diacritics/crisp_diacritics.dart';

const _usage = '''
Usage: dart run crisp_diacritics <command> [options] [text...]

Commands:
  hebrew   Add Biblical/Rabbinic/Modern Hebrew niqqud (or strip with --strip)
  greek    Add Ancient Greek polytonic diacritics (or strip with --strip)
  arabic   Add Arabic tashkeel via Tashkeel Kitab rules (or strip with --strip)
  beta     Convert Greek Beta Code (e.g. mh=nin a)/eide) to Unicode
  latin    Convert Arabic typed in Latin letters (Arabizi) to Arabic script

Options:
  --reduced      Reduced marks (Hebrew no consonant dagesh, Greek no accents,
                 Arabic no case endings)
  --known-only   Hebrew: leave words outside the lexicon bare (ss03)
  --bare-name    Hebrew: leave the Tetragrammaton bare (ss04)
  --dots-only    Hebrew: dagesh/mappiq and shin/sin dots only (ss05)
  --mishnah      Hebrew: prefer Kaufmann Mishnah readings (ss06)
  --bare-words   Greek: complete bare words only (ss08)
  --no-grave     Greek: keep acute in place of every grave (ss06)
  --strip        Remove diacritics instead of adding them
  --to-beta      Beta: convert Unicode Greek back to Beta Code
  -h, --help     Show this help message

If no text arguments are given, reads UTF-8 lines from stdin.
''';

Future<Uint8List> _readAsset(String name) async {
  final uri = await Isolate.resolvePackageUri(Uri.parse('package:crisp_diacritics/assets/$name'));
  if (uri != null) {
    final file = File.fromUri(uri);
    if (file.existsSync()) return file.readAsBytesSync();
  }
  final fallback = File('lib/assets/$name');
  if (fallback.existsSync()) return fallback.readAsBytesSync();
  throw FileSystemException('Asset not found: $name');
}

/// Runs the CLI with [arguments], writing output to [out] and errors to [err].
/// Returns the process exit code (0 on success, 2 on usage error).
Future<int> runCli(List<String> arguments, {StringSink? out, StringSink? err, Stream<String>? inputLines}) async {
  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;

  if (arguments.isEmpty || arguments.contains('-h') || arguments.contains('--help')) {
    stdoutSink.write(_usage);
    return 0;
  }

  final command = arguments.first;
  if (!const {'hebrew', 'greek', 'arabic', 'beta', 'latin'}.contains(command)) {
    stderrSink.writeln('Unknown command: $command\n');
    stderrSink.write(_usage);
    return 2;
  }

  var amount = Amount.full;
  var strip = false;
  var toBeta = false;
  final options = <MarkOption>{};
  final positional = <String>[];
  var parseFlags = true;

  for (final arg in arguments.skip(1)) {
    if (parseFlags && arg == '--') {
      parseFlags = false;
      continue;
    }
    if (parseFlags && arg.startsWith('-')) {
      switch (arg) {
        case '--reduced':
          amount = Amount.reduced;
        case '--known-only':
          options.add(MarkOption.knownWordsOnly);
        case '--bare-name':
          options.add(MarkOption.divineNameBare);
        case '--dots-only':
          options.add(MarkOption.dageshAndShinOnly);
        case '--mishnah':
          options.add(MarkOption.mishnah);
        case '--bare-words':
          options.add(MarkOption.bareWordsOnly);
        case '--no-grave':
          options.add(MarkOption.acuteForGrave);
        case '--strip':
          strip = true;
        case '--to-beta':
          toBeta = true;
        default:
          stderrSink.writeln('Unknown option: $arg\n');
          stderrSink.write(_usage);
          return 2;
      }
    } else {
      positional.add(arg);
    }
  }

  final String Function(String) transform;
  if (command == 'beta') {
    transform = toBeta ? greekToBetaCode : betaCodeToGreek;
  } else if (command == 'latin') {
    final reader = LatinToArabic.read(await _readAsset('arabic_words.xz'));
    transform = reader.convert;
  } else if (strip) {
    final kinds = switch (command) {
      'hebrew' => {MarkKind.hebrewPoints, MarkKind.hebrewAccents},
      'greek' => {MarkKind.greekAccents, MarkKind.greekBreathings, MarkKind.greekOther},
      'arabic' => {MarkKind.arabicVowels, MarkKind.arabicRecitation},
      _ => const <MarkKind>{},
    };
    transform = (line) => withoutMarks(line, kinds);
  } else {
    final diacritizer = Diacritizer.read(await _readAsset('$command.cdr'));
    transform = (line) => diacritizer.convert(line, amount: amount, options: options);
  }

  if (positional.isNotEmpty) {
    stdoutSink.writeln(transform(positional.join(' ')));
    return 0;
  }

  final lines = inputLines ?? stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    stdoutSink.writeln(transform(line));
  }
  return 0;
}

Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments);
}
