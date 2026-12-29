import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:quds_office_studio/studio_error_text.dart';
import 'package:quds_office_studio/studio_strings.dart';

String _say(Object error, [StudioLanguage language = StudioLanguage.en]) =>
    studioErrorText(error, StudioStrings(language));

void main() {
  test('says in plain words why something failed', () {
    for (final (error, message) in <(Object, String)>[
      (const SocketException('Failed host lookup: "x.org"'), 'No connection'),
      (ClientException('XMLHttpRequest error.'), 'No connection'),
      ('Download failed: _ClientSocketException.', 'No connection'),
      (const HandshakeException('Handshake error'), 'No secure connection'),
      (TimeoutException('x', const Duration(seconds: 9)), 'The server did not'),
      (StateError('Download failed (503).'), 'answered with error 503'),
      ('Download of de.dic failed with HTTP 404.', 'answered with error 404'),
      (StateError('HTTP 429'), 'answered with error 429'),
      (StateError('Download cancelled.'), 'The download was cancelled'),
      ('de.dic does not match its pinned SHA-256.', 'incomplete or damaged'),
      (StateError('Unexpected size for de.dic.'), 'incomplete or damaged'),
      (StateError('The file is not the published one'), 'incomplete or damag'),
      (const FormatException('Incomplete stored database.'), 'incomplete or'),
      ('Truncated archive.', 'incomplete or damaged'),
      ('The dictionary directory has unexpected files.', 'do not belong'),
      ('Unexpected dictionary entry: x', 'do not belong'),
      ('The local Hunspell worker stopped.', 'does not run'),
      ('This platform has no local Hunspell worker.', 'not available on this'),
      (
        'Local German analysis is not set up. Use “Analysis setup” to '
            'download and verify it.',
        'downloaded first',
      ),
    ]) {
      expect(_say(error), contains(message), reason: '$error');
    }
  });

  test('knows what the system says about files', () {
    FileSystemException failure(String message, int code) =>
        FileSystemException(
          'Cannot open file',
          '/home/a/Archive/Certificates/b.pdf',
          OSError(message, code),
        );
    expect(_say(failure('Permission denied', 13)), contains('no permission'));
    expect(_say(failure('No space left on device', 28)), contains('storage'));
    expect(_say(failure('Kein Speicher', 112)), contains('storage'));
    expect(
      _say(failure('No such file or directory', 2)),
      contains('no longer exists'),
    );
    expect(_say(failure('', 32)), contains('Another program'));
    // The name of a folder is not the cause.
    expect(_say(failure('Input/output error', 5)), contains('Input/output'));
  });

  test('shows an unknown reason as it came, without its class', () {
    expect(_say(StateError('Nothing to do.')), 'Nothing to do.');
    expect(_say(Exception('Nothing to do.')), 'Nothing to do.');
    expect(_say(const FormatException('Bad date')), 'Bad date');
    expect(_say('Note: this is all.'), 'Note: this is all.');
  });

  test('is translated', () {
    for (final message in studioErrorMessages) {
      for (final language in [StudioLanguage.de, StudioLanguage.ar]) {
        expect(StudioStrings(language).productivity(message), isNot(message));
      }
    }
    expect(
      _say(StateError('HTTP 503'), StudioLanguage.de),
      'Der Server hat mit Fehler 503 geantwortet. Bitte versuchen Sie es '
      'später noch einmal.',
    );
  });
}
