part of 'cli.dart';

Future<T> _withTasks<T>(
  _Context context,
  String? accountQuery,
  Future<T> Function(CliTasksClient client) action,
) async {
  final catalog = await context.catalog;
  final account = await catalog.findForService(accountQuery, 'tasks');
  final refresh = await catalog.refreshToken(account);
  final client = context.connectTasks(
    account,
    refreshToken: refresh,
    saveRefreshToken: (tok) => catalog.setRefreshToken(account, tok),
  );
  try {
    return await action(client);
  } finally {
    client.close();
  }
}

Future<TaskList> _resolveTaskList(CliTasksClient client, String? query) async {
  final all = await client.lists();
  if (all.isEmpty) throw const CliException('No task lists found.');
  if (query == null || query.trim().isEmpty) return all.first;
  final wanted = query.trim().toLowerCase();
  return all
          .where(
            (l) =>
                l.id.value == query ||
                l.id.value.toLowerCase() == wanted ||
                l.name.toLowerCase() == wanted,
          )
          .firstOrNull ??
      (throw CliException('No task list matches "$query".'));
}

Map<String, Object?> _taskJson(RemoteTask task) => {
  'id': task.id.value,
  'listId': task.id.list.value,
  'title': task.fields.title,
  'status': task.fields.status.name,
  if (task.fields.notes?.value case final notes? when notes.isNotEmpty)
    'notes': notes,
  if (task.fields.due case final due?) 'due': due.toString(),
};

final class _TasksLists extends _Command {
  _TasksLists(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'lists';
  @override
  final description = 'List task lists for an account.';

  @override
  Future<void> run() => _withTasks(context, option('account'), (client) async {
    final all = await client.lists();
    if (asJson) {
      return context.json([
        for (final l in all)
          {'id': l.id.value, 'name': l.name, 'readOnly': l.readOnly},
      ]);
    }
    for (final l in all) {
      context.out.writeln('${l.name}  [${l.id.value}]');
    }
  });
}

final class _TasksList extends _Command {
  _TasksList(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('list', help: 'Task list name or ID (defaults to first).');
  }
  @override
  final name = 'list';
  @override
  final description = 'List tasks in a task list.';

  @override
  Future<void> run() => _withTasks(context, option('account'), (client) async {
    final list = await _resolveTaskList(client, option('list'));
    final tasks = await client.listTasks(list.id);
    if (asJson) {
      return context.json([for (final t in tasks) _taskJson(t)]);
    }
    if (tasks.isEmpty) {
      context.out.writeln('No tasks in "${list.name}".');
      return;
    }
    for (final t in tasks) {
      final box = t.fields.status == TaskStatus.completed ? '[x]' : '[ ]';
      context.out.writeln('$box ${t.fields.title}  [${t.id.value}]');
    }
  });
}

final class _TasksAdd extends _Command {
  _TasksAdd(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('list', help: 'Task list name or ID (defaults to first).')
      ..addOption('title', mandatory: true, help: 'Task title.')
      ..addOption('notes', help: 'Optional task notes.')
      ..addOption('due', help: 'Optional due date (YYYY-MM-DD).');
  }
  @override
  final name = 'add';
  @override
  final description = 'Create a task in a task list.';

  @override
  Future<void> run() => _withTasks(context, option('account'), (client) async {
    final list = await _resolveTaskList(client, option('list'));
    TaskDateValue? due;
    if (option('due') case final raw?) {
      final parts = raw.split('-');
      if (parts.length != 3) {
        usageException('--due must be YYYY-MM-DD.');
      }
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y == null || m == null || d == null) {
        usageException('--due must be YYYY-MM-DD.');
      }
      due = TaskDate(y, m, d);
    }
    final created = await client.createTask(
      list.id,
      title: option('title')!.trim(),
      notes: option('notes'),
      due: due,
    );
    if (asJson) return context.json(_taskJson(created));
    context.out.writeln(
      'Created task "${created.fields.title}"  [${created.id.value}]',
    );
  });
}

final class _TasksDone extends _Command {
  _TasksDone(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('list', help: 'Task list name or ID (defaults to first).');
  }
  @override
  final name = 'done';
  @override
  final description = 'Mark a task completed.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one task ID.');
    await _withTasks(context, option('account'), (client) async {
      final list = await _resolveTaskList(client, option('list'));
      final updated = await client.completeTask(list.id, rest.single);
      if (asJson) return context.json(_taskJson(updated));
      context.out.writeln('Completed task "${updated.fields.title}".');
    });
  }
}

final class _TasksDelete extends _Command {
  _TasksDelete(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('list', help: 'Task list name or ID (defaults to first).');
  }
  @override
  final name = 'delete';
  @override
  final description = 'Delete a task.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one task ID.');
    await _withTasks(context, option('account'), (client) async {
      final list = await _resolveTaskList(client, option('list'));
      await client.deleteTask(list.id, rest.single);
      if (asJson) return context.json({'deleted': rest.single});
      context.out.writeln('Deleted task ${rest.single}.');
    });
  }
}
