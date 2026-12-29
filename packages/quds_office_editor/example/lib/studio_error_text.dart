import 'studio_strings.dart';

/// Tells people in their language why something failed.
///
/// [error] is what was caught, or the text that a host kept of it. What nobody
/// foresaw is shown as it came, without the name of its class.
String studioErrorText(Object error, StudioStrings strings) {
  final text = '$error';
  // The name of a folder says nothing about the cause.
  final said = text.replaceAll(RegExp("path = '[^']*'"), '');
  for (final (pattern, message) in _causes) {
    final match = pattern.firstMatch(said);
    if (match == null) continue;
    return message.contains('{}')
        ? strings.filled(message, [
            match.groups([1, 2]).nonNulls.map(int.parse).first,
          ])
        : strings.productivity(message);
  }
  return strings.productivity(text.replaceFirst(_className, '').trim());
}

final _className = RegExp(
  r'^(Bad state|Unsupported operation|Invalid argument(\(s\))?|'
  r'\w*(Exception|Error)( with \w+)?): ',
);

/// By what the errors say: those of Dart, of the browsers and of the packages
/// that load and run dictionaries and models have no common type. The first
/// that fits counts.
final _causes = <(RegExp, String)>[
  (
    RegExp(r'\bcancelled\b', caseSensitive: false),
    'The download was cancelled.',
  ),
  (
    RegExp(r'Handshake|Certificate|TlsException'),
    'No secure connection to the server is possible.',
  ),
  (
    RegExp('TimeoutException|timed out', caseSensitive: false),
    'The server did not answer in time. Please try again.',
  ),
  (
    RegExp(
      'SocketException|HttpException|Failed host lookup|Failed to fetch|XMLHttpRequest|'
      r'NetworkError|\bLoad failed|Network is unreachable|'
      r'Connection (refused|reset|closed|failed|terminated)|ClientException',
      caseSensitive: false,
    ),
    'No connection to the server. Please check the internet connection.',
  ),
  (
    RegExp(r'\bHTTP (\d{3})\b|Download failed \((\d{3})\)'),
    'The server answered with error {}. Please try again later.',
  ),
  (
    RegExp(r'No space left|errno = (?:28|112)\b|QuotaExceeded'),
    'There is not enough free storage.',
  ),
  (
    RegExp(
      r'Permission denied|Access is denied|Read-only file system|'
      r'errno = (?:13|30)\b',
    ),
    'Studio has no permission to write there.',
  ),
  (
    RegExp(r'being used by another process|errno = 32\b'),
    'Another program is using the file.',
  ),
  (
    RegExp(r'No such file or directory|cannot find the (?:file|path)'),
    'The file or folder no longer exists.',
  ),
  (
    RegExp(
      'has unexpected files|not a directory|symbolic link|'
      r'Unexpected .*(entry|directory)|linked or extra file',
    ),
    'The folder of the download has files that do not belong there.',
  ),
  (
    RegExp(
      r'is not set up|is not installed|Download the .* first|'
      'No Arabic morphology database is open',
    ),
    'This has to be downloaded first.',
  ),
  (
    RegExp(
      'SHA-256|larger than pinned|exceeds its pinned|from its pin|'
      'failed its pin|pinned (digest|installed)|published one|'
      r'[Uu]nexpected (download )?size|[Ii]ncomplete|files are missing|'
      'missing (or damaged|files)|file changed|'
      '[Aa]rchive|[Cc]apsule|dictionary could not be opened',
    ),
    'The files are incomplete or damaged. Please download them again.',
  ),
  (
    RegExp(
      'not offered here|No package is published|This platform has no|'
      r'No verified .* is published|not qualified|unavailable here|'
      'on this host|This browser could not start',
    ),
    'This is not available on this device.',
  ),
  (
    RegExp(
      r'worker.* (stopped|failed|disposed|reset|could not)|'
      'Hunspell is unavailable',
    ),
    'A component of Studio does not run. Please start Studio again.',
  ),
];

/// The messages above, for the test of their translations.
Iterable<String> get studioErrorMessages =>
    _causes.map((cause) => cause.$2).toSet();
