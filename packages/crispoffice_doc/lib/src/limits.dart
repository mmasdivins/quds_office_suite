import 'dart:async';
import 'dart:isolate';

import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:quds_office_engine/quds_office_engine.dart';

import 'contract.dart';

/// Size, time and step limits for one command.
///
/// The defaults are those of [OfficeMacroPolicy]. Callers can only lower them.
final class DocLimits {
  DocLimits._(this.maxBytes, this.timeout, this.maxSteps);

  /// The default limits.
  factory DocLimits.defaults() {
    final policy = OfficeMacroPolicy();
    return DocLimits._(
      policy.maxDocumentBytes,
      policy.maxDuration,
      policy.maxSteps,
    );
  }

  /// The defaults, lowered where a value is given. A value above the default
  /// or below 1 is a usage error.
  factory DocLimits.lowered({int? maxBytes, int? timeoutMs, int? maxSteps}) {
    final base = DocLimits.defaults();
    int pick(String name, int? value, int limit) {
      if (value == null) return limit;
      if (value < 1 || value > limit) {
        throw DocException(
          DocErrorCode.usage,
          '$name must be between 1 and $limit.',
        );
      }
      return value;
    }

    return DocLimits._(
      pick('--max-bytes', maxBytes, base.maxBytes),
      Duration(
        milliseconds: pick(
          '--timeout-ms',
          timeoutMs,
          base.timeout.inMilliseconds,
        ),
      ),
      pick('--max-steps', maxSteps, base.maxSteps),
    );
  }

  /// The largest input file, in bytes.
  final int maxBytes;

  /// The longest a command may run.
  final Duration timeout;

  /// The most plan steps.
  final int maxSteps;

  /// The macro policy with these limits.
  OfficeMacroPolicy get policy => OfficeMacroPolicy(
    maxSteps: maxSteps,
    maxDocumentBytes: maxBytes,
    maxDuration: timeout,
  );
}

/// Runs [job] in a new isolate and kills it when [timeout] passes.
///
/// [job] must only capture values that can be sent to an isolate. Any error
/// it throws becomes a [DocException]: a document that breaks a reader is
/// reported as [DocErrorCode.corrupt], never as a crash.
Future<DocOutcome> runLimited(
  FutureOr<DocOutcome> Function() job, {
  required Duration timeout,
}) async {
  final port = ReceivePort();
  // The limit covers the whole call, starting the isolate included.
  final clock = Stopwatch()..start();
  final Isolate isolate;
  try {
    isolate = await Isolate.spawn<(SendPort, FutureOr<DocOutcome> Function())>(
      _entry,
      (port.sendPort, job),
      onExit: port.sendPort,
      errorsAreFatal: true,
    );
  } on Object catch (error) {
    port.close();
    throw DocException(DocErrorCode.internal, 'Could not start: $error');
  }
  try {
    final left = timeout - clock.elapsed;
    if (left <= Duration.zero) throw TimeoutException(null);
    final Object? message = await port.first.timeout(left);
    if (message case [
      'ok',
      final Map<String, Object?> result,
      final List<Object?> warnings,
    ]) {
      return DocOutcome(result, [
        for (final warning in warnings)
          DocWarning.fromJson((warning! as Map).cast<String, Object?>()),
      ]);
    }
    if (message case ['error', final Map<String, Object?> error]) {
      throw DocException.fromJson(error);
    }
    throw const DocException(
      DocErrorCode.tooLarge,
      'The document needed more memory than is available.',
    );
  } on TimeoutException {
    throw DocException(
      DocErrorCode.timeout,
      'The command did not finish within ${timeout.inMilliseconds} ms.',
    );
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

Future<void> _entry((SendPort, FutureOr<DocOutcome> Function()) input) async {
  final (reply, job) = input;
  try {
    final outcome = await job();
    reply.send([
      'ok',
      outcome.result,
      [for (final warning in outcome.warnings) warning.toJson()],
    ]);
  } on Object catch (error) {
    reply.send(['error', classifyDocError(error).toJson()]);
  }
}

/// The [DocException] for an error thrown while reading or writing a document.
DocException classifyDocError(Object error) => switch (error) {
  DocException() => error,
  OfficePasswordException() => const DocException(
    DocErrorCode.encrypted,
    'The document is protected with a password.',
  ),
  PdfOpenException(error: PdfOpenError.encrypted) => const DocException(
    DocErrorCode.encrypted,
    'The PDF is protected with a password.',
  ),
  PdfOpenException(error: PdfOpenError.limit) => DocException(
    DocErrorCode.tooLarge,
    error.message.isEmpty ? 'The PDF exceeds a safety limit.' : error.message,
  ),
  OdfZoteroLimitException() || OutOfMemoryError() => const DocException(
    DocErrorCode.tooLarge,
    'The document exceeds a size or complexity limit.',
  ),
  LegacyWordConversionException(issue: LegacyWordConversionIssue.tooComplex) =>
    DocException(DocErrorCode.tooLarge, error.toString()),
  _ when _encryptedMessage(error) => const DocException(
    DocErrorCode.encrypted,
    'The document is protected with a password.',
  ),
  _ => DocException(DocErrorCode.corrupt, _describe(error)),
};

bool _encryptedMessage(Object error) =>
    error is FormatException && error.message.contains('encrypted');

String _describe(Object error) {
  final text = switch (error) {
    FormatException(:final message) => message,
    StackOverflowError() => 'The document is nested too deeply.',
    _ => error.toString(),
  };
  final clean = text.trim();
  return clean.isEmpty
      ? 'The document could not be read.'
      : 'The document could not be read: '
            '${clean.length > 300 ? '${clean.substring(0, 300)}…' : clean}';
}
