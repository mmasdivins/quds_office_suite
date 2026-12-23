import 'dart:io';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:quds_tasks_graph/quds_tasks_graph_native.dart';

import 'accounts.dart';
import 'secret_store.dart';

/// The token that keeps a Google or Microsoft account signed in, and the
/// number of task lists it can read.
typedef CloudGrant = ({String refreshToken, int lists});

/// Signs in with [refreshToken], or in the browser without one. [show]
/// receives the address of the sign-in page.
typedef CloudSignIn =
    Future<CloudGrant> Function(
      Account account, {
      String? refreshToken,
      required void Function(Uri) show,
    });

Future<CloudGrant> signInToCloud(
  Account account, {
  String? refreshToken,
  required void Function(Uri) show,
}) async {
  final microsoft = account.provider == 'graph';
  final writes = account.record['writes'] == true;
  final includeCalendar = account.record['includeCalendar'] == true;
  final includeContacts = account.record['includeContacts'] == true;
  final includeMailboxSettings =
      microsoft && account.record['includeMailboxSettings'] == true;
  final MailOAuthConfiguration configuration;
  try {
    configuration = MailOAuthConfiguration(
      service: microsoft
          ? MailCloudService.microsoft365
          : MailCloudService.gmail,
      clientId: account.record['client'] as String? ?? '',
      clientSecret: account.record['googleDesktopSecret'] as String?,
      tasksOnly: true,
      googleTaskWrites: !microsoft && writes,
      includeCalendar: includeCalendar,
      includeContacts: includeContacts,
      includeMailboxSettings: includeMailboxSettings,
    );
  } on ArgumentError {
    throw const CliException('The client ID or client secret is invalid.');
  }
  final mail = MailAccountId(
    account.id,
    profile: MailProfileId('tasks', hostId: 'crispoffice'),
  );
  final session = MailAccountSession(mail);
  var token = refreshToken;
  MailCloudTokenSource? source;
  void Function()? close;
  try {
    Future<void> keep(String value) async => token = value;
    if (refreshToken == null) {
      final result = await authorizeTasksCloud(
        configuration: configuration,
        account: mail,
        openBrowser: (uri) async {
          show(uri);
          await _openBrowser(uri);
          return true;
        },
        lease: session.begin(),
        saveRefreshToken: keep,
      );
      source = switch (result) {
        MailSuccess(:final value) => value,
        MailFailure(:final problem) => throw CliException(
          problem.code == MailProblemCode.permissionDenied
              ? 'Access was not granted.'
              : 'The sign-in did not finish (${problem.code.name}).',
        ),
      };
    } else {
      source = restoreTasksCloud(
        configuration: configuration,
        account: mail,
        refreshToken: refreshToken,
        saveRefreshToken: keep,
      );
    }
    final id = TaskAccountId(account.id, provider: account.provider);
    final TaskResult<TaskListPage> page;
    if (microsoft) {
      final transport = NativeGraphTaskHttpTransport();
      close = transport.close;
      page = await GraphTaskProvider(
        account: id,
        transport: transport,
        tokens: _GraphTokens(session, source),
      ).listTaskLists();
    } else {
      final reader = createGoogleTaskReader(
        account: id,
        mailAccount: mail,
        tokens: source,
        enableWrites: writes,
      );
      close = reader.close;
      page = await reader.lists(session.begin());
    }
    final lists = switch (page) {
      TaskSuccess(:final value) => value.lists.length,
      TaskFailure(:final problem) => throw CliException(
        problem.code == TaskProblemCode.authenticationRequired
            ? 'The sign-in has expired. Add the account again.'
            : 'The task lists could not be read (${problem.code.name}).',
      ),
    };
    return switch (token) {
      final value? => (refreshToken: value, lists: lists),
      null => throw const CliException(
        'The service did not grant offline access.',
      ),
    };
  } finally {
    close?.call();
    source?.dispose();
    session.dispose();
  }
}

final class _GraphTokens implements GraphTaskTokenSource {
  const _GraphTokens(this.session, this.tokens);
  final MailAccountSession session;
  final MailCloudTokenSource tokens;

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    final result = await tokens.accessToken(
      session.begin(),
      forceRefresh: forceRefresh,
    );
    if (result case MailSuccess(:final value)) return value.value;
    throw const GraphTaskTokenException(
      TaskProblem(TaskProblemCode.authenticationRequired),
    );
  }
}

/// Best effort, because the address is printed as well.
Future<void> _openBrowser(Uri uri) async {
  final (program, arguments) = Platform.isWindows
      ? ('rundll32', ['url.dll,FileProtocolHandler', '$uri'])
      : (Platform.isMacOS ? 'open' : 'xdg-open', ['$uri']);
  try {
    await Process.start(program, arguments, mode: ProcessStartMode.detached);
  } on ProcessException {
    return;
  }
}
