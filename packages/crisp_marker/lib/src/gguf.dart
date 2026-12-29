import 'dart:convert';
import 'dart:typed_data';

/// A model file in the GGUF format, version 3: settings and matrices.
class GgufFile {
  GgufFile(this._bytes) : _data = ByteData.sublistView(_bytes) {
    if (_bytes.length < 24 || ascii.decode(_bytes.sublist(0, 4), allowInvalid: true) != 'GGUF') {
      throw const FormatException('This is not a GGUF model file');
    }
    if (_u32() case final v && != 3) throw FormatException('GGUF version $v is not supported');
    final tensors = _u64(), count = _u64();
    for (var i = 0; i < count; i++) {
      final key = _string();
      values[key] = _value(_u32());
    }
    final places = <(String, List<int>, int, int)>[];
    for (var i = 0; i < tensors; i++) {
      final name = _string();
      final shape = [for (var d = _u32(); d > 0; d--) _u64()];
      places.add((name, shape, _u32(), _u64()));
    }
    final rawUnit = values['general.alignment'];
    final unit = rawUnit is int && rawUnit > 0 ? rawUnit : 32;
    final start = (_at + unit - 1) ~/ unit * unit;
    for (final (name, shape, type, offset) in places) {
      if (shape.isEmpty || shape.any((d) => d <= 0)) {
        throw const FormatException('The model file is incomplete');
      }
      final columns = shape.first, rows = shape.skip(1).fold(1, (a, b) => a * b);
      final matrix = Matrix._(_bytes, start + offset, rows, columns, type);
      if (offset < 0 ||
          start + offset > _bytes.length ||
          matrix._rowBytes * rows > _bytes.length - start - offset) {
        throw const FormatException('The model file is incomplete');
      }
      matrices[name] = matrix;
    }
  }

  final Uint8List _bytes;
  final ByteData _data;
  int _at = 4;

  final values = <String, Object>{};
  final matrices = <String, Matrix>{};

  void _need(int n) {
    if (n < 0 || n > _bytes.length - _at) {
      throw const FormatException('The model file is incomplete');
    }
  }

  int _u32() {
    _need(4);
    return _data.getUint32((_at += 4) - 4, Endian.little);
  }

  // Browsers have no 64-bit integers.
  int _u64() {
    final low = _u32();
    return _u32() * 0x100000000 + low;
  }

  String _string() {
    final length = _u64();
    _need(length);
    _at += length;
    return utf8.decode(Uint8List.sublistView(_bytes, _at - length, _at));
  }

  Object _value(int type) {
    switch (type) {
      case 0:
        _need(1);
        return _data.getUint8(_at++);
      case 1:
        _need(1);
        return _data.getInt8(_at++);
      case 2:
        _need(2);
        return _data.getUint16((_at += 2) - 2, Endian.little);
      case 3:
        _need(2);
        return _data.getInt16((_at += 2) - 2, Endian.little);
      case 4:
        return _u32();
      case 5:
        _need(4);
        return _data.getInt32((_at += 4) - 4, Endian.little);
      case 6:
        _need(4);
        return _data.getFloat32((_at += 4) - 4, Endian.little);
      case 7:
        _need(1);
        return _data.getUint8(_at++) != 0;
      case 8:
        return _string();
      case 9:
        return _array();
      case 10 || 11:
        return _u64();
      case 12:
        _need(8);
        return _data.getFloat64((_at += 8) - 8, Endian.little);
      default:
        throw FormatException('Unknown GGUF value type $type');
    }
  }

  Object _array() {
    final type = _u32(), length = _u64();
    if (type == 0) {
      _need(length);
      _at += length;
      return Uint8List.sublistView(_bytes, _at - length, _at);
    }
    if (length > _bytes.length - _at) {
      throw const FormatException('The model file is incomplete');
    }
    return [for (var i = 0; i < length; i++) _value(type)];
  }
}

