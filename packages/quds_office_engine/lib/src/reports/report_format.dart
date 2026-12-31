/// Display formats for report values (`format="currency:LYD"`).
library;

import 'arabic_tafqeet.dart';
import 'english_words.dart';
import 'report_value.dart';

/// Locale-ish defaults applied when a format omits details.
class ReportFormatDefaults {
  /// ReportFormatDefaults API.
  const ReportFormatDefaults({
    this.datePattern = 'yyyy/MM/dd',
    this.timePattern = 'HH:mm',
    this.dateTimePattern = 'yyyy/MM/dd HH:mm',
    this.decimalSeparator = '.',
    this.groupSeparator = ',',
    this.arabicDigits = false,
    this.language = 'en',
  });

  /// Pattern for `System.CurrentDate` and bare dates.
  final String datePattern;

  /// Pattern for `System.CurrentTime`.
  final String timePattern;

  /// Pattern for date-times.
  final String dateTimePattern;

  /// Decimal separator.
  final String decimalSeparator;

  /// Thousands separator.
  final String groupSeparator;

  /// Emit Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩).
  final bool arabicDigits;

  /// Language of the names of months and days ([ReportFormatter.languages]).
  final String language;

  /// copyWith API.
  ReportFormatDefaults copyWith({
    String? datePattern,
    String? timePattern,
    String? dateTimePattern,
    String? decimalSeparator,
    String? groupSeparator,
    bool? arabicDigits,
    String? language,
  }) {
    return ReportFormatDefaults(
      datePattern: datePattern ?? this.datePattern,
      timePattern: timePattern ?? this.timePattern,
      dateTimePattern: dateTimePattern ?? this.dateTimePattern,
      decimalSeparator: decimalSeparator ?? this.decimalSeparator,
      groupSeparator: groupSeparator ?? this.groupSeparator,
      arabicDigits: arabicDigits ?? this.arabicDigits,
      language: language?.trim().toLowerCase() ?? this.language,
    );
  }
}

/// Formats [ReportValue]s for display.
///
/// Format specs (case-insensitive kind, optional `:argument`):
///
/// | Spec | Example output |
/// | --- | --- |
/// | `currency:LYD` | `1,250.500 د.ل` |
/// | `currencyCode:USD` | `1,250.50 USD` |
/// | `number`, `number:2`, `n2` | `1,250.50` |
/// | `integer` | `1,251` |
/// | `percent`, `percent:1` | `12.5%` |
/// | `date`, `date:dd/MM/yyyy` | `10/10/2026` |
/// | `date:d MMMM yyyy` | `10 October 2026`, in the language of the report |
/// | `dateCa:d 'de' MMMM` | `10 d'octubre` (any of [languages]) |
/// | `dateAr:d MMMM yyyy` | `10 أكتوبر 2026` |
/// | `date:ww` | `41` (ISO 8601 week of the year) |
/// | `time`, `datetime` | `14:30` |
/// | `tafqeet:LYD` | Arabic words |
/// | `words:USD` | English words |
/// | `upper`, `lower`, `trim` | text case |
/// | `#,##0.00`, `0.0` | custom numeric pattern |
/// | `#,##0.00##` | from 2 to 4 decimals, the ones the number has |
class ReportFormatter {
  /// ReportFormatter API.
  const ReportFormatter({this.defaults = const ReportFormatDefaults()});

  /// defaults API.
  final ReportFormatDefaults defaults;

