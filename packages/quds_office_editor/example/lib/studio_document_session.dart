import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;

import 'studio_recent_files.dart';

/// Where a session's content came from. Starter content the user has not
/// changed gives way to the next document instead of keeping a tab of its own.
enum StudioDocumentOrigin { sample, blank, file }

/// Owns the editor and file state for one document slot. A replacement gets
/// a fresh identity even when the editor controller can be reused.
class StudioDocumentSession<T extends Object> {
  StudioDocumentSession(this.name);

  T? controller;
  String name;
  bool isClosed = false;
  bool needsSave = false;
  StudioDocumentOrigin origin = StudioDocumentOrigin.sample;
  String? _sourceIdentity;
  String? _writablePath;
  StudioRecentAccess? _access;
  Object _documentId = Object();

  Object get documentId => _documentId;
  String? get writablePath => _writablePath;

  bool owns(Object documentId) =>
      !isClosed && identical(_documentId, documentId);

  bool matchesPath(String? sourceIdentity) =>
      !isClosed && sourceIdentity != null && _sourceIdentity == sourceIdentity;

  bool hasAccess(StudioRecentAccess access) => identical(_access, access);

  void replace(
    String name, {
    String? sourceIdentity,
    String? writablePath,
    StudioRecentAccess? access,
    StudioDocumentOrigin origin = StudioDocumentOrigin.file,
  }) {
    if (!identical(_access, access)) releaseAccess();
    this.name = name;
    this.origin = origin;
    _sourceIdentity = sourceIdentity;
    _writablePath = writablePath;
    _access = access;
    _documentId = Object();
    isClosed = false;
    needsSave = false;
  }

  void recordSave(String path, {required String name, String? sourceIdentity}) {
    // Keep an active grant for an in-place save. A new destination receives
    // its grant through the save panel.
    if (_writablePath != path && _sourceIdentity != sourceIdentity) {
      releaseAccess();
    }
    this.name = name;
    origin = StudioDocumentOrigin.file;
    _sourceIdentity = sourceIdentity;
    _writablePath = path;
  }

  void releaseAccess() {
    final access = _access;
    _access = null;
    if (access != null) unawaited(access.close());
  }

  static Future<String?> resolvePath(String? path) async {
    if (kIsWeb || path == null || path.isEmpty) return null;
    final absolute = paths.normalize(paths.absolute(path));
    try {
      return await File(absolute).resolveSymbolicLinks();
    } on FileSystemException {
      return absolute;
    }
  }
}
