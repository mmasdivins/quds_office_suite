import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:quds_proofing_hunspell/quds_proofing_hunspell.dart';

import 'studio_arabic_morph_host.dart';
import 'studio_download_catalog.dart';
import 'studio_error_text.dart';
import 'studio_hunspell_host.dart';
import 'studio_strings.dart';

String _short(String hash) =>
    hash.length > 12 ? '${hash.substring(0, 12)}…' : hash;

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Explicit setup for optional spelling dictionaries (first Arabic) and,
/// when [morphHost] is given, the Arabic morphology database: shows exactly
/// what would be downloaded (immutable source revision, size, SHA-256,
/// licence and attribution) and installs or removes only on request.
class StudioHunspellSetupDialog extends StatefulWidget {
  const StudioHunspellSetupDialog({
    super.key,
    required this.host,
    this.morphHost,
  });

  final StudioHunspellHost host;

  /// The Arabic morphology database host; null hides that section.
  final StudioArabicMorphHost? morphHost;

  @override
  State<StudioHunspellSetupDialog> createState() =>
      _StudioHunspellSetupDialogState();
}

class _StudioHunspellSetupDialogState extends State<StudioHunspellSetupDialog> {
  bool _loading = true;
  String? _working;
  double? _progress;
  String? _error;
  StudioHunspellCancellation? _cancellation;

  String _text(String text) => StudioStrings.of(context).productivity(text);

  String _reason(String error) =>
      studioErrorText(error, StudioStrings.of(context));

  String _filled(String text, List<Object> values) =>
      StudioStrings.of(context).filled(text, values);

  @override
  void initState() {
    super.initState();
    widget.host.addListener(_changed);
    widget.morphHost?.addListener(_changed);
    unawaited(
      _run(() async {
        await widget.host.refresh();
        // Loading the analyzer can take a second; the dialog need not wait.
        unawaited(widget.morphHost?.refresh().catchError((Object _) {}));
      }, loading: true),
    );
  }

