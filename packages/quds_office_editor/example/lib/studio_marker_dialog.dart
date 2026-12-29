import 'dart:async';

import 'package:crisp_marker/crisp_marker.dart';
import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_marker_models.dart';
import 'studio_marker_review.dart';
import 'studio_strings.dart';

/// Text about the models that add marks.
final class StudioMarkerStrings {
  const StudioMarkerStrings(this.language);
  final StudioLanguage language;

  String _t(String en, String de, String ar) => switch (language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  String title(MarkerModel model) => switch (model.language) {
    'ar' => _t(
      'Arabic vowel signs by a language model',
      'Arabische Vokalzeichen durch ein Sprachmodell',
      'تشكيل العربية بنموذج لغوي',
    ),
    'grc' => _t(
      'Ancient Greek accents by a language model',
      'Altgriechische Akzente durch ein Sprachmodell',
      'نبرات اليونانية القديمة بنموذج لغوي',
    ),
    _ => _t(
      'Modern Hebrew points by a language model',
      'Neuhebräische Punkte durch ein Sprachmodell',
      'تنقيط العبرية الحديثة بنموذج لغوي',
    ),
  };

  String about(MarkerModel model) => switch (model.language) {
    'ar' => _t(
      'In news texts the model gets about 9 of 10 words right, the rules '
          'about 3 of 4.',
      'In Nachrichtentexten trifft das Modell etwa 9 von 10 Wörtern, die '
          'Regeln etwa 3 von 4.',
      'يصيب النموذج نحو 9 من كل 10 كلمات في نصوص الأخبار، وتصيب القواعد نحو '
          '3 من كل 4.',
    ),
    'grc' => _t(
      'The model gets about 9 of 10 words right, as many as the rules, but it '
          'also shows the words where it is not sure.',
      'Das Modell trifft etwa 9 von 10 Wörtern, so viele wie die Regeln, zeigt '
          'aber auch die Wörter, bei denen es unsicher ist.',
      'يصيب النموذج نحو 9 من كل 10 كلمات، مثل القواعد، لكنه يعرض أيضًا الكلمات '
          'التي لا يتأكد منها.',
    ),
    _ => _t(
      'In modern texts the model gets about 9 of 10 words right, the rules '
          'about 8 of 10. For the Bible and rabbinic texts use the rules.',
      'In modernen Texten trifft das Modell etwa 9 von 10 Wörtern, die Regeln '
          'etwa 8 von 10. Für die Bibel und rabbinische Texte nehmen Sie die '
          'Regeln.',
      'يصيب النموذج نحو 9 من كل 10 كلمات في النصوص الحديثة، وتصيب القواعد نحو '
          '8 من كل 10. للتوراة والنصوص الحاخامية استخدم القواعد.',
    ),
  };

  String get download => _t(
    'The model has to be downloaded once. After that it works without a '
        'connection, and your text stays on this device.',
    'Das Modell muss einmal heruntergeladen werden. Danach arbeitet es ohne '
        'Verbindung, und Ihr Text bleibt auf diesem Gerät.',
    'يجب تنزيل النموذج مرة واحدة، ثم يعمل دون اتصال ويبقى نصك على هذا الجهاز.',
  );

  String get start => _t('Download', 'Herunterladen', 'تنزيل');
  String get cancel => _t('Cancel', 'Abbrechen', 'إلغاء');
  String get downloading => _t(
    'Downloading the model …',
    'Modell wird heruntergeladen …',
    'جارٍ تنزيل النموذج…',
  );
  String get marking => _t(
    'Marks are being added …',
    'Zeichen werden ergänzt …',
    'جارٍ إضافة العلامات…',
  );
  String review(int words) => _t(
    'Words to check: $words. Here the model is not sure. The first reading is '
        'its choice; a third to a half of them are wrong. Other words can be '
        'wrong too, but more rarely.',
    'Wörter zum Prüfen: $words. Hier ist das Modell unsicher. Die erste Lesart '
        'ist seine Wahl; ein Drittel bis die Hälfte davon ist falsch. Auch '
        'andere Wörter können falsch sein, aber seltener.',
    'كلمات للمراجعة: $words. النموذج غير متأكد منها. القراءة الأولى هي اختياره، '
        'وثلثها إلى نصفها خاطئ. وقد تخطئ كلمات أخرى أيضًا، لكن أقل.',
  );
  String everywhere(int words) => _t(
    'Read it like this in all doubtful places (+$words)',
    'An allen zweifelhaften Stellen so lesen (+$words)',
    'اقرأها هكذا في كل المواضع المشكوك فيها (+$words)',
  );
  String get insert => _t('Insert marks', 'Zeichen einfügen', 'إدراج العلامات');
  String get failed => _t(
    'The download failed. Please check the connection and try again.',
    'Der Download ist fehlgeschlagen. Bitte prüfen Sie die Verbindung und '
        'versuchen Sie es erneut.',
    'فشل التنزيل. يُرجى التحقق من الاتصال والمحاولة مرة أخرى.',
  );
}

/// Where a model comes from and how it is recognised.
String studioMarkerDetails(MarkerModel model) =>
    '${model.credit}\n'
    '${(model.bytes / (1024 * 1024)).toStringAsFixed(1)} MiB · '
    '${model.licence}\n${model.source}\nSHA-256 ${model.sha256}';

/// Asks before the first download, shows the progress, lets the user choose
/// between the readings of doubtful words, and returns the changes; null if
/// the user cancels. Other errors are passed on.
Future<List<List<OfficeTextChange>>?> showStudioMarkerDialog(
  BuildContext context, {
  required StudioMarkerModels models,
  required MarkerModel model,
  required List<String> texts,
  required List<({int start, int end})> ranges,
  required StudioLanguage language,
}) async {
  await models.refresh();
  if (!context.mounted) return null;
  final direction = Directionality.of(context);
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Directionality(
      textDirection: direction,
      child: _MarkerDialog(models, model, texts, ranges, language),
    ),
  );
  return switch (result) {
    final List<List<OfficeTextChange>> changes => changes,
    (final Object error, final StackTrace trace) => Error.throwWithStackTrace(
      error,
      trace,
    ),
    _ => null,
  };
}

