import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:crispoffice_doc/crispoffice_device_policy.dart';
import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_caldav/quds_tasks_caldav.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'accounts.dart';
import 'calendar_client.dart';
import 'cloud_accounts.dart';
import 'credential_stores.dart';
import 'holidays.dart';
import 'ics.dart';
import 'mail_contacts_client.dart';
import 'secret_store.dart';
import 'tasks_notes_client.dart';

part 'cli_accounts.dart';
part 'cli_calendar.dart';
part 'cli_contacts.dart';
part 'cli_credentials.dart';
part 'cli_crypto_keys.dart';
part 'cli_doc.dart';
part 'cli_mail.dart';
part 'cli_mcp_productivity.dart';
part 'cli_notes.dart';
part 'cli_tasks.dart';

/// Runs one command. Returns 0 on success, 1 on failure, 64 on wrong usage.
/// `doc` commands return the exit codes of their contract (see
/// `docs/roadmaps/document-cli-and-mcp.md`).
Future<int> runCrispOffice(
  List<String> arguments, {
  StringSink? output,
  StringSink? errors,
  CredentialStores Function() stores = CredentialStores.forCurrentUser,
  SecretStore Function()? openStore,
  AskPassword? askPassword,
  CalendarClient Function(Account) connect = openCalendarClient,
  CliMailConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectMail =
      openMailClient,
  CliContactConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectContacts =
      openContactClient,
  CliSubmissionConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
        String? smtpHostOverride,
        int? smtpPortOverride,
        bool? smtpStartTlsOverride,
      })
      connectSubmission =
      openMailSubmissionClient,
  CliRulesConnection Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
        String? sieveHostOverride,
        int? sievePortOverride,
        MailTlsMode? sieveTlsOverride,
      })?
      connectRules,
  CliTasksClient Function(
        Account, {
        String? refreshToken,
        Future<void> Function(String)? saveRefreshToken,
      })
      connectTasks =
      openTasksClient,
  CliNotesConnection Function(Account) connectNotes = openNotesClient,
  Future<MailResult<MailDiscoveryResult>> Function({
        required String emailAddress,
        Duration timeout,
        bool queryAutoconfig,
        bool queryAutodiscover,
        bool includeOutlookAutodiscover,
        bool querySrv,
      })
      discover =
      discoverMailServer,
  CloudSignIn signIn = signInToCloud,
  DateTime Function() now = DateTime.now,
  Future<String> Function()? readStdin,
}) async {
  final context = _Context(
    output ?? stdout,
    errors ?? stderr,
    stores,
    openStore,
    askPassword,
    connect,
    connectMail,
    connectContacts,
    connectSubmission,
    connectRules,
    connectTasks,
    connectNotes,
    discover,
    signIn,
    now,
    readStdin ?? _readStdin,
  );
  final runner =
      CommandRunner<void>(
          'crispoffice',
          'Manage CrispOffice accounts, mail, contacts, calendars and documents.',
        )
        ..addCommand(
          _Group(
            'accounts',
            'List, add, discover, check, and remove accounts.',
            [
              _AccountsList(context),
              _AccountsDiscover(context),
              _AccountsAdd(context),
              _AccountsTest(context),
              _AccountsServices(context),
              _AccountsTags(context),
              _AccountsRemove(context),
            ],
          ),
        )
        ..addCommand(
          _Group(
            'mail',
            'Browse, read, search, manage folders, and watch mail.',
            [
              _MailFolders(context),
              _MailList(context),
              _MailRead(context),
              _MailSearch(context),
              _MailOof(context),
              _MailFolderCreate(context),
              _MailFolderRename(context),
              _MailFolderDelete(context),
              _MailWatch(context),
              _MailRules(context),
              _MailSend(context),
              _MailReply(context),
              _MailRsvp(context),
              _Group(
                'keys',
                'Manage local S/MIME certificates and OpenPGP keys.',
                [
                  _MailKeysList(context),
                  _MailKeysGenerate(context),
                  _MailKeysImport(context),
                  _MailKeysDelete(context),
                ],
              ),
            ],
          ),
        )
        ..addCommand(
          _Group('tasks', 'List, create, complete, and delete tasks.', [
            _TasksLists(context),
            _TasksList(context),
            _TasksAdd(context),
            _TasksDone(context),
            _TasksDelete(context),
          ]),
        )
        ..addCommand(
          _Group('notes', 'List, read, create, and delete Exchange notes.', [
            _NotesNotebooks(context),
            _NotesList(context),
            _NotesRead(context),
            _NotesAdd(context),
            _NotesDelete(context),
          ]),
        )
        ..addCommand(
          _Group('contacts', 'List, search, add, and delete contacts.', [
            _ContactsList(context),
            _ContactsSearch(context),
            _ContactsAdd(context),
            _ContactsDelete(context),
          ]),
        )
        ..addCommand(
          _Group('calendar', 'Read and change calendar events.', [
            _Calendars(context),
            _Tags(context),
            _EventsList(context),
            _EventsAdd(context),
            _EventsEdit(context),
            _EventsDelete(context),
            _EventsImport(context),
            _EventsExport(context),
            _Holidays(context),
          ]),
        )
        ..addCommand(
          _Group('credentials', 'Choose where passwords are kept.', [
            _CredentialsShow(context),
            _CredentialsUse(context),
          ]),
        )
        ..addCommand(_Mcp(context))
        ..addCommand(
          _Group('doc', 'Read, edit and convert office documents and PDFs.', [
            _DocVersion(context),
            _DocPolicy(context),
            _DocInfo(context),
            _DocOrigin(context),
            _DocPdfPage(context),
            _DocExtract(context),
            _DocInspect(context),
            _DocOperations(context),
            _DocValidate(context),
            _DocApply(context),
            _DocCompileMacro(context),
            _DocConvert(context),
            _DocCreate(context),
            _DocVba(context),
            _DocFind(context),
            _DocDiff(context),
            _DocCheck(context),
            _DocCompare(context),
            _DocMerge(context),
            _DocZotero(context),
            _DocZoteroLibrary(context),
            _DocCite(context),
            _DocRender(context),
            _DocSplit(context),
            _DocJoin(context),
          ]),
        );
  runner.argParser
    ..addFlag('json', negatable: false, help: 'Print machine-readable JSON.')
    ..addOption(
      'store',
      allowed: [for (final store in CredentialStore.values) store.name],
      help:
          'Credential store for this command. '
          'Defaults to the one selected in CrispOffice.',
    )
    ..addOption('keychain', help: 'Keychain file for the keychain store.')
    ..addOption(
      'vault-password-file',
      help: 'Read the master password from the first line of this file.',
    );
  final sink = errors ?? stderr;
  try {
    await runner.runCommand(context.options = runner.parse(arguments));
    return 0;
  } on _DocExit catch (exit) {
    return exit.code;
  } on UsageException catch (error) {
    if (_docJson(arguments) case final command?) {
      (output ?? stdout).writeln(
        jsonEncode(
          docFailure(command, DocException(DocErrorCode.usage, error.message)),
        ),
      );
    }
    sink.writeln(error);
    return 64;
  } on CliException catch (error) {
    sink.writeln('crispoffice: $error');
    return 1;
  } on FileSystemException catch (error) {
    sink.writeln('crispoffice: ${error.message}: ${error.path}');
    return 1;
  }
}

