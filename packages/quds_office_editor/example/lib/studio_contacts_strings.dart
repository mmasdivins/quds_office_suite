import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'studio_strings.dart';

extension StudioContactsStrings on StudioStrings {
  String _text(String en, String de, String ar) => switch (language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  String get contactsTitle => _text('Contacts', 'Kontakte', 'جهات الاتصال');
  String get contactsNew =>
      _text('New contact', 'Neuer Kontakt', 'جهة اتصال جديدة');
  String get contactsEdit =>
      _text('Edit contact', 'Kontakt bearbeiten', 'تعديل جهة الاتصال');
  String get contactsRefresh => _text('Refresh', 'Aktualisieren', 'تحديث');
  String get contactsAccounts => _text('Accounts', 'Konten', 'الحسابات');
  String get contactsConnections =>
      _text('Connections', 'Verbindungen', 'الاتصالات');
  String get contactsLoading =>
      _text('Loading contacts', 'Kontakte werden geladen', 'جارٍ تحميل الجهات');
  String get contactsSearch =>
      _text('Search contacts', 'Kontakte durchsuchen', 'البحث في الجهات');
  String get contactsClearSearch =>
      _text('Clear search', 'Suche leeren', 'مسح البحث');
  String contactsSearchDirectory(String query) => _text(
    'Search the organization directory for “$query”',
    'Im Adressbuch der Organisation nach „$query“ suchen',
    'البحث في دليل المؤسسة عن «$query»',
  );
  String get contactsDirectory => _text(
    'Organization directory',
    'Adressbuch der Organisation',
    'دليل المؤسسة',
  );
  String get contactsDirectoryEmpty => _text(
    'No matches in the organization directory.',
    'Keine Treffer im Adressbuch der Organisation.',
    'لا توجد نتائج في دليل المؤسسة.',
  );
  String get contactsDirectoryFailed => _text(
    'The organization directory could not be searched.',
    'Das Adressbuch der Organisation konnte nicht durchsucht werden.',
    'تعذّر البحث في دليل المؤسسة.',
  );
  String get contactsEmpty =>
      _text('No contacts yet.', 'Noch keine Kontakte.', 'لا توجد جهات بعد.');
  String get contactsNoMatch => _text(
    'No contact matches the search.',
    'Kein Kontakt passt zur Suche.',
    'لا توجد جهة اتصال مطابقة.',
  );
  String get contactsNoAccount => _text(
    'Contacts are available for Exchange accounts. Open Mail to sign in, or add an account under Connections.',
    'Kontakte gibt es für Exchange-Konten. Melden Sie sich in Mail an oder fügen Sie unter Verbindungen ein Konto hinzu.',
    'تتوفر جهات الاتصال لحسابات Exchange. سجّل الدخول في البريد أو أضف حسابًا ضمن الاتصالات.',
  );
  String get contactsLoadFailed => _text(
    'Contacts could not be loaded.',
    'Die Kontakte konnten nicht geladen werden.',
    'تعذّر تحميل جهات الاتصال.',
  );
  String get contactsSignIn => _text(
    'Sign in to this account again in Mail or under Connections.',
    'Melden Sie sich in Mail oder unter Verbindungen erneut bei diesem Konto an.',
    'سجّل الدخول إلى هذا الحساب مجددًا في البريد أو ضمن الاتصالات.',
  );
  String get contactsWriteMail =>
      _text('Write mail', 'Mail schreiben', 'كتابة رسالة');
  String get contactsAdd =>
      _text('Add to contacts', 'Zu Kontakten hinzufügen', 'إضافة إلى الجهات');
  String get contactsChange => _text('Edit', 'Bearbeiten', 'تعديل');
  String get contactsDelete => _text('Delete', 'Löschen', 'حذف');
  String contactsDeleteQuestion(String name) => _text(
    'Delete “$name”? The contact moves to Deleted Items.',
    '„$name“ löschen? Der Kontakt wird in „Gelöschte Elemente“ verschoben.',
    'حذف «$name»؟ ستُنقل جهة الاتصال إلى العناصر المحذوفة.',
  );
  String get contactsCancel => _text('Cancel', 'Abbrechen', 'إلغاء');
  String get contactsClose => _text('Close', 'Schließen', 'إغلاق');
  String get contactsSave => _text('Save', 'Speichern', 'حفظ');
  String get contactsNameRequired => _text(
    'Enter a name, a company, or an e-mail address.',
    'Geben Sie einen Namen, eine Firma oder eine E-Mail-Adresse ein.',
    'أدخل اسمًا أو شركة أو عنوان بريد.',
  );
  String get contactsInvalidEmail => _text(
    'This is not a valid e-mail address.',
    'Das ist keine gültige E-Mail-Adresse.',
    'عنوان البريد غير صالح.',
  );
  String get contactsConflict => _text(
    'This contact was changed or deleted elsewhere. Refresh and try again.',
    'Dieser Kontakt wurde anderswo geändert oder gelöscht. Aktualisieren Sie und versuchen Sie es erneut.',
    'تغيّرت جهة الاتصال أو حُذفت في مكان آخر. حدّث ثم حاول مجددًا.',
  );
  String get contactsUncertain => _text(
    'The server did not confirm the change. Refresh to see whether it was saved.',
    'Der Server hat die Änderung nicht bestätigt. Aktualisieren Sie, um zu sehen, ob sie gespeichert wurde.',
    'لم يؤكد الخادم التغيير. حدّث لمعرفة ما إذا كان قد حُفظ.',
  );
  String get contactsDenied => _text(
    'You do not have permission for this.',
    'Dafür fehlt die Berechtigung.',
    'ليست لديك صلاحية لذلك.',
  );
  String get contactsSaveFailed => _text(
    'The contact could not be saved.',
    'Der Kontakt konnte nicht gespeichert werden.',
    'تعذّر حفظ جهة الاتصال.',
  );

  String contactsField(EwsContactField field) => switch (field) {
    EwsContactField.fileAs => _text('File as', 'Speichern unter', 'حفظ باسم'),
    EwsContactField.displayName => _text(
      'Display name',
      'Anzeigename',
      'الاسم المعروض',
    ),
    EwsContactField.givenName => _text('First name', 'Vorname', 'الاسم الأول'),
    EwsContactField.surname => _text('Last name', 'Nachname', 'اسم العائلة'),
    EwsContactField.company => _text('Company', 'Firma', 'الشركة'),
    EwsContactField.jobTitle => _text('Job title', 'Position', 'الوظيفة'),
    EwsContactField.email1 => _text('E-mail', 'E-Mail', 'البريد'),
    EwsContactField.email2 => _text('E-mail 2', 'E-Mail 2', 'البريد 2'),
    EwsContactField.email3 => _text('E-mail 3', 'E-Mail 3', 'البريد 3'),
    EwsContactField.businessPhone => _text(
      'Business phone',
      'Telefon (geschäftlich)',
      'هاتف العمل',
    ),
    EwsContactField.mobilePhone => _text('Mobile', 'Mobil', 'الجوال'),
    EwsContactField.homePhone => _text(
      'Home phone',
      'Telefon (privat)',
      'هاتف المنزل',
    ),
  };
}
