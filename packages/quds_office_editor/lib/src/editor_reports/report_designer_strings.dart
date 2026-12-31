import 'dart:ui';

import 'report_designer_german.dart';

/// User-interface language of the report designer.
///
/// Labels are authored in English; [t] looks up the translation and falls
/// back to the English text, so a missing entry never hides a control.
/// Counts go through [count] so each language picks its plural form.
///
/// ```dart
/// QudsReportDesigner(
///   controller: controller,
///   strings: ReportDesignerStrings.forLocale(const Locale('ar')),
/// );
/// ```
class ReportDesignerStrings {
  const ReportDesignerStrings._(this.languageCode, this._table);

  /// English (the authored text).
  static const ReportDesignerStrings english = ReportDesignerStrings._(
    'en',
    <String, String>{},
  );

  /// Arabic, laid out right to left.
  static const ReportDesignerStrings arabic = ReportDesignerStrings._(
    'ar',
    _arabic,
  );

  /// German.
  static const ReportDesignerStrings german = ReportDesignerStrings._(
    'de',
    reportDesignerGerman,
  );

  /// Languages with a translation.
  static const List<ReportDesignerStrings> all = <ReportDesignerStrings>[
    english,
    arabic,
    german,
  ];

  /// Strings for [locale]; English when the language has no translation.
  static ReportDesignerStrings forLocale(Locale? locale) {
    for (final ReportDesignerStrings s in all) {
      if (s.languageCode == locale?.languageCode) {
        return s;
      }
    }
    return english;
  }

  /// ISO 639-1 code (`en`, `ar`, `de`).
  final String languageCode;

  final Map<String, String> _table;

  /// The English texts that this language translates; none for English.
  Iterable<String> get translated => _table.keys;

  /// Locale of this language.
  Locale get locale => Locale(languageCode);

  /// Whether the interface reads right to left.
  bool get isRtl => languageCode == 'ar';

  /// Reading direction of the interface.
  TextDirection get direction => isRtl ? TextDirection.rtl : TextDirection.ltr;

  /// Translation of the English label [english].
  String t(String english) => _table[english] ?? english;

  static final RegExp _slot = RegExp(r'\{(\d)(?::([tme]))?\}');

  /// The messages with values in them, as patterns.
  static final List<(RegExp, String)> _messages = <(RegExp, String)>[
    for (final String key in _arabic.keys)
      if (_slot.hasMatch(key))
        (
          RegExp(
            '^${key.splitMapJoin(_slot, onMatch: (_) => '(.+?)', onNonMatch: RegExp.escape)}\$',
            dotAll: true,
          ),
          key,
        ),
  ];

  /// Translation of a message that may have values in it, such as
  /// `Page 2 of 5`. Parts joined with `  ·  ` are translated one by one.
  String message(String english) {
    if (_table.isEmpty) {
      return english;
    }
    const String joint = '  ·  ';
    if (english.contains(joint)) {
      return english.split(joint).map(message).join(joint);
    }
    final String? whole = _table[english];
    if (whole != null) {
      return whole;
    }
    for (final (RegExp pattern, String key) in _messages) {
      final RegExpMatch? m = pattern.firstMatch(english);
      final String? text = m == null ? null : _table[key];
      if (m == null || text == null) {
        continue;
      }
      final Map<String, String> values = <String, String>{};
      var group = 0;
      for (final RegExpMatch slot in _slot.allMatches(key)) {
        final String value = m[++group]!;
        values[slot[1]!] = switch (slot[2]) {
          't' => option(value),
          'm' => message(value),
          'e' => element(value),
          _ => value,
        };
      }
      return text.replaceAllMapped(_slot, (Match s) => values[s[1]!]!);
    }
    return english;
  }

  static final RegExp _named = RegExp(
    r'^([A-Z][A-Za-z ]*)( ".*")$',
    dotAll: true,
  );

  /// The name of an element with its kind, such as `Text "title"`.
  String element(String name) {
    final RegExpMatch? m = _named.firstMatch(name);
    return m == null ? t(name) : '${t(m[1]!)}${m[2]}';
  }

  static final RegExp _sourceTail = RegExp(r'^(.*?) in "(.*)"(?: at (\d+))?$');

  /// Translation of a diagnostic message ([ReportDiagnostic.summary]),
  /// including parser messages that end with `in "source" at N`.
  String diagnostic(String summary) {
    final String? whole = _table[summary];
    if (whole != null) {
      return whole;
    }
    final RegExpMatch? m = _sourceTail.firstMatch(summary);
    if (m == null || _table.isEmpty) {
      return message(summary);
    }
    final String head = message(m.group(1)!);
    if (head == m.group(1)) {
      return message(summary);
    }
    final String? at = m.group(3);
    return '$head ${t('in')} "${m.group(2)}"'
        '${at == null ? '' : ' ${t('at character')} $at'}';
  }

  /// `3 elements`: [n] with the plural of [noun], an English singular noun
  /// with a known plural in this table (`element`, `variable`, …).
  String count(int n, String noun) {
    final _Plural? p = _plurals[noun];
    if (p == null) {
      return '$n $noun';
    }
    if (languageCode == 'de') {
      return '$n ${n == 1 ? p.german : p.germans}';
    }
    if (!isRtl) {
      return '$n ${n == 1 ? noun : p.english}';
    }
    if (n == 0) {
      return '0 ${p.many}';
    }
    if (n == 1) {
      return '${p.one} ${p.oneSuffix}'.trim();
    }
    if (n == 2) {
      return p.two;
    }
    if (n <= 10) {
      return '$n ${p.few}';
    }
    return '$n ${p.many}';
  }

  /// Label of an enum option or keyword (`contain`, `rtl`, `qr`).
  String option(String option) {
    if (option.isEmpty) {
      return t('None');
    }
    final String? direct = _table[option];
    if (direct != null) {
      return direct;
    }
    switch (option) {
      case 'rtl' || 'ltr' || 'qr' || 'pt' || 'mm' || 'cm' || 'px':
        return t(option.toUpperCase());
      case 'inch':
        return t('IN');
    }
    final String spaced = option.replaceAllMapped(
      RegExp('([a-z])([A-Z0-9])'),
      (Match m) => '${m[1]} ${m[2]!.toLowerCase()}',
    );
    return t(spaced[0].toUpperCase() + spaced.substring(1));
  }

  static const Map<String, _Plural> _plurals = <String, _Plural>{
    'element': _Plural(
      'elements',
      'Element',
      'Elemente',
      'عنصر',
      'واحد',
      'عنصران',
      'عناصر',
      'عنصر',
    ),
    'variable': _Plural(
      'variables',
      'Variable',
      'Variablen',
      'متغير',
      'واحد',
      'متغيران',
      'متغيرات',
      'متغير',
    ),
    'image': _Plural(
      'images',
      'Bild',
      'Bilder',
      'صورة',
      'واحدة',
      'صورتان',
      'صور',
      'صورة',
    ),
    'family': _Plural(
      'families',
      'Familie',
      'Familien',
      'خط',
      'واحد',
      'خطان',
      'خطوط',
      'خطًا',
    ),
    'font': _Plural(
      'fonts',
      'Schrift',
      'Schriften',
      'خط',
      'واحد',
      'خطان',
      'خطوط',
      'خطًا',
    ),
    'band': _Plural(
      'bands',
      'Bereich',
      'Bereiche',
      'شريط',
      'واحد',
      'شريطان',
      'أشرطة',
      'شريطًا',
    ),
    'problem': _Plural(
      'problems',
      'Problem',
      'Probleme',
      'مشكلة',
      'واحدة',
      'مشكلتان',
      'مشاكل',
      'مشكلة',
    ),
    'error': _Plural(
      'errors',
      'Fehler',
      'Fehler',
      'خطأ',
      'واحد',
      'خطآن',
      'أخطاء',
      'خطأ',
    ),
    'warning': _Plural(
      'warnings',
      'Warnung',
      'Warnungen',
      'تحذير',
      'واحد',
      'تحذيران',
      'تحذيرات',
      'تحذيرًا',
    ),
    'row': _Plural(
      'rows',
      'Zeile',
      'Zeilen',
      'صف',
      'واحد',
      'صفان',
      'صفوف',
      'صفًا',
    ),
    'column': _Plural(
      'columns',
      'Spalte',
      'Spalten',
      'عمود',
      'واحد',
      'عمودان',
      'أعمدة',
      'عمودًا',
    ),
    'field': _Plural(
      'fields',
      'Feld',
      'Felder',
      'حقل',
      'واحد',
      'حقلان',
      'حقول',
      'حقلًا',
    ),
    'value': _Plural(
      'values',
      'Wert',
      'Werte',
      'قيمة',
      'واحدة',
      'قيمتان',
      'قيم',
      'قيمة',
    ),
  };

