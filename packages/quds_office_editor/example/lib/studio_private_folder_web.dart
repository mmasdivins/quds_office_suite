import 'dart:io';

/// Browsers have no temporary folders.
Future<Directory> createPrivateTemporaryFolder(String prefix) =>
    throw UnsupportedError('No temporary folders in browsers');
