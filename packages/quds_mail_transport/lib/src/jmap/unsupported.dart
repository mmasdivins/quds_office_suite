import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import '../ews/calendar.dart';
import '../ews/configuration.dart';
import '../ews/contacts.dart';
import 'configuration.dart';

/// Web fallback: returns a typed unsupported JMAP provider.
MailJmapProvider createMailJmapProvider({
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailJmapLimits limits = const MailJmapLimits(),
}) {
  limits.validate();
  return _UnsupportedJmapProvider(configuration.account);
}

final class _UnsupportedJmapProvider implements MailJmapProvider {
  const _UnsupportedJmapProvider(this.account);

  @override
  final MailAccountId account;

  static const _unsupported = MailFailure<Never>(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Set<MailProviderSearchField> get searchFields => const {};

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => _unsupported;

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => _unsupported;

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
  Future<MailResult<MailMailbox>> createMailFolder({
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    String parentId = '0',
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailUnit>> deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailProviderSearchResult>> search(
    MailProviderSearchRequest request, {
    required MailOperationLease lease,
  }) async => _unsupported;

  @override
  Future<MailResult<MailPushNotification>> waitForFolderChanges(
    MailMailboxId mailbox, {
    int heartbeatSeconds = 480,
    required MailOperationLease lease,
  }) async => _unsupported;
}

/// Web fallback for JMAP Contacts (RFC 9610).
EwsContactProvider createJmapContactProvider({
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailJmapLimits limits = const MailJmapLimits(),
}) {
  limits.validate();
  return _UnsupportedJmapContactProvider(configuration.account);
}

/// Web fallback for JMAP Calendars (RFC 8984).
EwsCalendarWriter createJmapCalendarReader({
  required TaskAccountId taskAccount,
  required MailJmapConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailJmapLimits limits = const MailJmapLimits(),
}) {
  limits.validate();
  return const _UnsupportedJmapCalendarReader();
}

final class _UnsupportedJmapContactProvider implements EwsContactProvider {
  const _UnsupportedJmapContactProvider(this.account);
  @override
  final MailAccountId account;
  static const _u = MailFailure<Never>(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );
  @override
  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease) async =>
      _u;
  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => _u;
  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _u;
  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _u;
  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async => _u;
}

final class _UnsupportedJmapCalendarReader implements EwsCalendarWriter {
  const _UnsupportedJmapCalendarReader();
  static const _u = TaskFailure<Never>(
    TaskProblem(TaskProblemCode.unsupported, mutationMayHaveOccurred: false),
  );
  @override
  bool get canDeleteAppointments => false;
  @override
  Future<TaskResult<List<EwsCalendar>>> calendars(
    MailOperationLease lease,
  ) async => _u;
  @override
  Future<TaskResult<List<EwsCalendarEvent>>> agenda(
    TaskListId calendar, {
    required DateTime start,
    required DateTime end,
    required MailOperationLease lease,
  }) async => _u;
  @override
  Future<TaskResult<EwsCalendarEvent>> openAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease,
  ) async => _u;
  @override
  Future<TaskResult<TaskUnit>> createAppointment(
    TaskListId calendar,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) async => _u;
  @override
  Future<TaskResult<TaskUnit>> updateAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    EwsAppointmentFields fields,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) async => _u;
  @override
  Future<TaskResult<TaskUnit>> deleteAppointment(
    TaskListId calendar,
    EwsCalendarEvent observed,
    MailOperationLease lease, {
    bool Function()? canWrite,
  }) async => _u;
}