/// The `doc` command named in [arguments] when they ask for JSON.
String? _docJson(List<String> arguments) {
  if (!arguments.contains('--json')) return null;
  final words = arguments.where((a) => !a.startsWith('-')).toList();
  if (words.firstOrNull != 'doc') return null;
  return words.length > 1 ? words[1] : 'doc';
}

final class _Context {
  _Context(
    this.out,
    this.errors,
    this._stores,
    this._openStore,
    this._askPassword,
    this.connect,
    this.connectMail,
    this.connectContacts,
    this.connectSubmission,
    this.connectRules,
    this.connectTasks,
    this.connectNotes,
    this.discover,
    this.signIn,
    this.now,
    this.readStdin,
  );
  final StringSink out;
  final StringSink errors;
  final CredentialStores Function() _stores;
  final SecretStore Function()? _openStore;
  final AskPassword? _askPassword;
  final CalendarClient Function(Account) connect;
  final CliMailConnection Function(
    Account, {
    String? refreshToken,
    Future<void> Function(String)? saveRefreshToken,
  })
  connectMail;
  final CliContactConnection Function(
    Account, {
    String? refreshToken,
    Future<void> Function(String)? saveRefreshToken,
  })
  connectContacts;
  final CliSubmissionConnection Function(
    Account, {
    String? refreshToken,
    Future<void> Function(String)? saveRefreshToken,
    String? smtpHostOverride,
    int? smtpPortOverride,
    bool? smtpStartTlsOverride,
  })
  connectSubmission;
  final CliRulesConnection Function(
    Account, {
    String? refreshToken,
    Future<void> Function(String)? saveRefreshToken,
    String? sieveHostOverride,
    int? sievePortOverride,
    MailTlsMode? sieveTlsOverride,
  })?
  connectRules;
  final CliTasksClient Function(
    Account, {
    String? refreshToken,
    Future<void> Function(String)? saveRefreshToken,
  })
  connectTasks;
  final CliNotesConnection Function(Account) connectNotes;
  final Future<MailResult<MailDiscoveryResult>> Function({
    required String emailAddress,
    Duration timeout,
    bool queryAutoconfig,
    bool queryAutodiscover,
    bool includeOutlookAutodiscover,
    bool querySrv,
  })
  discover;
  final CloudSignIn signIn;
  final DateTime Function() now;

