/// Numbers in words in Catalan, Spanish, English, French, and German, for
/// receipts and cheques (`NUMBERWORDS(1250.5, 'ca')`).
library;

import 'arabic_tafqeet.dart';
import 'english_words.dart';

/// `NumberWords.spell(1250.5, 'ca')` → `mil dos-cents cinquanta amb
/// cinquanta`.
abstract final class NumberWords {
  /// Languages that [spell] knows, besides Arabic.
  static const Set<String> languages = <String>{'ca', 'es', 'en', 'fr', 'de'};

  /// [value] in the words of [language], lower case. What is after the
  /// decimal separator, rounded to [decimals] digits, goes as another number.
  /// Throws [TafqeetException] for an unknown language or a number that is
  /// too big.
  static String spell(
    num value,
    String language, {
    bool feminine = false,
    int decimals = 2,
  }) {
    final String lang = language.trim().toLowerCase();
    if (!languages.contains(lang)) {
      throw TafqeetException('No number words in "$language"');
    }
    if (value.isNaN || value.isInfinite || value.abs() >= 1e12) {
      throw TafqeetException('Cannot spell $value');
    }
    final List<String> digits = value
        .abs()
        .toStringAsFixed(decimals)
        .split('.');
    final int whole = int.parse(digits.first);
    final int fraction = digits.length > 1 ? int.parse(digits[1]) : 0;
    String words(int n) => switch (lang) {
      'ca' => _romance(n, feminine, _ca),
      'es' => _romance(n, feminine, _es),
      'fr' => _french(n, feminine),
      'de' => _german(n, feminine),
      _ => EnglishWords.number(n),
    };
    final (String minus, String and) = switch (lang) {
      'ca' => ('menys', 'amb'),
      'es' => ('menos', 'con'),
      'fr' => ('moins', 'virgule'),
      'de' => ('minus', 'Komma'),
      _ => ('minus', 'and'),
    };
    return <String>[
      if (value < 0 && (whole > 0 || fraction > 0)) minus,
      words(whole),
      if (fraction > 0) ...<String>[and, words(fraction)],
    ].join(' ');
  }

  static String _romance(
    int n,
    bool feminine,
    String Function(int n, {required bool feminine, required bool before}) below,
  ) {
    if (n < 1000) {
      return below(n, feminine: feminine, before: false);
    }
    final bool catalan = identical(below, _ca);
    final int millions = n ~/ 1000000;
    final int thousands = n ~/ 1000 % 1000;
    final int rest = n % 1000;
    return <String>[
      if (millions == 1) catalan ? 'un milió' : 'un millón',
      if (millions > 1)
        '${millions < 1000 ? below(millions, feminine: false, before: true) : _thousands(millions, below)} '
            '${catalan ? 'milions' : 'millones'}',
      if (thousands == 1) 'mil',
      if (thousands > 1) '${below(thousands, feminine: feminine, before: true)} mil',
      if (rest > 0) below(rest, feminine: feminine, before: false),
    ].join(' ');
  }

  /// The number of millions, when they are a thousand or more.
  static String _thousands(
    int n,
    String Function(int n, {required bool feminine, required bool before}) below,
  ) => <String>[
    if (n ~/ 1000 > 1) below(n ~/ 1000, feminine: false, before: true),
    'mil',
    if (n % 1000 > 0) below(n % 1000, feminine: false, before: true),
  ].join(' ');

  static const List<String> _caOnes = <String>[
    'zero', 'u', 'dos', 'tres', 'quatre', 'cinc', 'sis', 'set', 'vuit', //
    'nou', 'deu', 'onze', 'dotze', 'tretze', 'catorze', 'quinze', 'setze',
    'disset', 'divuit', 'dinou',
  ];
  static const List<String> _caTens = <String>[
    '', '', 'vint', 'trenta', 'quaranta', 'cinquanta', 'seixanta', //
    'setanta', 'vuitanta', 'noranta',
  ];

  static String _ca(int n, {required bool feminine, required bool before}) {
    String unit(int u) => switch (u) {
      1 => feminine ? 'una' : 'un',
      2 => feminine ? 'dues' : 'dos',
      _ => _caOnes[u],
    };
    final int hundreds = n ~/ 100;
    final int rest = n % 100;
    return <String>[
      if (hundreds == 1) 'cent',
      if (hundreds > 1) '${unit(hundreds)}-${feminine ? 'centes' : 'cents'}',
      if (rest > 0 || n == 0)
        rest < 20
            ? unit(rest)
            : rest % 10 == 0
            ? _caTens[rest ~/ 10]
            : '${_caTens[rest ~/ 10]}${rest < 30 ? '-i-' : '-'}${unit(rest % 10)}',
    ].join(' ');
  }

  static const List<String> _esOnes = <String>[
    'cero', 'uno', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', //
    'ocho', 'nueve', 'diez', 'once', 'doce', 'trece', 'catorce', 'quince',
    'dieciséis', 'diecisiete', 'dieciocho', 'diecinueve', 'veinte',
    'veintiuno', 'veintidós', 'veintitrés', 'veinticuatro', 'veinticinco',
    'veintiséis', 'veintisiete', 'veintiocho', 'veintinueve',
  ];
  static const List<String> _esTens = <String>[
    '', '', '', 'treinta', 'cuarenta', 'cincuenta', 'sesenta', 'setenta', //
    'ochenta', 'noventa',
  ];
  static const List<String> _esHundreds = <String>[
    '', 'ciento', 'doscient', 'trescient', 'cuatrocient', 'quinient', //
    'seiscient', 'setecient', 'ochocient', 'novecient',
  ];

