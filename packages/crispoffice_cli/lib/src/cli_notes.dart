part of 'cli.dart';

T _notesValue<T>(TaskResult<T> result, {bool write = false}) {
  switch (result) {
    case TaskSuccess(:final value):
      return value;
    case TaskFailure(:final problem):
      final msg = switch (problem.code) {
        TaskProblemCode.authenticationRequired =>
          'The server rejected the sign-in.',
        TaskProblemCode.permissionDenied => 'The server denied access.',
        TaskProblemCode.unavailable => 'The server could not be reached.',
        TaskProblemCode.unsupported =>
          'This account does not support Exchange Notes.',
        final code => 'Notes operation failed (${code.name}).',
      };
      throw CliException(
        write && problem.mutationMayHaveOccurred != false
            ? '$msg The change may still have been applied.'
            : msg,
      );
  }
}

Future<T> _withNotes<T>(
  _Context context,
  String? accountQuery,
  Future<T> Function(EwsNotesProvider provider, MailAccountSession session)
  action,
) async {
  final catalog = await context.catalog;
  final account = await catalog.findForService(accountQuery, 'mail');
  final conn = context.connectNotes(account);
  try {
    return await action(conn.provider, conn.session);
  } finally {
    conn.close();
  }
}

Future<EwsNotebook> _resolveNotebook(
  EwsNotesProvider provider,
  MailAccountSession session,
  String? query,
) async {
  final books = _notesValue(await provider.notebooks(session.begin()));
  if (books.isEmpty) throw const CliException('No notebooks found.');
  if (query == null || query.trim().isEmpty) return books.first;
  final wanted = query.trim().toLowerCase();
  return books
          .where(
            (b) =>
                b.id.value == query ||
                b.id.value.toLowerCase() == wanted ||
                b.name.toLowerCase() == wanted,
          )
          .firstOrNull ??
      (throw CliException('No notebook matches "$query".'));
}

Map<String, Object?> _noteJson(EwsNote note) => {
  'id': note.id,
  'subject': note.subject,
  'body': note.body,
  'categories': note.categories,
  'lastModified': ?note.lastModified?.toUtc().toIso8601String(),
};

final class _NotesNotebooks extends _Command {
  _NotesNotebooks(super.context) {
    argParser.addOption('account', help: 'Account ID, label, or login.');
  }
  @override
  final name = 'notebooks';
  @override
  final description = 'List Exchange notebooks.';

  @override
  Future<void> run() => _withNotes(context, option('account'), (
    provider,
    session,
  ) async {
    final books = _notesValue(await provider.notebooks(session.begin()));
    if (asJson) {
      return context.json([
        for (final b in books) {'id': b.id.value, 'name': b.name},
      ]);
    }
    for (final b in books) {
      context.out.writeln('${b.name}  [${b.id.value}]');
    }
  });
}

final class _NotesList extends _Command {
  _NotesList(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('notebook', help: 'Notebook name or ID.');
  }
  @override
  final name = 'list';
  @override
  final description = 'List notes in a notebook.';

  @override
  Future<void> run() => _withNotes(context, option('account'), (
    provider,
    session,
  ) async {
    final book = await _resolveNotebook(provider, session, option('notebook'));
    final notes = _notesValue(
      await provider.readNotes(book.id, session.begin()),
    );
    if (asJson) {
      return context.json([for (final n in notes) _noteJson(n)]);
    }
    if (notes.isEmpty) {
      context.out.writeln('No notes in "${book.name}".');
      return;
    }
    for (final n in notes) {
      context.out.writeln('${n.subject}  [${n.id}]');
    }
  });
}

final class _NotesRead extends _Command {
  _NotesRead(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('notebook', help: 'Notebook name or ID.');
  }
  @override
  final name = 'read';
  @override
  final description = 'Read one note by ID.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one note ID.');
    await _withNotes(context, option('account'), (provider, session) async {
      final book = await _resolveNotebook(provider, session, option('notebook'));
      final notes = _notesValue(
        await provider.readNotes(book.id, session.begin()),
      );
      final note =
          notes.where((n) => n.id == rest.single).firstOrNull ??
          (throw CliException('No note matches "${rest.single}".'));
      if (asJson) return context.json(_noteJson(note));
      context.out
        ..writeln('Subject: ${note.subject}')
        ..writeln()
        ..writeln(note.body);
    });
  }
}

final class _NotesAdd extends _Command {
  _NotesAdd(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('notebook', help: 'Notebook name or ID.')
      ..addOption('subject', mandatory: true, help: 'Note subject.')
      ..addOption('body', defaultsTo: '', help: 'Note body text.');
  }
  @override
  final name = 'add';
  @override
  final description = 'Create a new Exchange note.';

  @override
  Future<void> run() => _withNotes(context, option('account'), (
    provider,
    session,
  ) async {
    final book = await _resolveNotebook(provider, session, option('notebook'));
    final id = _notesValue(
      await provider.createNote(
        book.id,
        subject: option('subject')!.trim(),
        body: option('body') ?? '',
        lease: session.begin(),
      ),
      write: true,
    );
    if (asJson) return context.json({'id': ?id, 'subject': option('subject')});
    context.out.writeln('Created note "${option('subject')}" [${id ?? ''}]');
  });
}

final class _NotesDelete extends _Command {
  _NotesDelete(super.context) {
    argParser
      ..addOption('account', help: 'Account ID, label, or login.')
      ..addOption('notebook', help: 'Notebook name or ID.');
  }
  @override
  final name = 'delete';
  @override
  final description = 'Delete a note by ID.';

  @override
  Future<void> run() async {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Pass one note ID.');
    await _withNotes(context, option('account'), (provider, session) async {
      final book = await _resolveNotebook(provider, session, option('notebook'));
      _notesValue(
        await provider.deleteNote(
          book.id,
          id: rest.single,
          lease: session.begin(),
        ),
        write: true,
      );
      if (asJson) return context.json({'deleted': rest.single});
      context.out.writeln('Deleted note ${rest.single}.');
    });
  }
}