  /// All of stdin, for `--plan -` and similar.
  final Future<String> Function() readStdin;
  late final ArgResults options;

  late final stores = _stores();
  late final Future<AccountCatalog> catalog = AccountCatalog.open(currentStore);

  Future<SecretStore> get store => currentStore();

  Future<SecretStore> currentStore() async =>
      _openStore?.call() ?? await stores.open(await choice(), askPassword);

  /// The store given for this command, or the one selected in the app.
  Future<StoreChoice> choice() async {
    final name = options.option('store');
    final keychain = options.option('keychain');
    final StoreChoice selected = await stores.selected();
    // "credentials use" takes the keychain of the store it changes to.
    if (name == null) return selected;
    return (
      store: CredentialStore.values.byName(name),
      keychain: keychain ?? selected.keychain,
    );
  }

  Future<String> askPassword({required bool create}) async {
    if (options.option('vault-password-file') case final path?) {
      return (await File(path).readAsLines()).firstOrNull ?? '';
    }
    if (_askPassword case final ask?) return ask(create: create);
    if (!stdin.hasTerminal) {
      throw const CliException(
        'The vault needs its master password. Use --vault-password-file '
        'without a terminal.',
      );
    }
    final password = _readHidden(
      create ? 'New master password: ' : 'Master password: ',
    );
    if (create && _readHidden('Repeat the password: ') != password) {
      throw const CliException('The passwords do not match.');
    }
    return password;
  }

  void json(Object? value) =>
      out.writeln(const JsonEncoder.withIndent('  ').convert(value));
}

/// Reads stdin as UTF-8, at most 1 MiB.
Future<String> _readStdin() async {
  const limit = 1024 * 1024;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stdin) {
    bytes.add(chunk);
    if (bytes.length > limit) {
      throw const DocException(
        DocErrorCode.tooLarge,
        'stdin is limited to 1 MiB.',
      );
    }
  }
  try {
    return utf8.decode(bytes.takeBytes());
  } on FormatException {
    throw const DocException(DocErrorCode.usage, 'stdin is not UTF-8 text.');
  }
}

/// Asks on the terminal without showing the input.
String _readHidden(String prompt) {
  stderr.write(prompt);
  final echo = stdin.echoMode;
  try {
    stdin.echoMode = false;
    return stdin.readLineSync(encoding: utf8) ?? '';
  } finally {
    stdin.echoMode = echo;
    stderr.writeln();
  }
}

final class _Group extends Command<void> {
  _Group(this.name, this.description, List<Command<void>> commands) {
    commands.forEach(addSubcommand);
  }
  @override
  final String name;
  @override
  final String description;
}

abstract class _Command extends Command<void> {
  _Command(this.context);
  final _Context context;

  bool get asJson => globalResults!.flag('json');

  String? option(String name) => argResults!.option(name);

  String required(String name) {
    final value = option(name);
    if (value == null || value.trim().isEmpty) {
      usageException('--$name is required.');
    }
    return value;
  }

  String get onlyArgument {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Expected exactly one argument.');
    return rest.single;
  }
}
