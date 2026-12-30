/// Code 128 barcode encoder and PDF widget.
library;

import '../../pdf/pdf_canvas.dart';
import 'pw_box.dart';
import 'pw_core.dart';
import 'pw_flutter.dart';
import 'pw_layout.dart';
import 'pw_style.dart';
import 'pw_text.dart';
import 'pw_types.dart';

/// Encodes [data] as Code 128B patterns (bars = true modules).
class Code128Encoder {
  /// Code128Encoder API.
  const Code128Encoder();

  /// Start Code B, payload, checksum, Stop — each value maps to a pattern.
  List<bool> encode(String data) {
    final List<int> codes = <int>[104]; // Start B
    for (final int unit in data.codeUnits) {
      if (unit < 32 || unit > 126) {
        throw ArgumentError.value(
          data,
          'data',
          'Code128B requires ASCII 32–126',
        );
      }
      codes.add(unit - 32);
    }
    int checksum = codes[0];
    for (int i = 1; i < codes.length; i++) {
      checksum += codes[i] * i;
    }
    codes.add(checksum % 103);
    codes.add(106); // Stop
    final List<bool> modules = <bool>[];
    for (final int code in codes) {
      final String pattern = _patterns[code];
      for (int i = 0; i < pattern.length; i++) {
        modules.add(pattern.codeUnitAt(i) == 0x31);
      }
    }
    return modules;
  }

  /// Quiet-zone padded module list.
  List<bool> encodeWithQuietZone(String data, {int quiet = 10}) {
    final List<bool> body = encode(data);
    return <bool>[
      for (int i = 0; i < quiet; i++) false,
      ...body,
      for (int i = 0; i < quiet; i++) false,
    ];
  }

  static const List<String> _patterns = <String>[
    '11011001100', '11001101100', '11001100110', '10010011000', '10010001100',
    '10001001100', '10011001000', '10011000100', '10001100100', '11001001000',
    '11001000100', '11000100100', '10110011100', '10011011100', '10011001110',
    '10111001100', '10011101100', '10011100110', '11001110010', '11001011100',
    '11001001110', '11011100100', '11001110100', '11101101110', '11101001100',
    '11100101100', '11100100110', '11101100100', '11100110100', '11100110010',
    '11011011000', '11011000110', '11000110110', '10100011000', '10001011000',
    '10001000110', '10110001000', '10001101000', '10001100010', '11010001000',
    '11000101000', '11000100010', '10110111000', '10110001110', '10001101110',
    '10111011000', '10111000110', '10001110110', '11101110110', '11010001110',
    '11000101110', '11011101000', '11011100010', '11011101110', '11101011000',
    '11101000110', '11100010110', '11101101000', '11101100010', '11100011010',
    '11101111010', '11001000010', '11110001010', '10100110000', '10100001100',
    '10010110000', '10010000110', '10000101100', '10000100110', '10110010000',
    '10110000100', '10011010000', '10011000010', '10000110100', '10000110010',
    '11000010010', '11001010000', '11110111010', '11000010100', '10001111010',
    '10100111100', '10010111100', '10010011110', '10111100100', '10011110100',
    '10011110010', '11110100100', '11110010100', '11110010010', '11011011110',
    '11011110110', '11110110110', '10101111000', '10100011110', '10001011110',
    '10111101000', '10111100010', '11110101000', '11110100010', '10111011110',
    '10111101110', '11101011110', '11110101110', '11010000100', '11010010000',
    '11010011100', '1100011101011',
  ];
}

/// Draws a Code 128 barcode.
class Barcode extends Widget {
  /// Barcode API.
  const Barcode(
    this.data, {
    this.width = 200,
    this.height = 48,
    this.drawText = true,
    this.color = '000000',
  });

  /// data API.
  final String data;

  /// width API.
  final double width;

  /// height API.
  final double height;

  /// drawText API.
  final bool drawText;

  /// color API.
  final String color;

  @override
  PwBox layout(Context context, BoxConstraints constraints) {
    final List<bool> modules =
        const Code128Encoder().encodeWithQuietZone(data);
    final double textSlot = drawText ? 12.0 : 0.0;
    final double barH = (height - textSlot).clamp(8.0, height);
    final PwSize barSize = PwSize(width, barH);
    final Widget bars = CustomPaint(
      size: barSize,
      painter: (PdfCanvas canvas, PwSize box) {
        canvas.endText();
        final double moduleW = box.width / modules.length;
        canvas.setFillColor(color);
        for (int i = 0; i < modules.length; i++) {
          if (!modules[i]) {
            continue;
          }
          canvas.rect(i * moduleW, 0, moduleW + 0.05, box.height);
          canvas.fill();
        }
      },
    );
    if (!drawText) {
      return bars.layout(context, constraints);
    }
    return Column(
      children: <Widget>[
        bars,
        const SizedBox(height: 2),
        Text(
          data,
          style: const TextStyle(fontSize: 8, color: '455A64'),
        ),
      ],
    ).layout(context, constraints);
  }
}

