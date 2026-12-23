import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

/// Native file-backed persistence for non-secret ActiveSync sync state
/// (provisioned PolicyKey and incremental organizer SyncKey/item snapshots).
final class _FileActiveSyncStateStore implements ActiveSyncStateStore {
  Directory? _directory;

  Future<Directory?> _resolveDirectory() async {
    final cached = _directory;
    if (cached != null) return cached;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'crispoffice_activesync_cache'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _directory = dir;
      return dir;
    } on Object {
      return null;
    }
  }

  File _fileFor(Directory dir, String key) {
    final hash = sha256.convert(utf8.encode(key)).toString();
    return File(p.join(dir.path, '$hash.json'));
  }

  @override
  Future<String?> read(String key) async {
    final dir = await _resolveDirectory();
    if (dir == null) return null;
    try {
      final file = _fileFor(dir, key);
      if (!await file.exists()) return null;
      return await file.readAsString();
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    final dir = await _resolveDirectory();
    if (dir == null) return;
    try {
      final target = _fileFor(dir, key);
      final tmp = File('${target.path}.tmp.$pid');
      await tmp.writeAsString(value, flush: true);
      await tmp.rename(target.path);
    } on Object {
      // Best-effort cache write; ActiveSync stays fully functional without it.
    }
  }

  @override
  Future<void> delete(String key) async {
    final dir = await _resolveDirectory();
    if (dir == null) return;
    try {
      final file = _fileFor(dir, key);
      if (await file.exists()) {
        await file.delete();
      }
    } on Object {
      // Best-effort cache cleanup.
    }
  }
}

final ActiveSyncStateStore _studioStore = _FileActiveSyncStateStore();

ActiveSyncStateStore? get studioActiveSyncStateStore => _studioStore;
