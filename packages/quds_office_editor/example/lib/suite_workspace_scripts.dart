part of 'suite_workspace.dart';

/// Writing in Arabic, Persian, Hebrew, Greek, Syriac and Coptic: the keyboard
/// below the document, and points, accents and vowel signs for the text.
extension _ScriptCommands on _SuiteWorkspaceState {
  OfficeController? get _scriptDocument =>
      _productivityActive || _app == SuiteApp.pdf || !_hasActiveFile || _opening
      ? null
      : _active;

  /// Mail and the other pages have text to write as well.
  bool get _hasScriptKeyboard =>
      _productivityActive ||
      _app != SuiteApp.pdf &&
          (_hasActiveFile || _opening) &&
          !(_app == SuiteApp.powerpoint && _slides.isPresenting);

  StudioScriptKeyboard _createScriptKeyboard() => StudioScriptKeyboard(
    document: () => _scriptDocument,
    // Mail and the other pages have no status bar that tells which layout is
    // on, only the keyboard itself.
    isActive: () => mounted && (!_productivityActive || _showScriptKeyboard),
    loadArabic: StudioScriptMarks.loadArabic,
    onArabicFailed: (_) => _toast(
      _t(
        'The word list for Arabic in Latin letters could not be read.',
        'Die Wortliste für Arabisch in lateinischen Buchstaben konnte nicht '
            'gelesen werden.',
        'تعذرت قراءة قائمة الكلمات للكتابة العربية بحروف لاتينية.',
      ),
    ),
  )..addListener(_scriptKeyboardChanged);

  void _scriptKeyboardChanged() {
    final now = (
      _scriptKeyboard.layoutId,
      _scriptKeyboard.usesHardwareKeys,
      _scriptKeyboard.learned,
      _scriptKeyboard.readings,
    );
    if (now == _scriptKeyboardShown) return;
    _scriptKeyboardShown = now;
    _rebuild();
  }

  void _toggleScriptKeyboard() {
    _showScriptKeyboard = !_showScriptKeyboard;
    _rebuild();
  }

  StudioScriptStrings get _scriptStrings => StudioScriptStrings(_language);
  StudioMarkerStrings get _markerStrings => StudioMarkerStrings(_language);
  StudioMarkerModels get _markerModels =>
      widget.markerModels ?? studioMarkerModels;

