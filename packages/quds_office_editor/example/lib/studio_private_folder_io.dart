import 'dart:io';

import 'package:crispoffice_credentials/crispoffice_credentials_io.dart';

/// A new temporary folder that only this user can open.
Future<Directory> createPrivateTemporaryFolder(String prefix) =>
    createPrivateDirectory(Directory.systemTemp, prefix);
