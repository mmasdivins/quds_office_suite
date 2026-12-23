import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_tasks_core/quds_tasks_core.dart';

/// One Exchange Notes folder (default Notes folder or user-created notebook).
typedef EwsNotebook = ({TaskListId id, String name});

/// One Exchange StickyNote item synced via ActiveSync or EWS.
typedef EwsNote = ({
  String id,
  String subject,
  String body,
  List<String> categories,
  DateTime? lastModified,
});

/// Exchange Notes reader/writer shared across ActiveSync and EWS.
abstract interface class EwsNotesProvider {
  TaskAccountId get account;

  Future<TaskResult<List<EwsNotebook>>> notebooks(MailOperationLease lease);

  Future<TaskResult<List<EwsNote>>> readNotes(
    TaskListId notebook,
    MailOperationLease lease,
  );

  Future<TaskResult<String?>> createNote(
    TaskListId notebook, {
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  });

  Future<TaskResult<TaskUnit>> updateNote(
    TaskListId notebook, {
    required String id,
    required String subject,
    required String body,
    List<String> categories = const [],
    required MailOperationLease lease,
  });

  Future<TaskResult<TaskUnit>> deleteNote(
    TaskListId notebook, {
    required String id,
    required MailOperationLease lease,
  });
}
