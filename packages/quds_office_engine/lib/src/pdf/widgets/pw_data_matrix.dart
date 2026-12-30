/// Data Matrix (ECC 200) encoder.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'pw_barcode.dart';

/// Encodes a text into a square Data Matrix (true = dark), in the smallest
/// size that it fits in.
class DataMatrixEncoder {
  /// DataMatrixEncoder API.
  const DataMatrixEncoder({this.gs1 = false});

  /// Whether the data are GS1 fields, as in `(01)08412345678905(10)LOT7`.
  final bool gs1;

  /// Modules on a side, regions on a side, data and error codewords, and
  /// blocks that they are divided in.
  static const List<(int, int, int, int, int)> _sizes =
      <(int, int, int, int, int)>[
        (10, 1, 3, 5, 1), (12, 1, 5, 7, 1), (14, 1, 8, 10, 1), //
        (16, 1, 12, 12, 1), (18, 1, 18, 14, 1), (20, 1, 22, 18, 1),
        (22, 1, 30, 20, 1), (24, 1, 36, 24, 1), (26, 1, 44, 28, 1),
        (32, 2, 62, 36, 1), (36, 2, 86, 42, 1), (40, 2, 114, 48, 1),
        (44, 2, 144, 56, 1), (48, 2, 174, 68, 1), (52, 2, 204, 84, 2),
        (64, 4, 280, 112, 2), (72, 4, 368, 144, 4), (80, 4, 456, 192, 4),
        (88, 4, 576, 224, 4), (96, 4, 696, 272, 4), (104, 4, 816, 336, 6),
        (120, 6, 1050, 408, 6), (132, 6, 1304, 496, 8),
      ];

  static const int _fnc1 = 232;
  static const int _pad = 129;
  static const int _upperShift = 235;
  static const int _eci = 241;

  /// The matrix of [data]. Throws an [ArgumentError] when it does not fit or
  /// is not a list of GS1 fields.
  List<List<bool>> encode(String data) {
    final List<int> words = codewords(data);
    final int at = _sizes.indexWhere(
      ((int, int, int, int, int) s) => s.$3 >= words.length,
    );
    if (at < 0) {
      throw ArgumentError.value(data, 'data', 'Too long for a Data Matrix');
    }
    final (int size, int regions, int capacity, int ecc, int blocks) =
        _sizes[at];
    if (words.length < capacity) {
      words.add(_pad);
    }
    while (words.length < capacity) {
      final int p = _pad + (149 * (words.length + 1)) % 253 + 1;
      words.add(p > 254 ? p - 254 : p);
    }
    return _draw(size, regions, withErrorCorrection(words, ecc, blocks));
  }

  /// Data codewords of [data], without the padding.
  List<int> codewords(String data) {
    final String text = gs1 ? Gs1128Encoder.content(data) : data;
    final List<int> out = <int>[if (gs1) _fnc1];
    List<int> bytes = text.codeUnits;
    if (bytes.any((int c) => c > 255)) {
      // UTF-8, number 26 of the extended channel interpretations.
      out
        ..add(_eci)
        ..add(27);
      bytes = utf8.encode(text);
    }
    bool digit(int i) => i < bytes.length && bytes[i] >= 48 && bytes[i] <= 57;
    for (int i = 0; i < bytes.length; i++) {
      final int c = bytes[i];
      if (digit(i) && digit(i + 1)) {
        out.add(130 + (c - 48) * 10 + bytes[i + 1] - 48);
        i++;
      } else if (gs1 && c == 0x1D) {
        out.add(_fnc1);
      } else if (c > 127) {
        out
          ..add(_upperShift)
          ..add(c - 127);
      } else {
        out.add(c + 1);
      }
    }
    return out;
  }

  /// [data] followed by [ecc] error codewords, over [blocks] blocks.
  static List<int> withErrorCorrection(List<int> data, int ecc, int blocks) {
    final int each = ecc ~/ blocks;
    final Uint8List exp = Uint8List(510);
    final Uint8List log = Uint8List(256);
    var x = 1;
    for (int i = 0; i < 255; i++) {
      exp[i] = x;
      exp[i + 255] = x;
      log[x] = i;
      x <<= 1;
      if (x > 255) {
        x ^= 0x12D;
      }
    }
    int times(int a, int b) => a == 0 || b == 0 ? 0 : exp[log[a] + log[b]];
    // Coefficients of the generator, the highest power first.
    List<int> generator = <int>[1];
    for (int i = 1; i <= each; i++) {
      final List<int> next = <int>[...generator, 0];
      for (int j = 0; j < generator.length; j++) {
        next[j + 1] ^= times(generator[j], exp[i]);
      }
      generator = next;
    }
    final List<int> out = <int>[...data, ...List<int>.filled(ecc, 0)];
    for (int b = 0; b < blocks; b++) {
      final List<int> rest = List<int>.filled(each, 0, growable: true);
      for (int i = b; i < data.length; i += blocks) {
        final int factor = data[i] ^ rest.first;
        rest
          ..removeAt(0)
          ..add(0);
        for (int j = 0; j < each; j++) {
          rest[j] ^= times(generator[j + 1], factor);
        }
      }
      for (int j = 0; j < each; j++) {
        out[data.length + b + j * blocks] = rest[j];
      }
    }
    return out;
  }

