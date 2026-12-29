/// The arithmetic that takes nearly all of the time. Processors work on four
/// numbers at once, but Dart gives browsers no way to: compiled to JavaScript,
/// `Float32x4` is an object, and slower than single numbers by far. There, a
/// small WebAssembly module does the work.
library;

export 'kernel_plain.dart'
    if (dart.library.io) 'kernel_simd.dart'
    if (dart.library.js_interop) 'kernel_web.dart';
