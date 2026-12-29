import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'kernel_code.dart';
import 'kernel_plain.dart' as plain;

export 'kernel_plain.dart' hide Kernel, PlainTiles;

/// Multiplies in WebAssembly, which can work on four numbers at once in a
/// browser. Old browsers that cannot do that go number by number.
class Kernel {
  static final _Module? _module = () {
    try {
      return _Module(base64Decode(kernelCode).toJS);
    } on Object {
      return null;
    }
  }();

  late final _Exports? _exports = _module == null ? null : _Instance(_module!).exports;

  /// Up to here the memory is taken. The rest is for vectors. The first page
  /// belongs to the module.
  var _used = _page;

  plain.Tiles tiles(Float32List numbers, int rows, int columns) {
    final exports = _exports;
    if (exports == null) return plain.PlainTiles(numbers, rows, columns);
    final at = _used;
    _used += numbers.lengthInBytes;
    _numbers(at, numbers.length).setAll(0, numbers);
    return _WebTiles(this, at, rows, columns);
  }

  plain.Tiles? eightBits(Uint8List data, int rows, int columns, Float32List bias) {
    final exports = _exports;
    if (exports == null) return null;
    final blocks = (columns + 31) ~/ 32, width = 8 * blocks * 34, size = blocks * 288;
    final at = _used, all = (rows + 7) & ~7;
    final added = at + all ~/ 8 * size;
    _used = added + all * 4;
    for (var t = 0; t < all ~/ 8; t++) {
      final eight = Uint8List(width), from = t * width;
      eight.setAll(0, Uint8List.sublistView(data, from, min(from + width, data.length)));
      _numbers(_used, width ~/ 4).buffer.asUint8List(_used, width).setAll(0, eight);
      exports.pack(_used, blocks, at + t * size);
    }
    _numbers(added, all)
      ..fillRange(0, all, 0)
      ..setAll(0, bias);
    return _SmallTiles(this, at, added, all, columns, blocks);
  }

  bool attend(
    Float32List q,
    Float32List k,
    Float32List v,
    int n,
    int heads,
    int width,
    Float32List out,
  ) {
    final exports = _exports, size = q.length, at = _used;
    if (exports == null) return false;
    final memory = _numbers(at, 4 * size + n + 3)
      ..setAll(0, q)
      ..setAll(size, k)
      ..setAll(2 * size, v);
    int place(int part) => at + part * size * 4;
    exports.attend(place(0), place(1), place(2), n, heads, width, place(3), place(4));
    out.setAll(0, Float32List.sublistView(memory, 3 * size, 4 * size));
    return true;
  }

  Float32List? feed(
    plain.Tiles? up,
    plain.Tiles? down,
    plain.Activation kind,
    Float32List x,
    int n,
  ) {
    if (up is! _SmallTiles || down is! _SmallTiles || up._rows != down._blocks * 32) return null;
    // One after the other: the vectors, the wide ones, the result, and some room.
    final from = _used, wide = from + n * up._blocks * 128, size = n * up._rows;
    final to = wide + size * 4, result = n * down._rows;
    final room = 17 * n * (up._blocks + down._blocks);
    // All of the memory first, since growing moves it.
    _numbers(from, (to - from) ~/ 4 + result + room);
    up._put(x, n, from);
    up._run(from, n, wide);
    _exports!.activate(wide, size, kind.index);
    down._run(wide, n, to);
    return Float32List.fromList(_numbers(to, result));
  }

  double? share(Float32List x) {
    final exports = _exports, n = (x.length + 3) & ~3;
    if (exports == null) return null;
    final memory = _numbers(_used, n)
      ..fillRange(x.length, n, -1e9)
      ..setAll(0, x);
    final sum = exports.share(_used, n);
    x.setAll(0, Float32List.sublistView(memory, 0, x.length));
    return sum;
  }

  /// A view of the memory. Growing makes all earlier views useless.
  Float32List _numbers(int at, int length) {
    final memory = _exports!.memory;
    final missing = at + length * 4 - memory.buffer.toDart.lengthInBytes;
    if (missing > 0) memory.grow((missing + _page - 1) ~/ _page);
    return memory.buffer.toDart.asFloat32List(at, length);
  }

  static const _page = 65536;
}

class _WebTiles implements plain.Tiles {
  _WebTiles(this._kernel, this._at, this._rows, this._columns);

  final Kernel _kernel;
  final int _at, _rows, _columns;

  @override
  void multiply(Float32List x, int n, Float32List y) {
    final from = _kernel._used, size = n * _columns;
    final memory = _kernel._numbers(from, size + y.length)..setAll(0, x);
    _kernel._exports!.multiply(_at, _rows, _columns, from, n, from + size * 4);
    y.setAll(0, Float32List.sublistView(memory, size));
  }
}

class _SmallTiles implements plain.Tiles {
  _SmallTiles(this._kernel, this._at, this._bias, this._rows, this._columns, this._blocks);

  final Kernel _kernel;
  final int _at, _bias, _rows, _columns, _blocks;

  @override
  void multiply(Float32List x, int n, Float32List y) {
    final from = _kernel._used, to = from + n * _blocks * 128;
    _kernel._numbers(from, n * (_blocks * 32 + _rows + 17 * _blocks));
    _put(x, n, from);
    _run(from, n, to);
    y.setAll(0, _kernel._numbers(to, y.length));
  }

  /// Writes [n] vectors to the place [at], filled up to whole blocks.
  void _put(Float32List x, int n, int at) {
    final width = _blocks * 32, memory = _kernel._numbers(at, n * width);
    if (width == _columns) {
      memory.setAll(0, x);
      return;
    }
    memory.fillRange(0, memory.length, 0);
    for (var i = 0; i < n; i++) {
      memory.setAll(i * width, Float32List.sublistView(x, i * _columns, (i + 1) * _columns));
    }
  }

  /// Multiplies what is at [from]. Behind the result there has to be some room.
  void _run(int from, int n, int to) =>
      _kernel._exports!.multiply8(_at, _bias, _rows, _blocks, from, n, to, to + n * _rows * 4);
}

@JS('WebAssembly.Module')
extension type _Module._(JSObject _) implements JSObject {
  external _Module(JSUint8Array code);
}

@JS('WebAssembly.Instance')
extension type _Instance._(JSObject _) implements JSObject {
  external _Instance(_Module module);
  external _Exports get exports;
}

extension type _Exports._(JSObject _) implements JSObject {
  external _Memory get memory;
  external void pack(int rows, int blocks, int to);
  external void multiply(int tiles, int rows, int columns, int x, int n, int y);
  external void multiply8(int tiles, int bias, int rows, int blocks, int x, int n, int y, int room);
  external void activate(int x, int count, int kind);
  external double share(int x, int count);
  external void attend(int q, int k, int v, int n, int heads, int width, int out, int room);
}

extension type _Memory._(JSObject _) implements JSObject {
  external JSArrayBuffer get buffer;
  external int grow(int pages);
}
