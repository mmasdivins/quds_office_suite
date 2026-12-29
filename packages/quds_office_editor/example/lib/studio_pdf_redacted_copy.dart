import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quds_office_engine/quds_office_engine.dart'
    show
        PdfCanvas,
        PdfDocument,
        PdfEmbeddedImage,
        PdfImageCodec,
        PdfPage,
        PdfPageInfo,
        PdfRect,
        PdfRedactRect;

import 'studio_private_folder_web.dart'
    if (dart.library.io) 'studio_private_folder_io.dart';

const _channel = MethodChannel('com.crispoffice/pdf_archive');
const _maxPages = 1024;
const _maxRegionsPerPage = 4096;
const _maxSourceBytes = 256 * 1024 * 1024;
const _maxPngBytes = 64 * 1024 * 1024;
const _maxOutputBytes = 128 * 1024 * 1024;
const _maxRasterEdge = 4096;
const _regionEdgeTolerance = 0.000001;

enum StudioPdfRedactionFailure {
  invalidPlan,
  noRegions,
  invalidRender,
  limitExceeded,
}

class StudioPdfRedactionException implements Exception {
  const StudioPdfRedactionException(this.reason);

  final StudioPdfRedactionFailure reason;

  @override
  String toString() => 'StudioPdfRedactionException(${reason.name})';
}

/// Builds an independent PDF from opaque page pixels with native mask burn-in.
/// The source is opened only through a private, short-lived staging path. A
/// canceled job returns null before handing off any bytes to the save caller.
Future<Uint8List?> studioBuildRedactedPdfCopy({
  required Future<Uint8List> Function() readBytes,
  required int pageCount,
  required List<PdfRedactRect> regions,
  required bool Function() shouldContinue,
  required void Function(int completed) onPage,
  List<PdfPageInfo>? expectedPages,
  double dpi = 150,
}) async {
  if (!shouldContinue()) return null;

  final expected = expectedPages?.toList(growable: false);
  final plan = _planRegions(pageCount, regions, expected, dpi);
  final source = await readBytes();
  if (!shouldContinue()) return null;
  return _withSource<Uint8List?>(source, (path) async {
    final pages = <PdfPage>[];
    var imageBytes = 0;
    var hasMasks = false;
    for (var index = 0; index < pageCount; index++) {
      if (!shouldContinue()) return null;
      final rendered = await _renderPage(
        path: path,
        index: index,
        dpi: dpi,
        pageCount: pageCount,
        expected: expected?[index],
        regions: plan[index] ?? const [],
      );
      if (!shouldContinue()) return null;
      hasMasks = hasMasks || rendered.maskCount > 0;
      final page = await compute(
        _encodePage,
        rendered,
        debugLabel: 'Encode redacted PDF page',
      );
      if (!shouldContinue()) return null;
      imageBytes += page.images.single.bytes.length;
      if (imageBytes > _maxOutputBytes) {
        throw const StudioPdfRedactionException(
          StudioPdfRedactionFailure.limitExceeded,
        );
      }
      pages.add(page);
      onPage(index + 1);
    }
    if (!shouldContinue()) return null;
    if (!hasMasks) {
      throw const StudioPdfRedactionException(
        StudioPdfRedactionFailure.noRegions,
      );
    }
    final result = await compute(
      _writeCopy,
      pages,
      debugLabel: 'Assemble redacted PDF copy',
    );
    return shouldContinue() ? result : null;
  });
}

/// Returns a preview rendered with the same crop, rotation, layer and
/// annotation policy used for the final copy.
Future<Uint8List> studioPreviewRedactionPage({
  required Uint8List source,
  required List<PdfPageInfo> expectedPages,
  required int pageIndex,
  List<PdfRedactRect> regions = const [],
  double dpi = 96,
}) async {
  final expected = expectedPages.toList(growable: false);
  final pageCount = expected.length;
  if (pageIndex < 0 || pageIndex >= pageCount) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.invalidPlan,
    );
  }
  final plan = _planRegions(pageCount, regions, expected, dpi);
  return _withSource(source, (path) async {
    final rendered = await _renderPage(
      path: path,
      index: pageIndex,
      dpi: dpi,
      pageCount: pageCount,
      expected: expected[pageIndex],
      regions: plan[pageIndex] ?? const [],
    );
    return rendered.png;
  });
}

