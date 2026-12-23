import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'studio_assistant_client.dart';
import 'studio_assistant_credential_settings.dart'
    if (dart.library.io) 'studio_assistant_credential_settings_io.dart'
    as credential_ui;
import 'studio_assistant_settings.dart';
import 'studio_keyboard_dialog.dart';
import 'studio_strings.dart';

/// Configures the user's own inference endpoint without sending document text.
Future<AssistantSettings?> showStudioAssistantSettings(
  BuildContext context, {
  required StudioAssistantSettingsStore store,
  required StudioAssistantClient client,
  required AssistantSettings initial,
  StudioLanguage language = StudioLanguage.en,
}) => showStudioKeyboardDialog<AssistantSettings>(
  context: context,
  builder: (_) => StudioAssistantSettingsDialog(
    store: store,
    client: client,
    initial: initial,
    language: language,
  ),
);

class StudioAssistantSettingsDialog extends StatefulWidget {
  const StudioAssistantSettingsDialog({
    super.key,
    required this.store,
    required this.client,
    required this.initial,
    this.language = StudioLanguage.en,
  });

  final StudioAssistantSettingsStore store;
  final StudioAssistantClient client;
  final AssistantSettings initial;
  final StudioLanguage language;

  @override
  State<StudioAssistantSettingsDialog> createState() =>
      _StudioAssistantSettingsDialogState();
}

