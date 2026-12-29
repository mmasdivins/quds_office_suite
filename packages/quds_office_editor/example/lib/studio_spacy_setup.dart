import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quds_proofing_spacy/quds_proofing_spacy.dart';
import 'package:quds_proofing_spacy/quds_proofing_spacy_grammar.dart'
    show SpacyGrammarFamily, spacyGrammarQualifiedFamilies;

import 'studio_download_catalog.dart';
import 'studio_error_text.dart';
import 'studio_spacy_host.dart';
import 'studio_strings.dart';

String _short(String hash) =>
    hash.length > 12 ? '${hash.substring(0, 12)}…' : hash;

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Explicit setup for optional local German analysis: shows exactly what
/// would be downloaded (immutable source, size, SHA-256, licenses), installs
/// only on request, and exposes the default-off manual grammar opt-in with
/// the qualification of the exact native build.
class StudioSpacySetupDialog extends StatefulWidget {
  const StudioSpacySetupDialog({super.key, required this.host});

  final StudioSpacyHost host;

  @override
  State<StudioSpacySetupDialog> createState() => _StudioSpacySetupDialogState();
}

class _StudioSpacySetupDialogState extends State<StudioSpacySetupDialog> {
  bool _loading = true;
  bool _working = false;
  double? _progress;
  String? _error;
  StudioSpacyInstallCancellation? _cancellation;

  String _text(String text) => StudioStrings.of(context).productivity(text);

  String _reason(String error) =>
      studioErrorText(error, StudioStrings.of(context));

  String _filled(String text, List<Object> values) =>
      StudioStrings.of(context).filled(text, values);

  @override
  void initState() {
    super.initState();
    widget.host.addListener(_changed);
    unawaited(_run(widget.host.refresh, loading: true));
  }

