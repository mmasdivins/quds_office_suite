import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'dart:io';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import '../../ews/calendar.dart';
import '../../ews/contacts.dart';
import '../configuration.dart';
import '../google_calendar.dart';
import '../google_contacts.dart';
import '../graph_calendar.dart';
import '../graph_contacts.dart';
import '../oauth.dart';
import '../task_reader.dart';
import '../provider.dart';
import 'authorization.dart';
import 'http.dart';

MailCloudProvider createMailCloudProvider({
  required MailCloudConfiguration configuration,
  required MailCloudTokenSource tokenSource,
  MailCodec codec = const QudsMimeCodec(),
  MailCloudLimits limits = const MailCloudLimits(),
  MailCloudLogSink? log,
}) => ApiMailCloudProvider(
  configuration: configuration,
  tokenSource: tokenSource,
  transport: NativeMailCloudHttpTransport(),
  codec: codec,
  limits: limits,
  log: log,
);

Future<MailResult<MailCloudTokenSource>> authorizeMailCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required Future<bool> Function(Uri) openBrowser,
  required MailOperationLease lease,
  MailCloudLogSink? log,
  Duration timeout = const Duration(minutes: 5),
}) {
  if (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows) {
    return Future.value(
      const MailFailure(MailProblem(MailProblemCode.unsupported)),
    );
  }
  return authorizeNativeMailCloud(
    configuration: configuration,
    account: account,
    openBrowser: openBrowser,
    lease: lease,
    log: log,
    timeout: timeout,
  );
}

/// Mobile (iOS / Android) PKCE S256 OAuth2 authorization using an explicit
/// host-provided custom-scheme callback (e.g. `ASWebAuthenticationSession` /
/// Android Custom Tabs).
Future<MailResult<MailCloudTokenSource>> authorizeMobileMailCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required Uri redirectUri,
  required Future<Uri?> Function(Uri authorizationUri, String callbackScheme)
  authenticate,
  required MailOperationLease lease,
  MailCloudLogSink? log,
  Future<void> Function(String)? saveRefreshToken,
  Duration timeout = const Duration(minutes: 5),
}) => authorizeMobileOAuthSession(
  configuration: configuration,
  account: account,
  redirectUri: redirectUri,
  authenticate: authenticate,
  lease: lease,
  transport: NativeMailCloudHttpTransport(),
  log: log,
  saveRefreshToken: saveRefreshToken,
  timeout: timeout,
);

Future<MailResult<MailCloudTokenSource>> authorizeTasksCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required Future<bool> Function(Uri) openBrowser,
  required MailOperationLease lease,
  required Future<void> Function(String) saveRefreshToken,
}) {
  if (!configuration.tasksOnly ||
      (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows)) {
    return Future.value(
      const MailFailure(MailProblem(MailProblemCode.unsupported)),
    );
  }
  return authorizeNativeMailCloud(
    configuration: configuration,
    account: account,
    openBrowser: openBrowser,
    lease: lease,
    saveRefreshToken: saveRefreshToken,
  );
}

MailCloudTokenSource restoreTasksCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required String refreshToken,
  required Future<void> Function(String) saveRefreshToken,
}) => MailOAuthTokenSession.restoreTasks(
  configuration: configuration,
  account: account,
  transport: NativeMailCloudHttpTransport(),
  refreshToken: refreshToken,
  saveRefreshToken: saveRefreshToken,
);

GoogleTaskProvider createGoogleTaskReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  bool enableWrites = false,
}) => ApiGoogleTaskReader(
  account: account,
  mailAccount: mailAccount,
  tokens: tokens,
  enableWrites: enableWrites,
  transport: NativeMailCloudHttpTransport(),
);

EwsCalendarCategoryWriter createGraphCalendarReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) => ApiGraphCalendarReader(
  account: account,
  mailAccount: mailAccount,
  tokens: tokens,
  transport: NativeMailCloudHttpTransport(),
  limits: limits,
);

EwsContactProvider createGraphContactProvider({
  required MailAccountId account,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) => ApiGraphContactProvider(
  account: account,
  tokens: tokens,
  transport: NativeMailCloudHttpTransport(),
  limits: limits,
);

EwsCalendarWriter createGoogleCalendarReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  String? mailboxAddress,
  MailCloudLimits limits = const MailCloudLimits(),
}) => ApiGoogleCalendarReader(
  account: account,
  mailAccount: mailAccount,
  tokens: tokens,
  transport: NativeMailCloudHttpTransport(),
  mailboxAddress: mailboxAddress,
  limits: limits,
);

EwsContactProvider createGoogleContactProvider({
  required MailAccountId account,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) => ApiGoogleContactProvider(
  account: account,
  tokens: tokens,
  transport: NativeMailCloudHttpTransport(),
  limits: limits,
);