class _StudioAssistantSettingsDialogState
    extends State<StudioAssistantSettingsDialog> {
  final _modelMenu = MenuController();
  final _saveFocus = FocusNode(debugLabel: 'assistant-settings-save');
  final _modelFocus = FocusNode(debugLabel: 'assistant-model-field');
  late String _providerId = widget.initial.providerId;
  late bool _useApiKey = widget.initial.usesApiKey;
  late final _baseUrl = TextEditingController(
    text: widget.initial.baseUrl.isEmpty
        ? widget.initial.provider.defaultBaseUrl
        : widget.initial.baseUrl,
  );
  late final _model = TextEditingController(text: widget.initial.model);
  late final _limit = TextEditingController(
    text: '${widget.initial.maxOutputTokens}',
  );
  late final _responseTimeout = TextEditingController(
    text: '${widget.initial.responseTimeoutSeconds}',
  );
  final _key = TextEditingController();
  final _webKey = TextEditingController();
  late bool _documentTools = widget.initial.documentTools;
  late bool _webSearch = widget.initial.webSearch;
  late bool _confirmWebSearch = widget.initial.confirmWebSearch;
  Future<bool?>? _savedSearchKey;
  List<String> _models = const [];
  AssistantCancellationToken? _cancellation;
  int _keyLoad = 0;
  bool _busy = false;
  bool _loadingKey = false;
  bool _loadingModels = false;
  bool _automaticDiscoveryAttempted = false;
  bool _persisting = false;
  bool _obscure = true;
  String? _error;
  String? _notice;

  String _t(String en, String de, String ar) => switch (widget.language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  AssistantSettings get _settings => AssistantSettings(
    providerId: _providerId,
    baseUrl: _baseUrl.text.trim(),
    model: _model.text.trim(),
    maxOutputTokens: int.tryParse(_limit.text) ?? 0,
    responseTimeoutSeconds: int.tryParse(_responseTimeout.text) ?? 0,
    useApiKey: _useApiKey,
    documentTools: _documentTools,
    webSearch: _webSearch,
    confirmWebSearch: _confirmWebSearch,
  );

  @override
  void initState() {
    super.initState();
    _modelFocus.addListener(() {
      if (_modelFocus.hasFocus && _models.isEmpty) unawaited(_restoreModels());
    });
    unawaited(_loadConnection(initial: true));
    if (_webSearch) _savedSearchKey = _searchKeyStatus();
  }

  Future<void> _loadConnection({bool initial = false}) async {
    final provider = _providerId;
    final baseUrl = _baseUrl.text;
    if (_settings.usesApiKey) await _loadKey();
    if (!mounted || provider != _providerId || baseUrl != _baseUrl.text) return;
    unawaited(_restoreModels());
    if (initial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_busy &&
            !_loadingKey &&
            ModalRoute.isCurrentOf(context) == true &&
            FocusScope.of(context).focusedChild == null) {
          _saveFocus.requestFocus();
        }
      });
    }
  }

  Future<bool?> _searchKeyStatus() async {
    try {
      return (await widget.store.loadSearchKey())?.isNotEmpty == true;
    } on AssistantException {
      return null;
    }
  }

  void _setWebSearch(bool enabled) => setState(() {
    _webSearch = enabled;
    _savedSearchKey = enabled ? _searchKeyStatus() : null;
  });

  @override
  void dispose() {
    _keyLoad++;
    _cancellation?.cancel();
    _baseUrl.dispose();
    _model.dispose();
    _limit.dispose();
    _responseTimeout.dispose();
    _key.dispose();
    _webKey.dispose();
    _saveFocus.dispose();
    _modelFocus.dispose();
    super.dispose();
  }

  String _message(Object error) => error is AssistantException
      ? error.message
      : _t(
          'Could not access the selected credential storage. Unlock it in Credential storage and try again.',
          'Der gewählte Zugangsdaten-Speicher ist nicht verfügbar. Entsperren Sie ihn unter Zugangsdaten-Speicher und versuchen Sie es erneut.',
          'تعذر الوصول إلى مخزن بيانات الاعتماد. افتحه من إعدادات التخزين ثم أعد المحاولة.',
        );

  Future<void> _loadKey() async {
    final generation = ++_keyLoad;
    final settings = _settings;
    setState(() => _loadingKey = true);
    try {
      // An unfinished custom endpoint has no credential identity yet.
      settings.effectiveBaseUri;
      final value = await widget.store.loadApiKey(settings);
      if (!mounted || generation != _keyLoad) return;
      setState(() {
        _key.text = value ?? '';
        if (_key.text.isNotEmpty) _useApiKey = true;
        _error = null;
      });
    } on Object catch (error) {
      if (mounted && generation == _keyLoad) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && generation == _keyLoad) {
        setState(() => _loadingKey = false);
      }
    }
  }

  void _routeChanged() {
    _keyLoad++;
    _cancellation?.cancel();
    _key.clear();
    _useApiKey = assistantProviderById(_providerId)!.requiresKey;
    _loadingKey = false;
    _loadingModels = false;
    _automaticDiscoveryAttempted = false;
    _models = const [];
    _error = null;
    _notice = null;
  }

  void _selectProvider(String? id) {
    if (id == null || id == _providerId) return;
    setState(() {
      _routeChanged();
      _providerId = id;
      _useApiKey = assistantProviderById(id)!.requiresKey;
      _baseUrl.text = assistantProviderById(id)!.defaultBaseUrl;
      _model.clear();
    });
    if (_baseUrl.text.isNotEmpty) unawaited(_loadConnection());
  }

  Future<void> _restoreModels() async {
    if (!mounted || _busy || _loadingKey || _loadingModels) return;
    final generation = _keyLoad;
    final settings = _settings;
    final List<String> cached;
    try {
      cached = await widget.store.loadModels(settings);
    } on AssistantException {
      return;
    }
    if (!mounted || generation != _keyLoad || _busy || _loadingModels) return;
    if (cached.isNotEmpty) {
      setState(() => _models = cached);
      return;
    }
    if (_automaticDiscoveryAttempted ||
        (settings.usesApiKey && _key.text.trim().isEmpty)) {
      return;
    }
    _automaticDiscoveryAttempted = true;
    await _discover();
  }

  Future<void> _discover() async {
    if (_busy || _loadingKey || _loadingModels) return;
    final cancellation = AssistantCancellationToken();
    _cancellation = cancellation;
    final settings = _settings;
    setState(() {
      _loadingModels = true;
      _error = null;
      _notice = null;
    });
    try {
      final models = await widget.client.listModels(
        settings: settings,
        apiKey: _key.text,
        cancellation: cancellation,
      );
      if (!mounted ||
          cancellation.isCancelled ||
          !identical(_cancellation, cancellation)) {
        return;
      }
      setState(() {
        if (models.isNotEmpty) _models = models;
        _notice = _t(
          'Found ${models.length} models. Choose a text/chat model.',
          '${models.length} Modelle gefunden. Wählen Sie ein Text-/Chatmodell.',
          'تم العثور على ${models.length} نماذج. اختر نموذج محادثة نصية.',
        );
      });
      try {
        await widget.store.cacheModels(settings, models);
      } on Object {
        // A read-only settings directory can still use the in-memory results.
      }
    } on Object catch (error) {
      if (mounted &&
          !cancellation.isCancelled &&
          identical(_cancellation, cancellation)) {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted && identical(_cancellation, cancellation)) {
        setState(() => _loadingModels = false);
      }
    }
  }

  Future<void> _save() async {
    if (_busy || _loadingKey) return;
    _keyLoad++;
    _cancellation?.cancel();
    setState(() {
      _busy = true;
      _persisting = true;
      _error = null;
      _notice = null;
    });
    try {
      final settings = _settings;
      settings.validate();
      final key = _key.text.trim();
      if (settings.usesApiKey && key.isEmpty) {
        throw AssistantException(
          AssistantErrorCode.configuration,
          _t(
            'Enter your API key.',
            'Geben Sie Ihren API-Schlüssel ein.',
            'أدخل مفتاح API الخاص بك.',
          ),
        );
      }
      final searchKey = _webKey.text.trim();
      if (settings.webSearch && searchKey.isEmpty) {
        await widget.store.loadEnabledSearchKey(settings);
      }
      if (settings.usesApiKey) await widget.store.saveApiKey(settings, key);
      if (searchKey.isNotEmpty) await widget.store.saveSearchKey(searchKey);
      await widget.store.save(settings);
      if (mounted) {
        setState(() => _persisting = false);
        Navigator.of(context).pop(settings);
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _persisting = false;
        });
      }
    }
  }

  Future<void> _forget() async {
    if (_busy) return;
    _keyLoad++;
    setState(() {
      _busy = true;
      _persisting = true;
      _loadingKey = false;
    });
    try {
      await widget.store.forgetApiKey(_settings);
      if (!mounted) return;
      setState(() {
        _key.clear();
        _useApiKey = _settings.provider.requiresKey;
        _error = null;
        _notice = _t(
          'Saved key removed.',
          'Gespeicherter Schlüssel entfernt.',
          'تم حذف المفتاح المحفوظ.',
        );
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _persisting = false;
        });
      }
    }
  }

  Future<void> _credentialSettings() async {
    try {
      await credential_ui.showAssistantCredentialSettings(
        context,
        language: widget.language,
      );
      if (mounted) {
        if (_webSearch) setState(() => _savedSearchKey = _searchKeyStatus());
        await _loadKey();
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: widget.language == StudioLanguage.ar
        ? TextDirection.rtl
        : TextDirection.ltr,
    child: PopScope(
      canPop: !_persisting,
      child: AlertDialog(
        key: const ValueKey('assistant-settings-dialog'),
        scrollable: true,
        title: Text(
          _t('Assistant settings', 'Assistent einrichten', 'إعدادات المساعد'),
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _t(
                  'Use your own provider account. Requests are billed by your provider.',
                  'Verwenden Sie Ihr eigenes Anbieterkonto. Ihr Anbieter rechnet die Anfragen ab.',
                  'استخدم حسابك لدى المزود. تتم فوترة الطلبات من خلاله.',
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                key: ValueKey('assistant-provider-$_providerId'),
                initialValue: _providerId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _t('Provider', 'Anbieter', 'المزود'),
                ),
                items: [
                  for (final provider in assistantProviders)
                    DropdownMenuItem(
                      value: provider.id,
                      child: Text(
                        provider.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy ? null : _selectProvider,
              ),
              const SizedBox(height: 12),
              studioSubmitOnEnter(
                controller: _baseUrl,
                submit: _save,
                child: TextField(
                  key: const ValueKey('assistant-base-url'),
                  onSubmitted: (_) => unawaited(_save()),
                  controller: _baseUrl,
                  enabled: !_busy,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: _t(
                      'API base URL',
                      'API-Basis-URL',
                      'عنوان API الأساسي',
                    ),
                    hintText: 'https://your-provider.example/v1',
                    helperText: _providerId == 'scaleway'
                        ? 'https://api.scaleway.ai/<PROJECT_ID>/v1'
                        : null,
                  ),
                  onChanged: (_) => setState(_routeChanged),
                ),
              ),
              const SizedBox(height: 12),
              if (!_settings.provider.requiresKey)
                SwitchListTile.adaptive(
                  key: const ValueKey('assistant-use-api-key'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _t(
                      'Use API key',
                      'API-Schlüssel verwenden',
                      'استخدام مفتاح API',
                    ),
                  ),
                  subtitle: Text(
                    _t(
                      'Turn off for an endpoint without authentication.',
                      'Für einen Endpunkt ohne Anmeldung ausschalten.',
                      'أوقفه إذا كان الخادم لا يتطلب مصادقة.',
                    ),
                  ),
                  value: _useApiKey,
                  onChanged: _busy
                      ? null
                      : (value) {
                          setState(() {
                            _useApiKey = value;
                            _keyLoad++;
                            _loadingKey = false;
                          });
                          if (value && _key.text.isEmpty) unawaited(_loadKey());
                        },
                ),
              studioSubmitOnEnter(
                controller: _key,
                submit: _save,
                child: TextField(
                  key: const ValueKey('assistant-api-key'),
                  onSubmitted: (_) => unawaited(_save()),
                  controller: _key,
                  enabled: !_busy,
                  obscureText: _obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => setState(() {
                    _cancellation?.cancel();
                    _loadingModels = false;
                    _automaticDiscoveryAttempted = false;
                    _keyLoad++;
                    _loadingKey = false;
                    if (_key.text.isNotEmpty) _useApiKey = true;
                  }),
                  decoration: InputDecoration(
                    labelText: _t(
                      'API key / inference token',
                      'API-Schlüssel / Inferenz-Token',
                      'مفتاح API / رمز الاستدلال',
                    ),
                    suffixIcon: IconButton(
                      tooltip: _obscure
                          ? _t(
                              'Show key',
                              'Schlüssel anzeigen',
                              'إظهار المفتاح',
                            )
                          : _t(
                              'Hide key',
                              'Schlüssel verbergen',
                              'إخفاء المفتاح',
                            ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _busy ? null : _loadKey,
                    child: Text(
                      _t(
                        'Load saved key',
                        'Gespeicherten Schlüssel laden',
                        'تحميل المفتاح المحفوظ',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _forget,
                    child: Text(
                      _t(
                        'Remove saved key',
                        'Gespeicherten Schlüssel entfernen',
                        'حذف المفتاح المحفوظ',
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                kIsWeb
                    ? _t(
                        'The key stays in this browser session.',
                        'Der Schlüssel bleibt in dieser Browsersitzung.',
                        'يبقى المفتاح في جلسة المتصفح هذه.',
                      )
                    : _t(
                        'Keys use your selected credential storage.',
                        'Schlüssel verwenden den gewählten Zugangsdaten-Speicher.',
                        'تُحفظ المفاتيح في مخزن بيانات الاعتماد المحدد.',
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (credential_ui.assistantCredentialSettingsAvailable)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _credentialSettings,
                    icon: const Icon(Icons.key_outlined, size: 18),
                    label: Text(
                      _t(
                        'Credential storage',
                        'Zugangsdaten-Speicher',
                        'تخزين بيانات الاعتماد',
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: studioSubmitOnEnter(
                        controller: _model,
                        submit: _save,
                        canSubmit: () {
                          final filter = _model.text.trim().toLowerCase();
                          return !_modelMenu.isOpen ||
                              !_models.any(
                                (model) => model.toLowerCase().contains(filter),
                              );
                        },
                        child: DropdownMenu<String>(
                          key: const ValueKey('assistant-model'),
                          controller: _model,
                          menuController: _modelMenu,
                          focusNode: _modelFocus,
                          onSelected: (model) {
                            if (model == null) unawaited(_save());
                          },
                          enabled: !_busy,
                          expandedInsets: EdgeInsets.zero,
                          menuHeight: 280,
                          requestFocusOnTap: true,
                          enableFilter: true,
                          label: Text(_t('Model', 'Modell', 'النموذج')),
                          dropdownMenuEntries: [
                            for (final model in _models)
                              DropdownMenuEntry(
                                value: model,
                                label: model,
                                labelWidget: Text(
                                  model,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    key: const ValueKey('assistant-discover-models'),
                    onPressed: _busy || _loadingKey || _loadingModels
                        ? null
                        : _discover,
                    tooltip: _t(
                      'Load models',
                      'Modelle laden',
                      'تحميل النماذج',
                    ),
                    icon: _loadingModels
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              studioSubmitOnEnter(
                controller: _limit,
                submit: _save,
                child: TextField(
                  key: const ValueKey('assistant-output-limit'),
                  onSubmitted: (_) => unawaited(_save()),
                  controller: _limit,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: _t(
                      'Maximum output tokens',
                      'Maximale Ausgabetokens',
                      'الحد الأقصى لرموز الإخراج',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              studioSubmitOnEnter(
                controller: _responseTimeout,
                submit: _save,
                child: TextField(
                  key: const ValueKey('assistant-response-timeout'),
                  onSubmitted: (_) => unawaited(_save()),
                  controller: _responseTimeout,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: _t(
                      'Model response timeout (seconds)',
                      'Zeitlimit pro Modellantwort (Sekunden)',
                      'مهلة استجابة النموذج (ثوانٍ)',
                    ),
                  ),
                ),
              ),
              SwitchListTile(
                title: Text(
                  _t('Document tools', 'Dokumentwerkzeuge', 'أدوات المستند'),
                ),
                value: _documentTools,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _documentTools = value),
              ),
              SwitchListTile(
                key: const ValueKey('assistant-web-search'),
                title: Text(_t('Web search', 'Websuche', 'البحث على الويب')),
                value: _webSearch,
                onChanged: _busy ? null : _setWebSearch,
              ),
              if (_webSearch)
                SwitchListTile(
                  key: const ValueKey('assistant-confirm-web-search'),
                  title: Text(
                    _t(
                      'Confirm each web search',
                      'Jede Suchanfrage bestätigen',
                      'تأكيد كل بحث على الويب',
                    ),
                  ),
                  subtitle: _confirmWebSearch
                      ? null
                      : Text(
                          _t(
                            'Queries are sent to Tavily automatically.',
                            'Suchanfragen werden automatisch an Tavily gesendet.',
                            'تُرسل استعلامات البحث إلى Tavily تلقائيًا.',
                          ),
                        ),
                  value: _confirmWebSearch,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _confirmWebSearch = value),
                ),
              if (_webSearch)
                FutureBuilder<bool?>(
                  future: _savedSearchKey,
                  builder: (context, snapshot) => studioSubmitOnEnter(
                    controller: _webKey,
                    submit: _save,
                    child: TextField(
                      key: const ValueKey('assistant-search-key'),
                      onSubmitted: (_) => unawaited(_save()),
                      controller: _webKey,
                      enabled: !_busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: snapshot.data == true
                            ? _t(
                                'Tavily API key saved',
                                'Tavily-API-Schlüssel gespeichert',
                                'مفتاح Tavily API محفوظ',
                              )
                            : _t(
                                'Tavily API key',
                                'Tavily-API-Schlüssel',
                                'مفتاح Tavily API',
                              ),
                        hintText: snapshot.data == true
                            ? _t(
                                'Enter a new key to replace it',
                                'Neuen Schlüssel zum Ersetzen eingeben',
                                'أدخل مفتاحًا جديدًا لاستبداله',
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              if (_busy || _loadingKey)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (_notice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_notice!),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    key: const ValueKey('assistant-settings-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _persisting ? null : () => Navigator.of(context).pop(),
            child: Text(_t('Cancel', 'Abbrechen', 'إلغاء')),
          ),
          FilledButton(
            key: const ValueKey('assistant-save-settings'),
            focusNode: _saveFocus,
            autofocus: true,
            onPressed: _busy || _loadingKey ? null : _save,
            child: Text(_t('Save', 'Speichern', 'حفظ')),
          ),
        ],
      ),
    ),
  );
}