  /// Formats [value] using [spec]; a null/empty spec gives default display.
  String format(ReportValue value, [String? spec]) {
    final String s = spec?.trim() ?? '';
    if (s.isEmpty) {
      return display(value);
    }
    if (value is ReportNull) {
      return '';
    }
    final int colon = s.indexOf(':');
    final String kind = (colon < 0 ? s : s.substring(0, colon)).toLowerCase();
    final String arg = colon < 0 ? '' : s.substring(colon + 1).trim();
    if (kind.length == 6 && kind.startsWith('date')) {
      final String language = kind.substring(4);
      if (languages.containsKey(language)) {
        return _digits(
          formatDate(
            _asDate(value),
            arg.isEmpty ? defaults.datePattern : arg,
            language: language,
          ),
        );
      }
    }
    switch (kind) {
      case 'currency':
      case 'money':
        return _currency(value, arg, symbol: true);
      case 'currencycode':
        return _currency(value, arg, symbol: false);
      case 'number':
      case 'numeric':
      case 'decimal':
        return _digits(
          formatNumber(
            value.asNumber ?? 0,
            decimals: arg.isEmpty ? 2 : int.tryParse(arg) ?? 2,
          ),
        );
      case 'integer':
      case 'int':
        return _digits(formatNumber(value.asNumber ?? 0, decimals: 0));
      case 'percent':
      case 'pct':
        final num n = value.asNumber ?? 0;
        return _digits(
          '${formatNumber(n * 100, decimals: arg.isEmpty ? 0 : int.tryParse(arg) ?? 0)}%',
        );
      case 'date':
        return _digits(
          formatDate(_asDate(value), arg.isEmpty ? defaults.datePattern : arg),
        );
      case 'time':
        return _digits(
          formatDate(_asDate(value), arg.isEmpty ? defaults.timePattern : arg),
        );
      case 'datetime':
        return _digits(
          formatDate(
            _asDate(value),
            arg.isEmpty ? defaults.dateTimePattern : arg,
          ),
        );
      case 'tafqeet':
        final num? n = value.asNumber;
        if (n == null) {
          return display(value);
        }
        return ArabicTafqeet.amount(n, arg.isEmpty ? 'LYD' : arg);
      case 'words':
        final num? amount = value.asNumber;
        if (amount == null) {
          return display(value);
        }
        return EnglishWords.amount(amount, arg.isEmpty ? 'USD' : arg);
      case 'upper':
        return display(value).toUpperCase();
      case 'lower':
        return display(value).toLowerCase();
      case 'trim':
        return display(value).trim();
      case 'text':
      case 'string':
        return display(value);
    }
    final RegExpMatch? shortNumber = RegExp(r'^[nN](\d+)$').firstMatch(s);
    if (shortNumber != null) {
      return _digits(
        formatNumber(
          value.asNumber ?? 0,
          decimals: int.parse(shortNumber.group(1)!),
        ),
      );
    }
    if (RegExp(r'^[#0,.\s%]+$').hasMatch(s)) {
      return _digits(_pattern(value.asNumber ?? 0, s));
    }
    if (value is ReportDate) {
      return _digits(formatDate(value.value, s));
    }
    return display(value);
  }

  /// Default display: dates use [ReportFormatDefaults.datePattern].
  String display(ReportValue value) {
    return switch (value) {
      ReportDate(:final DateTime value) => _digits(
        value.hour == 0 && value.minute == 0 && value.second == 0
            ? formatDate(value, defaults.datePattern)
            : formatDate(value, defaults.dateTimePattern),
      ),
      ReportNumber() => _digits(
        value.displayText.replaceFirst('.', defaults.decimalSeparator),
      ),
      _ => value.displayText,
    };
  }

  /// Grouped fixed-point number (`1,234.50`).
  String formatNumber(num value, {int decimals = 2, bool group = true}) {
    if (value.isNaN || value.isInfinite) {
      return value.toString();
    }
    final bool negative = value < 0;
    final String fixed = value.abs().toStringAsFixed(decimals.clamp(0, 12));
    final int dot = fixed.indexOf('.');
    final String intPart = dot < 0 ? fixed : fixed.substring(0, dot);
    final String fracPart = dot < 0 ? '' : fixed.substring(dot + 1);
    final String grouped = group ? _group(intPart) : intPart;
    final String body = fracPart.isEmpty
        ? grouped
        : '$grouped${defaults.decimalSeparator}$fracPart';
    return negative && (value.abs() >= 0.5 * _pow10(-decimals))
        ? '-$body'
        : body;
  }