  static List<List<bool>> _draw(int size, int regions, List<int> words) {
    final int region = size ~/ regions;
    final int inner = region - 2;
    final List<List<bool>> bits = _place(inner * regions, words);
    return <List<bool>>[
      for (int r = 0; r < size; r++)
        <bool>[
          for (int c = 0; c < size; c++)
            switch ((r % region, c % region)) {
              (_, 0) => true,
              (final int y, _) when y == region - 1 => true,
              (0, final int x) => x.isEven,
              (final int y, final int x) when x == region - 1 => y.isOdd,
              (final int y, final int x) =>
                bits[r ~/ region * inner + y - 1][c ~/ region * inner + x - 1],
            },
        ],
    ];
  }

  /// The bits of [words] in a square of [n] modules, in the order of the
  /// standard: diagonals up and down, with four special corners.
  static List<List<bool>> _place(int n, List<int> words) {
    final List<List<bool?>> grid = List<List<bool?>>.generate(
      n,
      (_) => List<bool?>.filled(n, null),
    );
    var at = 0;
    void module(int row, int col, int bit) {
      var r = row;
      var c = col;
      if (r < 0) {
        r += n;
        c += 4 - (n + 4) % 8;
      }
      if (c < 0) {
        c += n;
        r += 4 - (n + 4) % 8;
      }
      grid[r][c] = words[at] >> (7 - bit) & 1 == 1;
    }

    void shape(List<(int, int)> cells) {
      for (int i = 0; i < 8; i++) {
        module(cells[i].$1, cells[i].$2, i);
      }
      at++;
    }

    void utah(int r, int c) => shape(<(int, int)>[
      (r - 2, c - 2), (r - 2, c - 1), (r - 1, c - 2), (r - 1, c - 1), //
      (r - 1, c), (r, c - 2), (r, c - 1), (r, c),
    ]);

    var r = 4;
    var c = 0;
    do {
      if (r == n && c == 0) {
        shape(<(int, int)>[
          (n - 1, 0), (n - 1, 1), (n - 1, 2), (0, n - 2), //
          (0, n - 1), (1, n - 1), (2, n - 1), (3, n - 1),
        ]);
      }
      if (r == n - 2 && c == 0 && n % 4 != 0) {
        shape(<(int, int)>[
          (n - 3, 0), (n - 2, 0), (n - 1, 0), (0, n - 4), //
          (0, n - 3), (0, n - 2), (0, n - 1), (1, n - 1),
        ]);
      }
      if (r == n - 2 && c == 0 && n % 8 == 4) {
        shape(<(int, int)>[
          (n - 3, 0), (n - 2, 0), (n - 1, 0), (0, n - 2), //
          (0, n - 1), (1, n - 1), (2, n - 1), (3, n - 1),
        ]);
      }
      if (r == n + 4 && c == 2 && n % 8 == 0) {
        shape(<(int, int)>[
          (n - 1, 0), (n - 1, n - 1), (0, n - 3), (0, n - 2), //
          (0, n - 1), (1, n - 3), (1, n - 2), (1, n - 1),
        ]);
      }
      do {
        if (r < n && c >= 0 && grid[r][c] == null) {
          utah(r, c);
        }
        r -= 2;
        c += 2;
      } while (r >= 0 && c < n);
      r += 1;
      c += 3;
      do {
        if (r >= 0 && c < n && grid[r][c] == null) {
          utah(r, c);
        }
        r += 2;
        c -= 2;
      } while (r < n && c >= 0);
      r += 3;
      c += 1;
    } while (r < n || c < n);
    if (grid[n - 1][n - 1] == null) {
      grid[n - 1][n - 1] = true;
      grid[n - 2][n - 2] = true;
    }
    return <List<bool>>[
      for (final List<bool?> row in grid)
        <bool>[for (final bool? b in row) b ?? false],
    ];
  }
}
