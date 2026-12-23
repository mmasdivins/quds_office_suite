import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';

import '../ews/calendar.dart';
import '../ews/contacts.dart';
import 'configuration.dart';
import 'task_reader.dart';

MailCloudProvider createMailCloudProvider({
  required MailCloudConfiguration configuration,
  required MailCloudTokenSource tokenSource,
  MailCodec codec = const QudsMimeCodec(),
  MailCloudLimits limits = const MailCloudLimits(),
  MailCloudLogSink? log,
}) {
  limits.validate();
  return _UnsupportedCloudProvider(configuration.account);
}

Future<MailResult<MailCloudTokenSource>> authorizeMailCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required Future<bool> Function(Uri) openBrowser,
  required MailOperationLease lease,
  MailCloudLogSink? log,
  Duration timeout = const Duration(minutes: 5),
}) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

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
}) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

Future<MailResult<MailCloudTokenSource>> authorizeTasksCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required Future<bool> Function(Uri) openBrowser,
  required MailOperationLease lease,
  required Future<void> Function(String) saveRefreshToken,
}) async => const MailFailure(MailProblem(MailProblemCode.unsupported));

MailCloudTokenSource restoreTasksCloud({
  required MailOAuthConfiguration configuration,
  required MailAccountId account,
  required String refreshToken,
  required Future<void> Function(String) saveRefreshToken,
}) => throw UnsupportedError(
  'Tasks authorization requires a native browser callback.',
);

final class _UnsupportedCloudProvider
    implements MailCloudProvider, MailFlagObserver, MailMembershipObserver {
  _UnsupportedCloudProvider(this.account);
  @override
  final MailAccountId account;
  MailFailure<T> _failure<T>() => const MailFailure(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );
  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => _failure();
  @override
  Future<MailResult<MailFlagObservation>> observeFlags(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async => _failure();
  @override
  Future<MailResult<MailMembershipObservation>> observeMembership(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async => _failure();
  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => _failure();
  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _failure();
  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => _failure();
  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _failure();
  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => _failure();
  @override
  Future<MailSubmissionResult> submit(
    MailPreparedMessage message, {
    required String attemptId,
    required MailOperationLease lease,
  }) async => MailSubmissionResult(
    attemptId: attemptId,
    outcome: MailSubmissionOutcome.rejected,
    problem: const MailProblem(MailProblemCode.unsupported),
  );
  @override
  void dispose() {}
}

GoogleTaskProvider createGoogleTaskReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  bool enableWrites = false,
}) => const _UnsupportedGoogleTaskReader();

final class _UnsupportedGoogleTaskReader implements GoogleTaskProvider {
  const _UnsupportedGoogleTaskReader();
  @override
  Future<TaskResult<TaskListPage>> lists(
    MailOperationLease lease, {
    String? cursor,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskSyncPage>> pull(
    TaskListId list, {
    required MailOperationLease lease,
    String? cursor,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<RemoteTask>> create(
    TaskListId list,
    TaskFields fields,
    MailOperationLease lease,
  ) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  Future<TaskResult<RemoteTask>> update(
    TaskId id,
    TaskPatch patch, {
    required String revision,
    required MailOperationLease lease,
  }) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  Future<TaskResult<TaskUnit>> delete(
    TaskId id, {
    required String revision,
    required MailOperationLease lease,
  }) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  void close() {}
}

const _unsupportedTaskWrite = TaskProblem(
  TaskProblemCode.unsupported,
  mutationMayHaveOccurred: false,
);

EwsCalendarCategoryWriter createGraphCalendarReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) {
  limits.validate();
  return const _UnsupportedCloudCalendarReader();
}

EwsContactProvider createGraphContactProvider({
  required MailAccountId account,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) {
  limits.validate();
  return _UnsupportedCloudContactProvider(account);
}

EwsCalendarWriter createGoogleCalendarReader({
  required TaskAccountId account,
  required MailAccountId mailAccount,
  required MailCloudTokenSource tokens,
  String? mailboxAddress,
  MailCloudLimits limits = const MailCloudLimits(),
}) {
  limits.validate();
  return const _UnsupportedCloudCalendarReader();
}

EwsContactProvider createGoogleContactProvider({
  required MailAccountId account,
  required MailCloudTokenSource tokens,
  MailCloudLimits limits = const MailCloudLimits(),
}) {
  limits.validate();
  return _UnsupportedCloudContactProvider(account);
}

final class _UnsupportedCloudCalendarReader
    implements EwsCalendarCategoryWriter, EwsCalendarMeetingResponder {
  const _UnsupportedCloudCalendarReader();

  @override
  bool get canDeleteAppointments => false;

  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(
    MailOperationLease lease,
  ) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<List<EwsCalendarEvent>>> agenda(
    TaskListId calendar, {
    required DateTime start,
    required DateTime end,
    required MailOperationLease lease,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<EwsCalendarEvent>> openAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease,
  ) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskUnit>> createAppointment(
    TaskListId calendar,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
    List<String>? categories,
  }) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  Future<TaskResult<TaskUnit>> updateAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
    List<String>? categories,
  }) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  Future<TaskResult<TaskUnit>> deleteAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) async => const TaskFailure(_unsupportedTaskWrite);

  @override
  Future<TaskResult<String?>> respondToMeetingInvite(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsMeetingResponse response,
    MailOperationLease lease,
  ) async => const TaskFailure(_unsupportedTaskWrite);
}

final class _UnsupportedCloudContactProvider implements EwsContactProvider {
  const _UnsupportedCloudContactProvider(this.account);

  @override
  final MailAccountId account;

  static const _unsupported = MailFailure<Never>(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async => _unsupported;
}