  /// Names of the months and days (from Monday), full and short, by language.
  static const Map<
    String,
    ({
      List<String> months,
      List<String> shortMonths,
      List<String> days,
      List<String> shortDays,
    })
  >
  languages = {
    'en': (
      months: <String>[
        'January', 'February', 'March', 'April', 'May', 'June', 'July', //
        'August', 'September', 'October', 'November', 'December',
      ],
      shortMonths: <String>[
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', //
        'Oct', 'Nov', 'Dec',
      ],
      days: <String>[
        'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', //
        'Saturday', 'Sunday',
      ],
      shortDays: <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
    ),
    'ca': (
      months: <String>[
        'gener', 'febrer', 'març', 'abril', 'maig', 'juny', 'juliol', //
        'agost', 'setembre', 'octubre', 'novembre', 'desembre',
      ],
      shortMonths: <String>[
        'gen.', 'febr.', 'març', 'abr.', 'maig', 'juny', 'jul.', 'ag.', //
        'set.', 'oct.', 'nov.', 'des.',
      ],
      days: <String>[
        'dilluns', 'dimarts', 'dimecres', 'dijous', 'divendres', //
        'dissabte', 'diumenge',
      ],
      shortDays: <String>['dl.', 'dt.', 'dc.', 'dj.', 'dv.', 'ds.', 'dg.'],
    ),
    'es': (
      months: <String>[
        'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', //
        'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
      ],
      shortMonths: <String>[
        'ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.', //
        'sept.', 'oct.', 'nov.', 'dic.',
      ],
      days: <String>[
        'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', //
        'domingo',
      ],
      shortDays: <String>[
        'lun.', 'mar.', 'mié.', 'jue.', 'vie.', 'sáb.', 'dom.', //
      ],
    ),
    'fr': (
      months: <String>[
        'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', //
        'août', 'septembre', 'octobre', 'novembre', 'décembre',
      ],
      shortMonths: <String>[
        'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', //
        'sept.', 'oct.', 'nov.', 'déc.',
      ],
      days: <String>[
        'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', //
        'dimanche',
      ],
      shortDays: <String>[
        'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.', //
      ],
    ),
    'de': (
      months: <String>[
        'Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', //
        'August', 'September', 'Oktober', 'November', 'Dezember',
      ],
      shortMonths: <String>[
        'Jan.', 'Feb.', 'März', 'Apr.', 'Mai', 'Juni', 'Juli', 'Aug.', //
        'Sept.', 'Okt.', 'Nov.', 'Dez.',
      ],
      days: <String>[
        'Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', //
        'Samstag', 'Sonntag',
      ],
      shortDays: <String>['Mo.', 'Di.', 'Mi.', 'Do.', 'Fr.', 'Sa.', 'So.'],
    ),
    'ar': (
      months: _arMonths,
      shortMonths: _arMonths,
      days: _arDays,
      shortDays: _arDays,
    ),
  };

