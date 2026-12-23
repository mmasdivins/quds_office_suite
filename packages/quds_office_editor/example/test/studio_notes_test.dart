import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_office_studio/credentials/secure_storage_service.dart';
import 'package:quds_office_studio/studio_credential_storage.dart';
import 'package:quds_office_studio/studio_mail_draft_store.dart';
import 'package:quds_office_studio/studio_notes.dart';
import 'package:quds_office_studio/studio_organizer_exchange.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _FakeNotesProvider implements EwsNotesProvider {
  _FakeNotesProvider(this.account);

  @override
  final TaskAccountId account;
  late final TaskListId _notebook = TaskListId('notes-1', account: account);
  final List<EwsNote> items = [
    (
      id: 'n-1',
      subject: 'Meeting Notes',
      body: 'Discuss Q4 roadmap and ActiveSync rollout.',
      categories: ['Work'],
      lastModified: DateTime.utc(2026, 12, 20, 8),
    ),
  ];
  int _nextId = 2;

  @override
  Future<TaskResult<List<EwsNotebook>>> notebooks(
    MailOperationLease lease,
  ) async => TaskSuccess([(id: _notebook, name: 'Notes')]);

  @override
  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  ) async => TaskSuccess(List.unmodifiable(items));

  @override
  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  }) async {
    final id = 'n-${_nextId++}';
    items.add((
      id: id,
      subject: subject,
      body: body,
      categories: List.unmodifiable(categories),
      lastModified: DateTime.utc(2026, 12, 20, 9),
    ));
    return TaskSuccess(id);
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
    final index = items.indexWhere((n) => n.id == id);
    if (index < 0) {
      return const TaskFailure(TaskProblem(TaskProblemCode.conflict));
    }
    items[index] = (
      id: id,
      subject: subject,
      body: body,
      categories: List.unmodifiable(categories),
      lastModified: DateTime.utc(2026, 12, 20, 10),
    );
    return const TaskSuccess(TaskUnit.value);
  }

  @override
  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  }) async {
    items.removeWhere((n) => n.id == id);
    return const TaskSuccess(TaskUnit.value);
  }
}

void main() {
  testWidgets(
    'StudioNotesPage lists, searches, creates, edits, and deletes Exchange notes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final storage = StudioCredentialStorage(
        systemStorageFactory: () async => InMemorySecureStorage(),
      );
      addTearDown(storage.dispose);

      final identity = StudioMailDraftAccount(
        provider: 'ews',
        endpoint: 'https://mail.example.test/Microsoft-Server-ActiveSync',
        login: 'reader',
        sender: 'reader@example.test',
      );
      final unregister = registerStudioOrganizerExchange(
        StudioOrganizerExchangeRoute(
          identity,
          'reader',
          '',
          MailEwsAuthentication.basic,
          () async => 'secret',
        ),
      );
      addTearDown(unregister);

      late _FakeNotesProvider provider;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudioNotesPage(
              chromeBuilder: (_) => const SizedBox(height: 32),
              openConnections: () {},
              credentialStorage: storage,
              providerFactory: (account, configuration, credentials) =>
                  provider = _FakeNotesProvider(account),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Existing note is loaded and selected.
      expect(find.text('Meeting Notes'), findsWidgets);
      expect(
        find.text('Discuss Q4 roadmap and ActiveSync rollout.'),
        findsWidgets,
      );

      // Create a new note.
      await tester.tap(find.byKey(const ValueKey('studio-notes-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('studio-note-subject-input')),
        'Release Checklist',
      );
      await tester.enterText(
        find.byKey(const ValueKey('studio-note-categories-input')),
        'Release, QA',
      );
      await tester.enterText(
        find.byKey(const ValueKey('studio-note-body-input')),
        'Verify Windows, macOS, Linux, Android, iOS.',
      );
      await tester.tap(find.byKey(const ValueKey('studio-note-save')));
      await tester.pumpAndSettle();
      expect(provider.items, hasLength(2));
      expect(find.text('Release Checklist'), findsWidgets);

      // Search filters the list.
      await tester.enterText(
        find.byKey(const ValueKey('studio-notes-search')),
        'Checklist',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-note-row-n-1')), findsNothing);
      expect(find.byKey(const ValueKey('studio-note-row-n-2')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('studio-notes-search')),
        '',
      );
      await tester.pump();

      // Edit the newly created note.
      await tester.tap(find.byKey(const ValueKey('studio-note-edit')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('studio-note-body-input')),
        'All five platforms verified.',
      );
      await tester.tap(find.byKey(const ValueKey('studio-note-save')));
      await tester.pumpAndSettle();
      expect(find.text('All five platforms verified.'), findsWidgets);

      // Delete the note with confirmation.
      await tester.tap(find.byKey(const ValueKey('studio-note-delete')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('studio-note-delete-confirm')),
      );
      await tester.pumpAndSettle();
      expect(provider.items, hasLength(1));
      expect(find.text('Release Checklist'), findsNothing);
    },
  );
}
