import 'dart:typed_data';

// The same as in kernel_simd.dart, one number at a time.

class Kernel {
  Tiles tiles(Float32List numbers, int rows, int columns) => PlainTiles(numbers, rows, columns);
  Tiles? eightBits(Uint8List data, int rows, int columns, Float32List bias) => null;
  bool attend(
    Float32List q,
    Float32List k,
    Float32List v,
    int n,
    int heads,
    int width,
    Float32List out,
  ) => false;
  Float32List? feed(Tiles? up, Tiles? down, Activation kind, Float32List x, int n) => null;
  double? share(Float32List x) => null;
}

enum Activation { relu, silu, gelu }

abstract interface class Tiles {
  void multiply(Float32List x, int n, Float32List y);
}

typedef Quads = Float32List;

Quads quadsOf(Float32List numbers) => numbers;

class PlainTiles implements Tiles {
  PlainTiles(this.tiles, this.rows, this.columns);

  final Float32List tiles;
  final int rows, columns;

  @override
  void multiply(Float32List x, int n, Float32List y) {
    final tiles = this.tiles, rows = this.rows, columns = this.columns;
    for (var t = 0; t < rows; t += 8) {
      for (var i = 0; i < n; i++) {
        var a0 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0, a4 = 0.0, a5 = 0.0, a6 = 0.0, a7 = 0.0;
        final from = i * columns;
        var at = t * columns;
        for (var c = 0; c < columns; c++) {
          final v = x[from + c];
          a0 += tiles[at] * v;
          a1 += tiles[at + 1] * v;
          a2 += tiles[at + 2] * v;
          a3 += tiles[at + 3] * v;
          a4 += tiles[at + 4] * v;
          a5 += tiles[at + 5] * v;
          a6 += tiles[at + 6] * v;
          a7 += tiles[at + 7] * v;
          at += 8;
        }
        final o = i * rows + t;
        y[o] = a0;
        y[o + 1] = a1;
        y[o + 2] = a2;
        y[o + 3] = a3;
        y[o + 4] = a4;
        y[o + 5] = a5;
        y[o + 6] = a6;
        y[o + 7] = a7;
      }
    }
  }
}

void dotFour(Quads row, Quads x, int start, int quads, Float64List out) {
  final n = quads * 4;
  final x0 = start * 4, x1 = x0 + n, x2 = x1 + n, x3 = x2 + n;
  var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0;
  for (var k = 0; k < n; k++) {
    final w = row[k];
    s0 += w * x[x0 + k];
    s1 += w * x[x1 + k];
    s2 += w * x[x2 + k];
    s3 += w * x[x3 + k];
  }
  out[0] = s0;
  out[1] = s1;
  out[2] = s2;
  out[3] = s3;
}

double dot(Quads a, int i, Quads b, int j, int quads) {
  final n = quads * 4, from = i * 4, other = j * 4;
  var sum = 0.0;
  for (var k = 0; k < n; k++) {
    sum += a[from + k] * b[other + k];
  }
  return sum;
}

void addScaled(Quads out, int at, Quads v, int from, double by, int quads) {
  final n = quads * 4, to = at * 4, start = from * 4;
  for (var k = 0; k < n; k++) {
    out[to + k] += v[start + k] * by;
  }
}
