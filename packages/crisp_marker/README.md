# crisp_marker

Adds vowel signs to Arabic, points to modern Hebrew, and breathings and accents
to Ancient Greek with small neural models in the GGUF format of [CrispEmbed](https://github.com/CrispStrobe/CrispEmbed).
Pure Dart: no native library, and in browsers a small WebAssembly module does
the arithmetic. Letters and marks that are in the text stay as they are.

```dart
final marker = Marker.read(bytes); // of the file of arabicMarkerModel
final marked = applyChanges(text, marker.changes(text));
```

`steps` marks many texts and lets a page draw in between. The models are not in
this repository; `src/models.dart` names their files with length and SHA-256.

## Models or rules

Words with all marks right, on texts that neither was trained on, as far as
their authors say. Rules are those of
[`crisp_diacritics`](../crisp_diacritics) as of 25 December 2026. Measured with
`tools/diacritics/score.py` of CrispEmbed.

| Text | Words | Rules | Model |
|---|---:|---:|---:|
| Arabic news (CATT) | 11,236 | 74.6 % | **88.9 %** (Ichkil) |
| Arabic WikiNews | 17,001 | 78.9 % | **88.2 %** (Ichkil) |
| Modern Hebrew, Dicta test texts | 6,123 | 77.0 % | **91.3 %** (Nakdimon) |
| Modern Hebrew, Nakdimon test texts | 20,816 | 83.7 % | **90.5 %** (Nakdimon) |
| Mishnah, six tractates | 14,085 | 80.4 % | 80.7 % (older-hebrew-points) |
| Rashi on Genesis and Leviticus | 6,033 | **83.4 %** | 69.7 % (older-hebrew-points) |
| Jerusalem Talmud, Berakhot and Peah | 6,007 | **68.5 %** | 56.9 % (older-hebrew-points) |
| Greek, two works of Euripides and Xenophon | 15,604 | 92.5 % | 92.2 % (ancient-greek-accents) |

The model for Greek is no better than the rules, but it knows which words are
doubtful (below), so it is offered too. That for older Hebrew is not: on texts that
neither has read, the rules are better by 12 to 14 points. The Bible is no test, as the
rules contain all of it, and they may have seen parts of the Mishnah.

For Greek, `greek.dart` adds what the model does not say: which acutes are graves.
In words that are otherwise right, 98.1 % of acutes and graves are as in the
editions (rules: 97.3 %). A word that has an accent already gets no second one.

A model marks 100 to 230 words in a second in each isolate; the rules are far
faster.

## Doubtful words

`steps(…, onWord: …)` also tells each word with how sure the model is at the
letter where it is least sure. Below 0.8, a limit that was chosen on these same
texts, the word `isDoubtful` and has up to two other readings. On the first
4,600 to 5,300 words of the texts, and all of the Greek:

| Text | Doubtful words | Wrong among them | Share of all wrong words | Second reading right where the first is wrong | Second or third |
|---|---:|---:|---:|---:|---:|
| Arabic news (CATT) | 17.5 % | 35.9 % | 59.3 % | 45.2 % | 62.3 % |
| Classical Arabic | 9.1 % | 30.1 % | 74.0 % | 63.2 % | 79.2 % |
| Modern Hebrew, Dicta test texts | 15.1 % | 44.2 % | 77.3 % | 35.9 % | 45.9 % |
| Modern Hebrew, Nakdimon test texts | 12.9 % | 46.2 % | 74.1 % | 42.5 % | 53.3 % |
| Greek, two works of Euripides and Xenophon | 8.9 % | 53.5 % | 59.6 % | 47.2 % | 77.2 % |

Greek graves do not count here. With the best choice for each of these words, the
share of right words rises from 89 to 93 % in the news and from 92 to 96 % in Greek.

This finds more than showing the words where rules and model differ: with as
many words shown, 72 instead of 51 % of the wrong words in the news and 88
instead of 70 % in the Dicta texts. The product over all letters of a word is
worse for Arabic (64 % in the news). The rules' reading as a third choice would
be right for only 5 to 14 % of the wrong words shown, so it is not offered.
`tool/doubts.dart` writes the words of a file with these numbers.

## Origin

`gguf.dart`, `kernel*.dart`, `layers.dart` and `marker.dart` come from
`folio_translate` in [CrispFolio](https://github.com/CrispStrobe/CrispFolio)
(MIT). There, `kernel_code.dart` is built and tested. The tiny models in
`test/fixtures` have random weights, and `marker.json` holds what PyTorch makes
of them.

- Ichkil 0.3.0 by Maaouia BenHamed, MIT
- Nakdimon 2.0.0 by Elazar Gershuni and Yuval Pinter, MIT
