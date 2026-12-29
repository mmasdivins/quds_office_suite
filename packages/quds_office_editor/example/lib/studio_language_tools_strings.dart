/// German and Arabic for keyboard shortcuts, text analysis, dictionaries, font
/// packs and live access, by their English. `{}` stands for a number or name.
const studioLanguageToolsTexts = <String, (String, String)>{
  // Shared
  'Close': ('Schließen', 'إغلاق'),
  'Remove': ('Entfernen', 'إزالة'),
  'Download': ('Herunterladen', 'تنزيل'),
  'Done': ('Fertig', 'تم'),
  'Back': ('Zurück', 'رجوع'),
  'Licences': ('Lizenzen', 'التراخيص'),
  'Source: {}': ('Quelle: {}', 'المصدر: {}'),
  'Licence: {}': ('Lizenz: {}', 'الترخيص: {}'),
  'Attribution: {}': ('Namensnennung: {}', 'نسبة العمل: {}'),
  'German': ('Deutsch', 'الألمانية'),
  'German (Germany)': ('Deutsch (Deutschland)', 'الألمانية (ألمانيا)'),
  'English': ('Englisch', 'الإنجليزية'),
  'French': ('Französisch', 'الفرنسية'),

  // Why something failed (studio_error_text.dart)
  'The download was cancelled.': (
    'Der Download wurde abgebrochen.',
    'أُلغي التنزيل.',
  ),
  'No secure connection to the server is possible.': (
    'Eine sichere Verbindung zum Server ist nicht möglich.',
    'يتعذّر إجراء اتصال آمن بالخادم.',
  ),
  'The server did not answer in time. Please try again.': (
    'Der Server hat nicht rechtzeitig geantwortet. Bitte versuchen Sie es noch einmal.',
    'لم يُجب الخادم في الوقت المحدد. يُرجى إعادة المحاولة.',
  ),
  'No connection to the server. Please check the internet connection.': (
    'Keine Verbindung zum Server. Bitte prüfen Sie die Internetverbindung.',
    'لا اتصال بالخادم. يُرجى التحقق من الاتصال بالإنترنت.',
  ),
  'The server answered with error {}. Please try again later.': (
    'Der Server hat mit Fehler {} geantwortet. Bitte versuchen Sie es später noch einmal.',
    'أجاب الخادم بالخطأ {}. يُرجى إعادة المحاولة لاحقًا.',
  ),
  'There is not enough free storage.': (
    'Es ist nicht genug Speicherplatz frei.',
    'لا توجد مساحة تخزين كافية.',
  ),
  'Studio has no permission to write there.': (
    'Studio darf dort nicht schreiben.',
    'لا يملك Studio إذن الكتابة هناك.',
  ),
  'Another program is using the file.': (
    'Ein anderes Programm verwendet die Datei.',
    'يستخدم برنامج آخر الملف.',
  ),
  'The file or folder no longer exists.': (
    'Die Datei oder der Ordner ist nicht mehr da.',
    'لم يعد الملف أو المجلد موجودًا.',
  ),
  'The folder of the download has files that do not belong there.': (
    'Im Ordner des Downloads liegen Dateien, die nicht dorthin gehören.',
    'في مجلد التنزيل ملفات لا تنتمي إليه.',
  ),
  'This has to be downloaded first.': (
    'Das muss zuerst heruntergeladen werden.',
    'يجب تنزيل هذا أولًا.',
  ),
  'The files are incomplete or damaged. Please download them again.': (
    'Die Dateien sind unvollständig oder beschädigt. Bitte laden Sie sie noch einmal herunter.',
    'الملفات ناقصة أو تالفة. يُرجى تنزيلها من جديد.',
  ),
  'This is not available on this device.': (
    'Das gibt es auf diesem Gerät nicht.',
    'هذا غير متاح على هذا الجهاز.',
  ),
  'A component of Studio does not run. Please start Studio again.': (
    'Ein Bestandteil von Studio läuft nicht. Bitte starten Sie Studio neu.',
    'أحد مكوّنات Studio لا يعمل. يُرجى إعادة تشغيل Studio.',
  ),

  // Keyboard shortcuts
  'New document': ('Neues Dokument', 'مستند جديد'),
  'Open…': ('Öffnen…', 'فتح…'),
  'Save': ('Speichern', 'حفظ'),
  'Save As…': ('Speichern unter…', 'حفظ باسم…'),
  'Print…': ('Drucken…', 'طباعة…'),
  'Export PDF…': ('PDF exportieren…', 'تصدير PDF…'),
  'Close file': ('Datei schließen', 'إغلاق الملف'),
  'Next document': ('Nächstes Dokument', 'المستند التالي'),
  'Previous document': ('Vorheriges Dokument', 'المستند السابق'),
  'Undo': ('Rückgängig', 'تراجع'),
  'Redo': ('Wiederholen', 'إعادة'),
  'Cut': ('Ausschneiden', 'قص'),
  'Copy': ('Kopieren', 'نسخ'),
  'Paste': ('Einfügen', 'لصق'),
  'Paste as Plain Text': ('Als reinen Text einfügen', 'لصق كنص عادي'),
  'Select all': ('Alles auswählen', 'تحديد الكل'),
  'Bold': ('Fett', 'غامق'),
  'Italic': ('Kursiv', 'مائل'),
  'Underline': ('Unterstrichen', 'تسطير'),
  'Superscript': ('Hochgestellt', 'مرتفع'),
  'Subscript': ('Tiefgestellt', 'منخفض'),
  'Align left': ('Linksbündig', 'محاذاة إلى اليسار'),
  'Center': ('Zentriert', 'توسيط'),
  'Align right': ('Rechtsbündig', 'محاذاة إلى اليمين'),
  'Justify': ('Blocksatz', 'ضبط'),
  'Bulleted list': ('Aufzählung', 'قائمة نقطية'),
  'Normal paragraph style': ('Absatzformat Standard', 'نمط الفقرة العادي'),
  'Heading 1': ('Überschrift 1', 'عنوان 1'),
  'Heading 2': ('Überschrift 2', 'عنوان 2'),
  'Heading 3': ('Überschrift 3', 'عنوان 3'),
  'Numbered list': ('Nummerierte Liste', 'قائمة مرقمة'),
  'Increase indent': ('Einzug vergrößern', 'زيادة المسافة البادئة'),
  'Decrease indent': ('Einzug verkleinern', 'إنقاص المسافة البادئة'),
  'Grow font': ('Schrift vergrößern', 'تكبير الخط'),
  'Shrink font': ('Schrift verkleinern', 'تصغير الخط'),
  'Single line spacing': ('Einfacher Zeilenabstand', 'تباعد أسطر مفرد'),
  'Double line spacing': ('Doppelter Zeilenabstand', 'تباعد أسطر مزدوج'),
  '1.5 line spacing': ('1,5-facher Zeilenabstand', 'تباعد أسطر 1.5'),
  'Show/Hide Formatting Marks': (
    'Formatierungszeichen ein-/ausblenden',
    'إظهار علامات التنسيق أو إخفاؤها',
  ),
  'Keyboard for other scripts': (
    'Tastatur für andere Schriften',
    'لوحة مفاتيح للكتابات الأخرى',
  ),
  'Page break': ('Seitenumbruch', 'فاصل صفحات'),
  'Column break': ('Spaltenumbruch', 'فاصل أعمدة'),
  'Link…': ('Link…', 'ارتباط…'),
  'New comment': ('Neuer Kommentar', 'تعليق جديد'),
  'Track changes': ('Änderungen nachverfolgen', 'تعقب التغييرات'),
  'Spelling': ('Rechtschreibung', 'التدقيق الإملائي'),
  'Thesaurus': ('Synonyme', 'قاموس المرادفات'),
  'Find': ('Suchen', 'بحث'),
  'Replace': ('Ersetzen', 'استبدال'),
  'Zoom in': ('Vergrößern', 'تكبير العرض'),
  'Zoom out': ('Verkleinern', 'تصغير العرض'),
  'Reset zoom': ('Zoom zurücksetzen', 'إعادة ضبط التكبير'),
  'Change shortcut': ('Tastenkürzel ändern', 'تغيير الاختصار'),
  'Reset to default': (
    'Auf Standard zurücksetzen',
    'إعادة إلى الإعداد الافتراضي',
  ),
  'Record shortcut: {}': ('Tastenkürzel aufnehmen: {}', 'تسجيل اختصار: {}'),
  'Current: {}': ('Aktuell: {}', 'الحالي: {}'),
  'Not assigned': ('Nicht zugewiesen', 'غير معيّن'),
  'Press the new key combination now. Escape cancels. Function keys may be used without a modifier.': (
    'Drücken Sie jetzt die neue Tastenkombination. Escape bricht ab. Funktionstasten sind auch ohne Zusatztaste möglich.',
    'اضغط الآن على تركيبة المفاتيح الجديدة. يلغي مفتاح Escape العملية. يمكن استخدام مفاتيح الوظائف دون مفتاح تعديل.',
  ),
  'Use a modifier (Ctrl, Alt, Shift or Command).': (
    'Verwenden Sie eine Zusatztaste (Strg, Alt, Umschalt oder Befehl).',
    'استخدم مفتاح تعديل (Ctrl أو Alt أو Shift أو Command).',
  ),

  // Font packs
  'Office metric fonts': (
    'Maßgleiche Office-Schriften',
    'خطوط مطابقة لمقاييس Office',
  ),
  'Metric-compatible faces for Calibri, Arial, Times New Roman, Courier New and Cambria.': (
    'Schriften mit denselben Maßen wie Calibri, Arial, Times New Roman, Courier New und Cambria.',
    'خطوط لها المقاييس نفسها مثل Calibri وArial وTimes New Roman وCourier New وCambria.',
  ),
  'Visual substitutes': ('Ähnliche Ersatzschriften', 'بدائل مشابهة في الشكل'),
  'Open Sans, Lato, Inter, DM Sans, PT Sans, Noto Sans, Source Serif 4 and Courier Prime.': (
    'Open Sans, Lato, Inter, DM Sans, PT Sans, Noto Sans, Source Serif 4 und Courier Prime.',
    'Open Sans وLato وInter وDM Sans وPT Sans وNoto Sans وSource Serif 4 وCourier Prime.',
  ),
  'Download size: {}': ('Downloadgröße: {}', 'حجم التنزيل: {}'),
  'Installed in the application-support folder. No document is modified.': (
    'Im Datenordner der App installiert. Dokumente werden nicht verändert.',
    'مثبّت في مجلد بيانات التطبيق. لا يُعدَّل أي مستند.',
  ),
  'Downloads start only when you choose Install. Every file is verified by SHA-256 before it is registered.': (
    'Der Download beginnt erst, wenn Sie „Installieren“ wählen. Jede Datei wird vor der Nutzung mit SHA-256 geprüft.',
    'لا يبدأ التنزيل إلا عند اختيار «تثبيت». يُتحقق من كل ملف عبر SHA-256 قبل تسجيله.',
  ),
  'Files': ('Dateien', 'الملفات'),
  'Open licence': ('Lizenz öffnen', 'فتح الترخيص'),
  'Install': ('Installieren', 'تثبيت'),
  'Repair': ('Reparieren', 'إصلاح'),

  // Text analysis
  'Text analysis': ('Textanalyse', 'تحليل النص'),
  'Selection within one paragraph, or the current paragraph. Body and table text · German (Germany), English or French.': (
    'Auswahl innerhalb eines Absatzes oder der aktuelle Absatz. Fließtext und Tabellentext · Deutsch (Deutschland), Englisch oder Französisch.',
    'تحديد داخل فقرة واحدة أو الفقرة الحالية. نص المتن والجداول · الألمانية (ألمانيا) أو الإنجليزية أو الفرنسية.',
  ),
  'Analyze as: ': ('Analysieren als: ', 'التحليل بوصفه: '),
  'Marked text language': ('Im Text festgelegte Sprache', 'اللغة المحددة للنص'),
  'Selected text': ('Markierter Text', 'النص المحدد'),
  'Current paragraph': ('Aktueller Absatz', 'الفقرة الحالية'),
  '{} token': ('{} Token', '{} وحدة'),
  '{} tokens': ('{} Tokens', '{} وحدة'),
  '{} sentence': ('{} Satz', '{} جملة'),
  '{} sentences': ('{} Sätze', '{} جملة'),
  'Named entities: none found': (
    'Eigennamen: keine gefunden',
    'أسماء الأعلام: لا يوجد',
  ),
  'Named entities: {}': ('Eigennamen: {}', 'أسماء الأعلام: {}'),
  'The input is empty.': ('Die Eingabe ist leer.', 'المُدخل فارغ.'),
  'Lemma: {}': ('Grundform: {}', 'الصيغة الأصلية: {}'),
  'No morphological features': (
    'Keine morphologischen Merkmale',
    'لا توجد سمات صرفية',
  ),
  'Dependency: {} · Head: {}': (
    'Abhängigkeit: {} · Kopf: {}',
    'التبعية: {} · الرأس: {}',
  ),
  'root': ('Wurzel', 'الجذر'),
  'Select token in document': (
    'Token im Dokument auswählen',
    'تحديد الوحدة في المستند',
  ),
  'Setup…': ('Einrichten…', 'إعداد…'),
  'Cancel analysis': ('Analyse abbrechen', 'إلغاء التحليل'),
  'Analyze text': ('Text analysieren', 'تحليل النص'),
  'Choose text in the document body or a body table. Headers, footers, comments and selected objects are outside this analysis view.': (
    'Wählen Sie Text im Hauptteil des Dokuments oder in einer Tabelle darin. Kopf- und Fußzeilen, Kommentare und ausgewählte Objekte werden hier nicht analysiert.',
    'اختر نصًا في متن المستند أو في جدول داخله. لا يشمل هذا التحليل الترويسات والتذييلات والتعليقات والكائنات المحددة.',
  ),
  'Place the cursor in a body paragraph.': (
    'Setzen Sie den Cursor in einen Absatz des Haupttextes.',
    'ضع المؤشر في إحدى فقرات المتن.',
  ),
  'Choose a body or table paragraph. Text boxes and generated contents are outside this analysis view.': (
    'Wählen Sie einen Absatz im Haupttext oder in einer Tabelle. Textfelder und erzeugte Verzeichnisse werden hier nicht analysiert.',
    'اختر فقرة في المتن أو في جدول. لا يشمل هذا التحليل مربعات النص والفهارس المُنشأة.',
  ),
  'Select text within one paragraph at a time.': (
    'Markieren Sie jeweils nur Text innerhalb eines Absatzes.',
    'حدد نصًا داخل فقرة واحدة في كل مرة.',
  ),
  'The selection does not have complete text boundaries. Select the text again.': (
    'Die Auswahl endet mitten in einem Zeichen. Markieren Sie den Text erneut.',
    'لا يبدأ التحديد أو ينتهي عند حدود حرف كامل. حدد النص مرة أخرى.',
  ),
  'This analysis supports German (Germany), English and French. Choose text marked de-DE, en or fr, or pick a language under “Analyze as”.': (
    'Diese Analyse unterstützt Deutsch (Deutschland), Englisch und Französisch. Wählen Sie Text mit der Sprache de-DE, en oder fr oder eine Sprache unter „Analysieren als“.',
    'يدعم هذا التحليل الألمانية (ألمانيا) والإنجليزية والفرنسية. اختر نصًا لغته de-DE أو en أو fr، أو اختر لغة من «التحليل بوصفه».',
  ),
  'The selection contains several languages. Select a passage in one language.': (
    'Die Auswahl enthält mehrere Sprachen. Markieren Sie eine Passage in einer Sprache.',
    'يحتوي التحديد على عدة لغات. حدد مقطعًا بلغة واحدة.',
  ),
  'The document or analysis configuration changed. Analyze again.': (
    'Das Dokument oder die Einrichtung der Analyse hat sich geändert. Analysieren Sie erneut.',
    'تغيّر المستند أو إعداد التحليل. أعد التحليل.',
  ),
  'The text or language changed. Analyze again to see current results.': (
    'Text oder Sprache haben sich geändert. Analysieren Sie erneut, um aktuelle Ergebnisse zu sehen.',
    'تغيّر النص أو اللغة. أعد التحليل لعرض النتائج الحالية.',
  ),
  'The analysis view was closed or replaced.': (
    'Die Analyseansicht wurde geschlossen oder ersetzt.',
    'أُغلق عرض التحليل أو استُبدل.',
  ),
  'Preparing local analysis…': (
    'Lokale Analyse wird vorbereitet…',
    'جارٍ إعداد التحليل المحلي…',
  ),
  'The current text could not be captured. Select it again.': (
    'Der aktuelle Text konnte nicht gelesen werden. Markieren Sie ihn erneut.',
    'تعذّر أخذ النص الحالي. حدده مرة أخرى.',
  ),
  'Analyzing locally…': (
    'Analyse auf diesem Gerät läuft…',
    'جارٍ التحليل على هذا الجهاز…',
  ),
  'Analysis could not finish. Check the local installation and try again.': (
    'Die Analyse konnte nicht abgeschlossen werden. Prüfen Sie die lokale Installation und versuchen Sie es erneut.',
    'تعذّر إكمال التحليل. تحقق من التثبيت المحلي وحاول مرة أخرى.',
  ),
  'Analysis cancelled.': ('Analyse abgebrochen.', 'أُلغي التحليل.'),
  'The analysis is out of date. Analyze again.': (
    'Die Analyse ist veraltet. Analysieren Sie erneut.',
    'التحليل قديم. أعد التحليل.',
  ),
  'Local analysis is busy. Try again shortly.': (
    'Die lokale Analyse ist ausgelastet. Versuchen Sie es gleich noch einmal.',
    'التحليل المحلي مشغول. حاول مرة أخرى بعد قليل.',
  ),
  'Analysis took too long. Try a shorter passage.': (
    'Die Analyse hat zu lange gedauert. Versuchen Sie es mit einer kürzeren Passage.',
    'استغرق التحليل وقتًا طويلًا. جرّب مقطعًا أقصر.',
  ),
  'This text or platform is unsupported by local analysis.': (
    'Die lokale Analyse unterstützt diesen Text oder diese Plattform nicht.',
    'لا يدعم التحليل المحلي هذا النص أو هذه المنصة.',
  ),
  'Local analysis is unavailable. Check the host installation.': (
    'Die lokale Analyse ist nicht verfügbar. Prüfen Sie die Installation.',
    'التحليل المحلي غير متاح. تحقق من التثبيت.',
  ),
  'Analysis could not finish. Please try again.': (
    'Die Analyse konnte nicht abgeschlossen werden. Bitte versuchen Sie es erneut.',
    'تعذّر إكمال التحليل. يُرجى المحاولة مرة أخرى.',
  ),
  'The analysis setup changed. Analyze again.': (
    'Die Einrichtung der Analyse hat sich geändert. Analysieren Sie erneut.',
    'تغيّر إعداد التحليل. أعد التحليل.',
  ),
  'The analysis language changed. Analyze again.': (
    'Die Analysesprache hat sich geändert. Analysieren Sie erneut.',
    'تغيّرت لغة التحليل. أعد التحليل.',
  ),
  'This token cannot be selected at a complete text boundary.': (
    'Dieses Token lässt sich nicht an ganzen Zeichen auswählen.',
    'لا يمكن تحديد هذه الوحدة عند حدود حروف كاملة.',
  ),

  // Setup of the text analysis
  'Local text analysis': ('Lokale Textanalyse', 'تحليل النص محليًا'),
  'This device: {}': ('Dieses Gerät: {}', 'هذا الجهاز: {}'),
  'German (Germany) tokens, lemmas, part of speech, morphology, dependencies and sentences, computed on this device with the de_core_news_sm 3.8.0 model. Text never leaves the device and analysis never downloads anything.': (
    'Tokens, Grundformen, Wortarten, Morphologie, Abhängigkeiten und Sätze für Deutsch (Deutschland), auf diesem Gerät mit dem Modell de_core_news_sm 3.8.0 berechnet. Der Text verlässt das Gerät nicht, und die Analyse lädt nichts herunter.',
    'وحدات النص والصيغ الأصلية وأقسام الكلام والصرف والتبعيات والجمل للألمانية (ألمانيا)، تُحسب على هذا الجهاز بنموذج de_core_news_sm 3.8.0. لا يغادر النص الجهاز ولا ينزّل التحليل أي شيء.',
  ),
  'More analysis languages': (
    'Weitere Sprachen für die Analyse',
    'لغات تحليل أخرى',
  ),
  'Tokens, lemmas, part of speech, morphology, dependencies, sentences and named entities. Analysis only: no grammar suggestions are offered for these languages.': (
    'Tokens, Grundformen, Wortarten, Morphologie, Abhängigkeiten, Sätze und Eigennamen. Nur Analyse: Für diese Sprachen gibt es keine Grammatikvorschläge.',
    'وحدات النص والصيغ الأصلية وأقسام الكلام والصرف والتبعيات والجمل وأسماء الأعلام. للتحليل فقط: لا تُقدَّم اقتراحات نحوية لهذه اللغات.',
  ),
  'not available here.': ('hier nicht verfügbar.', 'غير متاح هنا.'),
  'installed and verified': ('installiert und geprüft', 'مثبّت ومُتحقق منه'),
  'Source, files and license ({})': (
    'Quelle, Dateien und Lizenz ({})',
    'المصدر والملفات والترخيص ({})',
  ),
  'Source: {} at revision {}': (
    'Quelle: {}, Revision {}',
    'المصدر: {}، المراجعة {}',
  ),
  'Opened by the analysis library built into this app; only these model files are downloaded.': (
    'Wird von der eingebauten Analysebibliothek geöffnet; nur diese Modelldateien werden heruntergeladen.',
    'تفتحه مكتبة التحليل المضمّنة في التطبيق؛ لا تُنزَّل سوى ملفات النموذج هذه.',
  ),
  'Native package already installed.': (
    'Das native Paket ist bereits installiert.',
    'الحزمة الأصلية مثبّتة بالفعل.',
  ),
  'Also downloads the native package {}.': (
    'Lädt auch das native Paket {} herunter.',
    'ينزّل أيضًا الحزمة الأصلية {}.',
  ),
  'Every file is checked against its compiled-in digest before use.': (
    'Jede Datei wird vor der Nutzung gegen die in der App hinterlegte Prüfsumme geprüft.',
    'يُتحقق من كل ملف قبل استخدامه بمقارنته ببصمته المضمّنة في التطبيق.',
  ),
  'Qualification: {}': ('Prüfstand: {}', 'حالة الاعتماد: {}'),
  'Download {} ({})': ('{} herunterladen ({})', 'تنزيل {} ({})'),
  'Remove {}': ('{} entfernen', 'إزالة {}'),
  'Developer configuration': ('Entwicklerkonfiguration', 'إعداد المطوّر'),
  'Environment variables select the model bundle and native library ({}).': (
    'Umgebungsvariablen legen das Modellpaket und die native Bibliothek fest ({}).',
    'تحدد متغيرات البيئة حزمة النموذج والمكتبة الأصلية ({}).',
  ),
  'The analysis library is built into this app ({}). Only the model files are downloaded, from {} at revision {}:': (
    'Die Analysebibliothek ist in diese App eingebaut ({}). Nur die Modelldateien werden heruntergeladen, von {}, Revision {}:',
    'مكتبة التحليل مضمّنة في هذا التطبيق ({}). لا تُنزَّل سوى ملفات النموذج، من {}، المراجعة {}:',
  ),
  'Licences: spaCy model de_core_news_sm (MIT; source data notices included, installed with the files). The notices of the library (CrispEmbed and ggml MIT, PCRE2 BSD, Unicode data) are in Licences.': (
    'Lizenzen: spaCy-Modell de_core_news_sm (MIT; Hinweise zu den Quelldaten werden mit den Dateien installiert). Die Hinweise zur Bibliothek (CrispEmbed und ggml MIT, PCRE2 BSD, Unicode-Daten) stehen unter Lizenzen.',
    'التراخيص: نموذج spaCy de_core_news_sm (MIT؛ تُثبَّت إشعارات البيانات المصدرية مع الملفات). توجد إشعارات المكتبة (CrispEmbed وggml بترخيص MIT، وPCRE2 بترخيص BSD، وبيانات Unicode) ضمن «التراخيص».',
  ),
  'Not available on this platform.': (
    'Auf dieser Plattform nicht verfügbar.',
    'غير متاح على هذه المنصة.',
  ),
  'Size: {} · SHA-256 {}': ('Größe: {} · SHA-256 {}', 'الحجم: {} · SHA-256 {}'),
  'Every byte is checked against this digest before anything is unpacked; the native library and model are then verified individually and installed atomically.': (
    'Vor dem Entpacken wird alles gegen diese Prüfsumme geprüft. Danach werden die native Bibliothek und das Modell einzeln geprüft und in einem Schritt installiert.',
    'يُتحقق من كل البيانات مقابل هذه البصمة قبل فك الضغط، ثم يُتحقق من المكتبة الأصلية والنموذج كلٌّ على حدة ويُثبَّتان في خطوة واحدة.',
  ),
  'Licences: spaCy model de_core_news_sm (MIT; source data notices included), CrispEmbed and ggml (MIT), PCRE2 (BSD), Unicode data notice. Full texts are installed with the files.': (
    'Lizenzen: spaCy-Modell de_core_news_sm (MIT; mit Hinweisen zu den Quelldaten), CrispEmbed und ggml (MIT), PCRE2 (BSD), Hinweis zu Unicode-Daten. Die vollständigen Texte werden mit den Dateien installiert.',
    'التراخيص: نموذج spaCy de_core_news_sm (MIT؛ مع إشعارات البيانات المصدرية)، وCrispEmbed وggml (MIT)، وPCRE2 (BSD)، وإشعار بيانات Unicode. تُثبَّت النصوص الكاملة مع الملفات.',
  ),
  'Requires: {}.': ('Erfordert: {}.', 'يتطلب: {}.'),
  'Installed and verified': ('Installiert und geprüft', 'مثبّت ومُتحقق منه'),
  'Needs attention': ('Bitte prüfen', 'يحتاج إلى مراجعة'),
  'Native build {}': ('Native Version {}', 'الإصدار الأصلي {}'),
  'Native build {} (built into this app)': (
    'Native Version {} (in diese App eingebaut)',
    'الإصدار الأصلي {} (مضمّن في هذا التطبيق)',
  ),
  'German text analysis view': (
    'Ansicht für deutsche Textanalyse',
    'عرض تحليل النص الألماني',
  ),
  'Manual German grammar suggestions': (
    'Deutsche Grammatikvorschläge auf Anforderung',
    'اقتراحات نحوية للألمانية عند الطلب',
  ),
  'Off by default. Runs only for “Check document”, never while typing; every suggestion is reviewed before it changes text.': (
    'Standardmäßig aus. Läuft nur bei „Dokument prüfen“, nie beim Tippen. Sie prüfen jeden Vorschlag, bevor er den Text ändert.',
    'متوقفة افتراضيًا. تعمل فقط عند «فحص المستند» ولا تعمل أثناء الكتابة. تراجع كل اقتراح قبل أن يغيّر النص.',
  ),
  'Not available: this exact native build has no recorded grammar qualification.': (
    'Nicht verfügbar: Für genau diese native Version ist keine Grammatikprüfung freigegeben.',
    'غير متاح: لا يوجد اعتماد نحوي مسجّل لهذا الإصدار الأصلي تحديدًا.',
  ),
  'Qualified ({}).': ('Freigegeben ({}).', 'معتمدة ({}).'),
  'Experimental, not qualified — off by default ({}).': (
    'Experimentell, nicht freigegeben – standardmäßig aus ({}).',
    'تجريبية وغير معتمدة، ومتوقفة افتراضيًا ({}).',
  ),
  'Subject and verb: singular/plural': (
    'Subjekt und Verb: Singular/Plural',
    'الفاعل والفعل: المفرد والجمع',
  ),
  'Article, adjective and noun agreement': (
    'Artikel, Adjektiv und Nomen: Übereinstimmung',
    'مطابقة الأداة والصفة والاسم',
  ),
  'Case after prepositions': (
    'Kasus nach Präpositionen',
    'الحالة الإعرابية بعد حروف الجر',
  ),
  'Subject and verb: person': (
    'Subjekt und Verb: Person',
    'الفاعل والفعل: الشخص',
  ),
  'Position of the finite verb': (
    'Stellung des finiten Verbs',
    'موضع الفعل المصرَّف',
  ),
  'This verb form does not match the unambiguous singular or plural of the analyzed subject.': (
    'Diese Verbform passt nicht zum eindeutigen Singular oder Plural des Subjekts.',
    'لا تطابق صيغة الفعل هذه الإفراد أو الجمع الواضح في الفاعل.',
  ),
  'The article or adjective ending does not match the gender and number of the noun in this noun phrase.': (
    'Artikel oder Adjektivendung passen nicht zu Genus und Numerus des Nomens.',
    'لا تطابق الأداة أو نهاية الصفة جنس الاسم وعدده في هذه العبارة.',
  ),
  'This preposition requires a fixed case; the noun phrase is in a different one.': (
    'Diese Präposition verlangt einen festen Kasus; die Nominalgruppe steht in einem anderen.',
    'يتطلب حرف الجر هذا حالة إعرابية ثابتة، والعبارة الاسمية في حالة أخرى.',
  ),
  'The verb’s person does not match the analyzed subject (e.g. “ich geht” instead of “ich gehe”).': (
    'Die Personalform des Verbs passt nicht zum Subjekt (z. B. „ich geht“ statt „ich gehe“).',
    'لا يطابق تصريف الفعل الفاعل (مثل “ich geht” بدلًا من “ich gehe”).',
  ),
  'In a main clause the finite verb comes second; in an introduced subordinate clause it comes last.': (
    'Im Hauptsatz steht das finite Verb an zweiter Stelle, im eingeleiteten Nebensatz am Ende.',
    'يأتي الفعل المصرَّف ثانيًا في الجملة الرئيسية، وأخيرًا في الجملة التابعة المسبوقة بأداة.',
  ),
  'Named entities (optional download)': (
    'Eigennamen (zusätzlicher Download)',
    'أسماء الأعلام (تنزيل اختياري)',
  ),
  'Shows people, places and organizations in the analysis view. Not used for grammar suggestions.': (
    'Zeigt Personen, Orte und Organisationen in der Analyse. Wird nicht für Grammatikvorschläge verwendet.',
    'يعرض الأشخاص والأماكن والمؤسسات في التحليل. لا يُستخدم في الاقتراحات النحوية.',
  ),
  'What this build is qualified for': (
    'Wofür diese Version freigegeben ist',
    'ما اعتُمد له هذا الإصدار',
  ),
  'No recorded qualification for this exact build.': (
    'Für genau diese Version ist keine Freigabe verzeichnet.',
    'لا يوجد اعتماد مسجّل لهذا الإصدار تحديدًا.',
  ),
  'Analysis: {}': ('Analyse: {}', 'التحليل: {}'),
  'Grammar: {}': ('Grammatik: {}', 'النحو: {}'),
  'not qualified for this build.': (
    'für diese Version nicht freigegeben.',
    'غير معتمد لهذا الإصدار.',
  ),
  'Limits: {}': ('Einschränkungen: {}', 'القيود: {}'),
  'Cancel download': ('Download abbrechen', 'إلغاء التنزيل'),
  'Download and install ({})': (
    'Herunterladen und installieren ({})',
    'تنزيل وتثبيت ({})',
  ),
  'Local text analysis is unavailable in this browser.': (
    'Die lokale Textanalyse ist in diesem Browser nicht verfügbar.',
    'تحليل النص المحلي غير متاح في هذا المتصفح.',
  ),
  'Native analysis is unavailable in the browser.': (
    'Die native Analyse ist im Browser nicht verfügbar.',
    'التحليل الأصلي غير متاح في المتصفح.',
  ),
  'Local German analysis is unavailable in the browser.': (
    'Die lokale deutsche Analyse ist im Browser nicht verfügbar.',
    'التحليل المحلي للألمانية غير متاح في المتصفح.',
  ),
  'This platform has no native analysis build.': (
    'Für diese Plattform gibt es keine native Analyse.',
    'لا يتوفر تحليل أصلي لهذه المنصة.',
  ),
  'No package is published for this platform.': (
    'Für diese Plattform ist kein Paket veröffentlicht.',
    'لا توجد حزمة منشورة لهذه المنصة.',
  ),
  'The local German analysis files are missing. Install them again.': (
    'Die Dateien der lokalen deutschen Analyse fehlen. Installieren Sie sie erneut.',
    'ملفات التحليل المحلي للألمانية مفقودة. ثبّتها مرة أخرى.',
  ),

  // Dictionaries and language data
  'Spelling dictionaries': ('Wörterbücher', 'قواميس الإملاء'),
  'Dictionaries and language data': (
    'Wörterbücher und Sprachdaten',
    'القواميس وبيانات اللغة',
  ),
  'Optional spelling dictionaries are downloaded on request and checked on this device. The spelling engine (Hunspell 1.7.2, MPL 1.1) is part of the app; only dictionary data is downloaded.': (
    'Zusätzliche Wörterbücher werden auf Wunsch heruntergeladen und auf diesem Gerät geprüft. Die Rechtschreibprüfung (Hunspell 1.7.2, MPL 1.1) gehört zur App; nur Wörterbuchdaten werden heruntergeladen.',
    'تُنزَّل القواميس الإضافية عند الطلب ويُتحقق منها على هذا الجهاز. محرك الإملاء (Hunspell 1.7.2، ‏MPL 1.1) جزء من التطبيق؛ لا تُنزَّل سوى بيانات القواميس.',
  ),
  'The same applies to the Arabic morphology database: the analyzer (MIT) is part of the app, only its data is downloaded.': (
    'Das gilt auch für die arabische Morphologiedatenbank: Das Analyseprogramm (MIT) gehört zur App, nur seine Daten werden heruntergeladen.',
    'ينطبق ذلك أيضًا على قاعدة بيانات الصرف العربي: المحلل (MIT) جزء من التطبيق، ولا تُنزَّل سوى بياناته.',
  ),
  'Optional context model for the Arabic grammar rules: it ranks the analyses of each word in its sentence, so a rule can rely on the clearly most likely reading instead of staying silent whenever any reading would fit. Needs the morphology data above.': (
    'Zusätzliches Kontextmodell für die arabischen Grammatikregeln: Es ordnet die Lesarten jedes Wortes nach dem Satz. So kann sich eine Regel auf die klar wahrscheinlichste Lesart stützen, statt zu schweigen, sobald irgendeine passen könnte. Benötigt die Morphologiedaten oben.',
    'نموذج سياق اختياري لقواعد النحو العربي: يرتّب تحليلات كل كلمة بحسب جملتها، فتعتمد القاعدة على القراءة الأرجح بوضوح بدلًا من السكوت كلما أمكنت قراءة ما. يحتاج إلى بيانات الصرف أعلاه.',
  ),
  'Grammar data for Arabic rules: every possible analysis of each word (lemma, part of speech, gender, number, clitics).': (
    'Grammatikdaten für arabische Regeln: jede mögliche Analyse jedes Wortes (Grundform, Wortart, Genus, Numerus, Klitika).',
    'بيانات نحوية للقواعد العربية: كل تحليل ممكن لكل كلمة (الأصل المعجمي وقسم الكلام والجنس والعدد واللواصق).',
  ),
  'Format: {}': ('Format: {}', 'التنسيق: {}'),
  'Data project: {}': ('Datenprojekt: {}', 'مشروع البيانات: {}'),
  'Download: {}, every file checked against its pinned SHA-256 ({}).': (
    'Download: {}, jede Datei wird gegen ihre festgelegte SHA-256-Prüfsumme geprüft ({}).',
    'التنزيل: {}، ويُتحقق من كل ملف مقابل بصمة SHA-256 المحددة له ({}).',
  ),
  'The analyzer needs about {} MB of memory while loaded.': (
    'Das Analyseprogramm benötigt im geladenen Zustand etwa {} MB Arbeitsspeicher.',
    'يحتاج المحلل عند تحميله إلى نحو {} ميغابايت من الذاكرة.',
  ),
  'Installed, verified and loaded. Grammar rules use readings in context.': (
    'Installiert, geprüft und geladen. Die Grammatikregeln nutzen die Lesarten im Satzzusammenhang.',
    'مثبّت ومُتحقق منه ومحمّل. تستخدم قواعد النحو القراءات بحسب السياق.',
  ),
  'Installed and verified; it loads with the morphology data.': (
    'Installiert und geprüft; wird mit den Morphologiedaten geladen.',
    'مثبّت ومُتحقق منه؛ يُحمَّل مع بيانات الصرف.',
  ),
  'Installed, verified and loaded. Arabic grammar rules can use it.': (
    'Installiert, geprüft und geladen. Die arabischen Grammatikregeln können sie nutzen.',
    'مثبّت ومُتحقق منه ومحمّل. يمكن لقواعد النحو العربي استخدامه.',
  ),
  'Installed and verified; loading the analyzer…': (
    'Installiert und geprüft; das Analyseprogramm wird geladen…',
    'مثبّت ومُتحقق منه؛ جارٍ تحميل المحلل…',
  ),
  'Installed and verified. Spelling is checked for {} paragraphs.': (
    'Installiert und geprüft. Die Rechtschreibung wird in Absätzen mit der Sprache {} geprüft.',
    'مثبّت ومُتحقق منه. يُدقَّق الإملاء في الفقرات التي لغتها {}.',
  ),
  'Not installed. Nothing is downloaded until you ask.': (
    'Nicht installiert. Ohne Ihre Anforderung wird nichts heruntergeladen.',
    'غير مثبّت. لا يُنزَّل أي شيء قبل أن تطلبه.',
  ),
  'Install the morphology data first.': (
    'Installieren Sie zuerst die Morphologiedaten.',
    'ثبّت بيانات الصرف أولًا.',
  ),
  'This host does not offer the context model.': (
    'Das Kontextmodell wird hier nicht angeboten.',
    'نموذج السياق غير متاح هنا.',
  ),

  // Live access for assistants and MCP clients
  'AI Assistant': ('KI-Assistent', 'مساعد الذكاء الاصطناعي'),
  'AI Assistant · {}': ('KI-Assistent · {}', 'مساعد الذكاء الاصطناعي · {}'),
  'Live MCP access': ('Live-Zugriff über MCP', 'وصول مباشر عبر MCP'),
  'Live MCP access is disabled by your device administrator': (
    'Der Live-Zugriff über MCP ist durch die Geräteverwaltung deaktiviert',
    'عطّل مسؤول الجهاز الوصول المباشر عبر MCP',
  ),
  'Share with AI Assistant': (
    'Für den KI-Assistenten freigeben',
    'المشاركة مع مساعد الذكاء الاصطناعي',
  ),
  'Grant live read access': (
    'Live-Lesezugriff gewähren',
    'منح وصول مباشر للقراءة',
  ),
  'Share display fields from {} for up to 10 minutes.': (
    'Anzeigefelder werden bis zu 10 Minuten lang freigegeben. Bereich: {}.',
    'تُشارك حقول العرض لمدة تصل إلى 10 دقائق. النطاق: {}.',
  ),
  'You choose which tool results are sent to the configured model.': (
    'Sie entscheiden, welche Ergebnisse an das eingerichtete Modell gesendet werden.',
    'أنت تختار نتائج الأدوات التي تُرسل إلى النموذج المُعدّ.',
  ),
  'The MCP client can copy the returned data.': (
    'Das MCP-Programm kann die gelieferten Daten kopieren.',
    'يستطيع برنامج MCP نسخ البيانات المُعادة.',
  ),
  'Allow suggestions for review': (
    'Vorschläge zur Prüfung erlauben',
    'السماح باقتراحات للمراجعة',
  ),
  'Suggestions wait here for you to review.': (
    'Vorschläge warten hier auf Ihre Prüfung.',
    'تنتظر الاقتراحات هنا مراجعتك.',
  ),
  'Browse the selected folder on the server': (
    'Den ausgewählten Ordner auf dem Server durchsuchen',
    'تصفح المجلد المحدد على الخادم',
  ),
  'Includes older messages outside this view.': (
    'Umfasst auch ältere Nachrichten außerhalb dieser Ansicht.',
    'يشمل الرسائل الأقدم خارج هذا العرض.',
  ),
  'Include plain text from browsed messages': (
    'Reinen Text der durchsuchten Nachrichten einschließen',
    'تضمين النص العادي للرسائل التي يجري تصفحها',
  ),
  'Include plain text from loaded messages': (
    'Reinen Text der geladenen Nachrichten einschließen',
    'تضمين النص العادي للرسائل المحمّلة',
  ),
  '{} messages currently loaded in this folder.': (
    'Derzeit geladene Nachrichten in diesem Ordner: {}.',
    'عدد الرسائل المحمّلة حاليًا في هذا المجلد: {}.',
  ),
  'Include plain text from this open email': (
    'Reinen Text dieser geöffneten E-Mail einschließen',
    'تضمين النص العادي لهذه الرسالة المفتوحة',
  ),
  'Grant read access': ('Lesezugriff gewähren', 'منح وصول للقراءة'),
  'Live MCP access could not be started.': (
    'Der Live-Zugriff über MCP konnte nicht gestartet werden.',
    'تعذّر بدء الوصول المباشر عبر MCP.',
  ),
  'Copy the grant into the CRISPOFFICE_MCP_GRANT environment setting of your trusted local productivity MCP client. The grant expires after 10 minutes and is withdrawn when you leave this scope.': (
    'Kopieren Sie die Freigabe in die Umgebungsvariable CRISPOFFICE_MCP_GRANT Ihres vertrauenswürdigen lokalen MCP-Programms. Die Freigabe läuft nach 10 Minuten ab und wird zurückgezogen, wenn Sie diesen Bereich verlassen.',
    'انسخ الإذن إلى متغير البيئة CRISPOFFICE_MCP_GRANT في برنامج MCP المحلي الذي تثق به. تنتهي صلاحية الإذن بعد 10 دقائق ويُسحب عند مغادرة هذا النطاق.',
  ),
  'Successful reads so far: {}': (
    'Bisher erfolgreiche Lesezugriffe: {}',
    'عمليات القراءة الناجحة حتى الآن: {}',
  ),
  'Review suggestion': ('Vorschlag prüfen', 'مراجعة الاقتراح'),
  'Revoke access': ('Zugriff widerrufen', 'إلغاء الوصول'),
  'Copy grant': ('Freigabe kopieren', 'نسخ الإذن'),
  'Scope: {}': ('Bereich: {}', 'النطاق: {}'),
  'Destination: {}': ('Ziel: {}', 'الوجهة: {}'),
  'Dismiss suggestion': ('Vorschlag verwerfen', 'تجاهل الاقتراح'),
  'Open in editor': ('Im Editor öffnen', 'فتح في المحرر'),
  'Approved change saved.': (
    'Genehmigte Änderung gespeichert.',
    'حُفظ التغيير الموافق عليه.',
  ),
  'The mail provider accepted the message.': (
    'Der E-Mail-Anbieter hat die Nachricht angenommen.',
    'قبِل مزوّد البريد الرسالة.',
  ),
  'Change recorded locally.': (
    'Änderung auf diesem Gerät vermerkt.',
    'سُجّل التغيير على هذا الجهاز.',
  ),
  'Suggestion could not be saved in this scope.': (
    'Der Vorschlag konnte in diesem Bereich nicht gespeichert werden.',
    'تعذّر حفظ الاقتراح في هذا النطاق.',
  ),
  'Save outcome could not be confirmed. Refresh before you retry.': (
    'Es ließ sich nicht bestätigen, ob gespeichert wurde. Aktualisieren Sie, bevor Sie es erneut versuchen.',
    'تعذّر تأكيد نتيجة الحفظ. حدّث العرض قبل إعادة المحاولة.',
  ),
  '{} and its current filter': (
    '{} mit dem aktuellen Filter',
    '{} مع عامل التصفية الحالي',
  ),
  'the displayed calendars and date range': (
    'die angezeigten Kalender und ihr Zeitraum',
    'التقاويم المعروضة ونطاقها الزمني',
  ),
  'loaded headers in {}': (
    'geladene Kopfzeilen in {}',
    'الترويسات المحمّلة في {}',
  ),
  'the current mailbox': ('dem aktuellen Postfach', 'صندوق البريد الحالي'),
  'Approve and send email': (
    'Genehmigen und E-Mail senden',
    'الموافقة وإرسال الرسالة',
  ),
  'From {} to {}': ('Von {} an {}', 'من {} إلى {}'),
};
