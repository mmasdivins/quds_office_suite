import 'dart:convert';
import 'dart:typed_data';

import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_tasks_caldav/quds_tasks_caldav_native.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:quds_tasks_graph/quds_tasks_graph_native.dart';

import 'accounts.dart';
import 'mail_contacts_client.dart';
import 'secret_store.dart';

/// Unified CLI task operations across CalDAV (`VTODO`), Microsoft Graph To Do,
/// Google Tasks, and Exchange EWS / ActiveSync.
abstract interface class CliTasksClient {
  Future<List<TaskList>> lists();
  Future<List<RemoteTask>> listTasks(TaskListId list);
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  });
  Future<RemoteTask> completeTask(TaskListId list, String taskId);
  Future<void> deleteTask(TaskListId list, String taskId);
  void close();
}

typedef CliNotesConnection = ({
  EwsNotesProvider provider,
  MailAccountSession session,
  void Function() close,
});

T _taskValue<T>(TaskResult<T> result, {bool write = false}) {
  switch (result) {
    case TaskSuccess(:final value):
      return value;
    case TaskFailure(:final problem):
      final msg = switch (problem.code) {
        TaskProblemCode.authenticationRequired =>
          'The server rejected the sign-in.',
        TaskProblemCode.permissionDenied => 'The server denied access.',
        TaskProblemCode.unavailable => 'The server could not be reached.',
        TaskProblemCode.conflict => 'The task changed or conflicted.',
        TaskProblemCode.invalidInput => 'The task request is invalid.',
        TaskProblemCode.unsupported =>
          'This account does not support that task operation.',
        final code => 'Task operation failed (${code.name}).',
      };
      throw CliException(
        write && problem.mutationMayHaveOccurred != false
            ? '$msg The change may still have been applied.'
            : msg,
      );
  }
}

final class _InlineSecretStore implements MailCredentialStore {
  _InlineSecretStore(this._reference, this._secret);
  final MailCredentialReference _reference;
  final String _secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async {
    if (reference != _reference) return const MailSuccess(null);
    return MailSuccess(
      MailCredentialRecord(
        reference: reference,
        opaqueData: MailBytes(Uint8List.fromList(utf8.encode(_secret))),
      ),
    );
  }

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}

final class _GraphTokenAdapter implements GraphTaskTokenSource {
  _GraphTokenAdapter(this._tokens, this._session);
  final MailCloudTokenSource _tokens;
  final MailAccountSession _session;

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    final result = await _tokens.accessToken(
      _session.begin(),
      forceRefresh: forceRefresh,
    );
    return switch (result) {
      MailSuccess(:final value) => value.value,
      MailFailure() => throw const CliException('OAuth token refresh failed.'),
    };
  }
}

TaskDateTime _nowTaskDateTime() {
  final utc = DateTime.now().toUtc().toIso8601String();
  return TaskDateTime(utc.substring(0, 19), timeZone: 'UTC');
}

final class _CalDavTasksCli implements CliTasksClient {
  _CalDavTasksCli(this._provider, this._closeClient);
  final CalDavTaskProvider _provider;
  final void Function() _closeClient;
  List<CalDavTaskList>? _cachedLists;

  Future<CalDavTaskList> _findList(TaskListId id) async {
    final List<CalDavTaskList> all =
        _cachedLists ?? _taskValue(await _provider.discoverLists());
    _cachedLists = all;
    return all.where((l) => l.id == id).firstOrNull ??
        (throw CliException('Task list not found: ${id.value}'));
  }

  @override
  Future<List<TaskList>> lists() async {
    final all = _taskValue(await _provider.discoverLists());
    _cachedLists = all;
    return [for (final l in all) l.list];
  }

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async {
    final target = await _findList(list);
    final page = _taskValue(
      await _provider.pull(target, knownRevisions: const {}),
    );
    return page.upserts;
  }

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) async {
    final target = await _findList(list);
    return _taskValue(
      await _provider.create(
        target,
        operationId: 'cli-${DateTime.now().microsecondsSinceEpoch}',
        fields: TaskFields(
          title: title,
          notes: notes == null ? null : TaskText(notes),
          due: due,
        ),
        timestamp: DateTime.now().toUtc(),
      ),
      write: true,
    );
  }

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) async {
    final target = await _findList(list);
    final id = TaskId(taskId, list: list);
    final existing = _taskValue(await _provider.read(target, id));
    if (existing == null) throw CliException('Task not found: $taskId');
    return _taskValue(
      await _provider.update(
        target,
        id,
        expectedRevision: existing.revision ?? '',
        patch: TaskPatch(
          status: const TaskFieldPatch.set(TaskStatus.completed),
          completedAt: TaskFieldPatch.set(_nowTaskDateTime()),
        ),
      ),
      write: true,
    );
  }

  @override
  Future<void> deleteTask(TaskListId list, String taskId) async {
    final target = await _findList(list);
    final id = TaskId(taskId, list: list);
    final existing = _taskValue(await _provider.read(target, id));
    if (existing == null) throw CliException('Task not found: $taskId');
    _taskValue(
      await _provider.delete(
        target,
        id,
        expectedRevision: existing.revision ?? '',
      ),
      write: true,
    );
  }

  @override
  void close() => _closeClient();
}