class _MarkerDialog extends StatefulWidget {
  const _MarkerDialog(
    this.models,
    this.model,
    this.texts,
    this.ranges,
    this.language,
  );
  final StudioMarkerModels models;
  final MarkerModel model;
  final List<String> texts;
  final List<({int start, int end})> ranges;
  final StudioLanguage language;

  @override
  State<_MarkerDialog> createState() => _MarkerDialogState();
}

enum _Step { ask, download, mark, review }

class _MarkerDialogState extends State<_MarkerDialog> {
  _Step _step = _Step.ask;
  double? _share;
  bool _failed = false;
  bool _cancelled = false;
  final _doubts = <StudioDoubtfulWord>[];
  List<List<OfficeTextChange>> _changes = const [];

  @override
  void initState() {
    super.initState();
    if (widget.models.installed(widget.model)) unawaited(_mark());
  }

  @override
  void dispose() {
    _cancelled = true;
    if (_step == _Step.download) widget.models.cancel();
    super.dispose();
  }

  void _show(double share) {
    if (mounted) setState(() => _share = share);
  }

  Future<void> _download() async {
    setState(() {
      _step = _Step.download;
      _share = null;
      _failed = false;
    });
    try {
      await widget.models.install(
        widget.model,
        (received, total) => _show(received / total),
      );
    } on Object {
      if (mounted) {
        setState(() {
          _step = _Step.ask;
          _failed = true;
        });
      }
      return;
    }
    if (mounted) await _mark();
  }

  Future<void> _mark() async {
    _step = _Step.mark;
    _share = null;
    _doubts.clear();
    Object? result;
    try {
      _changes = await widget.models.changes(
        widget.model,
        widget.texts,
        widget.ranges,
        progress: _show,
        onDoubt: (i, word) => _doubts.add(StudioDoubtfulWord(i, word)),
        cancelled: () => _cancelled,
      );
      if (_doubts.isNotEmpty) {
        // Isolates end in any order.
        _doubts.sort(
          (a, b) =>
              a.text != b.text ? a.text - b.text : a.word.start - b.word.start,
        );
        if (mounted) setState(() => _step = _Step.review);
        return;
      }
      result = _changes;
    } on StudioMarkerCancelled {
      return;
    } on Object catch (error, trace) {
      result = (error, trace);
    }
    if (mounted) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final strings = StudioMarkerStrings(widget.language);
    final theme = Theme.of(context);
    return AlertDialog(
      // The review has it in its list, to leave room for the words.
      title: _step == _Step.review ? null : Text(strings.title(widget.model)),
      semanticLabel: strings.title(widget.model),
      content: SizedBox(
        width: 440,
        child: _step == _Step.ask
            ? SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(strings.about(widget.model)),
                    const SizedBox(height: 12),
                    Text(strings.download),
                    const SizedBox(height: 12),
                    SelectableText(
                      studioMarkerDetails(widget.model),
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.bodySmall,
                    ),
                    if (_failed) ...[
                      const SizedBox(height: 12),
                      Text(
                        strings.failed,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                  ],
                ),
              )
            : _step == _Step.review
            ? StudioMarkerReview(
                title: strings.title(widget.model),
                introduction: strings.review(_doubts.length),
                everywhere: strings.everywhere,
                direction: widget.model.language == 'grc'
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                texts: widget.texts,
                words: _doubts,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _step == _Step.mark ? strings.marking : strings.downloading,
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: _share),
                ],
              ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('studio-marker-cancel'),
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        if (_step == _Step.ask)
          FilledButton(
            key: const ValueKey('studio-marker-download'),
            onPressed: () => unawaited(_download()),
            child: Text(strings.start),
          ),
        if (_step == _Step.review)
          FilledButton(
            key: const ValueKey('studio-marker-insert'),
            onPressed: () => Navigator.pop(
              context,
              studioWithReadings(widget.texts, _changes, _doubts),
            ),
            child: Text(strings.insert),
          ),
      ],
    );
  }
}
