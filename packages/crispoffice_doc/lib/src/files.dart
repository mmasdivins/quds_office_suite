import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'contract.dart';
import 'publish_file.dart';

/// Reads the input file named [path], refusing missing and oversized files.
Uint8List readInputFile(String path, {required int maxBytes}) {
  final file = File(path);
  final FileStat stat;
  try {
    stat = file.statSync();
  } on FileSystemException catch (error) {
    throw DocException(
      DocErrorCode.notFound,
      'Cannot read $path: ${error.message}',
    );
  }
  if (stat.type == FileSystemEntityType.notFound) {
    throw DocException(DocErrorCode.notFound, 'The file $path does not exist.');
  }
  if (stat.type == FileSystemEntityType.directory) {
    throw DocException(DocErrorCode.usage, '$path is a directory, not a file.');
  }
  if (stat.size > maxBytes) {
    throw DocException(
      DocErrorCode.tooLarge,
      'The file is ${stat.size} bytes; the limit is $maxBytes.',
      detail: {'bytes': stat.size, 'limit': maxBytes},
    );
  }
  try {
    final opened = file.openSync();
    try {
      final length = opened.lengthSync();
      if (length > maxBytes) {
        throw DocException(
          DocErrorCode.tooLarge,
          'The file exceeds the limit of $maxBytes bytes.',
        );
      }
      final bytes = opened.readSync(length);
      if (bytes.length != length || opened.readByteSync() != -1) {
        throw const DocException(
          DocErrorCode.revisionMismatch,
          'The file size changed during the read. Try again.',
        );
      }
      return bytes;
    } finally {
      opened.closeSync();
    }
  } on FileSystemException catch (error) {
    throw DocException(
      DocErrorCode.notFound,
      'Cannot read $path: ${error.message}',
    );
  }
}

/// Reads a UTF-8 plan, markdown or data file, at most [maxBytes] long.
String readTextFile(String path, {int maxBytes = 1024 * 1024}) {
  final bytes = readInputFile(path, maxBytes: maxBytes);
  try {
    return const Utf8Decoder().convert(bytes);
  } on FormatException {
    throw DocException(DocErrorCode.usage, '$path is not UTF-8 text.');
  }
}

/// The lower-case extension of [path], without the dot.
String fileExtension(String path) {
  final base = path.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot + 1).toLowerCase();
}

/// Checks that [output] may be written: it must not be [input], must have one
/// of [extensions], and must not exist unless [force] is set.
void checkOutput(
  String output, {
  String? input,
  required Set<String> extensions,
  bool force = false,
}) {
  final extension = fileExtension(output);
  if (!extensions.contains(extension)) {
    throw DocException(
      DocErrorCode.outputExtension,
      'The output must end in ${extensions.map((e) => '.$e').join(' or ')}.',
    );
  }
  if (input != null && _sameFile(input, output)) {
    throw const DocException(
      DocErrorCode.outputIsInput,
      'The output must not be the input. The input is never changed.',
    );
  }
  final type = FileSystemEntity.typeSync(output);
  if (type == FileSystemEntityType.directory) {
    throw DocException(DocErrorCode.outputExists, '$output is a directory.');
  }
  if (type != FileSystemEntityType.notFound && !force) {
    throw DocException(
      DocErrorCode.outputExists,
      '$output exists. Use --force to replace it.',
    );
  }
}

bool _sameFile(String a, String b) {
  final left = File(a).absolute;
  final right = File(b).absolute;
  try {
    if (right.existsSync() && left.existsSync()) {
      return FileSystemEntity.identicalSync(left.path, right.path);
    }
  } on FileSystemException {
    // Fall back to comparing the names.
  }
  String clean(String path) {
    final normal = Uri.file(path).normalizePath().toFilePath();
    return Platform.isWindows || Platform.isMacOS
        ? normal.toLowerCase()
        : normal;
  }

  return clean(left.path) == clean(right.path);
}

/// Stages [bytes] on the destination filesystem, then publishes them.
void writeOutputFile(String output, Uint8List bytes, {required bool force}) {
  final target = File(output).absolute;
  final directory = target.parent;
  if (!directory.existsSync()) {
    throw DocException(
      DocErrorCode.outputFailed,
      'The folder ${directory.path} does not exist.',
    );
  }
  Directory? staging;
  File? temporary;
  try {
    staging = directory.createTempSync('.crispoffice-');
    temporary = File('${staging.path}${Platform.pathSeparator}output');
    temporary.createSync(exclusive: true);
    temporary.writeAsBytesSync(bytes, flush: true);
    publishFile(temporary, target, force: force);
  } on FileSystemException catch (error) {
    throw DocException(
      DocErrorCode.outputFailed,
      'Cannot write $output: ${error.message}',
    );
  } finally {
    try {
      if (temporary?.existsSync() == true) temporary!.deleteSync();
      staging?.deleteSync();
    } on FileSystemException {
      // Publication has its own outcome, even if staging cleanup fails.
    }
  }
}