final class _GraphTasksCli implements CliTasksClient {
  _GraphTasksCli(this._provider, this._close);
  final GraphTaskProvider _provider;
  final void Function() _close;

  @override
  Future<List<TaskList>> lists() async {
    final page = _taskValue(await _provider.listTaskLists());
    return page.lists;
  }

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async {
    final page = _taskValue(await _provider.pullTaskChanges(list));
    return page.upserts;
  }

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) async {
    final stamp = '${DateTime.now().microsecondsSinceEpoch}';
    return _taskValue(
      await _provider.createTask(
        list,
        TaskFields(
          title: title,
          notes: notes == null ? null : TaskText(notes),
          due: due,
        ),
        operationId: 'cli-op-$stamp',
        localTaskId: 'cli-local-$stamp',
      ),
      write: true,
    );
  }

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) async =>
      _taskValue(
        await _provider.updateTask(
          TaskId(taskId, list: list),
          TaskPatch(
            status: const TaskFieldPatch.set(TaskStatus.completed),
            completedAt: TaskFieldPatch.set(_nowTaskDateTime()),
          ),
        ),
        write: true,
      );

  @override
  Future<void> deleteTask(TaskListId list, String taskId) async {
    _taskValue(
      await _provider.deleteTask(TaskId(taskId, list: list)),
      write: true,
    );
  }

  @override
  void close() => _close();
}

final class _GoogleTasksCli implements CliTasksClient {
  _GoogleTasksCli(this._provider, this._session, this._close);
  final GoogleTaskProvider _provider;
  final MailAccountSession _session;
  final void Function() _close;

  @override
  Future<List<TaskList>> lists() async =>
      _taskValue(await _provider.lists(_session.begin())).lists;

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async =>
      _taskValue(await _provider.pull(list, lease: _session.begin())).upserts;

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) async => _taskValue(
    await _provider.create(
      list,
      TaskFields(
        title: title,
        notes: notes == null ? null : TaskText(notes),
        due: due,
      ),
      _session.begin(),
    ),
    write: true,
  );

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) async {
    final tasks = await listTasks(list);
    final match = tasks.where((t) => t.id.value == taskId).firstOrNull;
    return _taskValue(
      await _provider.update(
        TaskId(taskId, list: list),
        TaskPatch(
          status: const TaskFieldPatch.set(TaskStatus.completed),
          completedAt: TaskFieldPatch.set(_nowTaskDateTime()),
        ),
        revision: match?.revision ?? '',
        lease: _session.begin(),
      ),
      write: true,
    );
  }

  @override
  Future<void> deleteTask(TaskListId list, String taskId) async {
    final tasks = await listTasks(list);
    final match = tasks.where((t) => t.id.value == taskId).firstOrNull;
    _taskValue(
      await _provider.delete(
        TaskId(taskId, list: list),
        revision: match?.revision ?? '',
        lease: _session.begin(),
      ),
      write: true,
    );
  }

  @override
  void close() => _close();
}

final class _EwsTasksCli implements CliTasksClient {
  _EwsTasksCli(this._provider, this._session);
  final EwsTaskProvider _provider;
  final MailAccountSession _session;

  @override
  Future<List<TaskList>> lists() async =>
      _taskValue(await _provider.taskLists(_session.begin()));

  @override
  Future<List<RemoteTask>> listTasks(TaskListId list) async => _taskValue(
    await _provider.pullTasks(list, lease: _session.begin()),
  ).upserts;

  @override
  Future<RemoteTask> createTask(
    TaskListId list, {
    required String title,
    String? notes,
    TaskDateValue? due,
  }) async => _taskValue(
    await _provider.createTask(
      list,
      TaskFields(
        title: title,
        notes: notes == null ? null : TaskText(notes),
        due: due,
      ),
      operationId: 'cli-${DateTime.now().microsecondsSinceEpoch}',
      lease: _session.begin(),
    ),
    write: true,
  );

  @override
  Future<RemoteTask> completeTask(TaskListId list, String taskId) async {
    final id = TaskId(taskId, list: list);
    final existing = _taskValue(await _provider.readTask(id, _session.begin()));
    if (existing == null) throw CliException('Task not found: $taskId');
    return _taskValue(
      await _provider.updateTask(
        id,
        TaskPatch(
          status: const TaskFieldPatch.set(TaskStatus.completed),
          completedAt: TaskFieldPatch.set(_nowTaskDateTime()),
        ),
        revision: existing.revision ?? '',
        lease: _session.begin(),
      ),
      write: true,
    );
  }

