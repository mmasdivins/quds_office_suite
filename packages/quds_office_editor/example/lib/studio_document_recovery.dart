import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as paths;

class StudioRecoveryCopy {
  const StudioRecoveryCopy({
    required this.id,
    required this.name,
    required this.modified,
  });

  final String id;
  final String name;
  final DateTime modified;
}

/// Local recovery checkpoints independent of the original document paths.
/// Each checkpoint's name and DOCX bytes are published in one atomic rename.
class StudioDocumentRecovery {
  const StudioDocumentRecovery(this.directory);

  final Directory directory;
  static const _maximumNameBytes = 16 * 1024;
  static final _idPattern = RegExp(r'^[a-f0-9]{32}$');

  File _file(String id) {
    if (!_idPattern.hasMatch(id)) {
      throw const FormatException('Invalid copy ID');
    }
    return File(paths.join(directory.path, '$id.recovery'));
  }

  Future<String> write(String name, Uint8List bytes, {String? id}) async {
    final encodedName = utf8.encode(name);
    if (encodedName.isEmpty ||
        encodedName.length > _maximumNameBytes ||
        bytes.isEmpty) {
      throw const FormatException('Invalid recovery copy');
    }
    final random = Random.secure();
    final copyId =
        id ??
        List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
    final destination = _file(copyId);
    await directory.create(recursive: true);
    final staging = await directory.createTemp('writing-');
    try {
      final temporary = File(paths.join(staging.path, 'copy'));
      final output = await temporary.open(mode: FileMode.writeOnly);
      try {
        final size = ByteData(4)..setUint32(0, encodedName.length);
        await output.writeFrom(size.buffer.asUint8List());
        await output.writeFrom(encodedName);
        await output.writeFrom(bytes);
        await output.flush();
      } finally {
        await output.close();
      }
      await temporary.rename(destination.path);
    } finally {
      await staging.delete(recursive: true);
    }
    return copyId;
  }

  Future<String> _readName(RandomAccessFile input) async {
    final prefix = await input.read(4);
    if (prefix.length != 4) {
      throw const FormatException('Truncated recovery copy');
    }
    final size = ByteData.sublistView(prefix).getUint32(0);
    if (size == 0 ||
        size > _maximumNameBytes ||
        size + 4 >= await input.length()) {
      throw const FormatException('Invalid recovery copy header');
    }
    final encoded = await input.read(size);
    if (encoded.length != size) {
      throw const FormatException('Truncated recovery copy name');
    }
    return utf8.decode(encoded);
  }

  Future<List<StudioRecoveryCopy>> list() async {
    if (!await directory.exists()) return [];
    final copies = <StudioRecoveryCopy>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || paths.extension(entity.path) != '.recovery') {
        continue;
      }
      final id = paths.basenameWithoutExtension(entity.path);
      if (!_idPattern.hasMatch(id)) continue;
      try {
        final input = await entity.open();
        try {
          copies.add(
            StudioRecoveryCopy(
              id: id,
              name: await _readName(input),
              modified: await entity.lastModified(),
            ),
          );
        } finally {
          await input.close();
        }
      } on FormatException {
        // A corrupt copy does not hide other documents.
      } on FileSystemException {
        // A concurrently removed copy is absent from the returned list.
      }
    }
    return copies..sort((a, b) => b.modified.compareTo(a.modified));
  }

  Future<Uint8List> read(StudioRecoveryCopy copy) async {
    final file = _file(copy.id);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('Missing recovery copy');
    }
    final input = await file.open();
    try {
      await _readName(input);
      final remaining = await input.length() - await input.position();
      final bytes = await input.read(remaining);
      if (bytes.length != remaining) {
        throw const FormatException('Truncated recovery copy');
      }
      return bytes;
    } finally {
      await input.close();
    }
  }

  Future<void> delete(StudioRecoveryCopy copy) async {
    final file = _file(copy.id);
    if (await file.exists()) await file.delete();
  }
}
