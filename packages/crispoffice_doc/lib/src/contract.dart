/// The version of the command contract. A change that breaks a caller bumps
/// the major version.
const docContract = 'crispoffice-doc/1';

/// The version of this package.
const docPackageVersion = '0.1.0';

/// The version of `quds_office_engine` this package was built against.
const docEngineVersion = '1.5.0';

/// The commit this binary was built from, when given at compile time with
/// `-DGIT_HASH=…`.
const docGitHash = String.fromEnvironment('GIT_HASH');

/// Every stable `error.code`, with the process exit code it maps to.
///
/// Codes never change meaning. Messages are English and may change.
enum DocErrorCode {
  /// Wrong command line or tool arguments.
  usage(64),

  /// An argument is well-formed but not acceptable, such as an unknown sheet.
  invalidArgument(64),

  /// The requested conversion pair is not supported.
  unsupportedConversion(64),

  /// An MCP path names something outside the workspace root.
  pathOutsideRoot(64),

  /// An MCP tool that writes was called without `--write`.
  permissionDenied(64),

  /// The input is not a document this core can read.
  unsupportedFormat(65),

  /// The input claims a supported format but cannot be parsed.
  corrupt(65),

  /// The input is password-protected.
  encrypted(65),

  /// The input file does not exist.
  notFound(66),

  /// A plan step or the plan itself is invalid.
  operationInvalid(67),

  /// The input changed since the revision the caller expected.
  revisionMismatch(67),

  /// The output already exists and `--force` was not given.
  outputExists(73),

  /// The output names the input.
  outputIsInput(73),

  /// The output extension does not fit the result.
  outputExtension(73),

  /// The output could not be written.
  outputFailed(73),

  /// The input or its expanded content exceeds the size limit.
  tooLarge(75),

  /// The command exceeded its time limit.
  timeout(75),

  /// The plan exceeds the step limit.
  tooManySteps(75),

  /// A service the command needs (such as Zotero) cannot be reached.
  unavailable(69),

  /// A bug.
  internal(70);

  const DocErrorCode(this.exitCode);

  /// The process exit code for this error.
  final int exitCode;

  /// The stable string written as `error.code`.
  String get code => name.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '_${match[0]!.toLowerCase()}',
  );

  /// The code for [code], or null.
  static DocErrorCode? parse(String code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// A failure that callers see as `{"ok": false, "error": {...}}`.
final class DocException implements Exception {
  const DocException(this.code, this.message, {this.step, this.detail});

  /// The stable error code.
  final DocErrorCode code;

  /// An English description for people.
  final String message;

  /// The zero-based plan step that failed, for plan errors.
  final int? step;

  /// Extra JSON-ready facts about the failure.
  final Map<String, Object?>? detail;

  /// The exit code for this failure.
  int get exitCode => code.exitCode;

  Map<String, Object?> toJson() => {
    'code': code.code,
    'message': message,
    if (step != null) 'step': step,
    if (detail != null) 'detail': detail,
  };

  /// Reads the JSON form back, for results that crossed an isolate.
  static DocException fromJson(Map<String, Object?> json) => DocException(
    DocErrorCode.parse(json['code'] as String? ?? '') ?? DocErrorCode.internal,
    json['message'] as String? ?? '',
    step: json['step'] as int?,
    detail: (json['detail'] as Map?)?.cast<String, Object?>(),
  );

  @override
  String toString() => '${code.code}: $message';
}

/// A non-fatal note about the result, such as a recovered text-only read.
final class DocWarning {
  const DocWarning(this.code, this.message);
  final String code;
  final String message;

  Map<String, Object?> toJson() => {'code': code, 'message': message};

  static DocWarning fromJson(Map<String, Object?> json) => DocWarning(
    json['code'] as String? ?? '',
    json['message'] as String? ?? '',
  );
}

/// The result of one command: the `result` object and any warnings.
final class DocOutcome {
  const DocOutcome(this.result, [this.warnings = const []]);

  /// JSON-ready result object.
  final Map<String, Object?> result;

  final List<DocWarning> warnings;

  /// The success envelope written to stdout with `--json`.
  Map<String, Object?> envelope(String command) => {
    'ok': true,
    'contract': docContract,
    'command': command,
    'result': result,
    'warnings': [for (final warning in warnings) warning.toJson()],
  };
}

/// The failure envelope written to stdout with `--json`.
Map<String, Object?> docFailure(String command, DocException error) => {
  'ok': false,
  'contract': docContract,
  'command': command,
  'error': error.toJson(),
};