  static String _es(int n, {required bool feminine, required bool before}) {
    String unit(int u) => switch (u) {
      1 when feminine => 'una',
      1 when before => 'un',
      21 when feminine => 'veintiuna',
      21 when before => 'veintiún',
      _ => _esOnes[u],
    };
    final int hundreds = n ~/ 100;
    final int rest = n % 100;
    return <String>[
      if (hundreds == 1) rest == 0 ? 'cien' : 'ciento',
      if (hundreds > 1) '${_esHundreds[hundreds]}${feminine ? 'as' : 'os'}',
      if (rest > 0 || n == 0)
        rest < 30
            ? unit(rest)
            : rest % 10 == 0
            ? _esTens[rest ~/ 10]
            : '${_esTens[rest ~/ 10]} y ${unit(rest % 10)}',
    ].join(' ');
  }

  static const List<String> _frOnes = <String>[
    'zéro', 'un', 'deux', 'trois', 'quatre', 'cinq', 'six', 'sept', //
    'huit', 'neuf', 'dix', 'onze', 'douze', 'treize', 'quatorze', 'quinze',
    'seize', 'dix-sept', 'dix-huit', 'dix-neuf',
  ];
  static const List<String> _frTens = <String>[
    '', '', 'vingt', 'trente', 'quarante', 'cinquante', 'soixante', //
    'soixante', 'quatre-vingt', 'quatre-vingt',
  ];

  static String _french(int n, bool feminine) {
    String below(int n, {required bool last, bool feminine = false}) {
      final int hundreds = n ~/ 100;
      final int rest = n % 100;
      final String tail;
      if (rest < 20) {
        tail = rest == 1 && feminine ? 'une' : _frOnes[rest];
      } else {
        final int ten = rest ~/ 10;
        // 70 and 90 count on from 60 and 80.
        final int unit = ten == 7 || ten == 9 ? rest % 10 + 10 : rest % 10;
        final String word = unit == 1 && feminine ? 'une' : _frOnes[unit];
        tail = unit == 0
            ? '${_frTens[ten]}${ten == 8 && last ? 's' : ''}'
            : ten < 8 && rest % 10 == 1
            ? '${_frTens[ten]} et $word'
            : '${_frTens[ten]}-$word';
      }
      return <String>[
        if (hundreds > 1) _frOnes[hundreds],
        if (hundreds > 0) hundreds > 1 && rest == 0 && last ? 'cents' : 'cent',
        if (rest > 0 || n == 0) tail,
      ].join(' ');
    }

    final int billions = n ~/ 1000000000;
    final int millions = n ~/ 1000000 % 1000;
    final int thousands = n ~/ 1000 % 1000;
    final int rest = n % 1000;
    return <String>[
      if (billions > 0)
        '${below(billions, last: true)} milliard${billions > 1 ? 's' : ''}',
      if (millions > 0)
        '${below(millions, last: true)} million${millions > 1 ? 's' : ''}',
      if (thousands == 1) 'mille',
      if (thousands > 1) '${below(thousands, last: false)} mille',
      if (rest > 0 || n == 0) below(rest, last: true, feminine: feminine),
    ].join(' ');
  }

  static const List<String> _deOnes = <String>[
    'null', 'ein', 'zwei', 'drei', 'vier', 'fünf', 'sechs', 'sieben', //
    'acht', 'neun', 'zehn', 'elf', 'zwölf', 'dreizehn', 'vierzehn',
    'fünfzehn', 'sechzehn', 'siebzehn', 'achtzehn', 'neunzehn',
  ];
  static const List<String> _deTens = <String>[
    '', '', 'zwanzig', 'dreißig', 'vierzig', 'fünfzig', 'sechzig', //
    'siebzig', 'achtzig', 'neunzig',
  ];

  static String _german(int n, bool feminine) {
    // The ending of a one that is the last word: eins, eine.
    String below(int n, String one) {
      final int hundreds = n ~/ 100;
      final int rest = n % 100;
      return '${hundreds > 0 ? '${_deOnes[hundreds]}hundert' : ''}'
          '${rest == 0
              ? n == 0
                    ? 'null'
                    : ''
              : rest == 1
              ? one
              : rest < 20
              ? _deOnes[rest]
              : '${rest % 10 == 0 ? '' : '${_deOnes[rest % 10]}und'}${_deTens[rest ~/ 10]}'}';
    }

    final int billions = n ~/ 1000000000;
    final int millions = n ~/ 1000000 % 1000;
    final int thousands = n ~/ 1000 % 1000;
    final int rest = n % 1000;
    return <String>[
      if (billions > 0)
        '${below(billions, 'eine')} Milliarde${billions > 1 ? 'n' : ''}',
      if (millions > 0)
        '${below(millions, 'eine')} Million${millions > 1 ? 'en' : ''}',
      if (n % 1000000 > 0 || n == 0)
        '${thousands > 0 ? '${below(thousands, 'ein')}tausend' : ''}'
            '${rest > 0 || n == 0 ? below(rest, feminine ? 'eine' : 'eins') : ''}',
    ].join(' ');
  }
}
