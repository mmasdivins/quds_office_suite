import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

import 'calendar.dart';
import 'configuration.dart';
import 'contacts.dart';
import 'notes.dart';
import 'tasks.dart';

/// Browsers cannot provide this native integrated-auth transport. The fallback
/// touches neither credentials nor the codec and advertises no empty success.
MailEwsProvider createMailEwsProvider({
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailCodec codec = const QudsMimeCodec(),
  MailEwsLimits limits = const MailEwsLimits(),
}) {
  limits.validate();
  return _UnsupportedEwsProvider(configuration.account);
}

final class _UnsupportedEwsProvider
    implements MailEwsProvider, MailFlagObserver, MailMembershipObserver {
  _UnsupportedEwsProvider(this.account);
  @override
  final MailAccountId account;

  MailResult<T> _unsupported<T>() => const MailFailure(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<MailCapabilities>> capabilities(
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<MailFlagObservation>> observeFlags(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<MailResult<MailMembershipObservation>> observeMembership(
    MailRemoteIdentity identity, {
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<MailResult<List<MailMailbox>>> listMailboxes(
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<MailHeaderPage>> fetchHeaders(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<MailResult<MailMessage>> fetchMessage(
    MailRemoteIdentity identity, {
    required MailReadBudget budget,
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<MailResult<MailSyncPage>> pullChanges(
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<MailResult<MailUnit>> apply(
    MailOperation operation,
    MailOperationLease lease,
  ) async => _unsupported();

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
}

EwsTaskProvider createEwsTaskReader({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(),
  bool enableWrites = false,
  bool enableDeletes = false,
}) {
  limits.validate();
  return const _UnsupportedEwsTaskReader();
}

final class _UnsupportedEwsTaskReader implements EwsTaskProvider {
  const _UnsupportedEwsTaskReader();

  @override
  Future<TaskResult<List<TaskList>>> taskLists(
    MailOperationLease lease,
  ) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskList>> defaultTaskList(
    MailOperationLease lease,
  ) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<TaskSyncPage>> pullTasks(
    TaskListId list, {
    String? cursor,
    required MailOperationLease lease,
  }) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));
  @override
  Future<TaskResult<RemoteTask?>> readTask(
    TaskId id,
    MailOperationLease lease,
  ) async => const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<RemoteTask>> createTask(
    TaskListId list,
    TaskFields fields, {
    required String operationId,
    required MailOperationLease lease,
  }) async => const TaskFailure(
    TaskProblem(TaskProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<TaskResult<RemoteTask>> updateTask(
    TaskId id,
    TaskPatch patch, {
    required String revision,
    required MailOperationLease lease,
  }) async => const TaskFailure(
    TaskProblem(TaskProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<TaskResult<TaskUnit>> deleteTask(
    TaskId id, {
    required String revision,
    required MailOperationLease lease,
  }) async => const TaskFailure(
    TaskProblem(TaskProblemCode.unsupported, mutationMayHaveOccurred: false),
  );
}

EwsCalendarReader createEwsCalendarReader({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 512),
  bool enableDeletes = false,
}) {
  limits.validate();
  return const _UnsupportedEwsCalendarReader();
}

final class _UnsupportedEwsCalendarReader implements EwsCalendarReader {
  const _UnsupportedEwsCalendarReader();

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
}

/// Contacts of one mailbox and its organization's directory.
EwsContactProvider createEwsContactProvider({
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 250),
}) {
  limits.validate();
  return _UnsupportedEwsContactProvider(configuration.account);
}

final class _UnsupportedEwsContactProvider implements EwsContactProvider {
  const _UnsupportedEwsContactProvider(this.account);

  @override
  final MailAccountId account;

  MailResult<T> _unsupported<T>() => const MailFailure(
    MailProblem(MailProblemCode.unsupported, mutationMayHaveOccurred: false),
  );

  @override
  Future<MailResult<List<EwsContact>>> contacts(
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  ) async => _unsupported();
}

/// Notes notebooks and sticky notes of one Exchange mailbox.
EwsNotesProvider createEwsNotesProvider({
  required TaskAccountId account,
  required MailEwsConfiguration configuration,
  required MailCredentialStore credentialStore,
  MailEwsLimits limits = const MailEwsLimits(maxPageSize: 100),
}) {
  limits.validate();
  return _UnsupportedEwsNotesProvider(account);
}

final class _UnsupportedEwsNotesProvider implements EwsNotesProvider {
  const _UnsupportedEwsNotesProvider(this.account);

  @override
  final TaskAccountId account;

  TaskResult<T> _unsupported<T>() =>
      const TaskFailure(TaskProblem(TaskProblemCode.unsupported));

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) async => _unsupported();

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async => _unsupported();

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) async => _unsupported();
}