  @override
  Future<void> deleteTask(TaskListId list, String taskId) async {
    final id = TaskId(taskId, list: list);
    final existing = _taskValue(await _provider.readTask(id, _session.begin()));
    if (existing == null) throw CliException('Task not found: $taskId');
    _taskValue(
      await _provider.deleteTask(
        id,
        revision: existing.revision ?? '',
        lease: _session.begin(),
      ),
      write: true,
    );
  }

  @override
  void close() => _session.dispose();
}

/// Opens a native [CliTasksClient] for CalDAV, Graph, Google, or Exchange EWS.
CliTasksClient openTasksClient(
  Account account, {
  String? refreshToken,
  Future<void> Function(String)? saveRefreshToken,
}) {
  final taskAcct = TaskAccountId(account.id, provider: account.provider);
  final mailAcct = cliMailAccountId(account);
  final secret = account.secret ?? '';

  switch (account.provider) {
    case 'caldav':
      if (secret.isEmpty) {
        throw const CliException('The CalDAV account has no saved password.');
      }
      final client = createNativeCalDavClient();
      final provider = CalDavTaskProvider(
        account: taskAcct,
        settings: CalDavConnectionSettings(
          profile: CalDavServerProfile.generic,
          discoveryUrl: Uri.parse(account.url),
          username: account.login,
        ),
        client: client,
        appPassword: () async => secret,
      );
      return _CalDavTasksCli(provider, client.close);

    case 'ews':
      if (secret.isEmpty) {
        throw const CliException('The Exchange account has no saved password.');
      }
      final session = MailAccountSession(mailAcct);
      final ref = MailCredentialReference(account: mailAcct, key: 'cli-tasks');
      final provider = createEwsTaskReader(
        account: taskAcct,
        configuration: cliEwsConfiguration(
          account,
          mailAccount: mailAcct,
          credential: ref,
        ),
        credentialStore: _InlineSecretStore(ref, secret),
      );
      return _EwsTasksCli(provider, session);

    case 'graph':
      if (refreshToken == null || refreshToken.isEmpty) {
        throw const CliException(
          'Graph account has no saved refresh token. Run "accounts add" again.',
        );
      }
      final session = MailAccountSession(mailAcct);
      final tokens = restoreTasksCloud(
        configuration: MailOAuthConfiguration(
          service: MailCloudService.microsoft365,
          clientId: account.record['client'] as String? ?? '',
          tasksOnly: account.record['tasksOnly'] != false,
        ),
        account: mailAcct,
        refreshToken: refreshToken,
        saveRefreshToken: saveRefreshToken ?? (_) async {},
      );
      final transport = NativeGraphTaskHttpTransport();
      final provider = GraphTaskProvider(
        account: taskAcct,
        transport: transport,
        tokens: _GraphTokenAdapter(tokens, session),
      );
      return _GraphTasksCli(provider, () {
        transport.close();
        tokens.dispose();
        session.dispose();
      });

    case 'google':
      if (refreshToken == null || refreshToken.isEmpty) {
        throw const CliException(
          'Google account has no saved refresh token. Run "accounts add" again.',
        );
      }
      final session = MailAccountSession(mailAcct);
      final tokens = restoreTasksCloud(
        configuration: MailOAuthConfiguration(
          service: MailCloudService.gmail,
          clientId: account.record['client'] as String? ?? '',
          clientSecret: account.record['googleDesktopSecret'] as String?,
          tasksOnly: account.record['tasksOnly'] != false,
          googleTaskWrites: account.record['writes'] == true,
        ),
        account: mailAcct,
        refreshToken: refreshToken,
        saveRefreshToken: saveRefreshToken ?? (_) async {},
      );
      final provider = createGoogleTaskReader(
        account: taskAcct,
        mailAccount: mailAcct,
        tokens: tokens,
        enableWrites: account.record['writes'] == true,
      );
      return _GoogleTasksCli(provider, session, () {
        tokens.dispose();
        session.dispose();
      });

    default:
      throw CliException('${account.provider} accounts have no tasks service.');
  }
}

/// Opens a native [EwsNotesProvider] for an Exchange EWS / ActiveSync account.
CliNotesConnection openNotesClient(Account account) {
  if (account.provider != 'ews') {
    throw CliException('${account.provider} accounts have no notes service.');
  }
  final secret = account.secret ?? '';
  if (secret.isEmpty) {
    throw const CliException('The Exchange account has no saved password.');
  }
  final mailAcct = cliMailAccountId(account);
  final taskAcct = TaskAccountId(account.id, provider: account.provider);
  final session = MailAccountSession(mailAcct);
  final ref = MailCredentialReference(account: mailAcct, key: 'cli-notes');
  final provider = createEwsNotesProvider(
    account: taskAcct,
    configuration: cliEwsConfiguration(
      account,
      mailAccount: mailAcct,
      credential: ref,
    ),
    credentialStore: _InlineSecretStore(ref, secret),
  );
  return (provider: provider, session: session, close: session.dispose);
}