  static const List<String> _arMonths = <String>[
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  static const List<String> _arDays = <String>[
    'الاثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  /// ISO 8601 week of [date], from 1 to 53, and the year it belongs to: the
  /// first days of January can be in the last week of the year before.
  static ({int week, int year}) weekOf(DateTime date) {
    // The Thursday of a week decides its year.
    final DateTime thursday = DateTime.utc(
      date.year,
      date.month,
      date.day + 4 - date.weekday,
    );
    final int day = thursday.difference(DateTime.utc(thursday.year)).inDays;
    return (week: day ~/ 7 + 1, year: thursday.year);
  }

  static final RegExp _elided = RegExp(r'(^|[^\p{L}])de $', unicode: true);

  /// Date pattern tokens: `yyyy yy MMMM MMM MM M dd d EEEE EEE ww w HH H hh h
  /// mm m ss s a`. Text in single quotes is literal. [language] is that of
  /// the names, by default the one of [defaults]; Arabic also writes `ص`/`م`
  /// for AM/PM. In Catalan, `'de' MMMM` gives `d'abril`.
  String formatDate(DateTime date, String pattern, {String? language}) {
    final String code = language ?? defaults.language;
    final names = languages[code] ?? languages['en']!;
    final bool arabic = code == 'ar';
    String two(int n) => n.toString().padLeft(2, '0');
    StringBuffer out = StringBuffer();
    var i = 0;
    while (i < pattern.length) {
      final String ch = pattern[i];
      if (ch == "'") {
        final int end = pattern.indexOf("'", i + 1);
        if (end < 0) {
          out.write(pattern.substring(i + 1));
          break;
        }
        out.write(end == i + 1 ? "'" : pattern.substring(i + 1, end));
        i = end + 1;
        continue;
      }
      var run = 1;
      while (i + run < pattern.length && pattern[i + run] == ch) {
        run++;
      }
      final int hour12 = date.hour % 12 == 0 ? 12 : date.hour % 12;
      switch (ch) {
        case 'y':
          out.write(
            run == 2
                ? two(date.year % 100)
                : date.year.toString().padLeft(run, '0'),
          );
        case 'M':
          final String month = switch (run) {
            1 => '${date.month}',
            2 => two(date.month),
            3 => names.shortMonths[date.month - 1],
            _ => names.months[date.month - 1],
          };
          if (code == 'ca' && run > 2 && 'ao'.contains(month[0])) {
            final String before = out.toString();
            if (_elided.hasMatch(before)) {
              out = StringBuffer(before.substring(0, before.length - 2))
                ..write("'");
            }
          }
          out.write(month);
        case 'd':
          out.write(run == 1 ? '${date.day}' : two(date.day));
        case 'E':
          out.write((run <= 3 ? names.shortDays : names.days)[date.weekday - 1]);
        case 'w':
          final int week = weekOf(date).week;
          out.write(run == 1 ? '$week' : two(week));
        case 'H':
          out.write(run == 1 ? '${date.hour}' : two(date.hour));
        case 'h':
          out.write(run == 1 ? '$hour12' : two(hour12));
        case 'm':
          out.write(run == 1 ? '${date.minute}' : two(date.minute));
        case 's':
          out.write(run == 1 ? '${date.second}' : two(date.second));
        case 'a':
          out.write(
            arabic
                ? (date.hour < 12 ? 'ص' : 'م')
                : (date.hour < 12 ? 'AM' : 'PM'),
          );
        default:
          out.write(ch * run);
      }
      i += run;
    }
    return out.toString();
  }

  String _currency(ReportValue value, String code, {required bool symbol}) {
    final num n = value.asNumber ?? 0;
    final ArabicCurrency? cur = code.isEmpty
        ? null
        : ArabicTafqeet.currency(code);
    final int decimals = cur?.fractionDigits ?? 2;
    final String amount = _digits(formatNumber(n, decimals: decimals));
    final String tag = cur == null
        ? code.toUpperCase()
        : (symbol ? cur.symbol : cur.code);
    if (tag.isEmpty) {
      return amount;
    }
    return '$amount $tag';
  }

  String _pattern(num value, String pattern) {
    final bool percent = pattern.contains('%');
    final num n = percent ? value * 100 : value;
    final String core = pattern.replaceAll('%', '').trim();
    final int dot = core.indexOf('.');
    final String fraction = dot < 0 ? '' : core.substring(dot + 1);
    final int decimals = fraction.length;
    // `#` after the point is a decimal that prints only when it has a value.
    final int fixedDecimals = fraction.lastIndexOf('0') + 1;
    final bool group = core.contains(',');
    final String intSpec = dot < 0 ? core : core.substring(0, dot);
    final int minInt = '0'.allMatches(intSpec).length;
    String body = formatNumber(n, decimals: decimals, group: group);
    if (fixedDecimals < decimals) {
      final int from = body.length - decimals;
      int end = body.length;
      while (end > from + fixedDecimals && body[end - 1] == '0') {
        end--;
      }
      body = body.substring(
        0,
        end == from ? from - defaults.decimalSeparator.length : end,
      );
    }
    if (minInt > 1) {
      final bool neg = body.startsWith('-');
      String digits = neg ? body.substring(1) : body;
      final int sep = digits.indexOf(defaults.decimalSeparator);
      final String whole = sep < 0 ? digits : digits.substring(0, sep);
      final String plain = whole.replaceAll(defaults.groupSeparator, '');
      if (plain.length < minInt) {
        final String padded = plain.padLeft(minInt, '0');
        digits =
            (group ? _group(padded) : padded) +
            (sep < 0 ? '' : digits.substring(sep));
      }
      body = neg ? '-$digits' : digits;
    }
    return percent ? '$body%' : body;
  }

  String _group(String digits) {
    if (digits.length <= 3 || defaults.groupSeparator.isEmpty) {
      return digits;
    }
    final StringBuffer out = StringBuffer();
    final int lead = digits.length % 3;
    if (lead > 0) {
      out.write(digits.substring(0, lead));
    }
    for (int i = lead; i < digits.length; i += 3) {
      if (out.isNotEmpty) {
        out.write(defaults.groupSeparator);
      }
      out.write(digits.substring(i, i + 3));
    }
    return out.toString();
  }

  String _digits(String text) {
    if (!defaults.arabicDigits) {
      return text;
    }
    final StringBuffer out = StringBuffer();
    for (final int cp in text.runes) {
      if (cp >= 0x30 && cp <= 0x39) {
        out.writeCharCode(0x0660 + cp - 0x30);
      } else {
        out.writeCharCode(cp);
      }
    }
    return out.toString();
  }

  static double _pow10(int exp) {
    var v = 1.0;
    if (exp >= 0) {
      for (int i = 0; i < exp; i++) {
        v *= 10;
      }
    } else {
      for (int i = 0; i < -exp; i++) {
        v /= 10;
      }
    }
    return v;
  }

  static DateTime _asDate(ReportValue value) {
    return switch (value) {
      ReportDate(:final DateTime value) => value,
      ReportText(:final String value) =>
        DateTime.tryParse(value) ?? DateTime.fromMillisecondsSinceEpoch(0),
      ReportNumber(:final num value) => DateTime.fromMillisecondsSinceEpoch(
        value.toInt(),
      ),
      _ => DateTime.fromMillisecondsSinceEpoch(0),
    };
  }
}
