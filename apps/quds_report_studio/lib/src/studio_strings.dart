import 'package:flutter/widgets.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

/// Interface language of the studio window: its own texts plus the
/// designer's [ReportDesignerStrings].
///
/// Texts are authored in English; [t] falls back to the designer table and
/// then to the English text. Placeholders such as `{name}` are filled by
/// [f].
class StudioStrings {
  const StudioStrings._(this.designer, this._table);

  /// English.
  static const StudioStrings english = StudioStrings._(
    ReportDesignerStrings.english,
    <String, String>{},
  );

  /// Arabic, laid out right to left.
  static const StudioStrings arabic = StudioStrings._(
    ReportDesignerStrings.arabic,
    _arabic,
  );

  /// German.
  static const StudioStrings german = StudioStrings._(
    ReportDesignerStrings.german,
    _german,
  );

  /// Languages with a translation.
  static const List<StudioStrings> all = <StudioStrings>[
    english,
    german,
    arabic,
  ];

  /// Locales the studio is translated to.
  static const List<Locale> locales = <Locale>[
    Locale('en'),
    Locale('de'),
    Locale('ar'),
  ];

  /// Strings for [locale]; English when the language has no translation.
  static StudioStrings forLocale(Locale? locale) {
    for (final StudioStrings s in all) {
      if (s.designer.languageCode == locale?.languageCode) {
        return s;
      }
    }
    return english;
  }

  /// Strings of the app locale above [context].
  static StudioStrings of(BuildContext context) =>
      forLocale(Localizations.maybeLocaleOf(context));

  /// Strings handed to the report designer.
  final ReportDesignerStrings designer;

  final Map<String, String> _table;

  /// Whether the interface reads right to left.
  bool get isRtl => designer.isRtl;

  /// Translation of the English text [english].
  String t(String english) => _table[english] ?? designer.t(english);

  /// [t] with each `{key}` replaced by its value in [args].
  String f(String english, Map<String, String> args) {
    var out = t(english);
    for (final MapEntry<String, String> a in args.entries) {
      out = out.replaceAll('{${a.key}}', a.value);
    }
    return out;
  }

  /// `3 problems` in this language.
  String count(int n, String noun) => designer.count(n, noun);