  /// Tells the place below the app what to show, once this frame is built.
  void _updateScriptKeyboardHost() {
    _scriptKeyboardHost ??= StudioScriptKeyboardHost.maybeOf(context);
    final available = _hasScriptKeyboard;
    final shown = available && _showScriptKeyboard;
    final now = (
      available,
      shown,
      _language,
      _productivityActive ? const Color(0xFF285A93) : _accent,
      _materialTheme,
      _menuBinding('view.scriptKeyboard'),
    );
    if (now == _scriptKeyboardHosted) return;
    _scriptKeyboardHosted = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final host = _scriptKeyboardHost;
      if (!mounted || host == null || !host.mounted) return;
      final (available, shown, language, accent, theme, shortcut) =
          _scriptKeyboardHosted!;
      host.update(
        toggle: available ? _toggleScriptKeyboard : null,
        shortcut: shortcut,
        pane: shown
            ? Theme(
                data: theme,
                child: Directionality(
                  textDirection: language == StudioLanguage.ar
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: StudioScriptKeyboardPane(
                    keyboard: _scriptKeyboard,
                    language: language,
                    accent: accent,
                    onClose: _toggleScriptKeyboard,
                  ),
                ),
              )
            : null,
      );
    });
  }

  /// Says in the status bar that the computer's keys write something else.
  Widget _scriptKeyboardStatus() => Flexible(
    flex: 3,
    child: Tooltip(
      message: _scriptStrings.keyboard,
      child: InkWell(
        key: const ValueKey('studio-script-keyboard-status'),
        canRequestFocus: false,
        onTap: _toggleScriptKeyboard,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.keyboard, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  _scriptStrings.layout(_scriptKeyboard.layoutId),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  StudioCmd _scriptKeyboardCommand() => _cmd(
    Icons.keyboard_outlined,
    _scriptStrings.keyboard,
    _toggleScriptKeyboard,
    selected: _showScriptKeyboard,
    tooltip: _t(
      'Keyboard for Arabic, Persian, Hebrew, Greek, Syriac and Coptic',
      'Tastatur für Arabisch, Persisch, Hebräisch, Griechisch, Syrisch und '
          'Koptisch',
      'لوحة مفاتيح للعربية والفارسية والعبرية واليونانية والسريانية والقبطية',
    ),
  );

  StudioRibbonGroup _scriptKeyboardGroup() => StudioRibbonGroup(
    id: 'scripts',
    title: _t('Scripts', 'Schriften', 'الكتابات'),
    children: <Widget>[_scriptKeyboardCommand()],
  );

  StudioRibbonGroup _scriptGroup() {
    StudioCmd change(
      IconData icon,
      String label,
      StudioScriptChange change, {
      String? tooltip,
    }) => _cmd(
      icon,
      label,
      _canMutate ? () => unawaited(_changeScript(change)) : null,
      tooltip: tooltip,
    );

    StudioCmd remove(String label, MarkKind kind) =>
        change(Icons.remove, label, StudioRemoveMarks({kind}));

    final check = _t(
      'Rules choose the marks from the words around. Please check them.',
      'Regeln wählen die Zeichen nach den Wörtern ringsum. Bitte prüfen.',
      'تختار القواعد العلامات بحسب الكلمات المجاورة. يُرجى مراجعتها.',
    );
    final addMarks = _t('Add marks', 'Zeichen ergänzen', 'إضافة العلامات');
    return StudioRibbonGroup(
      id: 'scripts',
      title: _t('Scripts', 'Schriften', 'الكتابات'),
      children: <Widget>[
        _scriptKeyboardCommand(),
        _insertMenu(
          'add-marks',
          Icons.auto_fix_high,
          addMarks,
          <StudioCmd>[
            change(
              Icons.spellcheck,
              _findWrongMarks,
              const StudioCheckMarks(),
              tooltip: _t(
                'Finds Hebrew points, Greek accents and Arabic vowel signs '
                    'that cannot be right, says why and offers corrections.',
                'Findet hebräische Punkte, griechische Akzente und arabische '
                    'Vokalzeichen, die nicht stimmen können, sagt warum und '
                    'schlägt Berichtigungen vor.',
                'يجد من التنقيط العبري والنبرات اليونانية والتشكيل العربي ما '
                    'لا يمكن أن يصح، ويبين السبب ويقترح تصحيحه.',
              ),
            ),
            change(
              Icons.add,
              _t(
                'Hebrew points, known words only',
                'Hebräische Punkte, nur bekannte Wörter',
                'تنقيط العبرية للكلمات المعروفة فقط',
              ),
              const StudioAddMarks(
                MarkedScript.hebrew,
                options: {MarkOption.knownWordsOnly},
              ),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Hebrew points, all words',
                'Hebräische Punkte, alle Wörter',
                'تنقيط العبرية لكل الكلمات',
              ),
              const StudioAddMarks(MarkedScript.hebrew),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Hebrew points, Mishnah as in the Kaufmann manuscript',
                'Hebräische Punkte, Mischna wie in der Handschrift Kaufmann',
                'تنقيط العبرية: المشنا كما في مخطوطة كاوفمان',
              ),
              const StudioAddMarks(
                MarkedScript.hebrew,
                options: {MarkOption.mishnah},
              ),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Hebrew dagesh and shin dots, no vowels',
                'Hebräisch: Dagesch und Schin-Punkte, keine Vokale',
                'العبرية: الداجش ونقاط الشين دون حركات',
              ),
              const StudioAddMarks(
                MarkedScript.hebrew,
                options: {MarkOption.dageshAndShinOnly},
              ),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Greek accents and breathings',
                'Griechische Akzente und Hauchzeichen',
                'نبرات اليونانية وعلامات النفس',
              ),
              const StudioAddMarks(MarkedScript.greek),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Greek accents, accented words stay',
                'Griechische Akzente, akzentuierte Wörter bleiben',
                'نبرات اليونانية مع إبقاء الكلمات المنبورة',
              ),
              const StudioAddMarks(
                MarkedScript.greek,
                options: {MarkOption.bareWordsOnly},
              ),
              tooltip: _t(
                'For an edition with accents in part. Completes only the '
                    'words that have none.',
                'Für eine Ausgabe, die nur zum Teil Akzente hat. Ergänzt nur '
                    'die Wörter ohne.',
                'لطبعة منبورة جزئيًا. يكمل الكلمات الخالية من النبرات فقط.',
              ),
            ),
            change(
              Icons.add,
              _t(
                'Greek accents, text without punctuation',
                'Griechische Akzente, Text ohne Satzzeichen',
                'نبرات اليونانية لنص بلا ترقيم',
              ),
              const StudioAddMarks(
                MarkedScript.greek,
                options: {MarkOption.acuteForGrave},
              ),
              tooltip: _t(
                'Writes acutes where only punctuation could tell acute from '
                    'grave.',
                'Setzt den Akut, wo nur Satzzeichen Akut und Gravis '
                    'unterscheiden könnten.',
                'يكتب النبرة الحادة حيث لا يميزها عن الثقيلة إلا الترقيم.',
              ),
            ),
            change(
              Icons.add,
              _t(
                'Arabic vowel signs',
                'Arabische Vokalzeichen',
                'تشكيل العربية',
              ),
              const StudioAddMarks(MarkedScript.arabic),
              tooltip: check,
            ),
            change(
              Icons.add,
              _t(
                'Arabic vowel signs without case endings',
                'Arabische Vokalzeichen ohne Kasusendungen',
                'تشكيل العربية دون حركات الإعراب',
              ),
              const StudioAddMarks(MarkedScript.arabic, amount: Amount.reduced),
              tooltip: check,
            ),
            for (final model in _markerModels.models)
              change(
                Icons.auto_awesome_outlined,
                _markerStrings.title(model),
                StudioAddMarksByModel(model),
                tooltip: _markerStrings.about(model),
              ),
            _cmd(
              Icons.font_download_outlined,
              _t(
                'Font that shows vowel signs: Tashkeel Kitab',
                'Schrift, die Vokalzeichen zeigt: Tashkeel Kitab',
                'خط يُظهر التشكيل: Tashkeel Kitab',
              ),
              _wordFullFormat ? () => _useKitabFont('Tashkeel Kitab') : null,
              tooltip: _t(
                'The text stays as it is. PDF files and other programs show '
                    'no signs.',
                'Der Text bleibt, wie er ist. PDF-Dateien und andere Programme '
                    'zeigen keine Zeichen.',
                'يبقى النص كما هو، ولا تظهر العلامات في ملفات PDF والبرامج '
                    'الأخرى.',
              ),
            ),
            _cmd(
              Icons.font_download_outlined,
              _t(
                'Font that names the metre: Poetry Kitab',
                'Schrift, die das Versmaß nennt: Poetry Kitab',
                'خط يُسمّي البحر: Poetry Kitab',
              ),
              _wordFullFormat ? () => _useKitabFont('Poetry Kitab') : null,
              tooltip: _t(
                'For classical verses with all vowel signs. PDF files and '
                    'other programs do not show the metre.',
                'Für klassische Verse mit allen Vokalzeichen. PDF-Dateien und '
                    'andere Programme zeigen das Versmaß nicht.',
                'للأبيات المشكولة كاملة. لا يظهر البحر في ملفات PDF والبرامج '
                    'الأخرى.',
              ),
            ),
          ],
          menuHeader: (_) => Semantics(
            checked: _reviewMarks,
            child: MenuItemButton(
              key: const ValueKey('studio-review-marks'),
              autofocus: true,
              // The marks are chosen next.
              closeOnActivate: false,
              leadingIcon: Icon(
                _reviewMarks ? Icons.check_box : Icons.check_box_outline_blank,
                size: 19,
              ),
              onPressed: () {
                _reviewMarks = !_reviewMarks;
                _rebuild();
              },
              child: Text(
                _t(
                  'Check the words first',
                  'Wörter vorher prüfen',
                  'مراجعة الكلمات أولًا',
                ),
              ),
            ),
          ),
        ),
        _insertMenu(
          'remove-marks',
          Icons.auto_fix_off,
          _t('Remove marks', 'Zeichen entfernen', 'إزالة العلامات'),
          <StudioCmd>[
            change(
              Icons.remove,
              _t('All marks', 'Alle Zeichen', 'كل العلامات'),
              StudioRemoveMarks(MarkKind.values.toSet()),
            ),
            remove(
              _t('Hebrew points', 'Hebräische Punkte', 'تنقيط العبرية'),
              MarkKind.hebrewPoints,
            ),
            remove(
              _t(
                'Hebrew accents (te’amim)',
                'Hebräische Akzente (Teamim)',
                'نبرات العبرية (طعميم)',
              ),
              MarkKind.hebrewAccents,
            ),
            remove(
              _t(
                'Arabic vowel signs',
                'Arabische Vokalzeichen',
                'تشكيل العربية',
              ),
              MarkKind.arabicVowels,
            ),
            remove(
              _t(
                'Signs for reciting the Quran',
                'Rezitationszeichen des Korans',
                'علامات تلاوة القرآن',
              ),
              MarkKind.arabicRecitation,
            ),
            remove(
              _t('Greek accents', 'Griechische Akzente', 'نبرات اليونانية'),
              MarkKind.greekAccents,
            ),
            remove(
              _t(
                'Greek breathings',
                'Griechische Hauchzeichen',
                'علامات النفس اليونانية',
              ),
              MarkKind.greekBreathings,
            ),
            remove(
              _t(
                'Other Greek marks',
                'Andere griechische Zeichen',
                'علامات يونانية أخرى',
              ),
              MarkKind.greekOther,
            ),
          ],
        ),
        _insertMenu(
          'convert-script',
          Icons.translate,
          _t('Convert', 'Umwandeln', 'تحويل'),
          <StudioCmd>[
            change(
              Icons.translate,
              _t(
                'Latin letters to Arabic',
                'Lateinische Buchstaben zu Arabisch',
                'حروف لاتينية إلى العربية',
              ),
              const StudioLatinToArabic(),
              tooltip: 'mar7aba → مرحبا',
            ),
            change(
              Icons.checklist,
              _t(
                'Latin letters to Arabic, check the words first',
                'Lateinische Buchstaben zu Arabisch, Wörter vorher prüfen',
                'حروف لاتينية إلى العربية مع مراجعة الكلمات أولًا',
              ),
              const StudioLatinToArabic(review: true),
              tooltip: _t(
                'Shows the other spellings of each word.',
                'Zeigt die anderen Schreibungen jedes Wortes.',
                'يعرض الكتابات الأخرى لكل كلمة.',
              ),
            ),
            change(
              Icons.translate,
              _t(
                'Beta Code to Greek',
                'Beta Code zu Griechisch',
                'من Beta Code إلى اليونانية',
              ),
              const StudioBetaCodeToGreek(),
              tooltip: 'mh=nin → μῆνιν',
            ),
            if (_scriptKeyboard.learned.isNotEmpty)
              _cmd(
                Icons.playlist_remove,
                _t(
                  'Forget my Arabic spellings (${_scriptKeyboard.learned.length})',
                  'Meine arabischen Schreibungen vergessen '
                      '(${_scriptKeyboard.learned.length})',
                  'نسيان كتاباتي العربية (${_scriptKeyboard.learned.length})',
                ),
                () => _scriptKeyboard.learned = const {},
                tooltip: _t(
                  'The spellings that you chose for words in Latin letters.',
                  'Die Schreibungen, die Sie für Wörter in lateinischen '
                      'Buchstaben gewählt haben.',
                  'الكتابات التي اخترتها لكلمات بحروف لاتينية.',
                ),
              ),
            if (_scriptKeyboard.readings.isNotEmpty)
              _cmd(
                Icons.playlist_remove,
                _t(
                  'Forget my readings (${_scriptKeyboard.readings.length})',
                  'Meine Lesarten vergessen '
                      '(${_scriptKeyboard.readings.length})',
                  'نسيان قراءاتي (${_scriptKeyboard.readings.length})',
                ),
                () => _scriptKeyboard.readings = const {},
                tooltip: _t(
                  'The marks that you chose for Greek and Hebrew words that '
                      'the rules do not know.',
                  'Die Zeichen, die Sie für griechische und hebräische Wörter '
                      'gewählt haben, die die Regeln nicht kennen.',
                  'العلامات التي اخترتها لكلمات يونانية وعبرية لا تعرفها القواعد.',
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Changes the selected text, or the whole text if nothing is selected.
  Future<void> _changeScript(StudioScriptChange change) async {
    final word = _word;
    _wordFocus.requestFocus();
    if (word.document.trackRevisions) {
      return _toast(
        _t(
          'Turn off Track changes first: every sign would become a change of '
              'its own.',
          'Schalten Sie zuerst „Änderungen nachverfolgen“ aus: Jedes Zeichen '
              'würde zu einer eigenen Änderung.',
          'أوقف تتبع التغييرات أولًا، وإلا أصبحت كل علامة تغييرًا مستقلًا.',
        ),
      );
    }
    final scope = word.captureTextScope();
    final converts =
        change is StudioLatinToArabic || change is StudioBetaCodeToGreek;
    // Any Latin text could be read that way.
    if (scope == null || converts && !scope.isSelection) {
      return _toast(
        _t(
          'Select the text first.',
          'Markieren Sie zuerst den Text.',
          'حدد النص أولًا.',
        ),
      );
    }
    if (_changingScript) return;
    _changingScript = true;
    final int? count;
    try {
      final changes = switch (change) {
        StudioAddMarksByModel(:final model) => await showStudioMarkerDialog(
          _themedContext,
          models: _markerModels,
          model: model,
          texts: scope.texts,
          ranges: scope.ranges,
          language: _language,
        ),
        StudioLatinToArabic(review: true) => await _reviewedSpellings(
          StudioLatinToArabic(learned: _scriptKeyboard.learned),
          scope.texts,
          scope.ranges,
        ),
        StudioLatinToArabic() => await StudioScriptMarks.changes(
          StudioLatinToArabic(learned: _scriptKeyboard.learned),
          scope.texts,
          scope.ranges,
        ),
        final StudioAddMarks marks when _reviewMarks => await _reviewedMarks(
          marks,
          scope.texts,
          scope.ranges,
        ),
        final StudioAddMarks marks => await StudioScriptMarks.changes(
          _withReadings(marks),
          scope.texts,
          scope.ranges,
        ),
        StudioCheckMarks() => await _checkedMarks(scope.texts, scope.ranges),
        _ => await StudioScriptMarks.changes(change, scope.texts, scope.ranges),
      };
      if (!mounted) return;
      _wordFocus.requestFocus();
      if (changes == null) return;
      count = identical(word, _word)
          ? word.applyTextChanges(scope, changes)
          : null;
    } on Object {
      return _toast(
        _t(
          'The text could not be changed.',
          'Der Text konnte nicht geändert werden.',
          'تعذر تغيير النص.',
        ),
      );
    } finally {
      _changingScript = false;
    }
    _toast(switch (count) {
      null => _t(
        'The text has changed in the meantime. Please try again.',
        'Der Text hat sich inzwischen geändert. Bitte versuchen Sie es erneut.',
        'تغيّر النص في هذه الأثناء. يُرجى المحاولة مرة أخرى.',
      ),
      0 => _t(
        'Nothing to change here.',
        'Hier gibt es nichts zu ändern.',
        'لا شيء للتغيير هنا.',
      ),
      _ when change is StudioRemoveMarks => _t(
        'Changes: $count.',
        'Änderungen: $count.',
        'التغييرات: $count.',
      ),
      _ => _t(
        'Changes: $count. Please check them.',
        'Änderungen: $count. Bitte prüfen Sie sie.',
        'التغييرات: $count. يُرجى مراجعتها.',
      ),
    });
  }

  String get _findWrongMarks =>
      _t('Find wrong marks', 'Falsche Zeichen finden', 'البحث عن علامات خاطئة');

  /// The corrections that the user wants of marks that cannot be right.
  Future<List<List<OfficeTextChange>>?> _checkedMarks(
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    final words = await StudioScriptMarks.check(texts, ranges);
    if (!mounted) return null;
    if (words.isEmpty) {
      _toast(
        _t(
          'No Hebrew, Greek or Arabic marks here are impossible.',
          'Keine hebräischen, griechischen oder arabischen Zeichen sind hier '
              'unmöglich.',
          'لا توجد هنا علامات عبرية أو يونانية أو عربية مستحيلة.',
        ),
      );
      return null;
    }
    return showStudioMarksCheck(
      _themedContext,
      title: _findWrongMarks,
      texts: texts,
      words: words,
      language: _language,
    );
  }

  /// Arabic for Latin letters, in the spellings that the user chooses.
  Future<List<List<OfficeTextChange>>?> _reviewedSpellings(
    StudioLatinToArabic change,
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    final (changes, words) = await StudioScriptMarks.spellings(
      change,
      texts,
      ranges,
    );
    if (!mounted || words.isEmpty) return changes;
    return showStudioSpellingsReview(
      _themedContext,
      title: _t(
        'Latin letters to Arabic',
        'Lateinische Buchstaben zu Arabisch',
        'حروف لاتينية إلى العربية',
      ),
      texts: texts,
      changes: changes,
      words: words,
      language: _language,
      onChosen: _scriptKeyboard.learn,
    );
  }

  /// [marks] with the readings that the user has chosen before.
  StudioAddMarks _withReadings(StudioAddMarks marks) => StudioAddMarks(
    marks.script,
    amount: marks.amount,
    options: marks.options,
    learned: _scriptKeyboard.readings,
  );

  /// The marks that the user wants of those that the rules add.
  Future<List<List<OfficeTextChange>>?> _reviewedMarks(
    StudioAddMarks marks,
    List<String> texts,
    List<({int start, int end})> ranges,
  ) async {
    final (changes, words) = await StudioScriptMarks.review(
      _withReadings(marks),
      texts,
      ranges,
    );
    if (!mounted || words.isEmpty) return changes;
    return showStudioMarksReview(
      _themedContext,
      title: switch (marks.script) {
        MarkedScript.hebrew => _t(
          'Hebrew points',
          'Hebräische Punkte',
          'تنقيط العبرية',
        ),
        MarkedScript.greek => _t(
          'Greek accents',
          'Griechische Akzente',
          'نبرات اليونانية',
        ),
        MarkedScript.arabic => _t(
          'Arabic vowel signs',
          'Arabische Vokalzeichen',
          'تشكيل العربية',
        ),
      },
      texts: texts,
      changes: changes,
      words: words,
      script: marks.script,
      graves: !marks.options.contains(MarkOption.acuteForGrave),
      onChosen: _scriptKeyboard.learnReading,
      arabicHost:
          marks.script == MarkedScript.arabic &&
              marks.amount == Amount.full &&
              studioArabicMorphHost.morphology.isAvailable
          ? studioArabicMorphHost
          : null,
      language: _language,
    );
  }

  Future<void> _useKitabFont(String family) async {
    final word = _word;
    try {
      await StudioFonts.loadKitab(family);
    } on Object {
      return _toast(
        _t(
          'The font could not be loaded.',
          'Die Schrift konnte nicht geladen werden.',
          'تعذر تحميل الخط.',
        ),
      );
    }
    if (!mounted || !identical(word, _word)) return;
    _setFontFamily(family);
    _rebuild();
  }

  /// Loads the Kitab fonts that a newly opened document names.
  void _loadKitabFonts() {
    final document = _word.document;
    if (identical(document, _kitabCheckedFor)) return;
    _kitabCheckedFor = document;
    final named = {
      for (final paragraph in document.paragraphs)
        for (final inline in paragraph.inlines)
          if (inline is WmlRun) ...[
            inline.properties.csFont,
            inline.properties.asciiFont,
          ],
    };
    for (final family in StudioFonts.kitab.keys) {
      if (!named.contains(family) ||
          OfficeHostFonts.registeredFamily(family) != null) {
        continue;
      }
      unawaited(
        StudioFonts.loadKitab(family).then((_) {
          if (!mounted) return;
          _word.refresh();
          _rebuild();
        }, onError: (Object _) {}),
      );
    }
  }
}
