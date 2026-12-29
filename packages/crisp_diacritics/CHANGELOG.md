## Unreleased

- Updated Hebrew and Greek rule assets to match Niqqud Noto 2.006 and Polytonic Gentium 6.103.
- Added `MarkOption.mishnah` and `--mishnah` for the Kaufmann tradition of the Mishnah.
- Improved pitch recovery on short Greek forms, including ἑν, Ὠ and οὐκ ἐστιν.
- Preserved context across Hebrew hyphens and Greek editorial spacing, completed partially marked Greek and corrected shuruq filtering in reduced and dots-only Hebrew.
- Added regression checks for manual pointing, Unicode punctuation and partial input.

## 0.2.0

- Hebrew: 1,900 more full spellings of Rabbinic texts, `מקודשת`, `חייבין`, `שיתחייב`.
- Vowel signs for Arabic by the rules of Tashkeel Kitab, with or without case endings.
- `LatinToArabic`: Arabic typed as it sounds, `mar7aba` for مرحبا.
- `MarkOption`: Hebrew words that the lexicon lacks or the Tetragrammaton stay bare, Greek graves become acutes.
- `LatinToArabic.changes` and `betaCodeChanges` tell what a conversion changes, so that formatting can stay.
- Rules for Hebrew and Greek learned from more texts.

## 0.1.0

- Points for Hebrew and accents for Ancient Greek by the rules of the fonts, removal of marks by kind, keyboard layouts, palettes, Beta Code.