/// Code 39 modules (bars = true), including quiet zones.
///
/// Wide bars are two and a half times as wide as narrow ones, so a narrow
/// bar is two modules.
class Code39Encoder {
  /// Code39Encoder API.
  const Code39Encoder();

  static const String _alphabet =
      r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-. $/+%*';

  /// Nine bars and spaces for each character; `1` is a wide one.
  static const List<String> _codes = <String>[
    '000110100', '100100001', '001100001', '101100000', '000110001', //
    '100110000', '001110000', '000100101', '100100100', '001100100',
    '100001001', '001001001', '101001000', '000011001', '100011000',
    '001011000', '000001101', '100001100', '001001100', '000011100',
    '100000011', '001000011', '101000010', '000010011', '100010010',
    '001010010', '000000111', '100000110', '001000110', '000010110',
    '110000001', '011000001', '111000000', '010010001', '110010000',
    '011010000', '010000101', '110000100', '011000100', '010101000',
    '010100010', '010001010', '000101010', '010010100',
  ];

  /// [data] as it is encoded: Code 39 has no lower case.
  static String normalize(String data) => data.toUpperCase();

  /// Encodes [data] between its start and stop characters.
  List<bool> encode(String data) {
    final String text = normalize(data);
    final List<bool> out = List<bool>.filled(20, false, growable: true);
    void add(int code) {
      for (int i = 0; i < 9; i++) {
        out.addAll(
          List<bool>.filled(_codes[code][i] == '1' ? 5 : 2, i.isEven),
        );
      }
    }

    add(43);
    for (final String c in text.split('')) {
      final int code = _alphabet.indexOf(c);
      if (code < 0 || code == 43) {
        throw ArgumentError.value(
          data,
          'data',
          r'Code 39 allows A-Z, 0-9, spaces and - . $ / + %',
        );
      }
      out.addAll(const <bool>[false, false]);
      add(code);
    }
    out.addAll(const <bool>[false, false]);
    add(43);
    out.addAll(List<bool>.filled(20, false));
    return out;
  }
}

/// EAN-13 modules (bars = true), including quiet zones.
class Ean13Encoder {
  /// Ean13Encoder API.
  const Ean13Encoder();

  static const List<String> _l = <String>[
    '0001101',
    '0011001',
    '0010011',
    '0111101',
    '0100011',
    '0110001',
    '0101111',
    '0111011',
    '0110111',
    '0001011',
  ];
  static const List<String> _g = <String>[
    '0100111',
    '0110011',
    '0011011',
    '0100001',
    '0011101',
    '0111001',
    '0000101',
    '0010001',
    '0001001',
    '0010111',
  ];
  static const List<String> _r = <String>[
    '1110010',
    '1100110',
    '1101100',
    '1000010',
    '1011100',
    '1001110',
    '1010000',
    '1000100',
    '1001000',
    '1110100',
  ];
  static const List<String> _parity = <String>[
    'LLLLLL',
    'LLGLGG',
    'LLGGLG',
    'LLGGGL',
    'LGLLGG',
    'LGGLLG',
    'LGGGLL',
    'LGLGLG',
    'LGLGGL',
    'LGGLGL',
  ];

  /// Encodes 12 or 13 digits. A 12-digit payload gets its check digit.
  List<bool> encode(String data) {
    final String digits = data.trim();
    if (!RegExp(r'^\d{12,13}$').hasMatch(digits)) {
      throw ArgumentError.value(data, 'data', 'EAN-13 needs 12 or 13 digits');
    }
    final String body = digits.length == 12 ? '$digits${check(digits)}' : digits;
    if (digits.length == 13 && check(digits.substring(0, 12)) != digits[12]) {
      throw ArgumentError.value(data, 'data', 'EAN-13 check digit is wrong');
    }
    final String parity = _parity[int.parse(body[0])];
    final StringBuffer bits = StringBuffer('0000000101');
    for (int i = 0; i < 6; i++) {
      final int d = int.parse(body[i + 1]);
      bits.write(parity[i] == 'L' ? _l[d] : _g[d]);
    }
    bits.write('01010');
    for (int i = 0; i < 6; i++) {
      bits.write(_r[int.parse(body[i + 7])]);
    }
    bits.write('101000000');
    return <bool>[for (final int c in bits.toString().codeUnits) c == 0x31];
  }

  /// Modulo-10 check digit for the first 12 digits.
  static String check(String twelve) {
    var sum = 0;
    for (int i = 0; i < 12; i++) {
      final int d = twelve.codeUnitAt(i) - 0x30;
      sum += d * (i.isEven ? 1 : 3);
    }
    return '${(10 - sum % 10) % 10}';
  }
}

/// Encodes GS1-128: a Code 128 whose data are fields with a number in
/// parentheses, as in `(01)08412345678905(10)LOT7`.
class Gs1128Encoder {
  /// Gs1128Encoder API.
  const Gs1128Encoder();

