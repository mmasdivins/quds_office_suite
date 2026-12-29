import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'studio_native_paths.dart';
import 'studio_web_data_store.dart';

StudioWebDataStore createStudioMarkerStore() =>
    Platform.environment.containsKey('FLUTTER_TEST')
    ? createDefaultStudioWebDataStore()
    : FileStudioDataStore(Directory('${studioPrivateDataDirectory()}/marks'));

/// How many texts are marked at the same time. One processor is left for the
/// app, and each of the others holds a copy of the model.
final studioMarkerWorkers = min(4, max(1, Platform.numberOfProcessors - 1));

/// A [StudioWebDataStore] in a private folder: each key is one file, which
/// appears when it is complete.
final class FileStudioDataStore implements StudioWebDataStore {
  FileStudioDataStore(this.folder);
  final Directory folder;

  File _file(String key) {
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(key)) throw ArgumentError(key);
    return File('${folder.path}/$key');
  }

  @override
  Future<Uint8List?> read(String key) async {
    try {
      return await _file(key).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<bool> write(String key, Uint8List bytes) async {
    final file = _file(key), part = File('${file.path}.part');
    try {
      await folder.create(recursive: true);
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      return true;
    } on FileSystemException {
      try {
        await part.delete();
      } on FileSystemException {
        // There is none.
      }
      return false;
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _file(key).delete();
    } on PathNotFoundException {
      // It is not there.
    }
  }
}