Map<int, List<PdfRect>> _planRegions(
  int pageCount,
  List<PdfRedactRect> regions,
  List<PdfPageInfo>? expected,
  double dpi,
) {
  if (pageCount <= 0 ||
      !dpi.isFinite ||
      dpi < 72 ||
      dpi > 600 ||
      (expected != null && expected.length != pageCount)) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.invalidPlan,
    );
  }
  if (pageCount > _maxPages) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.limitExceeded,
    );
  }
  final plan = <int, List<PdfRect>>{};
  for (final mark in regions) {
    final index = mark.pageIndex;
    final rect = mark.rect;
    final right = rect.x + rect.width;
    final bottom = rect.y + rect.height;
    if (index < 0 ||
        index >= pageCount ||
        !right.isFinite ||
        !bottom.isFinite ||
        rect.x < 0 ||
        rect.y < 0 ||
        right <= rect.x ||
        bottom <= rect.y ||
        (expected != null &&
            (right > expected[index].cropBox.width + _regionEdgeTolerance ||
                bottom >
                    expected[index].cropBox.height + _regionEdgeTolerance))) {
      throw const StudioPdfRedactionException(
        StudioPdfRedactionFailure.invalidPlan,
      );
    }
    final onPage = plan.putIfAbsent(index, () => []);
    if (onPage.length == _maxRegionsPerPage) {
      throw const StudioPdfRedactionException(
        StudioPdfRedactionFailure.limitExceeded,
      );
    }
    onPage.add(rect);
  }
  return plan;
}

Future<T> _withSource<T>(
  Uint8List source,
  Future<T> Function(String path) action,
) async {
  if (source.isEmpty) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.invalidPlan,
    );
  }
  if (source.length > _maxSourceBytes) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.limitExceeded,
    );
  }
  // The staged document can contain the very data being removed.
  final staging = await createPrivateTemporaryFolder('office-pdf-redact-');
  try {
    final file = File.fromUri(staging.uri.resolve('source.pdf'));
    await file.writeAsBytes(source, flush: true);
    return await action(file.path);
  } finally {
    await staging.delete(recursive: true);
  }
}

typedef _RenderedPage = ({
  Uint8List png,
  double width,
  double height,
  int pixelWidth,
  int pixelHeight,
  int maskCount,
});

Future<_RenderedPage> _renderPage({
  required String path,
  required int index,
  required double dpi,
  required int pageCount,
  required PdfPageInfo? expected,
  required List<PdfRect> regions,
}) async {
  final result = await _channel.invokeMapMethod<String, Object?>(
    'renderRedactedPage',
    {
      'path': path,
      'pageIndex': index,
      'dpi': dpi,
      'regions': [
        for (final rect in regions)
          {
            'x': rect.x,
            'y': rect.y,
            'width': rect.width,
            'height': rect.height,
          },
      ],
    },
  );

  if (result
      case {
        'png': final Uint8List png,
        'width': final num width,
        'height': final num height,
        'pageCount': final int count,
        'maskCount': final int maskCount,
        'geometry':
            final Map geometry &&
            {
              'cropX': final num cropX,
              'cropY': final num cropY,
              'cropWidth': final num cropWidth,
              'cropHeight': final num cropHeight,
              'rotation': final int rotation,
            },
      }
      when result.length == 6 &&
          geometry.length == 5 &&
          count == pageCount &&
          maskCount >= regions.length &&
          maskCount <= 2 * _maxRegionsPerPage &&
          png.length <= _maxPngBytes &&
          _validGeometry(
            expected: expected,
            index: index,
            width: width,
            height: height,
            cropX: cropX,
            cropY: cropY,
            cropWidth: cropWidth,
            cropHeight: cropHeight,
            rotation: rotation,
          )) {
    final scale = math.min(dpi / 72, _maxRasterEdge / math.max(width, height));
    final pixelWidth = math.max(1, (width * scale).round());
    final pixelHeight = math.max(1, (height * scale).round());
    if (_matchesPng(png, pixelWidth, pixelHeight)) {
      return (
        png: png,
        width: width.toDouble(),
        height: height.toDouble(),
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        maskCount: maskCount,
      );
    }
  }
  throw const StudioPdfRedactionException(
    StudioPdfRedactionFailure.invalidRender,
  );
}

