/// Native IMAP, EWS, Gmail and Graph; browser entries return typed unsupported.
library;

export 'src/background/background_sync.dart';
export 'src/carddav/configuration.dart';
export 'src/carddav/unsupported.dart'
    if (dart.library.io) 'src/carddav/native/factory.dart';
export 'src/carddav/vcard.dart';
export 'src/discovery/configuration.dart';
export 'src/discovery/unsupported.dart'
    if (dart.library.io) 'src/discovery/native/discovery.dart';
export 'src/configuration.dart';
export 'src/cloud/configuration.dart'
    hide validCloudMailAddress, emitMailCloudLog;
export 'src/cloud/task_reader.dart'
    show
        GoogleTaskReader,
        GoogleTaskProvider,
        googleTaskIsAssigned,
        googleTaskMatchesUpdate;
export 'src/cloud/unsupported.dart'
    if (dart.library.io) 'src/cloud/native/factory.dart';
export 'src/ews/calendar.dart';
export 'src/ews/configuration.dart' hide validEwsAddress;
export 'src/ews/contacts.dart';
export 'src/ews/notes.dart';
export 'src/ews/tasks.dart';
export 'src/ews/unsupported.dart'
    if (dart.library.io) 'src/ews/native/factory.dart';
export 'src/jmap/configuration.dart';
export 'src/jmap/unsupported.dart'
    if (dart.library.io) 'src/jmap/native/factory.dart';
export 'src/pop3/configuration.dart';
export 'src/pop3/unsupported.dart'
    if (dart.library.io) 'src/pop3/native/provider.dart';
export 'src/sieve/configuration.dart';
export 'src/sieve/unsupported.dart'
    if (dart.library.io) 'src/sieve/native/client.dart';
export 'src/smtp/configuration.dart';
export 'src/smtp/unsupported.dart'
    if (dart.library.io) 'src/smtp/native/factory.dart';
export 'src/unsupported/provider.dart'
    if (dart.library.io) 'src/native/factory.dart';
