import 'package:quds_office_engine/quds_office_engine.dart'
    show withoutOptionalMarks;

/// [text] as the searches in mail compare it: in lower case, and Hebrew, Greek,
/// Arabic and Syriac letters without their marks, so that a name typed without
/// vowel signs finds the one that has them. Accents on Latin letters stay.
String mailSearchText(String text) {
  final letters = withoutOptionalMarks(text).toLowerCase();
  return letters.contains('ς') ? letters.replaceAll('ς', 'σ') : letters;
}

/// SQLite takes a vowel sign for the end of a word, so the indexes hold the
/// letters alone. This finds the rows of older versions that can have marks.
/// It has few ranges because SQLite tries them all for every character.
const marksGlob = '*[\u0370-\u03FF\u0591-\u08FF\u1F00-\u1FFF\uFB1D-\uFB4F]*';
