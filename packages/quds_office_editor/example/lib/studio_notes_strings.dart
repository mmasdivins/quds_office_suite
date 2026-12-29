import 'studio_strings.dart';

extension StudioNotesStrings on StudioStrings {
  String _notesText(String en, String de, String ar) => switch (language) {
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
    StudioLanguage.en => en,
  };

  String get notesTitle => _notesText('Notes', 'Notizen', 'الملاحظات');
  String get notesNew => _notesText('New note', 'Neue Notiz', 'ملاحظة جديدة');
  String get notesEdit => _notesText('Edit', 'Bearbeiten', 'تعديل');
  String get notesDelete => _notesText('Delete', 'Löschen', 'حذف');
  String get notesSave => _notesText('Save', 'Speichern', 'حفظ');
  String get notesRefresh => _notesText('Refresh', 'Aktualisieren', 'تحديث');
  String get notesAccounts => _notesText('Accounts', 'Konten', 'الحسابات');
  String get notesNotebooks =>
      _notesText('Notebooks', 'Notizbücher', 'دفاتر الملاحظات');
  String get notesAllCategories =>
      _notesText('All categories', 'Alle Kategorien', 'كل الفئات');
  String get notesSearchHint => _notesText(
    'Search notes…',
    'Notizen durchsuchen…',
    'البحث في الملاحظات…',
  );
  String get notesSubject => _notesText('Title', 'Titel', 'العنوان');
  String get notesBody => _notesText('Note', 'Notiz', 'الملاحظة');
  String get notesCategories => _notesText(
    'Categories (comma-separated)',
    'Kategorien (kommagetrennt)',
    'الفئات (مفصولة بفاصلة)',
  );
  String get notesEmpty => _notesText(
    'No notes in this notebook yet.',
    'Noch keine Notizen in diesem Notizbuch.',
    'لا توجد ملاحظات في دفتر الملاحظات هذا بعد.',
  );
  String get notesSelectPrompt => _notesText(
    'Select a note to read or edit.',
    'Wählen Sie eine Notiz zum Lesen oder Bearbeiten.',
    'اختر ملاحظة لقراءتها أو تعديلها.',
  );
  String get notesNoAccount => _notesText(
    'Connect an Exchange account to view and edit synced notes.',
    'Verbinden Sie ein Exchange-Konto, um synchronisierte Notizen anzuzeigen und zu bearbeiten.',
    'قم بتوصيل حساب Exchange لعرض الملاحظات المتزامنة وتعديلها.',
  );
  String get notesConnectAction => _notesText(
    'Manage connections',
    'Verbindungen verwalten',
    'إدارة الاتصالات',
  );
  String get notesLoadFailed => _notesText(
    'Notes could not load.',
    'Notizen konnten nicht geladen werden.',
    'تعذر تحميل الملاحظات.',
  );
  String get notesSaveFailed => _notesText(
    'Could not save note.',
    'Notiz konnte nicht gespeichert werden.',
    'تعذر حفظ الملاحظة.',
  );
  String get notesDeleteFailed => _notesText(
    'Could not delete note.',
    'Notiz konnte nicht gelöscht werden.',
    'تعذر حذف الملاحظة.',
  );
  String notesDeleteConfirm(String subject) => _notesText(
    'Delete note "$subject"?',
    'Notiz „$subject“ löschen?',
    'حذف الملاحظة "$subject"؟',
  );
}
