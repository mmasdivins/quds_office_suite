import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as mail;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:quds_office_engine/quds_office_engine.dart'
    show compareOfficeText;
import 'package:quds_office_engine/quds_productivity_automation.dart'
    show
        ProductivityAction,
        ProductivityActionPlan,
        ProductivityActions,
        ProductivityApprovalOutcome,
        ProductivityFolderBrowser,
        ProductivityMailSelection,
        ProductivityMailText,
        ProductivitySnapshot;
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

import 'studio_background_sync.dart';
import 'studio_keyboard_dialog.dart';
import 'studio_diagnostics.dart';
import 'studio_live_productivity.dart';
import 'studio_mcp_mail_actions.dart';
import 'studio_mcp_mail_folder.dart';
import 'studio_productivity_export.dart';
import 'studio_device_tasks.dart';
import 'studio_chrome.dart';
import 'studio_credential_biometric_strings.dart';
import 'studio_credential_settings.dart';
import 'studio_credential_storage.dart';
import 'studio_credential_vault_unlock.dart';
import 'studio_mail_message_view.dart';
import 'studio_mail_archive_action.dart';
import 'studio_mail_archive_destination.dart';
import 'studio_mail_archive_settings_dialog.dart';
import 'studio_mail_archive_settings_store.dart';
import 'studio_mail_archive_settings_strings.dart';
import 'studio_mail_account_navigation.dart';
import 'studio_mail_account_navigation_strings.dart';
import 'studio_mail_bulk_status.dart';
import 'studio_mail_body_download.dart';
import 'studio_mail_flag_journal.dart';
import 'studio_mail_folders.dart';
import 'studio_mail_journal_dialog.dart';
import 'studio_mail_journal_strings.dart';
import 'studio_mail_archive_folder_action.dart';
import 'studio_mail_cloud.dart';
import 'studio_mail_cached_strings.dart';
import 'studio_mail_compose.dart';
import 'studio_mail_compose_request.dart';
import 'studio_mail_compose_tools.dart';
import 'studio_mail_credentials.dart';
import 'studio_mail_crypto_keyring.dart';
import 'credentials/secure_storage_macos_keychain.dart';
import 'credentials/secure_storage_service.dart' show SecureStorage;
import 'studio_productivity_accounts.dart';
import 'studio_mail_draft_store.dart';
import 'studio_mail_draft_store_native.dart';
import 'studio_mail_drafts_dialog.dart';
import 'studio_mail_drafts_strings.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_mail_offline_inbox.dart';
import 'studio_mail_local_accounts_dialog.dart';
import 'studio_mail_local_accounts_strings.dart';
import 'studio_mail_rule_strings.dart';
import 'studio_mail_server_search.dart';
import 'studio_mail_server_search_dialog.dart';
import 'studio_mail_server_search_strings.dart';
import 'studio_mail_rules_dialog.dart';
import 'studio_mail_tag_strings.dart';
import 'studio_mail_tags_dialog.dart';
import 'studio_mail_ews.dart';
import 'studio_mail_local_drafts.dart';
import 'studio_mail_message_loader.dart';
import 'studio_mail_mutation_strings.dart';
import 'studio_mail_correspondents.dart';
import 'studio_mail_mailbox_store.dart';
import 'studio_mail_indexed_search_dialog.dart';
import 'studio_mail_cached_search_strings.dart';
import 'studio_mail_offline_history.dart';
import 'studio_mail_offline_status.dart';
import 'studio_mail_offline_downloads.dart';
import 'studio_mail_cache_first.dart';
import 'studio_mail_mailbox_session.dart';
import 'studio_mail_operation.dart';
import 'studio_mail_organization_dialog.dart';
import 'studio_mail_outbox.dart';
import 'studio_mail_outbox_dialog.dart';
import 'studio_mail_outbox_strings.dart';
import 'studio_mail_presets.dart';
import 'studio_mail_polling.dart';
import 'studio_mail_fetch_activity.dart';
import 'studio_mail_inbox_layout.dart';
import 'studio_mail_remote_images.dart';
import 'studio_mail_reply.dart';
import 'studio_mail_strings.dart';
import 'studio_mail_workspace_strings.dart';
import 'studio_mail_folder_activity.dart';
import 'studio_mail_submission.dart';
import 'studio_mail_sync_dialog.dart';
import 'studio_mail_sync_strings.dart';
import 'studio_saved_mail.dart';
import 'studio_strings.dart';
import 'studio_mail_reader_labels.dart';
import 'studio_mail_multi_account_sync.dart';
import 'studio_mail_unified_inbox.dart';

/// Never salvage a partial or oversized References header from an IMAP page.
/// The shared conversation index validates every token before creating a link.
List<String> _studioMailLoadedReferences(String? raw) {
  if (raw == null || raw.length > 8192) return const <String>[];
  final value = raw.trim();
  if (value.isEmpty) return const <String>[];
  final tokens = value.split(RegExp(r'\s+'));
  return tokens.length <= MailConversationEntry.maxReferences
      ? tokens
      : const <String>[];
}

StudioMailDraftAccount _imapLocalIdentity(mail.MailAccount account) {
  final incoming = account.incoming.serverConfig;
  final authentication = account.incoming.authentication;
  return StudioMailDraftAccount(
    provider: 'imap',
    endpoint: Uri(
      scheme: incoming.socketType == mail.SocketType.ssl ? 'imaps' : 'imap',
      host: incoming.hostname,
      port: incoming.port,
    ).toString(),
    login: authentication is mail.UserNameBasedAuthentication
        ? authentication.userName
        : account.email,
    sender: account.email,
  );
}

/// A selected sign-in route expired while an asynchronous connection step ran.
/// Keep this separate from an ordinary draft-storage failure: the host must
/// retire the pending connection instead of publishing a partially opened view.
final class _StudioMailNavigationExpired implements Exception {
  const _StudioMailNavigationExpired();
}

typedef _ImapFolderPreview = ({
  int uidValidity,
  StudioLanguage language,
  List<MailMessageListItem> rows,
});

/// IMAP/SMTP client with optional host-managed account persistence.
///
/// Account setup is explicit. Remembered credentials use the selected backend;
/// session-only storage keeps them in memory for the current process.
/// Discovery and provider presets require verified encrypted transports. Every
/// network operation reports its own failure instead of presenting an empty
/// inbox.
class StudioMailDialog extends StatefulWidget {
  const StudioMailDialog({
    super.key,
    required this.strings,
    this.registerNewItem,
    this.chromeBuilder,
    this.onClose,
    this.openConnections,
    this.sharedCredentialStorage,
    this.clientFactory,
    this.messageLoaderFactory,
    this.autoConnectSavedAccount,
    this.accountDiscovery,
    this.credentialStore,
    this.credentialSettingsOpener,
    this.archiveWriter,
    this.archiveFolderWriter,
    this.draftStoreFactory,
    this.localAccountStore,
    this.remoteImageLoaderFactory,
    this.initialAccount,
    this.accountDestinationBuilder,
    this.ewsProviderFactory,
    this.jmapProviderFactory,
    this.pop3ProviderFactory,
    this.smtpFactory,
    this.cloudAuthorizer,
    this.cloudProviderFactory,
    this.enableInboxTabs = false,
    this.inboxLayoutStore,
    this.inboxPane = false,
    this.inboxPaneActive = true,
    this.unifiedInboxSource,
    this.unifiedInboxScheduler,
    this.multiAccountCoordinator,
    this.inboxPaneGeneration = 0,
    this.workspaceKeychainRevision = 0,
    this.claimWorkspaceAccount,
    this.openWorkspaceAccount,
    this.workspaceAccountHeader,
    this.openWorkspaceProvider,
  });

  final ValueChanged<VoidCallback?>? registerNewItem;
  final StudioStrings strings;
  final WidgetBuilder? chromeBuilder;

  /// Closes an embedded Mail pane. A pushed route falls back to Navigator.pop.
  final VoidCallback? onClose;
  final VoidCallback? openConnections;
  final StudioCredentialStorage? sharedCredentialStorage;

  /// Tests supply the keychain boundary without reading a platform credential.
  final StudioMailCredentialStore? credentialStore;

  /// Hosts can provide credential settings without accessing a platform store.
  /// Returns true only when the selected backend changed.
  final Future<bool> Function(BuildContext context)? credentialSettingsOpener;
  final StudioMailArchiveWriter? archiveWriter;
  final StudioMailArchiveFolderWriter? archiveFolderWriter;
  final StudioMailDraftStoreFactory? draftStoreFactory;
  final StudioMailLocalAccountStore? localAccountStore;

  /// A verified non-secret destination; choosing it never starts a connection.
  final StudioMailAccountNavigationTarget? initialAccount;

  /// Embedders may supply provider setup while retaining the guarded router.
  /// The callback is invoked only after the preceding session has drained.
  final Widget Function(
    BuildContext context,
    MailProviderKind provider,
    StudioMailAccountNavigationTarget? target,
    ValueChanged<StudioMailAccountNavigationTarget> onNavigate,
  )?
  accountDestinationBuilder;
  final StudioEwsProviderFactory? ewsProviderFactory;
  final StudioJmapProviderFactory? jmapProviderFactory;
  final StudioPop3ProviderFactory? pop3ProviderFactory;
  final StudioSmtpSubmissionFactory? smtpFactory;
  final StudioCloudAuthorizer? cloudAuthorizer;
  final StudioCloudProviderFactory? cloudProviderFactory;

  /// Studio keeps a separate account host for each open Inbox tab.
  final bool enableInboxTabs;
  final StudioMailInboxLayoutStore? inboxLayoutStore;

  final bool inboxPane;
  final bool inboxPaneActive;
  final StudioMailUnifiedInboxSource? unifiedInboxSource;
  final StudioMailUnifiedInboxScheduler? unifiedInboxScheduler;
  final StudioMailMultiAccountSyncCoordinator? multiAccountCoordinator;
  final int inboxPaneGeneration;
  final int workspaceKeychainRevision;
  final bool Function(StudioMailDraftAccount)? claimWorkspaceAccount;
  final ValueChanged<StudioMailAccountNavigationTarget>? openWorkspaceAccount;
  final Widget Function(String)? workspaceAccountHeader;
  final void Function(MailProviderKind, StudioMailAccountNavigationTarget?)?
  openWorkspaceProvider;
  final StudioMailRemoteImageLoader Function()? remoteImageLoaderFactory;

  /// Creates a fresh client for each connection attempt. Tests use this seam
  /// to control network completions without contacting an external account.
  final mail.MailClient Function(mail.MailAccount account)? clientFactory;

  /// Connect after adopting remembered credentials. Built-in clients enable
  /// this by default; hosts supplying their own factories can opt in explicitly.
  final bool? autoConnectSavedAccount;

  /// Resolves endpoint settings only; credentials are supplied after the
  /// discovery origin and IMAP/SMTP server types have been checked.
  final Future<mail.ClientConfig?> Function(String email)? accountDiscovery;

  /// Owns exact, bounded UID reads for this foreground account session.
  final StudioMailMessageLoader Function(mail.MailAccount account)?
  messageLoaderFactory;

  @override
  State<StudioMailDialog> createState() => _StudioMailDialogState();
}

