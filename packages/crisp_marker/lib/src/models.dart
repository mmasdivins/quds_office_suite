/// A published model, pinned to one version of its file.
final class MarkerModel {
  const MarkerModel({
    required this.id,
    required this.title,
    required this.language,
    required this.bytes,
    required this.sha256,
    required this.source,
    required this.licence,
    required this.credit,
  });

  final String id, title;

  /// Primary language subtag.
  final String language;
  final int bytes;
  final String sha256;
  final String source;
  final String licence;

  /// Who made it, for the user to see.
  final String credit;
}

/// More of the words come out right than by the rules of `crisp_diacritics`.
const arabicMarkerModel = MarkerModel(
  id: 'marks-ichkil',
  title: 'Ichkil 0.3.0, Arabic vowel signs',
  language: 'ar',
  bytes: 7496640,
  sha256: '58512cdcb82777174786fee001cf03a6c81e527369ae2a4328e32a01070f19fd',
  source:
      'https://huggingface.co/cstr/ichkil-GGUF/resolve/'
      'e34a516ccb4105939ac611bb1b665117f8563358/ichkil-q8_0.gguf',
  licence: 'MIT',
  credit: 'Ichkil 0.3.0 by Maaouia BenHamed',
);

/// For modern Hebrew. It makes more mistakes in the Bible than the rules.
const hebrewMarkerModel = MarkerModel(
  id: 'marks-nakdimon',
  title: 'Nakdimon 2.0.0, modern Hebrew points',
  language: 'he',
  bytes: 15820192,
  sha256: '1a0e012a1fa14826426d8df488f4b3e418024cbfe5eebc9e7952e3ffbad6f5ef',
  source:
      'https://huggingface.co/cstr/nakdimon-GGUF/resolve/'
      '0d2ec27da3e5bf3d6d089677f47b925c7dcab85e/nakdimon-f16.gguf',
  licence: 'MIT',
  credit: 'Nakdimon 2.0.0 by Elazar Gershuni and Yuval Pinter',
);

/// As good as the rules, but it tells which words are doubtful; see README.md.
const greekMarkerModel = MarkerModel(
  id: 'marks-greek',
  title: 'Ancient Greek accents',
  language: 'grc',
  bytes: 12253088,
  sha256: '35bdd39f328874639b13eab1ed8fab58f7e0f84fa2789946c035f1b7092ee5ad',
  source:
      'https://huggingface.co/cstr/ancient-greek-accents-GGUF/resolve/'
      '9a29d948430c5230a50f5dfeb956c0ff7f11bdea/ancient-greek-accents-q8_0.gguf',
  licence: 'CC BY-SA 4.0',
  credit:
      'Ancient Greek accents by CrispStrobe, trained on the Greek works of the '
      'Perseus Digital Library',
);

const markerModels = [arabicMarkerModel, hebrewMarkerModel, greekMarkerModel];
