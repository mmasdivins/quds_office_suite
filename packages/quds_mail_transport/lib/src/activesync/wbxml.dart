import 'dart:convert';
import 'dart:typed_data';

/// ActiveSync WBXML numeric tags use the page as the high byte.
final class EasElement {
  const EasElement(
    this.tag, [
    this.children = const [],
    this.content,
    this.opaque = false,
  ]);

  EasElement.value(this.tag, String value)
    : children = const [],
      content = Uint8List.fromList(utf8.encode(value)),
      opaque = false;

  const EasElement.opaque(this.tag, Uint8List bytes)
    : children = const [],
      content = bytes,
      opaque = true;

  final int tag;
  final List<EasElement> children;
  final Uint8List? content;
  final bool opaque;

  EasElement? child(int tag) =>
      children.where((node) => node.tag == tag).firstOrNull;

  String? text(int tag) {
    final value = child(tag)?.content;
    return value == null ? null : utf8.decode(value, allowMalformed: true);
  }
}

Uint8List encodeEas(EasElement root) {
  final output = BytesBuilder(copy: false)..add([3, 1, 106, 0]);
  var page = 0;
  void writeMbUint32(int value) {
    final bytes = <int>[value & 0x7f];
    var rest = value >> 7;
    while (rest > 0) {
      bytes.add((rest & 0x7f) | 0x80);
      rest >>= 7;
    }
    for (var i = bytes.length - 1; i >= 0; i--) {
      output.addByte(bytes[i]);
    }
  }

  void encode(EasElement node) {
    final nextPage = node.tag >> 8;
    if (page != nextPage) {
      output.add([0, nextPage]);
      page = nextPage;
    }
    final content = node.content;
    final hasContent = content != null || node.children.isNotEmpty;
    output.addByte((node.tag & 0x3f) | (hasContent ? 0x40 : 0));
    if (!hasContent) return;
    if (content != null) {
      if (node.opaque) {
        output.addByte(0xc3);
        writeMbUint32(content.length);
        output.add(content);
      } else {
        if (content.contains(0)) {
          throw const FormatException('Invalid WBXML text');
        }
        output
          ..addByte(3)
          ..add(content)
          ..addByte(0);
      }
    }
    for (final child in node.children) {
      encode(child);
    }
    output.addByte(1);
  }

  encode(root);
  return output.takeBytes();
}

EasElement decodeEas(
  Uint8List bytes, {
  required int maxDepth,
  required int maxNodes,
}) {
  var offset = 0;
  var page = 0;
  var nodes = 0;
  const invalid = FormatException('Invalid ActiveSync WBXML response');
  int byte() {
    if (offset >= bytes.length) throw invalid;
    return bytes[offset++];
  }

  int integer() {
    var value = 0;
    for (var index = 0; index < 5; index++) {
      final next = byte();
      value = (value << 7) | (next & 0x7f);
      if (next < 0x80) return value;
    }
    throw invalid;
  }

  int token() {
    var next = byte();
    while (next == 0) {
      page = byte();
      next = byte();
    }
    return next;
  }

  EasElement element(int next, int depth) {
    if (depth > maxDepth ||
        ++nodes > maxNodes ||
        next & 0x80 != 0 ||
        next & 0x3f < 5) {
      throw invalid;
    }
    final tag = page << 8 | (next & 0x3f);
    if (next & 0x40 == 0) return EasElement(tag);
    final children = <EasElement>[];
    final content = BytesBuilder(copy: false);
    var sawOpaque = false;
    while (true) {
      final current = token();
      if (current == 1) {
        return EasElement(
          tag,
          children,
          content.isEmpty ? null : content.takeBytes(),
          sawOpaque,
        );
      }
      if (current == 3) {
        final start = offset;
        while (byte() != 0) {}
        content.add(Uint8List.sublistView(bytes, start, offset - 1));
      } else if (current == 0xc3) {
        sawOpaque = true;
        final length = integer();
        if (length > bytes.length - offset) throw invalid;
        content.add(Uint8List.sublistView(bytes, offset, offset + length));
        offset += length;
      } else {
        if (current >= 0x80 ||
            current == 0x40 ||
            current == 0x41 ||
            current == 0x42 ||
            current == 0x43 ||
            current == 0x44) {
          throw invalid;
        }
        children.add(element(current, depth + 1));
      }
    }
  }

  if (byte() != 3 || integer() != 1 || integer() != 106 || integer() != 0) {
    throw invalid;
  }
  final root = element(token(), 1);
  if (offset != bytes.length) throw invalid;
  return root;
}