  @override
  void dispose() {
    widget.host.removeListener(_changed);
    widget.morphHost?.removeListener(_changed);
    _cancellation?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool loading = false,
    String? working,
  }) async {
    setState(() {
      _error = null;
      _loading = loading;
      _working = working;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _working = null;
          _progress = null;
          _cancellation = null;
        });
      }
    }
  }

  Future<void> _install(HunspellBundleDownload bundle) async {
    final cancellation = StudioHunspellCancellation();
    setState(() {
      _cancellation = cancellation;
      _progress = 0;
    });
    await studioDownloadActivity.track(
      bundle.id,
      cancel: cancellation.cancel,
      download: (report) => _run(
        () => widget.host.install(
          bundle,
          cancellation: cancellation,
          onProgress: (received, total) {
            report(received, total);
            if (mounted) setState(() => _progress = received / total);
          },
        ),
        working: bundle.id,
      ),
    );
  }

  Future<void> _installMorph(StudioArabicMorphHost host) async {
    final cancellation = StudioHunspellCancellation();
    setState(() {
      _cancellation = cancellation;
      _progress = 0;
    });
    await studioDownloadActivity.track(
      host.status.bundle.id,
      cancel: cancellation.cancel,
      download: (report) => _run(
        () => host.install(
          cancellation: cancellation,
          onProgress: (received, total) {
            report(received, total);
            if (mounted) setState(() => _progress = received / total);
          },
        ),
        working: host.status.bundle.id,
      ),
    );
  }

  Future<void> _installModel(StudioArabicMorphHost host) async {
    final cancellation = StudioHunspellCancellation();
    setState(() {
      _cancellation = cancellation;
      _progress = 0;
    });
    await studioDownloadActivity.track(
      host.modelStatus.bundle.id,
      cancel: cancellation.cancel,
      download: (report) => _run(
        () => host.installModel(
          cancellation: cancellation,
          onProgress: (received, total) {
            report(received, total);
            if (mounted) setState(() => _progress = received / total);
          },
        ),
        working: host.modelStatus.bundle.id,
      ),
    );
  }

  String _download(int bytes, Map<String, String> digests) => _filled(
    'Download: {}, every file checked against its pinned SHA-256 ({}).',
    [
      _megabytes(bytes),
      digests.entries
          .map((file) => '${file.key} ${_short(file.value)}')
          .join(', '),
    ],
  );

  /// The optional context model: a second download that needs the database.
  Widget _modelEntry(StudioArabicMorphHost host, ThemeData theme) {
    final status = host.modelStatus;
    final bundle = status.bundle;
    final busy = _working == bundle.id;
    final ready = host.status.installed && host.status.loaded;
    return Column(
      key: const ValueKey('arabic-morph-model'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(bundle.displayName, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SelectableText(
          [
            _text(
              'Optional context model for the Arabic grammar rules: it ranks the analyses of each word in its sentence, so a rule can rely on the clearly most likely reading instead of staying silent whenever any reading would fit. Needs the morphology data above.',
            ),
            _filled('Source: {}', [bundle.browseUrl]),
            _filled('Format: {}', [bundle.sourceUrl]),
            _filled('Licence: {}', ['CC BY-SA 4.0 (${bundle.licenseUrl})']),
            _filled('Attribution: {}', [bundle.attribution]),
            _download(bundle.totalBytes, {
              'manifest.json': bundle.manifest.sha256,
              bundle.database.file: bundle.database.sha256,
            }),
          ].join('\n'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (!status.offered)
          Text(_text(status.unavailableReason!))
        else if (status.installed && status.loaded)
          Text(
            _text(
              'Installed, verified and loaded. Grammar rules use readings in context.',
            ),
            key: const ValueKey('arabic-morph-model-loaded'),
          )
        else if (status.installed && status.problem == null)
          Text(
            _text('Installed and verified; it loads with the morphology data.'),
            key: const ValueKey('arabic-morph-model-installed'),
          )
        else if (!status.installed)
          Text(
            _text(
              ready
                  ? 'Not installed. Nothing is downloaded until you ask.'
                  : 'Install the morphology data first.',
            ),
          ),
        if (status.problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _reason(status.problem!),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (status.offered && !status.installed && !busy)
              FilledButton(
                key: const ValueKey('arabic-morph-model-install'),
                onPressed: _working == null && ready
                    ? () => _installModel(host)
                    : null,
                child: Text(_text('Download')),
              ),
            if (busy)
              TextButton(
                onPressed: () => _cancellation?.cancel(),
                child: Text(_text('Cancel')),
              ),
            if (status.installed && !busy)
              TextButton(
                key: const ValueKey('arabic-morph-model-remove'),
                onPressed: _working == null
                    ? () => _run(host.removeModel, working: bundle.id)
                    : null,
                child: Text(_text('Remove')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _morphEntry(StudioArabicMorphHost host, ThemeData theme) {
    final status = host.status;
    final bundle = status.bundle;
    final busy = _working == bundle.id;
    return Column(
      key: const ValueKey('arabic-morph'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(bundle.displayName, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SelectableText(
          [
            _text(
              'Grammar data for Arabic rules: every possible analysis of each word (lemma, part of speech, gender, number, clitics).',
            ),
            _filled('Source: {}', [bundle.browseUrl]),
            _filled('Data project: {}', [bundle.sourceUrl]),
            _filled('Licence: {}', ['CC BY 4.0 (${bundle.licenseUrl})']),
            _filled('Attribution: {}', [bundle.attribution]),
            _download(bundle.totalBytes, {
              'manifest.json': bundle.manifest.sha256,
              bundle.database.file: bundle.database.sha256,
            }),
            _filled('The analyzer needs about {} MB of memory while loaded.', [
              kIsWeb ? 20 : 15,
            ]),
          ].join('\n'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (!status.offered)
          Text(_text(status.unavailableReason!))
        else if (status.installed && status.loaded)
          Text(
            _text(
              'Installed, verified and loaded. Arabic grammar rules can use it.',
            ),
            key: const ValueKey('arabic-morph-loaded'),
          )
        else if (status.installed && status.problem == null)
          Text(
            _text('Installed and verified; loading the analyzer…'),
            key: const ValueKey('arabic-morph-loading'),
          )
        else if (!status.installed)
          Text(_text('Not installed. Nothing is downloaded until you ask.')),
        if (status.problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _reason(status.problem!),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (status.offered && !status.installed && !busy)
              FilledButton(
                key: const ValueKey('arabic-morph-install'),
                onPressed: _working == null ? () => _installMorph(host) : null,
                child: Text(_text('Download')),
              ),
            if (busy)
              TextButton(
                onPressed: () => _cancellation?.cancel(),
                child: Text(_text('Cancel')),
              ),
            if (status.installed && !busy)
              TextButton(
                key: const ValueKey('arabic-morph-remove'),
                onPressed: _working == null
                    ? () => _run(host.remove, working: bundle.id)
                    : null,
                child: Text(_text('Remove')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _entry(StudioHunspellStatus status, ThemeData theme) {
    final bundle = status.bundle;
    final busy = _working == bundle.id;
    return Column(
      key: ValueKey('hunspell-${bundle.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(bundle.displayName, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SelectableText(
          [
            _filled('Source: {}', [status.sourceUri]),
            _filled('Licence: {}', [bundle.license]),
            _download(bundle.totalBytes, {
              bundle.aff.file: bundle.aff.sha256,
              bundle.dic.file: bundle.dic.sha256,
            }),
          ].join('\n'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (!status.offered)
          Text(_text(status.unavailableReason!))
        else if (status.installed)
          Text(
            _filled(
              'Installed and verified. Spelling is checked for {} paragraphs.',
              [bundle.languages.join(', ')],
            ),
            key: ValueKey('hunspell-${bundle.id}-installed'),
          )
        else
          Text(_text('Not installed. Nothing is downloaded until you ask.')),
        if (status.problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _reason(status.problem!),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (status.offered && !status.installed && !busy)
              FilledButton(
                key: ValueKey('hunspell-${bundle.id}-install'),
                onPressed: _working == null ? () => _install(bundle) : null,
                child: Text(_text('Download')),
              ),
            if (busy)
              TextButton(
                onPressed: () => _cancellation?.cancel(),
                child: Text(_text('Cancel')),
              ),
            if (status.installed && !busy)
              TextButton(
                key: ValueKey('hunspell-${bundle.id}-remove'),
                onPressed: _working == null
                    ? () => _run(
                        () => widget.host.remove(bundle),
                        working: bundle.id,
                      )
                    : null,
                child: Text(_text('Remove')),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = <Widget>[
      Text(
        [
          _text(
            'Optional spelling dictionaries are downloaded on request and checked on this device. The spelling engine (Hunspell 1.7.2, MPL 1.1) is part of the app; only dictionary data is downloaded.',
          ),
          if (widget.morphHost != null)
            _text(
              'The same applies to the Arabic morphology database: the analyzer (MIT) is part of the app, only its data is downloaded.',
            ),
        ].join(' '),
      ),
      const SizedBox(height: 16),
    ];
    if (_loading) {
      children.add(const LinearProgressIndicator());
    } else {
      for (final status in widget.host.statuses) {
        children
          ..add(_entry(status, theme))
          ..add(const SizedBox(height: 16));
      }
      final morphHost = widget.morphHost;
      if (morphHost != null) {
        children
          ..add(const Divider())
          ..add(const SizedBox(height: 8))
          ..add(_morphEntry(morphHost, theme))
          ..add(const SizedBox(height: 16))
          ..add(_modelEntry(morphHost, theme))
          ..add(const SizedBox(height: 16));
      }
    }
    if (_error != null) {
      children.add(
        Text(
          _reason(_error!),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      );
    }
    return AlertDialog(
      title: Text(
        _text(
          widget.morphHost == null
              ? 'Spelling dictionaries'
              : 'Dictionaries and language data',
        ),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              showLicensePage(context: context, applicationName: 'CrispOffice'),
          child: Text(_text('Licences')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_text('Close')),
        ),
      ],
    );
  }
}

Future<void> showStudioHunspellSetup(
  BuildContext context, {
  StudioHunspellHost? host,
  StudioArabicMorphHost? morphHost,
}) => showDialog<void>(
  context: context,
  builder: (_) => StudioHunspellSetupDialog(
    host: host ?? studioHunspellHost,
    morphHost: morphHost ?? studioArabicMorphHost,
  ),
);