  @override
  void dispose() {
    widget.host.removeListener(_changed);
    _cancellation?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool loading = false,
  }) async {
    setState(() {
      _error = null;
      _working = !loading;
      _loading = loading;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _loading = false;
          _progress = null;
          _cancellation = null;
        });
      }
    }
  }

  Future<void> _install() async {
    final cancellation = StudioSpacyInstallCancellation();
    setState(() {
      _cancellation = cancellation;
      _progress = 0;
    });
    await studioDownloadActivity.track(
      studioSpacyGermanId,
      cancel: cancellation.cancel,
      download: (report) => _run(
        () => widget.host.install(
          cancellation: cancellation,
          onProgress: (received, total) {
            report(received, total);
            if (mounted) setState(() => _progress = received / total);
          },
        ),
      ),
    );
  }

  Future<void> _installLanguage(SpacyLanguage language) async {
    final cancellation = StudioSpacyInstallCancellation();
    setState(() {
      _cancellation = cancellation;
      _progress = 0;
    });
    await studioDownloadActivity.track(
      studioSpacyLanguageId(language),
      cancel: cancellation.cancel,
      download: (report) => _run(
        () => widget.host.installLanguage(
          language,
          cancellation: cancellation,
          onProgress: (received, total) {
            report(received, total);
            if (mounted) setState(() => _progress = received / total);
          },
        ),
      ),
    );
  }

  /// English and French: separately downloaded bundles opened by a
  /// v2-capable native package. Analysis only; no grammar is offered.
  List<Widget> _languageSection(StudioSpacyStatus status, ThemeData theme) {
    if (status.languages.isEmpty) return const [];
    final widgets = <Widget>[
      const SizedBox(height: 16),
      Text(_text('More analysis languages'), style: theme.textTheme.titleSmall),
      Text(
        _text(
          'Tokens, lemmas, part of speech, morphology, dependencies, sentences and named entities. Analysis only: no grammar suggestions are offered for these languages.',
        ),
      ),
    ];
    for (final item in status.languages) {
      final download = item.download;
      final runtime = item.runtime;
      final name = _text(item.language.displayName);
      widgets.add(const SizedBox(height: 8));
      if (!item.offered || download == null) {
        widgets.add(
          Text(
            '$name: ${_text(item.unavailableReason ?? 'not available here.')}',
            key: Key('spacy-language-${item.language.code}-unavailable'),
          ),
        );
        continue;
      }
      final files = download.files
          .map(
            (file) =>
                '${file.file} ${_megabytes(file.bytes)} · SHA-256 ${file.sha256}',
          )
          .join('\n');
      widgets.addAll([
        Text(
          '$name (${download.bundle.modelName} ${download.bundle.modelVersion})'
          '${item.installed ? ' · ${_text('installed and verified')}' : ''}',
          style: theme.textTheme.labelLarge,
        ),
        if (item.problem != null)
          Text(
            _reason(item.problem!),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ExpansionTile(
          key: Key('spacy-language-${item.language.code}-details'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            _filled('Source, files and license ({})', [
              _megabytes(download.totalBytes),
            ]),
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(
                [
                  _filled('Source: {} at revision {}', [
                    'https://huggingface.co/${download.repository}',
                    download.revision,
                  ]),
                  files,
                  item.bundledRuntime
                      ? _text(
                          'Opened by the analysis library built into this app; only these model files are downloaded.',
                        )
                      : item.runtimeInstalled
                      ? _text('Native package already installed.')
                      : _filled('Also downloads the native package {}.', [
                          '${runtime!.url} (${_megabytes(runtime.archiveBytes)} · SHA-256 ${runtime.archiveSha256})',
                        ]),
                  _text(
                    'Every file is checked against its compiled-in digest before use.',
                  ),
                  '',
                  _filled('Licence: {}', [download.license]),
                  '',
                  _filled('Qualification: {}', [download.qualification]),
                ].join('\n'),
                key: Key('spacy-language-${item.language.code}-source'),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            if (!item.installed)
              FilledButton.tonal(
                key: Key('spacy-language-${item.language.code}-install'),
                onPressed: _working
                    ? null
                    : () => _installLanguage(item.language),
                child: Text(
                  _filled('Download {} ({})', [
                    name,
                    _megabytes(item.downloadBytes),
                  ]),
                ),
              ),
            if (item.installed || item.problem != null)
              TextButton(
                key: Key('spacy-language-${item.language.code}-remove'),
                onPressed: _working
                    ? null
                    : () =>
                          _run(() => widget.host.removeLanguage(item.language)),
                child: Text(_filled('Remove {}', [name])),
              ),
          ],
        ),
      ]);
    }
    return widgets;
  }

  /// Folded in, but at hand before the download.
  Widget _details(int bytes, List<Widget> children) => ExpansionTile(
    key: const Key('spacy-setup-details'),
    tilePadding: EdgeInsets.zero,
    title: Text(_filled('Source, files and license ({})', [_megabytes(bytes)])),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: children,
  );

  @override
  Widget build(BuildContext context) {
    final status = widget.host.status;
    final theme = Theme.of(context);
    final package = status.package;
    final german = StudioStrings.of(context).language == StudioLanguage.de;
    final children = <Widget>[
      Text(_filled('This device: {}', [status.platformLabel])),
      const SizedBox(height: 8),
      Text(
        _text(
          'German (Germany) tokens, lemmas, part of speech, morphology, dependencies and sentences, computed on this device with the de_core_news_sm 3.8.0 model. Text never leaves the device and analysis never downloads anything.',
        ),
      ),
      const SizedBox(height: 12),
    ];
    if (_loading) {
      children.add(const LinearProgressIndicator());
    } else if (status.source == StudioSpacySource.developer) {
      children.addAll([
        Text(
          _text('Developer configuration'),
          style: theme.textTheme.titleSmall,
        ),
        Text(
          _filled(
            'Environment variables select the model bundle and native library ({}).',
            [_short(status.librarySha256 ?? '')],
          ),
        ),
      ]);
    } else if (!status.configured && status.bundledLibrary) {
      final files = SpacyBundleDownload.files
          .map(
            (file) =>
                '${file.file} ${_megabytes(file.bytes)} · SHA-256 ${file.sha256}',
          )
          .join('\n');
      children.addAll([
        _details(status.downloadBytes, [
          SelectableText(
            [
              _filled(
                'The analysis library is built into this app ({}). Only the model files are downloaded, from {} at revision {}:',
                [
                  _short(status.librarySha256 ?? ''),
                  'https://huggingface.co/$spacyHuggingFaceRepository',
                  spacyBundleDownload.revision,
                ],
              ),
              files,
              _text(
                'Every file is checked against its compiled-in digest before use.',
              ),
            ].join('\n'),
            key: const Key('spacy-setup-source'),
          ),
          const SizedBox(height: 8),
          Text(
            _text(
              'Licences: spaCy model de_core_news_sm (MIT; source data notices included, installed with the files). The notices of the library (CrispEmbed and ggml MIT, PCRE2 BSD, Unicode data) are in Licences.',
            ),
          ),
        ]),
      ]);
    } else if (!status.configured) {
      if (package == null) {
        children.add(
          Text(
            _text(
              status.unavailableReason ?? 'Not available on this platform.',
            ),
            key: const Key('spacy-setup-unavailable'),
          ),
        );
      } else {
        children.addAll([
          _details(status.downloadBytes, [
            SelectableText(
              [
                _filled('Source: {}', [package.url]),
                _filled('Size: {} · SHA-256 {}', [
                  _megabytes(package.archiveBytes),
                  package.archiveSha256,
                ]),
                _text(
                  'Every byte is checked against this digest before anything is unpacked; the native library and model are then verified individually and installed atomically.',
                ),
              ].join('\n'),
              key: const Key('spacy-setup-source'),
            ),
            const SizedBox(height: 8),
            Text(
              _text(
                'Licences: spaCy model de_core_news_sm (MIT; source data notices included), CrispEmbed and ggml (MIT), PCRE2 (BSD), Unicode data notice. Full texts are installed with the files.',
              ),
            ),
            if (package.systemRequirements.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _filled('Requires: {}.', [
                  package.systemRequirements.join('; '),
                ]),
              ),
            ],
          ]),
        ]);
      }
    } else {
      children.addAll([
        Text(
          _text(
            status.problem == null
                ? 'Installed and verified'
                : 'Needs attention',
          ),
          style: theme.textTheme.titleSmall,
        ),
        if (status.problem != null)
          Text(
            _reason(status.problem!),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (status.librarySha256 != null)
          Text(
            _filled(
              status.bundledLibrary
                  ? 'Native build {} (built into this app)'
                  : 'Native build {}',
              [_short(status.librarySha256!)],
            ),
          ),
      ]);
    }
    if (!_loading && status.configured && status.problem == null) {
      final qualification = status.qualification;
      children.addAll([
        const SizedBox(height: 12),
        SwitchListTile(
          key: const Key('spacy-setup-analysis'),
          contentPadding: EdgeInsets.zero,
          title: Text(_text('German text analysis view')),
          value: status.analysisEnabled,
          onChanged: _working || status.source == StudioSpacySource.developer
              ? null
              : (value) => _run(() => widget.host.setAnalysisEnabled(value)),
        ),
        SwitchListTile(
          key: const Key('spacy-setup-grammar'),
          contentPadding: EdgeInsets.zero,
          title: Text(_text('Manual German grammar suggestions')),
          subtitle: Text(
            _text(
              status.grammarOffered
                  ? 'Off by default. Runs only for “Check document”, never while typing; every suggestion is reviewed before it changes text.'
                  : 'Not available: this exact native build has no recorded grammar qualification.',
            ),
          ),
          value: status.grammarEnabled,
          onChanged: _working || !status.grammarOffered
              ? null
              : (value) => _run(() => widget.host.setGrammarEnabled(value)),
        ),
        if (status.grammarOffered)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final family in SpacyGrammarFamily.values)
                  CheckboxListTile(
                    key: Key('spacy-setup-grammar-family-${family.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      german ? family.labelDe : _text(family.labelEn),
                    ),
                    subtitle: Text(
                      spacyGrammarQualifiedFamilies.contains(family)
                          ? '${_filled('Qualified ({}).', [family.ruleId])} ${german ? family.explanationDe : _text(family.explanationEn)}'
                          : _filled(
                              'Experimental, not qualified — off by default ({}).',
                              [family.ruleId],
                            ),
                    ),
                    value: status.grammarFamilies.contains(family.id),
                    onChanged: _working || !status.grammarEnabled
                        ? null
                        : (value) => _run(
                            () => widget.host.setGrammarFamilies({
                              ...status.grammarFamilies.where(
                                (id) => id != family.id,
                              ),
                              if (value ?? false) family.id,
                            }),
                          ),
                  ),
              ],
            ),
          ),
        if (status.nerOffered)
          SwitchListTile(
            key: const Key('spacy-setup-ner'),
            contentPadding: EdgeInsets.zero,
            title: Text(_text('Named entities (optional download)')),
            subtitle: Text(
              _text(
                'Shows people, places and organizations in the analysis view. Not used for grammar suggestions.',
              ),
            ),
            value: status.nerEnabled,
            onChanged: _working
                ? null
                : (value) => _run(() => widget.host.setNerEnabled(value)),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(_text('What this build is qualified for')),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(
                qualification == null
                    ? _text('No recorded qualification for this exact build.')
                    : [
                        _filled('Analysis: {}', [qualification.analysis]),
                        _filled('Grammar: {}', [
                          qualification.grammar ??
                              _text('not qualified for this build.'),
                        ]),
                        if (qualification.limitations.isNotEmpty)
                          _filled('Limits: {}', [
                            qualification.limitations.join(' '),
                          ]),
                      ].join('\n\n'),
                key: const Key('spacy-setup-qualification'),
              ),
            ),
          ],
        ),
      ]);
    }
    if (!_loading) children.addAll(_languageSection(status, theme));
    if (_progress != null) {
      children.addAll([
        const SizedBox(height: 12),
        LinearProgressIndicator(value: _progress),
      ]);
    }
    if (_error != null) {
      children.addAll([
        const SizedBox(height: 12),
        Text(
          _reason(_error!),
          key: const Key('spacy-setup-error'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ]);
    }
    return AlertDialog(
      title: Text(_text('Local text analysis')),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
      actions: [
        if (_cancellation != null)
          TextButton(
            onPressed: () => _cancellation?.cancel(),
            child: Text(_text('Cancel download')),
          ),
        if (!_loading &&
            status.source == StudioSpacySource.none &&
            status.installOffered)
          FilledButton(
            key: const Key('spacy-setup-install'),
            onPressed: _working ? null : _install,
            child: Text(
              _filled('Download and install ({})', [
                _megabytes(status.downloadBytes),
              ]),
            ),
          ),
        if (!_loading && status.source == StudioSpacySource.installed)
          TextButton(
            key: const Key('spacy-setup-remove'),
            onPressed: _working ? null : () => _run(widget.host.remove),
            child: Text(_text('Remove')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_text('Close')),
        ),
      ],
    );
  }
}

/// Opens the setup dialog.
Future<void> showStudioSpacySetup(
  BuildContext context, {
  StudioSpacyHost? host,
}) => showDialog<void>(
  context: context,
  builder: (_) => StudioSpacySetupDialog(host: host ?? studioSpacyHost),
);
