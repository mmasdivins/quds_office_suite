import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_strings.dart';

/// Runs [startPdfOfficeExport] behind a progress dialog.
///
/// Returns null when the user cancels. The open PDF is read with [readBytes]
/// after the dialog has painted, so that copy does not hide the dialog.
Future<PdfOfficeExportResult?> studioPdfOfficeDialog({
  required BuildContext context,
  required StudioStrings strings,
  required String extension,
  required Uint8List Function() readBytes,
}) async {
  final ValueNotifier<PdfOfficeExportProgress> progress =
      ValueNotifier<PdfOfficeExportProgress>(
        const PdfOfficeExportProgress(stage: 'prepare', current: 0, total: 0),
      );
  PdfOfficeExportRun? run;
  var open = true;
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  final Future<void> dialog = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) {
      return _PdfOfficeProgressDialog(
        strings: strings,
        extension: extension,
        progress: progress,
        onCancel: () {
          if (!open) {
            return;
          }
          open = false;
          run?.cancel();
          Navigator.of(dialogContext).pop();
        },
      );
    },
  );
  await WidgetsBinding.instance.endOfFrame;
  final Uint8List bytes = readBytes();
  if (bytes.isEmpty) {
    if (open) {
      open = false;
      navigator.pop();
    }
    await dialog;
    progress.dispose();
    return const PdfOfficeExportResult(error: 'empty');
  }
  if (!open) {
    await dialog;
    progress.dispose();
    return null;
  }
  run = await startPdfOfficeExport(
    bytes: bytes,
    extension: extension,
    onProgress: (PdfOfficeExportProgress update) {
      progress.value = update;
    },
  );
  final PdfOfficeExportResult result = await run.done;
  if (open) {
    open = false;
    navigator.pop();
  }
  await dialog;
  progress.dispose();
  if (result.error == 'cancelled') {
    return null;
  }
  return result;
}

class _PdfOfficeProgressDialog extends StatelessWidget {
  const _PdfOfficeProgressDialog({
    required this.strings,
    required this.extension,
    required this.progress,
    required this.onCancel,
  });

  final StudioStrings strings;
  final String extension;
  final ValueNotifier<PdfOfficeExportProgress> progress;
  final VoidCallback onCancel;

  String _t(String en, String de, String ar) => strings.choose(en, de, ar);

  @override
  Widget build(BuildContext context) {
    final String format = switch (extension) {
      'docx' => _t('Document', 'Dokument', 'مستند'),
      'xlsx' => _t('Spreadsheet', 'Tabelle', 'جدول بيانات'),
      _ => _t('Presentation', 'Präsentation', 'عرض تقديمي'),
    };
    return AlertDialog(
      title: Text(
        _t(
          'Converting to $format',
          'Umwandeln in: $format',
          'تحويل إلى $format',
        ),
      ),
      content: ValueListenableBuilder<PdfOfficeExportProgress>(
        valueListenable: progress,
        builder:
            (
              BuildContext context,
              PdfOfficeExportProgress step,
              Widget? child,
            ) {
              final bool pages = step.stage == 'page' && step.total > 0;
              return SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    LinearProgressIndicator(
                      value: pages ? step.current / step.total : null,
                    ),
                    const SizedBox(height: 12),
                    Text(_label(step, format)),
                  ],
                ),
              );
            },
      ),
      actions: <Widget>[
        TextButton(
          onPressed: onCancel,
          child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
        ),
      ],
    );
  }

  String _label(PdfOfficeExportProgress step, String format) {
    return switch (step.stage) {
      'page' when step.total > 0 => _t(
        'Reading page ${step.current} of ${step.total}',
        'Seite ${step.current} von ${step.total} wird gelesen',
        'قراءة الصفحة ${step.current} من ${step.total}',
      ),
      'write' => _t(
        'Writing $format',
        '$format wird geschrieben',
        'كتابة $format',
      ),
      'open' => _t('Opening the PDF', 'PDF wird geöffnet', 'فتح الملف'),
      _ => _t('Preparing', 'Wird vorbereitet', 'جارٍ التجهيز'),
    };
  }
}
