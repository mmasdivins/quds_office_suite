import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';

/// Shows what the package makes of Arabic in Latin letters: `dart run tool/latin.dart mar7aba keef 7alak`
void main(List<String> arguments) {
  final reader = LatinToArabic.read(File('lib/assets/arabic_words.xz').readAsBytesSync());
  stdout.writeln(reader.convert(arguments.join(' ')));
  for (final word in arguments) {
    stdout.writeln('$word: ${reader.suggest(word).join(', ')}');
  }
}