  /// Digits of the fields that always have the same length, by the first two
  /// of their number. After any other field, a mark tells that it ended.
  static const Map<String, int> _fixed = <String, int>{
    '00': 18, '01': 14, '02': 14, '03': 14, '04': 16, '20': 2, '41': 13, //
    '11': 6, '12': 6, '13': 6, '14': 6, '15': 6, '16': 6, '17': 6, '18': 6,
    '19': 6, '31': 6, '32': 6, '33': 6, '34': 6, '35': 6, '36': 6,
  };

  /// Ends a field in the data that a reader gives.
  static const String separator = '\x1D';

  static final RegExp _field = RegExp(r'\((\d{2,4})\)([^(]*)');

  /// [data] with the check digit of its codes `(00)`, `(01)` and `(02)` when
  /// that is the only digit missing.
  static String normalize(String data) => data.trim().replaceAllMapped(_field, (
    Match m,
  ) {
    final String value = m[2]!.trim();
    final int? length = const <String, int>{
      '00': 18,
      '01': 14,
      '02': 14,
    }[m[1]];
    return '(${m[1]})$value'
        '${length != null && value.length == length - 1 && _digits(value) ? checkDigit(value) : ''}';
  });

  /// GS1 check digit of [digits].
  static int checkDigit(String digits) {
    var sum = 0;
    for (int i = 0; i < digits.length; i++) {
      final int d = digits.codeUnitAt(digits.length - 1 - i) - 48;
      sum += i.isEven ? d * 3 : d;
    }
    return (10 - sum % 10) % 10;
  }

  static bool _digits(String s) => RegExp(r'^\d+$').hasMatch(s);

  /// What the code holds after its first mark, with [separator] where a field
  /// of variable length ends. Data without parentheses are taken as they are.
  static String content(String data) {
    final String all = normalize(data);
    if (!all.startsWith('(')) {
      return all;
    }
    final StringBuffer out = StringBuffer();
    var at = 0;
    var open = false;
    for (final RegExpMatch m in _field.allMatches(all)) {
      if (m.start != at) {
        break;
      }
      at = m.end;
      final String id = m[1]!;
      final String value = m[2]!;
      final int? length = _fixed[id.substring(0, 2)];
      if (value.isEmpty) {
        throw ArgumentError.value(data, 'data', 'Field ($id) is empty');
      }
      if (length != null && (value.length != length || !_digits(value))) {
        throw ArgumentError.value(
          data,
          'data',
          'Field ($id) needs $length digits',
        );
      }
      if (open) {
        out.write(separator);
      }
      out.write('$id$value');
      open = length == null;
    }
    if (at != all.length) {
      throw ArgumentError.value(
        data,
        'data',
        'GS1 codes need fields such as (01)08412345678905',
      );
    }
    return out.toString();
  }

  /// Values of the symbols of [data], from the start to the last character.
  static List<int> values(String data) {
    const int toC = 99;
    const int toB = 100;
    const int mark = 102;
    final String s = content(data);
    int run(int from) {
      var n = 0;
      while (from + n < s.length &&
          s.codeUnitAt(from + n) >= 48 &&
          s.codeUnitAt(from + n) <= 57) {
        n++;
      }
      return n;
    }

    var pairs = run(0) >= 4;
    final List<int> out = <int>[if (pairs) 105 else 104, mark];
    var i = 0;
    while (i < s.length) {
      if (s[i] == separator) {
        out.add(mark);
        i++;
        continue;
      }
      final int digits = run(i);
      if (pairs) {
        if (digits >= 2) {
          out.add(int.parse(s.substring(i, i + 2)));
          i += 2;
        } else {
          out.add(toB);
          pairs = false;
        }
        continue;
      }
      // Two digits in one symbol, where that is shorter.
      if (digits.isEven && (digits >= 6 || digits >= 4 && i + digits == s.length)) {
        out.add(toC);
        pairs = true;
        continue;
      }
      final int unit = s.codeUnitAt(i);
      if (unit < 32 || unit > 126) {
        throw ArgumentError.value(data, 'data', 'GS1-128 has no "${s[i]}"');
      }
      out.add(unit - 32);
      i++;
    }
    return out;
  }

  /// Modules with quiet zones, as [Code128Encoder.encodeWithQuietZone].
  List<bool> encode(String data, {int quiet = 10}) {
    final List<int> codes = values(data);
    var checksum = codes[0];
    for (int i = 1; i < codes.length; i++) {
      checksum += codes[i] * i;
    }
    return <bool>[
      for (int i = 0; i < quiet; i++) false,
      for (final int code in <int>[...codes, checksum % 103, 106])
        for (final int unit in Code128Encoder._patterns[code].codeUnits)
          unit == 0x31,
      for (int i = 0; i < quiet; i++) false,
    ];
  }
}