  static const Map<String, String> _arabic = <String, String>{
    'Quds Report Studio': 'استوديو القدس للتقارير',
    // Title bar and File menu.
    'File': 'ملف',
    'File menu': 'قائمة الملف',
    'New (Ctrl+N)': 'جديد (Ctrl+N)',
    'Open (Ctrl+O)': 'فتح (Ctrl+O)',
    'Save (Ctrl+S)': 'حفظ (Ctrl+S)',
    'Edited': 'معدّل',
    'New blank report': 'تقرير فارغ جديد',
    'New from template': 'جديد من قالب',
    'New from base report…': 'جديد من تقرير أساس…',
    'Choose the base report': 'اختيار تقرير الأساس',
    'Open…': 'فتح…',
    'Open recent': 'الملفات الأخيرة',
    'No recent files': 'لا توجد ملفات حديثة',
    'Clear recent files': 'مسح قائمة الملفات الأخيرة',
    'Save': 'حفظ',
    'Save as…': 'حفظ باسم…',
    'Print…': 'طباعة…',
    'Share…': 'مشاركة…',
    'Save a copy to share': 'حفظ نسخة للمشاركة',
    'Choose a different file for the shared copy.':
        'اختر ملفًا آخر للنسخة المُشاركة.',
    'Cannot share: {error}': 'تعذّرت المشاركة: {error}',
    'Save as template': 'حفظ كقالب',
    'My templates': 'قوالبي',
    'Open templates folder': 'فتح مجلد القوالب',
    'No templates yet. Use File › Save as template.':
        'لا توجد قوالب بعد. استخدم ملف › حفظ كقالب.',
    'Saved as template "{name}"': 'تم الحفظ كقالب "{name}"',
    'Cannot save the template: {error}': 'تعذّر حفظ القالب: {error}',
    'Print (Ctrl+P)': 'طباعة (Ctrl+P)',
    'Open .qrep files with Report Studio':
        'فتح ملفات ‎.qrep‎ باستوديو التقارير',
    'Exit': 'خروج',
    // Settings.
    'Settings': 'الإعدادات',
    'Theme': 'المظهر',
    'Language': 'اللغة',
    'Same as the system': 'حسب النظام',
    'Light': 'فاتح',
    'Dark': 'داكن',
    // Dialogs.
    'Save changes to {name}?': 'حفظ التغييرات في {name}؟',
    "Your changes will be lost if you don't save.":
        'ستفقد التغييرات إن لم تحفظها.',
    'Cancel': 'إلغاء',
    'Report parameters': 'معاملات التقرير',
    'Enter the values for this run. Saved defaults stay in the template.':
        'أدخل قيم هذه الجولة. القيم المحفوظة تبقى في القالب.',
    'This value is required': 'هذه القيمة مطلوبة',
    'Continue': 'متابعة',
    'Required': 'مطلوب',
    'Text value': 'نص',
    'Number value': 'رقم',
    'Date value': 'تاريخ',
    'Yes or no': 'نعم أو لا',
    'List value': 'قائمة',
    'Expression value': 'تعبير',
    'Separate items with ;': 'افصل العناصر بفاصلة منقوطة',
    'Formula without braces': 'صيغة بلا أقواس',
    'Pick a date': 'اختر تاريخاً',
    "Don't save": 'عدم الحفظ',
    'Open report template': 'فتح قالب تقرير',
    'Save report template': 'حفظ قالب التقرير',
    'Embed image in report': 'تضمين صورة في التقرير',
    'Embed TrueType fonts in report': 'تضمين خطوط TrueType في التقرير',
    'Import sample data': 'استيراد بيانات تجريبية',
    'Import shapes': 'استيراد أشكال',
    'Import Word document': 'استيراد مستند Word',
    'Export {format}': 'تصدير {format}',
    // Messages.
    'Saved {name}': 'تم حفظ {name}',
    'Exported {name}': 'تم تصدير {name}',
    'Show problems': 'عرض المشاكل',
    'Hide problems': 'إخفاء المشاكل',
    'Cannot open {name}: {error}': 'تعذّر فتح {name}: {error}',
    'Cannot read {name}: {error}': 'تعذّرت قراءة {name}: {error}',
    'Cannot save: {error}': 'تعذّر الحفظ: {error}',
    'Cannot print: {error}': 'تعذّرت الطباعة: {error}',
    'Cannot export: {error}': 'تعذّر التصدير: {error}',
    '.qrep files now open with Report Studio':
        'ملفات ‎.qrep‎ تُفتح الآن باستوديو التقارير',
    'Could not register .qrep files': 'تعذّر ربط ملفات ‎.qrep‎',
    // Status bar.
    'Unsaved changes': 'تغييرات غير محفوظة',
    'Saved': 'محفوظ',
    'Not saved to disk yet': 'لم يُحفظ على القرص بعد',
    'No problems': 'لا مشاكل',
  };
  static const Map<String, String> _german = <String, String>{
    'Quds Report Studio': 'Quds Report Studio',
    'File': 'Datei',
    'File menu': 'Menü „Datei“',
    'New (Ctrl+N)': 'Neu (Strg+N)',
    'Open (Ctrl+O)': 'Öffnen (Strg+O)',
    'Save (Ctrl+S)': 'Speichern (Strg+S)',
    'Edited': 'Geändert',
    'New blank report': 'Neuer leerer Bericht',
    'New from template': 'Neu aus Vorlage',
    'New from base report…': 'Neu aus Basisbericht …',
    'Choose the base report': 'Basisbericht wählen',
    'Open…': 'Öffnen …',
    'Open recent': 'Zuletzt geöffnet',
    'No recent files': 'Noch keine Dateien',
    'Clear recent files': 'Liste leeren',
    'Save': 'Speichern',
    'Save as…': 'Speichern unter …',
    'Print…': 'Drucken …',
    'Share…': 'Teilen …',
    'Save a copy to share': 'Eine Kopie zum Teilen speichern',
    'Choose a different file for the shared copy.':
        'Wählen Sie für die Kopie eine andere Datei.',
    'Cannot share: {error}': 'Teilen ging nicht: {error}',
    'Save as template': 'Als Vorlage speichern',
    'My templates': 'Meine Vorlagen',
    'Open templates folder': 'Ordner mit Vorlagen öffnen',
    'No templates yet. Use File › Save as template.':
        'Noch keine Vorlagen. Wählen Sie Datei › Als Vorlage speichern.',
    'Saved as template "{name}"': 'Als Vorlage „{name}“ gespeichert',
    'Cannot save the template: {error}':
        'Die Vorlage ließ sich nicht speichern: {error}',
    'Print (Ctrl+P)': 'Drucken (Strg+P)',
    'Open .qrep files with Report Studio':
        '.qrep-Dateien mit Report Studio öffnen',
    'Exit': 'Beenden',
    'Settings': 'Einstellungen',
    'Theme': 'Erscheinungsbild',
    'Language': 'Sprache',
    'Same as the system': 'Wie das System',
    'Light': 'Hell',
    'Dark': 'Dunkel',
    'Save changes to {name}?': 'Änderungen an {name} speichern?',
    "Your changes will be lost if you don't save.":
        'Ohne Speichern gehen Ihre Änderungen verloren.',
    'Cancel': 'Abbrechen',
    'Report parameters': 'Angaben für den Bericht',
    'Enter the values for this run. Saved defaults stay in the template.':
        'Geben Sie die Werte für dieses Mal ein. Die gespeicherten Vorgaben bleiben in der Vorlage.',
    'This value is required': 'Dieser Wert wird gebraucht',
    'Continue': 'Weiter',
    'Required': 'Pflichtfeld',
    'Text value': 'Text',
    'Number value': 'Zahl',
    'Date value': 'Datum',
    'Yes or no': 'Ja oder nein',
    'List value': 'Liste',
    'Expression value': 'Ausdruck',
    'Separate items with ;': 'Einträge mit ; trennen',
    'Formula without braces': 'Formel ohne Klammern',
    'Pick a date': 'Datum wählen',
    "Don't save": 'Nicht speichern',
    'Open report template': 'Vorlage öffnen',
    'Save report template': 'Vorlage speichern',
    'Embed image in report': 'Bild in den Bericht einbetten',
    'Embed TrueType fonts in report':
        'TrueType-Schriften in den Bericht einbetten',
    'Import sample data': 'Beispieldaten importieren',
    'Import shapes': 'Formen importieren',
    'Import Word document': 'Word-Dokument importieren',
    'Export {format}': '{format} exportieren',
    'Saved {name}': '{name} gespeichert',
    'Exported {name}': '{name} exportiert',
    'Show problems': 'Probleme anzeigen',
    'Hide problems': 'Probleme ausblenden',
    'Cannot open {name}: {error}': '{name} ließ sich nicht öffnen: {error}',
    'Cannot read {name}: {error}': '{name} ließ sich nicht lesen: {error}',
    'Cannot save: {error}': 'Speichern ging nicht: {error}',
    'Cannot print: {error}': 'Drucken ging nicht: {error}',
    'Cannot export: {error}': 'Exportieren ging nicht: {error}',
    '.qrep files now open with Report Studio':
        '.qrep-Dateien öffnen sich jetzt mit Report Studio',
    'Could not register .qrep files':
        '.qrep-Dateien ließen sich nicht zuordnen',
    'Unsaved changes': 'Nicht gespeicherte Änderungen',
    'Saved': 'Gespeichert',
    'Not saved to disk yet': 'Noch keine Datei',
    'No problems': 'Keine Probleme',
  };
}