class _StudioMailDialogState extends State<StudioMailDialog>
    with WidgetsBindingObserver {
  StudioMailLocalAccountStore? get _localAccounts =>
      widget.localAccountStore ??
      (widget.draftStoreFactory == null
          ? NativeStudioMailLocalAccountStore.instance
          : null);

  StudioCredentialStorage? get _sharedStorage =>
      widget.sharedCredentialStorage ??
      (widget.credentialStore == null
          ? StudioCredentialStorage.instance
          : null);

  Future<List<StudioMailAccountNavigationTarget>>? _sharedExchangeAccounts;

  void _reloadSharedExchangeAccounts() {
    if (!mounted) return;
    final accounts = StudioMailAccountNavigationTarget.savedExchange(
      _sharedStorage,
      allowKeychainPrompt: false,
    );
    setState(() {
      _sharedExchangeAccounts = accounts;
    });
  }

  static const _inboxProviders = [
    MailProviderKind.imap,
    MailProviderKind.ews,
    MailProviderKind.gmail,
    MailProviderKind.graph,
    MailProviderKind.jmap,
    MailProviderKind.pop3,
  ];
  bool _imapMeetingResponseBusy = false;
  MailAccountId? _bgSyncAccount;

  void _registerImapBackgroundSync(
    mail.MailClient client,
    mail.MailAccount account,
    int generation,
  ) {
    _unregisterImapBackgroundSync();
    final host = account.incoming.serverConfig.hostname;
    final id = MailAccountId(
      'imap-bg:${account.email}',
      profile: MailProfileId('imap', hostId: host.isNotEmpty ? host : 'imap'),
    );
    _bgSyncAccount = id;
    StudioBackgroundSyncService.instance.registerAccount(id, (
      lease, {
      folderId,
    }) async {
      if (!mounted || !_currentSession(client, generation) || _busy) return 0;
      final before = _messages.length;
      await _refreshMailbox();
      return _messages.length >= before ? (_messages.length - before) : 0;
    });
  }

  void _unregisterImapBackgroundSync() {
    final id = _bgSyncAccount;
    if (id == null) return;
    _bgSyncAccount = null;
    StudioBackgroundSyncService.instance.unregisterAccount(id);
  }

  late final _primaryInbox = _ProviderInbox(MailProviderKind.imap);
  late final _providerInboxes = {MailProviderKind.imap: _primaryInbox};
  final _extraInboxes = <_ProviderInbox>[];
  late _ProviderInbox _activeInbox = _primaryInbox;
  int _inboxActivation = 0;
  bool _unifiedInboxVisible = false;
  late final _unifiedScheduler = StudioMailUnifiedInboxScheduler(
    isActive: () => mounted && widget.inboxPaneActive && _unifiedInboxVisible,
  );
  bool _unifiedInboxOpened = false;
  final _offlineUnifiedCache = StudioMailOfflineInboxCache();

  StudioMailUnifiedInboxSource? get _unifiedSource =>
      _inboxTabs ? _primaryInbox.unifiedSource : widget.unifiedInboxSource;
  bool _inboxLayoutLoading = false;
  bool _inboxLayoutFailed = false;
  bool _explicitInboxSignIn = false;
  int _inboxLayoutRevision = 0;
  List<StudioMailAccountNavigationTarget> _workspaceLocalAccounts = const [];
  List<StudioMailAccountNavigationTarget> _workspaceSharedAccounts = const [];
  bool _workspaceSavedSignInsUnavailable = false;
  int _workspaceAccountsRevision = 0;
  bool _workspaceAccountsLoading = false;
  bool _workspaceAccountsFailed = false;
  bool _unlockingWorkspaceAccounts = false;
  int _workspaceKeychainRevision = 0;

  Widget Function(String)? get _workspaceHeader =>
      widget.workspaceAccountHeader ??
      (_inboxTabs ? _workspaceAccountMenu : null);

  StudioMailInboxLayoutStore? get _inboxLayoutStore => !_inboxTabs
      ? null
      : widget.inboxLayoutStore ??
            (widget.draftStoreFactory == null
                ? StudioMailInboxLayoutStore.instance
                : null);

  bool get _inboxTabs => widget.enableInboxTabs;
  bool get _imapPaneActive =>
      widget.inboxPaneActive &&
      (!_inboxTabs || !_unifiedInboxVisible && _activeInbox == _primaryInbox);

  Widget? _embeddedExchange;
  Completer<StudioMailAccountNavigationTarget?>? _embeddedExchangeResult;

  final _email = TextEditingController();
  final _password = TextEditingController();
  final _imapHost = TextEditingController();
  final _smtpHost = TextEditingController();
  static const _pageSize = 50;
  static const _maxHeaders = 1000;
  static const _rememberedFolderLimit = 4;
  final _messageListKey = GlobalKey(debugLabel: 'mail-imap-list');
  final _usedHeaderCursors = <String>{};
  final _confirmedFlags =
      Map<mail.MimeMessage, ({bool? read, bool? flagged})>.identity();
  final _repositoryFlags = Map<mail.MimeMessage, MailMessageFlags?>.identity();
  MailCursor? _nextHeaders;
  bool _needsRefresh = false;
  int _mailboxGeneration = 0;
  Future<void>? _pendingFlagWrite;
  final _submissionStorage = <_NativeSubmissionStorage>{};
  MailCancellationSource? _bulkCancellation;
  MailBulkFlagReport? _bulkReport;
  Map<MailRemoteIdentity, String> _bulkSubjects = const {};
  final _primaryLogin = TextEditingController();
  StudioMailImapPreset? _preset;
  bool _icloudFullAddressLogin = false;
  late final StudioMailCredentialStore _credentials;
  late final StudioMailAccountCatalogStore? _accountCatalogStore;
  StudioMailAccountCatalog? _accountCatalog;
  String? _selectedSavedAccountId;
  bool _remember = true;
  StudioMailCredentials? _lastCredentialSnapshot;
  bool _credentialSettingsOpen = false;
  bool _vaultUnlockPromptOpen = false;
  bool _credentialStoreChangePending = false;
  int _credentialStoreRevision = 0;
  bool _startTls = false;
  bool _hasSavedCredentials = false;
  bool _credentialPending = false;
  bool _accountNavigationPending = false;
  bool _navigationOwnerPending = false;
  bool _explicitAccountNavigation = false;
  StudioMailAccountNavigationTarget? _navigationTarget;
  Future<void> _transportClosing = Future<void>.value();
  StudioMailDraftStore? _retiredNavigationStore;
  StudioMailMailboxSession? _retiredNavigationView;
  StreamSubscription<StudioMailMailboxSnapshot>? _retiredNavigationSubscription;
  Future<void>? _retiredNavigationClosing;
  Object? _autoConnectTicket;
  bool _remoteImagesLoading = false;
  Uri? _loadingRemoteImage;
  StudioMailRemoteImageLoader? _remoteImageLoader;
  MailReaderController? _remoteImageOwner;
  int _settingsRevision = 0;
  int _credentialGeneration = 0;

  mail.MailClient? _client;
  mail.MailClient? _pendingClient;
  StudioMailMessageLoader? _messageLoader;
  MailCapabilities _membershipCapabilities = const MailCapabilities.none();
  StudioMailMessageLoader? _pendingLoader;
  mail.Mailbox? _messageMailbox;
  int _sessionGeneration = 0;
  final _folderActivity = StudioMailFolderActivity();

  Widget _outboxActivity() => _folderActivity.indicator(
    StudioMailFolderActivityKind.outbox,
    widget.strings.mailOutbox,
  );

  Widget _sentActivity(String label) =>
      _folderActivity.indicator(StudioMailFolderActivityKind.sent, label);

  mail.MailAccount? _account;
  List<mail.Mailbox> _mailboxes = const <mail.Mailbox>[];
  final _expandedFolders = <String>{};
  bool _unreadOnly = false;
  Timer? _mailPollTimer;
  final _fetchActivity = StudioMailFetchActivity();
  NativeStudioMailMessageLoader? _pollProbe;
  mail.Mailbox? _pollInboxMailbox;
  int _pollMinutes = StudioMailPollPreferences.defaultMinutes;
  int _snapshotRetention = 0;
  final _mailPollActivity = ValueNotifier<List<String>>([]);
  final _inboxChecks = StudioMailInboxChecks();
  String? _pollAccount;
  mail.Mailbox? _mailbox;
  List<mail.MimeMessage> _messages = const <mail.MimeMessage>[];
  final _recentFolderPreviews = <String, _ImapFolderPreview>{};
  _ImapFolderPreview? _folderPreview;
  // Refresh can keep the previously loaded tail until new pages verify it.
  int? _cachedTailBoundary;
  mail.MimeMessage? _selected;
  MailReaderController? _reader;
  StudioMailDraft? _draft;
  StudioMailDraftStore? _draftStore;
  StudioMailOutboxDialog? _outboxFolder;
  StudioMailMailboxCapture? _mailboxCapture;
  final _offlineHistory = StudioMailOfflineHistory();
  (MailAccountId, Future<List<MailRecentCorrespondent>>)? _correspondents;
  final _offlineDownloads = StudioMailOfflineDownloads();
  Future<void>? _offlineBodiesPass;
  StudioMailMailboxSession? _mailboxViewSession;
  StreamSubscription<StudioMailMailboxSnapshot>? _mailboxViewSubscription;
  Future<void> _mailboxViewClosing = Future<void>.value();
  bool _mailboxViewReleaseFailed = false;
  bool _mailboxViewReady = false;
  bool _draftRestoreNoticePending = false;
  int _mailboxViewGeneration = 0;
  Future<void> _draftStoreClosing = Future<void>.value();
  int _pendingDraftStoreCloses = 0;
  Future<void>? _draftRestoreInFlight;
  Future<void>? _admissionViewClosing;
  final _unreleasedDraftStores = <StudioMailDraftStore>[];
  bool _submissionUncertain = false;
  bool _busy = false;
  bool _refreshingHeaders = false;
  Completer<void>? _verifiedHeaderRefresh;
  Object? _cacheOpenTicket;

  /// The running write of [_markOpenedRead], and the latest message that waits
  /// for it.
  Future<void>? _markingRead;
  Object? _openAfterMarking;
  mail.Mailbox? _openingFolder;
  bool _dialogOpen = false;
  bool _manual = false;
  bool _connecting = false;
  bool _showSavedMessages = false;
  bool _savedMessagesVisited = false;
  bool _showCompactMessage = false;
  String? _error;
  String? _notice;
  String? _localAccountWarning;
  String? _cacheViewWarning;
  String? _cacheBodyWarning;
  String? get _cacheWarning => _cacheViewWarning ?? _cacheBodyWarning;
  String? _credentialError;

  bool get _navigationReleaseRequired =>
      _retiredNavigationStore != null ||
      _retiredNavigationView != null ||
      _retiredNavigationSubscription != null ||
      _mailboxViewReleaseFailed ||
      _unreleasedDraftStores.isNotEmpty;

  bool get _draftOwnershipPending =>
      _draftRestoreInFlight != null || _pendingDraftStoreCloses != 0;

  bool get _mailCloseBlocked =>
      _accountNavigationPending ||
      _draftOwnershipPending ||
      _navigationReleaseRequired ||
      // A staged observer that has not produced its first snapshot still owns
      // the mailbox; closing now would release it without a confirmed view.
      (_mailboxViewSession != null && !_mailboxViewReady);

  bool get _cacheOpenBlocked =>
      !_imapPaneActive ||
      _dialogOpen ||
      _mailCloseBlocked ||
      _navigationOwnerPending ||
      _needsRefresh ||
      _folderPreview != null ||
      _outboxFolder != null;

  bool get _canOpenCachedDuringRefresh =>
      _verifiedHeaderRefresh != null &&
      _mailboxCapture != null &&
      !_cacheOpenBlocked;

  @override
  void initState() {
    super.initState();
    recordStudioDiagnostic(StudioDiagnosticEvent.mailMounted);
    WidgetsBinding.instance.addObserver(this);
    _credentials = widget.credentialStore ?? StudioMailCredentialStore();
    _accountCatalogStore = switch (_credentials) {
      StudioMailAccountCatalogStore store => store,
      _ => null,
    };
    for (final controller in [
      _email,
      _password,
      _imapHost,
      _smtpHost,
      _primaryLogin,
    ]) {
      controller.addListener(_settingsEdited);
    }
    if (widget.credentialStore == null) {
      StudioCredentialStorage.instance.addListener(_credentialStorageChanged);
    }
    final initialAccount = widget.initialAccount;
    if (initialAccount != null) {
      _prefillNavigationTarget(initialAccount);
    }
    if (_sharedStorage != null) {
      studioProductivityAccountChanges.addListener(
        _reloadSharedExchangeAccounts,
      );
      _sharedStorage?.addListener(_reloadSharedExchangeAccounts);
      _sharedExchangeAccounts = StudioMailAccountNavigationTarget.savedExchange(
        _sharedStorage,
        allowKeychainPrompt: false,
      );
    }
    final layout = _inboxLayoutStore;
    final directory = _localAccounts;
    if (initialAccount == null && layout != null && directory != null) {
      _inboxLayoutLoading = true;
      unawaited(_restoreInboxLayout(layout, directory));
    } else {
      _loadInitialCredentials();
    }
  }

  @override
  void didUpdateWidget(covariant StudioMailDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_imapPaneActive) _offlineHistory.cancel();
    if (widget.workspaceKeychainRevision !=
            oldWidget.workspaceKeychainRevision &&
        _client == null &&
        !_connecting &&
        !_hasSavedCredentials) {
      unawaited(withoutStudioKeychainPrompt(_loadCredentials));
    }
  }

  void _loadInitialCredentials() {
    recordStudioDiagnostic(StudioDiagnosticEvent.mailCredentialLoadStarted);
    unawaited(
      withoutStudioKeychainPrompt(_loadCredentials).then((_) {
        if (mounted && _inboxTabs) setState(() {});
        recordStudioDiagnostic(
          StudioDiagnosticEvent.mailCredentialLoadFinished,
        );
      }),
    );
  }

  void _settingsEdited() {
    _settingsRevision++;
    _autoConnectTicket = null;
    // Keep the offline action in sync with the effective saved-account route.
    // Password edits retain the route; endpoint/sender/login edits may not.
    if (mounted && _selectedSavedAccountId != null) setState(() {});
  }

  Future<void> _loadCredentials() async {
    if (_accountCatalogStore != null) {
      await _loadAccounts();
      return;
    }
    final generation = _sessionGeneration;
    final settings = _settingsRevision;
    final credentialGeneration = _credentialGeneration;
    final StudioMailCredentials? saved;
    try {
      saved = await _credentials.load();
    } on Object {
      recordStudioDiagnostic(StudioDiagnosticEvent.mailCredentialLoadFailed);
      // Missing or locked keychains do not prevent explicit account setup.
      return;
    }
    if (!_currentAttempt(generation) ||
        credentialGeneration != _credentialGeneration) {
      return;
    }
    var adopted = false;
    setState(() {
      _hasSavedCredentials = saved != null;
      if (saved == null ||
          _connecting ||
          _accountNavigationPending ||
          _client != null ||
          settings != _settingsRevision) {
        return;
      }
      if (_navigationTarget case final target?) {
        if (!_credentialMatchesTarget(saved, target)) return;
      }
      if (widget.inboxPane && _navigationTarget == null) return;
      _applyCredentials(saved);
      adopted = true;
    });
    if (adopted) _scheduleAutoConnect();
  }

  bool get _autoConnectEnabled =>
      _imapPaneActive &&
      !_explicitInboxSignIn &&
      !_explicitAccountNavigation &&
      !_accountNavigationPending &&
      !_navigationReleaseRequired &&
      _navigationTarget == null &&
      (widget.autoConnectSavedAccount ??
          (widget.clientFactory == null &&
              widget.messageLoaderFactory == null));

  void _scheduleAutoConnect() {
    if (!_autoConnectEnabled ||
        _autoConnectTicket != null ||
        !_hasSavedCredentials ||
        _credentialPending ||
        _credentialSettingsOpen ||
        _credentialStoreChangePending ||
        _showSavedMessages ||
        _client != null ||
        _connecting ||
        _busy ||
        _dialogOpen ||
        _email.text.trim().isEmpty ||
        _password.text.isEmpty) {
      return;
    }
    final ticket = Object();
    _autoConnectTicket = ticket;
    final settings = _settingsRevision;
    final credentials = _credentialGeneration;
    final store = _credentialStoreRevision;
    final session = _sessionGeneration;
    final account = _selectedSavedAccountId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_autoConnectTicket, ticket)) return;
      _autoConnectTicket = null;
      if (!mounted ||
          !_autoConnectEnabled ||
          settings != _settingsRevision ||
          credentials != _credentialGeneration ||
          store != _credentialStoreRevision ||
          session != _sessionGeneration ||
          account != _selectedSavedAccountId ||
          !_hasSavedCredentials ||
          _credentialPending ||
          _credentialSettingsOpen ||
          _credentialStoreChangePending ||
          _showSavedMessages ||
          _client != null ||
          _connecting ||
          _busy ||
          _dialogOpen ||
          _email.text.trim().isEmpty ||
          _password.text.isEmpty) {
        return;
      }
      unawaited(_connect());
    });
  }

  void _applyCredentials(StudioMailCredentials saved) {
    _email.text = saved.email;
    _password.text = saved.password;
    _imapHost.text = saved.imapHost;
    _smtpHost.text = saved.smtpHost;
    _manual = saved.manual;
    _startTls = saved.startTls;
    _preset = saved.preset;
    _primaryLogin.text = saved.primaryLogin;
    _icloudFullAddressLogin = saved.icloudFullAddressLogin;
  }

  void _applySavedAccount(StudioMailSavedAccount saved) {
    _applyCredentials(saved.credentials);
    _selectedSavedAccountId = saved.id;
    _hasSavedCredentials = true;
    _remember = true;
  }

  void _clearAccountSettings() {
    _settingsEdited();
    _selectedSavedAccountId = null;
    _hasSavedCredentials = false;
    _email.clear();
    _password.clear();
    _imapHost.clear();
    _smtpHost.clear();
    _primaryLogin.clear();
    _preset = null;
    _manual = false;
    _startTls = false;
    _icloudFullAddressLogin = false;
    _remember = true;
    _error = null;
    _notice = null;
    _credentialError = null;
  }

  Future<void> _loadAccounts() async {
    final store = _accountCatalogStore!;
    final session = _sessionGeneration;
    final settings = _settingsRevision;
    final generation = ++_credentialGeneration;
    setState(() => _credentialPending = true);
    StudioMailAccountCatalogResult result;
    try {
      result = await store.loadAccounts();
    } on Object {
      result = const StudioMailAccountCatalogResult.failure(
        StudioMailAccountCatalogProblem.unavailable,
      );
    }
    if (!mounted || generation != _credentialGeneration) return;
    var adopted = false;
    var unlockVault = false;
    setState(() {
      _credentialPending = false;
      final current =
          session == _sessionGeneration &&
          settings == _settingsRevision &&
          !_connecting &&
          !_accountNavigationPending &&
          _client == null;
      if (!result.isSuccess) {
        recordStudioDiagnostic(StudioDiagnosticEvent.mailCredentialLoadFailed);
        if (current) {
          _credentialError =
              result.problem ==
                  StudioMailAccountCatalogProblem.keychainAccessRequired
              ? widget.strings.mailAccountKeychainAccessRequired
              : widget.strings.mailAccountsLoadFailed;
          // An encrypted vault is intentionally locked on process start.
          // Offer its master password instead of presenting a permanently
          // unavailable catalog; the user can still cancel and set up a new
          // account manually.
          unlockVault = true;
        }
        return;
      }
      _accountCatalog = result.catalog!;
      if (current) {
        _credentialError = null;
        final target = _navigationTarget;
        final matches = target == null
            ? const <StudioMailSavedAccount>[]
            : result.catalog!.accounts
                  .where(
                    (entry) =>
                        _credentialMatchesTarget(entry.credentials, target),
                  )
                  .toList();
        final saved = target == null
            ? (widget.inboxPane ? null : result.catalog!.selectedAccount)
            : matches.length == 1
            ? matches.single
            : null;
        if (saved != null) {
          _applySavedAccount(saved);
          adopted = true;
        } else if (target != null) {
          _notice = widget.strings.mailAccountNavigationRouteUnavailable;
        }
      }
    });
    if (unlockVault && !_inboxTabs && !widget.inboxPane) {
      _scheduleVaultUnlockPrompt();
    }
    if (adopted) _scheduleAutoConnect();
  }

  Future<void> _selectSavedAccount(String id) async {
    final store = _accountCatalogStore;
    if (store == null ||
        _credentialPending ||
        _connecting ||
        _busy ||
        _dialogOpen ||
        _client != null) {
      return;
    }
    final session = _sessionGeneration;
    final settings = _settingsRevision;
    final generation = ++_credentialGeneration;
    setState(() {
      _credentialPending = true;
      _credentialError = null;
    });
    StudioMailAccountCatalogResult result;
    try {
      result = await store.selectAccount(id);
    } on Object {
      result = const StudioMailAccountCatalogResult.failure(
        StudioMailAccountCatalogProblem.unavailable,
      );
    }
    if (!mounted || generation != _credentialGeneration) return;
    setState(() {
      _credentialPending = false;
      final current =
          session == _sessionGeneration &&
          settings == _settingsRevision &&
          !_connecting &&
          _client == null;
      if (result.isSuccess) _accountCatalog = result.catalog!;
      if (!current) {
        // A committed keychain selection may finish after the form was edited.
        // Keep the catalog, but never replace those newer account settings.
        _selectedSavedAccountId = null;
        _hasSavedCredentials = false;
        return;
      }
      final saved = result.catalog?.selectedAccount;
      if (!result.isSuccess || saved == null || saved.id != id) {
        _credentialError = widget.strings.mailAccountSelectFailed;
        return;
      }
      _applySavedAccount(saved);
      _error = null;
      _notice = null;
    });
  }

  void _newAccount() {
    if (_credentialPending ||
        _connecting ||
        _busy ||
        _dialogOpen ||
        _client != null) {
      return;
    }
    setState(() {
      _navigationTarget = null;
      _explicitAccountNavigation = true;
      _clearAccountSettings();
    });
  }

  Future<StudioMailAccountCatalogResult> _saveAccountChoice(
    StudioMailCredentials credentials,
    bool remember,
  ) async {
    final store = _accountCatalogStore!;
    if (remember) return store.saveAccount(credentials);
    // Opting out belongs to the account that actually connected. A new account
    // must not erase an unrelated profile that happened to be selected earlier.
    final revision = _credentialStoreRevision;
    final loaded = await store.loadAccounts();
    if (revision != _credentialStoreRevision) {
      return const StudioMailAccountCatalogResult.failure(
        StudioMailAccountCatalogProblem.unavailable,
      );
    }
    if (!loaded.isSuccess ||
        !loaded.catalog!.accounts.any(
          (entry) => entry.id == credentials.accountId,
        )) {
      return loaded;
    }
    return store.forgetAccount(credentials.accountId);
  }

  Future<void> _persistCredentials(
    mail.MailClient client,
    int sessionGeneration,
    StudioMailCredentials credentials,
    bool remember, {
    int? storeRevision,
  }) async {
    if (!_currentSession(client, sessionGeneration)) return;
    _lastCredentialSnapshot = remember
        ? StudioMailCredentials.fromJson(credentials.toJson())
        : null;
    if (storeRevision != null && storeRevision != _credentialStoreRevision) {
      setState(() {
        _credentialError = remember
            ? widget.strings.mailKeychainSaveFailed
            : widget.strings.mailKeychainClearFailed;
      });
      return;
    }
    final generation = ++_credentialGeneration;
    setState(() => _credentialPending = true);
    bool success;
    StudioMailAccountCatalogResult? catalogResult;
    try {
      if (_accountCatalogStore != null) {
        catalogResult = await _saveAccountChoice(credentials, remember);
        success = catalogResult.isSuccess;
      } else {
        success = remember
            ? await _credentials.save(credentials)
            : await _credentials.clear();
      }
    } on Object {
      success = false;
    }
    if (!mounted || generation != _credentialGeneration) return;
    setState(() {
      _credentialPending = false;
      if (success) {
        _hasSavedCredentials = remember;
        if (catalogResult != null) {
          _accountCatalog = catalogResult.catalog!;
          if (_currentSession(client, sessionGeneration)) {
            _selectedSavedAccountId = remember ? credentials.accountId : null;
          } else {
            // The catalog write still belongs to the retired connection. Its
            // completion must not make an older profile the form's Forget
            // target after disconnect or newer account edits.
            _selectedSavedAccountId = null;
            _hasSavedCredentials = false;
          }
        }
      }
      if (_currentSession(client, sessionGeneration)) {
        // Credential feedback must not replace a confirmed SMTP receipt or
        // another mailbox operation's status while the keychain is pending.
        _credentialError = success
            ? null
            : catalogResult?.problem ==
                  StudioMailAccountCatalogProblem.limitReached
            ? widget.strings.mailAccountLimitReached
            : remember
            ? widget.strings.mailKeychainSaveFailed
            : widget.strings.mailKeychainClearFailed;
      }
    });
  }

  Future<void> _forgetCredentials() async {
    if (_connecting || _busy || _dialogOpen) return;
    if (_accountCatalogStore != null) {
      await _forgetSavedAccount();
      return;
    }
    final generation = ++_credentialGeneration;
    final session = _sessionGeneration;
    final settings = _settingsRevision;
    setState(() => _credentialPending = true);
    bool success;
    try {
      success = await _credentials.clear();
    } on Object {
      success = false;
    }
    if (!mounted || generation != _credentialGeneration) return;
    setState(() {
      _credentialPending = false;
      if (success) {
        _hasSavedCredentials = false;
        _credentialError = null;
        if (session == _sessionGeneration && settings == _settingsRevision) {
          _password.clear();
        }
      } else if (session == _sessionGeneration &&
          settings == _settingsRevision) {
        _credentialError = widget.strings.mailKeychainClearFailed;
      }
    });
  }

  Future<void> _forgetSavedAccount() async {
    final id = _selectedSavedAccountId;
    if (id == null ||
        _credentialPending ||
        _connecting ||
        _busy ||
        _dialogOpen ||
        _client != null) {
      return;
    }
    final session = _sessionGeneration;
    final settings = _settingsRevision;
    final generation = ++_credentialGeneration;
    setState(() => _credentialPending = true);
    StudioMailAccountCatalogResult result;
    try {
      result = await _accountCatalogStore!.forgetAccount(id);
    } on Object {
      result = const StudioMailAccountCatalogResult.failure(
        StudioMailAccountCatalogProblem.unavailable,
      );
    }
    if (!mounted || generation != _credentialGeneration) return;
    setState(() {
      _credentialPending = false;
      final current =
          session == _sessionGeneration && settings == _settingsRevision;
      if (!result.isSuccess) {
        if (current) _credentialError = widget.strings.mailKeychainClearFailed;
        return;
      }
      _accountCatalog = result.catalog!;
      _selectedSavedAccountId = null;
      _hasSavedCredentials = false;
      if (current) {
        _clearAccountSettings();
        final saved = result.catalog!.selectedAccount;
        if (saved != null) _applySavedAccount(saved);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Keep the current mailbox and open message intact when the app returns
    // from another desktop. An eager refresh cleared the reader before its
    // network round-trip completed, which looked like a disconnect.
  }

  @override
  void dispose() {
    _unregisterImapBackgroundSync();
    if (_unifiedInboxOpened) {
      unawaited(_offlineUnifiedCache.release().catchError((Object _) {}));
    }
    _offlineDownloads.dispose();
    _offlineHistory.dispose();
    _folderActivity.dispose();
    final exchange = _embeddedExchangeResult;
    if (exchange != null && !exchange.isCompleted) exchange.complete();
    _embeddedExchangeResult = null;
    _cancelMailPolling();
    _fetchActivity.dispose();
    _mailPollActivity.dispose();
    _inboxChecks.dispose();
    studioProductivityAccountChanges.removeListener(
      _reloadSharedExchangeAccounts,
    );
    _sharedStorage?.removeListener(_reloadSharedExchangeAccounts);
    WidgetsBinding.instance.removeObserver(this);
    if (widget.credentialStore == null) {
      StudioCredentialStorage.instance.removeListener(
        _credentialStorageChanged,
      );
    }
    _bulkCancellation?.cancel(MailCancellationReason.disposed);
    _remoteImageLoader?.cancel();
    _sessionGeneration++;
    final admissionPending = _draftRestoreInFlight != null;
    if (admissionPending) {
      _retireAdmissionView();
    } else {
      unawaited(_stopCachedView().catchError((Object _, StackTrace _) {}));
    }
    _mailboxCapture?.dispose();
    _credentialGeneration++;
    _email.dispose();
    _password.dispose();
    _imapHost.dispose();
    _smtpHost.dispose();
    _primaryLogin.dispose();
    _reader?.dispose();
    _messageLoader?.dispose();
    _pendingLoader?.dispose();
    if (!admissionPending) {
      unawaited(_closeDraftStore(_draftStore));
      unawaited(
        _releaseRetiredNavigationAccount().catchError(
          (Object _, StackTrace _) {},
        ),
      );
    }
    _draftStore = null;
    _transportClosing = Future.wait<void>([
      _transportClosing,
      _disconnectQuietly(_client),
      _disconnectQuietly(_pendingClient),
    ]).then<void>((_) {});
    unawaited(_transportClosing);
    super.dispose();
  }

  bool _currentAttempt(int generation) =>
      mounted && generation == _sessionGeneration;

  bool _currentSession(mail.MailClient client, int generation) =>
      _currentAttempt(generation) && identical(client, _client);

  _NativeSubmissionStorage _beginSubmissionStorage(StudioMailDraftStore owner) {
    final pending = _NativeSubmissionStorage(owner);
    _submissionStorage.add(pending);
    return pending;
  }

  void _completeSubmissionStorage(_NativeSubmissionStorage pending) {
    _submissionStorage.remove(pending);
    pending.completed.complete();
  }

  Future<MailOutboxEntry> _runOutboxSubmission(
    StudioMailDraftStore owner,
    bool Function() current,
    Future<MailOutboxEntry> Function() action,
  ) async {
    if (!current() || !identical(owner, _draftStore)) {
      throw const StudioMailDraftStoreException(MailProblemCode.unavailable);
    }
    final pending = _beginSubmissionStorage(owner);
    try {
      return await action();
    } finally {
      _completeSubmissionStorage(pending);
    }
  }

  Future<void> _drainSubmissionStorage(StudioMailDraftStore? owner) async {
    await Future.wait<void>([
      for (final pending in _submissionStorage)
        if (identical(pending.owner, owner)) pending.completed.future,
    ]);
  }

  Future<void> _closeDraftStore(StudioMailDraftStore? store) async {
    // Keep the owner alive until an in-flight server reply has a durable receipt.
    // Cancelling the connection still prevents every subsequent dispatch.
    final mailboxStore = switch (store) {
      StudioMailMailboxStoreOwner owner => owner.mailboxStore,
      _ => null,
    };
    try {
      if (mailboxStore != null &&
          identical(_mailboxViewSession?.store, mailboxStore)) {
        await _stopCachedView();
      }
      await _mailboxViewClosing;
      if (_mailboxViewReleaseFailed ||
          mailboxStore != null &&
              identical(_retiredNavigationView?.store, mailboxStore)) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.storageFailure,
        );
      }
      await _pendingFlagWrite;
      await _drainSubmissionStorage(store);
      if (mailboxStore != null &&
          identical(_mailboxCapture?.store, mailboxStore)) {
        _mailboxCapture?.dispose();
        _mailboxCapture = null;
      }
      await store?.close();
      _unreleasedDraftStores.removeWhere((owner) => identical(owner, store));
    } on Object {
      // A failed close does not prove that the exclusive owner was released.
      // Retain it for the next explicit transition; opening another account
      // must never silently overlap that failed release.
      if (store != null &&
          !_unreleasedDraftStores.any((owner) => identical(owner, store))) {
        _unreleasedDraftStores.add(store);
      }
    }
  }

  Future<void> _requireReleasedDraftStores() async {
    await _draftStoreClosing;
    if (_navigationReleaseRequired) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
  }

  Future<void> _queueDraftStoreClose(StudioMailDraftStore? store) {
    _pendingDraftStoreCloses++;
    return _draftStoreClosing = _draftStoreClosing
        .then((_) => _closeDraftStore(store))
        .whenComplete(() {
          _pendingDraftStoreCloses--;
          if (mounted) setState(() {});
        });
  }

  void _retireAdmissionView() {
    if (_admissionViewClosing != null) return;
    final view = _mailboxViewSession;
    if (view == null) return;
    // Closing immediately completes a pending first-snapshot waiter. Preserve
    // this exact drain attempt so admission cleanup cannot retry a failure
    // before the user has seen it and explicitly requested release again.
    final closing = view.close();
    _admissionViewClosing = closing;
    unawaited(closing.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }

  Future<bool> _restoreDraftStore(
    mail.MailClient client,
    mail.MailAccount account,
    int generation, {
    StudioMailAccountNavigationTarget? expectedTarget,
    Future<void> Function()? validateNavigation,
    Future<void> Function(StudioMailDraftAccount identity)? rememberNavigation,
  }) async {
    if (!_currentSession(client, generation)) return false;
    while (_draftRestoreInFlight != null) {
      await _draftRestoreInFlight;
      if (!_currentSession(client, generation)) return false;
    }
    if (_draftStore != null) return true;
    final restoration = Completer<void>();
    final restorationFinished = restoration.future;
    _draftRestoreInFlight = restorationFinished;
    setState(() {
      _busy = true;
      _navigationOwnerPending = expectedTarget != null;
      _localAccountWarning = null;
    });
    StudioMailDraftStore? candidate;
    var adopted = false;
    var targetRejected = false;
    Future<void> verifyTarget() async {
      try {
        if (validateNavigation != null) {
          await validateNavigation();
        } else if (expectedTarget != null) {
          final directory = _localAccounts;
          if (directory == null) throw const _StudioMailNavigationExpired();
          await expectedTarget.validateCurrent(directory);
        }
      } on Object {
        targetRejected = true;
        throw const _StudioMailNavigationExpired();
      }
    }

    try {
      await _requireReleasedDraftStores();
      if (!_currentSession(client, generation)) return false;
      await verifyTarget();
      if (!_currentSession(client, generation)) return false;
      final identity = _imapLocalIdentity(account);
      candidate = await (widget.draftStoreFactory ?? openStudioMailDraftStore)(
        identity,
      );
      await verifyTarget();
      if (!_currentSession(client, generation)) {
        return false;
      }
      if (candidate case StudioMailOutboxStore(
        :final account,
      ) when account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      if (candidate case StudioMailArchiveSettingsStore(
        :final account,
      ) when account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      if (candidate case StudioMailComposeToolsStore(
        :final account,
      ) when account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      if (candidate case StudioMailDraftCatalog(
        :final account,
      ) when account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      if (candidate case StudioMailMailboxStoreOwner(
        :final mailboxStore,
      ) when mailboxStore.account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      if (candidate case StudioMailFlagJournalOwner(
        :final flagJournal,
      ) when flagJournal.account != identity.account) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.permissionDenied,
        );
      }
      await verifyTarget();
      if (!_currentSession(client, generation)) {
        return false;
      }
      final restored = await candidate.load();
      await verifyTarget();
      if (!_currentSession(client, generation)) {
        return false;
      }
      final loader = _messageLoader;
      final mailboxOwner = switch (candidate) {
        StudioMailMailboxStoreOwner owner => owner,
        _ => null,
      };
      final records = switch (loader) {
        StudioMailMailboxRecords value => value,
        _ => null,
      };
      if (mailboxOwner != null && records != null) {
        final owner = candidate;
        await _stopCachedView();
        if (!_currentSession(client, generation)) return false;
        await verifyTarget();
        if (!_currentSession(client, generation)) {
          return false;
        }
        _mailboxCapture?.dispose();
        _mailboxCapture = StudioMailMailboxCapture(
          store: mailboxOwner.mailboxStore,
          sourceAccount: records.account,
          provider: MailProviderKind.imap,
          isCurrent: () =>
              _currentSession(client, generation) &&
              (adopted
                  ? identical(owner, _draftStore)
                  : identical(_draftRestoreInFlight, restorationFinished)) &&
              identical(loader, _messageLoader),
        );
        await _saveCachedView(client, generation);
      }
      await verifyTarget();
      if (!_currentSession(client, generation)) return false;
      final directory = _localAccounts;
      if (directory != null && candidate is StudioMailDraftCatalog) {
        try {
          if (rememberNavigation == null) {
            await directory.remember(identity);
          } else {
            await rememberNavigation(identity);
          }
        } on Object {
          if (rememberNavigation != null) {
            targetRejected = true;
            throw const _StudioMailNavigationExpired();
          }
          if (_currentSession(client, generation)) {
            setState(
              () => _localAccountWarning =
                  widget.strings.mailLocalAccountsSaveFailed,
            );
          }
        }
      }
      if (!_currentSession(client, generation)) return false;
      // Cache persistence/observation belongs to this admission until the exact
      // selected record has been refreshed. A rejected completion must never
      // publish its restored draft or transfer its owner to the live session.
      adopted = true;
      setState(() {
        _draftStore = candidate;
        _draft = restored?.draft;
        _submissionUncertain = restored?.submissionUncertain ?? false;
        _error = _submissionUncertain
            ? widget.strings.mailSubmissionUncertain
            : null;
        if (restored != null) {
          // A staged mailbox observer publishes the draft only once its first
          // snapshot is ready; a non-emitting store must not claim a restore.
          if (mailboxOwner != null && records != null && !_mailboxViewReady) {
            _draftRestoreNoticePending = true;
          } else {
            _notice = widget.strings.mailDraftRestored;
          }
        }
      });
      return true;
    } on Object catch (error) {
      targetRejected = targetRejected || error is _StudioMailNavigationExpired;
      if (_currentSession(client, generation)) {
        if (targetRejected || _navigationReleaseRequired) {
          _disconnect();
          setState(() {
            _navigationTarget = expectedTarget;
            _error = _navigationReleaseRequired
                ? widget.strings.mailDraftStorageFailed
                : widget.strings.mailAccountNavigationChanged;
          });
        } else {
          setState(() => _error = widget.strings.mailDraftStorageFailed);
        }
      }
      return false;
    } finally {
      final owner = candidate;
      if (owner != null && !adopted) {
        // Disconnect/dispose defer this candidate's release to its admission.
        // Keep observer handles even when the transport was already retired,
        // and never queue a second best-effort close for the same owner.
        _retiredNavigationStore = owner;
        _retiredNavigationView ??= _mailboxViewSession;
        _retiredNavigationSubscription ??= _mailboxViewSubscription;
        _mailboxViewSession = null;
        _mailboxViewSubscription = null;
        _mailboxCapture?.dispose();
        _mailboxCapture = null;
        try {
          await _releaseRetiredNavigationAccount();
        } on Object {
          if (mounted) {
            if (_currentSession(client, generation)) _disconnect();
            setState(() => _error = widget.strings.mailDraftStorageFailed);
          }
        }
      }
      if (identical(_draftRestoreInFlight, restorationFinished)) {
        _draftRestoreInFlight = null;
      }
      restoration.complete();
      if (mounted) {
        setState(() {
          _navigationOwnerPending = false;
          if (_currentSession(client, generation)) _busy = _refreshingHeaders;
        });
      }
    }
  }

  Future<bool> _clearAcceptedDraft(StudioMailDraftStore store) async {
    try {
      await store.clear();
      return true;
    } on Object {
      // The pre-submission marker remains uncertain if cleanup cannot commit.
      return false;
    }
  }

  Future<void> _saveCachedView(
    mail.MailClient client,
    int generation, {
    bool discoverHistory = false,
  }) async {
    final capture = _mailboxCapture;
    final loader = switch (_messageLoader) {
      StudioMailMailboxRecords value => value,
      _ => null,
    };
    final mailbox = _messageMailbox;
    if (capture == null ||
        loader == null ||
        mailbox == null ||
        !_currentSession(client, generation)) {
      return;
    }
    final mailboxGeneration = _mailboxGeneration;
    bool current() =>
        _currentSession(client, generation) &&
        mailboxGeneration == _mailboxGeneration &&
        identical(capture, _mailboxCapture) &&
        identical(mailbox, _messageMailbox) &&
        identical(loader, _messageLoader);
    try {
      final records = [
        for (final message in _messages)
          _capturedHeader(loader.observedHeader(mailbox, message), message),
      ];
      final messages = <MailMessageId, mail.MimeMessage>{
        for (var i = 0; i < records.length; i++) records[i].id: _messages[i],
      };
      await _stopCachedView(retainMetadata: true);
      if (!current()) return;
      final capturedMailbox = MailMailbox(
        id: MailMailboxId(mailbox.path, account: loader.account),
        displayName: mailbox.name,
        isInbox: mailbox.isInbox,
      );
      final saved = await capture.saveView(
        capturedMailbox,
        records,
        hasMore: _nextHeaders != null,
      );
      if (!current()) return;
      final session = StudioMailMailboxSession(
        store: capture.store,
        provider: capture.provider,
      );
      _mailboxViewSession = session;
      _mailboxViewReady = false;
      final viewGeneration = _mailboxViewGeneration;
      void accept(StudioMailMailboxSnapshot snapshot) {
        if (!current() ||
            viewGeneration != _mailboxViewGeneration ||
            !identical(session, _mailboxViewSession)) {
          return;
        }
        if (snapshot.phase == StudioMailMailboxPhase.loading) return;
        try {
          final view = snapshot.view;
          if (snapshot.phase != StudioMailMailboxPhase.ready || view == null) {
            throw const StudioMailMailboxStoreException(
              MailProblemCode.storageFailure,
            );
          }
          final projected = capture.projectView(view);
          final ordered = <mail.MimeMessage>[];
          final flags = Map<mail.MimeMessage, MailMessageFlags?>.identity();
          for (final header in projected) {
            final message = messages[header.id];
            if (message == null ||
                loader.observedHeader(mailbox, message).remote !=
                    header.remote) {
              throw const StudioMailMailboxStoreException(
                MailProblemCode.conflict,
              );
            }
            ordered.add(message);
            flags[message] = header.flags;
          }
          setState(() {
            _messages = ordered;
            for (final entry in flags.entries) {
              final observed = entry.value;
              final previous = _repositoryFlags[entry.key];
              final hadPrevious = _repositoryFlags.containsKey(entry.key);
              final confirmed = _confirmedFlags[entry.key];
              if (observed != null && confirmed != null) {
                final read =
                    confirmed.read == observed.isRead ||
                        hadPrevious && previous?.isRead != observed.isRead
                    ? null
                    : confirmed.read;
                final flagged =
                    confirmed.flagged == observed.isFlagged ||
                        hadPrevious && previous?.isFlagged != observed.isFlagged
                    ? null
                    : confirmed.flagged;
                if (read == null && flagged == null) {
                  _confirmedFlags.remove(entry.key);
                } else {
                  _confirmedFlags[entry.key] = (read: read, flagged: flagged);
                }
              }
            }
            _repositoryFlags
              ..clear()
              ..addAll(flags);
            _cacheViewWarning = null;
            _mailboxViewReady = true;
            if (_draftRestoreNoticePending) {
              _draftRestoreNoticePending = false;
              _notice = widget.strings.mailDraftRestored;
            }
          });
        } on Object {
          setState(
            () => _cacheViewWarning = widget.strings.mailCacheSaveFailed,
          );
        }
      }

      _mailboxViewSubscription = session.changes.listen(accept);
      await session.select(saved.mailbox.id);
      if (current() && loader is NativeStudioMailMessageLoader) {
        unawaited(
          _advanceOfflineBodies(
            capture,
            loader,
            capturedMailbox,
            headers: records,
            discoverHistory: discoverHistory,
          ),
        );
      }
    } on Object {
      if (current()) {
        setState(() {
          if (_mailboxViewReleaseFailed) {
            // The view owner is quarantined; the release banner is the
            // actionable message, not a generic cache warning.
            _error = widget.strings.mailDraftStorageFailed;
          } else {
            _cacheViewWarning = widget.strings.mailCacheSaveFailed;
          }
        });
      }
    }
  }

  Future<List<MailRecentCorrespondent>> _readCorrespondents(
    NativeStudioMailMessageLoader loader,
  ) async {
    MailMailboxId? folder(mail.Mailbox? box) =>
        box == null ? null : MailMailboxId(box.path, account: loader.account);
    final session = MailAccountSession(loader.account);
    var people = const <MailRecentCorrespondent>[];
    try {
      return people = await loadStudioMailCorrespondents(
        provider: loader.openOfflineProvider(),
        session: session,
        sent: folder(studioMailSentMailbox(_mailboxes)),
        inbox: folder(_mailboxes.where((box) => box.isInbox).firstOrNull),
      );
    } on Object {
      return people;
    } finally {
      session.dispose();
      // Try again at the next check if nothing could be read.
      if (people.isEmpty && _correspondents?.$1 == loader.account) {
        _correspondents = null;
      }
    }
  }

  Future<void> _advanceOfflineBodies(
    StudioMailMailboxCapture capture,
    NativeStudioMailMessageLoader loader,
    MailMailbox mailbox, {
    List<MailHeaderRecord>? headers,
    bool discoverHistory = true,
  }) async {
    final generation = _mailboxViewGeneration;
    bool current() =>
        mounted &&
        _imapPaneActive &&
        !_offlineDownloads.running &&
        !_dialogOpen &&
        !_accountNavigationPending &&
        !_navigationReleaseRequired &&
        generation == _mailboxViewGeneration &&
        identical(capture, _mailboxCapture) &&
        identical(loader, _messageLoader) &&
        _messageMailbox?.path == mailbox.id.value &&
        _mailbox?.path == mailbox.id.value;
    if (!current()) return;
    if (loader.opensNativeConnections &&
        _correspondents?.$1 != loader.account) {
      _correspondents = (loader.account, _readCorrespondents(loader));
    }
    final pending = _offlineBodiesPass;
    // Refresh and folder changes revoke the previous pass. Let it release its
    // connection before starting the new one. An overlapping poll can wait
    // for the next scheduled check.
    if (pending != null) {
      if (headers == null) return;
      await pending;
      if (!current()) return;
    }
    late final Future<void> pass;
    pass =
        () async {
          if (headers != null) {
            await _offlineHistory.prefetchRecent(
              mailbox.id,
              (onProgress) => capture.prefetchBodies(
                headers,
                loader.fetchForBodyCache,
                mailbox: mailbox,
                onProgress: onProgress,
              ),
            );
          }
          if (!discoverHistory || !current()) return;
          final session = MailAccountSession(loader.account);
          try {
            await _offlineHistory.advanceAfterRefresh(
              mailbox: mailbox,
              availableFolders: [
                for (final folder in _mailboxes)
                  if (!folder.isNotSelectable)
                    MailMailbox(
                      id: MailMailboxId(folder.path, account: loader.account),
                      displayName: folder.name,
                      isInbox: folder.isInbox,
                    ),
              ],
              session: session,
              store: capture.store,
              openProvider: loader.openOfflineProvider,
              isCurrent: current,
            );
          } finally {
            session.dispose();
          }
        }().whenComplete(() {
          if (identical(_offlineBodiesPass, pass)) _offlineBodiesPass = null;
        });
    _offlineBodiesPass = pass;
    await pass;
  }

  MailHeaderRecord _capturedHeader(
    MailHeaderRecord observed,
    mail.MimeMessage message,
  ) {
    final snapshot = _repositoryFlags.containsKey(message)
        ? _repositoryFlags[message]
        : observed.flags;
    final confirmed = _confirmedFlags[message];
    return MailHeaderRecord(
      id: observed.id,
      remote: observed.remote,
      envelope: observed.envelope,
      conversationId: observed.conversationId,
      tags: observed.tags,
      // A per-flag confirmation must never invent the remaining unknown bits.
      flags: snapshot == null
          ? null
          : MailMessageFlags(
              isRead: confirmed?.read ?? snapshot.isRead,
              isFlagged: confirmed?.flagged ?? snapshot.isFlagged,
              isAnswered: snapshot.isAnswered,
              isDraft: snapshot.isDraft,
              isDeleted: snapshot.isDeleted,
            ),
    );
  }

  Future<void> _stopCachedView({bool retainMetadata = false}) {
    _offlineHistory.cancel();
    _mailboxViewGeneration++;
    final session = _mailboxViewSession;
    final subscription = _mailboxViewSubscription;
    if (session == null && subscription == null) return _mailboxViewClosing;
    _mailboxCapture?.invalidateView();
    final previous = _mailboxViewClosing;
    final closing = () async {
      await previous;
      if (_mailboxViewReleaseFailed) {
        throw const StudioMailMailboxStoreException(
          MailProblemCode.storageFailure,
        );
      }
      try {
        await Future.wait<void>([
          if (session != null) session.close(),
          if (subscription != null) subscription.cancel(),
        ]);
      } on Object {
        _mailboxViewReleaseFailed = true;
        if (mounted) {
          if (session != null && identical(_mailboxViewSession, session) ||
              subscription != null &&
                  identical(_mailboxViewSubscription, subscription)) {
            // Refresh and folder replacement retire the same repository
            // observers as account navigation. A failed cancellation must keep
            // their owner quarantined until the user explicitly retries.
            _holdNavigationAccount();
          }
          // A concurrent refresh may already have staged its next view; the
          // failed cancellation still needs the visible release affordance.
          setState(() => _error = widget.strings.mailDraftStorageFailed);
        }
        throw const StudioMailMailboxStoreException(
          MailProblemCode.storageFailure,
        );
      }
      if (identical(_mailboxViewSession, session)) _mailboxViewSession = null;
      if (identical(_mailboxViewSubscription, subscription)) {
        _mailboxViewSubscription = null;
      }
      if (!retainMetadata) _repositoryFlags.clear();
    }();
    // Serializers await settlement; callers receive the real failure. Retained
    // handles and the failure latch prevent a later caller from assuming success.
    _mailboxViewClosing = closing.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return closing;
  }

  Future<void> _disconnectQuietly(
    mail.MailClient? client,
  ) => runStudioMailOperation(() async {
    if (client == null) return;
    Future<void> settle(Future<void> Function() close) async {
      try {
        await close();
      } on Object {
        // Each owned transport must still close if another shutdown fails.
        // Cleanup must not replace the operation's fixed, localized feedback.
      }
    }

    await Future.wait<void>(<Future<void>>[
      // Disconnect can queue behind an in-flight command. Abort both owned
      // transports independently, including while initial connection is pending.
      settle(() => client.lowLevelIncomingMailClient.abort()),
      settle(() => client.lowLevelOutgoingMailClient.abort()),
      settle(client.disconnect),
    ]);
  });

  void _retireReader(MailReaderController? reader) {
    if (reader == null) return;
    if (identical(_remoteImageOwner, reader)) {
      _remoteImageLoader?.cancel();
      _remoteImageLoader = null;
      _remoteImageOwner = null;
      _remoteImagesLoading = false;
      _loadingRemoteImage = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => reader.dispose());
  }

  Future<void> _connect() => runStudioMailOperation(() async {
    if (_connecting ||
        _busy ||
        _dialogOpen ||
        _accountNavigationPending ||
        _navigationReleaseRequired ||
        _client != null ||
        _accountCatalogStore != null && _credentialPending) {
      return;
    }
    final generation = ++_sessionGeneration;
    final storeRevision = _credentialStoreRevision;
    setState(() {
      _connecting = true;
      _error = null;
      _notice = null;
      _credentialError = null;
    });
    final email = _email.text.trim();
    final domain = email.contains('@') ? email.split('@').last : '';
    final password = _password.text;
    final manual = _manual;
    final startTls = _startTls;
    final remember = _remember;
    final preset = _preset;
    final primaryLogin = _primaryLogin.text.trim();
    final icloudFullAddressLogin = _icloudFullAddressLogin;
    final imapHost = _imapHost.text.trim();
    final smtpHost = _smtpHost.text.trim();
    final target = _navigationTarget;
    var validationTarget = target;
    final initialTarget = widget.initialAccount;
    final directory = _localAccounts;
    final draftStoreFactory = widget.draftStoreFactory;
    bool sameDestination() =>
        _currentAttempt(generation) &&
        identical(target, _navigationTarget) &&
        identical(initialTarget, widget.initialAccount) &&
        identical(directory, _localAccounts) &&
        identical(draftStoreFactory, widget.draftStoreFactory);
    Future<void> validateNavigation() async {
      if (!sameDestination()) throw const _StudioMailNavigationExpired();
      final check = validationTarget;
      if (check != null) {
        if (directory == null) throw const _StudioMailNavigationExpired();
        try {
          await check.validateCurrent(directory);
        } on Object {
          throw const _StudioMailNavigationExpired();
        }
        if (!sameDestination()) throw const _StudioMailNavigationExpired();
      }
    }

    mail.MailClient? candidate;
    StudioMailMessageLoader? candidateLoader;
    bool adopted = false;
    try {
      await _draftRestoreInFlight;
      await _transportClosing;
      await _requireReleasedDraftStores();
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      mail.MailAccount account;
      if (target != null && manual && smtpHost.isEmpty) {
        throw const StudioMailDraftStoreException(MailProblemCode.unavailable);
      }
      if (preset != null) {
        account = createStudioMailPresetAccount(
          preset: preset,
          email: email,
          password: password,
          primaryLogin: primaryLogin,
          icloudFullAddressLogin: icloudFullAddressLogin,
        );
      } else if (manual) {
        account = mail.MailAccount.fromManualSettings(
          name: email,
          email: email,
          incomingHost: imapHost,
          outgoingHost: smtpHost,
          password: password,
          incomingPort: startTls ? 143 : 993,
          outgoingPort: startTls ? 587 : 465,
          incomingSocketType: startTls
              ? mail.SocketType.starttls
              : mail.SocketType.ssl,
          outgoingSocketType: startTls
              ? mail.SocketType.starttls
              : mail.SocketType.ssl,
        );
      } else if (domain.toLowerCase() == 'mailbox.org') {
        account = mail.MailAccount.fromManualSettings(
          name: email,
          email: email,
          incomingHost: 'imap.mailbox.org',
          outgoingHost: 'smtp.mailbox.org',
          password: password,
          incomingPort: 143,
          outgoingPort: 587,
          incomingSocketType: mail.SocketType.starttls,
          outgoingSocketType: mail.SocketType.starttls,
        );
      } else {
        final config =
            await (widget.accountDiscovery?.call(email) ??
                mail.Discover.discover(email, isLogEnabled: false));
        if (!_currentAttempt(generation)) return;
        await validateNavigation();
        if (!_currentAttempt(generation)) return;
        if (config == null ||
            config.isNotValid ||
            config.isFromInsecureSource ||
            config.preferredIncomingImapServer?.type != mail.ServerType.imap ||
            config.preferredOutgoingServer?.type != mail.ServerType.smtp) {
          throw const FormatException(
            'Authenticated IMAP and SMTP discovery is required.',
          );
        }
        config.enforceSecureSockets();
        account = mail.MailAccount.fromDiscoveredSettings(
          name: email,
          email: email,
          password: password,
          config: config,
          userName: email,
        );
      }
      final identity = _imapLocalIdentity(account);
      target?.requireMatches(identity);
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      final claim = widget.claimWorkspaceAccount;
      if ((claim != null && !claim(identity)) ||
          (_inboxTabs && !_claimInbox(_primaryInbox, identity))) {
        setState(() {
          _connecting = false;
          _error = widget.strings.mailAccountAlreadyOpen;
        });
        return;
      }
      final client =
          widget.clientFactory?.call(account) ??
          mail.MailClient(account, isLogEnabled: false);
      candidate = client;
      _pendingClient = client;
      final loader =
          widget.messageLoaderFactory?.call(account) ??
          NativeStudioMailMessageLoader(
            account,
            persistentAccount: _imapLocalIdentity(account).account,
          );
      candidateLoader = loader;
      _pendingLoader = loader;
      await client.connect();
      if (!_currentAttempt(generation)) return;
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      final boxes = await client.listMailboxes();
      if (!_currentAttempt(generation)) return;
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      final inbox =
          boxes.where((b) => b.isInbox && !b.isNotSelectable).firstOrNull ??
          boxes.where((b) => !b.isNotSelectable).firstOrNull;
      if (inbox == null) {
        throw const FormatException('The account has no selectable mailbox.');
      }
      final previous = _reader;
      setState(() {
        _client = client;
        _pendingClient = null;
        _messageLoader = loader;
        _membershipCapabilities = const MailCapabilities.none();
        _pendingLoader = null;
        _messageMailbox = null;
        _account = account;
        _mailboxes = boxes;
        _expandedFolders.clear();
        _unreadOnly = false;
        _mailbox = inbox;
        _messages = const [];
        _recentFolderPreviews.clear();
        _folderPreview = null;
        _cachedTailBoundary = null;
        _nextHeaders = null;
        _usedHeaderCursors.clear();
        _confirmedFlags.clear();
        _needsRefresh = false;
        _bulkReport = null;
        _bulkSubjects = const {};
        _selected = null;
        _reader = null;
        _connecting = false;
        _busy = true;
        _refreshingHeaders = true;
        _notice = null;
      });
      _registerImapBackgroundSync(client, account, generation);
      adopted = true;
      _retireReader(previous);
      unawaited(_inboxChecks.attach(identity.account.value));
      final result = await _fetchActivity.run(
        MailMessageFetchStage.openingFolder,
        () async {
          if (loader is StudioMailMailboxBrowser) {
            final selected = await client.selectMailbox(inbox);
            if (!_currentAttempt(generation)) return null;
            await validateNavigation();
            if (!_currentAttempt(generation)) return null;
            final observed = (client.selectedMailbox ?? selected).copyWith();
            return (
              mailbox: observed,
              page: await (loader as StudioMailMailboxBrowser).fetchHeaders(
                observed,
                limit: _pageSize,
              ),
            );
          }
          // Reader-only host adapters retain their bounded first page.
          final messages = await client.fetchMessages(
            mailbox: inbox,
            count: _pageSize,
            fetchPreference: mail.FetchPreference.envelope,
          );
          return (
            mailbox: (client.selectedMailbox ?? inbox).copyWith(),
            page: StudioMailHeaderPage(messages: messages),
          );
        },
      );
      if (result == null) return;
      final (mailbox: observedMailbox, :page) = result;
      if (!_currentAttempt(generation)) return;
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      _validateHeaderPage(page, observedMailbox, limit: _pageSize);
      final membershipCapabilities = await _readMembershipCapabilities(loader);
      if (!_currentAttempt(generation)) return;
      await validateNavigation();
      if (!_currentAttempt(generation)) return;
      if (inbox.isInbox) unawaited(_inboxChecks.succeeded());
      setState(() {
        _membershipCapabilities = membershipCapabilities;
        _messageMailbox = observedMailbox;
        _messages = page.messages;
        _nextHeaders = page.next;
      });
      await _restoreDraftStore(
        client,
        account,
        generation,
        expectedTarget: target,
        validateNavigation: validateNavigation,
        rememberNavigation: target == null || directory == null
            ? null
            : (identity) async {
                await target.rememberConnection(
                  directory,
                  identity,
                  isCurrent: sameDestination,
                );
                // The successful remember advanced the stored revision; keep
                // later destination checks bound to the admitted record.
                validationTarget = await target.refreshed(directory);
              },
      );
      if (!_currentSession(client, generation)) return;
      final mailboxStore = _mailboxCapture?.store;
      final owner = _draftStore;
      if (loader is NativeStudioMailMessageLoader &&
          mailboxStore is StudioMailOfflineDownloadStore) {
        _offlineDownloads.attach(
          mailboxStore,
          openProvider: loader.openOfflineProvider,
          closeProvider: (_) {},
          isCurrent: () =>
              _currentSession(client, generation) &&
              identical(owner, _draftStore) &&
              identical(loader, _messageLoader),
        );
      }
      if (loader is NativeStudioMailMessageLoader && inbox.isInbox) {
        if (_unifiedSource case final source?) {
          final id = MailMailboxId(
            observedMailbox.path,
            account: loader.account,
          );
          final headers = [
            for (final message in page.messages)
              loader.observedHeader(observedMailbox, message),
          ];
          source.attach(
            id,
            label: account.email,
            refresh: () => _pollInbox(manual: true, fromUnified: true),
            scheduledRefresh: () async {
              if (_pollMinutes != 0) await _pollInbox(fromUnified: true);
            },
            openAccountMessage: _openUnifiedMessage,
            flagCommand: _applyUnifiedFlag,
            store: mailboxStore,
          );
          source.update(id, headers, hasOlder: page.next != null);
        }
        unawaited(
          _startMailPolling(client, account, observedMailbox, generation),
        );
      }
      if (!_currentSession(client, generation)) return;
      setState(() {
        _busy = false;
        _refreshingHeaders = false;
      });
      if (!_currentSession(client, generation)) return;
      if (_pollAccount != null) {
        unawaited(_expireMailSnapshots(client, account, generation));
      }
      await validateNavigation();
      if (!sameDestination()) throw const _StudioMailNavigationExpired();
      // Only a fully validated session may fulfil the selected sign-in intent.
      // Remembering it can advance the directory revision, so later explicit
      // reconnects must not reuse this now-completed selection receipt.
      _navigationTarget = null;
      await _persistCredentials(
        client,
        generation,
        StudioMailCredentials(
          email: email,
          password: password,
          imapHost: account.incoming.serverConfig.hostname,
          smtpHost: account.outgoing.serverConfig.hostname,
          manual:
              manual || preset == null && domain.toLowerCase() == 'mailbox.org',
          startTls:
              account.incoming.serverConfig.socketType ==
              mail.SocketType.starttls,
          preset: preset,
          primaryLogin: primaryLogin,
          icloudFullAddressLogin: icloudFullAddressLogin,
        ),
        remember,
        storeRevision: storeRevision,
      );
    } on Object catch (error) {
      if (!_currentAttempt(generation)) return;
      if (adopted) {
        // A session that never produced its first page must not keep the only
        // connection slot. Release it so the user can connect again with the
        // credentials that are still in the form.
        final typedPassword = _password.text;
        final typedEmail = _email.text;
        _disconnect();
        if (mounted) {
          _password.text = typedPassword;
          _email.text = typedEmail;
        }
      }
      setState(() {
        _connecting = false;
        _busy = false;
        _error = _navigationReleaseRequired
            ? widget.strings.mailDraftStorageFailed
            : error is _StudioMailNavigationExpired
            ? widget.strings.mailAccountNavigationChanged
            : error is StudioMailDraftStoreException && target != null
            ? error.code == MailProblemCode.permissionDenied
                  ? widget.strings.mailAccountNavigationIdentityMismatch
                  : error.code == MailProblemCode.unavailable
                  ? widget.strings.mailAccountNavigationRouteUnavailable
                  : widget.strings.mailAccountNavigationChanged
            : widget.strings.mailConnectionFailed;
        if (preset == null && !manual && domain.isNotEmpty) {
          _imapHost.text = 'imap.$domain';
          _smtpHost.text = 'smtp.$domain';
          _manual = true;
          if (domain.toLowerCase() == 'mailbox.org') _startTls = true;
        }
      });
    } finally {
      if (identical(_pendingClient, candidate)) _pendingClient = null;
      if (identical(_pendingLoader, candidateLoader)) _pendingLoader = null;
      if (!adopted) {
        candidateLoader?.dispose();
        _transportClosing = Future.wait<void>([
          _transportClosing,
          _disconnectQuietly(candidate),
        ]).then<void>((_) {});
        await _transportClosing;
      }
    }
  });

  bool _isVerifiedHeader(mail.MimeMessage message) {
    final boundary = _cachedTailBoundary;
    return boundary == null || (message.uid ?? boundary) >= boundary;
  }

  int get _verifiedHeaderCount => _cachedTailBoundary == null
      ? _messages.length
      : _messages.where(_isVerifiedHeader).length;

  void _validateHeaderPage(
    StudioMailHeaderPage page,
    mail.Mailbox mailbox, {
    MailCursor? cursor,
    required int limit,
  }) {
    final next = page.next;
    if (page.messages.length > limit ||
        cursor != null && _usedHeaderCursors.length >= _maxHeaders) {
      throw const StudioMailMessageLoadException(MailProblemCode.quotaExceeded);
    }
    if (page.messages
                .map((message) => _messageKey(message, mailbox: mailbox))
                .toSet()
                .length !=
            page.messages.length ||
        next != null &&
            (next.mailbox.value != mailbox.path ||
                next.value.isEmpty ||
                cursor != null && next.mailbox != cursor.mailbox ||
                next.value == cursor?.value ||
                cursor != null && _usedHeaderCursors.contains(next.value))) {
      throw const StudioMailMessageLoadException(MailProblemCode.conflict);
    }
  }

  Future<MailCapabilities> _readMembershipCapabilities(
    StudioMailMessageLoader loader,
  ) async {
    if (loader is! StudioMailMembershipActions) {
      return const MailCapabilities.none();
    }
    try {
      return await (loader as StudioMailMembershipActions)
          .membershipCapabilities();
    } on Object {
      // Reading remains usable when optional organization discovery fails.
      // A folder refresh or an explicit reader action can check again.
      return const MailCapabilities.none();
    }
  }

  Future<void> _selectMailbox(
    mail.Mailbox mailbox, {
    bool more = false,
    bool unreadOnly = false,
    bool refresh = false,
  }) => runStudioMailOperation(() async {
    final client = _client;
    final loader = _messageLoader;
    if (client == null ||
        loader == null ||
        _accountNavigationPending ||
        _navigationReleaseRequired ||
        _busy ||
        _dialogOpen ||
        more &&
            (_needsRefresh ||
                _nextHeaders == null ||
                _verifiedHeaderCount >= _maxHeaders ||
                _messageMailbox == null ||
                mailbox.path != _mailbox?.path ||
                loader is! StudioMailMailboxBrowser)) {
      return;
    }
    final generation = _sessionGeneration;
    final previousMailbox = _messageMailbox;
    final refreshing = refresh && previousMailbox?.path == mailbox.path;
    final checkingInbox = refreshing && mailbox.path == _pollInboxMailbox?.path;
    final replacing = !more && !refreshing;
    final cached = _recentFolderPreviews[mailbox.path];
    final usePreviews = replacing && loader is StudioMailMailboxBrowser;
    final preview =
        usePreviews &&
            !unreadOnly &&
            cached?.language == widget.strings.language
        ? cached
        : null;
    if (preview != null) {
      _recentFolderPreviews.remove(mailbox.path);
      _recentFolderPreviews[mailbox.path] = preview;
    }
    if (usePreviews &&
        previousMailbox != null &&
        previousMailbox.path != mailbox.path) {
      _rememberFolderPreview(previousMailbox);
    }
    final cursor = more ? _nextHeaders : null;
    _cacheOpenTicket = null;
    final refreshDone =
        refreshing &&
            (previousMailbox?.uidValidity ?? 0) > 0 &&
            loader is StudioMailMailboxRecords &&
            _mailboxCapture != null
        ? Completer<void>()
        : null;
    setState(() {
      if (!refresh) _outboxFolder = null;
      _busy = true;
    });
    if (!refreshing) {
      try {
        await _stopCachedView(retainMetadata: more);
      } on StudioMailMailboxStoreException {
        // A failed drain quarantines the account for explicit release.
        return;
      }
    }
    if (!_currentSession(client, generation)) return;
    var replaced = false;
    void replaceFolder() {
      if (!replacing || replaced) return;
      replaced = true;
      final previous = _reader;
      _mailboxGeneration++;
      _bulkReport = null;
      _bulkSubjects = const {};
      _mailbox = mailbox;
      _unreadOnly = unreadOnly;
      // Preview rows have no backing messages or continuation cursor.
      _messageMailbox = null;
      _folderPreview = preview;
      if (preview != null) _needsRefresh = true;
      _selected = null;
      _messages = const <mail.MimeMessage>[];
      _cachedTailBoundary = null;
      _nextHeaders = null;
      _usedHeaderCursors.clear();
      _confirmedFlags.clear();
      _reader = null;
      _showCompactMessage = false;
      _retireReader(previous);
    }

    setState(() {
      _error = null;
      _notice = null;
      _openingFolder = replacing && !unreadOnly ? mailbox : null;
      if (preview != null) {
        replaceFolder();
      } else if (replacing) {
        // A different folder never keeps the previous folder's rows on screen
        // while its own headers load. The mailbox itself is adopted by the
        // commit or the failure, so the failure banner still names the switch.
        final previous = _reader;
        _selected = null;
        _messages = const <mail.MimeMessage>[];
        _cachedTailBoundary = null;
        _nextHeaders = null;
        _usedHeaderCursors.clear();
        _confirmedFlags.clear();
        _reader = null;
        _showCompactMessage = false;
        _retireReader(previous);
      }
    });

    var mailboxEpochChanged = false;
    try {
      final remaining = _maxHeaders - (more ? _verifiedHeaderCount : 0);
      final limit = remaining < _pageSize ? remaining : _pageSize;
      final result = await _fetchActivity.run(
        more
            ? MailMessageFetchStage.olderHeaders
            : refreshing
            ? MailMessageFetchStage.checkingInbox
            : MailMessageFetchStage.openingFolder,
        () async {
          final mail.Mailbox observed;
          if (more) {
            observed = _messageMailbox!;
          } else {
            final selected = await client.selectMailbox(mailbox);
            if (!_currentSession(client, generation)) return null;
            observed = (client.selectedMailbox ?? selected).copyWith();
            mailboxEpochChanged =
                refreshing &&
                observed.uidValidity != previousMailbox?.uidValidity;
          }
          if (observed.path != mailbox.path) {
            throw const StudioMailMessageLoadException(
              MailProblemCode.conflict,
            );
          }
          if (preview != null && preview.uidValidity != observed.uidValidity) {
            mailboxEpochChanged = true;
            setState(() {
              _recentFolderPreviews.remove(mailbox.path);
              _folderPreview = null;
            });
          }
          // SELECT must confirm the same epoch before an earlier UID can open.
          if (refreshDone != null && !mailboxEpochChanged) {
            setState(() => _verifiedHeaderRefresh = refreshDone);
          }
          final page = loader is StudioMailMailboxBrowser
              ? await (loader as StudioMailMailboxBrowser).fetchHeaders(
                  observed,
                  cursor: cursor,
                  limit: limit,
                )
              : StudioMailHeaderPage(
                  messages: await client.fetchMessages(
                    mailbox: observed,
                    count: limit,
                    fetchPreference: mail.FetchPreference.envelope,
                  ),
                );
          return (mailbox: observed, page: page);
        },
        loaded: more ? _verifiedHeaderCount : null,
        total: more ? _messageMailbox?.messagesExists : null,
      );
      if (result == null) return;
      final (mailbox: observedMailbox, :page) = result;
      if (!_currentSession(client, generation)) return;
      _validateHeaderPage(page, observedMailbox, cursor: cursor, limit: limit);
      if (checkingInbox) unawaited(_inboxChecks.succeeded());
      final membershipCapabilities = more
          ? _membershipCapabilities
          : await _readMembershipCapabilities(loader);
      if (!_currentSession(client, generation)) return;
      if (refreshing) {
        // Keep the verified rows and their reader available during the fetch.
        // Retire their observer before publishing the replacement.
        await _stopCachedView(retainMetadata: true);
        if (!_currentSession(client, generation)) return;
      }
      // Commit the new scope and its verified page in the same frame.
      replaceFolder();
      _adoptHeaderPage(
        observedMailbox,
        page,
        more: more,
        refreshing: refreshing,
        resetSelectionScope: refreshing,
        membershipCapabilities: membershipCapabilities,
        cursor: cursor,
      );
      if (!more && loader is NativeStudioMailMessageLoader) {
        _unifiedSource?.update(
          MailMailboxId(observedMailbox.path, account: loader.account),
          page.messages.map(
            (message) => loader.observedHeader(observedMailbox, message),
          ),
          hasOlder: page.next != null,
        );
      }
      await _saveCachedView(client, generation, discoverHistory: refreshing);
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          _refreshingHeaders = false;
          _openingFolder = null;
        });
      }
    } on Object catch (error) {
      if (_currentSession(client, generation)) {
        if (checkingInbox) _inboxChecks.failed();
        setState(() {
          replaceFolder();
          _busy = false;
          _refreshingHeaders = false;
          _openingFolder = null;
          if (mailboxEpochChanged ||
              error is StudioMailMessageLoadException &&
                  error.code == MailProblemCode.conflict) {
            _needsRefresh = true;
            if (preview != null) {
              _recentFolderPreviews.remove(mailbox.path);
              _folderPreview = null;
            }
            _error = widget.strings.mailWorkspaceRefreshRequired;
          } else if (_mailboxViewReleaseFailed) {
            // The view release failed during this refresh; keep the quarantine
            // message instead of replacing it with a generic refresh error.
            _error = widget.strings.mailDraftStorageFailed;
          } else {
            _error = refreshing || preview != null
                ? widget.strings.mailMailboxRefreshFailed
                : widget.strings.mailMailboxFailed;
          }
        });
      }
    } finally {
      if (refreshDone != null) {
        if (identical(_verifiedHeaderRefresh, refreshDone)) {
          _verifiedHeaderRefresh = null;
        }
        refreshDone.complete();
      }
    }
  });

  void _adoptHeaderPage(
    mail.Mailbox mailbox,
    StudioMailHeaderPage page, {
    required bool more,
    required bool refreshing,
    required MailCapabilities membershipCapabilities,
    bool resetSelectionScope = false,
    MailCursor? cursor,
  }) {
    final sameEpoch = _messageMailbox?.uidValidity == mailbox.uidValidity;
    final messages = <String, mail.MimeMessage>{
      if (more)
        for (final message in _messages.where(_isVerifiedHeader))
          _messageKey(message): message,
      for (final message in page.messages)
        _messageKey(message, mailbox: mailbox): message,
    };
    final verifiedCount = messages.length;
    final boundary =
        page.messages.lastOrNull?.uid ?? (more ? _cachedTailBoundary : null);
    if (page.next != null &&
        boundary != null &&
        (refreshing &&
                sameEpoch &&
                mailbox.uidValidity != null &&
                !_needsRefresh ||
            more && _cachedTailBoundary != null)) {
      for (final prior in _messages) {
        if (messages.length >= _maxHeaders) break;
        if ((prior.uid ?? boundary) < boundary) {
          messages.putIfAbsent(_messageKey(prior), () => prior);
        }
      }
    }
    final selected = _selected;
    final nextSelected = selected == null || !sameEpoch
        ? null
        : messages[_messageKey(selected)];
    final retiredReader = nextSelected == null ? _reader : null;
    setState(() {
      if (resetSelectionScope) _mailboxGeneration++;
      if (refreshing) _usedHeaderCursors.clear();
      if (cursor != null) _usedHeaderCursors.add(cursor.value);
      _messages = messages.values.toList();
      _cachedTailBoundary = messages.length > verifiedCount ? boundary : null;
      _membershipCapabilities = membershipCapabilities;
      final retained = Set<mail.MimeMessage>.identity()..addAll(_messages);
      _confirmedFlags.removeWhere((message, _) => !retained.contains(message));
      _repositoryFlags.removeWhere((message, _) => !retained.contains(message));
      _selected = nextSelected;
      if (retiredReader != null) {
        _reader = null;
        _showCompactMessage = false;
      }
      _messageMailbox = mailbox;
      _folderPreview = null;
      _recentFolderPreviews.remove(mailbox.path);
      if (!more && mailbox.isInbox) _pollInboxMailbox = mailbox;
      _nextHeaders = page.next;
      _needsRefresh = false;
      _bulkReport = null;
      _bulkSubjects = const {};
    });
    _retireReader(retiredReader);
  }

  mail.MimeMessage? _unifiedObservedHeader(MailRemoteIdentity remote) {
    final inbox = _pollInboxMailbox;
    final displayed = _messageMailbox;
    final loader = _messageLoader;
    if (inbox == null ||
        displayed == null ||
        loader is! NativeStudioMailMessageLoader ||
        remote is! MailImapIdentity ||
        remote.mailbox != MailMailboxId(inbox.path, account: loader.account) ||
        displayed.path != inbox.path ||
        _mailbox?.path != inbox.path ||
        _outboxFolder != null ||
        _needsRefresh ||
        displayed.uidValidity != remote.uidValidity) {
      return null;
    }
    for (final header in _messages.where(_isVerifiedHeader)) {
      if (header.uid != remote.uid) continue;
      try {
        if (loader.observedHeader(displayed, header).remote == remote) {
          return header;
        }
      } on StudioMailMessageLoadException {
        // A cached row without a live observation cannot authorize a command.
      }
    }
    return null;
  }

  Future<MailBulkFlagReport?> _applyUnifiedFlag(
    MailRemoteIdentity remote,
    MailBulkFlagAction action,
  ) async {
    if (!action.isFlagAction ||
        _busy ||
        _dialogOpen ||
        _accountNavigationPending ||
        _navigationReleaseRequired) {
      return null;
    }
    final header = _unifiedObservedHeader(remote);
    if (header == null) return null;
    MailBulkFlagReport? report;
    await _changeCommands(
      action,
      [_messageKey(header)],
      mailboxGeneration: _mailboxGeneration,
      expectedRemote: remote,
      onResult: (value) => report = value,
    );
    return report;
  }

  Future<void> _openUnifiedMessage(
    MailRemoteIdentity remote,
    bool Function() current,
  ) async {
    final inbox = _pollInboxMailbox;
    final loader = _messageLoader;
    if (!current() ||
        !_imapPaneActive ||
        _busy ||
        _dialogOpen ||
        _accountNavigationPending ||
        _navigationReleaseRequired ||
        inbox == null ||
        loader is! NativeStudioMailMessageLoader ||
        remote is! MailImapIdentity ||
        remote.mailbox != MailMailboxId(inbox.path, account: loader.account)) {
      return;
    }
    var header = _unifiedObservedHeader(remote);
    if (header == null) {
      final alreadyInInbox =
          _messageMailbox?.path == inbox.path &&
          _mailbox?.path == inbox.path &&
          _outboxFolder == null &&
          !_needsRefresh;
      await _selectMailbox(inbox, refresh: alreadyInInbox);
      if (!current() || !identical(loader, _messageLoader)) return;
      header = _unifiedObservedHeader(remote);
    }
    if (header == null) {
      setState(() => _notice = widget.strings.mailUnifiedMessageOutsideInbox);
      return;
    }
    await _openMessage(header, handoffIsCurrent: current);
  }

  Future<void> _openCachedWhileRefreshing(mail.MimeMessage message) async {
    final refresh = _verifiedHeaderRefresh;
    final mailbox = _messageMailbox;
    final client = _client;
    final loader = _messageLoader;
    final capture = _mailboxCapture;
    if (refresh == null ||
        mailbox == null ||
        client == null ||
        loader is! StudioMailMailboxRecords ||
        capture == null ||
        _cacheOpenBlocked ||
        !_isVerifiedHeader(message)) {
      return;
    }
    final generation = _sessionGeneration;
    final uid = message.uid;
    if (uid == null || uid <= 0) return;
    final uidValidity = mailbox.uidValidity;
    final ticket = _cacheOpenTicket = Object();
    mail.MimeMessage? currentMessage() {
      if (!_currentSession(client, generation) ||
          !identical(_cacheOpenTicket, ticket) ||
          !identical(_mailboxCapture, capture) ||
          !identical(_messageLoader, loader) ||
          _messageMailbox?.path != mailbox.path ||
          _mailbox?.path != mailbox.path ||
          _messageMailbox?.uidValidity != uidValidity ||
          _cacheOpenBlocked ||
          (_busy && !identical(_verifiedHeaderRefresh, refresh))) {
        return null;
      }
      return _messages
          .where((row) => row.uid == uid && _isVerifiedHeader(row))
          .firstOrNull;
    }

    MailMessage? cached;
    try {
      final records = loader as StudioMailMailboxRecords;
      final header = records.observedHeader(mailbox, message);
      final remote = header.remote;
      if (remote is! MailImapIdentity ||
          remote.uid != uid ||
          remote.uidValidity != uidValidity ||
          remote.mailbox !=
              MailMailboxId(mailbox.path, account: records.account)) {
        return;
      }
      if (header.flags?.isDraft != true) {
        cached = await capture.loadMessage(header);
      }
    } on Object {
      // The ordinary read path can retry after refresh.
    }
    if (cached != null) {
      final current = currentMessage();
      if (current == null) return;
      _displayMessage(
        current,
        MailParseResult(status: MailParseStatus.complete, message: cached),
      );
      await refresh.future;
      if (currentMessage() != null && _selected?.uid == uid) {
        await _markOpenedRead();
      }
      return;
    }
    // The mailbox connection serves the refresh. Read over a second one.
    final fetched = await _fetchDuringRefresh(loader, mailbox, message);
    if (fetched != null) {
      final current = currentMessage();
      if (current == null) return;
      _displayMessage(
        current,
        MailParseResult(status: MailParseStatus.complete, message: fetched),
      );
      try {
        await capture.cacheMessage(
          (loader as StudioMailMailboxRecords).observedHeader(mailbox, message),
          fetched,
        );
        _offlineHistory.cacheChanged();
      } on Object {
        // The message is on screen; the next pass can save it.
      }
      await refresh.future;
      if (currentMessage() != null && _selected?.uid == uid) {
        await _markOpenedRead();
      }
      return;
    }
    await refresh.future;
    final current = currentMessage();
    if (current != null) await _openMessage(current, reload: true);
  }

  MailAccountId? get _messageLoaderAccount => switch (_messageLoader) {
    final NativeStudioMailMessageLoader loader => loader.account,
    _ => null,
  };

  /// Returns null when the loader has no second connection or the read fails.
  Future<MailMessage?> _fetchDuringRefresh(
    StudioMailMessageLoader? loader,
    mail.Mailbox mailbox,
    mail.MimeMessage message,
  ) async {
    if (loader is! NativeStudioMailMessageLoader) return null;
    final session = MailAccountSession(loader.account);
    try {
      final header = loader.observedHeader(mailbox, message);
      final result = await loader.fetchForBodyCache(
        header.remote,
        const MailReadBudget(),
        session.begin(),
      );
      return switch (result) {
        MailSuccess(:final value)
            when value.remoteIdentity == header.remote &&
                (value.localId == null || value.localId == header.id) =>
          value,
        _ => null,
      };
    } on Object {
      return null;
    } finally {
      session.dispose();
    }
  }

  void _displayMessage(mail.MimeMessage message, MailParseResult result) {
    final reader = MailReaderController(
      result: result,
      includeHeaders: false,
      labels: StudioMailReaderLabels(widget.strings.language),
    );
    final previous = _reader;
    setState(() {
      _selected = message;
      _reader = reader;
      _showCompactMessage = true;
    });
    _retireReader(previous);
    final parsedMsg = result.message;
    if (parsedMsg != null && parsedMsg.cryptoStatus != MailCryptoStatus.none) {
      unawaited(_verifyOrDecryptDisplayedMessage(message, result, reader));
    }
  }

  Future<StudioMailCryptoKeyringStore> _loadImapCryptoKeyring() async {
    try {
      final storage =
          await (_sharedStorage ?? StudioCredentialStorage.instance).storage;
      final store = StudioMailCryptoKeyringStore(storage: storage);
      await store.load();
      return store;
    } on Object {
      return StudioMailCryptoKeyringStore();
    }
  }

  Future<MailCryptoKeyring> _imapCryptoKeyring() async =>
      (await _loadImapCryptoKeyring()).toCryptoKeyring();

  Future<void> _verifyOrDecryptDisplayedMessage(
    mail.MimeMessage message,
    MailParseResult originalResult,
    MailReaderController originalReader,
  ) async {
    final parsedMsg = originalResult.message;
    if (parsedMsg == null) return;
    final store = await _loadImapCryptoKeyring();
    final updated = verifyOrDecryptStudioMessage(
      parsedMsg,
      store.toCryptoKeyring(),
    );
    if (!mounted || !identical(_reader, originalReader)) return;
    if (identical(updated, parsedMsg)) return;
    final refreshedResult = MailParseResult(
      status: originalResult.status,
      message: updated,
      original: originalResult.original,
      diagnostics: originalResult.diagnostics,
    );
    final nextReader = MailReaderController(
      result: refreshedResult,
      includeHeaders: false,
      labels: StudioMailReaderLabels(widget.strings.language),
    );
    setState(() {
      _selected = message;
      _reader = nextReader;
    });
    _retireReader(originalReader);
  }

  Future<void> _openCryptoKeyring() => runStudioMailOperation(() async {
    if (_dialogOpen) return;
    final store = await _loadImapCryptoKeyring();
    if (!mounted) return;
    setState(() => _dialogOpen = true);
    try {
      await showStudioMailKeyringDialog(
        context,
        strings: widget.strings,
        store: store,
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
  });

  Future<void> _openSieveRules() => runStudioMailOperation(() async {
    final account = _account;
    if (account == null || _dialogOpen) return;
    final incoming = account.incoming;
    final auth = incoming.authentication;
    if (auth is! mail.PlainAuthentication) {
      if (mounted) {
        setState(
          () => _error = widget.strings.productivity(
            'ManageSieve rules require username/password authentication.',
          ),
        );
      }
      return;
    }
    final host = incoming.serverConfig.hostname;
    final mailAcct = MailAccountId(
      'imap-sieve:${account.email}',
      profile: MailProfileId('imap', hostId: host),
    );
    final ref = MailCredentialReference(account: mailAcct, key: 'sieve');
    final session = MailAccountSession(mailAcct);
    final sieveClient = createMailSieveClient(
      configuration: MailSieveConfiguration(
        account: mailAcct,
        endpoint: MailServerEndpoint(
          host: host,
          port: 4190,
          tls: MailTlsMode.startTls,
        ),
        username: auth.userName,
        credential: ref,
      ),
      credentialStore: _ImapSingleSecretStore(ref, auth.password),
    );
    setState(() => _dialogOpen = true);
    try {
      await showStudioServerRulesDialog(
        context,
        strings: widget.strings,
        provider: sieveClient,
        beginLease: session.begin,
      );
    } finally {
      session.dispose();
      if (mounted) setState(() => _dialogOpen = false);
    }
  });

  Future<void> _openMessage(
    mail.MimeMessage message, {
    bool reload = false,
    bool Function()? handoffIsCurrent,
  }) => runStudioMailOperation(() async {
    if (_markingRead case final marking?) {
      final ticket = _openAfterMarking = Object();
      await marking;
      if (!mounted || !identical(_openAfterMarking, ticket)) return;
    }
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    if (client == null ||
        loader == null ||
        mailbox == null ||
        _busy ||
        _dialogOpen) {
      return;
    }
    _cacheOpenTicket = null;
    final generation = _sessionGeneration;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final capture = _mailboxCapture;
      final records = switch (loader) {
        StudioMailMailboxRecords value => value,
        _ => null,
      };
      final header = records?.observedHeader(mailbox, message);
      MailMessage? cached;
      if (!reload && capture != null && header != null) {
        try {
          cached = await capture.loadMessage(header);
        } on StudioMailMailboxStoreException {
          // A damaged or missing cache can be repaired by a live read.
        }
      }
      if (!_currentSession(client, generation)) return;
      if (handoffIsCurrent?.call() == false) {
        setState(() => _busy = false);
        return;
      }
      final observed =
          cached ??
          (records == null
              ? null
              : await records.fetchMessage(mailbox, message));
      if (observed != null &&
          (observed.remoteIdentity != header!.remote ||
              observed.localId != null && observed.localId != header.id)) {
        throw const StudioMailMessageLoadException(MailProblemCode.conflict);
      }
      final result = observed != null
          ? MailParseResult(status: MailParseStatus.complete, message: observed)
          : const QudsMimeCodec().parse(await loader.fetch(mailbox, message));
      if (!_currentSession(client, generation)) return;
      if (handoffIsCurrent?.call() == false) {
        setState(() => _busy = false);
        return;
      }
      _displayMessage(message, result);
      if (cached == null &&
          capture != null &&
          header != null &&
          observed != null) {
        try {
          await capture.cacheMessage(header, observed);
          _offlineHistory.cacheChanged();
          if (_currentSession(client, generation)) {
            setState(() => _cacheBodyWarning = null);
          }
        } on Object catch (error) {
          final expected =
              error is StudioMailMailboxStoreException &&
              (error.code == MailProblemCode.permissionDenied ||
                  error.code == MailProblemCode.quotaExceeded);
          if (_currentSession(client, generation)) {
            setState(
              () => _cacheBodyWarning = expected
                  ? null
                  : widget.strings.mailCacheSaveFailed,
            );
          }
        }
      }
      if (!_currentSession(client, generation)) return;
      setState(() => _busy = false);
      await _markOpenedRead();
    } on Object {
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          _error = widget.strings.mailMessageFailed;
        });
      }
    }
  });

  /// Marks the displayed message as read on the server. A failure needs no
  /// report, because the message just stays unread.
  Future<void> _markOpenedRead() async {
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    final opened = _selected;
    if (client == null ||
        loader == null ||
        mailbox == null ||
        opened == null ||
        _busy ||
        _dialogOpen ||
        _needsRefresh ||
        opened.hasFlag(mail.MessageFlags.draft) ||
        _observedRead(opened) != false) {
      return;
    }
    final generation = _sessionGeneration;
    final done = Completer<void>();
    setState(() {
      _markingRead = done.future;
      _busy = true;
    });
    var marked = false;
    try {
      await loader.markRead(mailbox, opened);
      marked = true;
    } on Object {
      // The next refresh shows what the server has.
    } finally {
      if (identical(_markingRead, done.future)) _markingRead = null;
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          if (marked) {
            _confirmedFlags[opened] = (
              read: true,
              flagged: _observedFlagged(opened),
            );
            opened.setFlag(mail.MessageFlags.seen, true);
          }
        });
      }
      done.complete();
    }
  }

  Future<void> _compose() => _openComposer(takeStudioMailRequest());

  Future<void> _openDrafts() => runStudioMailOperation(() async {
    final client = _client;
    final account = _account;
    if (client == null || account == null || _busy || _dialogOpen) return;
    final generation = _sessionGeneration;
    if (!await _restoreDraftStore(client, account, generation)) return;
    if (!_currentSession(client, generation)) return;
    final store = _draftStore!;
    final catalog = switch (store) {
      StudioMailDraftCatalog value => value,
      _ => null,
    };
    if (catalog == null) {
      setState(() => _error = widget.strings.mailDraftListFailed);
      return;
    }
    bool current() =>
        _currentSession(client, generation) && identical(store, _draftStore);
    StudioMailStoredDraft? chosen;
    var catalogOpened = false;
    setState(() => _dialogOpen = true);
    try {
      final retained = _draft;
      if (retained != null) {
        await store.save(retained, submissionUncertain: _submissionUncertain);
      }
      if (!mounted || !current()) return;
      catalogOpened = true;
      chosen = await showDialog<StudioMailStoredDraft>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StudioMailDraftsDialog(
          strings: widget.strings,
          catalog: catalog,
          isCurrent: current,
        ),
      );
      if (!current()) return;
      final selected = chosen ?? await store.load();
      if (!current()) return;
      setState(() {
        _draft = selected?.draft;
        _submissionUncertain = selected?.submissionUncertain ?? false;
        _error = _submissionUncertain
            ? widget.strings.mailSubmissionUncertain
            : null;
        _notice = null;
      });
    } on Object {
      if (current()) {
        setState(() {
          _error = widget.strings.mailDraftListFailed;
          if (catalogOpened) {
            // The chooser may have changed/deleted the selected record. Never
            // save the old in-memory snapshot into an unknown current ID.
            _draftStore = null;
            _draft = null;
            _submissionUncertain = false;
          }
        });
        if (catalogOpened) {
          await _queueDraftStoreClose(store);
        }
      }
      chosen = null;
    } finally {
      if (_currentSession(client, generation)) {
        setState(() => _dialogOpen = false);
      }
    }
    if (chosen != null && current()) await _openComposer(null);
  });

  // Gmail files messages submitted to its own SMTP endpoint.
  bool _providerFilesSent(mail.MailAccount account) =>
      account.incoming.serverConfig.hostname.toLowerCase() ==
          'imap.gmail.com' &&
      account.outgoing.serverConfig.hostname.toLowerCase() == 'smtp.gmail.com';

  mail.Mailbox? _sentMailbox(mail.MailAccount account) =>
      _providerFilesSent(account) ? null : studioMailSentMailbox(_mailboxes);

  String? _submissionNotice(bool? filed, {bool followUpFailed = false}) {
    final strings = widget.strings;
    if (filed == false) {
      return followUpFailed
          ? strings.mailSubmissionFollowUpFailed
          : strings.mailSubmissionAccepted;
    }
    final confirmation = filed == true
        ? strings.mailSubmissionFiled
        : strings.messageSent;
    if (followUpFailed) return '$confirmation. ${strings.sentCleanupWarning}';
    return filed == true ? null : confirmation;
  }

  StudioMailOutboxSubmit _outboxSubmit(
    mail.MailClient client,
    mail.MailAccount account,
    StudioMailOutboxStore store,
    int generation,
  ) => (message, {required attemptId}) async {
    if (!_currentSession(client, generation) ||
        message.account != store.account ||
        !StudioMailDraft.isSupportedAddress(message.envelope.sender)) {
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.rejected,
      );
    }
    final result = await submitStudioMailNativeOutbox(
      client,
      message,
      attemptId: attemptId,
      sentMailbox: _sentMailbox(account),
      providerFilesSent: _providerFilesSent(account),
      smtpFactory: widget.smtpFactory,
    );
    if (_currentSession(client, generation) &&
        result.attemptId == attemptId &&
        result.sentCopySaved == true) {
      _folderActivity.add(StudioMailFolderActivityKind.sent);
    }
    return result;
  };

  Future<void> _openOutbox() => runStudioMailOperation(() async {
    final client = _client;
    final account = _account;
    if (client == null ||
        account == null ||
        _busy ||
        _dialogOpen ||
        _outboxFolder != null) {
      return;
    }
    final generation = _sessionGeneration;
    if (!await _restoreDraftStore(client, account, generation)) return;
    if (!mounted || !_currentSession(client, generation)) return;
    final store = switch (_draftStore) {
      StudioMailOutboxStore value => value,
      _ => null,
    };
    if (store == null) {
      setState(() => _error = widget.strings.mailOutboxFailed);
      return;
    }
    final draftOwner = _draftStore!;
    final folderKey = GlobalKey();
    bool current() =>
        _currentSession(client, generation) && identical(store, _draftStore);
    bool viewCurrent() => current() && _outboxFolder?.key == folderKey;
    setState(() => _dialogOpen = true);
    try {
      final retained = _draft;
      if (retained != null) {
        await draftOwner.save(
          retained,
          submissionUncertain: _submissionUncertain,
        );
      }
      if (!mounted || !current()) return;
      setState(() {
        _outboxFolder = StudioMailOutboxDialog(
          key: folderKey,
          strings: widget.strings,
          store: store,
          submit: _outboxSubmit(client, account, store, generation),
          runSubmission: (action) =>
              _runOutboxSubmission(draftOwner, viewCurrent, action),
          isCurrent: viewCurrent,
          onClose: () {
            if (viewCurrent()) setState(() => _outboxFolder = null);
          },
          onBusyChanged: (busy) {
            if (viewCurrent()) setState(() => _dialogOpen = busy);
          },
          onEdited: (draft) {
            if (!viewCurrent()) return;
            setState(() {
              _outboxFolder = null;
              _dialogOpen = false;
              _draft = draft;
              _submissionUncertain = false;
              _notice = null;
              _error = null;
            });
            unawaited(_openComposer(null));
          },
        );
      });
    } on Object {
      if (current()) setState(() => _error = widget.strings.mailOutboxFailed);
    } finally {
      if (_currentSession(client, generation)) {
        setState(() => _dialogOpen = false);
      }
    }
  });

  Future<MailOutboxEntry?> _sendThroughOutbox(
    StudioMailDraft draft,
    StudioMailOutboxStore store,
    mail.MailClient client,
    mail.MailAccount account,
    int generation, {
    bool Function()? allowDispatch,
  }) async {
    final owner = _draftStore;
    if (owner == null ||
        !identical(owner, store) ||
        !_currentSession(client, generation)) {
      return null;
    }
    final pending = _beginSubmissionStorage(owner);
    final priorUncertainty = _submissionUncertain;
    setState(() {
      _draft = draft;
      _busy = true;
      _error = null;
      _notice = null;
    });
    var queued = false;
    try {
      final entry = await store.enqueueOutbox(
        draft,
        account.email,
        keyring: _imapCryptoKeyring,
      );
      queued = true;
      if (!_currentSession(client, generation)) return null;
      _folderActivity.add(StudioMailFolderActivityKind.outbox);
      setState(() {
        _draft = null;
        _submissionUncertain = false;
        _notice = widget.strings.sending;
      });
      if (allowDispatch?.call() == false) {
        setState(() => _notice = null);
        return entry;
      }
      final completed = await submitStudioMailOutbox(
        store: store,
        entry: entry,
        submit: _outboxSubmit(client, account, store, generation),
        isCurrent: () =>
            _currentSession(client, generation) &&
            identical(store, _draftStore) &&
            (allowDispatch?.call() ?? true),
        acknowledgeUncertain: priorUncertainty,
      );
      if (!_currentSession(client, generation)) return null;
      setState(() {
        _notice = completed.state == MailOutboxState.submitted
            ? _submissionNotice(completed.result!.sentCopySaved)
            : '${widget.strings.mailOutboxState(completed.state)}. ${widget.strings.mailOutboxInspect}';
        if (completed.state == MailOutboxState.uncertain ||
            (completed.priorSubmissionUncertain &&
                completed.state != MailOutboxState.submitted)) {
          _error = widget.strings.mailOutboxUncertainExplanation;
        }
      });
      return completed;
    } on Object catch (error) {
      if (_currentSession(client, generation)) {
        setState(() {
          _notice = null;
          _error = queued
              ? widget.strings.mailOutboxFailed
              : error is MailProtectionException
              ? widget.strings.mailProtectionProblem(error.problem)
              : widget.strings.mailQueueFailed;
        });
      }
      return null;
    } finally {
      _completeSubmissionStorage(pending);
      if (_currentSession(client, generation)) setState(() => _busy = false);
    }
  }

  Future<void> _openComposer(
    StudioMailDraft? initial, {
    MailParseResult? originalMessage,
  }) => runStudioMailOperation(() async {
    final client = _client;
    final account = _account;
    if (client == null || account == null || _busy || _dialogOpen) return;
    final generation = _sessionGeneration;
    if (!await _restoreDraftStore(client, account, generation)) return;
    if (!mounted || !_currentSession(client, generation)) return;
    final store = _draftStore!;
    final outbox = switch (store) {
      StudioMailOutboxStore value => value,
      _ => null,
    };
    final catalog = switch (store) {
      StudioMailDraftCatalog value => value,
      _ => null,
    };
    if (initial != null && (catalog != null || _draft == null)) {
      setState(() => _busy = true);
      try {
        final retained = _draft;
        if (retained != null) {
          await store.save(retained, submissionUncertain: _submissionUncertain);
        }
        if (!_currentSession(client, generation)) return;
        final prepared = await prepareStudioMailComposeDraft(
          store,
          initial,
          replyOrForward: originalMessage != null,
          isCurrent: () =>
              _currentSession(client, generation) &&
              identical(store, _draftStore),
        );
        if (!_currentSession(client, generation)) return;
        final created = catalog == null
            ? StudioMailStoredDraft(draft: prepared, submissionUncertain: false)
            : await catalog.createDraft(prepared);
        if (!_currentSession(client, generation)) return;
        setState(() {
          _draft = created.draft;
          _submissionUncertain = created.submissionUncertain;
          _error = null;
          _notice = null;
        });
      } on Object {
        if (_currentSession(client, generation)) {
          setState(() => _error = widget.strings.mailDraftListFailed);
        }
        return;
      } finally {
        if (_currentSession(client, generation)) setState(() => _busy = false);
      }
    } else if (initial != null && _draft != null) {
      setState(() {
        _error = widget.strings.mailRetainedDraft;
        _notice = null;
      });
      return;
    }
    if (!mounted || !_currentSession(client, generation)) return;
    final selectedId = catalog?.selectedDraftId;
    final selectionEpoch = catalog?.selectionEpoch;
    final mailbox = switch (store) {
      StudioMailMailboxStoreOwner value => value.mailboxStore,
      _ => null,
    };
    bool currentDraft() =>
        _currentSession(client, generation) &&
        identical(store, _draftStore) &&
        catalog?.selectedDraftId == selectedId &&
        catalog?.selectionEpoch == selectionEpoch;
    if (!StudioMailDraft.isSupportedAddress(account.email)) {
      setState(() => _error = widget.strings.mailInvalidSender);
      return;
    }
    StudioMailDraft? draft;
    setState(() => _dialogOpen = true);
    try {
      draft = await showStudioKeyboardDialog<StudioMailDraft>(
        context: context,
        builder: (context) => StudioMailComposeDialog(
          strings: widget.strings,
          from: account.email,
          allowSenderAliases: true,
          maxAttachmentBytes:
              account.email.toLowerCase().endsWith('@mailbox.org')
              ? StudioMailAttachments.hardMaxTotalBytes
              : StudioMailAttachments.defaultMaxTotalBytes,
          initialDraft: _draft ?? initial,
          originalMessage: originalMessage,
          previousSubmissionUncertain: _submissionUncertain,
          composeToolsStore: switch (store) {
            StudioMailComposeToolsStore value => value,
            _ => null,
          },
          isComposeToolsCurrent: currentDraft,
          loadRecentRecipients: studioMailRecentRecipientLoader(
            mailbox,
            isCurrent: currentDraft,
            history: _correspondents?.$1 == _messageLoaderAccount
                ? _correspondents?.$2
                : null,
            sentPath: studioMailSentMailbox(_mailboxes)?.path,
            inboxPath: _mailboxes
                .where((folder) => folder.isInbox)
                .firstOrNull
                ?.path,
            excludedPaths: [
              for (final folder in _mailboxes)
                if (folder.isDrafts || folder.isTrash || folder.isJunk)
                  folder.path,
            ],
          ),
          onClearMailCache: mailbox == null
              ? null
              : () async {
                  if (!currentDraft()) {
                    throw const StudioMailDraftStoreException(
                      MailProblemCode.unavailable,
                    );
                  }
                  _offlineHistory.cancel();
                  _mailboxCapture?.cancelBodyPrefetch();
                  final result = await mailbox.clearCache();
                  _offlineHistory.cacheChanged();
                  return result;
                },
          onQueueDraft: outbox != null
              ? (snapshot) async {
                  if (!currentDraft()) {
                    throw const StudioMailDraftStoreException(
                      MailProblemCode.unavailable,
                    );
                  }
                  await outbox.enqueueOutbox(
                    snapshot,
                    account.email,
                    keyring: _imapCryptoKeyring,
                  );
                  if (_currentSession(client, generation)) {
                    _folderActivity.add(StudioMailFolderActivityKind.outbox);
                    setState(() {
                      _draft = null;
                      _submissionUncertain = false;
                      _error = null;
                      _notice = null;
                    });
                  }
                }
              : null,
          onDiscardDraft: () async {
            if (!currentDraft() || _submissionUncertain) {
              throw const StudioMailDraftStoreException(
                MailProblemCode.unavailable,
              );
            }
            await store.clear();
            if (_currentSession(client, generation) &&
                identical(store, _draftStore)) {
              setState(() {
                _draft = null;
                _error = null;
                _notice = null;
              });
            }
          },
          onSaveDraft: (snapshot) async {
            if (!currentDraft()) {
              throw const StudioMailDraftStoreException(
                MailProblemCode.unavailable,
              );
            }
            setState(() => _draft = snapshot);
            await store.save(
              snapshot,
              submissionUncertain: _submissionUncertain,
            );
          },
        ),
      );
    } finally {
      if (_currentSession(client, generation)) {
        setState(() => _dialogOpen = false);
      }
    }
    if (draft == null || !currentDraft()) return;
    if (outbox != null) {
      await _sendThroughOutbox(draft, outbox, client, account, generation);
      return;
    }
    // Preserve the immutable draft before handing anything to the transport.
    // An uncertain attempt is never automatically retried.
    setState(() {
      _draft = draft;
      _busy = true;
      _error = null;
      _notice = widget.strings.sending;
    });
    var attempted = false;
    final sentMailbox = _sentMailbox(account);
    final providerFilesSent = _providerFilesSent(account);
    final pending = _beginSubmissionStorage(store);
    try {
      var message = buildStudioMailMessage(draft, account.email);
      if (draft.isProtected) {
        final wire = ascii.decode(
          protectMailMime(
            plainMime: ascii.encode(message.renderMessage()),
            keyring: await _imapCryptoKeyring(),
            sender: draft.sender?.address ?? account.email,
            recipients: draft.recipients.envelope,
            signMode: draft.signMode,
            encryptMode: draft.encryptMode,
          ),
        );
        message = mail.MimeMessage.parseFromText(wire);
        // A changed byte would break the signature.
        if (message.renderMessage() != wire) throw const FormatException();
      }
      await store.save(draft, submissionUncertain: true);
      if (!_currentSession(client, generation)) return;
      _submissionUncertain = true;
      attempted = true;
      await client.sendMessage(
        message,
        from: mail.MailAddress(
          draft.sender?.displayName ?? '',
          draft.sender?.address ?? account.email,
        ),
        appendToSent: sentMailbox != null,
        sentMailbox: sentMailbox,
        recipients: [
          for (final address in draft.recipients.envelope)
            mail.MailAddress('', address),
        ],
      );
      final cleared = await _clearAcceptedDraft(store);
      if (_currentSession(client, generation)) {
        if (sentMailbox != null) {
          _folderActivity.add(StudioMailFolderActivityKind.sent);
        }
        setState(() {
          _busy = false;
          _draft = cleared ? null : draft;
          _submissionUncertain = !cleared;
          _notice = cleared
              ? _submissionNotice(
                  providerFilesSent ? null : sentMailbox != null,
                )
              : widget.strings.mailDraftAcceptedCleanupFailed;
        });
      }
    } on mail.MailSendPostSubmissionException catch (error) {
      final cleared = identical(error.mailClient, client)
          ? await _clearAcceptedDraft(store)
          : false;
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          if (identical(error.mailClient, client)) {
            // SMTP acceptance is final for this draft even when subsequent
            // connection cleanup fails. Retrying would duplicate submission.
            _draft = cleared ? null : draft;
            _submissionUncertain = !cleared;
            _error = null;
            _notice = cleared
                ? _submissionNotice(
                    providerFilesSent
                        ? null
                        : sentMailbox != null && error.sentCopyError == null,
                    followUpFailed: error.cleanupError != null,
                  )
                : widget.strings.mailDraftAcceptedCleanupFailed;
          } else {
            // An outcome from another client cannot confirm this submission.
            _notice = null;
            _submissionUncertain = attempted;
            _error = widget.strings.mailSubmissionUncertain;
          }
        });
      }
    } on Object catch (error) {
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          _notice = null;
          _submissionUncertain = _submissionUncertain || attempted;
          _error = attempted
              ? widget.strings.mailSubmissionUncertain
              : error is StudioMailDraftStoreException
              ? widget.strings.mailDraftStorageFailed
              : error is MailProtectionException
              ? widget.strings.mailProtectionProblem(error.problem)
              : widget.strings.mailInvalidSender;
        });
      }
    } finally {
      _completeSubmissionStorage(pending);
    }
  });

  Future<void> _loadRemoteImages([Uri? only]) async {
    final reader = _reader;
    if (reader == null ||
        reader.isDisposed ||
        _remoteImagesLoading ||
        reader.presentation.remoteImageUrls.isEmpty) {
      return;
    }
    final result = reader.result;
    final generation = _sessionGeneration;
    final loader =
        widget.remoteImageLoaderFactory?.call() ??
        StudioMailRemoteImageLoader();
    _remoteImageLoader = loader;
    _remoteImageOwner = reader;
    bool current() =>
        mounted &&
        !reader.isDisposed &&
        generation == _sessionGeneration &&
        identical(reader, _reader) &&
        identical(result, reader.result) &&
        identical(loader, _remoteImageLoader);
    setState(() {
      _remoteImagesLoading = true;
      _loadingRemoteImage = only;
      _error = null;
    });
    try {
      final loaded = await loader.loadInto(
        reader,
        isCurrent: current,
        only: only,
      );
      if (mounted && only == null && current() && reader.preferHtml) {
        showStudioMailImageResult(context, reader, loaded);
      }
    } finally {
      if (mounted && identical(loader, _remoteImageLoader)) {
        setState(() {
          _remoteImagesLoading = false;
          _loadingRemoteImage = null;
          _remoteImageLoader = null;
          _remoteImageOwner = null;
        });
      }
    }
  }

  Future<void> _reply() => _composeFromMessage(forward: false);

  Future<void> _replyAll() =>
      _composeFromMessage(forward: false, replyAll: true);

  Future<void> _forward() => _composeFromMessage(forward: true);

  Future<void> _forwardWithAttachments() =>
      _composeFromMessage(forward: true, includeAttachments: true);

  Future<void> _composeFromMessage({
    required bool forward,
    bool replyAll = false,
    bool includeAttachments = false,
  }) => runStudioMailOperation(() async {
    final account = _account;
    if (_busy || _dialogOpen || _client == null || account == null) return;
    if (_draft != null && _draftStore is! StudioMailDraftCatalog) {
      setState(() {
        _error = widget.strings.mailRetainedDraft;
        _notice = null;
      });
      return;
    }
    // The list item contains only an envelope. Quote the authoritative
    // bounded raw-message parse, never the reader's header presentation.
    final result = _reader?.result;
    final message = result?.message;
    if (result == null || message == null) return;
    try {
      final draft = includeAttachments
          ? buildStudioMailForwardWithAttachmentsDraft(
              result,
              truncationNotice: widget.strings.mailQuotedTextTruncated,
              forwardNotice: widget.strings.mailAttachedForwardNotice,
            )
          : replyAll
          ? buildStudioMailReplyAllDraft(
              message,
              sender: account.email,
              sourceStatus: result.status,
              truncationNotice: widget.strings.mailQuotedTextTruncated,
            )
          : buildStudioMailReplyDraft(
              message,
              forward: forward,
              sourceStatus: result.status,
              truncationNotice: widget.strings.mailQuotedTextTruncated,
              forwardNotice: widget.strings.mailTextOnlyForward,
            );
      await _openComposer(draft, originalMessage: result);
    } on StudioMailForwardAttachmentsUnavailable {
      setState(() {
        _error = widget.strings.mailForwardAttachmentsUnavailable;
        _notice = null;
      });
    } on StudioMailReplyRecipientsUnavailable {
      setState(() {
        _error = widget.strings.mailReplyRecipientsUnavailable;
        _notice = null;
      });
    } on StudioMailReplyUnavailable {
      setState(() {
        _error = widget.strings.mailPlainTextUnavailable;
        _notice = null;
      });
    }
  });

  Future<void> _discardDraft() async {
    final client = _client;
    final retained = _draft;
    if (client == null || retained == null || _busy || _dialogOpen) return;
    final generation = _sessionGeneration;
    bool? discard;
    setState(() => _dialogOpen = true);
    try {
      discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(widget.strings.mailDiscardDraft),
          content: Text(widget.strings.mailDiscardDraftExplanation),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(widget.strings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(widget.strings.mailDiscardDraft),
            ),
          ],
        ),
      );
    } finally {
      if (_currentSession(client, generation)) {
        setState(() => _dialogOpen = false);
      }
    }
    if (discard != true ||
        !_currentSession(client, generation) ||
        !identical(_draft, retained)) {
      return;
    }
    final store = _draftStore;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      await store.clear();
    } on Object {
      if (_currentSession(client, generation)) {
        setState(() {
          _busy = false;
          _error = widget.strings.mailDraftSaveFailed;
        });
      }
      return;
    }
    if (!_currentSession(client, generation)) return;
    setState(() {
      _busy = false;
      _draft = null;
      _submissionUncertain = false;
      _error = null;
      _notice = null;
    });
  }

  Future<void> _markRead() => _changeMessageFlags(read: true);

  Future<void> _changeMessageFlags({
    bool? read,
    bool? flagged,
  }) => runStudioMailOperation(() async {
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    final message = _selected;
    final actions = loader is StudioMailMessageActions
        ? loader as StudioMailMessageActions
        : null;
    if (client == null ||
        loader == null ||
        mailbox == null ||
        message == null ||
        _busy ||
        _dialogOpen ||
        _needsRefresh ||
        (read == null) == (flagged == null) ||
        actions == null && (read != true || message.isSeen)) {
      return;
    }
    if (loader is StudioMailMailboxRecords && actions != null) {
      await _changeCommands(
        read != null
            ? (read
                  ? MailBulkFlagAction.markRead
                  : MailBulkFlagAction.markUnread)
            : (flagged! ? MailBulkFlagAction.flag : MailBulkFlagAction.unflag),
        [_messageKey(message)],
        mailboxGeneration: _mailboxGeneration,
      );
      return;
    }
    final generation = _sessionGeneration;
    final uid = message.uid;
    final uidValidity = mailbox.uidValidity;
    final mailboxPath = mailbox.path;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (actions == null) {
        await loader.markRead(mailbox, message);
      } else if (read != null) {
        await actions.setRead(mailbox, message, read: read);
      } else {
        await actions.setFlagged(mailbox, message, flagged: flagged!);
      }
      if (!_currentSession(client, generation)) return;
      if (!identical(_selected, message) ||
          !identical(_messageLoader, loader) ||
          !identical(_messageMailbox, mailbox) ||
          message.uid != uid ||
          mailbox.uidValidity != uidValidity ||
          mailbox.path != mailboxPath) {
        throw const StudioMailMessageLoadException(MailProblemCode.conflict);
      }
      setState(() {
        _confirmedFlags[message] = (
          read: read ?? _observedRead(message),
          flagged: flagged ?? _observedFlagged(message),
        );
        if (read != null) message.setFlag(mail.MessageFlags.seen, read);
        if (flagged != null) {
          message.setFlag(mail.MessageFlags.flagged, flagged);
        }
        _busy = false;
        _notice = actions == null
            ? null
            : widget.strings.mailWorkspaceActionConfirmed;
      });
    } on Object {
      if (!_currentSession(client, generation)) return;
      setState(() {
        _busy = false;
        // An unconfirmed write may have reached the server. A new folder
        // observation is required; there is no automatic mutation retry.
        _needsRefresh = actions != null;
        _error = actions == null
            ? widget.strings.mailMarkReadFailed
            : widget.strings.mailWorkspaceRefreshRequired;
      });
    }
  });

  Future<void> _organizeSelected({required bool delete}) async {
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    final message = _selected;
    if (client == null ||
        loader is! StudioMailMembershipActions ||
        loader is! StudioMailMailboxRecords ||
        mailbox == null ||
        message == null ||
        _busy ||
        _dialogOpen ||
        _needsRefresh) {
      return;
    }
    final membership = loader as StudioMailMembershipActions;
    final records = loader as StudioMailMailboxRecords;
    final generation = _sessionGeneration;
    final mailboxGeneration = _mailboxGeneration;
    final path = mailbox.path;
    final validity = mailbox.uidValidity;
    final MailHeaderRecord header;
    try {
      header = records.observedHeader(mailbox, message);
      final remote = header.remote;
      if (remote is! MailImapIdentity ||
          remote.account != records.account ||
          remote.mailbox.value != path ||
          remote.uidValidity != validity ||
          remote.uid != message.uid) {
        throw const StudioMailMessageLoadException(MailProblemCode.conflict);
      }
    } on Object {
      setState(() {
        _needsRefresh = true;
        _error = widget.strings.mailWorkspaceRefreshRequired;
      });
      return;
    }
    final destinations = <MailMailbox>[
      for (final box in _mailboxes)
        if (!box.isNotSelectable &&
            box.path != path &&
            !(box.path.toUpperCase() == 'INBOX' &&
                path.toUpperCase() == 'INBOX'))
          MailMailbox(
            id: MailMailboxId(box.path, account: records.account),
            displayName: box.name,
          ),
    ];
    bool hostCurrent() =>
        _currentSession(client, generation) &&
        identical(loader, _messageLoader) &&
        mailboxGeneration == _mailboxGeneration;
    bool current() {
      if (!hostCurrent() ||
          !identical(message, _selected) ||
          !identical(mailbox, _messageMailbox) ||
          mailbox.path != path ||
          mailbox.uidValidity != validity) {
        return false;
      }
      try {
        return records.observedHeader(mailbox, message).remote == header.remote;
      } on Object {
        return false;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    MailMailboxId? destination;
    var accepted = false;
    try {
      final capabilities = await membership.membershipCapabilities();
      if (!mounted || !current()) return;
      setState(() => _membershipCapabilities = capabilities);
      if (!capabilities.supports(
            delete ? MailCapability.delete : MailCapability.move,
          ) ||
          !delete && destinations.isEmpty) {
        setState(() => _error = widget.strings.mailMutationUnavailable);
        return;
      }
      setState(() {
        _busy = false;
        _dialogOpen = true;
      });
      if (delete) {
        accepted =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                key: const ValueKey('studio-mail-confirm-delete'),
                title: Text(widget.strings.mailMarkDeleted),
                content: Text(widget.strings.mailMarkDeletedExplanation),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(widget.strings.cancel),
                  ),
                  FilledButton(
                    key: const ValueKey('studio-mail-confirm-delete-apply'),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(widget.strings.mailMarkDeleted),
                  ),
                ],
              ),
            ) ==
            true;
      } else {
        destination = await showDialog<MailMailboxId>(
          context: context,
          builder: (context) => AlertDialog(
            key: const ValueKey('studio-mail-move-picker'),
            title: Text(widget.strings.mailMoveMessage),
            content: SizedBox(
              width: 480,
              height: 320,
              child: ListView.builder(
                itemCount: destinations.length,
                itemBuilder: (context, index) {
                  final folder = destinations[index];
                  return ListTile(
                    key: ValueKey('studio-mail-move-destination-$index'),
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(folder.displayName),
                    subtitle: Text(folder.id.value),
                    onTap: () => Navigator.pop(context, folder.id),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(widget.strings.cancel),
              ),
            ],
          ),
        );
        accepted = destination != null;
      }
    } on Object {
      if (hostCurrent()) {
        setState(() => _error = widget.strings.mailMutationCheckFailed);
      }
    } finally {
      if (hostCurrent()) {
        setState(() {
          _busy = false;
          _dialogOpen = false;
        });
      }
    }
    if (!accepted || !current()) return;
    await _changeCommands(
      delete ? MailBulkFlagAction.delete : MailBulkFlagAction.move,
      [_messageKey(message)],
      mailboxGeneration: mailboxGeneration,
      destination: destination,
      membershipConfirmed: true,
    );
  }

  Future<List<MailMailbox>> _archiveFolders(
    mail.MailClient client,
    MailAccountId providerAccount,
  ) async => [
    for (final box in await client.listMailboxes())
      if (!box.isNotSelectable)
        MailMailbox(
          id: MailMailboxId(box.path, account: providerAccount),
          displayName: box.name,
        ),
  ];

  VoidCallback? _archiveDestinationAction() {
    final client = _client;
    final owner = _draftStore;
    final generation = _sessionGeneration;
    if (client == null ||
        owner is! StudioMailArchiveSettingsStore ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _navigationReleaseRequired) {
      return null;
    }
    return () {
      if (_currentSession(client, generation) &&
          identical(owner, _draftStore)) {
        unawaited(_openArchiveDestination());
      }
    };
  }

  Future<void> _openArchiveDestination() => runStudioMailOperation(() async {
    final client = _client;
    final loader = _messageLoader;
    final account = _account;
    final owner = _draftStore;
    if (client == null ||
        account == null ||
        loader is! StudioMailMailboxRecords ||
        owner is! StudioMailArchiveSettingsStore ||
        !_membershipCapabilities.supports(MailCapability.move) ||
        _busy ||
        _dialogOpen ||
        _navigationReleaseRequired) {
      return;
    }
    final generation = _sessionGeneration;
    final providerAccount = (loader as StudioMailMailboxRecords).account;
    bool current() =>
        _currentSession(client, generation) &&
        identical(loader, _messageLoader) &&
        identical(owner, _draftStore);
    setState(() => _dialogOpen = true);
    try {
      final saved = await showStudioMailArchiveSettings(
        context,
        strings: widget.strings,
        accountLabel: account.email,
        providerAccount: providerAccount,
        store: owner as StudioMailArchiveSettingsStore,
        loadFolders: () => _archiveFolders(client, providerAccount),
        isCurrent: current,
      );
      if (saved && current()) {
        setState(() {
          _notice = widget.strings.mailArchiveSettingsUpdated;
          _error = null;
        });
      }
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.mailArchiveSettingsLoadFailed);
      }
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  });

  Future<void> _organizeMessages(
    MailBulkFlagAction action,
    List<String> selectedIds, {
    required int mailboxGeneration,
    mail.MimeMessage? selectedMessage,
  }) async {
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    final account = _account;
    if (!mounted ||
        action.isFlagAction ||
        client == null ||
        account == null ||
        loader is! StudioMailMembershipActions ||
        loader is! StudioMailMailboxRecords ||
        mailbox == null ||
        _busy ||
        _dialogOpen ||
        _needsRefresh ||
        mailboxGeneration != _mailboxGeneration ||
        selectedIds.isEmpty ||
        selectedIds.length > MailBulkFlagPlan.maxMessages ||
        selectedIds.toSet().length != selectedIds.length) {
      return;
    }
    final membership = loader as StudioMailMembershipActions;
    final records = loader as StudioMailMailboxRecords;
    final ids = List<String>.unmodifiable(selectedIds);
    final archive = action == MailBulkFlagAction.archive;
    final generation = _sessionGeneration;
    if (archive) {
      if (!await _restoreDraftStore(client, account, generation)) return;
      if (!_currentSession(client, generation) ||
          !identical(loader, _messageLoader) ||
          !identical(mailbox, _messageMailbox) ||
          mailboxGeneration != _mailboxGeneration ||
          _needsRefresh) {
        return;
      }
    }
    final archiveOwner = _draftStore;
    final archiveStore = archiveOwner is StudioMailArchiveSettingsStore
        ? archiveOwner as StudioMailArchiveSettingsStore
        : null;
    final path = mailbox.path;
    final validity = mailbox.uidValidity;
    final source = MailMailbox(
      id: MailMailboxId(path, account: records.account),
      displayName: mailbox.name,
    );
    final targets = <mail.MimeMessage>[];
    final headers = <MailHeaderRecord>[];
    try {
      for (final id in ids) {
        final matches = _messages.where(
          (message) => _messageKey(message) == id,
        );
        if (matches.length != 1) return;
        final message = matches.single;
        final header = records.observedHeader(mailbox, message);
        final remote = header.remote;
        if (remote is! MailImapIdentity ||
            remote.account != records.account ||
            remote.mailbox != source.id ||
            remote.uidValidity != validity ||
            remote.uid != message.uid) {
          throw const StudioMailMessageLoadException(MailProblemCode.conflict);
        }
        targets.add(message);
        headers.add(header);
      }
    } on Object {
      setState(() {
        _needsRefresh = true;
        _error = widget.strings.mailWorkspaceRefreshRequired;
      });
      return;
    }
    final destinations = <MailMailbox>[
      for (final box in _mailboxes)
        if (!box.isNotSelectable &&
            box.path != path &&
            !(box.path.toUpperCase() == 'INBOX' &&
                path.toUpperCase() == 'INBOX'))
          MailMailbox(
            id: MailMailboxId(box.path, account: records.account),
            displayName: box.name,
          ),
    ];
    bool hostCurrent() =>
        _currentSession(client, generation) &&
        identical(loader, _messageLoader) &&
        identical(account, _account) &&
        (!archive || identical(archiveOwner, _draftStore)) &&
        mailboxGeneration == _mailboxGeneration;
    bool current() {
      if (!hostCurrent() ||
          (selectedMessage != null && !identical(_selected, selectedMessage)) ||
          !identical(mailbox, _messageMailbox) ||
          mailbox.path != path ||
          mailbox.uidValidity != validity ||
          records.account != source.id.account) {
        return false;
      }
      try {
        final loaded = Set<mail.MimeMessage>.identity()..addAll(_messages);
        for (var i = 0; i < targets.length; i++) {
          final message = targets[i];
          if (!loaded.contains(message) || _messageKey(message) != ids[i]) {
            return false;
          }
          final latest = records.observedHeader(mailbox, message);
          if (latest.id != headers[i].id ||
              latest.remote != headers[i].remote) {
            return false;
          }
        }
        return true;
      } on Object {
        return false;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    MailMailboxId? destination;
    MailMailbox? resolvedArchive;
    MailArchiveDestinationSettings? archiveSettings;
    MailAccountSession? archiveResolutionSession;
    var accepted = false;
    try {
      final capabilities = await membership.membershipCapabilities();
      if (!mounted || !current()) return;
      setState(() => _membershipCapabilities = capabilities);
      if (!capabilities.supports(
            action == MailBulkFlagAction.move || archive
                ? MailCapability.move
                : MailCapability.delete,
          ) ||
          action == MailBulkFlagAction.move && destinations.isEmpty) {
        setState(() => _error = widget.strings.mailMutationUnavailable);
        return;
      }
      if (archive && archiveStore != null) {
        archiveSettings = await readStudioMailArchiveSettings(
          archiveStore,
          isCurrent: current,
        );
        resolvedArchive = await resolveStudioMailSavedArchiveDestination(
          settings: archiveSettings,
          providerAccount: records.account,
          loadFolders: () => _archiveFolders(client, records.account),
          isCurrent: current,
        );
        if (!current()) return;
        if (resolvedArchive != null &&
            (resolvedArchive.id == source.id ||
                resolvedArchive.id.value.toUpperCase() == 'INBOX' &&
                    path.toUpperCase() == 'INBOX')) {
          setState(() => _notice = widget.strings.mailArchiveSameFolder);
          return;
        }
      }
      if (archive &&
          resolvedArchive == null &&
          loader is MailArchiveDestinationResolver) {
        archiveResolutionSession = MailAccountSession(records.account);
        final resolution = await (loader as MailArchiveDestinationResolver)
            .resolveArchiveDestination(archiveResolutionSession.begin());
        if (!mounted || !current()) return;
        switch (resolution) {
          case MailSuccess<MailMailbox>(:final value):
            if (value.id.account != records.account || value.isLabel) {
              setState(() => _error = widget.strings.mailMutationCheckFailed);
              return;
            }
            if (value.id == source.id ||
                value.id.value.toUpperCase() == 'INBOX' &&
                    path.toUpperCase() == 'INBOX') {
              setState(() => _notice = widget.strings.mailArchiveSameFolder);
              return;
            }
            resolvedArchive = value;
          case MailFailure<MailMailbox>(:final problem):
            if (problem.code != MailProblemCode.unsupported) {
              setState(() => _error = widget.strings.mailMutationCheckFailed);
              return;
            }
        }
      }
      if (!mounted || !current()) return;
      setState(() {
        _busy = false;
        _dialogOpen = true;
      });
      if (archive) {
        destination = await showStudioMailArchiveSelection(
          context,
          strings: widget.strings,
          count: ids.length,
          accountLabel: account.email,
          source: source,
          destinations: destinations,
          resolvedDestination: resolvedArchive,
          rememberedDestination: archiveSettings?.destination != null,
        );
        accepted = destination != null;
      } else if (action == MailBulkFlagAction.move) {
        destination = await showStudioMailMoveSelection(
          context,
          strings: widget.strings,
          count: ids.length,
          accountLabel: account.email,
          source: source,
          destinations: destinations,
        );
        accepted = destination != null;
      } else {
        accepted = await confirmStudioMailDeleteSelection(
          context,
          strings: widget.strings,
          count: ids.length,
          accountLabel: account.email,
          source: source,
          provider: MailProviderKind.imap,
        );
      }
      if (accepted && archiveSettings != null && archiveStore != null) {
        await verifyStudioMailArchiveSettings(
          archiveStore,
          archiveSettings,
          isCurrent: current,
        );
      }
    } on StudioMailArchiveDestinationException catch (problem) {
      accepted = false;
      if (hostCurrent()) {
        setState(
          () => _error = widget.strings.mailArchiveDestinationFailure(
            problem.failure,
          ),
        );
      }
    } on Object {
      accepted = false;
      if (hostCurrent()) {
        setState(
          () => _error = archive
              ? widget.strings.mailArchiveSettingsLoadFailed
              : widget.strings.mailMutationCheckFailed,
        );
      }
    } finally {
      archiveResolutionSession?.dispose();
      if (hostCurrent()) {
        setState(() {
          _busy = false;
          _dialogOpen = false;
        });
      }
    }
    if (!accepted || !current()) return;
    await _changeCommands(
      archive ? MailBulkFlagAction.move : action,
      ids,
      mailboxGeneration: mailboxGeneration,
      destination: destination,
      membershipConfirmed: true,
      resolvedArchiveDestination: resolvedArchive?.id,
    );
  }

  Future<void> _changeCommands(
    MailBulkFlagAction action,
    List<String> ids, {
    required int mailboxGeneration,
    MailMailboxId? destination,
    bool membershipConfirmed = false,
    MailMailboxId? resolvedArchiveDestination,
    MailRemoteIdentity? expectedRemote,
    ValueChanged<MailBulkFlagReport>? onResult,
  }) => runStudioMailOperation(() async {
    final client = _client;
    final loader = _messageLoader;
    final mailbox = _messageMailbox;
    if (!mounted ||
        client == null ||
        (action.isFlagAction && loader is! StudioMailMessageActions) ||
        loader is! StudioMailMailboxRecords ||
        mailbox == null ||
        _busy ||
        _dialogOpen ||
        _needsRefresh ||
        mailboxGeneration != _mailboxGeneration ||
        ids.isEmpty ||
        ids.length > MailBulkFlagPlan.maxMessages ||
        ids.toSet().length != ids.length ||
        (!action.isFlagAction &&
            (!membershipConfirmed || loader is! StudioMailMembershipActions)) ||
        (action == MailBulkFlagAction.move &&
            (destination == null ||
                destination.value == mailbox.path ||
                (destination != resolvedArchiveDestination &&
                    !_mailboxes.any(
                      (folder) =>
                          !folder.isNotSelectable &&
                          folder.path == destination.value,
                    )) ||
                destination.account !=
                    (loader as StudioMailMailboxRecords).account)) ||
        (action != MailBulkFlagAction.move && destination != null)) {
      return;
    }
    final records = loader as StudioMailMailboxRecords;
    final generation = _sessionGeneration;
    final mailboxPath = mailbox.path;
    final uidValidity = mailbox.uidValidity;
    final account = records.account;
    final targets = <mail.MimeMessage>[];
    final observed = <MailHeaderRecord>[];
    final MailBulkFlagPlan plan;
    try {
      for (final id in ids) {
        final matches = _messages.where(
          (message) => _messageKey(message) == id,
        );
        if (matches.length != 1) return;
        final message = matches.single;
        final header = records.observedHeader(mailbox, message);
        final remote = header.remote;
        if (remote is! MailImapIdentity ||
            remote.account != account ||
            remote.mailbox.value != mailboxPath ||
            remote.uidValidity != uidValidity ||
            remote.uid != message.uid) {
          throw const StudioMailMessageLoadException(MailProblemCode.conflict);
        }
        targets.add(message);
        observed.add(header);
      }
      if (expectedRemote != null &&
          observed.singleOrNull?.remote != expectedRemote) {
        return;
      }
      plan = MailBulkFlagPlan(
        id: newStudioMailFlagOperationId(),
        mailbox: MailMailboxId(mailboxPath, account: account),
        provider: MailProviderKind.imap,
        messages: [for (final header in observed) header.remote],
        action: action,
        destination: destination,
      );
    } on Object {
      if (_currentSession(client, generation)) {
        setState(() {
          _needsRefresh = true;
          _error = widget.strings.mailWorkspaceRefreshRequired;
        });
      }
      return;
    }

    bool currentHost() =>
        _currentSession(client, generation) &&
        identical(_messageLoader, loader) &&
        mailboxGeneration == _mailboxGeneration &&
        identical(_messageMailbox, mailbox);

    bool currentSelection() {
      if (!currentHost() ||
          records.account != account ||
          mailbox.path != mailboxPath ||
          mailbox.uidValidity != uidValidity) {
        return false;
      }
      try {
        final loaded = Set<mail.MimeMessage>.identity()..addAll(_messages);
        for (var i = 0; i < targets.length; i++) {
          final message = targets[i];
          final remote = observed[i].remote as MailImapIdentity;
          if (!loaded.contains(message) || message.uid != remote.uid) {
            return false;
          }
          final latest = records.observedHeader(mailbox, message);
          if (latest.id != observed[i].id || latest.remote != remote) {
            return false;
          }
        }
      } on Object {
        return false;
      }
      return true;
    }

    // This lease scopes the coordinator; the native loader retains ownership
    // of its own transport lease. Cancel stops later dispatches only.
    final session = MailAccountSession(account);
    final cancellation = MailCancellationSource();
    final owner = _draftStore;
    final settled = Completer<void>();
    _pendingFlagWrite = settled.future;
    final frozenMailbox = mailbox.copyWith();
    final byRemote = {
      for (var i = 0; i < targets.length; i++) observed[i].remote: targets[i],
    };
    setState(() {
      _bulkCancellation = cancellation;
      _bulkReport = null;
      _bulkSubjects = Map.unmodifiable({
        for (var i = 0; i < targets.length; i++)
          observed[i].remote: targets[i].decodeSubject() ?? '',
      });
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (!action.isFlagAction) {
        try {
          await _stopCachedView(retainMetadata: true);
        } on StudioMailMailboxStoreException {
          return;
        }
      }
      final report = await MailBulkFlagCoordinator().run(
        plan: plan,
        lease: session.begin(),
        cancellation: cancellation.token,
        isScopeCurrent: currentSelection,
        journal: studioMailFlagJournal(
          owner: owner,
          requireDurable: widget.draftStoreFactory == null,
          sourceAccount: account,
          provider: MailProviderKind.imap,
          subjects: [for (final header in observed) header.envelope.subject],
          isCurrent: () => currentSelection() && identical(owner, _draftStore),
        ),
        onProgress: (report) {
          if (currentSelection() &&
              identical(_bulkCancellation, cancellation)) {
            setState(() => _bulkReport = report);
          }
        },
        apply: (operation, lease) async {
          if (operation is MailMove || operation is MailDelete) {
            if (loader is StudioMailMembershipReceiptActions) {
              return MailBulkFlagAttempt.fromReceiptResult(
                await (loader as StudioMailMembershipReceiptActions)
                    .applyMembershipWithReceipt(operation, lease),
              );
            }
            return MailBulkFlagAttempt.fromResult(
              await (loader as StudioMailMembershipActions).applyMembership(
                operation,
                lease,
              ),
            );
          }
          if (loader is StudioMailBulkMessageActions) {
            return MailBulkFlagAttempt.fromResult(
              await (loader as StudioMailBulkMessageActions).applyBulkFlag(
                operation,
                lease,
              ),
            );
          }
          final message = byRemote[operation.message]!;
          try {
            final actions = loader as StudioMailMessageActions;
            if (operation is MailSetRead) {
              await actions.setRead(
                frozenMailbox,
                message,
                read: operation.read,
              );
            } else if (operation is MailSetFlagged) {
              await actions.setFlagged(
                frozenMailbox,
                message,
                flagged: operation.flagged,
              );
            } else {
              return const MailBulkFlagAttempt.failed(
                MailProblem(MailProblemCode.unsupported),
              );
            }
            return const MailBulkFlagAttempt.confirmed();
          } on StudioMailMessageLoadException catch (error) {
            return MailBulkFlagAttempt.fromResult(
              MailFailure<MailUnit>(
                MailProblem(
                  error.code,
                  mutationMayHaveOccurred: error.mutationMayHaveOccurred,
                ),
              ),
            );
          }
        },
      );
      if (!currentHost()) return;
      if (!currentSelection()) {
        setState(() {
          // Keep evidence for the frozen identities even if their mailbox
          // generation changed. Never project its flags into the new scope.
          _bulkReport = report;
          _needsRefresh = true;
          _error = widget.strings.mailWorkspaceRefreshRequired;
        });
        return;
      }
      MailReaderController? retiredReader;
      setState(() {
        _bulkReport = report;
        for (var i = 0; i < report.items.length; i++) {
          final result = report.items[i];
          if (result.outcome != MailBulkFlagOutcome.confirmed) continue;
          final message = targets[i];
          final operation = result.operation;
          if (operation is MailMove || operation is MailDelete) {
            _nextHeaders = null;
            if (operation is MailMove) {
              _messages = _messages
                  .where((row) => !identical(row, message))
                  .toList();
              _confirmedFlags.remove(message);
              _repositoryFlags.remove(message);
              if (identical(_selected, message)) {
                retiredReader = _reader;
                _reader = null;
                _selected = null;
                _showCompactMessage = false;
              }
            } else {
              // IMAP Delete is a confirmed Deleted flag, never EXPUNGE.
              // Setting that bit must preserve unknown read/flag observations.
              _confirmedFlags[message] = (
                read: _observedRead(message),
                flagged: _observedFlagged(message),
              );
              message.setFlag(mail.MessageFlags.deleted, true);
            }
            continue;
          }
          _confirmedFlags[message] = (
            read: operation is MailSetRead
                ? operation.read
                : _observedRead(message),
            flagged: operation is MailSetFlagged
                ? operation.flagged
                : _observedFlagged(message),
          );
          if (operation is MailSetRead) {
            message.setFlag(mail.MessageFlags.seen, operation.read);
          } else if (operation is MailSetFlagged) {
            message.setFlag(mail.MessageFlags.flagged, operation.flagged);
          }
        }
        _notice = widget.strings.mailBulkSummary(report);
        if (report.requiresRefresh) {
          _needsRefresh = true;
          _error = widget.strings.mailWorkspaceRefreshRequired;
        }
      });
      if (retiredReader != null) _retireReader(retiredReader);
      onResult?.call(report);
    } finally {
      session.dispose();
      settled.complete();
      if (identical(_pendingFlagWrite, settled.future)) {
        _pendingFlagWrite = null;
      }
      if (_currentSession(client, generation) &&
          identical(_bulkCancellation, cancellation)) {
        setState(() {
          _bulkCancellation = null;
          _busy = false;
        });
      }
    }
  });

  Future<void> _openIndexedSearch({String initialQuery = ''}) async {
    final client = _client;
    final store = _mailboxCapture?.store;
    final path = _mailbox?.path;
    if (client == null ||
        store == null ||
        store is! StudioMailIndexedSearchStore ||
        path == null ||
        _busy ||
        _dialogOpen) {
      return;
    }
    final generation = _sessionGeneration;
    bool current() =>
        _currentSession(client, generation) &&
        identical(store, _mailboxCapture?.store);
    setState(() => _dialogOpen = true);
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => StudioMailIndexedSearchDialog(
          strings: widget.strings,
          store: store,
          currentMailbox: MailMailboxId(path, account: store.account),
          isCurrent: current,
          initialQuery: initialQuery,
        ),
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _openServerSearch() async {
    final client = _client;
    final mailbox = _messageMailbox;
    if (client == null || mailbox == null || _busy || _dialogOpen) return;
    final generation = _sessionGeneration;
    final mailboxGeneration = _mailboxGeneration;
    bool current() =>
        mounted &&
        _currentSession(client, generation) &&
        mailboxGeneration == _mailboxGeneration &&
        identical(mailbox, _messageMailbox);
    mail.MimeMessage? chosen;
    setState(() => _dialogOpen = true);
    try {
      chosen = await showStudioMailServerSearchDialog(
        context,
        strings: widget.strings,
        mailboxName: mailbox.name,
        search: (field, range, query, cancellation) {
          if (!current()) {
            throw const MailCancelled(MailCancellationReason.accountChanged);
          }
          return studioMailServerSearch(
            client: client,
            mailbox: mailbox,
            field: field,
            range: range,
            query: query,
            limit: 50,
            cancellation: cancellation,
          );
        },
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
    if (chosen == null || !current()) return;
    await _openServerSearchResult(chosen);
  }

  Future<void> _openServerSearchResult(mail.MimeMessage message) =>
      runStudioMailOperation(() async {
        final client = _client;
        final loader = _messageLoader;
        final mailbox = _messageMailbox;
        if (client == null ||
            loader == null ||
            mailbox == null ||
            _busy ||
            _dialogOpen) {
          return;
        }
        final generation = _sessionGeneration;
        setState(() {
          _busy = true;
          _error = null;
          _notice = null;
        });
        try {
          final raw = await loader.fetch(mailbox, message);
          if (!_currentSession(client, generation)) return;
          final reader = MailReaderController.fromBytes(
            raw,
            codec: const QudsMimeCodec(),
            includeHeaders: false,
            labels: StudioMailReaderLabels(widget.strings.language),
          );
          final previous = _reader;
          setState(() {
            _selected = message;
            _reader = reader;
            _showCompactMessage = true;
            _busy = false;
          });
          _retireReader(previous);
        } on Object {
          if (_currentSession(client, generation)) {
            setState(() {
              _busy = false;
              _error = widget.strings.mailMessageFailed;
            });
          }
        }
      });

  Future<void> _openRules() async {
    final capture = _mailboxCapture;
    final store = capture?.store;
    final ruleStore = store is StudioMailRuleStore
        ? store as StudioMailRuleStore
        : null;
    final searchStore = store is StudioMailCachedHeaderSearchStore
        ? store as StudioMailCachedHeaderSearchStore
        : null;
    final tagStore = store is StudioMailTagStore
        ? store as StudioMailTagStore
        : null;
    if (ruleStore == null ||
        searchStore == null ||
        tagStore == null ||
        _busy ||
        _dialogOpen) {
      return;
    }
    final generation = _sessionGeneration;
    bool current() =>
        mounted &&
        generation == _sessionGeneration &&
        identical(capture, _mailboxCapture);
    final List<MailRule> rules;
    setState(() => _dialogOpen = true);
    try {
      rules = await ruleStore.listMailRules();
    } on Object {
      if (mounted && current()) {
        setState(() {
          _dialogOpen = false;
          _error = widget.strings.mailRuleLoadFailed;
        });
      }
      return;
    }
    if (!current()) {
      if (mounted) setState(() => _dialogOpen = false);
      return;
    }
    if (!mounted) return;
    try {
      await showStudioMailRulesDialog(
        context,
        strings: widget.strings,
        rules: rules,
        preview: (rule) => _previewRule(
          searchStore: searchStore,
          rule: rule,
          isCurrent: current,
        ),
        save: (next) async {
          if (!current()) {
            throw const StudioMailMailboxStoreException(
              MailProblemCode.conflict,
            );
          }
          await ruleStore.replaceMailRules(
            next,
            lease: MailAccountSession(ruleStore.account).begin(),
          );
        },
        apply: (next) => _applyRules(
          ruleStore: ruleStore,
          searchStore: searchStore,
          tagStore: tagStore,
          rules: next,
          isCurrent: current,
        ),
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<int> _previewRule({
    required StudioMailCachedHeaderSearchStore searchStore,
    required MailRule rule,
    required bool Function() isCurrent,
  }) async {
    var page = await searchStore.searchCachedHeaders(
      rule.query,
      limit: 200,
      scanLimit: 1000,
    );
    var matches = page.hits.length;
    while (page.nextCursor != null && matches < _maxRuleMatches) {
      if (!isCurrent()) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      page = await searchStore.searchCachedHeaders(
        rule.query,
        cursor: page.nextCursor,
        limit: 200,
        scanLimit: 1000,
      );
      matches += page.hits.length;
    }
    return matches > _maxRuleMatches ? _maxRuleMatches : matches;
  }

  Future<Map<String, MailHeaderRecord>> _ruleMatches({
    required StudioMailCachedHeaderSearchStore searchStore,
    required MailRule rule,
    required bool Function() isCurrent,
  }) async {
    final result = <String, MailHeaderRecord>{};
    var page = await searchStore.searchCachedHeaders(
      rule.query,
      limit: 200,
      scanLimit: 1000,
    );
    while (true) {
      for (final hit in page.hits) {
        if (result.length >= _maxRuleMatches) {
          throw const StudioMailMailboxStoreException(
            MailProblemCode.quotaExceeded,
          );
        }
        result[hit.header.id.value] = hit.header;
      }
      if (page.nextCursor == null) break;
      if (result.length >= _maxRuleMatches) {
        throw const StudioMailMailboxStoreException(
          MailProblemCode.quotaExceeded,
        );
      }
      if (!isCurrent()) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      page = await searchStore.searchCachedHeaders(
        rule.query,
        cursor: page.nextCursor,
        limit: 200,
        scanLimit: 1000,
      );
    }
    return result;
  }

  Future<int> _applyRules({
    required StudioMailRuleStore ruleStore,
    required StudioMailCachedHeaderSearchStore searchStore,
    required StudioMailTagStore tagStore,
    required List<MailRule> rules,
    required bool Function() isCurrent,
  }) async {
    final set = MailRuleSet.parse(rules);
    final matched = <String, Set<String>>{};
    final headers = <String, MailHeaderRecord>{};
    for (final rule in set.rules) {
      if (!rule.enabled) continue;
      final hits = await _ruleMatches(
        searchStore: searchStore,
        rule: rule,
        isCurrent: isCurrent,
      );
      for (final entry in hits.entries) {
        headers[entry.key] = entry.value;
        (matched[entry.key] ??= <String>{}).add(rule.id);
        if (headers.length > _maxRuleMatches) {
          throw const StudioMailMailboxStoreException(
            MailProblemCode.quotaExceeded,
          );
        }
      }
    }
    if (headers.isEmpty) return 0;
    final updates = <MailMessageId, List<String>>{};
    for (final entry in headers.entries) {
      if (!isCurrent()) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      final message = MailMessageId(entry.key);
      final currentTags = await tagStore.loadMessageTags(message);
      final next = set.applyTags(
        matchedRuleIds: matched[entry.key]!,
        currentTags: currentTags.map((tag) => tag.name),
      );
      if (!_sameTagKeys(currentTags, next)) {
        updates[message] = [for (final tag in next) tag.name];
      }
    }
    if (updates.isEmpty) return 0;
    if (!isCurrent()) {
      throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
    }
    await ruleStore.setMessageTagsBatch(
      updates,
      lease: MailAccountSession(ruleStore.account).begin(),
    );
    return updates.length;
  }

  static bool _sameTagKeys(List<MailTag> before, List<MailTag> after) {
    if (before.length != after.length) return false;
    final first = {for (final tag in before) tag.key};
    final second = {for (final tag in after) tag.key};
    return first.length == second.length && first.containsAll(second);
  }

  static const int _maxRuleMatches = 1000;

  Future<void> _openFlagHistory() async {
    final client = _client;
    final owner = _draftStore;
    final loader = _messageLoader;
    if (client == null ||
        owner is! StudioMailFlagJournalOwner ||
        _busy ||
        _dialogOpen) {
      return;
    }
    final generation = _sessionGeneration;
    bool current() =>
        _currentSession(client, generation) &&
        identical(owner, _draftStore) &&
        identical(loader, _messageLoader);
    final store = (owner as StudioMailFlagJournalOwner).flagJournal;
    setState(() => _dialogOpen = true);
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => StudioMailJournalDialog(
          strings: widget.strings,
          store: store,
          isCurrent: current,
          onReconcile: studioMailFlagRecovery(
            store: store,
            observer: loader,
            provider: MailProviderKind.imap,
            isCurrent: current,
            onChecked: () => setState(() {
              _needsRefresh = true;
              _error = widget.strings.mailWorkspaceRefreshRequired;
            }),
          ),
          onReconcileMembership: studioMailMembershipRecovery(
            store: store,
            observer: loader,
            provider: MailProviderKind.imap,
            isCurrent: current,
            onChecked: () => setState(() {
              _needsRefresh = true;
              _error = widget.strings.mailWorkspaceRefreshRequired;
            }),
          ),
        ),
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _openSynchronization() async {
    final client = _client;
    final owner = _draftStore;
    final loader = _messageLoader;
    final selected = _messageMailbox;
    final store = switch (owner) {
      StudioMailMailboxStoreOwner value => value.mailboxStore,
      _ => null,
    };
    if (client == null ||
        selected == null ||
        selected.path != _mailbox?.path ||
        store == null ||
        store is! StudioMailSyncStore ||
        loader is! StudioMailMailboxSynchronizer ||
        (loader as StudioMailMailboxSynchronizer).account != store.account ||
        _busy ||
        _dialogOpen) {
      return;
    }
    final syncStore = store as StudioMailSyncStore;
    final synchronizer = loader as StudioMailMailboxSynchronizer;
    final generation = _sessionGeneration;
    final mailboxGeneration = _mailboxGeneration;
    final frozen = selected.copyWith();
    bool current() =>
        _currentSession(client, generation) &&
        mailboxGeneration == _mailboxGeneration &&
        identical(owner, _draftStore) &&
        identical(loader, _messageLoader);
    final mailbox = MailMailbox(
      id: MailMailboxId(frozen.path, account: store.account),
      displayName: frozen.name,
    );
    _offlineHistory.cancel();
    _mailboxCapture?.cancelBodyPrefetch();
    setState(() => _dialogOpen = true);
    try {
      await showStudioKeyboardDialog<void>(
        context: context,
        builder: (_) => StudioMailSyncDialog(
          supportsFolderAutoDownload: loader is NativeStudioMailMessageLoader,
          strings: widget.strings,
          mailboxStore: store,
          syncStore: syncStore,
          mailbox: mailbox,
          isCurrent: current,
          downloadQueue: _offlineDownloads.available ? _offlineDownloads : null,
          download: loader is StudioMailBodyDownloader
              ? ({
                  required headers,
                  required cancellation,
                  required onProgress,
                }) => (loader as StudioMailBodyDownloader).downloadMessages(
                  frozen,
                  headers: headers,
                  cache: StudioMailBodyDownloadCache(store),
                  cancellation: cancellation,
                  onProgress: onProgress,
                  isCurrent: current,
                )
              : null,
          run: ({required cancellation, required onProgress}) async {
            if (!current()) {
              throw const StudioMailMessageLoadException(
                MailProblemCode.staleOperation,
              );
            }
            final saved = await syncStore.saveSyncMailbox(mailbox);
            if (saved case MailFailure<MailUnit>(:final problem)) {
              throw StudioMailMessageLoadException(problem.code);
            }
            if (!current()) {
              throw const StudioMailMessageLoadException(
                MailProblemCode.staleOperation,
              );
            }
            final account = _account;
            final elapsed = Stopwatch()..start();
            if (account != null) {
              _logMailActivity(account, 'cache sync started');
            }
            try {
              final report = await synchronizer.synchronizeMailbox(
                frozen,
                repository: syncStore,
                cancellation: cancellation,
                onProgress: onProgress,
              );
              if (account != null && current()) {
                _logMailActivity(
                  account,
                  'cache sync ${report.status.name}, ${elapsed.elapsedMilliseconds} ms, '
                  'pages=${report.committedPages}, upserts=${report.upsertCount}, '
                  'removed=${report.tombstoneCount}, more=${report.hasMore}, '
                  'problem=${report.problem?.code.name ?? 'none'}',
                );
              }
              return report;
            } on Object catch (error) {
              if (account != null && current()) {
                _logMailActivity(
                  account,
                  'cache sync failed, ${elapsed.elapsedMilliseconds} ms, '
                  'problem=${studioMailPollFailure(error, code: error is StudioMailMessageLoadException ? error.code.name : null)}',
                );
              }
              rethrow;
            }
          },
        ),
      );
    } finally {
      if (current()) {
        _offlineHistory.cacheChanged();
        setState(() => _dialogOpen = false);
      }
    }
  }

  bool _credentialMatchesTarget(
    StudioMailCredentials credentials,
    StudioMailAccountNavigationTarget target,
  ) {
    return target.provider == MailProviderKind.imap &&
        _credentialMatchesImap(credentials, target.identity);
  }

  bool _credentialMatchesImap(
    StudioMailCredentials credentials,
    StudioMailDraftAccount expected,
  ) {
    final route = credentials.connectionIdentity;
    try {
      final identity = StudioMailDraftAccount(
        provider: 'imap',
        endpoint: Uri(
          scheme: route.imapStartTls ? 'imap' : 'imaps',
          host: route.imapHost,
          port: route.imapPort,
        ).toString(),
        login: route.imapLogin,
        sender: route.sender,
      );
      return identity.account == expected.account;
    } on Object {
      return false;
    }
  }

  void _prefillNavigationTarget(StudioMailAccountNavigationTarget target) {
    if (target.provider != MailProviderKind.imap) {
      throw const StudioMailDraftStoreException(MailProblemCode.invalidInput);
    }
    _clearAccountSettings();
    _navigationTarget = target;
    _explicitAccountNavigation = true;
    _autoConnectTicket = null;
    _email.text = target.identity.sender;
    final endpoint = Uri.parse(target.identity.endpoint);
    _imapHost.text = endpoint.host;
    _manual = true;
    _startTls = endpoint.scheme == 'imap';
    // The local directory has no SMTP route or password. Discovery/manual
    // setup remains explicit and its resulting identity must match the target.
    _notice = widget.strings.mailAccountNavigationReconnectHelp;
  }

  Future<void> _loadNavigationTarget(
    StudioMailAccountNavigationTarget target,
  ) async {
    final directory = _localAccounts;
    if (directory == null) {
      throw const StudioMailDraftStoreException(MailProblemCode.unavailable);
    }
    final entryGeneration = _sessionGeneration;
    final entryCredentials = _credentialStoreRevision;
    await target.validateCurrent(directory);
    if (!_currentAttempt(entryGeneration) ||
        entryCredentials != _credentialStoreRevision) {
      return;
    }
    setState(() => _prefillNavigationTarget(target));
    final generation = _sessionGeneration;
    final storeRevision = _credentialStoreRevision;
    final settingsRevision = _settingsRevision;
    final credentialGeneration = ++_credentialGeneration;
    bool current() =>
        _currentAttempt(generation) &&
        storeRevision == _credentialStoreRevision &&
        credentialGeneration == _credentialGeneration &&
        settingsRevision == _settingsRevision &&
        identical(_navigationTarget, target);
    final catalogStore = _accountCatalogStore;
    try {
      if (catalogStore != null) {
        final result = await catalogStore.loadAccounts();
        if (!current()) return;
        if (!result.isSuccess) {
          setState(
            () => _credentialError = widget.strings.mailAccountsLoadFailed,
          );
          return;
        }
        final catalog = result.catalog!;
        final matches = catalog.accounts
            .where(
              (entry) => _credentialMatchesTarget(entry.credentials, target),
            )
            .toList();
        setState(() {
          _accountCatalog = catalog;
          if (matches.length == 1) {
            _applySavedAccount(matches.single);
          } else {
            // Several SMTP routes can own the same existing draft namespace.
            // Leave the remembered chooser available for an explicit choice.
            _notice = widget.strings.mailAccountNavigationRouteUnavailable;
          }
        });
      } else {
        final saved = await _credentials.load();
        if (!current()) return;
        if (saved != null && _credentialMatchesTarget(saved, target)) {
          setState(() {
            _applyCredentials(saved);
            _hasSavedCredentials = true;
          });
        }
      }
    } on Object {
      if (current()) {
        setState(
          () => _credentialError = widget.strings.mailAccountsLoadFailed,
        );
      }
    }
  }

  Future<void> _openAccountNavigation() async {
    final directory = _localAccounts;
    if (directory == null ||
        _accountNavigationPending ||
        _navigationReleaseRequired ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _credentialPending) {
      return;
    }
    final previous = _account == null ? null : _imapLocalIdentity(_account!);
    final previousSavedId =
        _lastCredentialSnapshot?.accountId ?? _selectedSavedAccountId;
    var reconnectPrevious = false;
    final generation = _sessionGeneration;
    final credentialRevision = _credentialStoreRevision;
    bool current() =>
        _currentAttempt(generation) &&
        credentialRevision == _credentialStoreRevision;
    setState(() {
      _accountNavigationPending = true;
      _dialogOpen = true;
      _autoConnectTicket = null;
    });
    try {
      final target = await showStudioMailAccountNavigation(
        context: context,
        strings: widget.strings,
        store: directory,
        sharedCredentialStorage: _sharedStorage,
        currentAccount: previous,
        isCurrent: current,
      );
      if (!current() || target == null) return;
      await target.validateCurrent(directory);
      if (!current()) return;
      if (widget.openWorkspaceAccount case final open?) {
        open(target);
        return;
      }
      if (_inboxTabs) {
        _openInbox(target.provider, target: target);
        return;
      }
      final draft = _draft;
      if (draft != null) {
        final store = _draftStore;
        if (store == null) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.unavailable,
          );
        }
        try {
          await store.save(draft, submissionUncertain: _submissionUncertain);
        } on Object {
          if (current()) {
            setState(() => _error = widget.strings.mailDraftSaveFailed);
          }
          return;
        }
      }
      if (!current()) return;
      // A selection can be forgotten while the old draft is being saved.
      await target.validateCurrent(directory);
      if (!current()) return;
      await _draftRestoreInFlight;
      await _requireReleasedDraftStores();
      if (!current()) return;
      try {
        await _stopCachedViewForNavigation();
        await _mailboxViewClosing;
        await _pendingFlagWrite;
        await _draftStoreClosing;
        if (!current()) return;
        final owner = _draftStore;
        await _drainSubmissionStorage(owner);
        if (!current() || !identical(owner, _draftStore)) return;
        await owner?.close();
      } on Object {
        if (current()) _holdNavigationAccount();
        rethrow;
      }
      if (!current()) return;
      _draftStore = null;
      _explicitAccountNavigation = true;
      _disconnect();
      await _transportClosing;
      await _draftStoreClosing;
      if (!mounted) return;
      await target.validateCurrent(directory);
      if (!mounted) return;
      if (target.provider == MailProviderKind.imap) {
        await _loadNavigationTarget(target);
      } else {
        _navigationTarget = null;
        final returnGeneration = _sessionGeneration;
        final back = await _routeProviderAccounts(
          target.provider,
          target: target,
        );
        if (back &&
            previous != null &&
            previousSavedId != null &&
            widget.chromeBuilder != null &&
            target.provider == MailProviderKind.ews &&
            _currentAttempt(returnGeneration) &&
            credentialRevision == _credentialStoreRevision) {
          reconnectPrevious = await _restorePreviousImap(
            previous,
            previousSavedId,
            returnGeneration,
            credentialRevision,
          );
        }
      }
    } on Object {
      if (mounted) {
        setState(
          () => _error = !_navigationReleaseRequired
              ? widget.strings.mailAccountNavigationFailed
              : widget.strings.mailDraftStorageFailed,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _accountNavigationPending = false;
          _dialogOpen = false;
          _busy = false;
        });
      }
    }
    if (reconnectPrevious &&
        mounted &&
        credentialRevision == _credentialStoreRevision) {
      await _connect();
    }
  }

  Future<bool> _restorePreviousImap(
    StudioMailDraftAccount identity,
    String savedId,
    int generation,
    int credentialRevision,
  ) async {
    final store = _accountCatalogStore;
    if (store == null) return false;
    final result = await store.loadAccounts();
    if (!_currentAttempt(generation) ||
        credentialRevision != _credentialStoreRevision) {
      return false;
    }
    final saved = result.catalog?.accounts
        .where(
          (row) =>
              row.id == savedId &&
              _credentialMatchesImap(row.credentials, identity),
        )
        .firstOrNull;
    if (saved == null) {
      setState(
        () => _notice = widget.strings.mailAccountNavigationRouteUnavailable,
      );
      return false;
    }
    setState(() {
      _accountCatalog = result.catalog;
      _applySavedAccount(saved);
    });
    return true;
  }

  Future<void> _openProviderSetup(
    MailProviderKind provider, {
    StudioMailAccountNavigationTarget? target,
  }) async {
    if (_accountNavigationPending ||
        _navigationReleaseRequired ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _client != null) {
      return;
    }
    setState(() {
      _accountNavigationPending = true;
      _explicitAccountNavigation = true;
      _autoConnectTicket = null;
      _dialogOpen = true;
    });
    try {
      await _draftRestoreInFlight;
      await _requireReleasedDraftStores();
      await _transportClosing;
      if (target != null) {
        final directory = _localAccounts;
        if (directory == null) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.unavailable,
          );
        }
        await target.validateCurrent(directory);
      }
      if (mounted) await _routeProviderAccounts(provider, target: target);
    } on Object {
      if (mounted) {
        setState(() => _error = widget.strings.mailAccountNavigationFailed);
      }
    } finally {
      if (mounted) {
        setState(() {
          _accountNavigationPending = false;
          _dialogOpen = false;
        });
      }
    }
  }

  Future<void> _stopCachedViewForNavigation() => _stopCachedView();

  Future<void> _retryNavigationRelease() async {
    if (!_navigationReleaseRequired ||
        _draftOwnershipPending ||
        _accountNavigationPending ||
        _connecting) {
      return;
    }
    setState(() => _accountNavigationPending = true);
    try {
      await _draftRestoreInFlight;
      await _releaseRetiredNavigationAccount(retryFailed: true);
      for (final owner in List<StudioMailDraftStore>.of(
        _unreleasedDraftStores,
      )) {
        await _closeDraftStore(owner);
        if (_unreleasedDraftStores.any((store) => identical(store, owner))) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.storageFailure,
          );
        }
      }
      if (mounted) setState(() => _error = null);
    } on Object {
      if (mounted) {
        setState(() => _error = widget.strings.mailDraftStorageFailed);
      }
    } finally {
      if (mounted) setState(() => _accountNavigationPending = false);
    }
  }

  void _holdNavigationAccount() {
    // A pending admission can finish with a retained owner while a transition
    // waits. Preserve that owner instead of replacing it with an empty session.
    _retiredNavigationStore ??= _draftStore;
    _retiredNavigationView ??= _mailboxViewSession;
    _retiredNavigationSubscription ??= _mailboxViewSubscription;
    _draftStore = null;
    _mailboxViewSession = null;
    _mailboxViewSubscription = null;
    _explicitAccountNavigation = true;
    // Normal disconnection may retire transport and UI state, but must never
    // lose failed observer handles or close the owner they still reference.
    _disconnect();
  }

  Future<void> _drainRetiredNavigationView({bool retryFailed = false}) async {
    final session = _retiredNavigationView;
    final subscription = _retiredNavigationSubscription;
    final admissionViewClosing = _admissionViewClosing;
    await _mailboxViewClosing;
    if (_mailboxViewReleaseFailed && !retryFailed) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    try {
      // Admission may already have cancelled a non-emitting first snapshot.
      // Consume that exact attempt; failure must wait for an explicit retry.
      await Future.wait<void>([
        if (admissionViewClosing != null)
          admissionViewClosing
        else if (session != null)
          session.close(),
        if (subscription != null) subscription.cancel(),
      ]);
    } on Object {
      _mailboxViewReleaseFailed = true;
      rethrow;
    } finally {
      if (identical(_admissionViewClosing, admissionViewClosing)) {
        _admissionViewClosing = null;
      }
    }
    if (identical(_retiredNavigationView, session)) {
      _retiredNavigationView = null;
    }
    if (identical(_retiredNavigationSubscription, subscription)) {
      _retiredNavigationSubscription = null;
    }
    _mailboxViewReleaseFailed = false;
  }

  Future<void> _releaseRetiredNavigationAccount({bool retryFailed = false}) {
    if (_retiredNavigationClosing case final closing?) return closing;
    final owner = _retiredNavigationStore;
    final session = _retiredNavigationView;
    final subscription = _retiredNavigationSubscription;
    if (owner == null && session == null && subscription == null) {
      return Future<void>.value();
    }
    late final Future<void> result;
    result =
        () async {
          await _drainRetiredNavigationView(retryFailed: retryFailed);
          // A transport reply can still owe the repository its durable receipt.
          // Drain those operations before releasing the held exclusive owner.
          await _transportClosing;
          await _pendingFlagWrite;
          await _draftStoreClosing;
          await _drainSubmissionStorage(owner);
          await owner?.close();
          _unreleasedDraftStores.removeWhere(
            (store) => identical(store, owner),
          );
          if (identical(_retiredNavigationStore, owner)) {
            _retiredNavigationStore = null;
          }
        }().whenComplete(() {
          if (identical(_retiredNavigationClosing, result)) {
            _retiredNavigationClosing = null;
          }
        });
    return _retiredNavigationClosing = result;
  }

  Future<void> _disconnectFromUi() async {
    if (_accountNavigationPending ||
        _navigationOwnerPending ||
        _navigationReleaseRequired) {
      return;
    }
    setState(() => _accountNavigationPending = true);
    try {
      final admission = _draftRestoreInFlight;
      if (admission != null) {
        // Admission exclusively owns its staged candidate and observers. Retire
        // transport and the first-snapshot waiter now, then await that cleanup.
        _disconnect();
        await admission;
      } else {
        _holdNavigationAccount();
        await _releaseRetiredNavigationAccount();
      }
      await _requireReleasedDraftStores();
    } on Object {
      if (mounted) {
        setState(() => _error = widget.strings.mailDraftStorageFailed);
      }
    } finally {
      if (mounted) setState(() => _accountNavigationPending = false);
    }
  }

  void _cancelMailPolling() {
    _unifiedSource?.detach();
    _offlineHistory.cancel();
    _mailPollTimer?.cancel();
    _mailPollTimer = null;
    _pollProbe?.dispose();
    _pollProbe = null;
    _pollInboxMailbox = null;
    _snapshotRetention = 0;
  }

  Future<void> _startMailPolling(
    mail.MailClient client,
    mail.MailAccount account,
    mail.Mailbox inbox,
    int generation,
  ) async {
    if (!_currentSession(client, generation)) return;
    setState(() => _pollInboxMailbox = inbox);
    final key = _imapLocalIdentity(account).account.value;
    var interval = StudioMailPollPreferences.defaultMinutes;
    var retention = 0;
    var settingsFailed = false;
    try {
      interval = await StudioMailPollPreferences.load(key);
      retention = await StudioMailPollPreferences.loadSnapshotDays(key);
    } on Object {
      settingsFailed = true;
    }
    if (!_currentSession(client, generation)) return;
    setState(() {
      _snapshotRetention = retention;
    });
    _scheduleMailPolling(key, interval);
    if (settingsFailed) _logMailActivity(account, 'settings load failed');
    _logMailActivity(
      account,
      'connected, Inbox headers=${_messages.length}, polling interval=$interval min',
    );

    unawaited(_expireMailSnapshots(client, account, generation));
  }

  Future<void> _expireMailSnapshots(
    mail.MailClient client,
    mail.MailAccount account,
    int generation,
  ) async {
    final store = _draftStore;
    if (_snapshotRetention == 0 || store is! StudioMailMailboxStoreOwner) {
      return;
    }
    final mailboxStore = (store as StudioMailMailboxStoreOwner).mailboxStore;
    if (mailboxStore is! SqliteStudioMailMailboxStore ||
        mailboxStore.account != _imapLocalIdentity(account).account) {
      return;
    }
    try {
      final removed = await mailboxStore.expireMailboxViews(
        DateTime.now().toUtc().subtract(Duration(days: _snapshotRetention)),
      );
      if (removed != 0 && _currentSession(client, generation)) {
        _logMailActivity(account, 'expired offline folder snapshots=$removed');
      }
    } on Object catch (error) {
      if (_currentSession(client, generation)) {
        _logMailActivity(
          account,
          'snapshot expiry failed (${error.runtimeType})',
        );
      }
    }
  }

  void _scheduleMailPolling(String account, int minutes) {
    _mailPollTimer?.cancel();
    if (_pollAccount != account) _mailPollActivity.value = [];
    _pollAccount = account;
    _pollMinutes = minutes;
    _mailPollTimer = minutes == 0
        ? null
        : Timer.periodic(Duration(minutes: minutes), (_) {
            final source = _unifiedSource;
            final scheduler = _inboxTabs
                ? _unifiedScheduler
                : widget.unifiedInboxScheduler;
            if (source == null || scheduler?.schedule(source) != true) {
              unawaited(_pollInbox());
            }
          });
  }

  void _logMailActivity(mail.MailAccount account, String event) {
    final server = account.incoming.serverConfig;
    final entries = _mailPollActivity.value;
    _mailPollActivity.value = [
      ...entries.skip(entries.length >= 80 ? entries.length - 79 : 0),
      '${DateTime.now().toUtc().toIso8601String()} ${server.socketType.name} ${server.hostname}:${server.port} $event',
    ];
  }

  Future<void> _pollInbox({
    bool manual = false,
    bool fromUnified = false,
  }) async {
    if (!_imapPaneActive && !fromUnified) return;
    final client = _client;
    final account = _account;
    final inbox = _pollInboxMailbox;
    final loader = _messageLoader;
    if (client == null ||
        account == null ||
        inbox == null ||
        loader is! NativeStudioMailMessageLoader) {
      return;
    }
    if (_busy ||
        _dialogOpen ||
        _accountNavigationPending ||
        _navigationReleaseRequired ||
        _pollProbe != null) {
      _logMailActivity(
        account,
        'INBOX ${manual ? 'manual' : 'scheduled'} check deferred (busy)',
      );

      return;
    }
    final generation = _sessionGeneration;
    final timer = Stopwatch()..start();
    final source = manual ? 'manual' : 'scheduled';
    _logMailActivity(account, 'INBOX $source check started');
    NativeStudioMailMessageLoader? probe;
    try {
      final reader = loader.openInboxProbe(account);
      probe = reader;
      _pollProbe = probe;
      final observed = await _fetchActivity.run(
        MailMessageFetchStage.checkingInbox,
        () => reader.fetchHeaders(inbox, limit: _pageSize),
      );
      if (!fromUnified && _currentSession(client, generation)) {
        unawaited(_expireMailSnapshots(client, account, generation));
      }
      if (!_currentSession(client, generation)) return;
      _validateHeaderPage(observed, inbox, limit: _pageSize);
      _unifiedSource?.update(
        MailMailboxId(inbox.path, account: loader.account),
        observed.messages.map(
          (message) => reader.observedHeader(inbox, message),
        ),
        hasOlder: observed.next != null,
      );
      if (fromUnified) {
        unawaited(_inboxChecks.succeeded());
        return;
      }
      var newHeaders = 0;
      var refreshedView = false;
      final openInbox = _messageMailbox;
      if (openInbox != null &&
          openInbox.path == inbox.path &&
          _mailbox?.path == inbox.path &&
          !_busy &&
          !_dialogOpen &&
          !_accountNavigationPending &&
          !_navigationReleaseRequired) {
        final current = _messages.map(_messageKey).toSet();
        newHeaders = observed.messages
            .where(
              (message) =>
                  !current.contains(_messageKey(message, mailbox: inbox)),
            )
            .length;
        if (newHeaders != 0 || manual) {
          setState(() => _busy = true);
          try {
            final page = await _fetchActivity.run(
              MailMessageFetchStage.checkingInbox,
              () => loader.fetchHeaders(openInbox, limit: _pageSize),
            );
            if (!_currentSession(client, generation)) return;
            _validateHeaderPage(page, openInbox, limit: _pageSize);
            _adoptHeaderPage(
              openInbox,
              page,
              more: false,
              refreshing: true,
              membershipCapabilities: _membershipCapabilities,
            );
            refreshedView = true;
            await _saveCachedView(client, generation, discoverHistory: true);
          } finally {
            if (_currentSession(client, generation)) {
              setState(() => _busy = false);
            }
          }
        }
      }
      if (!_currentSession(client, generation)) return;
      unawaited(_inboxChecks.succeeded());
      final selected = _messageMailbox;
      final capture = _mailboxCapture;
      if (!refreshedView &&
          !_busy &&
          _mailboxViewSession != null &&
          capture != null &&
          selected != null) {
        unawaited(
          _advanceOfflineBodies(
            capture,
            loader,
            MailMailbox(
              id: MailMailboxId(selected.path, account: loader.account),
              displayName: selected.name,
              isInbox: selected.isInbox,
            ),
          ),
        );
      }
      _logMailActivity(
        account,
        'INBOX $source check ok, ${timer.elapsedMilliseconds} ms, '
        'headers=${observed.messages.length}, new in open Inbox=$newHeaders',
      );
    } on Object catch (error) {
      if (_currentSession(client, generation)) {
        _unifiedSource?.failed();
        _inboxChecks.failed();
        final code = error is StudioMailMessageLoadException
            ? error.code.name
            : null;
        _logMailActivity(
          account,
          'INBOX $source check failed, ${timer.elapsedMilliseconds} ms, '
          'problem=${studioMailPollFailure(error, code: code)}',
        );
      }
    } finally {
      if (identical(_pollProbe, probe)) {
        _pollProbe = null;
        probe?.dispose();
      }
    }
  }

  Future<void> _openMailAccountSettings() async {
    final account = _account;
    final client = _client;
    final key = _pollAccount;
    if (account == null || client == null || key == null || _dialogOpen) return;
    final generation = _sessionGeneration;
    await showStudioMailPolling(
      context,
      strings: widget.strings,
      label: account.email,
      interval: _pollMinutes,
      snapshotDays: _snapshotRetention,
      activity: _mailPollActivity,
      status: _inboxChecks,
      save: (minutes) async {
        await StudioMailPollPreferences.save(key, minutes);
        if (_currentSession(client, generation)) {
          _scheduleMailPolling(key, minutes);
        }
      },
      saveSnapshotDays: (days) async {
        await StudioMailPollPreferences.saveSnapshotDays(key, days);
        if (_currentSession(client, generation)) {
          _snapshotRetention = days;
          await _expireMailSnapshots(client, account, generation);
        }
      },
      poll: () async {
        if (_currentSession(client, generation)) await _pollInbox(manual: true);
      },
    );
  }

  Future<void> _refreshMailbox() async {
    final mailbox = _mailbox;
    final account = _account;
    final client = _client;
    if (account == null ||
        client == null ||
        mailbox == null ||
        _accountNavigationPending ||
        _navigationOwnerPending ||
        _navigationReleaseRequired) {
      return;
    }
    final generation = _sessionGeneration;
    final timer = Stopwatch()..start();
    _logMailActivity(account, 'manual folder refresh started');
    await _selectMailbox(mailbox, unreadOnly: _unreadOnly, refresh: true);
    if (_currentSession(client, generation)) {
      final outcome = _error == null
          ? 'ok, headers=${_messages.length}'
          : 'failed';
      _logMailActivity(
        account,
        'manual folder refresh $outcome, ${timer.elapsedMilliseconds} ms',
      );
    }
  }

  Future<StudioMailAccountNavigationTarget?> _showEmbeddedExchange(
    StudioMailAccountNavigationTarget? target,
  ) async {
    final result = Completer<StudioMailAccountNavigationTarget?>();
    _embeddedExchangeResult = result;
    void complete([StudioMailAccountNavigationTarget? next]) {
      if (!identical(_embeddedExchangeResult, result) || result.isCompleted) {
        return;
      }
      result.complete(next);
    }

    setState(
      () => _embeddedExchange = StudioMailEwsDialog(
        strings: widget.strings,
        registerNewItem: widget.registerNewItem,
        initialAccount: target,
        autoConnectSaved: target != null,
        onClose: () => complete(),
        onAccountNavigation: complete,
        sharedCredentialStorage: _sharedStorage,
        openConnections: widget.openConnections,
        draftStoreFactory: widget.draftStoreFactory,
        localAccountStore: _localAccounts,
        providerFactory: widget.ewsProviderFactory,
      ),
    );
    try {
      return await result.future;
    } finally {
      if (mounted && identical(_embeddedExchangeResult, result)) {
        setState(() {
          _embeddedExchangeResult = null;
          _embeddedExchange = null;
        });
      }
    }
  }

  Future<bool> _routeProviderAccounts(
    MailProviderKind provider, {
    StudioMailAccountNavigationTarget? target,
  }) async {
    var nextProvider = provider;
    var nextTarget = target;
    while (mounted) {
      final chosenProvider = nextProvider;
      final chosenTarget = nextTarget;
      if (widget.openWorkspaceProvider case final open?) {
        open(chosenProvider, chosenTarget);
        return false;
      }
      if (_inboxTabs) {
        _openInbox(chosenProvider, target: chosenTarget);
        return false;
      }
      var routeRetired = false;
      final embedded =
          chosenProvider == MailProviderKind.ews &&
          widget.chromeBuilder != null &&
          widget.accountDestinationBuilder == null;
      final returned = embedded
          ? await _showEmbeddedExchange(chosenTarget)
          : await showDialog<StudioMailAccountNavigationTarget>(
              context: context,
              barrierDismissible: false,
              builder: (dialogContext) {
                void navigate(StudioMailAccountNavigationTarget value) {
                  if (routeRetired ||
                      !dialogContext.mounted ||
                      ModalRoute.of(dialogContext)?.isCurrent != true) {
                    return;
                  }
                  routeRetired = true;
                  Navigator.of(dialogContext).pop(value);
                }

                final builder = widget.accountDestinationBuilder;
                if (builder != null) {
                  return builder(
                    dialogContext,
                    chosenProvider,
                    chosenTarget,
                    navigate,
                  );
                }
                if (chosenProvider == MailProviderKind.ews) {
                  return StudioMailEwsDialog(
                    strings: widget.strings,
                    initialAccount: chosenTarget,
                    autoConnectSaved: chosenTarget != null,
                    sharedCredentialStorage: _sharedStorage,
                    openConnections: widget.openConnections,
                    onAccountNavigation: navigate,
                    draftStoreFactory: widget.draftStoreFactory,
                    localAccountStore: _localAccounts,
                  );
                }
                if (chosenProvider == MailProviderKind.jmap) {
                  return StudioMailEwsDialog.jmap(
                    strings: widget.strings,
                    initialAccount: chosenTarget,
                    autoConnectSaved: chosenTarget != null,
                    sharedCredentialStorage: _sharedStorage,
                    openConnections: widget.openConnections,
                    onAccountNavigation: navigate,
                    draftStoreFactory: widget.draftStoreFactory,
                    localAccountStore: _localAccounts,
                    jmapProviderFactory: widget.jmapProviderFactory,
                  );
                }
                if (chosenProvider == MailProviderKind.pop3) {
                  return StudioMailEwsDialog.pop3(
                    strings: widget.strings,
                    initialAccount: chosenTarget,
                    autoConnectSaved: chosenTarget != null,
                    sharedCredentialStorage: _sharedStorage,
                    openConnections: widget.openConnections,
                    onAccountNavigation: navigate,
                    draftStoreFactory: widget.draftStoreFactory,
                    localAccountStore: _localAccounts,
                    pop3ProviderFactory: widget.pop3ProviderFactory,
                  );
                }
                return StudioMailCloudDialog(
                  strings: widget.strings,
                  service: chosenProvider == MailProviderKind.gmail
                      ? MailCloudService.gmail
                      : MailCloudService.microsoft365,
                  initialAccount: chosenTarget,
                  sharedCredentialStorage: _sharedStorage,
                  openConnections: widget.openConnections,
                  onAccountNavigation: navigate,
                  draftStoreFactory: widget.draftStoreFactory,
                  localAccountStore: _localAccounts,
                );
              },
            ).whenComplete(() => routeRetired = true);
      if (!mounted) return false;
      if (returned == null) return embedded;
      final directory = _localAccounts;
      if (directory == null) {
        throw const StudioMailDraftStoreException(MailProblemCode.unavailable);
      }
      await returned.validateCurrent(directory);
      if (!mounted) return false;
      if (returned.provider == MailProviderKind.imap) {
        await _loadNavigationTarget(returned);
        return false;
      }
      nextProvider = returned.provider;
      nextTarget = returned;
    }
    return false;
  }

  Future<void> _switchAccount() async {
    final client = _client;
    if (client == null ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _credentialPending) {
      return;
    }
    final generation = _sessionGeneration;
    final draft = _draft;
    setState(() => _busy = true);
    try {
      if (draft != null) {
        final store = _draftStore;
        if (store == null) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.unavailable,
          );
        }
        // A composer may retain edits after a failed autosave. Switching must
        // first commit those edits to the current account's own draft store.
        await store.save(draft, submissionUncertain: _submissionUncertain);
      }
      if (!_currentSession(client, generation)) return;
      _disconnect();
      final saved = _accountCatalog?.accounts
          .where((entry) => entry.id == _selectedSavedAccountId)
          .firstOrNull;
      if (saved != null) setState(() => _applySavedAccount(saved));
    } on Object {
      if (_currentSession(client, generation)) {
        setState(() => _error = widget.strings.mailDraftSaveFailed);
      }
    } finally {
      if (_currentSession(client, generation)) setState(() => _busy = false);
    }
  }

  void _disconnect() {
    _offlineDownloads.detach();
    _offlineHistory.reset();
    _folderActivity.clear();
    _mailboxGeneration++;
    _bulkCancellation?.cancel(MailCancellationReason.accountChanged);
    _bulkCancellation = null;
    _cancelMailPolling();
    _inboxChecks.detach();
    _fetchActivity.clear();
    _sessionGeneration++;
    final admissionPending = _draftRestoreInFlight != null;
    if (admissionPending) {
      _retireAdmissionView();
    } else {
      unawaited(_stopCachedView().catchError((Object _, StackTrace _) {}));
    }
    _mailboxCapture?.dispose();
    _unregisterImapBackgroundSync();
    _mailboxCapture = null;
    final draftStore = _draftStore;
    _draftStore = null;
    final client = _client;
    final pending = _pendingClient;
    final loader = _messageLoader;
    final pendingLoader = _pendingLoader;
    final previous = _reader;
    setState(() {
      _outboxFolder = null;
      _client = null;
      _pendingClient = null;
      _messageLoader = null;
      _membershipCapabilities = const MailCapabilities.none();
      _pendingLoader = null;
      _messageMailbox = null;
      _reader = null;
      _busy = false;
      _refreshingHeaders = false;
      _openingFolder = null;
      _verifiedHeaderRefresh = null;
      _cacheOpenTicket = null;
      _dialogOpen = false;
      _connecting = false;
      _account = null;
      _draft = null;
      _submissionUncertain = false;
      _password.clear();
      _lastCredentialSnapshot = null;
      _mailboxes = const <mail.Mailbox>[];
      _mailbox = null;
      _messages = const <mail.MimeMessage>[];
      _recentFolderPreviews.clear();
      _folderPreview = null;
      _cachedTailBoundary = null;
      _nextHeaders = null;
      _usedHeaderCursors.clear();
      _confirmedFlags.clear();
      _needsRefresh = false;
      _bulkReport = null;
      _bulkSubjects = const {};
      _selected = null;
      _showCompactMessage = false;
      _error = null;
      _notice = null;
      _cacheViewWarning = null;
      _cacheBodyWarning = null;
      _draftRestoreNoticePending = false;
      _mailboxViewReady = false;
    });
    _retireReader(previous);
    loader?.dispose();
    pendingLoader?.dispose();
    _transportClosing = Future.wait<void>([
      _transportClosing,
      _disconnectQuietly(client),
      _disconnectQuietly(pending),
    ]).then<void>((_) {});
    unawaited(_transportClosing);
    if (admissionPending) {
      // The admission owns any staged cache observers and its late candidate.
      // It drains those handles exactly once before another owner is admitted.
      _retiredNavigationStore ??= draftStore;
    } else {
      unawaited(_queueDraftStoreClose(draftStore));
    }
  }

  Future<void> _openLocalAccounts() async {
    final directory = _localAccounts;
    if (directory == null ||
        _navigationReleaseRequired ||
        _draftOwnershipPending ||
        _accountNavigationPending ||
        _client != null ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _credentialPending) {
      return;
    }
    final generation = _sessionGeneration;
    bool current() => _currentAttempt(generation) && _client == null;
    setState(() {
      _busy = true;
      _dialogOpen = true;
    });
    try {
      await _draftRestoreInFlight;
      await _requireReleasedDraftStores();
      if (!mounted || !current()) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StudioMailLocalAccountsDialog(
          strings: widget.strings,
          store: directory,
          isCurrent: current,
          draftStoreFactory: widget.draftStoreFactory,
        ),
      );
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.mailLocalAccountsFailed);
      }
    } finally {
      if (current()) {
        setState(() {
          _busy = false;
          _dialogOpen = false;
        });
      }
    }
  }

  /// Only explicit server settings/presets reproduce the connected draft key.
  /// Historical autodiscovery records do not retain custom ports or logins.
  StudioMailSavedAccount? get _localDraftSavedAccount {
    final saved = _accountCatalog?.accounts
        .where((entry) => entry.id == _selectedSavedAccountId)
        .firstOrNull;
    if (saved == null ||
        !saved.credentials.manual && saved.credentials.preset == null ||
        _manual != saved.credentials.manual ||
        _preset != saved.credentials.preset) {
      return null;
    }
    final form = StudioMailCredentials(
      email: _email.text,
      password: '',
      imapHost: _imapHost.text,
      smtpHost: _smtpHost.text,
      manual: _manual,
      startTls: _startTls,
      preset: _preset,
      primaryLogin: _primaryLogin.text,
      icloudFullAddressLogin: _icloudFullAddressLogin,
    ).connectionIdentity;
    return form == saved.credentials.connectionIdentity ? saved : null;
  }

  Future<void> _openLocalDrafts() async {
    final saved = _localDraftSavedAccount;
    if (saved == null ||
        _navigationReleaseRequired ||
        _draftOwnershipPending ||
        _accountNavigationPending ||
        _client != null ||
        _busy ||
        _dialogOpen ||
        _connecting ||
        _credentialPending) {
      return;
    }
    final generation = _sessionGeneration;
    final settings = _settingsRevision;
    final credentials = _credentialStoreRevision;
    final connection = saved.credentials.connectionIdentity;
    final StudioMailDraftAccount identity;
    try {
      identity = StudioMailDraftAccount(
        provider: 'imap',
        endpoint: Uri(
          scheme: connection.imapStartTls ? 'imap' : 'imaps',
          host: connection.imapHost,
          port: connection.imapPort,
        ).toString(),
        login: connection.imapLogin,
        sender: connection.sender,
      );
    } on Object {
      setState(() => _error = widget.strings.mailDraftStorageFailed);
      return;
    }
    bool current() =>
        _currentAttempt(generation) &&
        _client == null &&
        _settingsRevision == settings &&
        _credentialStoreRevision == credentials &&
        _selectedSavedAccountId == saved.id;
    setState(() {
      _busy = true;
      _dialogOpen = true;
      _error = null;
    });
    try {
      await _draftRestoreInFlight;
      await _requireReleasedDraftStores();
      if (!mounted || !current()) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StudioMailLocalDraftsDialog(
          strings: widget.strings,
          identity: identity,
          sender: connection.sender,
          isCurrent: current,
          draftStoreFactory: widget.draftStoreFactory,
        ),
      );
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.mailDraftStorageFailed);
      }
    } finally {
      if (_currentAttempt(generation)) {
        setState(() {
          _busy = false;
          _dialogOpen = false;
        });
      }
    }
  }

  void _closeMail() {
    if (!mounted || _mailCloseBlocked) return;
    if (widget.inboxPane) {
      unawaited(_closeInboxPane());
      return;
    }
    final close = widget.onClose;
    if (close != null) {
      close();
    } else {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  Future<void> _closeInboxPane() async {
    if (_busy || _dialogOpen || _connecting || _navigationOwnerPending) return;
    final generation = _sessionGeneration;
    final draft = _draft;
    setState(() => _busy = true);
    try {
      if (draft != null) {
        final store = _draftStore;
        if (store == null) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.unavailable,
          );
        }
        await store.save(draft, submissionUncertain: _submissionUncertain);
      }
    } on Object {
      if (_currentAttempt(generation)) {
        setState(() => _error = widget.strings.mailDraftSaveFailed);
      }
      return;
    } finally {
      if (_currentAttempt(generation)) setState(() => _busy = false);
    }
    if (!_currentAttempt(generation)) return;
    await _disconnectFromUi();
    await _transportClosing;
    if (mounted &&
        _sessionGeneration == generation + 1 &&
        !_mailCloseBlocked &&
        _client == null &&
        _pendingClient == null &&
        _error == null) {
      widget.onClose?.call();
    }
  }

  Iterable<_ProviderInbox> get _openInboxes => [
    ..._providerInboxes.values,
    ..._extraInboxes,
  ];

  Future<void> _restoreInboxLayout(
    StudioMailInboxLayoutStore store,
    StudioMailLocalAccountStore directory,
  ) async {
    var openedOnly = false;
    try {
      final (layout, preferred, rows) = await (
        store.load(),
        studioOrganizerDefault(StudioProductivityService.mail),
        directory.load(),
      ).wait;
      if (!mounted) return;
      final local = StudioMailAccountNavigationTarget.targetsFromRecords(rows);
      final targets = {for (final target in local) target.record.id: target};
      if (preferred != null && !targets.containsKey(preferred)) {
        final saved = await StudioMailAccountNavigationTarget.savedExchange(
          _sharedStorage,
          allowKeychainPrompt: false,
        );
        if (!mounted) return;
        for (final target in saved) {
          if (target.record.id == preferred) targets[preferred] = target;
        }
      }
      var primary = layout?.primary ?? const <String>[];
      final additional = layout?.additional ?? const <String>[];
      final desired = targets[preferred];
      if (desired == null &&
          ![...primary, ...additional].any(targets.containsKey)) {
        // Do not ask which account to open when there is only one. A single
        // IMAP account already connects through the first pane.
        for (final target in await _sharedExchangeWithin(
          const Duration(seconds: 3),
        )) {
          targets.putIfAbsent(target.record.id, () => target);
        }
        if (!mounted) return;
        final only = targets.length == 1 ? targets.values.single : null;
        if (only != null && only.provider != MailProviderKind.imap) {
          primary = [only.record.id];
          openedOnly = true;
        }
      }
      if (desired == null && primary.isEmpty && additional.isEmpty) return;
      _explicitInboxSignIn = true;
      final primaryProviders = <MailProviderKind>{};
      setState(() {
        _workspaceLocalAccounts = local;
        for (final id in primary) {
          final target = targets[id];
          if (target == null ||
              !_inboxProviders.contains(target.provider) ||
              !primaryProviders.add(target.provider)) {
            continue;
          }
          if (target.provider == MailProviderKind.imap) {
            _primaryInbox.identity = target.identity;
            _prefillNavigationTarget(target);
          } else {
            _providerInboxes[target.provider] = _ProviderInbox(
              target.provider,
              target: target,
              deferred: true,
            );
          }
        }
        for (final id in [
          ...additional,
          if (desired != null &&
              !primary.contains(preferred) &&
              !additional.contains(preferred))
            preferred!,
        ]) {
          final target = targets[id];
          if (target != null && _inboxProviders.contains(target.provider)) {
            _extraInboxes.add(
              _ProviderInbox(target.provider, target: target, deferred: true),
            );
          }
        }
        final restored = _openInboxes.where((inbox) => inbox.account != null);
        _activeInbox =
            restored
                .where(
                  (inbox) =>
                      inbox.account!.value ==
                      (desired?.record.id ?? layout?.active),
                )
                .firstOrNull ??
            restored.firstOrNull ??
            _primaryInbox;
        _activeInbox.deferred = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _inboxLayoutFailed = true;
          _explicitInboxSignIn = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _inboxLayoutLoading = false);
        // Keep this tab when a second account is added later.
        if (openedOnly) _saveInboxLayout();
        _loadInitialCredentials();
      }
    }
  }

  /// A locked or slow credential store must not keep Mail from opening.
  Future<List<StudioMailAccountNavigationTarget>> _sharedExchangeWithin(
    Duration limit,
  ) async =>
      await _sharedExchangeAccounts?.timeout(
        limit,
        onTimeout: () => const [],
      ) ??
      const [];

  void _saveInboxLayout() {
    final store = _inboxLayoutStore;
    if (store == null || _inboxLayoutLoading) return;
    final primary = [
      for (final provider in _inboxProviders)
        if (_providerInboxes[provider]?.account case final account?)
          account.value,
    ];
    final additional = [
      for (final inbox in _extraInboxes)
        if (inbox.account case final account?) account.value,
    ];
    final active = _activeInbox.account?.value;
    final available = StudioMailInboxLayout.maxAccounts - primary.length;
    final selectedIndex = active == null ? -1 : additional.indexOf(active);
    final kept = selectedIndex < available
        ? additional.take(available)
        : [...additional.take(available - 1), active!];
    final revision = ++_inboxLayoutRevision;
    unawaited(
      _writeInboxLayout(
        store,
        StudioMailInboxLayout(
          primary: primary,
          additional: kept,
          active: active,
        ),
        revision,
      ),
    );
  }

  Future<void> _writeInboxLayout(
    StudioMailInboxLayoutStore store,
    StudioMailInboxLayout layout,
    int revision,
  ) async {
    var failed = false;
    try {
      await store.save(layout);
    } on Object {
      failed = true;
    }
    if (mounted &&
        _inboxLayoutRevision == revision &&
        failed != _inboxLayoutFailed) {
      setState(() => _inboxLayoutFailed = failed);
    }
  }

  _ProviderInbox? _findInbox(MailAccountId account) =>
      _openInboxes.where((inbox) => inbox.account == account).firstOrNull;

  bool _claimInbox(_ProviderInbox inbox, StudioMailDraftAccount identity) {
    final existing = _findInbox(identity.account);
    if (!mounted || existing != null && existing != inbox) return false;
    if (inbox.account != identity.account) {
      setState(() => inbox.identity = identity);
      _saveInboxLayout();
    }
    return true;
  }

  void _selectInbox(_ProviderInbox inbox, {bool saveLayout = true}) {
    if (_activeInbox == inbox && !_unifiedInboxVisible) return;
    widget.registerNewItem?.call(null);
    setState(() {
      if (_unifiedInboxVisible) _unifiedScheduler.cancelPending();
      _unifiedInboxVisible = false;
      _activeInbox = inbox;
      inbox.deferred = false;
      _inboxActivation++;
    });
    if (saveLayout) _saveInboxLayout();
  }

  void _openInbox(
    MailProviderKind provider, {
    StudioMailAccountNavigationTarget? target,
    bool additional = false,
  }) {
    if (!_inboxProviders.contains(provider) ||
        (target != null && target.provider != provider)) {
      return;
    }
    final primary = _providerInboxes[provider];
    final existing = target == null
        ? (additional ? null : primary)
        : _findInbox(target.identity.account);
    if (existing != null) {
      _selectInbox(existing);
      return;
    }
    final inbox = _ProviderInbox(provider, target: target);
    widget.registerNewItem?.call(null);
    setState(() {
      if (primary == null) {
        _providerInboxes[provider] = inbox;
      } else {
        _extraInboxes.add(inbox);
      }
      if (_unifiedInboxVisible) _unifiedScheduler.cancelPending();
      _unifiedInboxVisible = false;
      _activeInbox = inbox;
      _inboxActivation++;
    });
    _saveInboxLayout();
  }

  void _openSavedInbox(StudioMailAccountNavigationTarget target) =>
      _openInbox(target.provider, target: target);

  Widget _providerInbox(_ProviderInbox inbox) {
    final active = !_unifiedInboxVisible && inbox == _activeInbox;
    final extra = _extraInboxes.contains(inbox);
    void close() {
      if (_activeInbox == inbox) {
        _selectInbox(
          _providerInboxes[inbox.provider] ?? _primaryInbox,
          saveLayout: false,
        );
      }
      if (extra) {
        setState(() => _extraInboxes.remove(inbox));
        _saveInboxLayout();
      }
    }

    bool claim(StudioMailDraftAccount identity) => _claimInbox(inbox, identity);
    final register = active ? widget.registerNewItem : null;
    final provider = inbox.provider;
    if (provider == MailProviderKind.imap) {
      return StudioMailDialog(
        key: ObjectKey(inbox),
        strings: widget.strings,
        registerNewItem: register,
        initialAccount: inbox.target,
        autoConnectSavedAccount: false,
        inboxPane: true,
        inboxPaneActive: active,
        unifiedInboxSource: inbox.unifiedSource,
        unifiedInboxScheduler: _unifiedScheduler,
        inboxPaneGeneration: _inboxActivation,
        workspaceKeychainRevision: _workspaceKeychainRevision,
        claimWorkspaceAccount: claim,
        openWorkspaceAccount: _openSavedInbox,
        workspaceAccountHeader: _workspaceAccountMenu,
        openWorkspaceProvider: (provider, target) =>
            _openInbox(provider, target: target),
        onClose: close,
        sharedCredentialStorage: _sharedStorage,
        openConnections: widget.openConnections,
        credentialStore: widget.credentialStore,
        credentialSettingsOpener: widget.credentialSettingsOpener,
        clientFactory: widget.clientFactory,
        messageLoaderFactory: widget.messageLoaderFactory,
        accountDiscovery: widget.accountDiscovery,
        draftStoreFactory: widget.draftStoreFactory,
        localAccountStore: _localAccounts,
        archiveWriter: widget.archiveWriter,
        archiveFolderWriter: widget.archiveFolderWriter,
        remoteImageLoaderFactory: widget.remoteImageLoaderFactory,
        jmapProviderFactory: widget.jmapProviderFactory,
        smtpFactory: widget.smtpFactory,
      );
    }
    if (provider == MailProviderKind.ews) {
      return StudioMailEwsDialog(
        key: ObjectKey(inbox),
        strings: widget.strings,
        registerNewItem: register,
        initialAccount: inbox.target,
        autoConnectSaved: inbox.target != null,
        inboxTab: true,
        closeInboxTab: extra,
        inboxActive: active,
        unifiedInboxSource: inbox.unifiedSource,
        unifiedInboxScheduler: _unifiedScheduler,
        claimWorkspaceAccount: claim,
        onClose: close,
        onAccountNavigation: _openSavedInbox,
        workspaceAccountHeader: _workspaceAccountMenu,
        sharedCredentialStorage: _sharedStorage,
        openConnections: widget.openConnections,
        draftStoreFactory: widget.draftStoreFactory,
        localAccountStore: _localAccounts,
        providerFactory: widget.ewsProviderFactory,
      );
    }
    if (provider == MailProviderKind.jmap) {
      return StudioMailEwsDialog.jmap(
        key: ObjectKey(inbox),
        strings: widget.strings,
        registerNewItem: register,
        initialAccount: inbox.target,
        autoConnectSaved: inbox.target != null,
        inboxTab: true,
        closeInboxTab: extra,
        inboxActive: active,
        unifiedInboxSource: inbox.unifiedSource,
        unifiedInboxScheduler: _unifiedScheduler,
        claimWorkspaceAccount: claim,
        onClose: close,
        onAccountNavigation: _openSavedInbox,
        workspaceAccountHeader: _workspaceAccountMenu,
        sharedCredentialStorage: _sharedStorage,
        openConnections: widget.openConnections,
        draftStoreFactory: widget.draftStoreFactory,
        localAccountStore: _localAccounts,
        jmapProviderFactory: widget.jmapProviderFactory,
      );
    }
    if (provider == MailProviderKind.pop3) {
      return StudioMailEwsDialog.pop3(
        key: ObjectKey(inbox),
        strings: widget.strings,
        registerNewItem: register,
        initialAccount: inbox.target,
        autoConnectSaved: inbox.target != null,
        inboxTab: true,
        closeInboxTab: extra,
        inboxActive: active,
        unifiedInboxSource: inbox.unifiedSource,
        unifiedInboxScheduler: _unifiedScheduler,
        claimWorkspaceAccount: claim,
        onClose: close,
        onAccountNavigation: _openSavedInbox,
        workspaceAccountHeader: _workspaceAccountMenu,
        sharedCredentialStorage: _sharedStorage,
        openConnections: widget.openConnections,
        draftStoreFactory: widget.draftStoreFactory,
        localAccountStore: _localAccounts,
        pop3ProviderFactory: widget.pop3ProviderFactory,
      );
    }
    return StudioMailEwsDialog.cloud(
      key: ObjectKey(inbox),
      strings: widget.strings,
      service: provider == MailProviderKind.gmail
          ? MailCloudService.gmail
          : MailCloudService.microsoft365,
      registerNewItem: register,
      initialAccount: inbox.target,
      inboxTab: true,
      closeInboxTab: extra,
      inboxActive: active,
      unifiedInboxSource: inbox.unifiedSource,
      unifiedInboxScheduler: _unifiedScheduler,
      claimWorkspaceAccount: claim,
      onClose: close,
      onAccountNavigation: _openSavedInbox,
      workspaceAccountHeader: _workspaceAccountMenu,
      sharedCredentialStorage: _sharedStorage,
      openConnections: widget.openConnections,
      draftStoreFactory: widget.draftStoreFactory,
      localAccountStore: _localAccounts,
      cloudAuthorizer: widget.cloudAuthorizer,
      cloudProviderFactory: widget.cloudProviderFactory,
    );
  }

  String _inboxLabel(MailProviderKind provider) => switch (provider) {
    MailProviderKind.imap => widget.strings.mailImapInboxTab,
    MailProviderKind.ews => widget.strings.mailExchangeInboxTab,
    MailProviderKind.gmail => 'Gmail',
    MailProviderKind.graph => 'Microsoft 365',
    MailProviderKind.jmap => 'JMAP',
    MailProviderKind.pop3 => 'POP3',
    _ => throw StateError('Unsupported Mail workspace inbox.'),
  };

  String _inboxKey(MailProviderKind provider) =>
      provider == MailProviderKind.ews ? 'exchange' : provider.name;

  Widget _inboxPane(_ProviderInbox inbox) {
    final active = !_unifiedInboxVisible && inbox == _activeInbox;
    return ExcludeFocus(
      key: ObjectKey(inbox),
      excluding: !active,
      child: TickerMode(
        enabled: active,
        child: inbox == _primaryInbox
            ? _accountPane(context, includeChrome: false)
            : inbox.deferred
            ? const SizedBox.shrink()
            : _providerInbox(inbox),
      ),
    );
  }

  Future<void> _refreshWorkspaceAccounts() async {
    final revision = ++_workspaceAccountsRevision;
    final directory = _localAccounts;
    setState(() {
      _workspaceAccountsLoading = true;
      _workspaceAccountsFailed = false;
    });
    // Populate the chooser from the local directory even while the selected
    // secure store is still opening or waiting for the OS.
    bool current() => mounted && revision == _workspaceAccountsRevision;
    final storage = _sharedStorage;
    await Future.wait([
      () async {
        try {
          final local = directory == null
              ? const <StudioMailAccountNavigationTarget>[]
              : StudioMailAccountNavigationTarget.targetsFromRecords(
                  await directory.load(),
                );
          if (current()) setState(() => _workspaceLocalAccounts = local);
        } on Object {
          if (current()) setState(() => _workspaceAccountsFailed = true);
        }
      }(),
      () async {
        final saved =
            await StudioMailAccountNavigationTarget.savedExchangeStatus(
              storage,
              allowKeychainPrompt: false,
            );
        if (!current() || !identical(storage, _sharedStorage)) return;
        setState(() {
          _workspaceSharedAccounts = saved.accounts;
          _workspaceSavedSignInsUnavailable = saved.unavailable;
        });
      }(),
    ]);
    if (current()) setState(() => _workspaceAccountsLoading = false);
  }

  Future<void> _unlockWorkspaceAccounts() async {
    if (_unlockingWorkspaceAccounts || _credentialPending) return;
    final storage = _sharedStorage;
    if (storage == null) return;
    setState(() => _unlockingWorkspaceAccounts = true);
    try {
      await storage.loadSelection();
      if (!mounted) return;
      final revision = storage.revision;
      if (storage.mode == StudioCredentialMode.encryptedVault &&
          !storage.vaultUnlocked) {
        final outcome = await unlockStudioCredentialVault(
          context,
          manager: storage,
          strings: widget.strings,
        );
        if (outcome == StudioVaultUnlockOutcome.cancelled) return;
      }
      SecureStorage selected;
      try {
        selected = await storage.storage;
      } on PlatformException catch (error) {
        final path = storage.customPath;
        if (!mounted ||
            revision != storage.revision ||
            error.code != 'custom_keychain_access_required' ||
            path == null) {
          rethrow;
        }
        if (!await MacOsCustomKeychainStorage.restoreKeychainAccess(path) ||
            !mounted ||
            revision != storage.revision) {
          return;
        }
        selected = await storage.storage;
      }
      if (!mounted || revision != storage.revision) return;
      if (selected is MacOsCustomKeychainStorage) await selected.unlock();
      if (!mounted || revision != storage.revision) return;
      if (_client == null) await _loadCredentials();
      if (!mounted) return;
      // Refresh each account pane's connected/available Exchange list.
      setState(() => _workspaceKeychainRevision++);
      studioProductivityAccountChanges.value++;
      await _refreshWorkspaceAccounts();
    } on Object {
      if (mounted) setState(() => _workspaceSavedSignInsUnavailable = true);
    } finally {
      if (mounted) setState(() => _unlockingWorkspaceAccounts = false);
    }
  }

  Widget _workspaceAccountMenu(String fallback) {
    final active = _activeInbox;
    final strings = widget.strings;
    final open = _openInboxes
        .where((inbox) => inbox.account != null || inbox != _primaryInbox)
        .toList(growable: false);
    final openIds = {for (final inbox in open) inbox.account};
    final otherAccounts = {
      for (final target in _workspaceLocalAccounts)
        target.identity.account: target,
      for (final target in _workspaceSharedAccounts)
        target.identity.account: target,
    }.values.where((target) => !openIds.contains(target.identity.account));
    final senderCounts = <String, int>{};
    for (final sender in [
      for (final inbox in open) ?inbox.sender,
      for (final target in otherAccounts) target.identity.sender,
    ]) {
      senderCounts.update(sender, (count) => count + 1, ifAbsent: () => 1);
    }
    // A menu is as wide as its longest line, also where the window is narrower.
    final room = min(376.0, MediaQuery.sizeOf(context).width - 32);
    Widget message(String text) => Padding(
      padding: const EdgeInsets.all(8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: room),
        child: Text(text),
      ),
    );
    Widget accountLabel(String sender, String label, String provider) =>
        Tooltip(
          message: provider,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room - 60),
            child: Text(
              (senderCounts[sender] ?? 0) > 1 ? '$label · $provider' : label,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );

    return MenuAnchor(
      style: const MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(400, 460)),
      ),
      onOpen: () => unawaited(_refreshWorkspaceAccounts()),
      menuChildren: [
        MenuItemButton(
          key: const ValueKey('studio-mail-unified-inbox-menu'),
          leadingIcon: Icon(
            _unifiedInboxVisible ? Icons.check : Icons.all_inbox_outlined,
          ),
          onPressed: () {
            if (_unifiedInboxVisible) return;
            widget.registerNewItem?.call(null);
            setState(() {
              _unifiedInboxOpened = _unifiedInboxVisible = true;
              _inboxActivation++;
            });
            // Trigger concurrent multi-account sync across all open tabs and
            // any background coordinator accounts without blocking the UI.
            final coord =
                widget.multiAccountCoordinator ??
                StudioBackgroundSyncService.instance.coordinator;
            unawaited(coord.syncAll().then((_) => coord.startPushWatchers()));
            for (final inbox in _openInboxes) {
              _unifiedScheduler.schedule(inbox.unifiedSource);
            }
          },
          child: Text(studioMailUnifiedInboxTitle(strings)),
        ),
        for (final inbox in open)
          MenuItemButton(
            key: inbox.account == null
                ? ObjectKey(inbox)
                : ValueKey('studio-mail-${inbox.account!.value}-inbox-account'),
            leadingIcon: Icon(
              !_unifiedInboxVisible && inbox == active
                  ? Icons.check
                  : Icons.mail_outline,
            ),
            onPressed: () => _selectInbox(inbox),
            child: accountLabel(
              inbox.sender ?? '',
              inbox.sender ?? _inboxLabel(inbox.provider),
              _inboxLabel(inbox.provider),
            ),
          ),
        for (final target in otherAccounts)
          MenuItemButton(
            key: ValueKey(
              'studio-mail-${target.identity.account.value}-inbox-account',
            ),
            leadingIcon: const Icon(Icons.mail_outline),
            onPressed: () => _openSavedInbox(target),
            child: accountLabel(
              target.identity.sender,
              target.choiceLabel,
              target.providerLabel(strings),
            ),
          ),
        if (_workspaceAccountsLoading)
          const Padding(
            padding: EdgeInsets.all(8),
            child: LinearProgressIndicator(),
          ),
        if (_workspaceAccountsFailed || _inboxLayoutFailed)
          message(
            _workspaceAccountsFailed
                ? strings.mailAccountNavigationFailed
                : strings.mailInboxLayoutFailed,
          ),
        if (_workspaceSavedSignInsUnavailable)
          message(strings.mailSavedSignInsUnavailable),
        if (_sharedStorage?.mode == StudioCredentialMode.customKeychain ||
            _sharedStorage?.mode == StudioCredentialMode.encryptedVault)
          MenuItemButton(
            key: const ValueKey('studio-mail-unlock-saved-sign-ins'),
            leadingIcon: const Icon(Icons.lock_open_outlined),
            onPressed: _unlockingWorkspaceAccounts || _credentialPending
                ? null
                : _unlockWorkspaceAccounts,
            child: Text(strings.mailUnlockSavedSignIns),
          ),
        SubmenuButton(
          key: const ValueKey('studio-mail-add-inbox-account'),
          leadingIcon: const Icon(Icons.add),
          menuChildren: [
            for (final provider in _inboxProviders)
              MenuItemButton(
                key: ValueKey('studio-mail-add-${_inboxKey(provider)}-inbox'),
                onPressed: () => _openInbox(provider, additional: true),
                child: Text(_inboxLabel(provider)),
              ),
          ],
          child: Text(strings.mailAddInboxAccount),
        ),
      ],
      builder: (context, menu, _) => TextButton(
        key: const ValueKey('studio-mail-account-menu'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        style: TextButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _unifiedInboxVisible
                    ? studioMailUnifiedInboxTitle(strings)
                    : active.sender ??
                          (fallback.isEmpty
                              ? strings.mailChooseInboxAccount
                              : fallback),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  Future<List<StudioMailUnifiedInboxEntry>>
  _loadOfflineUnifiedAccounts() async {
    final directory = _localAccounts;
    if (directory == null) return const [];
    final records = await directory.load();
    final targets = StudioMailAccountNavigationTarget.targetsFromRecords(
      records,
    );
    final open =
        widget.draftStoreFactory ??
        (StudioMailDraftAccount account) =>
            openStudioMailDraftStore(account, existingOnly: true);
    return [
      for (final target in targets)
        (
          fallback: target.choiceLabel,
          openAccount: () => _openSavedInbox(target),
          source: StudioMailUnifiedInboxSource.offline(
            account: target.identity.account,
            label: target.choiceLabel,
            loadPage: (cursor, limit) async {
              try {
                return await _offlineUnifiedCache.read(
                  target.record,
                  directory: directory,
                  openStore: open,
                  action: (store) async {
                    if (store is! StudioMailSavedInboxStore ||
                        store is! StudioMailSavedFolderHeaderStore) {
                      return const MailSavedFolderHeaderPage([], null);
                    }
                    final inbox = await (store as StudioMailSavedInboxStore)
                        .savedInbox();
                    if (inbox == null) {
                      return const MailSavedFolderHeaderPage([], null);
                    }
                    return (store as StudioMailSavedFolderHeaderStore)
                        .listSavedFolderHeaders(
                          inbox,
                          cursor: cursor,
                          limit: limit,
                        );
                  },
                );
              } on StudioMailDraftStoreException catch (error) {
                if (error.code != MailProblemCode.unavailable) rethrow;
                return const MailSavedFolderHeaderPage([], null);
              }
            },
            readMessage: (header) => _offlineUnifiedCache.read(
              target.record,
              directory: directory,
              openStore: open,
              action: (store) => store.loadMessage(header),
            ),
          ),
        ),
    ];
  }

  Future<void> _openUnifiedSourceMessage(StudioMailUnifiedInboxRow row) async {
    if (!mounted || !_unifiedInboxVisible) return;
    final inbox = _openInboxes
        .where((inbox) => identical(inbox.unifiedSource, row.source))
        .singleOrNull;
    if (inbox == null || inbox.deferred) return;
    _selectInbox(inbox);
    final activation = _inboxActivation;
    await WidgetsBinding.instance.endOfFrame;
    await row.source.openInAccount(
      row,
      () =>
          mounted &&
          widget.inboxPaneActive &&
          !_unifiedInboxVisible &&
          identical(_activeInbox, inbox) &&
          _inboxActivation == activation,
    );
  }

  Widget _inboxWorkspace(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    body: Column(
      children: [
        if (widget.chromeBuilder != null)
          widget.chromeBuilder!(context)
        else if (Theme.of(context).platform == TargetPlatform.macOS)
          const SizedBox(height: 32),
        Expanded(
          child: _inboxLayoutLoading
              ? Column(
                  children: [
                    ExcludeFocus(
                      child: IgnorePointer(child: _mailChrome(context)),
                    ),
                    LinearProgressIndicator(
                      semanticsLabel: widget.strings.mailRestoringInboxLayout,
                    ),
                  ],
                )
              : IndexedStack(
                  index: _unifiedInboxVisible
                      ? 0
                      : 1 + _openInboxes.toList().indexOf(_activeInbox),
                  children: [
                    ExcludeFocus(
                      excluding: !_unifiedInboxVisible,
                      child: TickerMode(
                        enabled: _unifiedInboxVisible,
                        child: _unifiedInboxOpened
                            ? StudioMailUnifiedInbox(
                                active:
                                    widget.inboxPaneActive &&
                                    _unifiedInboxVisible,
                                scheduler: _unifiedScheduler,
                                openSourceMessage: _openUnifiedSourceMessage,
                                strings: widget.strings,
                                accountMenu: _workspaceAccountMenu(''),
                                loadOfflineAccounts: _localAccounts == null
                                    ? null
                                    : _loadOfflineUnifiedAccounts,
                                accounts: [
                                  for (final inbox in _openInboxes)
                                    if (!inbox.deferred)
                                      (
                                        source: inbox.unifiedSource,
                                        fallback:
                                            inbox.sender ??
                                            _inboxLabel(inbox.provider),
                                        openAccount: () => _selectInbox(inbox),
                                      ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                    for (final inbox in _openInboxes) _inboxPane(inbox),
                  ],
                ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_inboxTabs) return _inboxWorkspace(context);
    if (_embeddedExchange case final exchange?) {
      return Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: Column(
          children: [
            widget.chromeBuilder!(context),
            Expanded(child: exchange),
          ],
        ),
      );
    }
    return _accountPane(context, includeChrome: !widget.inboxPane);
  }

  Widget _accountPane(BuildContext context, {required bool includeChrome}) {
    if (_imapPaneActive) {
      widget.registerNewItem?.call(
        _client != null && !_busy && !_accountNavigationPending
            ? _compose
            : null,
      );
    }
    return AbsorbPointer(
      absorbing: _accountNavigationPending,
      child: ExcludeFocus(
        excluding: _accountNavigationPending,
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: Column(
            children: [
              if (includeChrome)
                if (widget.chromeBuilder != null)
                  widget.chromeBuilder!(context)
                else if (Theme.of(context).platform == TargetPlatform.macOS)
                  const SizedBox(height: 32),
              _mailChrome(context),
              if (_navigationReleaseRequired)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      Text(widget.strings.mailAccountNavigationReleaseHelp),
                      OutlinedButton.icon(
                        key: const ValueKey('studio-mail-navigation-release'),
                        onPressed:
                            _accountNavigationPending || _draftOwnershipPending
                            ? null
                            : _retryNavigationRelease,
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          widget.strings.mailAccountNavigationRelease,
                        ),
                      ),
                    ],
                  ),
                ),
              if (_accountNavigationPending) const LinearProgressIndicator(),
              Expanded(
                child: RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (context, constraints) => IndexedStack(
                      index: _showSavedMessages ? 1 : 0,
                      children: <Widget>[
                        _accountView(
                          context,
                          compact: constraints.maxWidth < 800,
                        ),
                        if (_savedMessagesVisited)
                          StudioSavedMailView(
                            strings: widget.strings,
                            onClose: _closeMail,
                            onAccounts: () =>
                                setState(() => _showSavedMessages = false),
                          )
                        else
                          const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _hasCredentialSettings =>
      widget.credentialStore == null || widget.credentialSettingsOpener != null;

  bool get _vaultUnlockAvailable =>
      widget.credentialStore == null &&
      StudioCredentialStorage.instance.mode ==
          StudioCredentialMode.encryptedVault;

  bool get _canChangeCredentialStorage =>
      _hasCredentialSettings &&
      !_credentialPending &&
      !_credentialSettingsOpen &&
      !_connecting &&
      !_busy &&
      !_dialogOpen &&
      !_accountNavigationPending;

  void _credentialStorageChanged() {
    if (!mounted) return;
    _credentialStoreRevision++;
    if (_credentialSettingsOpen) {
      _credentialStoreChangePending = true;
      return;
    }
    unawaited(_reloadSelectedCredentialStore());
  }

  Future<void> _reloadSelectedCredentialStore() async {
    if (!mounted) return;
    _credentialGeneration++;
    setState(() {
      _credentialPending = false;
      _accountCatalog = null;
      _selectedSavedAccountId = null;
      _hasSavedCredentials = false;
      if (_client == null) {
        // An empty or unavailable newly selected store must never leave the
        // previous store's password or Forget target in the account form.
        _clearAccountSettings();
      }
      _credentialError = _client != null && _lastCredentialSnapshot != null
          ? widget.strings.productivity(
              'Save this connected account to the selected credential store.',
            )
          : null;
    });
    await _loadCredentials();
  }

  void _scheduleVaultUnlockPrompt() {
    if (!mounted || !_imapPaneActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _imapPaneActive) unawaited(_promptVaultUnlock());
    });
  }

  /// Unlocks the selected encrypted vault after the password-protected catalog
  /// could not be read. The selection is never changed and no fallback store is
  /// used; cancelling leaves the explicit manual-account path available.
  Future<void> _promptVaultUnlock() async {
    if (!mounted ||
        _vaultUnlockPromptOpen ||
        _dialogOpen ||
        _credentialPending ||
        _connecting ||
        _busy ||
        _client != null ||
        widget.credentialStore != null) {
      return;
    }
    final manager = StudioCredentialStorage.instance;
    try {
      await manager.loadSelection();
    } on Object {
      return;
    }
    if (!mounted || manager.mode != StudioCredentialMode.encryptedVault) {
      return;
    }
    final bool exists;
    try {
      exists = await manager.vaultExists();
    } on Object {
      return;
    }
    if (!exists || !mounted) return;
    // If another path already unlocked the vault, the load failure is not a
    // lock problem. Do not retry in a loop or ask for the password.
    try {
      await manager.storage;
      return;
    } on Object {
      // Locked, as expected. Continue with the prompt.
    }
    if (!mounted || !_imapPaneActive || _dialogOpen || _credentialPending) {
      return;
    }
    _vaultUnlockPromptOpen = true;
    setState(() => _dialogOpen = true);
    var outcome = StudioVaultUnlockOutcome.cancelled;
    try {
      // Touch ID first when turned on; the master password otherwise.
      outcome = await unlockStudioCredentialVault(
        context,
        manager: manager,
        strings: widget.strings,
      );
    } finally {
      _vaultUnlockPromptOpen = false;
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (outcome == StudioVaultUnlockOutcome.cancelled || !mounted) return;
    await _loadCredentials();
    if (mounted &&
        outcome == StudioVaultUnlockOutcome.unlockedTouchIdNotEnabled) {
      setState(
        () => _credentialError = manager.biometricCleanupPending
            ? widget.strings.vaultTouchIdCleanupPending
            : widget.strings.vaultTouchIdEnableFailed,
      );
    }
  }

  Future<void> _openCredentialStorage() async {
    if (!_canChangeCredentialStorage) return;
    setState(() {
      _credentialSettingsOpen = true;
      _dialogOpen = true;
    });
    var changed = false;
    try {
      final open =
          widget.credentialSettingsOpener ??
          (context) =>
              showStudioCredentialSettings(context, strings: widget.strings);
      changed = await open(context);
    } on Object {
      if (mounted) {
        setState(
          () => _credentialError = widget.strings.mailAccountsLoadFailed,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _credentialSettingsOpen = false;
          _dialogOpen = false;
        });
      }
    }
    if (!mounted || !changed && !_credentialStoreChangePending) return;
    _credentialStoreChangePending = false;
    await _reloadSelectedCredentialStore();
  }

  Future<void> _exportLoadedMail() {
    final generation = _mailboxGeneration;
    final session = _sessionGeneration;
    return exportStudioProductivityView(
      context,
      kind: ProductivityKind.mail,
      scope: 'the loaded headers in this mailbox view',
      translate: widget.strings.productivity,
      isCurrent: () =>
          mounted &&
          generation == _mailboxGeneration &&
          session == _sessionGeneration,
      rows: _mailDisplayRows(),
    );
  }

  Iterable<Map<String, Object>> _mailDisplayRows() {
    final messages = _unreadOnly
        ? _messages.where((message) => _observedRead(message) == false)
        : _messages;
    return messages.map(
      (message) => {
        'subject': message.decodeSubject() ?? '',
        if (message.decodeDate() case final date?)
          'date': date.toUtc().toIso8601String(),
        if (_observedRead(message) case final read?) 'unread': !read,
      },
    );
  }

  Object? _liveScope() =>
      !_imapPaneActive || _mailbox == null || _client == null
      ? null
      : (
          _sessionGeneration,
          _mailbox!.path,
          _unreadOnly,
          _inboxActivation,
          widget.inboxPaneGeneration,
          StudioCredentialStorage.instance.revision,
        );

  ProductivityMailSelection? _captureMcpMailbox() {
    final loader = _messageLoader;
    final mailbox = _mailbox;
    final scope = _liveScope();
    if (loader is! NativeStudioMailMessageLoader ||
        mailbox == null ||
        scope == null ||
        _busy) {
      return null;
    }
    final captured = <(mail.MimeMessage, MailHeaderRecord)>[];
    for (final header
        in (_unreadOnly
                ? _messages.where((message) => _observedRead(message) == false)
                : _messages)
            .take(ProductivitySnapshot.maxRows)) {
      try {
        captured.add((header, loader.observedHeader(mailbox, header)));
      } on StudioMailMessageLoadException {
        // A cached or stale header cannot be used as an approved UID handle.
      }
    }
    return ProductivityMailSelection(
      captured.map((entry) => entry.$2.envelope.subject),
      (index, current) async {
        bool allowed() =>
            current() &&
            mounted &&
            !_busy &&
            identical(_messageLoader, loader) &&
            scope == _liveScope();
        if (!allowed()) return null;
        final (header, approved) = captured[index];
        try {
          if (loader.observedHeader(mailbox, header).remote !=
              approved.remote) {
            return null;
          }
          final result = await loader.fetchMessage(
            mailbox,
            header,
            readBudget: const MailReadBudget(maxRawBytes: 2 * 1024 * 1024),
          );
          final text = result.body.plainText;
          if (!allowed() ||
              result.remoteIdentity != approved.remote ||
              text == null) {
            return null;
          }
          return ProductivityMailText(
            subject: result.envelope.subject,
            text: text,
          );
        } on StudioMailMessageLoadException {
          return null;
        }
      },
    );
  }

  ProductivityFolderBrowser? _captureMcpFolder(bool allowText) {
    final loader = _messageLoader;
    final mailbox = _mailbox;
    final scope = _liveScope();
    if (loader is! NativeStudioMailMessageLoader ||
        mailbox == null ||
        scope == null ||
        _unreadOnly ||
        _busy) {
      return null;
    }
    final frozen = mailbox.copyWith();
    return studioMcpMailFolder(
      mailbox: MailMailboxId(frozen.path, account: loader.account),
      allowText: allowText,
      isScoped: () =>
          mounted &&
          !_busy &&
          identical(_messageLoader, loader) &&
          scope == _liveScope() &&
          frozen.uidValidity == _mailbox?.uidValidity,
      load: (after) => loader.browseMcpFolder(
        frozen,
        after: after,
        limit: ProductivityFolderBrowser.pageSize,
      ),
      read: (identity, current) async {
        if (!current() || identity is! MailImapIdentity) return null;
        final message = await loader.fetchMcpMessage(frozen, identity);
        final text = message.body.plainText;
        return current() && text != null
            ? ProductivityMailText(
                subject: message.envelope.subject,
                text: text,
              )
            : null;
      },
    );
  }

  ProductivityActions _captureMailActions() {
    final client = _client;
    final account = _account;
    final scope = _liveScope();
    final generation = _sessionGeneration;
    final mailboxGeneration = _mailboxGeneration;
    final selected = _selected;
    final mailbox = _messageMailbox;
    final loader = _messageLoader;
    final owner = _draftStore;
    final actions = <ProductivityAction>[];
    if (client != null &&
        account != null &&
        owner is StudioMailOutboxStore &&
        owner is StudioMailDraftCatalog &&
        !_submissionUncertain &&
        _draft == null) {
      final outbox = owner as StudioMailOutboxStore;
      final catalog = owner as StudioMailDraftCatalog;
      actions.add(
        studioMcpSendAction(
          strings: widget.strings,
          sender: account.email,
          send: (draft, current) async {
            bool allowed() =>
                current() &&
                mounted &&
                scope == _liveScope() &&
                _currentSession(client, generation) &&
                identical(owner, _draftStore);
            if (!allowed() ||
                _draft != null ||
                _submissionUncertain ||
                _busy ||
                _dialogOpen) {
              return null;
            }
            setState(() => _busy = true);
            final StudioMailStoredDraft created;
            try {
              created = await catalog.createDraft(draft);
              if (!allowed()) return null;
              setState(() => _draft = created.draft);
            } finally {
              if (_currentSession(client, generation)) {
                setState(() => _busy = false);
              }
            }
            return _sendThroughOutbox(
              created.draft,
              outbox,
              client,
              account,
              generation,
              allowDispatch: allowed,
            );
          },
        ),
      );
    }
    if (selected != null &&
        mailbox != null &&
        loader is StudioMailMailboxRecords &&
        loader is StudioMailMembershipActions &&
        !selected.isDeleted) {
      MailRemoteIdentity? identity;
      try {
        identity = (loader as StudioMailMailboxRecords)
            .observedHeader(mailbox, selected)
            .remote;
      } on StudioMailMessageLoadException {
        // No exact observed UID means there is no action to approve.
      }
      if (identity != null) {
        final observed = identity;
        final subject = selected.decodeSubject() ?? '';
        actions.add(
          ProductivityAction(
            label: 'Mark the open message deleted',
            destination: mailbox.path,
            subject: subject,
            fields: const {},
            prepare: (_) => ProductivityActionPlan(
              label: widget.strings.productivity(
                'Approve marking message deleted',
              ),
              destination: mailbox.path,
              subject: subject,
              details: widget.strings.productivity(
                'Sets the IMAP Deleted flag.',
              ),
              execute: (current) async {
                if (!current() ||
                    scope != _liveScope() ||
                    mailboxGeneration != _mailboxGeneration ||
                    !identical(_selected, selected) ||
                    !identical(_messageLoader, loader) ||
                    (loader as StudioMailMailboxRecords)
                            .observedHeader(mailbox, selected)
                            .remote !=
                        observed) {
                  return ProductivityApprovalOutcome.rejected;
                }
                final before = _bulkReport;
                await _changeCommands(
                  MailBulkFlagAction.delete,
                  [_messageKey(selected)],
                  mailboxGeneration: mailboxGeneration,
                  membershipConfirmed: true,
                );
                return studioMcpDeleteOutcome(_bulkReport, before, observed);
              },
            ),
          ),
        );
      }
    }
    return ProductivityActions(actions);
  }

  Widget _mailChrome(BuildContext context) {
    final liveScope = _liveScope();
    final theme = Theme.of(context);
    final Color foreground = theme.colorScheme.onSurface;
    Widget command({
      Key? key,
      required IconData icon,
      required String tooltip,
      VoidCallback? onPressed,
      bool selected = false,
    }) => IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 38, height: 38),
      iconSize: 19,
      icon: Icon(
        icon,
        color: onPressed == null
            ? theme.disabledColor
            : selected
            ? theme.colorScheme.primary
            : foreground,
      ),
    );
    Widget imagesCommand() => command(
      key: const ValueKey('studio-mail-show-images'),
      icon: _remoteImagesLoading ? Icons.hourglass_top : Icons.image_outlined,
      tooltip: StudioMailReaderLabels(
        widget.strings.language,
      ).loadAllExternalImages,
      onPressed:
          _reader == null ||
              _remoteImagesLoading ||
              _reader!.presentation.remoteImageUrls.isEmpty
          ? null
          : _loadRemoteImages,
    );
    final groups = <StudioRibbonGroup>[
      StudioRibbonGroup(
        id: 'compose',
        title: widget.strings.compose,
        children: <Widget>[
          TextButton.icon(
            key: const ValueKey('studio-mail-compose'),
            onPressed: _client == null || _busy ? null : _compose,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(widget.strings.compose),
          ),
          if (_draft != null)
            command(
              icon: Icons.delete_outline,
              tooltip: widget.strings.mailDiscardDraft,
              onPressed: _busy || _dialogOpen ? null : _discardDraft,
            ),
        ],
      ),
      StudioRibbonGroup(
        id: 'mailbox',
        title: widget.strings.mailMailboxGroup,
        children: <Widget>[
          command(
            icon: Icons.refresh,
            tooltip: widget.strings.refresh,
            onPressed: _client != null && !_busy && _mailbox != null
                ? _refreshMailbox
                : null,
          ),
          command(
            key: const ValueKey('studio-mail-open-drafts'),
            icon: Icons.drafts_outlined,
            tooltip: widget.strings.mailDrafts,
            onPressed: _client == null || _busy || _dialogOpen
                ? null
                : _openDrafts,
          ),
          command(
            key: const ValueKey('studio-mail-open-outbox'),
            icon: Icons.outbox_outlined,
            tooltip: widget.strings.mailOutbox,
            onPressed: _client == null || _busy || _dialogOpen
                ? null
                : _openOutbox,
          ),
          command(
            key: const ValueKey('studio-mail-imap-sieve-rules'),
            icon: Icons.rule_outlined,
            tooltip: widget.strings.productivity('Server Rules (ManageSieve)'),
            onPressed:
                _client == null || _account == null || _busy || _dialogOpen
                ? null
                : _openSieveRules,
          ),
          command(
            key: const ValueKey('studio-mail-imap-crypto-keyring'),
            icon: Icons.vpn_key_outlined,
            tooltip: widget.strings.productivity(
              'Encryption Keys (S/MIME & OpenPGP)',
            ),
            onPressed: _busy || _dialogOpen ? null : _openCryptoKeyring,
          ),
          if (widget.openConnections != null &&
              !_inboxTabs &&
              !widget.inboxPane)
            command(
              key: const ValueKey('studio-mail-connections'),
              icon: Icons.settings_outlined,
              tooltip: widget.strings.productivity('Connections'),
              onPressed: _dialogOpen || _accountNavigationPending
                  ? null
                  : widget.openConnections,
            ),
          if (_localAccounts != null && !_inboxTabs && !widget.inboxPane)
            command(
              key: const ValueKey('studio-mail-navigate-account'),
              icon: Icons.manage_accounts_outlined,
              tooltip: widget.strings.mailAccountNavigationTitle,
              onPressed:
                  _busy ||
                      _dialogOpen ||
                      _connecting ||
                      _credentialPending ||
                      _navigationReleaseRequired ||
                      _accountNavigationPending
                  ? null
                  : _openAccountNavigation,
            ),
          if (_messageLoader is StudioMailMailboxSynchronizer &&
              _draftStore is StudioMailMailboxStoreOwner)
            command(
              key: const ValueKey('studio-mail-open-sync'),
              icon: Icons.sync,
              tooltip: widget.strings.mailSync,
              onPressed: _busy || _dialogOpen || _mailbox == null
                  ? null
                  : _openSynchronization,
            ),
          command(
            icon: Icons.file_download_outlined,
            tooltip: widget.strings.productivity(studioProductivityExportLabel),
            onPressed:
                _busy || _dialogOpen || _mailbox == null || _messages.isEmpty
                ? null
                : _exportLoadedMail,
          ),
          StudioLiveProductivityButton(
            kind: ProductivityKind.mail,
            scope: widget.strings.filled('loaded headers in {}', [
              _mailbox?.path ??
                  widget.strings.productivity('the current mailbox'),
            ]),
            scopeKey: liveScope,
            scopeIsCurrent: () => mounted && liveScope == _liveScope(),
            readRows: () {
              if (_busy) throw StateError('Mailbox is unavailable');
              return _mailDisplayRows();
            },
            reviewProposal: (proposal, current) async {
              if (current()) {
                await _openComposer(
                  StudioMailDraft(
                    to: '',
                    subject: proposal.title,
                    body: proposal.text,
                  ),
                );
              }
            },
            openedMail: () => _reader?.result.message,
            captureMailSelection: _captureMcpMailbox,
            captureActions: _captureMailActions,
            captureFolder:
                !_unreadOnly && _messageLoader is NativeStudioMailMessageLoader
                ? _captureMcpFolder
                : null,
            enabled: !_busy && !_dialogOpen,
          ),
          _folderArchiveButton(),
          if (_pollInboxMailbox != null)
            command(
              key: const ValueKey('studio-mail-account-settings'),
              icon: Icons.manage_history_outlined,
              tooltip: widget.strings.productivity('Inbox polling'),
              onPressed: _dialogOpen ? null : _openMailAccountSettings,
            ),
          if (_draftStore is StudioMailArchiveSettingsStore &&
              _messageLoader is StudioMailMailboxRecords &&
              _membershipCapabilities.supports(MailCapability.move))
            command(
              key: const ValueKey('studio-mail-archive-settings'),
              icon: Icons.archive_outlined,
              tooltip: widget.strings.mailArchiveSettingsTitle,
              onPressed: _archiveDestinationAction(),
            ),
          if (_mailboxCapture?.store is StudioMailRuleStore &&
              _mailboxCapture?.store is StudioMailCachedHeaderSearchStore &&
              _mailboxCapture?.store is StudioMailTagStore)
            command(
              key: const ValueKey('studio-mail-open-rules'),
              icon: Icons.rule_outlined,
              tooltip: widget.strings.mailRules,
              onPressed: _busy || _dialogOpen ? null : _openRules,
            ),
          if (_draftStore is StudioMailFlagJournalOwner)
            command(
              key: const ValueKey('studio-mail-open-activity'),
              icon: Icons.history,
              tooltip: widget.strings.mailActivity,
              onPressed: _busy || _dialogOpen ? null : _openFlagHistory,
            ),
          if (_accountCatalogStore != null && !_inboxTabs && !widget.inboxPane)
            command(
              key: const ValueKey('studio-mail-switch-account'),
              icon: Icons.switch_account_outlined,
              tooltip: widget.strings.mailSwitchAccount,
              onPressed: _busy || _dialogOpen || _credentialPending
                  ? null
                  : _switchAccount,
            ),
          command(
            icon: Icons.logout,
            tooltip: widget.strings.disconnect,
            onPressed:
                _client == null ||
                    _accountNavigationPending ||
                    _navigationOwnerPending
                ? null
                : _disconnectFromUi,
          ),
        ],
      ),
      StudioRibbonGroup(
        id: 'view',
        title: widget.strings.mailViewGroup,
        children: <Widget>[
          if (_reader case final reader?)
            ListenableBuilder(
              listenable: reader,
              builder: (context, child) => imagesCommand(),
            )
          else
            imagesCommand(),
          if (_mailboxCapture?.store is StudioMailIndexedSearchStore)
            command(
              key: const ValueKey('studio-mail-open-indexed-search'),
              icon: Icons.find_in_page_outlined,
              tooltip: widget.strings.mailIndexedSearch,
              onPressed: _busy || _dialogOpen || _mailbox == null
                  ? null
                  : _openIndexedSearch,
            ),
          command(
            key: const ValueKey('studio-mail-server-search'),
            icon: Icons.manage_search,
            tooltip: widget.strings.mailServerSearch,
            onPressed:
                _client == null ||
                    _messageMailbox == null ||
                    _busy ||
                    _dialogOpen
                ? null
                : _openServerSearch,
          ),
          command(
            key: const ValueKey('studio-mail-saved-messages'),
            icon: Icons.folder_open_outlined,
            tooltip: widget.strings.savedMessages,
            selected: _showSavedMessages,
            onPressed: _busy || _connecting
                ? null
                : () => setState(() {
                    _savedMessagesVisited = true;
                    _showSavedMessages = true;
                  }),
          ),
          if (_hasCredentialSettings)
            command(
              key: const ValueKey('studio-mail-credential-storage'),
              icon: Icons.key,
              tooltip: widget.strings.productivity('Credential storage'),
              onPressed: _canChangeCredentialStorage
                  ? _openCredentialStorage
                  : null,
            ),
          // The saved-message view brings its own Close (it is shared with
          // browser Studio); offering a second one here duplicates the action.
          if (!_showSavedMessages)
            command(
              icon: Icons.close,
              key: widget.inboxPane
                  ? const ValueKey('studio-mail-close-inbox-tab')
                  : null,
              tooltip: widget.inboxPane
                  ? widget.strings.mailCloseInboxTab
                  : widget.strings.close,
              onPressed: _mailCloseBlocked ? null : _closeMail,
            ),
        ],
      ),
    ];
    return StudioRibbon(
      compact: true,
      showCommandLabels: false,
      previousTooltip: widget.strings.productivity('Previous commands'),
      nextTooltip: widget.strings.productivity('More commands'),
      allTooltip: widget.strings.productivity('All commands'),
      showDividers: false,
      groups: groups,
    );
  }

  Widget _accountView(BuildContext context, {required bool compact}) {
    // Catalog selection, saving and forgetting retain the editable setup form.
    // Automatic restoration owns the progress screen only while loading or
    // connecting the saved account.
    if (_client == null &&
        _accountCatalogStore != null &&
        _autoConnectEnabled &&
        (_accountCatalog == null && _credentialPending ||
            _hasSavedCredentials &&
                (_autoConnectTicket != null || _connecting))) {
      return _restoringAccount(context);
    }
    return _client == null
        ? _accountSetup(context)
        : _inbox(context, compact: compact);
  }

  Widget _restoringAccount(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(
          _email.text.trim().isEmpty
              ? widget.strings.productivity('Connecting to your saved account…')
              : widget.strings.filled('Connecting to {}…', [
                  _email.text.trim(),
                ]),
          key: const ValueKey('studio-mail-restoring-account'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          widget.strings.productivity(
            'Your Mail workspace is kept open while you work in other apps.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _accountSetup(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (_workspaceHeader case final header?)
                  header(_navigationTarget?.identity.sender ?? ''),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.mail_outline,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            widget.strings.mailTitle,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.strings.mailSetupHelp,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (_navigationTarget case final target?) ...[
                  Text(
                    target.identity.sender,
                    key: const ValueKey('studio-mail-navigation-target'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(target.description),
                  const SizedBox(height: 8),
                  Text(widget.strings.mailAccountNavigationReconnectHelp),
                  if (_notice ==
                          widget
                              .strings
                              .mailAccountNavigationRouteUnavailable &&
                      _error != _notice)
                    Text(
                      _notice!,
                      key: const ValueKey(
                        'studio-mail-navigation-route-choice',
                      ),
                    ),
                  TextButton(
                    key: const ValueKey('studio-mail-navigation-clear-target'),
                    onPressed: _connecting || _busy || _credentialPending
                        ? null
                        : _newAccount,
                    child: Text(widget.strings.mailNewAccount),
                  ),
                  const Divider(height: 24),
                ],
                if (_accountCatalogStore != null) ...[
                  _rememberedAccounts(context),
                  if (_localDraftSavedAccount != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton.icon(
                        key: const ValueKey('studio-mail-open-local-drafts'),
                        onPressed:
                            _busy ||
                                _dialogOpen ||
                                _connecting ||
                                _navigationReleaseRequired ||
                                _draftOwnershipPending ||
                                _credentialPending
                            ? null
                            : _openLocalDrafts,
                        icon: const Icon(Icons.drafts_outlined),
                        label: Text(widget.strings.mailLocalDrafts),
                      ),
                    ),
                  const Divider(height: 24),
                ],
                if (_localAccounts != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton.icon(
                      key: const ValueKey('studio-mail-known-drafts'),
                      onPressed:
                          _connecting ||
                              _busy ||
                              _dialogOpen ||
                              _navigationReleaseRequired ||
                              _draftOwnershipPending ||
                              _credentialPending
                          ? null
                          : _openLocalAccounts,
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(widget.strings.mailLocalAccounts),
                    ),
                  ),
                if (_hasCredentialSettings)
                  TextButton.icon(
                    onPressed: _canChangeCredentialStorage
                        ? _openCredentialStorage
                        : null,
                    icon: const Icon(Icons.key),
                    label: Text(
                      widget.strings.filled('Credential storage: {}', [
                        StudioCredentialStorage.instance.label,
                      ]),
                    ),
                  ),
                for (final service in MailCloudService.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton.icon(
                      key: ValueKey('studio-mail-open-${service.name}'),
                      onPressed: _connecting || _navigationReleaseRequired
                          ? null
                          : () => _openProviderSetup(
                              service == MailCloudService.gmail
                                  ? MailProviderKind.gmail
                                  : MailProviderKind.graph,
                            ),
                      icon: const Icon(Icons.cloud_outlined),
                      label: Text(
                        service == MailCloudService.gmail
                            ? 'Gmail'
                            : 'Microsoft 365 / Outlook',
                      ),
                    ),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey<String>('studio-mail-open-ews'),
                  onPressed: _connecting || _navigationReleaseRequired
                      ? null
                      : () => _openProviderSetup(MailProviderKind.ews),
                  icon: const Icon(Icons.dns_outlined),
                  label: Text(widget.strings.ewsTitle),
                ),
                const Divider(height: 24),
                KeyedSubtree(
                  key: const ValueKey('studio-mail-provider-preset'),
                  child: DropdownButtonFormField<String>(
                    key: ValueKey(_preset?.name ?? 'other'),
                    initialValue: _preset?.name ?? 'other',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: widget.strings.mailProvider,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'other',
                        child: Text(widget.strings.mailOtherProvider),
                      ),
                      for (final preset in StudioMailImapPreset.values)
                        DropdownMenuItem(
                          value: preset.name,
                          child: Text(preset.label),
                        ),
                    ],
                    onChanged: _connecting
                        ? null
                        : (value) => setState(() {
                            _settingsEdited();
                            _preset = StudioMailImapPreset.values
                                .where((entry) => entry.name == value)
                                .firstOrNull;
                            _manual = false;
                            _password.clear();
                            _primaryLogin.clear();
                            _icloudFullAddressLogin = false;
                            _error = null;
                            _credentialError = null;
                          }),
                  ),
                ),
                if (_preset case final preset?) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.strings.mailPresetPasswordHelp,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${preset.imapHost}:993 TLS\n${preset.smtpHost}:${preset.smtpPort} ${preset == StudioMailImapPreset.icloud ? 'STARTTLS' : 'TLS'}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 20),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const <String>[AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: widget.strings.emailAddress,
                    prefixIcon: const Icon(Icons.alternate_email),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autofillHints: const <String>[AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: _preset == null
                        ? widget.strings.password
                        : widget.strings.mailAppPassword,
                    prefixIcon: const Icon(Icons.lock_outline),
                  ),
                ),
                if (_preset != null) ...[
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('studio-mail-primary-login'),
                    controller: _primaryLogin,
                    enabled: !_connecting,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: widget.strings.mailPrimaryLogin,
                    ),
                  ),
                ],
                if (_preset == StudioMailImapPreset.icloud)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    key: const ValueKey('studio-mail-icloud-full-login'),
                    value: _icloudFullAddressLogin,
                    title: Text(widget.strings.mailIcloudFullLogin),
                    onChanged: _connecting
                        ? null
                        : (value) => setState(() {
                            _settingsEdited();
                            _icloudFullAddressLogin = value ?? false;
                          }),
                  ),
                const SizedBox(height: 8),
                if (_preset == null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(widget.strings.manualServers),
                    value: _manual,
                    onChanged: _connecting
                        ? null
                        : (value) => setState(() {
                            _settingsEdited();
                            _manual = value;
                          }),
                  ),
                if (_manual) ...<Widget>[
                  TextField(
                    controller: _imapHost,
                    decoration: InputDecoration(
                      labelText: widget.strings.imapHost,
                      hintText: 'imap.example.com',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _smtpHost,
                    decoration: InputDecoration(
                      labelText: widget.strings.smtpHost,
                      hintText: 'smtp.example.com',
                    ),
                  ),
                  SwitchListTile(
                    key: const ValueKey('studio-mail-starttls'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(widget.strings.useStartTls),
                    value: _startTls,
                    onChanged: _connecting
                        ? null
                        : (value) => setState(() {
                            _settingsEdited();
                            _startTls = value;
                          }),
                  ),
                  const SizedBox(height: 12),
                ],
                SwitchListTile(
                  key: const ValueKey('studio-mail-remember'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    widget.credentialStore != null ||
                            StudioCredentialStorage.instance.persistent
                        ? widget.strings.rememberAccount
                        : widget.strings.productivity(
                            'Remember this account for this session',
                          ),
                  ),
                  value: _remember,
                  onChanged: _connecting
                      ? null
                      : (value) => setState(() {
                          _settingsEdited();
                          _remember = value;
                        }),
                ),
                _forgetAccountButton(),
                if (_credentialError != null) _credentialFeedback(context),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SelectableText(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                FilledButton.icon(
                  onPressed:
                      _connecting ||
                          _busy ||
                          _dialogOpen ||
                          _navigationReleaseRequired ||
                          _accountCatalogStore != null && _credentialPending
                      ? null
                      : _connect,
                  icon: _connecting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.login),
                  label: Text(widget.strings.connect),
                ),
                const SizedBox(height: 10),
                Text(
                  widget.strings.mailSessionNotice,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  String _accountTransport(int port, bool startTls) =>
      '$port ${startTls ? 'STARTTLS' : 'TLS'}';

  String _savedAccountDetails(StudioMailCredentials credentials) {
    final identity = credentials.connectionIdentity;
    return '${widget.strings.mailAccountSender(identity.sender)}\n'
        '${widget.strings.mailAccountImapLogin(identity.imapLogin)} · '
        '${identity.imapHost}:${_accountTransport(identity.imapPort, identity.imapStartTls)}\n'
        '${widget.strings.mailAccountSmtpLogin(identity.smtpLogin)} · '
        '${identity.smtpHost}:${_accountTransport(identity.smtpPort, identity.smtpStartTls)}';
  }

  String _savedAccountSummary(
    StudioMailSavedAccount saved,
    List<StudioMailSavedAccount> accounts,
  ) {
    final identity = saved.credentials.connectionIdentity;
    final peers = accounts
        .map((entry) => entry.credentials.connectionIdentity)
        .where(
          (entry) =>
              entry.sender == identity.sender &&
              entry.imapHost == identity.imapHost,
        )
        .toList();
    final details = <String>[];
    final imapLoginDiffers =
        peers.map((entry) => entry.imapLogin).toSet().length > 1;
    final smtpLoginDiffers =
        peers.map((entry) => entry.smtpLogin).toSet().length > 1;
    if (imapLoginDiffers &&
        smtpLoginDiffers &&
        peers.every((entry) => entry.imapLogin == entry.smtpLogin)) {
      details.add(widget.strings.mailAccountLogin(identity.imapLogin));
    } else {
      if (imapLoginDiffers) {
        details.add(widget.strings.mailAccountImapLogin(identity.imapLogin));
      }
      if (smtpLoginDiffers) {
        details.add(widget.strings.mailAccountSmtpLogin(identity.smtpLogin));
      }
    }
    if (peers
            .map((entry) => (entry.imapPort, entry.imapStartTls))
            .toSet()
            .length >
        1) {
      details.add(
        'IMAP: ${_accountTransport(identity.imapPort, identity.imapStartTls)}',
      );
    }
    if (peers
            .map(
              (entry) => (entry.smtpHost, entry.smtpPort, entry.smtpStartTls),
            )
            .toSet()
            .length >
        1) {
      details.add(
        'SMTP: ${identity.smtpHost}:${_accountTransport(identity.smtpPort, identity.smtpStartTls)}',
      );
    }
    return [identity.sender, ...details, identity.imapHost].join(' · ');
  }

  Widget _forgetAccountButton() {
    final button = TextButton.icon(
      key: const ValueKey('studio-mail-forget'),
      onPressed:
          _connecting ||
              _accountCatalogStore != null &&
                  (_credentialPending || _selectedSavedAccountId == null)
          ? null
          : _forgetCredentials,
      icon: Icon(
        _credentialPending
            ? Icons.hourglass_empty
            : _hasSavedCredentials
            ? Icons.key_off_outlined
            : Icons.delete_outline,
        size: 18,
      ),
      label: Text(widget.strings.forgetAccount),
    );
    final selected = _accountCatalog?.accounts
        .where((entry) => entry.id == _selectedSavedAccountId)
        .firstOrNull;
    if (selected == null) return button;
    final details = _savedAccountDetails(selected.credentials);
    return Tooltip(
      key: const ValueKey('studio-mail-forget-tooltip'),
      message: '${widget.strings.forgetAccount}\n$details',
      excludeFromSemantics: true,
      child: MergeSemantics(
        child: Semantics(
          key: const ValueKey('studio-mail-forget-description'),
          label: details,
          child: button,
        ),
      ),
    );
  }

  Widget _rememberedAccounts(BuildContext context) =>
      FutureBuilder<List<StudioMailAccountNavigationTarget>>(
        future: _sharedExchangeAccounts,
        builder: (context, snapshot) => _savedAccountPicker(
          context,
          _navigationTarget == null &&
                  _localAccounts != null &&
                  snapshot.connectionState == ConnectionState.done
              ? snapshot.data ?? const []
              : const [],
        ),
      );

  Widget _savedAccountPicker(
    BuildContext context,
    List<StudioMailAccountNavigationTarget> shared,
  ) {
    final exchange = {
      for (final target in shared) 'ews:${target.record.id}': target,
    };
    final accounts =
        _accountCatalog?.accounts ?? const <StudioMailSavedAccount>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: const ValueKey('studio-mail-saved-account'),
          child: DropdownButtonFormField<String>(
            key: ValueKey((_selectedSavedAccountId, _credentialGeneration)),
            initialValue: _selectedSavedAccountId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: widget.strings.mailSavedAccounts,
              hintText: widget.strings.mailChooseAccount,
            ),
            items: [
              for (final saved in accounts)
                DropdownMenuItem(
                  value: saved.id,
                  child: Tooltip(
                    key: ValueKey('studio-mail-account-tooltip-${saved.id}'),
                    message: _savedAccountDetails(saved.credentials),
                    excludeFromSemantics: true,
                    child: Semantics(
                      key: ValueKey(
                        'studio-mail-account-description-${saved.id}',
                      ),
                      label: _savedAccountDetails(saved.credentials),
                      excludeSemantics: true,
                      child: Text(
                        _savedAccountSummary(saved, accounts),
                        key: ValueKey('studio-mail-account-label-${saved.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              for (final entry in exchange.entries)
                DropdownMenuItem(
                  value: entry.key,
                  child: Text(
                    '${entry.value.choiceLabel} · ${widget.strings.ewsTitle}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged:
                _connecting ||
                    _credentialPending ||
                    _dialogOpen ||
                    (accounts.isEmpty && exchange.isEmpty)
                ? null
                : (value) {
                    if (value == null) return;
                    final target = exchange[value];
                    if (target != null) {
                      // Keep the IMAP form's selection when the provider route
                      // closes, and never apply Exchange values to that form.
                      setState(() => _credentialGeneration++);
                      unawaited(
                        _openProviderSetup(
                          MailProviderKind.ews,
                          target: target,
                        ),
                      );
                    } else {
                      unawaited(_selectSavedAccount(value));
                    }
                  },
          ),
        ),
        if (_selectedSavedAccountId != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('studio-mail-new-account'),
              onPressed: _connecting || _credentialPending ? null : _newAccount,
              icon: const Icon(Icons.person_add_alt_outlined),
              label: Text(widget.strings.mailNewAccount),
            ),
          ),
        Text(
          widget.strings.mailSavedAccountsHelp,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _credentialFeedback(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.errorContainer,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(
            _credentialError!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onErrorContainer,
            ),
          ),
          if (_client != null && _lastCredentialSnapshot != null)
            TextButton.icon(
              onPressed: _credentialPending || _credentialSettingsOpen
                  ? null
                  : () => _persistCredentials(
                      _client!,
                      _sessionGeneration,
                      _lastCredentialSnapshot!,
                      true,
                    ),
              icon: const Icon(Icons.save_outlined),
              label: Text(widget.strings.productivity('Retry saving account')),
            ),
          if (_client == null && _vaultUnlockAvailable)
            TextButton.icon(
              key: const ValueKey('studio-mail-unlock-vault'),
              onPressed:
                  _credentialPending ||
                      _credentialSettingsOpen ||
                      _vaultUnlockPromptOpen ||
                      _dialogOpen
                  ? null
                  : _promptVaultUnlock,
              icon: const Icon(Icons.lock_open),
              label: Text(widget.strings.productivity('Unlock saved accounts')),
            ),
        ],
      ),
    ),
  );

  Widget _cachedDuringRefresh(Widget child) {
    final store = _mailboxCapture?.store;
    final path = (_openingFolder ?? _mailbox)?.path;
    if (store == null || path == null || _outboxFolder != null) return child;
    return StudioMailCacheFirstView(
      key: ValueKey(store),
      store: store,
      mailbox: MailMailboxId(path, account: store.account),
      refreshing: _refreshingHeaders || _openingFolder != null,
      fetchStatus: _fetchActivity,
      strings: widget.strings,
      messageListWidth: 360,
      child: child,
    );
  }

  Widget _inbox(BuildContext context, {required bool compact}) {
    return Column(
      children: <Widget>[
        SizedBox(
          height: 2,
          child: _busy ? const LinearProgressIndicator() : null,
        ),
        if (_credentialError != null) _credentialFeedback(context),
        if (_localAccountWarning case final warning?)
          Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(warning),
            ),
          ),
        if (_cacheWarning case final warning?)
          Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                warning,
                key: const ValueKey('studio-mail-cache-warning'),
              ),
            ),
          ),
        if (_error != null || _notice != null)
          Material(
            color: _error == null
                ? Theme.of(context).colorScheme.secondaryContainer
                : Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_notice != null) SelectableText(_notice!),
                          if (_error != null) SelectableText(_error!),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('studio-mail-dismiss-message'),
                    tooltip: widget.strings.mailDismissNotice,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _notice = null;
                      _error = null;
                    }),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: compact
              ? _outboxFolder ?? _compactInbox(context)
              : Row(
                  children: <Widget>[
                    SizedBox(
                      width: 220,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (_workspaceHeader case final header?)
                            header(_account?.email ?? '')
                          else
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                _account?.email ?? '',
                                style: Theme.of(context).textTheme.titleSmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          const Divider(height: 1),
                          Expanded(
                            child: RepaintBoundary(child: _folderSidebar()),
                          ),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    if (_outboxFolder case final outbox?)
                      Expanded(child: outbox)
                    else
                      Expanded(
                        child: _cachedDuringRefresh(
                          Row(
                            children: [
                              SizedBox(
                                width: 360,
                                child: RepaintBoundary(child: _messageList()),
                              ),
                              const VerticalDivider(width: 1),
                              Expanded(
                                child: RepaintBoundary(
                                  child: _reader == null
                                      ? Center(
                                          child: Text(widget.strings.noMessage),
                                        )
                                      : _messageReader(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _folderSidebar() {
    final rows = studioMailFolderRows(
      _mailboxes,
      expandedPaths: _expandedFolders,
    );
    final inbox = rows
        .where((row) => row.box.isInbox && row.depth == 0)
        .firstOrNull
        ?.box;
    final nextRoot = rows.indexWhere(
      (row) => row.depth == 0 && row.box != inbox,
    );
    final split = nextRoot < 0 ? rows.length : nextRoot;
    final sent = studioMailSentMailbox(_mailboxes);
    Widget folder(StudioMailFolderRow row) {
      final box = row.box;
      return Row(
        key: ValueKey(('imap-folder', box.path)),
        children: [
          SizedBox(width: 6 + row.depth.clamp(0, 5) * 14.0),
          if (row.hasChildren)
            SizedBox(
              width: 32,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: row.expanded
                    ? widget.strings.mailCollapseFolder(box.name)
                    : widget.strings.mailExpandFolder(box.name),
                icon: Icon(
                  row.expanded ? Icons.expand_more : Icons.chevron_right,
                ),
                onPressed: () => setState(() {
                  if (!_expandedFolders.remove(box.path)) {
                    _expandedFolders.add(box.path);
                  }
                }),
              ),
            )
          else
            const SizedBox(width: 32),
          Expanded(
            child: ListTile(
              dense: true,
              contentPadding: const EdgeInsetsDirectional.only(end: 8),
              horizontalTitleGap: 6,
              minLeadingWidth: 20,
              selected:
                  _outboxFolder == null &&
                  !_unreadOnly &&
                  box.path == (_openingFolder ?? _mailbox)?.path,
              leading: Icon(
                box.isInbox
                    ? Icons.inbox_outlined
                    : box == sent
                    ? Icons.send_outlined
                    : box.isDrafts
                    ? Icons.edit_note
                    : box.isJunk
                    ? Icons.report_gmailerrorred_outlined
                    : box.isTrash
                    ? Icons.delete_outline
                    : box.isArchive
                    ? Icons.archive_outlined
                    : Icons.folder_outlined,
                size: 18,
              ),
              title: Text(
                box.isInbox && row.depth == 0
                    ? widget.strings.mailInbox
                    : box.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing:
                  box.path == _mailbox?.path ||
                      box.messagesExists > 0 ||
                      box == sent
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (box.path == _mailbox?.path ||
                            box.messagesExists > 0)
                          studioMailFolderCount(box.messagesExists, box.name),
                        if (box == sent) _sentActivity(box.name),
                      ],
                    )
                  : null,
              onTap: box.isNotSelectable || _busy || _dialogOpen
                  ? null
                  : () => _selectMailbox(box),
            ),
          ),
        ],
      );
    }

    return ListView(
      children: [
        for (final row in rows.take(split)) folder(row),
        if (inbox != null && !inbox.isNotSelectable)
          ListTile(
            dense: true,
            selected: _outboxFolder == null && _unreadOnly,
            leading: const Icon(Icons.mark_email_unread_outlined, size: 18),
            title: Text(widget.strings.mailUnreadInInbox),
            onTap: _busy || _dialogOpen
                ? null
                : () => _selectMailbox(inbox, unreadOnly: true),
          ),
        if (_draftStore is StudioMailOutboxStore)
          ListTile(
            dense: true,
            selected: _outboxFolder != null,
            leading: const Icon(Icons.outbox_outlined, size: 18),
            title: Text(widget.strings.mailOutbox),
            trailing: _outboxActivity(),
            onTap: _busy || _dialogOpen ? null : _openOutbox,
          ),
        for (final row in rows.skip(split)) folder(row),
      ],
    );
  }

  Widget _folderArchiveButton() {
    final loader = _messageLoader;
    final mailbox = _mailbox;
    final account = _account;
    if (loader == null ||
        loader is! StudioMailMailboxArchiver ||
        mailbox == null ||
        account == null) {
      return const SizedBox.shrink();
    }
    final incoming = account.incoming;
    final source = account.email;
    final archiver = loader as StudioMailMailboxArchiver;
    final authentication = incoming.authentication;
    final login = authentication is mail.PlainAuthentication
        ? authentication.userName
        : source;
    return StudioArchiveFolderButton(
      strings: widget.strings,
      source: source,
      folder: mailbox.path,
      profileId: studioArchiveFolderProfileId(
        'imap:${incoming.serverConfig.hostname.toLowerCase()}:${incoming.serverConfig.port}:$login',
        source,
        mailbox.path,
      ),
      sessionKey: archiver,
      enabled: !_busy && !_dialogOpen,
      writer: widget.archiveFolderWriter,
      onDialogChanged: (open) {
        if (mounted) setState(() => _dialogOpen = open);
      },
      runner: (archive, profile, {cancellation, onProgress}) =>
          archiver.archiveMailbox(
            mailbox,
            archive: archive,
            profile: profile,
            cancellation: cancellation,
            onProgress: onProgress,
          ),
    );
  }

  Future<void> _editSelectedTags() async {
    final selected = _selected;
    final mailbox = _messageMailbox;
    final store = _mailboxCapture?.store;
    final tagStore = store is StudioMailTagStore
        ? store as StudioMailTagStore
        : null;
    if (selected == null ||
        mailbox == null ||
        tagStore == null ||
        selected.uid == null ||
        _busy ||
        _dialogOpen) {
      return;
    }
    final generation = _mailboxGeneration;
    final sessionGeneration = _sessionGeneration;
    final message = studioMailCachedMessageId(
      MailImapIdentity(
        mailbox: MailMailboxId(mailbox.path, account: tagStore.account),
        uidValidity: mailbox.uidValidity ?? 0,
        uid: selected.uid!,
      ),
    );
    try {
      final current = await tagStore.loadMessageTags(message);
      final known = await tagStore.listMessageTags();
      if (!mounted ||
          generation != _mailboxGeneration ||
          sessionGeneration != _sessionGeneration ||
          !identical(selected, _selected)) {
        return;
      }
      final result = await showStudioMailTagsDialog(
        context,
        strings: widget.strings,
        selected: current,
        known: known,
      );
      if (result == null ||
          !mounted ||
          generation != _mailboxGeneration ||
          sessionGeneration != _sessionGeneration ||
          !identical(selected, _selected)) {
        return;
      }
      await tagStore.setMessageTags(message, result);
      if (!mounted ||
          generation != _mailboxGeneration ||
          sessionGeneration != _sessionGeneration) {
        return;
      }
      setState(() => _notice = widget.strings.mailTagSaved);
    } on Object {
      if (mounted &&
          generation == _mailboxGeneration &&
          sessionGeneration == _sessionGeneration) {
        setState(() => _error = widget.strings.mailTagSaveFailed);
      }
    }
  }

  IconButton? _tagsAction() {
    if (_selected == null || _mailboxCapture?.store is! StudioMailTagStore) {
      return null;
    }
    return IconButton(
      key: const ValueKey('studio-mail-tags'),
      tooltip: widget.strings.mailTags,
      icon: const Icon(Icons.sell_outlined),
      onPressed: _busy || _dialogOpen
          ? null
          : () => unawaited(_editSelectedTags()),
    );
  }

  IconButton _archiveMessageAction() {
    final message = _selected;
    final generation = _mailboxGeneration;
    return IconButton(
      key: const ValueKey('studio-mail-archive-message'),
      tooltip: widget.strings.mailArchiveMessages,
      icon: const Icon(Icons.archive_outlined),
      onPressed: _busy || _dialogOpen || _needsRefresh || message == null
          ? null
          : () {
              if (!identical(message, _selected) ||
                  generation != _mailboxGeneration) {
                return;
              }
              unawaited(
                _organizeMessages(
                  MailBulkFlagAction.archive,
                  [_messageKey(message)],
                  mailboxGeneration: generation,
                  selectedMessage: message,
                ),
              );
            },
    );
  }

  Future<void> _respondToImapCalendarInvite(
    MailCalendarInvite invite,
    MailCalendarInviteResponse response,
  ) async {
    final client = _client;
    final account = _account;
    final organizer = invite.organizerEmail?.trim();
    if (client == null ||
        account == null ||
        organizer == null ||
        organizer.isEmpty ||
        _busy ||
        _imapMeetingResponseBusy) {
      return;
    }
    setState(() {
      _imapMeetingResponseBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final attendee = account.email.trim();
      final replyWire = buildCalendarInviteReplyMime(
        invite,
        attendeeEmail: attendee,
        response: response,
      );
      final identity = _imapLocalIdentity(account);
      final prepared = MailPreparedMessage(
        account: identity.account,
        draftId: 'imap-itip-rsvp',
        draftRevision: 1,
        wire: MailBytes(replyWire),
        envelope: MailTransportEnvelope(
          sender: attendee,
          recipients: [organizer],
        ),
      );
      final result = await submitStudioMailNativeOutbox(
        client,
        prepared,
        attemptId: 'imap-itip-${DateTime.now().millisecondsSinceEpoch}',
        sentMailbox: _sentMailbox(account),
        providerFilesSent: _providerFilesSent(account),
        smtpFactory: widget.smtpFactory,
      );
      if (!mounted) return;
      setState(() {
        if (result.outcome == MailSubmissionOutcome.accepted) {
          _notice = widget.strings.mailMeetingResponded;
          _error = null;
        } else {
          _error = widget.strings.mailMeetingRespondFailed;
        }
      });
    } on Object {
      if (mounted) {
        setState(() => _error = widget.strings.mailMeetingRespondFailed);
      }
    } finally {
      if (mounted) setState(() => _imapMeetingResponseBusy = false);
    }
  }

  Widget _messageReader({bool compact = false}) => StudioArchiveMessageButton(
    strings: widget.strings,
    message: _busy ? null : _reader?.result.message,
    origin: MailArchiveOrigin(
      source: _account?.email ?? 'IMAP',
      folder: _messageMailbox?.path ?? '/',
      sourceMessageId:
          'imap:${_messageMailbox?.uidValidity ?? 0}:${_selected?.uid ?? 0}',
    ),
    writer: widget.archiveWriter,
    buttonBuilder: (archive) {
      final viewer = StudioMailMessageView(
        controller: _reader!,
        compact: compact,
        messageActions: _messageActions(archive, compact: compact),
        messageSubject: _selected?.decodeSubject(),
        onLoadRemoteImage: _loadRemoteImages,
        onLoadRemoteImages: _loadRemoteImages,
        loadingRemoteImage: _loadingRemoteImage,
        showLoadAllImages: true,
        remoteImagesLoading: _remoteImagesLoading,
      );
      final message = _reader?.result.message;
      final invite = message == null ? null : extractCalendarInvite(message);
      if (invite == null ||
          !invite.isRequest ||
          invite.organizerEmail == null ||
          invite.organizerEmail!.trim().isEmpty ||
          _client == null) {
        return viewer;
      }
      final scheme = Theme.of(context).colorScheme;
      final disabled = _busy || _imapMeetingResponseBusy;
      return Column(
        children: [
          Container(
            key: const ValueKey('studio-mail-meeting-banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer.withValues(alpha: 0.45),
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_available_outlined,
                      size: 18,
                      color: scheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      widget.strings.mailMeetingInvitation,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ),
                FilledButton.tonal(
                  key: const ValueKey('mail-meeting-accept'),
                  onPressed: disabled
                      ? null
                      : () => _respondToImapCalendarInvite(
                          invite,
                          MailCalendarInviteResponse.accept,
                        ),
                  child: Text(widget.strings.mailMeetingAccept),
                ),
                OutlinedButton(
                  key: const ValueKey('mail-meeting-tentative'),
                  onPressed: disabled
                      ? null
                      : () => _respondToImapCalendarInvite(
                          invite,
                          MailCalendarInviteResponse.tentative,
                        ),
                  child: Text(widget.strings.mailMeetingTentative),
                ),
                OutlinedButton(
                  key: const ValueKey('mail-meeting-decline'),
                  onPressed: disabled
                      ? null
                      : () => _respondToImapCalendarInvite(
                          invite,
                          MailCalendarInviteResponse.decline,
                        ),
                  child: Text(widget.strings.mailMeetingDecline),
                ),
              ],
            ),
          ),
          Expanded(child: viewer),
        ],
      );
    },
  );

  List<MailReaderAction> _messageActions(
    IconButton archive, {
    required bool compact,
  }) => [
    for (final button in <IconButton>[
      if (compact)
        IconButton(
          onPressed: () => setState(() {
            _cacheOpenTicket = null;
            _showCompactMessage = false;
          }),
          tooltip: widget.strings.backToMessages,
          icon: const Icon(Icons.arrow_back),
        ),
      IconButton(
        onPressed: _busy ? null : _reply,
        tooltip: widget.strings.reply,
        icon: const Icon(Icons.reply_outlined),
      ),
      IconButton(
        onPressed: _busy ? null : _replyAll,
        tooltip: widget.strings.replyAll,
        icon: const Icon(Icons.reply_all_outlined),
      ),
      IconButton(
        onPressed: _busy ? null : _forward,
        tooltip: widget.strings.forward,
        icon: const Icon(Icons.forward_outlined),
      ),
      if (_messageLoader is StudioMailMessageActions) ...[
        IconButton(
          onPressed: _busy || _dialogOpen || _needsRefresh || _selected == null
              ? null
              : () => _changeMessageFlags(
                  read: _observedRead(_selected!) != true,
                ),
          tooltip: _selected != null && _observedRead(_selected!) == true
              ? widget.strings.ewsMarkUnread
              : widget.strings.markRead,
          icon: Icon(
            _selected != null && _observedRead(_selected!) == true
                ? Icons.mark_email_unread_outlined
                : Icons.mark_email_read_outlined,
          ),
        ),
        IconButton(
          onPressed: _busy || _dialogOpen || _needsRefresh || _selected == null
              ? null
              : () => _changeMessageFlags(
                  flagged: _observedFlagged(_selected!) != true,
                ),
          tooltip: _selected != null && _observedFlagged(_selected!) == true
              ? widget.strings.ewsUnflag
              : widget.strings.ewsFlag,
          icon: Icon(
            _selected != null && _observedFlagged(_selected!) == true
                ? Icons.flag
                : Icons.outlined_flag,
          ),
        ),
      ] else
        IconButton(
          onPressed: _busy || _dialogOpen || (_selected?.isSeen ?? true)
              ? null
              : _markRead,
          tooltip: widget.strings.markRead,
          icon: const Icon(Icons.mark_email_read_outlined),
        ),
      if (_messageLoader is StudioMailMembershipActions &&
          _messageLoader is StudioMailMailboxRecords) ...[
        if (_membershipCapabilities.supports(MailCapability.move))
          _archiveMessageAction(),
        IconButton(
          key: const ValueKey('studio-mail-move-message'),
          tooltip: widget.strings.mailMoveMessage,
          icon: const Icon(Icons.drive_file_move_outline),
          onPressed: _busy || _dialogOpen || _needsRefresh || _selected == null
              ? null
              : () => _organizeSelected(delete: false),
        ),
        IconButton(
          key: const ValueKey('studio-mail-delete-message'),
          tooltip: widget.strings.mailMarkDeleted,
          icon: const Icon(Icons.delete_outline),
          onPressed: _busy || _dialogOpen || _needsRefresh || _selected == null
              ? null
              : () => _organizeSelected(delete: true),
        ),
      ],
    ])
      MailReaderAction.fromButton(button),
    for (final button in [
      IconButton(
        onPressed: _busy ? null : _forwardWithAttachments,
        tooltip: widget.strings.mailForwardWithAttachments,
        icon: const Icon(Icons.attach_email_outlined),
      ),
      IconButton(
        key: const ValueKey('studio-mail-reload-message'),
        tooltip: widget.strings.mailReloadMessage,
        icon: const Icon(Icons.refresh),
        onPressed: _busy || _dialogOpen || _needsRefresh || _selected == null
            ? null
            : () => unawaited(_openMessage(_selected!, reload: true)),
      ),
      ?_tagsAction(),
      StudioMailFollowUpButton(
        strings: widget.strings,
        subject: _busy || _dialogOpen || _selected == null
            ? null
            : _selected!.decodeSubject() ?? '',
        senders: _selected?.from?.map((address) => address.email) ?? const [],
      ).button(context),
      archive,
    ])
      MailReaderAction.fromButton(button, secondary: true),
  ];

  bool? _observedRead(mail.MimeMessage message) {
    final confirmed = _confirmedFlags[message];
    if (confirmed?.read case final read?) return read;
    if (_repositoryFlags.containsKey(message)) {
      return _repositoryFlags[message]?.isRead;
    }
    return confirmed != null || message.flags == null ? null : message.isSeen;
  }

  bool? _observedFlagged(mail.MimeMessage message) {
    final confirmed = _confirmedFlags[message];
    if (confirmed?.flagged case final flagged?) return flagged;
    if (_repositoryFlags.containsKey(message)) {
      return _repositoryFlags[message]?.isFlagged;
    }
    return confirmed != null || message.flags == null
        ? null
        : message.isFlagged;
  }

  String _messageKey(mail.MimeMessage message, {mail.Mailbox? mailbox}) {
    final observed = mailbox ?? _messageMailbox;
    // Production browser rows always have a validated UID. Legacy injected
    // readers may omit it; their row stays local to this in-memory snapshot.
    return 'imap-message-${observed?.uidValidity}:${message.uid ?? identityHashCode(message)}';
  }

  Widget? _bulkStatus() {
    final report = _bulkReport;
    if (report == null) return null;
    final mailboxGeneration = _mailboxGeneration;
    final cancellation = _bulkCancellation;
    final running = cancellation != null;
    return StudioMailBulkStatus(
      strings: widget.strings,
      report: report,
      running: running,
      subjects: _bulkSubjects,
      showStop: false,
      onStop: cancellation == null
          ? null
          : () {
              if (mounted && identical(_bulkCancellation, cancellation)) {
                cancellation.cancel();
              }
            },
      onDismiss: running || report.requiresRefresh
          ? null
          : () {
              if (!mounted ||
                  mailboxGeneration != _mailboxGeneration ||
                  !identical(_bulkReport, report) ||
                  _bulkCancellation != null) {
                return;
              }
              setState(() {
                _bulkReport = null;
                _bulkSubjects = const {};
                if (_notice == widget.strings.mailBulkSummary(report)) {
                  _notice = null;
                }
              });
            },
    );
  }

  Widget? _offlineStatus() {
    final store = _mailboxCapture?.store;
    final path = _mailbox?.path;
    if (store == null ||
        store is! StudioMailFolderOfflineStore ||
        path == null) {
      return null;
    }
    return StudioMailOfflineStatus(
      store: store as StudioMailFolderOfflineStore,
      mailbox: MailMailboxId(path, account: store.account),
      history: _offlineHistory,
      downloads: _offlineDownloads,
      strings: widget.strings,
    );
  }

  void _rememberFolderPreview(mail.Mailbox mailbox) {
    final uidValidity = mailbox.uidValidity;
    if (uidValidity == null ||
        uidValidity <= 0 ||
        _needsRefresh ||
        _unreadOnly ||
        _messages.isEmpty) {
      return;
    }
    _recentFolderPreviews.remove(mailbox.path);
    _recentFolderPreviews[mailbox.path] = (
      uidValidity: uidValidity,
      language: widget.strings.language,
      rows: List.unmodifiable(_messageListItems()),
    );
    if (_recentFolderPreviews.length > _rememberedFolderLimit) {
      _recentFolderPreviews.remove(_recentFolderPreviews.keys.first);
    }
  }

  List<MailMessageListItem> _messageListItems() => [
    for (final message
        in _unreadOnly
            ? _messages.where((message) => _observedRead(message) == false)
            : _messages)
      MailMessageListItem(
        id: _messageKey(message),
        subject: message.decodeSubject() ?? '(no subject)',
        accountId: 'imap-session-$_sessionGeneration',
        conversationId: MailConversationKey.fromParts(
          messageId: message.getHeaderValue('Message-ID'),
          inReplyTo: message.getHeaderValue('In-Reply-To'),
          references: _studioMailLoadedReferences(
            message.getHeaderValue('References'),
          ),
          fallbackId: _messageKey(message),
        ),
        messageId: message.getHeaderValue('Message-ID'),
        inReplyTo: message.getHeaderValue('In-Reply-To'),
        references: _studioMailLoadedReferences(
          message.getHeaderValue('References'),
        ),
        sender:
            message.from
                ?.map(
                  (address) =>
                      address.personalName == null ||
                          address.personalName!.isEmpty
                      ? address.email
                      : '${address.personalName} <${address.email}>',
                )
                .join(', ') ??
            '',
        to:
            message.to
                ?.map(
                  (address) => address.personalName?.isNotEmpty == true
                      ? '${address.personalName} <${address.email}>'
                      : address.email,
                )
                .join(', ') ??
            '',
        cc:
            message.cc
                ?.map(
                  (address) => address.personalName?.isNotEmpty == true
                      ? '${address.personalName} <${address.email}>'
                      : address.email,
                )
                .join(', ') ??
            '',
        date: message.decodeDate(),
        dateLabel: studioMailListDate(
          message.decodeDate(),
          widget.strings.language,
        ),
        isRead: _observedRead(message),
        isFlagged: _observedFlagged(message),
      ),
  ];

  Widget _messageList() {
    final mailboxGeneration = _mailboxGeneration;
    final cancellation = _bulkCancellation;
    final total = _messageMailbox?.messagesExists ?? _mailbox?.messagesExists;
    final preview = _folderPreview;
    final items = preview != null && preview.language == widget.strings.language
        ? preview.rows
        : _messageListItems();
    final uidValidity = preview?.uidValidity ?? _messageMailbox?.uidValidity;
    final atHeaderLimit = _verifiedHeaderCount >= _maxHeaders;
    return MailMessageList(
      normalizeSearch: mailSearchText,
      compareText: compareOfficeText,
      key: _messageListKey,
      scopeId: '$_sessionGeneration:$uidValidity:${_mailbox?.path}',
      rememberFolderScroll: true,
      fetchStatus: _fetchActivity,
      idleFooter: _offlineStatus(),
      searchSavedLabel: widget.strings.mailIndexedSearch,
      onSearchSaved:
          !_busy &&
              !_dialogOpen &&
              _mailboxCapture?.store is StudioMailIndexedSearchStore
          ? (query) => unawaited(_openIndexedSearch(initialQuery: query))
          : null,
      folderTotal: total != null && total >= items.length ? total : null,
      selectionScopeId: '$mailboxGeneration',
      bulkStatus: _bulkStatus(),
      strings: widget.strings.mailMessageListStrings,
      items: items,
      selectedId: _selected == null ? null : _messageKey(_selected!),
      busy: _busy || _dialogOpen || preview != null,
      allowOpenWhileBusy: _canOpenCachedDuringRefresh || _markingRead != null,
      supportedBulkActions: {
        if (_messageLoader is StudioMailMessageActions) ...[
          MailBulkFlagAction.markRead,
          MailBulkFlagAction.markUnread,
          MailBulkFlagAction.flag,
          MailBulkFlagAction.unflag,
        ],
        if (_messageLoader is StudioMailMembershipActions) ...[
          if (_membershipCapabilities.supports(MailCapability.move))
            MailBulkFlagAction.move,
          if (_membershipCapabilities.supports(MailCapability.move))
            MailBulkFlagAction.archive,
          if (_membershipCapabilities.supports(MailCapability.delete))
            MailBulkFlagAction.delete,
        ],
      },
      onBulkAction:
          _messageLoader is StudioMailMailboxRecords &&
              (_messageLoader is StudioMailMessageActions ||
                  _messageLoader is StudioMailMembershipActions)
          ? (action, ids) => unawaited(
              action.isFlagAction
                  ? _changeCommands(
                      action,
                      ids,
                      mailboxGeneration: mailboxGeneration,
                    )
                  : _organizeMessages(
                      action,
                      ids,
                      mailboxGeneration: mailboxGeneration,
                    ),
            )
          : null,
      bulkActionsEnabled: !_needsRefresh,
      onCancelBulk: cancellation == null
          ? null
          : () {
              if (identical(_bulkCancellation, cancellation)) {
                cancellation.cancel();
              }
            },
      autoLoadMore: !io.Platform.environment.containsKey('FLUTTER_TEST'),
      hasMore: _nextHeaders != null && !atHeaderLimit,
      loadMoreKey: const ValueKey('imap-load-more'),
      onLoadMore: _needsRefresh || _mailbox == null
          ? null
          : () => unawaited(_selectMailbox(_mailbox!, more: true)),
      limitNotice: atHeaderLimit && _nextHeaders != null
          ? widget.strings.mailWorkspaceLimit
          : null,
      onOpen: (id) {
        final message = _messages
            .where((message) => _messageKey(message) == id)
            .firstOrNull;
        if (message == null) return;
        unawaited(
          _canOpenCachedDuringRefresh
              ? _openCachedWhileRefreshing(message)
              : _openMessage(message),
        );
      },
    );
  }

  Widget _compactInbox(BuildContext context) => IndexedStack(
    index: _reader != null && _showCompactMessage ? 1 : 0,
    children: [
      ExcludeFocus(
        excluding: _reader != null && _showCompactMessage,
        child: Column(
          children: [
            if (_workspaceHeader case final header?)
              header(_account?.email ?? ''),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButton<String>(
                isExpanded: true,
                value: (_openingFolder ?? _mailbox)?.path,
                items: [
                  for (final row in studioMailFolderRows(_mailboxes))
                    if (!row.box.isNotSelectable)
                      DropdownMenuItem(
                        value: row.box.path,
                        child: Text(
                          '${'  ' * row.depth.clamp(0, 5)}${row.box.isInbox && row.depth == 0 ? widget.strings.mailInbox : row.box.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: _busy || _dialogOpen
                    ? null
                    : (path) {
                        if (path != null) {
                          unawaited(
                            _selectMailbox(
                              _mailboxes.firstWhere((box) => box.path == path),
                            ),
                          );
                        }
                      },
              ),
            ),
            Expanded(child: _cachedDuringRefresh(_messageList())),
          ],
        ),
      ),
      if (_reader != null) _messageReader(compact: true),
    ],
  );
}

/// A transport can finish after its foreground session is retired. The exact
/// owner stays open until the accepted or uncertain result is durably recorded.
final class _NativeSubmissionStorage {
  _NativeSubmissionStorage(this.owner);

  final StudioMailDraftStore owner;
  final completed = Completer<void>();
}

final class _ProviderInbox {
  _ProviderInbox(this.provider, {this.target, this.deferred = false});

  bool deferred;
  final unifiedSource = StudioMailUnifiedInboxSource();

  final MailProviderKind provider;
  final StudioMailAccountNavigationTarget? target;
  StudioMailDraftAccount? identity;

  MailAccountId? get account => (identity ?? target?.identity)?.account;
  String? get sender => (identity ?? target?.identity)?.sender;
}

final class _ImapSingleSecretStore implements MailCredentialStore {
  _ImapSingleSecretStore(this._reference, this._secret);

  final MailCredentialReference _reference;
  final String _secret;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => reference == _reference
      ? MailSuccess(
          MailCredentialRecord(
            reference: _reference,
            opaqueData: MailBytes(Uint8List.fromList(utf8.encode(_secret))),
          ),
        )
      : const MailSuccess(null);

  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async =>
      const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> delete(
    MailCredentialReference reference,
  ) async => const MailSuccess(MailUnit.value);

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async =>
      const MailSuccess(MailUnit.value);
}
