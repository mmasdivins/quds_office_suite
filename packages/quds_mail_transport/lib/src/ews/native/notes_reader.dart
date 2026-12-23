part of 'provider.dart';

/// Exchange EWS Notes reader/writer backed by IPF.StickyNote folders and
/// IPM.StickyNote items.
final class NativeEwsNotesReader implements EwsNotesProvider {
  NativeEwsNotesReader({required this.account, required this.connection});

  @override
  final TaskAccountId account;
  final NativeMailEwsProvider connection;
  final _changeKeys = <String, String>{};

  EwsSoap get _soap => connection._soap;

  static TaskResult<T> _toTask<T>(MailResult<T> result) => switch (result) {
    MailSuccess(:final value) => TaskSuccess(value),
    MailFailure(:final problem) => TaskFailure(
      TaskProblem(switch (problem.code) {
        MailProblemCode.authenticationRequired =>
          TaskProblemCode.authenticationRequired,
        MailProblemCode.permissionDenied => TaskProblemCode.permissionDenied,
        MailProblemCode.invalidInput => TaskProblemCode.invalidInput,
        MailProblemCode.cancelled => TaskProblemCode.cancelled,
        MailProblemCode.staleOperation => TaskProblemCode.staleOperation,
        MailProblemCode.conflict => TaskProblemCode.conflict,
        MailProblemCode.quotaExceeded => TaskProblemCode.quotaExceeded,
        MailProblemCode.unsupported => TaskProblemCode.unsupported,
        MailProblemCode.unavailable => TaskProblemCode.unavailable,
        _ => TaskProblemCode.providerFailure,
      }, mutationMayHaveOccurred: problem.mutationMayHaveOccurred),
    ),
  };

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(
    MailOperationLease lease,
  ) async => _toTask(
    await connection._run(lease, (client, operation) async {
      final seen = <String>{};
      final result = <EwsNotebook>[];
      try {
        final primaryXml = await operation.post(
          client,
          'GetFolder',
          _soap.getNotesFolder(),
        );
        for (final folder in _soap.folders(primaryXml, 'GetFolder').folders) {
          if (seen.add(folder.id)) {
            result.add((
              id: TaskListId(folder.id, account: account),
              name: folder.displayName,
            ));
          }
        }
      } on EwsException {
        // Fall through to FindFolder if default notes folder is unavailable.
      }
      final found = await connection._findFolders(
        client,
        operation,
        folderClass: 'IPF.StickyNote',
      );
      for (final folder in found) {
        if (seen.add(folder.id)) {
          result.add((
            id: TaskListId(folder.id, account: account),
            name: folder.displayName,
          ));
        }
      }
      return List.unmodifiable(result);
    }),
  );

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) async {
    if (notebook.account != account || notebook.value.isEmpty) {
      return const TaskFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    return _toTask(
      await connection._run(lease, (client, operation) async {
        final ids = <String>[];
        final seen = <String>{};
        var offset = 0;
        final limit = connection.limits.maxPageSize.clamp(1, 100);
        while (true) {
          final xml = await operation.post(
            client,
            'FindItem',
            _soap.findNoteIds(notebook.value, offset: offset, limit: limit),
          );
          final page = _soap.noteIdPage(xml);
          for (final item in page.items) {
            if (seen.add(item.id)) {
              ids.add(item.id);
              _changeKeys[item.id] = item.changeKey;
            }
          }
          if (page.lastPage || ids.length >= 2000) break;
          final next = page.nextOffset;
          if (next == null || next <= offset) break;
          offset = next;
        }
        if (ids.isEmpty) return const <EwsNote>[];
        final notes = <EwsNote>[];
        for (var i = 0; i < ids.length; i += limit) {
          final batch = ids.sublist(i, math.min(i + limit, ids.length));
          final xml = await operation.post(
            client,
            'GetItem',
            _soap.getNotes(batch),
          );
          notes.addAll(_soap.noteItems(xml, changeKeys: _changeKeys));
        }
        return List.unmodifiable(notes);
      }),
    );
  }

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async {
    if (notebook.account != account ||
        notebook.value.isEmpty ||
        subject.trim().isEmpty) {
      return const TaskFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    return _toTask(
      await connection._run(lease, (client, operation) async {
        final xml = await operation.post(
          client,
          'CreateItem',
          _soap.createNote(
            notebook.value,
            subject: subject,
            body: body,
            categories: categories,
          ),
          mutation: true,
        );
        return _soap.createdNoteId(xml);
      }),
    );
  }

  @override
  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async {
    if (notebook.account != account ||
        notebook.value.isEmpty ||
        id.isEmpty ||
        subject.trim().isEmpty) {
      return const TaskFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    return _toTask(
      await connection._run(lease, (client, operation) async {
        var changeKey = _changeKeys[id];
        if (changeKey == null || changeKey.isEmpty) {
          final xml = await operation.post(
            client,
            'GetItem',
            _soap.getNotes([id]),
          );
          _soap.noteItems(xml, changeKeys: _changeKeys);
          changeKey = _changeKeys[id];
        }
        if (changeKey == null || changeKey.isEmpty) {
          throw const EwsException(MailProblemCode.conflict);
        }
        final xml = await operation.post(
          client,
          'UpdateItem',
          _soap.updateNote(
            id,
            changeKey,
            subject: subject,
            body: body,
            categories: categories,
          ),
          mutation: true,
        );
        _soap.mutation(xml, 'UpdateItem');
        _changeKeys.remove(id);
        return TaskUnit.value;
      }),
    );
  }

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) async {
    if (notebook.account != account || notebook.value.isEmpty || id.isEmpty) {
      return const TaskFailure(TaskProblem(TaskProblemCode.invalidInput));
    }
    return _toTask(
      await connection._run(lease, (client, operation) async {
        var changeKey = _changeKeys[id];
        if (changeKey == null || changeKey.isEmpty) {
          final xml = await operation.post(
            client,
            'GetItem',
            _soap.getNotes([id]),
          );
          _soap.noteItems(xml, changeKeys: _changeKeys);
          changeKey = _changeKeys[id];
        }
        if (changeKey == null || changeKey.isEmpty) {
          throw const EwsException(MailProblemCode.conflict);
        }
        final xml = await operation.post(
          client,
          'DeleteItem',
          _soap.deleteItem(id, changeKey),
          mutation: true,
        );
        _soap.mutation(xml, 'DeleteItem');
        _changeKeys.remove(id);
        return TaskUnit.value;
      }),
    );
  }
}