/// A matrix in the file, read row by row as it is needed.
class Matrix {
  Matrix._(this._bytes, this._start, this.rows, this.columns, this._type)
    : _data = ByteData.sublistView(_bytes) {
    _rowBytes = switch (_type) {
      0 => columns * 4,
      1 => columns * 2,
      8 when columns % 32 == 0 => columns ~/ 32 * 34,
      _ => throw FormatException('Unsupported number format $_type in the model'),
    };
  }

  /// The rows [from] to [to] of [whole], and of each the first [columns]: numbers of eight
  /// bits come in blocks of 32, and what fills up the last block is no part of
  /// the matrix.
  Matrix.part(Matrix whole, {int? columns, int from = 0, int? to})
    : _bytes = whole._bytes,
      _data = whole._data,
      _start = whole._start + from * whole._rowBytes,
      _type = whole._type,
      _rowBytes = whole._rowBytes,
      rows = (to ?? whole.rows) - from,
      columns = columns ?? whole.columns;

  final Uint8List _bytes;
  final ByteData _data;
  final int _start, rows, columns, _type;
  late final int _rowBytes;
  late final _signed = Int8List.sublistView(_bytes);

  /// The rows as they are in the file, if their numbers have eight bits.
  Uint8List? get eightBits =>
      _type == 8 ? Uint8List.sublistView(_bytes, _start, _start + rows * _rowBytes) : null;

  /// How many numbers are in a row, with those that fill up the last block.
  int get filledColumns => _type == 8 ? _rowBytes ~/ 34 * 32 : columns;

  /// Unpacks row [r] to [out].
  void read(int r, Float32List out) {
    var at = _start + r * _rowBytes;
    switch (_type) {
      case 0:
        for (var i = 0; i < columns; i++) {
          out[i] = _data.getFloat32(at + i * 4, Endian.little);
        }
      case 1:
        for (var i = 0; i < columns; i++) {
          out[i] = _halves[_data.getUint16(at + i * 2, Endian.little)];
        }
      default:
        final bytes = _signed;
        for (var i = 0; i < columns; i += 32) {
          final scale = _halves[_data.getUint16(at, Endian.little)];
          at += 2;
          for (var k = 0; k < 32 && i + k < columns; k += 4) {
            out[i + k] = bytes[at + k] * scale;
            out[i + k + 1] = bytes[at + k + 1] * scale;
            out[i + k + 2] = bytes[at + k + 2] * scale;
            out[i + k + 3] = bytes[at + k + 3] * scale;
          }
          at += 32;
        }
    }
  }

  Float32List toList() {
    final out = Float32List(rows * columns);
    for (var r = 0; r < rows; r++) {
      read(r, Float32List.sublistView(out, r * columns, (r + 1) * columns));
    }
    return out;
  }
}

/// All numbers of 16 bits.
final Float32List _halves = () {
  final out = Float32List(65536);
  for (var h = 0; h < 65536; h++) {
    final sign = h & 0x8000 == 0 ? 1.0 : -1.0, exponent = (h >> 10) & 31, rest = h & 1023;
    out[h] =
        sign *
        switch (exponent) {
          0 => rest * 5.960464477539063e-8,
          31 => rest == 0 ? double.infinity : double.nan,
          _ => (1024 + rest) * _power(exponent - 25),
        };
  }
  return out;
}();

double _power(int e) {
  var out = 1.0;
  for (var i = 0; i < e.abs(); i++) {
    out *= 2;
  }
  return e < 0 ? 1 / out : out;
}

/// The nearest number of 16 bits.
int toHalf(double value) {
  final sign = value.isNegative ? 0x8000 : 0, v = value.abs();
  if (v == 0) return sign;
  if (v >= 65504) return sign | 0x7BFF;
  var exponent = 0, m = v;
  while (m >= 2) {
    m /= 2;
    exponent++;
  }
  while (m < 1 && exponent > -14) {
    m *= 2;
    exponent--;
  }
  final rest = m < 1 ? (m * 1024).round() : ((m - 1) * 1024).round();
  // Rounding up may carry into the exponent, which is right as it stands.
  return sign | ((m < 1 ? 0 : (exponent + 15) << 10) + rest);
}