bool _validGeometry({
  required PdfPageInfo? expected,
  required int index,
  required num width,
  required num height,
  required num cropX,
  required num cropY,
  required num cropWidth,
  required num cropHeight,
  required int rotation,
}) {
  if (!width.isFinite ||
      !height.isFinite ||
      !cropX.isFinite ||
      !cropY.isFinite ||
      !cropWidth.isFinite ||
      !cropHeight.isFinite ||
      width <= 0 ||
      height <= 0 ||
      width > 14400 ||
      height > 14400 ||
      cropWidth <= 0 ||
      cropHeight <= 0 ||
      !const {0, 90, 180, 270}.contains(rotation)) {
    return false;
  }
  bool near(num a, num b) => (a - b).abs() <= 0.0001;
  if (expected != null) {
    final crop = expected.cropBox;
    if (expected.index != index ||
        expected.rotate != rotation ||
        !near(crop.llx, cropX) ||
        !near(crop.lly, cropY) ||
        !near(crop.width, cropWidth) ||
        !near(crop.height, cropHeight)) {
      return false;
    }
  }
  // Native output reports the physical size after /UserUnit and rotation.
  // Both axes must agree on one scale relative to the raw crop rectangle.
  final sideways = rotation == 90 || rotation == 270;
  final rawWidth = sideways ? cropHeight : cropWidth;
  final rawHeight = sideways ? cropWidth : cropHeight;
  final unit = width / rawWidth;
  return unit.isFinite && unit > 0 && near(height, rawHeight * unit);
}

bool _matchesPng(Uint8List png, int width, int height) {
  if (png.length < 45 || width > _maxRasterEdge || height > _maxRasterEdge) {
    return false;
  }
  final data = ByteData.sublistView(png);
  const ihdr = 0x49484452;
  const idat = 0x49444154;
  const iend = 0x49454e44;
  if (data.getUint32(0) != 0x89504e47 ||
      data.getUint32(4) != 0x0d0a1a0a ||
      data.getUint32(8) != 13 ||
      data.getUint32(12) != ihdr ||
      data.getUint32(16) != width ||
      data.getUint32(20) != height) {
    return false;
  }
  var hasPixels = false;
  // Verify chunk boundaries and that a second IHDR cannot override the
  // dimensions already checked against the renderer's bounded geometry.
  for (var offset = 33; offset + 12 <= png.length;) {
    final size = data.getUint32(offset);
    final type = data.getUint32(offset + 4);
    final next = offset + size + 12;
    if (next > png.length || type == ihdr) return false;
    if (type == iend) {
      return hasPixels &&
          size == 0 &&
          next == png.length &&
          data.getUint32(next - 4) == 0xae426082;
    }
    if (type == idat && size > 0) hasPixels = true;
    offset = next;
  }
  return false;
}

PdfPage _encodePage(_RenderedPage rendered) {
  final pixels = PdfImageCodec.decodePng(rendered.png);
  if (pixels == null ||
      pixels.width != rendered.pixelWidth ||
      pixels.height != rendered.pixelHeight ||
      pixels.rgb.length != rendered.pixelWidth * rendered.pixelHeight * 3 ||
      (pixels.alpha?.any((value) => value != 255) ?? false)) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.invalidRender,
    );
  }
  const imageName = 'Im0';
  final canvas = PdfCanvas(rendered.width, rendered.height)
    ..drawImage(imageName, 0, 0, rendered.width, rendered.height);
  return PdfPage(
    width: rendered.width,
    height: rendered.height,
    content: canvas.toStream(),
    images: [
      PdfEmbeddedImage.flateRgb(
        name: imageName,
        width: pixels.width,
        height: pixels.height,
        rgb: pixels.rgb,
      ),
    ],
  );
}

Uint8List _writeCopy(List<PdfPage> pages) {
  final document = PdfDocument(title: 'Redacted document');
  for (final page in pages) {
    document.addPage(page);
  }
  final bytes = document.save();
  if (bytes.length > _maxOutputBytes) {
    throw const StudioPdfRedactionException(
      StudioPdfRedactionFailure.limitExceeded,
    );
  }
  return bytes;
}
