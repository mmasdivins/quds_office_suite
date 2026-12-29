/// German and Arabic for the texts of Tasks and Calendar, by their English.
/// `{}` stands for a number, date or name.
const studioProductivityTexts = <String, (String, String)>{
  // The commands of Mail, Calendar, Tasks and Contacts
  'Previous commands': ('Vorherige Befehle', 'الأوامر السابقة'),
  'More commands': ('Weitere Befehle', 'المزيد من الأوامر'),
  'Explanation': ('Erklärung', 'شرح'),
  'All commands': ('Alle Befehle', 'كل الأوامر'),

  // Export of what a view shows
  'Save up to {} entries from {}.': (
    'Bis zu {} Einträge aus {} speichern.',
    'حفظ ما يصل إلى {} من العناصر من {}.',
  ),
  'the currently displayed task list and filter': (
    'der angezeigten Aufgabenliste mit ihrem Filter',
    'قائمة المهام المعروضة وعامل التصفية',
  ),
  'the currently displayed calendars and date range': (
    'den angezeigten Kalendern und ihrem Zeitraum',
    'التقويمات المعروضة والنطاق الزمني',
  ),
  'the loaded headers in this mailbox view': (
    'den geladenen Kopfzeilen dieser Postfachansicht',
    'الترويسات المحمّلة في عرض صندوق البريد هذا',
  ),
  'the loaded headers in this mailbox': (
    'den geladenen Kopfzeilen dieses Postfachs',
    'الترويسات المحمّلة في صندوق البريد هذا',
  ),
  'The JSON file contains subjects or titles and selected display fields. A client that opens the file can read and share those fields.': (
    'Die JSON-Datei enthält Betreffzeilen oder Titel und ausgewählte Anzeigefelder. Ein Programm, das die Datei öffnet, kann diese Felder lesen und weitergeben.',
    'يحتوي ملف JSON على المواضيع أو العناوين وحقول عرض محددة. يمكن لأي برنامج يفتح الملف قراءة هذه الحقول ومشاركتها.',
  ),
  'The snapshot could not be saved. Choose a new file.': (
    'Die Daten konnten nicht gespeichert werden. Wählen Sie eine andere Datei.',
    'تعذّر حفظ اللقطة. اختر ملفًا آخر.',
  ),
  'Choose file': ('Datei auswählen', 'اختيار ملف'),

  // Tasks
  'Due {}': ('Fällig am {}', 'تاريخ الاستحقاق: {}'),
  'Not started': ('Nicht begonnen', 'لم تبدأ'),
  'In progress': ('In Bearbeitung', 'قيد التنفيذ'),
  'Waiting on others': ('Wartet auf andere', 'بانتظار الآخرين'),
  'Deferred': ('Zurückgestellt', 'مؤجلة'),
  'Cancelled': ('Abgebrochen', 'ملغاة'),
  'Reopen': ('Wieder öffnen', 'إعادة فتح'),
  'Complete': ('Erledigen', 'إكمال'),
  'Delete': ('Löschen', 'حذف'),
  'Delete task': ('Aufgabe löschen', 'حذف المهمة'),
  'Delete task?': ('Aufgabe löschen?', 'حذف المهمة؟'),
  'Deleted task': ('Gelöschte Aufgabe', 'مهمة محذوفة'),
  'Deletion pending': ('Löschen steht aus', 'الحذف معلّق'),
  'Pending sync': ('Synchronisierung steht aus', 'بانتظار المزامنة'),
  'Checking if the server accepted this change': (
    'Es wird geprüft, ob der Server diese Änderung übernommen hat',
    'جارٍ التحقق من قبول الخادم لهذا التغيير',
  ),
  'Assigned in Google Docs or Chat': (
    'In Google Docs oder Chat zugewiesen',
    'مُسندة في Google Docs أو Chat',
  ),
  'Keep my changes': ('Meine Änderungen behalten', 'الاحتفاظ بتغييراتي'),
  'Use server version': (
    'Version des Servers verwenden',
    'استخدام نسخة الخادم',
  ),
  'Close': ('Schließen', 'إغلاق'),
  'Tasks could not complete the operation.': (
    'Der Vorgang konnte in Aufgaben nicht abgeschlossen werden.',
    'تعذّر على المهام إكمال العملية.',
  ),
  'More changes are waiting to sync.': (
    'Weitere Änderungen warten auf die Synchronisierung.',
    'هناك تغييرات أخرى بانتظار المزامنة.',
  ),
  'Credential storage changed. Connect the task account again.': (
    'Der Speicher für Anmeldedaten wurde gewechselt. Verbinden Sie das Aufgabenkonto erneut.',
    'تغيّر مخزن بيانات الاعتماد. اربط حساب المهام مرة أخرى.',
  ),
  'Reconnect the task account.': (
    'Verbinden Sie das Aufgabenkonto erneut.',
    'أعد ربط حساب المهام.',
  ),
  'The service did not grant offline Tasks access.': (
    'Der Dienst hat keinen dauerhaften Zugriff auf die Aufgaben gewährt.',
    'لم تمنح الخدمة وصولاً دائمًا إلى المهام.',
  ),
  'Choose at least one service and provide its required settings.': (
    'Wählen Sie mindestens einen Dienst und geben Sie die nötigen Einstellungen an.',
    'اختر خدمة واحدة على الأقل وأدخل إعداداتها المطلوبة.',
  ),
  'Task account authorization failed.': (
    'Die Autorisierung des Aufgabenkontos ist fehlgeschlagen.',
    'فشل تفويض حساب المهام.',
  ),
  'This provider cannot apply this task change.': (
    'Dieser Anbieter kann diese Änderung nicht übernehmen.',
    'لا يستطيع هذا المزوّد تطبيق هذا التغيير.',
  ),
  'Local and server changes need review.': (
    'Lokale Änderungen und Änderungen auf dem Server müssen geprüft werden.',
    'تحتاج التغييرات المحلية وتغييرات الخادم إلى مراجعة.',
  ),
  'This list or account does not allow the operation.': (
    'Diese Liste oder dieses Konto lässt den Vorgang nicht zu.',
    'لا تسمح هذه القائمة أو هذا الحساب بالعملية.',
  ),
  'The service asked to retry later.': (
    'Der Dienst bittet um einen späteren Versuch.',
    'طلبت الخدمة إعادة المحاولة لاحقًا.',
  ),
  'The task service is unavailable.': (
    'Der Aufgabendienst ist nicht erreichbar.',
    'خدمة المهام غير متاحة.',
  ),
  'This task changed. Reopen it and try again.': (
    'Diese Aufgabe wurde geändert. Öffnen Sie sie erneut und versuchen Sie es noch einmal.',
    'تغيّرت هذه المهمة. افتحها مجددًا ثم أعد المحاولة.',
  ),
  'Approve and rename task': (
    'Genehmigen und Aufgabe umbenennen',
    'الموافقة وإعادة تسمية المهمة',
  ),
  'Approve and reopen task': (
    'Genehmigen und Aufgabe wieder öffnen',
    'الموافقة وإعادة فتح المهمة',
  ),
  'Approve and complete task': (
    'Genehmigen und Aufgabe erledigen',
    'الموافقة وإكمال المهمة',
  ),
  'Approve and delete task': (
    'Genehmigen und Aufgabe löschen',
    'الموافقة وحذف المهمة',
  ),
  'Approve and add task': (
    'Genehmigen und Aufgabe hinzufügen',
    'الموافقة وإضافة المهمة',
  ),
  'New title: {}': ('Neuer Titel: {}', 'العنوان الجديد: {}'),
  'Set the task to not started.': (
    'Die Aufgabe wird auf „Nicht begonnen“ gesetzt.',
    'تُعاد المهمة إلى حالة «لم تبدأ».',
  ),
  'Set the task to completed.': (
    'Die Aufgabe wird auf „Erledigt“ gesetzt.',
    'تُعيَّن المهمة على أنها مكتملة.',
  ),
  'Delete this task.': ('Diese Aufgabe wird gelöscht.', 'تُحذف هذه المهمة.'),

  // Connecting an account
  'Required': ('Erforderlich', 'مطلوب'),
  'Connect a task account': ('Aufgabenkonto verbinden', 'ربط حساب مهام'),
  'Calendar': ('Kalender', 'التقويم'),
  'Mail': ('E-Mail', 'البريد'),
  'Use this Exchange login in Mail. Provide a mailbox email address or email login.': (
    'Diese Exchange-Anmeldung auch für E-Mail verwenden. Geben Sie die E-Mail-Adresse des Postfachs an oder melden Sie sich mit einer an.',
    'استخدم تسجيل الدخول هذا إلى Exchange في البريد. أدخل عنوان صندوق البريد أو سجّل الدخول بعنوان بريد.',
  ),
  'Account name (optional)': (
    'Name des Kontos (optional)',
    'اسم الحساب (اختياري)',
  ),
  'Microsoft application client ID': (
    'Client-ID der Microsoft-Anwendung',
    'معرّف العميل لتطبيق Microsoft',
  ),
  'Allow Microsoft task edits': (
    'Änderungen an Microsoft-Aufgaben erlauben',
    'السماح بتعديل مهام Microsoft',
  ),
  'Microsoft writes can race with edits made in another app.': (
    'Gleichzeitige Änderungen in einer anderen App können überschrieben werden.',
    'قد تتعارض الكتابة إلى Microsoft مع تعديلات تُجرى في تطبيق آخر.',
  ),
  'Google desktop client ID': (
    'Client-ID der Google-Desktop-App',
    'معرّف العميل لتطبيق Google لسطح المكتب',
  ),
  'Google desktop client secret (if issued)': (
    'Clientschlüssel der Google-Desktop-App (falls vorhanden)',
    'سر العميل لتطبيق Google لسطح المكتب (إن وُجد)',
  ),
  'Allow Google task edits': (
    'Änderungen an Google-Aufgaben erlauben',
    'السماح بتعديل مهام Google',
  ),
  'Assigned tasks stay read-only.': (
    'Zugewiesene Aufgaben bleiben schreibgeschützt.',
    'تبقى المهام المُسندة للقراءة فقط.',
  ),
  'EWS endpoint': ('EWS-Endpunkt', 'نقطة نهاية EWS'),
  'Windows domain (optional)': (
    'Windows-Domäne (optional)',
    'نطاق Windows (اختياري)',
  ),
  'Mailbox address (optional)': (
    'Adresse des Postfachs (optional)',
    'عنوان صندوق البريد (اختياري)',
  ),
  'Allow deleting Exchange tasks': (
    'Löschen von Exchange-Aufgaben erlauben',
    'السماح بحذف مهام Exchange',
  ),
  'Moves tasks to Deleted Items. Concurrent edits can race with deletion.': (
    'Verschiebt Aufgaben in „Gelöschte Elemente“. Gleichzeitige Änderungen können dabei verloren gehen.',
    'ينقل المهام إلى العناصر المحذوفة. قد تتعارض التعديلات المتزامنة مع الحذف.',
  ),
  'Allow deleting Exchange appointments': (
    'Löschen von Exchange-Terminen erlauben',
    'السماح بحذف مواعيد Exchange',
  ),
  'Moves appointments to Deleted Items. Concurrent edits can race with deletion.': (
    'Verschiebt Termine in „Gelöschte Elemente“. Gleichzeitige Änderungen können dabei verloren gehen.',
    'ينقل المواعيد إلى العناصر المحذوفة. قد تتعارض التعديلات المتزامنة مع الحذف.',
  ),
  'DAV URL': ('DAV-URL', 'عنوان DAV'),
  'Exact task-list URL (optional)': (
    'Genaue URL der Aufgabenliste (optional)',
    'العنوان الدقيق لقائمة المهام (اختياري)',
  ),
  'Username': ('Benutzername', 'اسم المستخدم'),
  'Password': ('Passwort', 'كلمة المرور'),
  'App password': ('App-Passwort', 'كلمة مرور التطبيق'),
  'Enter a mailbox email address to enable Mail.': (
    'Geben Sie die E-Mail-Adresse des Postfachs an, um E-Mail zu aktivieren.',
    'أدخل عنوان صندوق البريد لتفعيل البريد.',
  ),
  'Authorize Tasks': ('Aufgaben autorisieren', 'تفويض المهام'),
  'Connect': ('Verbinden', 'ربط'),

  // Calendar
  'Day': ('Tag', 'يوم'),
  'Week': ('Woche', 'أسبوع'),
  'Month': ('Monat', 'شهر'),
  'Range': ('Zeitraum', 'المدة'),
  'Previous day': ('Vorheriger Tag', 'اليوم السابق'),
  'Previous week': ('Vorherige Woche', 'الأسبوع السابق'),
  'Previous month': ('Vorheriger Monat', 'الشهر السابق'),
  'Next day': ('Nächster Tag', 'اليوم التالي'),
  'Next week': ('Nächste Woche', 'الأسبوع التالي'),
  'Next month': ('Nächster Monat', 'الشهر التالي'),
  'No events this day.': (
    'Keine Termine an diesem Tag.',
    'لا توجد مواعيد في هذا اليوم.',
  ),
  'No events this week.': (
    'Keine Termine in dieser Woche.',
    'لا توجد مواعيد في هذا الأسبوع.',
  ),
  'No events this month.': (
    'Keine Termine in diesem Monat.',
    'لا توجد مواعيد في هذا الشهر.',
  ),
  'No more events this day.': (
    'Keine weiteren Termine an diesem Tag.',
    'لا توجد مواعيد أخرى في هذا اليوم.',
  ),
  'No more events this week.': (
    'Keine weiteren Termine in dieser Woche.',
    'لا توجد مواعيد أخرى في هذا الأسبوع.',
  ),
  'No more events this month.': (
    'Keine weiteren Termine in diesem Monat.',
    'لا توجد مواعيد أخرى في هذا الشهر.',
  ),
  'Today': ('Heute', 'اليوم'),
  'Go to date': ('Gehe zu Datum', 'الانتقال إلى تاريخ'),
  'Show agenda': ('Liste anzeigen', 'عرض جدول الأعمال'),
  'Show grid': ('Raster anzeigen', 'عرض الشبكة'),
  'Show past events': ('Vergangene Termine anzeigen', 'إظهار المواعيد الماضية'),
  'Hide past events': (
    'Vergangene Termine ausblenden',
    'إخفاء المواعيد الماضية',
  ),
  'Refresh': ('Aktualisieren', 'تحديث'),
  'Calendars': ('Kalender', 'التقاويم'),
  'Choose calendars': ('Kalender auswählen', 'اختيار التقاويم'),
  '{} calendars': ('{} Kalender', 'التقاويم: {}'),
  'Read-only': ('Schreibgeschützt', 'للقراءة فقط'),
  'Show all': ('Alle anzeigen', 'عرض الكل'),
  'Apply': ('Anwenden', 'تطبيق'),
  'Search this range': ('In diesem Zeitraum suchen', 'البحث في هذه المدة'),
  'Clear search': ('Suche leeren', 'مسح البحث'),
  'Untitled event': ('Termin ohne Titel', 'حدث بلا عنوان'),
  'All day': ('Ganztägig', 'طوال اليوم'),
  'Expand week': ('Woche ausklappen', 'توسيع الأسبوع'),
  'Collapse week': ('Woche einklappen', 'طي الأسبوع'),
  'Show all events for {}': (
    'Alle Termine am {} anzeigen',
    'عرض كل المواعيد في {}',
  ),
  'Events without a grid position': (
    'Termine ohne Platz im Raster',
    'مواعيد بلا موضع في الشبكة',
  ),
  'Calendar range could not be saved.': (
    'Der Zeitraum des Kalenders konnte nicht gespeichert werden.',
    'تعذّر حفظ مدة التقويم.',
  ),
  'Calendar could not load.': (
    'Der Kalender konnte nicht geladen werden.',
    'تعذّر تحميل التقويم.',
  ),
  'Calendar loading issues': (
    'Probleme beim Laden der Kalender',
    'مشكلات تحميل التقويم',
  ),
  'One calendar source could not load': (
    'Eine Kalenderquelle konnte nicht geladen werden',
    'تعذّر تحميل مصدر تقويم واحد',
  ),
  '{} calendar sources could not load': (
    '{} Kalenderquellen konnten nicht geladen werden',
    'مصادر تقويم تعذّر تحميلها: {}',
  ),
  '{} recurring series could not be expanded.': (
    '{} Terminserien konnten nicht aufgelöst werden.',
    'سلاسل متكررة تعذّر توسيعها: {}.',
  ),
  'This account cannot read the calendar.': (
    'Dieses Konto darf den Kalender nicht lesen.',
    'لا يستطيع هذا الحساب قراءة التقويم.',
  ),
  'Too many events. Try a shorter date range.': (
    'Zu viele Termine. Versuchen Sie es mit einem kürzeren Zeitraum.',
    'المواعيد كثيرة جدًا. جرّب مدة أقصر.',
  ),
  'This calendar connection is unavailable on this platform.': (
    'Diese Kalenderverbindung ist auf dieser Plattform nicht verfügbar.',
    'اتصال التقويم هذا غير متاح على هذه المنصة.',
  ),
  'Connect a CalDAV or Exchange EWS account in Tasks to see its calendars here.': (
    'Verbinden Sie in Aufgaben ein CalDAV- oder Exchange-EWS-Konto, um dessen Kalender hier zu sehen.',
    'اربط حساب CalDAV أو Exchange EWS في المهام لعرض تقاويمه هنا.',
  ),
  'No event calendars found.': (
    'Keine Terminkalender gefunden.',
    'لم يُعثر على تقاويم مواعيد.',
  ),
  'Calendar data is unavailable.': (
    'Die Kalenderdaten sind nicht verfügbar.',
    'بيانات التقويم غير متاحة.',
  ),
  'Choose calendars to display.': (
    'Wählen Sie die Kalender, die angezeigt werden sollen.',
    'اختر التقاويم المراد عرضها.',
  ),
  'No events match your search in this range.': (
    'Keine Termine in diesem Zeitraum passen zur Suche.',
    'لا توجد مواعيد تطابق بحثك في هذه المدة.',
  ),
  'Event deleted.': ('Termin gelöscht.', 'حُذف الموعد.'),
  'The suggestion falls outside the granted date range.': (
    'Der Vorschlag liegt außerhalb des freigegebenen Zeitraums.',
    'يقع الاقتراح خارج المدة المسموح بها.',
  ),
  'Start: {}': ('Beginn: {}', 'البداية: {}'),
  'New start: {}': ('Neuer Beginn: {}', 'البداية الجديدة: {}'),
  'New end: {}': ('Neues Ende: {}', 'النهاية الجديدة: {}'),
  'Approve and rename appointment': (
    'Genehmigen und Termin umbenennen',
    'الموافقة وإعادة تسمية الموعد',
  ),
  'Approve and reschedule appointment': (
    'Genehmigen und Termin verschieben',
    'الموافقة وتغيير وقت الموعد',
  ),
  'Approve and delete appointment': (
    'Genehmigen und Termin löschen',
    'الموافقة وحذف الموعد',
  ),
  'Approve and save appointment': (
    'Genehmigen und Termin speichern',
    'الموافقة وحفظ الموعد',
  ),

  // The calendar assistant
  'Calendar assistant tools': (
    'Werkzeuge des Kalenderassistenten',
    'أدوات مساعد التقويم',
  ),
  'No saved calendar account is available in the selected credential store.': (
    'Im gewählten Speicher für Anmeldedaten ist kein Kalenderkonto gespeichert.',
    'لا يوجد حساب تقويم محفوظ في مخزن بيانات الاعتماد المحدد.',
  ),
  'Choose a saved account. Each tool request and result is reviewed. Choose a folder to enable iCalendar file exchange.': (
    'Wählen Sie ein gespeichertes Konto. Jede Anfrage und jedes Ergebnis wird Ihnen zur Prüfung vorgelegt. Wählen Sie einen Ordner, um iCalendar-Dateien auszutauschen.',
    'اختر حسابًا محفوظًا. يُعرض عليك كل طلب ونتيجة للمراجعة. اختر مجلدًا لتفعيل تبادل ملفات iCalendar.',
  ),
  'Choose iCalendar folder': (
    'iCalendar-Ordner auswählen',
    'اختيار مجلد iCalendar',
  ),
  'Open assistant': ('Assistent öffnen', 'فتح المساعد'),
  'Calendar assistant · {}': ('Kalenderassistent · {}', 'مساعد التقويم · {}'),
  'Apply calendar batch · {}': (
    'Kalenderänderungen anwenden · {}',
    'تطبيق دفعة التقويم · {}',
  ),
  'Apply batch': ('Alle anwenden', 'تطبيق الدفعة'),
};
