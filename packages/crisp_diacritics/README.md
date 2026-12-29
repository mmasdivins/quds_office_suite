# crisp_diacritics

The rules of the [Crisp Diacritics](../README.md) fonts for Dart, and what else an editor needs for old and right-to-left scripts. Pure Dart: Flutter, web, server, command line.

- **`Diacritizer`** adds points to Hebrew, accents to Ancient Greek and vowel signs to Arabic. It runs the substitution rules of the fonts on the text itself, so it writes exactly what the fonts show, and marks that are there stay. It returns changes with their places, so formatting around them survives. `Amount.reduced` leaves out dagesh, accents, or the vowels of Arabic case endings; `MarkOption` leaves Hebrew words bare that the lexicon lacks, keeps the Tetragrammaton bare, shows only Hebrew dagesh and shin/sin dots (`dageshAndShinOnly`), prefers Kaufmann readings with `MarkOption.mishnah`, or writes no Greek grave.
- **`removalOf` / `withoutMarks`** take marks away by kind: Hebrew points or cantillation, Arabic vowel signs or signs of recitation, Greek accents, breathings, other marks. Hamza, madda and the accents of other scripts stay.
- **`LatinToArabic`** reads Arabic typed as it sounds: `mar7aba keef 7alak` is مرحبا كيف حالك, `inshallah` is إن شاء الله. See below.
- **`KeyboardLayout` / `KeyboardComposer`** type Arabic, Persian (ISIRI 9147), Urdu, Ottoman, Hebrew (SI 1452, phonetic), Biblical Hebrew with cantillation (Tiro, SIL), polytonic Greek (dead keys or Beta Code), Syriac and Coptic, on any physical keyboard or on one drawn on the screen.
- **`paletteFor`** lists marks, signs and transliteration letters with their names.
- **`betaCodeToGreek` / `greekToBetaCode`** convert `mh=nin a)/eide` to μῆνιν ἄειδε and back.

```dart
import 'dart:io';

import 'package:crisp_diacritics/crisp_diacritics.dart';

void main() {
  final greek = Diacritizer.read(File('lib/assets/greek.cdr').readAsBytesSync());
  print(greek.convert('εν αρχη ην ο λογος')); // ἐν ἀρχῇ ἦν ὁ λόγος
  print(greek.changes('ο λογος')); // [TextChange(0, 1, ὁ), TextChange(3, 4, ό)]
  print(withoutMarks('בְּרֵאשִׁית', {MarkKind.hebrewPoints})); // בראשית
}
```

The rules files are `hebrew.cdr` (2.7 MB), `greek.cdr` (0.9 MB) and `arabic.cdr` (1.7 MB) in `lib/assets`. In Flutter, load them as `packages/crisp_diacritics/assets/…` or ship them yourself. Reading one takes 0.2 to 0.4 s on a desktop computer and 10 to 20 MB of memory; keep the object.

For how often Hebrew and Greek are right, see the [benchmarks and limits](../README.md) of the fonts. The Arabic rules are those of [Tashkeel Kitab](https://github.com/ieasybooks/tashkeel-kitab) by ieasybooks, which publishes its own benchmarks. They fit standard Arabic. The endings that tell the case are the part that goes wrong most often.

## Arabic in Latin letters

```dart
final reader = LatinToArabic.read(File('lib/assets/arabic_words.xz').readAsBytesSync());
print(reader.convert('mar7aba keef 7alak')); // مرحبا كيف حالك
print(reader.suggest('malik')); // ملك, مالك, …
```

The idea comes from Yamli and its open alternative [Yoom.ly](https://github.com/ieasybooks/yoom.ly) by ieasybooks; code and data are our own. The rules know digits for letters (`3` ع, `7` ح, `2` ء, `5` خ), French and English habits (`ch`, `sh`), capitals for the emphatic letters (`waSl`), left-out vowels, and the article and small words written together with the next one. They look for words in a list of 200,000 with their frequencies in standard Arabic and in the dialects of Egypt, the Levant, the Gulf and North Africa; what the list lacks is spelled letter by letter. A word takes 1 to 5 ms.

How often the word meant is offered (hamza, ة and ى not counted):

| Words | First | Among 3 | Among 8 |
|---|---:|---:|---:|
| Chat messages, held out (46 words) | 65 % | 76 % | 78 % |
| Our own list of 302 words, with which the rules were tuned | 90 % | 98 % | 100 % |

The chat messages are from [arabizi-kit-corpus](https://huggingface.co/datasets/rabeeeehh/arabizi-kit-corpus) (MIT). Their Arabic side was written by a language model and has mistakes, so 100 % cannot be reached; and 46 words are few. The engine of Yoom.ly (commit `13aa5a4`), measured with the same script, puts 48 % of them first.

The list holds words and frequencies counted from [Wikipedia](https://huggingface.co/datasets/wikimedia/wikipedia) in Arabic and Moroccan Arabic (CC BY-SA 4.0), [tweets in five dialects](https://huggingface.co/datasets/amgadhasan/arabic_tweets_dialects) (MIT) and the [Arabic Dialects Dataset](https://huggingface.co/datasets/drelhaj/Arabic-Dialects) by El-Haj, Rayson and Aboelezz (CC BY 4.0). `scripts/build_latin_arabic.py` builds it.

## Command line

```sh
dart run crisp_diacritics hebrew "בראשית ברא אלהים"
dart run crisp_diacritics hebrew --known-only --bare-name "סעראדאריו יהוה מלך"
dart run crisp_diacritics hebrew --mishnah "רבי יהודה אומר"
dart run crisp_diacritics greek --no-grave "αυτον και θεον ειδεν"
dart run crisp_diacritics arabic --reduced "ذهب الرجل إلى المدرسة"
dart run crisp_diacritics beta "mh=nin a)/eide"
dart run crisp_diacritics latin "mar7aba keef 7alak"
```

Pass `--strip` to remove marks instead of adding them, or pipe UTF-8 lines on stdin.

## Development

```sh
dart test
dart run benchmark/speed.dart
dart run tool/latin.dart mar7aba keef 7alak
```

After building the fonts, export their rules and the texts that the tests compare with HarfBuzz (from the root of the repository, corpora needed for the texts):

```sh
.venv/bin/python scripts/export_dart_rules.py
```

`scripts/generate_keyboards.py` writes the layouts from the X11 keyboard data of a Linux system. Unicode tables and Beta Code come from [CrispFolio](https://github.com/CrispStrobe/CrispFolio).

## Licence

MIT. `arabic.cdr` holds rules of Tashkeel Kitab, `hebrew.cdr` and `greek.cdr` those of the fonts in `dist/`; all three are under the SIL Open Font License 1.1. The corpora behind them are named in the [README](../README.md) of the fonts.

### Mixed Greek transcriptions

Use `MarkOption.bareWordsOnly` (CLI `--bare-words`, OpenType `ss08`) to leave words containing a precomposed marked vowel or rho intact. A bare enclitic after such a word can stay unaccented. This option can be combined with `MarkOption.acuteForGrave`. For pitch restoration on partly marked words, keep the default.
