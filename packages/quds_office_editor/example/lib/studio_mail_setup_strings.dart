/// German and Arabic for the texts of accounts, server rules and keys, by their
/// English. `{}` stands for a number or name.
const studioMailSetupTexts = <String, (String, String)>{
  // Accounts, passwords and connections
  'Auto-detect server settings': (
    'Servereinstellungen automatisch ermitteln',
    'اكتشاف إعدادات الخادم تلقائيًا',
  ),
  'Auto-detect': ('Automatisch ermitteln', 'اكتشاف تلقائي'),
  'Auto-detect failed ({}).': (
    'Die Einstellungen konnten nicht ermittelt werden ({}).',
    'تعذّر الاكتشاف التلقائي ({}).',
  ),
  'Save': ('Speichern', 'حفظ'),
  'Email address': ('E-Mail-Adresse', 'عنوان البريد الإلكتروني'),
  'Open mailbox': ('Postfach öffnen', 'فتح الصندوق'),
  'Detect': ('Ermitteln', 'اكتشاف'),
  'No HTTPS/TLS endpoints found for {}.': (
    'Für {} wurden keine Server mit HTTPS/TLS gefunden.',
    'لم يُعثر على خوادم HTTPS/TLS لـ {}.',
  ),
  'Review these discovered endpoints before entering credentials:': (
    'Prüfen Sie diese Server, bevor Sie Zugangsdaten eingeben:',
    'راجع هذه الخوادم قبل إدخال بيانات الدخول:',
  ),
  'Add JMAP account': ('JMAP-Konto hinzufügen', 'إضافة حساب JMAP'),
  'Add POP3 mail account': ('POP3-Konto hinzufügen', 'إضافة حساب بريد POP3'),
  'Add CardDAV contacts': (
    'CardDAV-Kontakte hinzufügen',
    'إضافة جهات اتصال CardDAV',
  ),
  'Add JMAP (mail, calendar, contacts)': (
    'JMAP hinzufügen (E-Mail, Kalender, Kontakte)',
    'إضافة JMAP (بريد وتقويم وجهات اتصال)',
  ),
  'Add POP3 mail': ('POP3 hinzufügen (E-Mail)', 'إضافة بريد POP3'),
  'Add another account': ('Weiteres Konto hinzufügen', 'إضافة حساب آخر'),
  'Add CardDAV, JMAP, or POP3': (
    'CardDAV, JMAP oder POP3 hinzufügen',
    'إضافة CardDAV أو JMAP أو POP3',
  ),
  'JMAP session URL': ('JMAP-Adresse (URL)', 'عنوان JMAP ‏(URL)'),
  'POP3 host': ('POP3-Server', 'خادم POP3'),
  'CardDAV URL': ('CardDAV-Adresse (URL)', 'عنوان CardDAV ‏(URL)'),
  'Port (995 TLS / 110 STARTTLS)': (
    'Port (995: TLS, 110: STARTTLS)',
    'المنفذ (995 TLS / 110 STARTTLS)',
  ),
  'Username / Email': ('Benutzername / E-Mail', 'اسم المستخدم / البريد'),
  'API Token / Password': ('API-Token / Passwort', 'رمز API / كلمة المرور'),
  'API Token': ('API-Token', 'رمز API'),
  'Label (optional)': ('Bezeichnung (optional)', 'التسمية (اختياري)'),
  'Enable JMAP calendars': ('JMAP-Kalender verwenden', 'تفعيل تقويمات JMAP'),
  'Enable JMAP contacts': ('JMAP-Kontakte verwenden', 'تفعيل جهات اتصال JMAP'),
  'Could not save the {} account.': (
    'Das {}-Konto konnte nicht gespeichert werden.',
    'تعذّر حفظ حساب {}.',
  ),
  'Saved connections could not be read.': (
    'Die gespeicherten Verbindungen konnten nicht gelesen werden.',
    'تعذّرت قراءة الاتصالات المحفوظة.',
  ),
  'Saved sign-ins are locked or unavailable.': (
    'Die gespeicherten Anmeldungen sind gesperrt oder nicht verfügbar.',
    'بيانات الدخول المحفوظة مقفلة أو غير متاحة.',
  ),
  'No accounts configured.': (
    'Es sind keine Konten eingerichtet.',
    'لا توجد حسابات مُعدّة.',
  ),
  'Edit services': ('Dienste bearbeiten', 'تعديل الخدمات'),
  'The default account could not be saved.': (
    'Das Standardkonto konnte nicht gespeichert werden.',
    'تعذّر حفظ الحساب الافتراضي.',
  ),
  'The service settings could not be saved.': (
    'Die Einstellungen der Dienste konnten nicht gespeichert werden.',
    'تعذّر حفظ إعدادات الخدمات.',
  ),
  'Credential storage': ('Speicherort der Anmeldedaten', 'مخزن بيانات الدخول'),
  'Credential storage: {}': (
    'Speicherort der Anmeldedaten: {}',
    'مخزن بيانات الدخول: {}',
  ),
  'Choose where CrispOffice remembers accounts. Changing stores does not move or delete accounts in another store.': (
    'Wählen Sie, wo CrispOffice Konten speichert. Ein Wechsel verschiebt oder löscht keine Konten am bisherigen Ort.',
    'اختر أين يحفظ CrispOffice الحسابات. تغيير المخزن لا ينقل الحسابات في مخزن آخر ولا يحذفها.',
  ),
  'Credential store': ('Speicherort', 'المخزن'),
  'System credential store': ('Systemspeicher', 'مخزن النظام'),
  'Custom macOS keychain': (
    'Eigener macOS-Schlüsselbund',
    'سلسلة مفاتيح macOS مخصّصة',
  ),
  'Encrypted credential vault': ('Verschlüsselter Tresor', 'خزنة مشفّرة'),
  'This session only': ('Nur für diese Sitzung', 'هذه الجلسة فقط'),
  'Keychain file': ('Schlüsselbunddatei', 'ملف سلسلة المفاتيح'),
  'Browse…': ('Durchsuchen …', 'استعراض…'),
  'Unlock the existing vault.': (
    'Öffnen Sie den vorhandenen Tresor.',
    'افتح الخزنة الموجودة.',
  ),
  'Create a new encrypted vault. Keep its master password safe.': (
    'Legen Sie einen neuen verschlüsselten Tresor an. Bewahren Sie das Hauptpasswort sicher auf.',
    'أنشئ خزنة مشفّرة جديدة، واحفظ كلمة مرورها الرئيسية في مكان آمن.',
  ),
  'Master password': ('Hauptpasswort', 'كلمة المرور الرئيسية'),
  'Confirm master password': (
    'Hauptpasswort bestätigen',
    'تأكيد كلمة المرور الرئيسية',
  ),
  'Accounts and passwords will be forgotten when CrispOffice quits.': (
    'Konten und Passwörter werden vergessen, wenn CrispOffice beendet wird.',
    'ستُنسى الحسابات وكلمات المرور عند إغلاق CrispOffice.',
  ),
  'The existing vault could not be inspected.': (
    'Der vorhandene Tresor konnte nicht geprüft werden.',
    'تعذّر فحص الخزنة الموجودة.',
  ),
  'Could not open the selected credential store. Check its access or password and try again.': (
    'Der gewählte Speicherort konnte nicht geöffnet werden. Prüfen Sie Zugriff oder Passwort und versuchen Sie es erneut.',
    'تعذّر فتح المخزن المحدد. تحقّق من صلاحية الوصول أو كلمة المرور ثم أعد المحاولة.',
  ),
  'Opening…': ('Wird geöffnet …', 'جارٍ الفتح…'),
  'Use this store': ('Speicherort verwenden', 'استخدام هذا المخزن'),
  'Saved mail accounts use the encrypted credential vault. Enter its master password. Wrong passwords or damaged vaults leave the saved accounts untouched.': (
    'Die gespeicherten E-Mail-Konten liegen im verschlüsselten Tresor. Geben Sie dessen Hauptpasswort ein. Bei einem falschen Passwort oder einem beschädigten Tresor bleiben die Konten unverändert.',
    'حسابات البريد محفوظة في الخزنة المشفّرة. أدخل كلمة مرورها الرئيسية. لا تتغيّر الحسابات المحفوظة إن كانت كلمة المرور خاطئة أو الخزنة تالفة.',
  ),
  'Enter the master password.': (
    'Geben Sie das Hauptpasswort ein.',
    'أدخل كلمة المرور الرئيسية.',
  ),
  'Incorrect master password or damaged vault.': (
    'Das Hauptpasswort ist falsch oder der Tresor beschädigt.',
    'كلمة المرور الرئيسية خاطئة أو الخزنة تالفة.',
  ),
  'Unlocking…': ('Wird geöffnet …', 'جارٍ الفتح…'),
  'Unlock': ('Öffnen', 'فتح'),
  'Save this connected account to the selected credential store.': (
    'Speichern Sie dieses verbundene Konto am gewählten Speicherort.',
    'احفظ هذا الحساب المتصل في المخزن المحدد.',
  ),
  'Connecting to your saved account…': (
    'Verbindung mit dem gespeicherten Konto …',
    'جارٍ الاتصال بحسابك المحفوظ…',
  ),
  'Connecting to {}…': ('Verbindung mit {} …', 'جارٍ الاتصال بـ {}…'),
  'Your Mail workspace is kept open while you work in other apps.': (
    'E-Mail bleibt geöffnet, während Sie in anderen Apps arbeiten.',
    'يبقى البريد مفتوحًا أثناء عملك في التطبيقات الأخرى.',
  ),
  'Remember this account for this session': (
    'Dieses Konto für diese Sitzung merken',
    'تذكّر هذا الحساب في هذه الجلسة',
  ),
  'Retry saving account': ('Konto erneut speichern', 'إعادة محاولة حفظ الحساب'),
  'Connect to a JMAP (RFC 8620/8621) mail server over HTTPS.': (
    'Mit einem JMAP-Mailserver (RFC 8620/8621) über HTTPS verbinden.',
    'الاتصال بخادم بريد JMAP ‏(RFC 8620/8621) عبر HTTPS.',
  ),
  'JMAP Session URL': ('JMAP-Adresse (URL)', 'عنوان JMAP ‏(URL)'),
  'Sender Email (optional)': (
    'Absenderadresse (optional)',
    'بريد المُرسِل (اختياري)',
  ),
  'Authentication': ('Anmeldung', 'المصادقة'),
  'Bearer API Token / OAuth2': (
    'API-Token (Bearer) / OAuth2',
    'رمز API ‏(Bearer) / OAuth2',
  ),
  'Basic (App Password)': ('Basic (App-Passwort)', 'Basic (كلمة مرور التطبيق)'),
  'Connect JMAP': ('Mit JMAP verbinden', 'الاتصال بـ JMAP'),
  'Connect to a POP3 (RFC 1939) mail server over TLS (995) or STARTTLS (110).': (
    'Mit einem POP3-Mailserver (RFC 1939) über TLS (995) oder STARTTLS (110) verbinden.',
    'الاتصال بخادم بريد POP3 ‏(RFC 1939) عبر TLS ‏(995) أو STARTTLS ‏(110).',
  ),
  'POP3 Host / URL': ('POP3-Server / URL', 'خادم POP3 أو عنوانه'),
  'Connect POP3': ('Mit POP3 verbinden', 'الاتصال بـ POP3'),
  // Folders and mailboxes of others
  'Failed to list Public Folders ({}).': (
    'Die öffentlichen Ordner konnten nicht gelesen werden ({}).',
    'تعذّر عرض المجلدات العامة ({}).',
  ),
  'Exchange Public Folders': (
    'Öffentliche Exchange-Ordner',
    'المجلدات العامة في Exchange',
  ),
  'No Public Folders available.': (
    'Es sind keine öffentlichen Ordner verfügbar.',
    'لا توجد مجلدات عامة متاحة.',
  ),
  'Open Shared / Delegated Mailbox': (
    'Freigegebenes Postfach öffnen',
    'فتح صندوق بريد مشترك أو مفوَّض',
  ),
  'Open Shared Mailbox': (
    'Freigegebenes Postfach öffnen',
    'فتح صندوق بريد مشترك',
  ),
  'Shared mailbox email address': (
    'E-Mail-Adresse des freigegebenen Postfachs',
    'عنوان بريد الصندوق المشترك',
  ),
  'Opened shared mailbox {}': (
    'Freigegebenes Postfach {} geöffnet',
    'فُتح صندوق البريد المشترك {}',
  ),
  'Invalid or inaccessible shared mailbox address.': (
    'Die Adresse des freigegebenen Postfachs ist ungültig oder nicht zugänglich.',
    'عنوان الصندوق المشترك غير صالح أو لا يمكن الوصول إليه.',
  ),
  'Approve and delete message': (
    'Genehmigen und Nachricht löschen',
    'الموافقة وحذف الرسالة',
  ),
  'Use this account’s normal Delete action.': (
    'Wird gelöscht, wie es dieses Konto sonst auch tut.',
    'يُستخدم إجراء الحذف المعتاد في هذا الحساب.',
  ),
  'Approve marking message deleted': (
    'Genehmigen und Nachricht als gelöscht markieren',
    'الموافقة على تعليم الرسالة كمحذوفة',
  ),
  'Sets the IMAP Deleted flag.': (
    'Setzt die IMAP-Markierung „Gelöscht“.',
    'يضع علامة IMAP ‏«محذوفة».',
  ),
  // Rules on the server
  'Server rules': ('Serverregeln', 'قواعد الخادم'),
  'Server Inbox Rules': (
    'Regeln auf dem Server',
    'قواعد البريد الوارد على الخادم',
  ),
  'Server Rules (ManageSieve)': (
    'Serverregeln (ManageSieve)',
    'قواعد الخادم (ManageSieve)',
  ),
  'ManageSieve rules require username/password authentication.': (
    'Regeln mit ManageSieve erfordern die Anmeldung mit Benutzername und Passwort.',
    'تتطلّب قواعد ManageSieve المصادقة باسم مستخدم وكلمة مرور.',
  ),
  'Failed to load server rules ({}).': (
    'Die Serverregeln konnten nicht geladen werden ({}).',
    'تعذّر تحميل قواعد الخادم ({}).',
  ),
  'Created server rule “{}”.': (
    'Serverregel „{}“ angelegt.',
    'أُنشئت قاعدة الخادم «{}».',
  ),
  'Failed to create server rule ({}).': (
    'Die Serverregel konnte nicht angelegt werden ({}).',
    'تعذّر إنشاء قاعدة الخادم ({}).',
  ),
  'Deleted server rule “{}”.': (
    'Serverregel „{}“ gelöscht.',
    'حُذفت قاعدة الخادم «{}».',
  ),
  'Failed to delete server rule ({}).': (
    'Die Serverregel konnte nicht gelöscht werden ({}).',
    'تعذّر حذف قاعدة الخادم ({}).',
  ),
  'From contains: {}': ('Absender enthält: {}', 'المُرسِل يحتوي على: {}'),
  'Subject contains: {}': ('Betreff enthält: {}', 'الموضوع يحتوي على: {}'),
  'Move to: {}': ('Verschieben nach: {}', 'نقل إلى: {}'),
  'Mark as read': ('Als gelesen markieren', 'تعليم كمقروءة'),
  'Stop processing': ('Weitere Regeln überspringen', 'إيقاف المعالجة'),
  'Enabled': ('Aktiv', 'مفعّلة'),
  'Disabled': ('Inaktiv', 'معطّلة'),
  'Add server rule': ('Serverregel hinzufügen', 'إضافة قاعدة للخادم'),
  'No server-side inbox rules configured on this mailbox.': (
    'Für dieses Postfach gibt es keine Regeln auf dem Server.',
    'لا توجد قواعد على الخادم لصندوق البريد هذا.',
  ),
  'Delete rule': ('Regel löschen', 'حذف القاعدة'),
  'Enter a rule name and at least one sender or subject match.': (
    'Geben Sie einen Namen und mindestens einen Absender oder Betreff ein.',
    'أدخل اسم القاعدة ومُرسِلًا أو موضوعًا واحدًا على الأقل.',
  ),
  'New Server Inbox Rule': (
    'Neue Posteingangsregel',
    'قاعدة جديدة للبريد الوارد',
  ),
  'Rule name': ('Name der Regel', 'اسم القاعدة'),
  'Sender contains': ('Absender enthält', 'المُرسِل يحتوي على'),
  'Separate several with commas.': (
    'Mehrere durch Kommas trennen.',
    'افصل بين القيم المتعددة بفواصل.',
  ),
  'Subject contains': ('Betreff enthält', 'الموضوع يحتوي على'),
  'Move to folder (optional)': (
    'In Ordner verschieben (optional)',
    'نقل إلى مجلد (اختياري)',
  ),
  '(Do not move)': ('(Nicht verschieben)', '(عدم النقل)'),
  'Stop processing more rules': (
    'Weitere Regeln überspringen',
    'إيقاف معالجة قواعد أخرى',
  ),
  // Keys and certificates
  'Encryption Keys (S/MIME & OpenPGP)': (
    'Schlüssel zum Verschlüsseln (S/MIME und OpenPGP)',
    'مفاتيح التشفير (S/MIME وOpenPGP)',
  ),
  'S/MIME & OpenPGP Keys': (
    'S/MIME- und OpenPGP-Schlüssel',
    'مفاتيح S/MIME وOpenPGP',
  ),
  'Own private key': ('Eigener privater Schlüssel', 'مفتاح خاص بك'),
  'Public key of a contact': (
    'Öffentlicher Schlüssel eines Kontakts',
    'مفتاح عام لجهة اتصال',
  ),
  'Failed to load keyring.': (
    'Der Schlüsselbund konnte nicht geladen werden.',
    'تعذّر تحميل سلسلة المفاتيح.',
  ),
  'Generated {}: {}': ('{} erzeugt: {}', 'أُنشئ {}: {}'),
  'Key generation failed: {}': (
    'Der Schlüssel konnte nicht erzeugt werden: {}',
    'تعذّر إنشاء المفتاح: {}',
  ),
  'Imported {}: {}': ('{} importiert: {}', 'استُورد {}: {}'),
  'Deleted {}.': ('{} gelöscht.', 'حُذف {}.'),
  'Generate': ('Erzeugen', 'إنشاء'),
  'Import': ('Importieren', 'استيراد'),
  'No S/MIME certificates or OpenPGP keys stored yet.': (
    'Es sind noch keine S/MIME-Zertifikate oder OpenPGP-Schlüssel gespeichert.',
    'لا توجد شهادات S/MIME أو مفاتيح OpenPGP محفوظة بعد.',
  ),
  'Copy public key / certificate': (
    'Öffentlichen Schlüssel / Zertifikat kopieren',
    'نسخ المفتاح العام أو الشهادة',
  ),
  'Copied public key for {}.': (
    'Öffentlicher Schlüssel für {} kopiert.',
    'نُسخ المفتاح العام لـ {}.',
  ),
  'Delete key': ('Schlüssel löschen', 'حذف المفتاح'),
  'Delete “{}”?': ('„{}“ löschen?', 'حذف «{}»؟'),
  'This is your private key. Without it, messages that were encrypted for it can never be read again. There is no other copy in CrispOffice.': (
    'Das ist Ihr privater Schlüssel. Nachrichten, die für ihn verschlüsselt wurden, lassen sich ohne ihn nie mehr lesen. In CrispOffice gibt es keine weitere Kopie.',
    'هذا مفتاحك الخاص. من دونه لا يمكن أبدًا قراءة الرسائل المشفّرة به، ولا توجد نسخة أخرى منه في CrispOffice.',
  ),
  'Messages to this person can no longer be encrypted until the key is imported again.': (
    'Nachrichten an diese Person lassen sich erst wieder verschlüsseln, wenn der Schlüssel erneut importiert ist.',
    'لا يمكن تشفير الرسائل إلى هذا الشخص حتى يُستورد المفتاح من جديد.',
  ),
  'Generate Encryption Identity': (
    'Eigenen Schlüssel erzeugen',
    'إنشاء هوية تشفير',
  ),
  'Protocol': ('Verfahren', 'البروتوكول'),
  'S/MIME certificate': ('S/MIME-Zertifikat', 'شهادة S/MIME'),
  'OpenPGP key pair': ('OpenPGP-Schlüsselpaar', 'زوج مفاتيح OpenPGP'),
  'Display name (optional)': (
    'Anzeigename (optional)',
    'الاسم المعروض (اختياري)',
  ),
  'Import Certificate / Public Key': (
    'Zertifikat / öffentlichen Schlüssel importieren',
    'استيراد شهادة أو مفتاح عام',
  ),
  'Paste -----BEGIN CERTIFICATE----- or -----BEGIN PGP PUBLIC KEY BLOCK-----': (
    '-----BEGIN CERTIFICATE----- oder -----BEGIN PGP PUBLIC KEY BLOCK----- einfügen',
    'ألصق ‎-----BEGIN CERTIFICATE-----‎ أو ‎-----BEGIN PGP PUBLIC KEY BLOCK-----‎',
  ),
};
