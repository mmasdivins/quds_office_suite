import 'dart:typed_data';

enum Activation { relu, silu, gelu }

/// Numbers in groups of four. Places in them count groups.
typedef Quads = Float32x4List;

Quads quadsOf(Float32List numbers) => Float32x4List.sublistView(numbers);

/// Holds matrices laid out for fast multiplication.
class Kernel {
  /// Takes over [numbers]: tiles of eight rows, one after the other, each
  /// column by column.
  Tiles tiles(Float32List numbers, int rows, int columns) =>
      Tiles._(quadsOf(numbers), rows, columns);

  /// The same for a matrix of eight bits as it is in the file, if there is a
  /// faster way for that here. The last of its blocks may go beyond [columns].
  /// The results come in tiles of eight rows as well, and [bias] is added.
  Tiles? eightBits(Uint8List data, int rows, int columns, Float32List bias) => null;

  /// Lets [n] vectors look at each other with [heads] heads, each [width] numbers
  /// wide. False if this has to be done without the kernel.
  bool attend(
    Float32List q,
    Float32List k,
    Float32List v,
    int n,
    int heads,
    int width,
    Float32List out,
  ) => false;

  /// Applies [up], then the activation, then [down] to [n] vectors. Null if this
  /// has to be done without the kernel.
  Float32List? feed(Tiles? up, Tiles? down, Activation kind, Float32List x, int n) => null;

  /// Subtracts the highest number of [x] from all, and gives the sum of e to
  /// their powers. Null if this has to be done without the kernel.
  double? share(Float32List x) => null;
}

/// A matrix in a [Kernel].
class Tiles {
  Tiles._(this._tiles, this._rows, this._columns);

  final Quads _tiles;
  final int _rows, _columns;

  /// Multiplies [n] vectors, three at a time: that fills the registers of the
  /// processor. The idea is that of the kernel in onnx_runtime_dart.
  void multiply(Float32List x, int n, Float32List y) {
    final tiles = _tiles, rows = _rows, columns = _columns;
    final quads = columns ~/ 4, rowQuads = rows ~/ 4;
    final x4 = Float32x4List.sublistView(x), out = Float32x4List.sublistView(y);
    for (var t = 0; t < rowQuads; t += 2) {
      final base = t * columns;
      var i = 0;
      for (; i + 3 <= n; i += 3) {
        var a0 = Float32x4.zero(), a1 = Float32x4.zero();
        var b0 = Float32x4.zero(), b1 = Float32x4.zero();
        var c0 = Float32x4.zero(), c1 = Float32x4.zero();
        final xa = i * quads, xb = xa + quads, xc = xb + quads;
        var at = base;
        for (var k = 0; k < quads; k++) {
          final va = x4[xa + k], vb = x4[xb + k], vc = x4[xc + k];
          var w0 = tiles[at], w1 = tiles[at + 1], s = va.shuffle(Float32x4.xxxx);
          a0 += w0 * s;
          a1 += w1 * s;
          s = vb.shuffle(Float32x4.xxxx);
          b0 += w0 * s;
          b1 += w1 * s;
          s = vc.shuffle(Float32x4.xxxx);
          c0 += w0 * s;
          c1 += w1 * s;
          w0 = tiles[at + 2];
          w1 = tiles[at + 3];
          s = va.shuffle(Float32x4.yyyy);
          a0 += w0 * s;
          a1 += w1 * s;
          s = vb.shuffle(Float32x4.yyyy);
          b0 += w0 * s;
          b1 += w1 * s;
          s = vc.shuffle(Float32x4.yyyy);
          c0 += w0 * s;
          c1 += w1 * s;
          w0 = tiles[at + 4];
          w1 = tiles[at + 5];
          s = va.shuffle(Float32x4.zzzz);
          a0 += w0 * s;
          a1 += w1 * s;
          s = vb.shuffle(Float32x4.zzzz);
          b0 += w0 * s;
          b1 += w1 * s;
          s = vc.shuffle(Float32x4.zzzz);
          c0 += w0 * s;
          c1 += w1 * s;
          w0 = tiles[at + 6];
          w1 = tiles[at + 7];
          s = va.shuffle(Float32x4.wwww);
          a0 += w0 * s;
          a1 += w1 * s;
          s = vb.shuffle(Float32x4.wwww);
          b0 += w0 * s;
          b1 += w1 * s;
          s = vc.shuffle(Float32x4.wwww);
          c0 += w0 * s;
          c1 += w1 * s;
          at += 8;
        }
        final o = i * rowQuads + t;
        out[o] = a0;
        out[o + 1] = a1;
        out[o + rowQuads] = b0;
        out[o + rowQuads + 1] = b1;
        out[o + 2 * rowQuads] = c0;
        out[o + 2 * rowQuads + 1] = c1;
      }
      for (; i < n; i++) {
        var a0 = Float32x4.zero(), a1 = Float32x4.zero();
        final xa = i * quads;
        var at = base;
        for (var k = 0; k < quads; k++) {
          final v = x4[xa + k];
          final x = v.shuffle(Float32x4.xxxx), y = v.shuffle(Float32x4.yyyy);
          final z = v.shuffle(Float32x4.zzzz), w = v.shuffle(Float32x4.wwww);
          a0 += tiles[at] * x + tiles[at + 2] * y + tiles[at + 4] * z + tiles[at + 6] * w;
          a1 += tiles[at + 1] * x + tiles[at + 3] * y + tiles[at + 5] * z + tiles[at + 7] * w;
          at += 8;
        }
        out[i * rowQuads + t] = a0;
        out[i * rowQuads + t + 1] = a1;
      }
    }
  }
}

/// The products of the [quads] groups of [row] with each of four
/// vectors that follow one another in [x] from [start] on.
@pragma('vm:prefer-inline')
void dotFour(Quads row, Quads x, int start, int quads, Float64List out) {
  var s0 = Float32x4.zero(), s1 = Float32x4.zero(), s2 = Float32x4.zero();
  var s3 = Float32x4.zero();
  final x1 = start + quads, x2 = x1 + quads, x3 = x2 + quads;
  for (var k = 0; k < quads; k++) {
    final w = row[k];
    s0 += w * x[start + k];
    s1 += w * x[x1 + k];
    s2 += w * x[x2 + k];
    s3 += w * x[x3 + k];
  }
  out[0] = s0.x + s0.y + s0.z + s0.w;
  out[1] = s1.x + s1.y + s1.z + s1.w;
  out[2] = s2.x + s2.y + s2.z + s2.w;
  out[3] = s3.x + s3.y + s3.z + s3.w;
}

/// The product of [quads] groups of [a] and [b], from `a[i]` and
/// `b[j]` on.
@pragma('vm:prefer-inline')
double dot(Quads a, int i, Quads b, int j, int quads) {
  var s0 = Float32x4.zero(), s1 = Float32x4.zero();
  final end = quads & ~1;
  for (var k = 0; k < end; k += 2) {
    s0 += a[i + k] * b[j + k];
    s1 += a[i + k + 1] * b[j + k + 1];
  }
  if (end < quads) s0 += a[i + end] * b[j + end];
  final s = s0 + s1;
  return s.x + s.y + s.z + s.w;
}

/// Adds [by] times [quads] groups of [v], from [from] on, to [out] at [at].
@pragma('vm:prefer-inline')
void addScaled(Quads out, int at, Quads v, int from, double by, int quads) {
  final by4 = Float32x4.splat(by);
  for (var k = 0; k < quads; k++) {
    out[at + k] += v[from + k] * by4;
  }
}