  static const Map<String, String> _arabic = <String, String>{
  'Line {0}: {1:m}': 'السطر {0}: {1:m}',
  'Line {0}': 'السطر {0}',
  '"{0}" has no property "{1}"': 'ليس لـ "{0}" خاصية "{1}"',
  '"{0}" has no "{1}" to change': 'لا يمكن تغيير "{1}" في "{0}"',
  'There is no element "{0}"': 'لا يوجد عنصر "{0}"',
  'There is no table "{0}"': 'لا يوجد جدول "{0}"',
  'There is no "{0}" in the report script': 'لا يوجد "{0}" في برنامج التقرير',
  '"{0}" is not declared; write "var {1} = …"': '"{0}" غير معرّف؛ اكتب "var {1} = …"',
  'To change the variable, write "Variables.{0} = …"': 'لتغيير المتغير اكتب "Variables.{0} = …"',
  '{0}() takes {1} values, not {2}': '{0}() تقبل {1} قيمة وليس {2}',
  '"{0}" has cells 0 to {1}': 'خلايا "{0}" من 0 إلى {1}',
  'A cell has no "{0}" to change': 'لا يمكن تغيير "{0}" في خلية',
  '"{0}" cannot be changed': 'لا يمكن تغيير "{0}"',
  'The data cannot be changed': 'لا يمكن تغيير البيانات',
  'Functions belong in the report script': 'مكان الدوال هو برنامج التقرير',
  'Function "{0}" is declared twice': 'الدالة "{0}" معرّفة مرتين',
  '"{0}" is a reserved name': '"{0}" اسم محجوز',
  '"{0}" is a function of the reports': '"{0}" دالة موجودة في التقارير',
  'This does nothing; assign it or call a function': 'هذا لا يفعل شيئًا؛ أسنده أو استدعِ دالة',
  'A statement is missing': 'تعليمة ناقصة',
  'Scripts': 'البرامج النصية',
  'Edit scripts': 'تحرير البرامج النصية',
  'See, write, and check the scripts of the report': 'عرض برامج التقرير النصية وكتابتها وفحصها',
  'Editable field': 'حقل قابل للتعبئة',
  'A box that the reader of the PDF can fill in.': 'مربع يمكن لقارئ ملف PDF تعبئته.',
  'Check box': 'خانة اختيار',
  'A box that the reader of the PDF can tick.': 'خانة يمكن لقارئ ملف PDF تحديدها.',
  'Editable in PDF': 'قابل للتعبئة في PDF',
  'Check box in PDF': 'خانة اختيار في PDF',
  'Ticked when': 'محددة عندما',
  'never': 'أبدًا',
  'Check and run': 'فحص وتشغيل',
  'Before': 'قبل',
  'After': 'بعد',
  'Search bands and elements': 'البحث في الأشرطة والعناصر',
  'Structure': 'البنية',
  'The bands and elements of the report, as a tree': 'أشرطة التقرير وعناصره على شكل شجرة',
  'Inherited from the base report': 'موروث من التقرير الأساسي',
  'Replaces the script of the base report': 'يحل محل برنامج التقرير الأساسي',
  'Override': 'تجاوز',
  'Show that of the base': 'إظهار برنامج الأساس',
  'Hide that of the base': 'إخفاء برنامج الأساس',
  'Run the script of the base report': 'تشغيل برنامج التقرير الأساسي',
  'The base report has no script here': 'ليس للتقرير الأساسي برنامج هنا',
  'base() is for reports that inherit from another one': 'base() للتقارير التي ترث من تقرير آخر',
  'Only those with a script': 'ذات البرامج النصية فقط',
  'Discard the changes to the scripts?': 'تجاهل تغييرات البرامج النصية؟',
  'Keep editing': 'متابعة التحرير',
  'Discard': 'تجاهل',
  'Save': 'حفظ',
  'Cancel': 'إلغاء',
  'Help': 'مساعدة',
  'Search': 'بحث',
  'Statements': 'التعليمات',
  'Functions': 'الدوال',
  'No mistakes in what is written. "Check and run" also runs the scripts with the preview data.': 'لا أخطاء في المكتوب. "فحص وتشغيل" يشغّل البرامج أيضًا ببيانات المعاينة.',
  'The scripts ran with the preview data without problems.': 'عملت البرامج ببيانات المعاينة دون مشاكل.',
  'Declare a variable': 'تعريف متغير',
  'Condition': 'شرط',
  'Repeat for each row': 'تكرار لكل صف',
  'Repeat with a counter': 'تكرار بعدّاد',
  'Repeat while it is true': 'تكرار ما دام صحيحًا',
  'Function of the report script': 'دالة في برنامج التقرير',
  'Add a message to the warnings': 'إضافة رسالة إلى التحذيرات',
  'Comment': 'تعليق',
  'Ctrl+Space shows what can be written at the cursor.': 'Ctrl+Space يعرض ما يمكن كتابته عند المؤشر.',
    // Problems panel.
    'Problems': 'المشاكل',
    'Unreadable file': 'ملف غير قابل للقراءة',
    'Formula error': 'خطأ في الصيغة',
    'Unknown function': 'دالة غير معروفة',
    'Size or position': 'الحجم أو الموضع',
    'Missing value': 'قيمة ناقصة',
    'Duplicate name': 'اسم مكرر',
    'Script': 'برنامج نصي',
    'SQL query':
        'استعلام SQL',
    'Connection':
        'الاتصال',
    'Parameters':
        'المعاملات',
    'Run query':
        'تشغيل الاستعلام',
    '+ New SQL table': '+ جدول SQL جديد',
    'Edit SQL': 'تحرير SQL',
    'Unknown language "{0}" for dates: use {1}':
        'لغة غير معروفة «{0}» للتواريخ: استخدم {1}',
    'Rotation can be 0, 90, 180 or 270; using {0}':
        'يمكن أن يكون التدوير 0 أو 90 أو 180 أو 270؛ يُستخدم {0}',
    'A turned text cannot be filled in; it prints as text':
        'لا يمكن تعبئة نص مدوّر؛ يُطبع كنص',
    'Year that the week belongs to':
        'السنة التي ينتمي إليها الأسبوع',
    'Week of the year (ISO 8601)':
        'أسبوع السنة (ISO 8601)',
    'Create table':
        'إنشاء الجدول',
    'Put it on the page':
        'ضعه في الصفحة',
    'For each row of':
        'لكل صف من',
    'None: it runs once':
        'لا شيء: يعمل مرة واحدة',
    'Its values:':
        'قيمه:',
    'A list cannot print inside the rows of a table. Print those rows with texts, and then drag the list from Fields':
        'لا يمكن طباعة قائمة داخل صفوف جدول. اطبع تلك الصفوف بنصوص ثم اسحب القائمة من الحقول',
    'Print the rows of "{0}" first, and then drag the list from Fields':
        'اطبع صفوف "{0}" أولاً ثم اسحب القائمة من الحقول',
    'Parameter :{0} is not a column of the row, nor a variable of the report':
        'المعامل :{0} ليس عموداً في الصف ولا متغيراً في التقرير',
    '"{0}" has no rows to run the query for':
        'لا توجد في "{0}" صفوف لتشغيل الاستعلام لها',
    'The query would run more than {0} times':
        'سيعمل الاستعلام أكثر من {0} مرة',
    'Name of the table':
        'اسم الجدول',
    'The query has changed: run it again to see its rows.':
        'تغيّر الاستعلام: شغّله مرة أخرى لعرض صفوفه.',
    'Run the query to see its rows and choose the columns.':
        'شغّل الاستعلام لعرض صفوفه واختيار الأعمدة.',
    'New parameters. The report will ask for them before printing. Give a value to try the query:':
        'معاملات جديدة. سيطلبها التقرير قبل الطباعة. أدخل قيمة لتجربة الاستعلام:',
    'Table from a query':
        'جدول من استعلام',
    'Write a SELECT and put its rows on the page':
        'اكتب استعلام SELECT وضع صفوفه في الصفحة',
    '+ Table from SQL':
        '+ جدول من SQL',
    'Table from SQL':
        'جدول من SQL',
    'Language of dates':
        'لغة التواريخ',
    'Rotation':
        'التدوير',
    'Reading data…': 'جارٍ قراءة البيانات…',
    'Press "Run query" to see the rows and columns of the query.': 'اضغط «تشغيل الاستعلام» لعرض صفوف الاستعلام وأعمدته.',
    'The query gives no rows.': 'لا يعطي الاستعلام أي صفوف.',
    'New SQL table':
        'جدول SQL جديد',
    'Rows come from the SQL query':
        'الصفوف تأتي من استعلام SQL',
    'Reading data':
        'جارٍ قراءة البيانات',
    'The query failed':
        'فشل الاستعلام',
    'Showing the first {0} rows':
        'عرض أول {0} صف',
    'Only one query can run':
        'يمكن تشغيل استعلام واحد فقط',
    'The query is empty':
        'الاستعلام فارغ',
    'A query starts with SELECT or WITH':
        'يبدأ الاستعلام بـ SELECT أو WITH',
    'Queries can only read data: {0} is not allowed':
        'الاستعلامات للقراءة فقط: {0} غير مسموح',
    'The query has no connection':
        'لا يوجد اتصال للاستعلام',
    'Unknown connection "{0}"':
        'اتصال غير معروف "{0}"',
    'Parameter :{0} is not a variable of the report':
        'المعامل :{0} ليس متغيرًا في التقرير',
    'Column "{0}" needs an alias: letters, digits and _':
        'العمود "{0}" يحتاج إلى اسم بديل: حروف وأرقام و _',
    'Column "{0}" is there twice':
        'العمود "{0}" مكرر',
    'Data, variables, and bands to drag onto the report':
        'بيانات ومتغيرات وأشرطة لسحبها إلى التقرير',
    'Add tables with the Data button':
        'أضف الجداول بزر البيانات',
    'This band always prints at the same place':
        'يُطبع هذا الشريط دائمًا في المكان نفسه',
    'That section already has a band of this kind':
        'في ذلك القسم شريط من هذا النوع',
    'Bands of the base report cannot be moved':
        'لا يمكن نقل أشرطة تقرير الأساس',
    'This band does not repeat "{0}", so only one value prints':
        'لا يكرر هذا الشريط "{0}"، لذلك تُطبع قيمة واحدة فقط',
    'This table repeats "{0}", not "{1}"':
        'يكرر هذا الجدول "{0}" وليس "{1}"',
    'Before print': 'قبل الطباعة',
    'After print': 'بعد الطباعة',
    'Report script': 'البرنامج النصي للتقرير',
    'Base report':
        'تقرير الأساس',
    'Inherits from':
        'يرث من',
    'Changed here':
        'تم تغييره هنا',
    'Reset to base':
        'إعادة إلى الأساس',
    'Detach from base':
        'فصل عن الأساس',
    'Elements of the base report cannot be deleted; hide them with Visible when: false':
        'لا يمكن حذف عناصر تقرير الأساس؛ أخفها بشرط الظهور: false',
    'Bands of the base report cannot be removed':
        'لا يمكن إزالة أشرطة تقرير الأساس',
    'Elements of the base report cannot be renamed':
        'لا يمكن إعادة تسمية عناصر تقرير الأساس',
    'Base reports inherit from each other: {0}':
        'تقارير الأساس يرث بعضها من بعض: {0}',
    'Base report "{0}" is missing; its last copy is used':
        'تقرير الأساس "{0}" غير موجود؛ تُستخدم آخر نسخة منه',
    'Base report "{0}" is damaged; its last copy is used: {1:m}':
        'تقرير الأساس "{0}" تالف؛ تُستخدم آخر نسخة منه: {1:m}',
    'The report has errors; its base "{0}" was not updated':
        'في التقرير أخطاء؛ لم يُحدَّث أساسه "{0}"',
    'The report keeps its own file "{0}" instead of the base':
        'يحتفظ التقرير بملفه "{0}" بدلاً من ملف الأساس',
    'Element "{0}" is now "{1}", because the base has that name':
        'صار اسم العنصر "{0}" هو "{1}" لأن الأساس يستخدم ذلك الاسم',
    'Invalid value': 'قيمة غير صالحة',
    'Report structure': 'بنية التقرير',
    'Not supported': 'غير مدعوم',
    'The file is damaged or is not a Quds report.':
        'الملف تالف أو ليس تقرير Quds.',
    'Check the brackets, quotes, and operators of the formula.':
        'راجع الأقواس وعلامات الاقتباس والعمليات في الصيغة.',
    'Check the spelling of the function name.': 'تحقق من كتابة اسم الدالة.',
    'Move or resize the element so it fits its band and the page.':
        'حرّك العنصر أو غيّر حجمه ليتسع داخل الشريط والصفحة.',
    'Fill in the missing value.': 'أدخل القيمة الناقصة.',
    'Give each one a different name.': 'أعطِ كل واحد منها اسمًا مختلفًا.',
    'Enter the value in the form the property expects.':
        'أدخل القيمة بالصيغة التي تتوقعها الخاصية.',
    'Check which band holds the element and which data set it uses.':
        'تحقق من الشريط الذي يحتوي العنصر ومن مجموعة البيانات التي يستخدمها.',
    'This version does not support this part of the file.':
        'هذا الإصدار لا يدعم هذا الجزء من الملف.',
    'Found when the file was opened': 'وُجد عند فتح الملف',
    'Bands': 'الأشرطة',
    'File': 'الملف',
    'Cell': 'الخلية',
    'Footer cell': 'خلية التذييل',
    'Margins': 'الهوامش',
    'Extends below the band height': 'يمتد أسفل ارتفاع الشريط',
    'Extends past the page edge': 'يتجاوز حافة الصفحة',
    'Band is taller than the printable page height':
        'الشريط أطول من الارتفاع القابل للطباعة في الصفحة',
    'No Detail band; data rows will not print':
        'لا يوجد شريط تفاصيل؛ لن تُطبع صفوف البيانات',
    'Group bands need a Detail band': 'أشرطة المجموعات تحتاج شريط تفاصيل',
    'Page header + footer leave no room for content':
        'رأس الصفحة وتذييلها لا يتركان مساحة للمحتوى',
    'Margins leave no printable area': 'الهوامش لا تترك مساحة قابلة للطباعة',
    'dataSet is only used on the Detail band':
        'مجموعة البيانات تُستخدم في شريط التفاصيل فقط',
    'Table outside Detail needs dataSet to repeat rows':
        'الجدول خارج شريط التفاصيل يحتاج مجموعة بيانات لتكرار الصفوف',
    'Table in Detail without a dataSet prints one empty row':
        'الجدول في شريط التفاصيل بدون مجموعة بيانات يطبع صفًا فارغًا واحدًا',
    'Chart in Detail without a dataSet plots one row':
        'المخطط في شريط التفاصيل بدون مجموعة بيانات يرسم صفًا واحدًا',
    'Detail supports one repeating Table':
        'شريط التفاصيل يدعم جدولًا متكررًا واحدًا فقط',
    'Chart has no <Series> or <Point>; it prints empty':
        'المخطط بلا سلاسل أو نقاط؛ سيُطبع فارغًا',
    'Image has no source': 'الصورة بلا مصدر',
    'Image needs width and height': 'الصورة تحتاج عرضًا وارتفاعًا',
    'Barcode needs width and height': 'الباركود يحتاج عرضًا وارتفاعًا',
    'Shape needs width and height': 'الشكل يحتاج عرضًا وارتفاعًا',
    'Chart needs width and height': 'المخطط يحتاج عرضًا وارتفاعًا',
    'No width; using the remaining line width':
        'بلا عرض؛ سيُستخدم باقي عرض السطر',
    'width must not be negative': 'العرض لا يجوز أن يكون سالبًا',
    'height must not be negative': 'الارتفاع لا يجوز أن يكون سالبًا',
    'limit must not be negative': 'الحد لا يجوز أن يكون سالبًا',
    'Expression is empty': 'الصيغة فارغة',
    'Unknown element ignored': 'عنصر غير معروف تم تجاهله',
    'Unknown setting ignored': 'إعداد غير معروف تم تجاهله',
    'Unknown band': 'شريط غير معروف',
    'Band outside <Bands>; accepted': 'شريط خارج قسم الأشرطة؛ تم قبوله',
    'No <Bands> section': 'لا يوجد قسم أشرطة',
    'Empty document': 'المستند فارغ',
    'Root element must be <QudsReport>':
        'العنصر الجذر يجب أن يكون <QudsReport>',
    'Element needs a type': 'العنصر يحتاج نوعًا',
    'Color needs name and value': 'اللون يحتاج اسمًا وقيمة',
    'Duplicate variable name': 'اسم متغير مكرر',
    'Duplicate table': 'جدول مكرر',
    'Duplicate column': 'عمود مكرر',
    'Duplicate field': 'حقل مكرر',
    'Variable needs a name': 'المتغير يحتاج اسمًا',
    'Table needs a name': 'الجدول يحتاج اسمًا',
    'Column needs a name': 'العمود يحتاج اسمًا',
    'Field needs a name': 'الحقل يحتاج اسمًا',
    'Table needs at least one <Column>': 'الجدول يحتاج عمودًا واحدًا على الأقل',
    'Series needs a value expression': 'السلسلة تحتاج صيغة قيمة',
    'Point needs a value': 'النقطة تحتاج قيمة',
    'Data-bound chart needs a category expression':
        'المخطط المرتبط بالبيانات يحتاج صيغة فئة',
    'Unexpected end of expression': 'نهاية غير متوقعة للصيغة',
    'Empty placeholder': 'عنصر نائب فارغ',
    'Unclosed "{{"': 'لم يُغلق "{{"',
    'Unterminated string': 'نص غير مغلق بعلامة اقتباس',
    'Expected a member name after "."': 'متوقع اسم حقل بعد "."',
    'in': 'في',
    'at character': 'عند الحرف',
    // Inspector pages and chrome.
    'Properties': 'الخصائص',
    'Variables': 'المتغيرات',
    'Images': 'الصور',
    'Fonts': 'الخطوط',
    'Diagnostics': 'التشخيص',
    'No problems found.': 'لا توجد مشاكل.',
    'Report properties': 'خصائص التقرير',
    'Shared properties of the selection': 'الخصائص المشتركة للعناصر المحددة',
    'Report settings': 'إعدادات التقرير',
    'Report': 'التقرير',
    'Band': 'الشريط',
    'band': 'شريط',
    'Data': 'البيانات',
    'Column': 'العمود',
    // Element kinds.
    'Text': 'نص',
    'Image': 'صورة',
    'Table': 'جدول',
    'QR code': 'رمز QR',
    'Barcode': 'باركود',
    'Line': 'خط',
    'Ellipse': 'شكل بيضاوي',
    'Rectangle': 'مستطيل',
    'Chart': 'مخطط',
    'Shape': 'شكل',
    // Bands.
    'Report Header': 'رأس التقرير',
    'Page Header': 'رأس الصفحة',
    'Group Header': 'رأس المجموعة',
    'Detail': 'التفاصيل',
    'Group Footer': 'تذييل المجموعة',
    'Page Footer': 'تذييل الصفحة',
    'Report Summary': 'ملخص التقرير',
    'Child': 'شريط تابع',
    'Add child band': 'إضافة شريط تابع',
    'Child if hidden': 'التابع عند الإخفاء',
    'A child band goes below another band: add that one first':
        'الشريط التابع يأتي أسفل شريط آخر: أضف ذلك الشريط أولًا',
    'Column width': 'عرض العمود',
    'Print at bottom': 'الطباعة أسفل الصفحة',
    'Column gap': 'المسافة بين الأعمدة',
    'Fill first': 'التعبئة أولًا',
    'Columns from data':
        'أعمدة من البيانات',
    'Columns from':
        'الأعمدة من',
    'Zone start':
        'بداية المنطقة',
    'Zone width':
        'عرض المنطقة',
    'One for each':
        'عمود لكل قيمة',
    'Sort columns by':
        'ترتيب الأعمدة حسب',
    'Repeat left part':
        'تكرار الجزء الأول',
    'Repeat for each column of…':
        'التكرار لكل عمود من…',
    'One column for each row of':
        'عمود لكل صف من',
    'The columns of the data are not used with a table. Use texts instead':
        'لا تُستخدم أعمدة البيانات مع جدول. استخدم نصوصًا بدلًا من ذلك',
    'The columns of the data need the width of the zone that repeats':
        'تحتاج أعمدة البيانات إلى عرض المنطقة المتكررة',
    'The zone that repeats does not fit between the margins':
        'المنطقة المتكررة لا تتسع بين الهوامش',
    'The columns of the data do not fit between the margins':
        'أعمدة البيانات لا تتسع بين الهوامش',
    'The rows print one below the other when the columns come from the data':
        'تُطبع الصفوف بعضها تحت بعض عندما تأتي الأعمدة من البيانات',
    'Add a detail band first':
        'أضف شريط تفاصيل أولًا',
    'across': 'عرضيًا',
    'down': 'إلى الأسفل',
    'Report header': 'رأس التقرير',
    'Page header': 'رأس الصفحة',
    'Group header': 'رأس المجموعة',
    'Group footer': 'تذييل المجموعة',
    'Page footer': 'تذييل الصفحة',
    'Report summary': 'ملخص التقرير',
    // Property groups.
    'Layout': 'التخطيط',
    'Font': 'الخط',
    'Box': 'الإطار',
    'Style': 'النمط',
    'Paging': 'الترقيم والصفحات',
    'Page': 'الصفحة',
    'Totals': 'الإجماليات',
    'Series': 'السلاسل',
    'Sample data': 'بيانات تجريبية',
    'Fields': 'الحقول',
    'Palette': 'لوحة الألوان',
    // Property labels.
    'Name': 'الاسم',
    'Width': 'العرض',
    'Height': 'الارتفاع',
    'Visible when': 'يظهر عندما',
    'Source': 'المصدر',
    'Fit': 'الملاءمة',
    'Symbology': 'نوع الرمز',
    'Show text': 'إظهار النص',
    'Font size': 'حجم الخط',
    'Color': 'اللون',
    'Background': 'الخلفية',
    'Kind': 'النوع',
    'Stroke': 'الحد',
    'Stroke width': 'سماكة الحد',
    'Line style': 'نمط الخط',
    'Rising': 'صاعد',
    'Fill': 'التعبئة',
    'Corner radius': 'نصف قطر الزاوية',
    'Chart type': 'نوع المخطط',
    'Percent stacked bar': 'أعمدة مكدسة 100٪',
    'Stacked area': 'مساحة مكدسة',
    'Combo': 'عمود وخط',
    'Waterfall': 'شلال',
    'Gauge': 'مقياس',
    'Bullet': 'رصاصة',
    'Funnel': 'قمع',
    'Shape map': 'خريطة أشكال',
    'Map': 'خريطة',
    'Remove map file': 'حذف ملف الخريطة',
    'Region color': 'لون المنطقة',
    'Row.color — #hex or a palette name for each region':
        'Row.color — لون #hex أو اسم من لوحة الألوان لكل منطقة',
    'This file is not longitude and latitude. Reproject it to WGS84 (EPSG:4326) and import it again.':
        'هذا الملف ليس بخطوط الطول والعرض. أعد إسقاطه إلى WGS84 (EPSG:4326) ثم استورده من جديد.',
    'Shapes': 'الأشكال',
    'Region key': 'مفتاح المنطقة',
    'LY, LBY, or Libya': 'LY أو LBY أو Libya أو ليبيا',
    'Row.code — the column that matches the shape key':
        'Row.code — العمود الذي يطابق مفتاح الشكل',
    'Row.amount — the number colored on each region':
        'Row.amount — الرقم الذي يلوّن كل منطقة',
    'Shape key field': 'حقل مفتاح الشكل',
    'Attribute that matches the table, such as a district code':
        'عمود الملف الذي يطابق الجدول، مثل رمز الحي',
    'Label field': 'حقل التسمية',
    'The column drawn on each region': 'العمود الذي يُرسم اسماً لكل منطقة',
    'A map column, or a formula such as CONCAT(name, "\\n", code) or CONCAT(Row.name, "\\n", Row.code)':
        'عمود من ملف الخريطة، أو صيغة مثل CONCAT(name, "\\n", code) أو CONCAT(Row.name, "\\n", Row.code)',
    'Region labels': 'تسميات المناطق',
    'Low color': 'لون القيمة الصغرى',
    'High color': 'لون القيمة الكبرى',
    'Empty color': 'لون بلا قيمة',
    'Import shapes…': 'استيراد أشكال…',
    'world': 'دول العالم',
    'Scatter': 'نقطي',
    'Bubble': 'فقاعات',
    'Radar': 'رادار',
    'Heatmap': 'خريطة حرارة',
    'Sparkline': 'شرارة',
    'Extruded bar': 'عمود مجسّم',
    'Extruded pie': 'دائري مجسّم',
    'Extruded donut': 'حلقي مجسّم',
    'Plot': 'الرسم',
    'Smooth': 'منحني ناعم',
    'Markers': 'علامات',
    'On': 'ظاهر',
    'Off': 'مخفي',
    'Marker size': 'حجم العلامة',
    'Line width': 'سماكة الخط',
    'Depth': 'العمق',
    'Skew': 'الميل',
    'Hole': 'فتحة الوسط',
    'Start angle': 'زاوية البداية',
    'Axis minimum': 'أدنى المحور',
    'Axis maximum': 'أعلى المحور',
    'Secondary minimum': 'أدنى المحور الثاني',
    'Secondary maximum': 'أعلى المحور الثاني',
    'Target': 'الهدف',
    'Range bands': 'نطاقات القياس',
    'Percent labels': 'تسميات نسبية',
    'Last is total': 'الأخير إجمالي',
    'Increase color': 'لون الزيادة',
    'Decrease color': 'لون النقص',
    'Total color': 'لون الإجمالي',
    'Series style': 'شكل السلسلة',
    'Secondary axis': 'المحور الثاني',
    'X value': 'قيمة س',
    'Size value': 'قيمة الحجم',
    'Point total': 'إجمالي',
    'Title': 'العنوان',
    'Chart title': 'عنوان المخطط',
    'Legend': 'وسيلة الإيضاح',
    'Value labels': 'تسميات القيم',
    'Grid lines': 'خطوط الشبكة',
    'Axes': 'المحاور',
    'Value format': 'تنسيق القيمة',
    'Data set': 'مجموعة البيانات',
    'Category': 'الفئة',
    'Aggregate': 'التجميع',
    'Sort by': 'ترتيب حسب',
    'Descending': 'تنازلي',
    'Top N (0 = all)': 'أعلى N (0 = الكل)',
    'Static points': 'نقاط ثابتة',
    'Series (0 = static points)': 'السلاسل (0 = نقاط ثابتة)',
    'Font family': 'عائلة الخط',
    'Text color': 'لون النص',
    'Value': 'القيمة',
    'Ask before preview': 'اسأل قبل المعاينة',
    'Required': 'مطلوب',
    'Label': 'التسمية',
    'Border color': 'لون الإطار',
    'Border width': 'سماكة الإطار',
    'Format': 'التنسيق',
    'Align': 'المحاذاة',
    'Vertical align': 'المحاذاة العمودية',
    'Direction': 'الاتجاه',
    'Can grow': 'يتمدد',
    'En': 'الإنجليزية',
    'Ca': 'الكتالونية',
    'Es': 'الإسبانية',
    'Fr': 'الفرنسية',
    'De': 'الألمانية',
    'Ar': 'العربية',
    'Can leave the band': 'يمكنه تجاوز الشريط',
    'Can shrink': 'ينكمش',
    'Stretch to band': 'تمديد إلى ارتفاع الشريط',
    'Hide zeros': 'إخفاء الأصفار',
    'Format tags': 'وسوم التنسيق',
    'Hide repeated': 'إخفاء المكرر',
    'Print times': 'عدد مرات الطباعة',
    'Another page or subreport has that name': 'صفحة أو تقرير فرعي آخر له هذا الاسم',
    'A page name has letters without accents, digits, - and _': 'يتكون اسم الصفحة من حروف بلا علامات وأرقام و - و _',
    'Add page': 'إضافة صفحة',
    'Page options': 'خيارات الصفحة',
    'Duplicate page': 'تكرار الصفحة',
    'Move page before': 'نقل الصفحة إلى الأمام',
    'Move page after': 'نقل الصفحة إلى الخلف',
    'Delete page': 'حذف الصفحة',
    'Name, size and when it prints': 'الاسم والحجم ومتى تطبع',
    'Restart page numbers': 'إعادة ترقيم الصفحات',
    'This page cannot be read': 'لا يمكن قراءة هذه الصفحة',
    'Add group inside': 'إضافة مجموعة داخلية',
    'Add titles or group above': 'إضافة عناوين أو مجموعة أعلى',
    'Group number': 'رقم المجموعة',
    'This list has too many groups': 'هذه القائمة بها مجموعات كثيرة جدًا',
    'The groups of the base report cannot be changed': 'لا يمكن تغيير مجموعات التقرير الأساسي',
    'Endless paper': 'ورق متصل',
    'Watermark': 'علامة مائية',
    'Data matrix': 'رمز Data Matrix',
    'Gs1 data matrix': 'رمز GS1 Data Matrix',
    'once': 'مرة واحدة',
    'Border left': 'الإطار الأيسر',
    'Border top': 'الإطار العلوي',
    'Border right': 'الإطار الأيمن',
    'Border bottom': 'الإطار السفلي',
    'Word wrap': 'التفاف النص',
    'Padding': 'الحشوة',
    'Line spacing': 'تباعد الأسطر',
    'Family': 'العائلة',
    'Size': 'الحجم',
    'Bold': 'عريض',
    'Italic': 'مائل',
    'Underline': 'تسطير',
    'Columns': 'الأعمدة',
    'Show header': 'إظهار الرأس',
    'Repeat header': 'تكرار الرأس',
    'Show grid': 'إظهار الشبكة',
    'Totals row': 'صف الإجماليات',
    'Row height': 'ارتفاع الصف',
    'Header height': 'ارتفاع الرأس',
    'Cell padding': 'حشوة الخلية',
    'Header font size': 'حجم خط الرأس',
    'Bold header': 'رأس عريض',
    'Header fill': 'تعبئة الرأس',
    'Header text': 'نص الرأس',
    'Stripe fill': 'تعبئة الصفوف المتناوبة',
    'Grid color': 'لون الشبكة',
    'Grid width': 'سماكة الشبكة',
    'Header': 'الرأس',
    'Field': 'الحقل',
    'Filter': 'التصفية',
    'Group by': 'تجميع حسب',
    'Print on first page': 'الطباعة في الصفحة الأولى',
    'Print on last page': 'الطباعة في الصفحة الأخيرة',
    'New page before': 'صفحة جديدة قبله',
    'New page after': 'صفحة جديدة بعده',
    'Keep together': 'إبقاؤه متصلًا',
    'Repeat on every page': 'التكرار في كل صفحة',
    'Right to left': 'من اليمين لليسار',
    'Mirror layout in RTL': 'عكس التخطيط في RTL',
    'Default font': 'الخط الافتراضي',
    'Default font size': 'حجم الخط الافتراضي',
    'Unit': 'الوحدة',
    'Page size': 'حجم الصفحة',
    'Orientation': 'الاتجاه',
    'X measured from': 'قياس X من',
    'X (RTL)': 'X (من اليمين)',
    'Type': 'النوع',
    'Insert format': 'تنسيق الإدراج',
    'Description': 'الوصف',
    'Formula': 'الصيغة',
    'Error': 'خطأ',
    'Row': 'الصف',
    'Items': 'العناصر',
    'Date': 'تاريخ',
    // Hints.
    'auto': 'تلقائي',
    'inherit': 'موروث',
    'none': 'بدون',
    'always': 'دائمًا',
    'all rows': 'كل الصفوف',
    'text, {{ }} allowed': 'نص، ويُسمح بـ {{ }}',
    'shown in autocomplete': 'يظهر في الإكمال التلقائي',
    'comma separated colors': 'ألوان مفصولة بفواصل',
    'Embedded image name, data URI, or {{expression}}':
        'اسم صورة مضمّنة أو data URI أو {{تعبير}}',
    'Letters, digits, _ and -; used as <Image source="…">':
        'حروف وأرقام و_ و-؛ يُستخدم في <Image source="…">',
    'Filter installed fonts': 'ابحث في الخطوط المثبتة',
    'Type to search': 'اكتب للبحث',
    'stored values': 'قيم مخزنة',
    'qty * price — columns of this table by name':
        'qty * price — أعمدة هذا الجدول بالاسم مباشرة',
    // Options.
    'None': 'بدون',
    'Auto': 'تلقائي',
    'RTL': 'يمين ← يسار',
    'LTR': 'يسار ← يمين',
    'QR': 'QR',
    'PT': 'نقطة',
    'MM': 'مم',
    'CM': 'سم',
    'PX': 'بكسل',
    'IN': 'إنش',
    'Left': 'يسار',
    'Right': 'يمين',
    'Center': 'وسط',
    'Top': 'أعلى',
    'Middle': 'منتصف',
    'Bottom': 'أسفل',
    'Justify': 'ضبط',
    'Start': 'البداية',
    'End': 'النهاية',
    'Contain': 'احتواء',
    'Cover': 'تغطية',
    'Fill width': 'ملء العرض',
    'Stretch': 'تمديد',
    'Portrait': 'عمودي',
    'Landscape': 'أفقي',
    'Solid': 'متصل',
    'Dashed': 'متقطع',
    'Dotted': 'منقط',
    'Double': 'مزدوج',
    'Rounded rectangle': 'مستطيل بزوايا دائرية',
    'Bar': 'أعمدة',
    'Column chart': 'أعمدة',
    'Pie': 'دائري',
    'Donut': 'حلقي',
    'Area': 'مساحي',
    'Sum': 'المجموع',
    'Count': 'العدد',
    'Average': 'المتوسط',
    'Min': 'الأدنى',
    'Max': 'الأعلى',
    'Number': 'رقم',
    'Boolean': 'منطقي',
    'List': 'قائمة',
    'Expression': 'تعبير',
    'Currency': 'عملة',
    'Percent': 'نسبة مئوية',
    'Integer': 'عدد صحيح',
    'Decimal': 'عدد عشري',
    // Actions.
    'Remove': 'حذف',
    'Delete': 'حذف',
    'Rename': 'إعادة تسمية',
    'Add color': 'إضافة لون',
    'Add variable': 'إضافة متغير',
    'Insert into report': 'إدراج في التقرير',
    'Import image…': 'استيراد صورة…',
    'Replace image…': 'استبدال الصورة…',
    'Replace': 'استبدال',
    'The chosen file is not a PNG or JPEG image':
        'الملف المختار ليس صورة PNG أو JPEG',
    'Import font file…': 'استيراد ملف خط…',
    'Remove image': 'حذف الصورة',
    'Remove font': 'حذف الخط',
    'Remove variable': 'حذف المتغير',
    'Embed': 'تضمين',
    'Embedding…': 'جارٍ التضمين…',
    'New field': 'حقل جديد',
    'Delete field': 'حذف الحقل',
    'Add row': 'إضافة صف',
    'Add column': 'إضافة عمود',
    'Add calculated column': 'إضافة عمود محسوب',
    'Add constant column': 'إضافة عمود ثابت',
    'Value on every row': 'قيمة لكل الصفوف',
    'Writes this into every row': 'تُكتب هذه القيمة في كل الصفوف',
    'Attributes of the map file': 'خصائص ملف الخريطة',
    'Rows come from the map file': 'الصفوف تأتي من ملف الخريطة',
    'This table comes from the map file. Remove the map file to drop it.':
        'هذا الجدول من ملف الخريطة. احذف ملف الخريطة لإزالته.',
    'Delete table': 'حذف الجدول',
    'Delete column': 'حذف العمود',
    'New table': 'جدول جديد',
    'Import CSV / JSON…': 'استيراد CSV / JSON…',
    'Discard sample data': 'تجاهل البيانات التجريبية',
    'Add field': 'إضافة حقل',
    'Remove last column': 'حذف آخر عمود',
    // Fonts page.
    'Embedded fonts': 'الخطوط المضمّنة',
    'Add a font': 'إضافة خط',
    'Installed font…': 'خط مثبّت…',
    'Add an installed font': 'إضافة خط مثبّت على الجهاز',
    'Search installed fonts': 'ابحث في خطوط الجهاز',
    'Type to search, then pick a font': 'اكتب للبحث ثم اختر خطًا',
    'No embedded fonts yet': 'لا توجد خطوط مضمّنة بعد',
    'Embedded fonts are saved inside the .qrep so the report looks the same on every machine.':
        'الخطوط المضمّنة تُحفظ داخل ملف ‎.qrep‎ ليظهر التقرير بنفس الشكل على أي جهاز.',
    'Report default': 'الخط الافتراضي للتقرير',
    'Make report default': 'اجعله الخط الافتراضي',
    'Used by': 'مستخدم في',
    'All text without its own font': 'كل نص بلا خط خاص',
    'No elements': 'لا عناصر',
    'Regular': 'عادي',
    'Regular + Bold': 'عادي + عريض',
    'In this report': 'في هذا التقرير',
    'Installed on this device': 'مثبّت على الجهاز',
    'Built in': 'مدمج',
    'Looking for installed fonts…': 'جارٍ البحث عن الخطوط المثبتة…',
    'No installed font matches': 'لا يوجد خط مثبّت مطابق',
    'No embeddable TrueType fonts found':
        'لم يُعثر على خطوط TrueType قابلة للتضمين',
    'Could not list installed fonts': 'تعذّر عرض الخطوط المثبتة',
    // Images page.
    'Embedded images': 'الصور المضمّنة',
    'No embedded images yet': 'لا توجد صور مضمّنة بعد',
    'Imported images are saved inside the .qrep.':
        'الصور المستوردة تُحفظ داخل ملف ‎.qrep‎.',
    'No embedded images. The host app has not enabled image import.':
        'لا توجد صور مضمّنة، والتطبيق لم يفعّل استيراد الصور.',
    // Variables page.
    'Template variables': 'متغيرات القالب',
    'New folder': 'مجلد جديد',
    'Expand all': 'توسيع الكل',
    'Collapse all': 'طي الكل',
    'Variable': 'متغير',
    'Folder': 'مجلد',
    'Folder name': 'اسم المجلد',
    'Add variable here': 'إضافة متغير هنا',
    'Delete folder': 'حذف المجلد',
    'Select a variable or folder to edit it.':
        'اختر متغيرًا أو مجلدًا لتعديله.',
    'No template variables yet': 'لا توجد متغيرات بعد',
    'Variables hold values you reuse across the report, such as a company name or a tax rate. Use dots to group them: stats.sum.':
        'المتغيرات تحفظ قيمًا تتكرر في التقرير مثل اسم الشركة أو نسبة الضريبة. استخدم النقطة لتجميعها: stats.sum.',
    'No template variables.': 'لا توجد متغيرات.',
    'Reference': 'المرجع',
    // Toolbar and menus.
    'Templates': 'القوالب',
    'Start from a ready-made report': 'ابدأ من تقرير جاهز',
    'Insert or edit template variables': 'إدراج المتغيرات أو تعديلها',
    'Blank report': 'تقرير فارغ',
    'New variable…': 'متغير جديد…',
    'Edit variables': 'تعديل المتغيرات',
    'Insert at the caret': 'إدراج عند المؤشر',
    'Insert as a text box': 'إدراج كمربع نص',
    'Select (Esc)': 'تحديد (Esc)',
    'Insert': 'إدراج',
    'Pick, move, and resize what is already on the page.':
        'اختر ما على الصفحة ثم حرّكه أو غيّر مقاسه.',
    'Fixed words, or a field such as {{Data.customer}}.':
        'نص ثابت، أو حقل مثل {{Data.customer}}.',
    'Page number': 'رقم الصفحة',
    'Prints the number of this page.': 'يطبع رقم هذه الصفحة.',
    'Page count': 'عدد الصفحات',
    'This page and the page count, such as 2 / 5.':
        'هذه الصفحة وعدد الصفحات، مثل 2 / 5.',
    'Print date': 'تاريخ الطباعة',
    'The date the report is printed.': 'تاريخ طباعة التقرير.',
    'Report name': 'اسم التقرير',
    'The name stored on the report.': 'الاسم المحفوظ على التقرير.',
    'Row number': 'رقم الصف',
    '1, 2, 3… for the current record. Place it in the detail band.':
        '١، ٢، ٣… للسجل الحالي. ضعه في شريط التفاصيل.',
    'Column total': 'مجموع العمود',
    'The sum of a column. Change Row.total to your own field.':
        'مجموع عمود. غيّر Row.total إلى اسم حقلك.',
    'Signature': 'التوقيع',
    'A line to sign on, with a caption underneath.':
        'خط للتوقيع، وتحته عبارة توضيحية.',
    'A picture. Import a PNG or JPEG and it is stored inside the report.':
        'صورة. استورد PNG أو JPEG فتُحفظ داخل التقرير.',
    'One row for every record. Bind each column to a field.':
        'صف لكل سجل. اربط كل عمود بحقل.',
    'A Code 128, GS1-128, Code 39 or EAN-13 barcode from a number or a field.':
        'باركود Code 128, GS1-128, Code 39, EAN-13 من رقم أو من حقل.',
    'A QR code or Data Matrix for a link, a reference, or a field.':
        'رمز مربّع لرابط أو مرجع أو حقل.',
    'A straight rule for separators and underlines.':
        'خط مستقيم للفواصل والتسطير.',
    'A box. Fill it, or leave it as an outline.':
        'صندوق. عبّئه أو اتركه إطارًا فقط.',
    'Rounded box': 'صندوق دائري الزوايا',
    'A box with rounded corners, for a card or a frame.':
        'صندوق بزوايا دائرية، لبطاقة أو إطار.',
    'A circle or an oval.': 'دائرة أو شكل بيضوي.',
    'Columns, lines, pies, and the other charts, bound to a table.':
        'أعمدة وخطوط ودوائر وبقية المخططات، مربوطة بجدول.',
    'Regions from a shape file. Color each one from a column, joined by a key.':
        'مناطق من ملف أشكال. لوّن كل منطقة من عمود، والربط بالمفتاح.',
    'Text box': 'مربع نص',
    'Repeating table': 'جدول متكرر',
    'Undo (Ctrl+Z)': 'تراجع (Ctrl+Z)',
    'Redo (Ctrl+Y)': 'إعادة (Ctrl+Y)',
    'Duplicate (Ctrl+D)': 'تكرار (Ctrl+D)',
    'Delete (Del)': 'حذف (Del)',
    'Add band': 'إضافة شريط',
    'Grid and snapping': 'الشبكة والالتقاط',
    'Zoom out (Ctrl+-)': 'تصغير (Ctrl+-)',
    'Zoom in (Ctrl+=)': 'تكبير (Ctrl+=)',
    'Fit page width': 'ملاءمة عرض الصفحة',
    'Export with preview data': 'تصدير ببيانات المعاينة',
    'Export': 'تصدير',
    'PDF document': 'مستند PDF',
    'Excel workbook': 'مصنف Excel',
    'Word document': 'مستند Word',
    'Rich Text': 'نص منسق',
    'Formatted text from a field of the data that holds a .docx or RTF, such as the notes of a line.':
        'نص منسق من حقل في البيانات يحتوي على ملف .docx أو RTF، مثل ملاحظات السطر.',
    'Field with the .docx or RTF, such as {{item.notes}}':
        'الحقل الذي فيه ملف .docx أو RTF، مثل {{item.notes}}',
    'A small report inside this one. Double-click it to edit what it prints.':
        'تقرير صغير داخل هذا التقرير. انقر عليه نقرًا مزدوجًا لتحرير ما يطبعه.',
    'Edit content…': 'تحرير المحتوى…',
    'Back to the report': 'العودة إلى التقرير',
    'This subreport cannot be read': 'تعذرت قراءة هذا التقرير الفرعي',
    'Prints inside': 'يطبع داخل',
    'Level must be a whole number': 'يجب أن يكون المستوى عددًا صحيحًا',
    'There is no detail band above to print this one inside':
        'لا يوجد شريط تفاصيل أعلاه ليطبع هذا الشريط داخله',
    'The detail band above has a table: nothing can print inside its rows. Use texts instead of a table':
        'شريط التفاصيل أعلاه فيه جدول: لا يمكن طباعة شيء داخل صفوفه. استخدم نصوصًا بدلًا من الجدول',
    'A list cannot print inside the rows of a table':
        'لا يمكن طباعة قائمة داخل صفوف جدول',
    'Align left': 'محاذاة لليسار',
    'Align centers': 'توسيط أفقي',
    'Align right': 'محاذاة لليمين',
    'Align top': 'محاذاة للأعلى',
    'Align middles': 'توسيط عمودي',
    'Align bottom': 'محاذاة للأسفل',
    'Same width': 'نفس العرض',
    'Same height': 'نفس الارتفاع',
    'Design': 'تصميم',
    'Preview': 'معاينة',
    'Live preview (F5)': 'معاينة حية (F5)',
    'Back to design (F5)': 'رجوع للتصميم (F5)',
    'Back to design (F6)': 'رجوع للتصميم (F6)',
    'Explore and edit the report data (F6)':
        'استعراض بيانات التقرير وتعديلها (F6)',
    'Edit text': 'تعديل النص',
    'Cut': 'قص',
    'Copy': 'نسخ',
    'Paste': 'لصق',
    'Duplicate': 'تكرار',
    'Bring to front': 'إحضار للأمام',
    'Send to back': 'إرسال للخلف',
    'Edit cell': 'تعديل الخلية',
    'Clear cell': 'مسح الخلية',
    'Insert row above': 'إدراج صف أعلاه',
    'Insert row below': 'إدراج صف أسفله',
    'Delete row': 'حذف الصف',
    'No template variables yet.': 'لا توجد متغيرات بعد.',
    'No color': 'بلا لون',
    'TEMPLATE PALETTE': 'ألوان القالب',
    'THEME COLORS': 'ألوان السمة',
    'STANDARD COLORS': 'ألوان قياسية',
    'Nothing to preview': 'لا يوجد ما يُعرض',
    // Data explorer.
    'The preview data comes from the host app and is read-only':
        'بيانات المعاينة من التطبيق وهي للقراءة فقط',
    'JSON data must be an object or an array of objects':
        'بيانات JSON يجب أن تكون كائنًا أو مصفوفة كائنات',
    'Supplied by the host app (read-only)': 'من التطبيق (للقراءة فقط)',
    'Saved with the report': 'محفوظة مع التقرير',
    'Generated from the layout; edits save it with the report':
        'مولّدة من التخطيط؛ أي تعديل يحفظها مع التقرير',
    'No single-value fields. Add one with "+ Field".':
        'لا توجد حقول مفردة. أضف حقلًا بزر «+ حقل».',
    'The host data has no rows for this table.':
        'بيانات التطبيق لا تحتوي صفوفًا لهذا الجدول.',
    'Select a single element to rename it': 'حدد عنصرًا واحدًا لإعادة تسميته',
    'saved in the .qrep': 'محفوظة داخل ملف ‎.qrep‎',
    'No matching fonts': 'لا توجد خطوط مطابقة',
    'Point': 'النقطة',
    'Remove band': 'حذف الشريط',
    'ReportHeader': 'رأس التقرير',
    'PageHeader': 'رأس الصفحة',
    'GroupHeader': 'رأس المجموعة',
    'GroupFooter': 'تذييل المجموعة',
    'PageFooter': 'تذييل الصفحة',
    'ReportSummary': 'ملخص التقرير',
    'calculated': 'محسوب',
    'read-only': 'للقراءة فقط',
    'host data (read-only)': 'بيانات التطبيق (للقراءة فقط)',
    'Export failed': 'فشل التصدير',
    'Print': 'طباعة',
    'Print with preview data (Ctrl+P)': 'طباعة ببيانات المعاينة (Ctrl+P)',
    'Preparing to print': 'جارٍ تجهيز الطباعة',
    'Print failed': 'فشلت الطباعة',
    'Distribute horizontally': 'توزيع أفقي',
    'Distribute vertically': 'توزيع عمودي',
    'DATA': 'البيانات',
    'Field Explorer': 'مستكشف الحقول',
    'Database Fields': 'حقول قاعدة البيانات',
    '+ Formula': '+ صيغة',
    'Add a table before a formula field': 'أضف جدولاً قبل الحقل الاحتسابي',
    '+ Field': '+ حقل',
    '+ Row': '+ صف',
    '+ Column': '+ عمود',
    'ƒx Column': 'ƒx عمود',
    'Import…': 'استيراد…',
    'host data · read-only': 'بيانات التطبيق · للقراءة فقط',
    'sample data': 'بيانات تجريبية',
    'generated': 'مولّدة',
    'This table has no columns yet. Add a column or import a CSV or JSON file.':
        'هذا الجدول بلا أعمدة بعد. أضف عمودًا أو استورد ملف CSV أو JSON.',
    'No rows yet. Add a row with "+ Row" or import a CSV / JSON file.':
        'لا توجد صفوف بعد. أضف صفًا بزر «+ صف» أو استورد ملف CSV / JSON.',
    'Report data explorer': 'مستعرض بيانات التقرير',
    // Tooltips of inspector buttons.
    'Collapse': 'طي',
    'Expand': 'توسيع',
    'Increase': 'زيادة',
    'Decrease': 'إنقاص',
    'Pick a color': 'اختر لونًا',
    'Suggestions': 'اقتراحات',
    // Labels added with the German texts.
    'Margin': 'هامش',
    'Horizontal bar': 'أشرطة أفقية',
    'Stacked bar': 'أعمدة مكدسة',
    'Avg': 'المتوسط',
    'First': 'الأول',
    'Last': 'الأخير',
    'Top margin': 'الهامش العلوي',
    'Bottom margin': 'الهامش السفلي',
    'Left margin': 'الهامش الأيسر',
    'Right margin': 'الهامش الأيمن',
    'name=#RRGGBB': 'الاسم=#RRGGBB',
    '+ New table': '+ جدول جديد',
    'No embedded images': 'لا توجد صور مضمّنة',
    'Section': 'قسم',
    'Another detail table, with its own data set.':
        'جدول تفاصيل آخر بمجموعة بيانات خاصة به.',
    'Crosstab': 'جدول تقاطعي',
    'Rows by one field, columns by another, with a total.':
        'صفوف بحسب حقل وأعمدة بحسب حقل آخر، مع إجمالي.',
    'Subreport': 'تقرير فرعي',
    'A .docx or .rtf printed with its own formatting, over the pages it needs.':
        'ملف ‎.docx أو ‎.rtf يُطبع بتنسيقه الخاص على ما يلزم من صفحات.',
    'Embedded document name, or {{expression}} with a .docx or RTF':
        'اسم مستند مضمّن، أو {{تعبير}} يعطي ملف ‎.docx أو RTF',
    'Import Word document…':
        'استيراد مستند Word…',
    'Replace Word document…':
        'استبدال مستند Word…',
    'The chosen file is not a Word document (.docx or .rtf)':
        'الملف المختار ليس مستند Word ‏(.docx أو .rtf)',
    'A child template stored in the same report file.':
        'قالب فرعي محفوظ في ملف التقرير نفسه.',
    'Row field': 'حقل الصفوف',
    'Column field': 'حقل الأعمدة',
    'Value field': 'حقل القيم',
    'Max columns': 'أقصى عدد للأعمدة',
    'Template': 'القالب',
    'Bold Italic': 'عريض مائل',
    'No bands yet. Right-click the page to add a band.':
        'لا توجد أشرطة بعد. انقر الصفحة بالزر الأيمن لإضافة شريط.',
    'Report designer canvas': 'لوحة تصميم التقرير',
    'Report preview': 'معاينة التقرير',
    // Bundled templates.
    'Sales': 'المبيعات',
    'Finance': 'المالية',
    'Inventory': 'المخزون',
    'Analytics': 'التحليلات',
    'Human resources': 'الموارد البشرية',
    'Sales order': 'أمر بيع',
    'VAT sales invoice': 'فاتورة مبيعات ضريبية',
    'Commercial invoice': 'فاتورة تجارية',
    'Product catalog': 'كتالوج المنتجات',
    'Customer account statement': 'كشف حساب عميل',
    'Receipt voucher': 'سند قبض',
    'Inventory status': 'تقرير حالة المخزون',
    'Sales performance dashboard': 'لوحة أداء المبيعات',
    'Chart gallery': 'معرض المخططات',
    'Certificate of appreciation': 'شهادة شكر وتقدير',
    'Class certificates': 'شهادات صف دراسي',
    'Sales order that asks for the customer, purchase order, and delivery date, then prints a rich confirmation, an italic note, an EAN-13 code, a nested delivery schedule, the item table, and a branch crosstab.':
        'أمر بيع يسأل عن العميل ورقم أمر الشراء وتاريخ التسليم، ثم يطبع تأكيدًا منسقًا وملاحظة مائلة ورمز EAN-13 وجدول تسليم متداخلًا وجدول الأصناف وجدولًا تقاطعيًا للفروع.',
    'Tax invoice with logo, seller and customer blocks, QR code, item table, discount and VAT totals, amount in words, stamp and signature.':
        'فاتورة ضريبية بشعار وبيانات البائع والعميل ورمز QR وجدول الأصناف وإجماليات الخصم والضريبة والمبلغ كتابةً والختم والتوقيع.',
    'Modern invoice with logo, bill-to / ship-to, Code 128 invoice barcode, tax and shipping totals, and payment details.':
        'فاتورة حديثة بشعار وعنواني الفوترة والشحن وباركود Code 128 وإجماليات الضريبة والشحن وبيانات الدفع.',
    'Price list with a product photo per row (saved in the report), grouped by category, with stock status and terms.':
        'قائمة أسعار بصورة لكل منتج (محفوظة في التقرير)، مجمّعة حسب الفئة، مع حالة المخزون والشروط.',
    'Debit / credit / running balance table with totals, balance summary cards, closing balance in words, and a balance trend chart.':
        'جدول مدين ودائن ورصيد جارٍ مع الإجماليات وبطاقات ملخص الرصيد والرصيد الختامي كتابةً ومخطط لاتجاه الرصيد.',
    'A5 landscape receipt voucher: logo, amount box, received-from, amount in words, payment method, stamp, and three signatures.':
        'سند قبض A5 أفقي: شعار وخانة المبلغ والمستلم منه والمبلغ كتابةً وطريقة الدفع والختم وثلاثة توقيعات.',
    'Stock KPIs, top items by value, value share by category, then items grouped by category with reorder status and subtotals.':
        'مؤشرات المخزون وأعلى الأصناف قيمةً وحصة كل فئة، ثم الأصناف مجمّعة حسب الفئة مع حالة إعادة الطلب والمجاميع الفرعية.',
    'KPI cards, revenue-vs-target bars, category donut, orders trend, region ranking, then order details grouped by region.':
        'بطاقات مؤشرات وأعمدة الإيراد مقابل الهدف وحلقة الفئات واتجاه الطلبات وترتيب المناطق، ثم تفاصيل الطلبات مجمّعة حسب المنطقة.',
    'Every chart type, then a world shape map colored from a separate countries table (ISO code and revenue).':
        'كل أنواع المخططات، ثم خريطة عالم ملوّنة من جدول دول منفصل (رمز ISO والإيراد).',
    'A4 landscape certificate with logo, gold seal, stamp, and signature saved in the report.':
        'شهادة A4 أفقية بشعار وختم ذهبي وختم وتوقيع محفوظة في التقرير.',
    'One A4 landscape certificate per row of the students table. Preview and PDF export print a page for every student.':
        'شهادة A4 أفقية لكل صف في جدول الطلاب. تطبع المعاينة وتصدير PDF صفحة لكل طالب.',
    // Messages with values: {0} stays as it is, {0:t} is a word to translate,
    // {0:m} another message and {0:e} the name of an element.
    'Loaded "{0}"': 'تم تحميل "{0}"',
    'Exporting {0}…': 'جارٍ تصدير {0}…',
    'Exported {0} ({1})': 'تم تصدير {0} ({1})',
    'Page {0} of {1}': 'الصفحة {0} من {1}',
    '{0} warning: {1:m}': '{0} تحذير: {1:m}',
    '{0} warnings: {1:m}': 'التحذيرات {0}: {1:m}',
    'Delete row {0}': 'حذف الصف {0}',
    'Rename column "{0}"': 'إعادة تسمية العمود "{0}"',
    'Fonts unavailable: {0:m}': 'الخطوط غير متاحة: {0:m}',
    'Could not load {0}: {1:m}': 'تعذّر تحميل {0}: {1:m}',
    'Could not embed {0}: {1:m}': 'تعذّر تضمين {0}: {1:m}',
    'Embedded {0}': 'تم تضمين {0}',
    '{0} has no regular or bold TrueType face':
        'لا يحتوي {0} على وجه TrueType عادي أو عريض',
    'Invalid JSON: {0}': 'JSON غير صالح: {0}',
    'Imported 1 row into {0}': 'تم استيراد صف واحد إلى {0}',
    'Imported {0} rows into {1}': 'تم استيراد الصفوف إلى {1}: {0}',
    'Another variable is already named "{0}"': 'يوجد متغير آخر باسم "{0}"',
    'Another element is already named "{0}"': 'يوجد عنصر آخر باسم "{0}"',
    'A {0:t} named "{1}" already exists': 'الاسم "{1}" مستخدم بالفعل ({0:t})',
    '"{0}" already exists': '"{0}" موجود بالفعل',
    '"{0}" is calculated: edit its formula instead':
        '"{0}" محسوب: عدّل صيغته بدلًا من ذلك',
    '"{0}" clashes with "{1}": a name cannot be both a variable and a folder':
        '"{0}" يتعارض مع "{1}": لا يمكن أن يكون الاسم متغيرًا ومجلدًا معًا',
    '"{0}" is not a valid name: use letters, digits and _, and dots for folders (stats.sum)':
        '"{0}" ليس اسمًا صالحًا: استخدم الحروف والأرقام و_ والنقاط للمجلدات (stats.sum)',
    '"{0}" is not a valid name: start with a letter or _, then use letters, digits or _':
        '"{0}" ليس اسمًا صالحًا: ابدأ بحرف أو _ ثم استخدم الحروف أو الأرقام أو _',
    '"{0}" is not a valid {1:t} name: start with a letter or _, then use letters, digits or _':
        '"{0}" ليس اسمًا صالحًا ({1:t}): ابدأ بحرف أو _ ثم استخدم الحروف أو الأرقام أو _',
    '"{0}" is not a valid {1:t} name: use letters, digits or _, with dots between levels (customer.name)':
        '"{0}" ليس اسمًا صالحًا ({1:t}): استخدم الحروف أو الأرقام أو _ مع نقاط بين المستويات (customer.name)',
    '"{0}" is not a valid {1:t}': '"{0}" ليس قيمة صالحة ({1:t})',
    // Problems of a report, its files and its fonts.
    'Unknown function {0}()': 'دالة غير معروفة {0}()',
    '{0}() needs an argument': 'تحتاج {0}() إلى وسيط',
    '{0}() takes one argument': 'تأخذ {0}() وسيطًا واحدًا',
    '{0}() expects {1} argument(s), got {2}':
        'عدد الوسائط المتوقع في {0}() هو {1} والموجود {2}',
    'Unexpected character "{0}"': 'رمز غير متوقع "{0}"',
    'Unexpected "{0}"': '"{0}" غير متوقع هنا',
    'Expected "{0}" but found "end"': 'يُتوقع "{0}" في النهاية',
    'Expected "{0}" but found "{1}"': 'يُتوقع "{0}" لكن وُجد "{1}"',
    'Element name "{0}" is used more than once':
        'اسم العنصر "{0}" مستخدم أكثر من مرة',
    'No element named "{0}"': 'لا يوجد عنصر باسم "{0}"',
    'No font registered: only WinAnsi Latin text is drawn (Helvetica)':
        'لا خط مسجّل: لا يُرسم إلا النص اللاتيني (WinAnsi) بخط Helvetica',
    'Malformed XML: {0}': 'XML غير سليم: {0}',
    'Invalid boolean {0}="{1}"': 'قيمة منطقية غير صالحة: {0}="{1}"',
    'Invalid length {0}="{1}"': 'طول غير صالح: {0}="{1}"',
    'Invalid number {0}="{1}"': 'رقم غير صالح: {0}="{1}"',
    'Invalid color {0}="{1}"': 'لون غير صالح: {0}="{1}"',
    'Invalid {0}="{1}" (expected {2})':
        'قيمة غير صالحة: {0}="{1}" (المتاح: {2})',
    'Unknown pageSize="{0}"': 'حجم صفحة غير معروف pageSize="{0}"',
    'Unknown variable type "{0}" (using text)':
        'نوع متغير غير معروف "{0}" (يُعامل كنص)',
    'Unknown data type "{0}" (using text)':
        'نوع بيانات غير معروف "{0}" (يُعامل كنص)',
    '"{0}" and "{1}" clash: a name cannot be both a variable and a folder':
        '"{0}" و"{1}" متعارضان: لا يمكن أن يكون الاسم متغيرًا ومجلدًا معًا',
    'Variable names are letters, digits and _, optionally grouped with dots (stats.sum)':
        'تتكون أسماء المتغيرات من حروف وأرقام و_ ويمكن تجميعها بنقاط (stats.sum)',
    'Ignored outside a data section': 'لا أثر له خارج قسم بيانات',
    'Section has no Detail band': 'لا يحتوي القسم على شريط تفاصيل',
    'Subreport needs a template name': 'يحتاج التقرير الفرعي إلى اسم قالب',
    'Duplicate {0:t} band': 'شريط مكرر: {0:t}',
    'Unknown element <{0}>': 'عنصر غير معروف <{0}>',
    'Unknown element type "{0}"': 'نوع عنصر غير معروف "{0}"',
    'Unknown attribute "{0}" kept as-is':
        'أُبقيت السمة غير المعروفة "{0}" كما هي',
    'RowTemplate has {0} cells for {1} columns':
        'عدد خلايا قالب الصف {0} وعدد الأعمدة {1}',
    'Unknown color "{0}" (not a palette name or #hex)':
        'لون غير معروف "{0}" (ليس اسمًا في اللوحة ولا #hex)',
    'Variable {0}: {1:m}': 'المتغير {0}: {1:m}',
    'Crosstab kept {0} of {1} columns': 'يعرض الجدول المتقاطع {0} من {1} أعمدة',
    'Missing subreport "{0}"': 'التقرير الفرعي "{0}" مفقود',
    'Subreport "{0}" refers to itself': 'التقرير الفرعي "{0}" يشير إلى نفسه',
    'Subreport "{0}" has errors': 'في التقرير الفرعي "{0}" أخطاء',
    'Subreport "{0}" is taller than one page':
        'التقرير الفرعي "{0}" أطول من صفحة',
    'Subreport "{0}" failed: {1:m}': 'تعذّر التقرير الفرعي "{0}": {1:m}',
    'Image {0:e}: unsupported format (PNG/JPEG only)':
        '{0:e}: تنسيق صورة غير مدعوم (PNG وJPEG فقط)',
    'Image {0:e}: source "{1}" not found': '{0:e}: الصورة "{1}" غير موجودة',
    'Barcode {0:e}: {1:m}': '{0:e}: {1:m}',
    'Chart {0:e} was scaled to the page ({1} pt)':
        '{0:e}: صُغّر ليلائم الصفحة ({1} pt)',
    'Cannot spell {0}': 'تتعذّر كتابة {0} بالكلمات',
    'Unknown currency "{0}"': 'عملة غير معروفة "{0}"',
    'Amount {0} is out of range': 'المبلغ {0} خارج النطاق',
    'Invalid length "{0}"': 'طول غير صالح "{0}"',
    'Unknown length unit "{0}" in "{1}"': 'وحدة طول غير معروفة "{0}" في "{1}"',
    'Font file is truncated': 'ملف الخط غير مكتمل',
    'Font collections (.ttc) are not supported; use a single .ttf':
        'مجموعات الخطوط (.ttc) غير مدعومة؛ استخدم ملف .ttf واحدًا',
    'CFF/OpenType outlines (.otf) cannot be embedded; use a TrueType .ttf':
        'لا يمكن تضمين خطوط CFF/OpenType (.otf)؛ استخدم خط TrueType (.ttf)',
    'Font has no TrueType outlines (glyf); use a TrueType .ttf':
        'لا يحتوي الخط على حدود TrueType (glyf)؛ استخدم خط TrueType (.ttf)',
    'Not a TrueType font': 'ليس خط TrueType',
    'Damaged font table directory': 'دليل جداول الخط تالف',
    'The font license forbids embedding (restricted fsType)':
        'ترخيص الخط يمنع التضمين (fsType)',
    'Font has no name table': 'لا يحتوي الخط على جدول أسماء',
    'Font has no family name': 'لا يحتوي الخط على اسم عائلة',
    'JSON data must be an object': 'يجب أن تكون بيانات JSON كائنًا',
    'Empty data path': 'مسار البيانات فارغ',
    'Unterminated quoted CSV cell': 'خلية CSV بعلامة اقتباس غير مغلقة',
    'CSV has no header row': 'لا يحتوي CSV على صف عناوين',
    'Not a .qrep package or UTF-8 XML': 'ليس حزمة .qrep ولا XML بترميز UTF-8',
    'Damaged .qrep archive: {0}': 'أرشيف .qrep تالف: {0}',
    'Missing {0}': '{0} مفقود',
    '{0} exceeds {1} MB': '{0} يتجاوز {1} ميغابايت',
    '{0} is not UTF-8': '{0} ليس بترميز UTF-8',
    '{0} is not PNG or JPEG': '{0} ليس PNG ولا JPEG',
    '{0} is not a shape layer': '{0} ليس طبقة أشكال',
    'Not a shape layer': 'ليست طبقة أشكال',
    'Truncated shape layer': 'طبقة الأشكال غير مكتملة',
    'Unknown shape layer version {0}': 'إصدار غير معروف لطبقة الأشكال: {0}',
    'Not a shapefile': 'ليس ملف Shapefile',
    'The shapefile has no polygons': 'لا يحتوي ملف Shapefile على مضلعات',
    'Invalid GeoJSON: {0}': 'GeoJSON غير صالح: {0}',
    'GeoJSON must be an object': 'يجب أن يكون GeoJSON كائنًا',
    'The GeoJSON has no polygons': 'لا يحتوي GeoJSON على مضلعات',
    'The .dbf file is too small': 'ملف .dbf صغير جدًا',
    'Expected a JSON object': 'يُتوقع كائن JSON',
    'Dialog':
        'مربع الحوار',
    'What the report asks before it prints':
        'ما يسأل عنه التقرير قبل الطباعة',
    'Dialog before printing':
        'مربع الحوار قبل الطباعة',
    'What the report asks before it prints. Each answer is a variable that texts, conditions and scripts can use.':
        'ما يسأل عنه التقرير قبل الطباعة. كل إجابة متغير يمكن للنصوص والشروط والبرامج النصية استخدامه.',
    'Add a question':
        'إضافة سؤال',
    'Questions':
        'الأسئلة',
    'Not asked':
        'لا يُسأل عنها',
    'They keep their value. Tick one to ask for it.':
        'تحتفظ بقيمتها. حدد واحدًا للسؤال عنه.',
    'Title of the dialog':
        'عنوان مربع الحوار',
    'Try it':
        'جرّبه',
    'The report asks nothing, so it prints without a dialog. Add a question on the left.':
        'لا يسأل التقرير عن شيء، لذا يُطبع بلا مربع حوار. أضف سؤالًا من الجانب.',
    'Yes / no':
        'نعم / لا',
    'Choose one':
        'اختيار واحد',
    'Choose several':
        'اختيار متعدد',
    'Question':
        'السؤال',
    'Answers to choose from':
        'الإجابات المتاحة',
    'I write them':
        'أكتبها بنفسي',
    'From the data of the report':
        'من بيانات التقرير',
    'Only those of':
        'فقط ما يخص',
    '(all)':
        '(الكل)',
    'Answers, one per line':
        'الإجابات، واحدة في كل سطر',
    'With value=text, the report gets the value and the user sees the text.':
        'عند كتابة قيمة=نص يستلم التقرير القيمة ويرى المستخدم النص.',
    'Ticked at first':
        'محدد في البداية',
    'First value':
        'القيمة الأولى',
    'today, a date as 2026-12-31, or nothing':
        'today أو تاريخ مثل 2026-12-31 أو لا شيء',
    'Separate the values with ;':
        'افصل بين القيم بـ ;',
    'It cannot be empty':
        'لا يمكن أن يكون فارغًا',
    'Half of the width':
        'نصف العرض',
    'Title above it':
        'عنوان فوقه',
    'How to use the answer':
        'كيفية استخدام الإجابة',
    'Write it in "Visible when" of a text or a band, or in a script.':
        'اكتبه في "مرئي عندما" لنص أو شريط، أو في برنامج نصي.',
    'Write it in a text. In a condition or a script, without the braces.':
        'اكتبه في نص. في شرط أو برنامج نصي يُكتب بلا الأقواس.',
    'Delete question':
        'حذف السؤال',
    'The report uses it, so it cannot be deleted. It can stop being asked.':
        'يستخدمه التقرير، لذا لا يمكن حذفه. يمكن إيقاف السؤال عنه.',
  };
}

class _Plural {
  const _Plural(
    this.english,
    this.german,
    this.germans,
    this.one,
    this.oneSuffix,
    this.two,
    this.few,
    this.many,
  );

  final String english;
  final String german;
  final String germans;
  final String one;
  final String oneSuffix;
  final String two;
  final String few;
  final String many;
}
