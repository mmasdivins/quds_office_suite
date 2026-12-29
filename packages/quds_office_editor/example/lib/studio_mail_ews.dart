import 'dart:async';
import 'dart:io' as io;
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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
import 'package:quds_tasks_core/quds_tasks_core.dart' show TaskAccountId;
import 'package:url_launcher/url_launcher.dart';

import 'studio_keyboard_dialog.dart';
import 'studio_live_productivity.dart';
import 'studio_credential_settings.dart';
import 'studio_credential_storage.dart';
import 'studio_credential_vault_unlock.dart';
import 'studio_ews_credentials.dart';
import 'studio_chrome.dart';
import 'studio_productivity_accounts.dart';
import 'studio_mcp_mail_actions.dart';
import 'studio_mcp_mail_folder.dart';
import 'studio_productivity_export.dart';
import 'studio_device_tasks.dart';
import 'studio_mail_account_navigation.dart';
import 'studio_mail_account_navigation_strings.dart';
import 'studio_mail_archive_action.dart';
import 'studio_mail_archive_destination.dart';
import 'studio_mail_archive_settings_dialog.dart';
import 'studio_mail_archive_settings_store.dart';
import 'studio_mail_archive_settings_strings.dart';
import 'studio_mail_bulk_status.dart';
import 'studio_mail_body_download.dart';
import 'studio_mail_flag_journal.dart';
import 'studio_mail_journal_dialog.dart';
import 'studio_mail_journal_strings.dart';
import 'studio_mail_archive_folder_action.dart';
import 'studio_mail_compose.dart';
import 'studio_mail_compose_tools.dart';
import 'studio_mail_outbox.dart';
import 'studio_mail_outbox_dialog.dart';
import 'studio_mail_outbox_strings.dart';
import 'studio_mail_draft_store.dart';
import 'studio_mail_ews_credentials.dart';
import 'studio_organizer_exchange.dart';
import 'studio_mail_cached_strings.dart';
import 'studio_mail_cache_first.dart';
import 'studio_contact_suggestions.dart';
import 'studio_mail_compose_request.dart';
import 'studio_mail_correspondents.dart';
import 'studio_mail_server_drafts.dart';
import 'studio_mail_mailbox_store.dart';
import 'studio_mail_indexed_search_dialog.dart';
import 'studio_mail_cached_search_strings.dart';
import 'studio_mail_offline_history.dart';
import 'studio_mail_offline_status.dart';
import 'studio_mail_offline_downloads.dart';
import 'studio_mail_mailbox_session.dart';
import 'studio_mail_draft_store_native.dart';
import 'studio_mail_drafts_dialog.dart';
import 'studio_mail_drafts_strings.dart';
import 'studio_mail_local_accounts.dart';
import 'studio_mail_local_accounts_dialog.dart';
import 'studio_mail_local_accounts_strings.dart';
import 'studio_mail_mutation_strings.dart';
import 'studio_mail_operation.dart';
import 'studio_mail_provider_search.dart';
import 'studio_mail_server_search_dialog.dart';
import 'studio_mail_server_search_strings.dart';
import 'studio_mail_organization_dialog.dart';
import 'studio_mail_reply.dart';
import 'studio_mail_strings.dart';
import 'studio_mail_workspace_strings.dart';
import 'studio_mail_fetch_activity.dart';
import 'studio_mail_polling.dart';
import 'studio_mail_folder_activity.dart';
import 'studio_mail_submission.dart';
import 'studio_mail_sync_dialog.dart';
import 'studio_mail_sync_strings.dart';
import 'studio_strings.dart';
import 'studio_background_sync.dart';
import 'studio_mail_reader_labels.dart';
import 'studio_mail_crypto_keyring.dart';
import 'studio_mail_rules_dialog.dart';
import 'studio_mail_unified_inbox.dart';
import 'studio_mail_remote_message_view.dart';
import 'studio_mobile_oauth.dart';

typedef StudioEwsProviderFactory =
    MailEwsProvider Function(
      MailEwsConfiguration configuration,
      MailCredentialStore credentials,
    );

typedef StudioJmapProviderFactory =
    MailJmapProvider Function(
      MailJmapConfiguration configuration,
      MailCredentialStore credentials,
    );

typedef StudioPop3ProviderFactory =
    MailProvider Function(
      MailPop3Configuration configuration,
      MailCredentialStore credentials,
    );

typedef StudioCloudAuthorizer =
    Future<MailResult<MailCloudTokenSource>> Function({
      required MailOAuthConfiguration configuration,
      required MailAccountId account,
      required Future<bool> Function(Uri) openBrowser,
      required MailOperationLease lease,
      MailCloudLogSink? log,
    });

typedef StudioCloudProviderFactory =
    MailCloudProvider Function({
      required MailCloudConfiguration configuration,
      required MailCloudTokenSource tokenSource,
      MailCloudLogSink? log,
    });

/// Share token rotation at the lifetime of the connected account. A retired
/// body request cannot receive the result, but cannot cancel another reader's
/// in-flight refresh either. This adapter does not own the underlying tokens.
final class _AccountCloudTokens implements MailCloudTokenSource {
  const _AccountCloudTokens(this.source, this.session);
  final MailCloudTokenSource source;
  final MailAccountSession session;

  @override
  Future<MailResult<MailCloudAccessToken>> accessToken(
    MailOperationLease lease, {
    bool forceRefresh = false,
  }) async {
    if (lease.account != session.account) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    try {
      lease.checkCurrent();
      final accountLease = session.begin();
      final result = await source.accessToken(
        accountLease,
        forceRefresh: forceRefresh,
      );
      accountLease.checkCurrent();
      lease.checkCurrent();
      return result;
    } on MailCancelled {
      return MailFailure(
        MailProblem(
          lease.cancellation?.isCancelled == true
              ? MailProblemCode.cancelled
              : MailProblemCode.staleOperation,
        ),
      );
    }
  }

  @override
  void dispose() {}
}

/// Foreground Exchange Server or cloud mailbox host. Credentials belong to the
/// session; drafts, visited views and explicitly opened messages use optional
/// account-scoped local storage.
class StudioMailEwsDialog extends StatefulWidget {
  const StudioMailEwsDialog({
    super.key,
    required this.strings,
    this.registerNewItem,
    this.providerFactory,
    this.contactProviderFactory,
    this.archiveWriter,
    this.archiveFolderWriter,
    this.draftStoreFactory,
    this.localAccountStore,
    this.initialAccount,
    this.openConnections,
    this.onClose,
    this.autoConnectSaved = false,
    this.sharedCredentialStorage,
    this.onAccountNavigation,
    this.inboxTab = false,
    this.closeInboxTab = false,
    this.inboxActive = true,
    this.unifiedInboxSource,
    this.unifiedInboxScheduler,
    this.claimWorkspaceAccount,
    this.workspaceAccountHeader,
  }) : cloudService = null,
       jmapMode = false,
       jmapProviderFactory = null,
       pop3Mode = false,
       pop3ProviderFactory = null,
       cloudAuthorizer = null,
       cloudProviderFactory = null,
       offlineCloudProviderFactory = null,
       openBrowser = null,
       mobileRedirectUri = null,
       mobileAuthenticate = null,
       initialClientId = null;

  const StudioMailEwsDialog.cloud({
    super.key,
    required this.strings,
    this.registerNewItem,
    required MailCloudService service,
    this.cloudAuthorizer,
    this.cloudProviderFactory,
    this.offlineCloudProviderFactory,
    this.openBrowser,
    this.mobileRedirectUri,
    this.mobileAuthenticate,
    this.initialClientId,
    this.archiveWriter,
    this.archiveFolderWriter,
    this.draftStoreFactory,
    this.localAccountStore,
    this.initialAccount,
    this.openConnections,
    this.onClose,
    this.sharedCredentialStorage,
    this.onAccountNavigation,
    this.inboxTab = false,
    this.closeInboxTab = false,
    this.inboxActive = true,
    this.unifiedInboxSource,
    this.unifiedInboxScheduler,
    this.claimWorkspaceAccount,
    this.workspaceAccountHeader,
  }) : autoConnectSaved = false,
       cloudService = service,
       jmapMode = false,
       jmapProviderFactory = null,
       pop3Mode = false,
       pop3ProviderFactory = null,
       providerFactory = null,
       contactProviderFactory = null;

  /// Foreground JMAP (RFC 8620/8621) mailbox host reusing the guarded mailbox
  /// session, folder management, SSE push, search, and submission flow.
  const StudioMailEwsDialog.jmap({
    super.key,
    required this.strings,
    this.registerNewItem,
    this.jmapProviderFactory,
    this.archiveWriter,
    this.archiveFolderWriter,
    this.draftStoreFactory,
    this.localAccountStore,
    this.initialAccount,
    this.openConnections,
    this.onClose,
    this.autoConnectSaved = false,
    this.sharedCredentialStorage,
    this.onAccountNavigation,
    this.inboxTab = false,
    this.closeInboxTab = false,
    this.inboxActive = true,
    this.unifiedInboxSource,
    this.unifiedInboxScheduler,
    this.claimWorkspaceAccount,
    this.workspaceAccountHeader,
  }) : cloudService = null,
       jmapMode = true,
       pop3Mode = false,
       pop3ProviderFactory = null,
       providerFactory = null,
       contactProviderFactory = null,
       cloudAuthorizer = null,
       cloudProviderFactory = null,
       offlineCloudProviderFactory = null,
       openBrowser = null,
       mobileRedirectUri = null,
       mobileAuthenticate = null,
       initialClientId = null;

  /// Foreground POP3 (RFC 1939 TLS/STLS) mailbox host reusing the guarded
  /// inbox session and crypto reader pipeline.
  const StudioMailEwsDialog.pop3({
    super.key,
    required this.strings,
    this.registerNewItem,
    this.pop3ProviderFactory,
    this.archiveWriter,
    this.archiveFolderWriter,
    this.draftStoreFactory,
    this.localAccountStore,
    this.initialAccount,
    this.openConnections,
    this.onClose,
    this.autoConnectSaved = false,
    this.sharedCredentialStorage,
    this.onAccountNavigation,
    this.inboxTab = false,
    this.closeInboxTab = false,
    this.inboxActive = true,
    this.unifiedInboxSource,
    this.unifiedInboxScheduler,
    this.claimWorkspaceAccount,
    this.workspaceAccountHeader,
  }) : cloudService = null,
       jmapMode = false,
       jmapProviderFactory = null,
       pop3Mode = true,
       providerFactory = null,
       contactProviderFactory = null,
       cloudAuthorizer = null,
       cloudProviderFactory = null,
       offlineCloudProviderFactory = null,
       openBrowser = null,
       mobileRedirectUri = null,
       mobileAuthenticate = null,
       initialClientId = null;

  final bool inboxTab;
  final bool closeInboxTab;
  final bool inboxActive;
  final StudioMailUnifiedInboxSource? unifiedInboxSource;
  final StudioMailUnifiedInboxScheduler? unifiedInboxScheduler;

  /// Reserves the exact account before creating a provider or authenticating.
  final bool Function(StudioMailDraftAccount)? claimWorkspaceAccount;

  final ValueChanged<VoidCallback?>? registerNewItem;
  final StudioStrings strings;

  /// Tests inject the provider boundary, not sockets or authenticated clients.
  final StudioEwsProviderFactory? providerFactory;

  /// Without it, an injected [providerFactory] has no contacts.
  final StudioContactProviderFactory? contactProviderFactory;
  final bool jmapMode;
  final StudioJmapProviderFactory? jmapProviderFactory;
  final bool pop3Mode;
  final StudioPop3ProviderFactory? pop3ProviderFactory;
  final MailCloudService? cloudService;
  final StudioCloudAuthorizer? cloudAuthorizer;
  final StudioCloudProviderFactory? cloudProviderFactory;
  final StudioCloudProviderFactory? offlineCloudProviderFactory;
  final Future<bool> Function(Uri)? openBrowser;
  final Uri? mobileRedirectUri;
  final StudioMobileOAuthAuthenticate? mobileAuthenticate;
  final String? initialClientId;
  final StudioMailArchiveWriter? archiveWriter;
  final StudioMailArchiveFolderWriter? archiveFolderWriter;
  final StudioMailDraftStoreFactory? draftStoreFactory;
  final StudioMailLocalAccountStore? localAccountStore;
  final StudioMailAccountNavigationTarget? initialAccount;
  final VoidCallback? openConnections;
  final VoidCallback? onClose;
  final bool autoConnectSaved;
  final StudioCredentialStorage? sharedCredentialStorage;
  final ValueChanged<StudioMailAccountNavigationTarget>? onAccountNavigation;
  final Widget Function(String)? workspaceAccountHeader;

  @override
  State<StudioMailEwsDialog> createState() => _StudioMailEwsDialogState();
}

class _StudioMailEwsDialogState extends State<StudioMailEwsDialog> {
  StudioMailLocalAccountStore? get _localAccounts =>
      widget.localAccountStore ??
      (widget.draftStoreFactory == null
          ? NativeStudioMailLocalAccountStore.instance
          : null);

  static const _pageSize = 50;
  static const _maxHeaders = 1000;
  static const _rememberedFolderLimit = 4;
  final _endpoint = TextEditingController();
  final _email = TextEditingController();
  final _login = TextEditingController();
  final _domain = TextEditingController();
  final _password = TextEditingController();
  bool _useSavedPassword = true;
  bool _rememberEwsPassword = false;
  final _messageListKey = GlobalKey(debugLabel: 'mail-provider-list');
  final _usedHeaderCursors = <String>{};
  // A confirmed mutation observes only its target flag. Keep that observation
  // separate from a possibly unobserved provider flag snapshot.
  final _confirmedRead = <MailRemoteIdentity, bool>{};
  final _confirmedFlagged = <MailRemoteIdentity, bool>{};
  MailEwsAuthentication _authentication = MailEwsAuthentication.ntlm;
  MailJmapAuthentication _jmapAuthentication = MailJmapAuthentication.bearer;
  MailProvider? _provider;
  MailSubmissionProvider? _submission;
  MailCloudProvider? _cloudProvider;
  MailCloudProvider? _cloudOfflineProvider;
  MailCloudProvider Function()? _openCloudOfflineProvider;
  MailCloudProvider Function()? _openCloudDownloadProvider;
  MailCloudTokenSource? _tokens;
  final _clientId = TextEditingController();
  final _tenant = TextEditingController(text: 'common');
  final _clientSecret = TextEditingController();
  bool _includeCalendarScope = false;
  bool _includeContactsScope = false;
  bool _includeMailboxSettingsScope = false;
  bool _diagnostics = false;
  bool _meetingResponseBusy = false;
  StudioMailCryptoKeyringStore? _cryptoKeyringStore;
  MailCryptoKeyring _loadedKeyring = MailCryptoKeyring();
  ({MailRemoteIdentity source, bool forward, bool replaceMime})?
  _smartComposeSource;
  MailAccountSession? _session;
  _SessionCredentials? _credentials;
  VoidCallback? _releaseOrganizerExchange;
  MailEwsConfiguration? _bodyPrefetchConfiguration;
  MailEwsConfiguration? _readerConfiguration;
  Future<List<MailRecentCorrespondent>>? _correspondents;
  StudioContactSuggestions? _contactSuggestions;
  MailCapabilities _capabilities = const MailCapabilities.none();
  List<MailMailbox> _mailboxes = const [];
  final _folderActivity = StudioMailFolderActivity();

  MailMailbox? _sentFolder;

  static bool _isSentFolder(MailMailbox box) => const {
    'sent',
    'sent items',
    'sent mail',
    '[gmail]/sent mail',
    'gesendet',
    'gesendete elemente',
    'المرسلة',
    'العناصر المرسلة',
  }.contains(box.displayName.trim().toLowerCase());

  String get _sentLabel =>
      _sentFolder?.displayName ??
      switch (widget.strings.language) {
        StudioLanguage.de => 'Gesendet',
        StudioLanguage.ar => 'المرسلة',
        StudioLanguage.en => 'Sent',
      };

  Widget _outboxActivity() => _folderActivity.indicator(
    StudioMailFolderActivityKind.outbox,
    widget.strings.mailOutbox,
  );

  Widget _sentActivity() =>
      _folderActivity.indicator(StudioMailFolderActivityKind.sent, _sentLabel);

  int? _folderTotal(MailMailbox box) {
    if (box.id != _mailbox?.id) return box.totalCount;
    final observed = box.totalCount;
    if (observed != null && observed >= _headers.length) return observed;
    return !_refreshingHeaders && _next == null ? _headers.length : null;
  }

  Widget _folderDetails(MailMailbox box, {bool showFolderMenu = false}) {
    final count = _folderTotal(box);
    final canManageFolders =
        showFolderMenu &&
        _provider is MailFolderManagementProvider &&
        !box.isInbox;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (count != null) studioMailFolderCount(count, box.displayName),
        if (box.id == _sentFolder?.id)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: _sentActivity(),
          ),
        if (canManageFolders)
          PopupMenuButton<String>(
            key: ValueKey('studio-mail-folder-menu-${box.id.value}'),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.more_vert, size: 16),
            enabled: !_blocked,
            onSelected: (action) {
              if (action == 'rename') {
                unawaited(_renameMailFolder(box));
              } else if (action == 'delete') {
                unawaited(_deleteMailFolder(box));
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'rename',
                child: Text(widget.strings.mailRenameFolder),
              ),
              PopupMenuItem<String>(
                value: 'delete',
                child: Text(widget.strings.mailDeleteFolder),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _openOutOfOffice() async {
    final provider = _provider;
    final MailOofProvider? oofProvider = provider is MailOofProvider
        ? provider as MailOofProvider
        : null;
    final session = _session;
    if (oofProvider == null ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final currentResult = await oofProvider.getOutOfOffice(lease: lease);
    if (!mounted || !_current(provider, lease)) return;
    setState(() => _busy = false);
    if (currentResult case MailFailure()) {
      setState(() => _error = widget.strings.mailOofFailed);
      return;
    }
    final initial = (currentResult as MailSuccess<MailOofSettings>).value;
    setState(() => _dialogOpen = true);
    MailOofSettings? updated;
    try {
      updated = await showDialog<MailOofSettings>(
        context: context,
        builder: (_) =>
            _StudioMailOofDialog(initial: initial, strings: widget.strings),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (updated == null || !_current(provider, lease)) return;
    final saveLease = session.begin();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final saved = await oofProvider.setOutOfOffice(updated, lease: saveLease);
    if (!_current(provider, saveLease)) return;
    setState(() {
      _busy = false;
      if (saved is MailSuccess<MailUnit>) {
        _notice = widget.strings.mailOofSaved;
      } else {
        _error = widget.strings.mailOofFailed;
      }
    });
  }

  Future<void> _refreshFoldersAfterChange(
    MailProvider provider,
    MailAccountSession session, {
    MailMailboxId? deletedMailbox,
  }) async {
    final lease = session.begin();
    final boxes = await provider.listMailboxes(lease);
    if (!_current(provider, lease)) return;
    if (boxes case MailSuccess(:final value)) {
      setState(() => _mailboxes = value);
      if (deletedMailbox != null && _mailbox?.id == deletedMailbox) {
        final fallback = _knownInbox(value) ?? value.firstOrNull;
        if (fallback != null) unawaited(_loadHeaders(fallback));
      }
    }
  }

  Future<void> _createMailFolder() async {
    final provider = _provider;
    final MailFolderManagementProvider? manager =
        provider is MailFolderManagementProvider
        ? provider as MailFolderManagementProvider
        : null;
    final session = _session;
    if (manager == null ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    setState(() => _dialogOpen = true);
    String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (_) => _StudioMailFolderNameDialog(
          title: widget.strings.mailNewFolder,
          initialName: '',
          strings: widget.strings,
        ),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (name == null || name.isEmpty || !_current(provider, lease)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final created = await manager.createMailFolder(
      displayName: name,
      lease: session.begin(),
    );
    if (!_current(provider, lease)) return;
    setState(() => _busy = false);
    if (created is MailFailure<MailMailbox>) {
      setState(() => _error = widget.strings.mailFolderActionFailed);
      return;
    }
    await _refreshFoldersAfterChange(provider, session);
  }

  Future<void> _renameMailFolder(MailMailbox box) async {
    final provider = _provider;
    final MailFolderManagementProvider? manager =
        provider is MailFolderManagementProvider
        ? provider as MailFolderManagementProvider
        : null;
    final session = _session;
    if (manager == null ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    setState(() => _dialogOpen = true);
    String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (_) => _StudioMailFolderNameDialog(
          title: widget.strings.mailRenameFolder,
          initialName: box.displayName,
          strings: widget.strings,
        ),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (name == null ||
        name.isEmpty ||
        name == box.displayName ||
        !_current(provider, lease)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final renamed = await manager.renameMailFolder(
      mailbox: box.id,
      displayName: name,
      lease: session.begin(),
    );
    if (!_current(provider, lease)) return;
    setState(() => _busy = false);
    if (renamed is MailFailure<MailUnit>) {
      setState(() => _error = widget.strings.mailFolderActionFailed);
      return;
    }
    await _refreshFoldersAfterChange(provider, session);
  }

  Future<void> _deleteMailFolder(MailMailbox box) async {
    final provider = _provider;
    final MailFolderManagementProvider? manager =
        provider is MailFolderManagementProvider
        ? provider as MailFolderManagementProvider
        : null;
    final session = _session;
    if (manager == null ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    setState(() => _dialogOpen = true);
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(widget.strings.mailDeleteFolder),
          content: Text(
            widget.strings.mailFolderDeleteConfirm(box.displayName),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(widget.strings.cancel),
            ),
            FilledButton(
              key: const ValueKey('mail-folder-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(widget.strings.mailDeleteFolder),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (confirmed != true || !_current(provider, lease)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final deleted = await manager.deleteMailFolder(
      mailbox: box.id,
      lease: session.begin(),
    );
    if (!_current(provider, lease)) return;
    setState(() => _busy = false);
    if (deleted is MailFailure<MailUnit>) {
      setState(() => _error = widget.strings.mailFolderActionFailed);
      return;
    }
    await _refreshFoldersAfterChange(provider, session, deletedMailbox: box.id);
  }

  static bool _isMeetingInviteMessage(MailMessage? message) {
    if (message == null) return false;
    bool looksLikeInvite(String text) {
      final upper = text.toUpperCase();
      if (upper.contains('METHOD:CANCEL')) return false;
      return upper.contains('METHOD:REQUEST') || upper.contains('BEGIN:VEVENT');
    }

    for (final attachment in message.attachments) {
      final type = attachment.mediaType.toLowerCase();
      final name = attachment.displayName.toLowerCase();
      if (type.startsWith('text/calendar') || name.endsWith('.ics')) {
        final bytes = attachment.content.bytes;
        final slice = bytes.length > 8192 ? bytes.sublist(0, 8192) : bytes;
        final text = utf8.decode(slice, allowMalformed: true);
        if (text.trim().isEmpty || looksLikeInvite(text)) return true;
      }
    }
    final raw = message.raw.bytes;
    if (raw.isNotEmpty) {
      final slice = raw.length > 8192 ? raw.sublist(0, 8192) : raw;
      final text = utf8.decode(slice, allowMalformed: true);
      final lower = text.toLowerCase();
      if (lower.contains('text/calendar') && looksLikeInvite(text)) {
        return true;
      }
    }
    return false;
  }

  MailCalendarInvite? _itipInvite(MailMessage? message) {
    if (message == null) return null;
    final invite = extractCalendarInvite(message);
    if (invite == null ||
        !invite.isRequest ||
        invite.organizerEmail == null ||
        invite.organizerEmail!.trim().isEmpty) {
      return null;
    }
    return invite;
  }

  Future<void> _respondToMeetingMessage(
    MailHeaderRecord selected,
    EwsMeetingResponse response, {
    MailMessage? message,
  }) async {
    final provider = _provider;
    final MailMeetingResponder? responder = provider is MailMeetingResponder
        ? provider as MailMeetingResponder
        : null;
    final submission = _submission;
    final itip = responder == null ? _itipInvite(message) : null;
    final session = _session;
    if ((responder == null && (itip == null || submission == null)) ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked ||
        _meetingResponseBusy) {
      return;
    }
    final lease = session.begin();
    final accountEpoch = _accountEpoch;
    setState(() {
      _meetingResponseBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      bool succeeded = false;
      if (responder != null) {
        final result = await responder.respondToMeetingMessage(
          selected.remote,
          response,
          lease: lease,
        );
        if (!mounted || !_current(provider, lease)) return;
        succeeded = result is MailSuccess<String?>;
      } else if (itip != null && submission != null) {
        final mapped = switch (response) {
          EwsMeetingResponse.accept => MailCalendarInviteResponse.accept,
          EwsMeetingResponse.tentative => MailCalendarInviteResponse.tentative,
          EwsMeetingResponse.decline => MailCalendarInviteResponse.decline,
        };
        final attendee = _sender.trim().isNotEmpty
            ? _sender.trim()
            : _email.text.trim();
        final replyWire = buildCalendarInviteReplyMime(
          itip,
          attendeeEmail: attendee,
          response: mapped,
        );
        final prepared = MailPreparedMessage(
          account: provider.account,
          draftId: 'itip-rsvp-${++_serial}',
          draftRevision: _serial,
          wire: MailBytes(replyWire),
          envelope: MailTransportEnvelope(
            sender: attendee,
            recipients: [itip.organizerEmail!.trim()],
          ),
        );
        final submitted = await submission.submit(
          prepared,
          attemptId: 'itip-rsvp-$_serial',
          lease: lease,
        );
        if (!mounted || !_current(provider, lease)) return;
        succeeded = submitted.outcome == MailSubmissionOutcome.accepted;
      }
      if (succeeded) {
        final mailbox = _mailbox;
        if (mailbox != null) {
          await _loadHeaders(mailbox, more: false, keepOutbox: true);
        }
        if (mounted &&
            accountEpoch == _accountEpoch &&
            identical(_provider, provider)) {
          setState(() {
            _notice = widget.strings.mailMeetingResponded;
            _error = null;
          });
        }
      } else {
        setState(() {
          _error = widget.strings.mailMeetingRespondFailed;
        });
      }
    } finally {
      if (mounted) setState(() => _meetingResponseBusy = false);
    }
  }

  Future<StudioMailCryptoKeyringStore> _ensureKeyringStore() async {
    final existing = _cryptoKeyringStore;
    if (existing != null) return existing;
    final storage = _sharedStorage == null
        ? null
        : await _sharedStorage!.storage;
    final store = StudioMailCryptoKeyringStore(storage: storage);
    await store.load();
    _cryptoKeyringStore = store;
    _loadedKeyring = store.toCryptoKeyring();
    return store;
  }

  Future<MailCryptoKeyring> _cryptoKeyring() async =>
      (await _ensureKeyringStore()).toCryptoKeyring();

  Future<void> _openCryptoKeyring() async {
    if (_blocked) return;
    setState(() => _dialogOpen = true);
    try {
      final store = await _ensureKeyringStore();
      if (!mounted) return;
      await showStudioMailKeyringDialog(
        context,
        strings: widget.strings,
        store: store,
        initialEmail: _sender.isNotEmpty ? _sender : _email.text.trim(),
      );
      _loadedKeyring = store.toCryptoKeyring();
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _openPublicFolders() async {
    final provider = _provider;
    final session = _session;
    if (provider is! EwsPublicFolderProvider ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    final pfProvider = provider as EwsPublicFolderProvider;
    setState(() {
      _busy = true;
      _error = null;
    });
    final res = await pfProvider.listPublicFolders(lease: session.begin());
    if (!mounted) return;
    setState(() => _busy = false);
    switch (res) {
      case MailFailure(:final problem):
        setState(
          () => _error = widget.strings.filled(
            'Failed to list Public Folders ({}).',
            [problem.code.name],
          ),
        );
        return;
      case MailSuccess(:final value):
        setState(() => _dialogOpen = true);
        MailMailbox? chosen;
        try {
          chosen = await showDialog<MailMailbox>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(
                widget.strings.productivity('Exchange Public Folders'),
              ),
              content: SizedBox(
                width: 440,
                height: 360,
                child: value.isEmpty
                    ? Center(
                        child: Text(
                          widget.strings.productivity(
                            'No Public Folders available.',
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: value.length,
                        itemBuilder: (ctx, i) {
                          final folder = value[i];
                          return ListTile(
                            leading: const Icon(Icons.folder_shared_outlined),
                            title: Text(folder.displayName),
                            trailing: folder.totalCount == null
                                ? null
                                : Text('${folder.totalCount}'),
                            onTap: () => Navigator.pop(ctx, folder),
                          );
                        },
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(widget.strings.productivity('Close')),
                ),
              ],
            ),
          );
        } finally {
          if (mounted) setState(() => _dialogOpen = false);
        }
        if (chosen != null && mounted) {
          await _loadHeaders(chosen);
        }
    }
  }

  Future<void> _openSharedMailboxPrompt() async {
    final baseConfig = _readerConfiguration;
    final creds = _credentials;
    if (baseConfig == null || creds == null || _blocked) return;
    final ctrl = TextEditingController();
    setState(() => _dialogOpen = true);
    String? sharedEmail;
    try {
      sharedEmail = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            widget.strings.productivity('Open Shared / Delegated Mailbox'),
          ),
          content: TextField(
            key: const ValueKey('studio-shared-mailbox-input'),
            controller: ctrl,
            decoration: InputDecoration(
              labelText: widget.strings.productivity(
                'Shared mailbox email address',
              ),
              hintText: 'shared@example.com',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(widget.strings.productivity('Cancel')),
            ),
            FilledButton(
              key: const ValueKey('studio-shared-mailbox-open'),
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: Text(widget.strings.productivity('Open mailbox')),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (sharedEmail == null || sharedEmail.isEmpty || !mounted) return;
    try {
      final delegated = baseConfig.forSharedMailbox(sharedEmail);
      final session = MailAccountSession(delegated.account);
      final provider =
          widget.providerFactory?.call(delegated, creds) ??
          createMailEwsProvider(
            configuration: delegated,
            credentialStore: creds,
          );
      setState(() {
        _provider = provider;
        _submission = provider;
        _session = session;
        _readerConfiguration = delegated;
        _busy = true;
        _error = null;
        _notice = widget.strings.filled('Opened shared mailbox {}', [
          ?sharedEmail,
        ]);
      });
      await _establish(provider, session, session.begin(), sharedEmail);
    } on Object {
      if (mounted) {
        setState(
          () => _error = widget.strings.productivity(
            'Invalid or inaccessible shared mailbox address.',
          ),
        );
      }
    }
  }

  Future<void> _openServerRules() async {
    final provider = _provider;
    final MailServerRulesProvider? rulesProvider =
        provider is MailServerRulesProvider
        ? provider as MailServerRulesProvider
        : null;
    final session = _session;
    if (rulesProvider == null ||
        provider == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return;
    }
    setState(() => _dialogOpen = true);
    try {
      await showStudioServerRulesDialog(
        context,
        strings: widget.strings,
        provider: rulesProvider,
        beginLease: session.begin,
        mailboxes: _mailboxes,
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
  }

  final _fetchActivity = StudioMailFetchActivity();
  final _pollLog = ValueNotifier<List<String>>(const []);
  final _inboxChecks = StudioMailInboxChecks();
  Timer? _mailPollTimer;
  MailCancellationSource? _pushCancellation;
  int _pushGeneration = 0;
  MailMailbox? _pollInboxMailbox;
  DateTime? _pollRetryAfter;
  int _pollMinutes = StudioMailPollPreferences.defaultMinutes;
  Object? _pollAttempt;
  String? _pollFailure;

  MailMailbox? _mailbox;
  List<MailHeaderRecord> _headers = const [];
  final _recentFolderHeaders = <MailMailboxId, List<MailHeaderRecord>>{};
  bool _showingUnverifiedFolder = false;
  MailCursor? _next;
  MailHeaderRecord? _selected;
  MailReaderController? _reader;
  StudioMailDraft? _draft;
  StudioMailDraftStore? _draftStore;
  StudioMailOutboxDialog? _outboxFolder;
  StudioMailMailboxCapture? _mailboxCapture;
  final _offlineHistory = StudioMailOfflineHistory();
  final _offlineDownloads = StudioMailOfflineDownloads();
  Future<void>? _offlinePass;
  bool _queuedOfflineHistory = false;
  StudioMailMailboxSession? _mailboxViewSession;
  StreamSubscription<StudioMailMailboxSnapshot>? _mailboxViewSubscription;
  Future<void> _mailboxViewClosing = Future<void>.value();
  bool _mailboxViewReleaseFailed = false;
  int _mailboxViewGeneration = 0;
  Future<void> _draftStoreClosing = Future<void>.value();
  StudioMailDraftStore? _retiredDraftStore;
  Future<void>? _navigationClosing;
  Future<bool>? _draftAdmission;
  Future<void>? _admissionViewClosing;
  final _unreleasedDraftStores = <StudioMailDraftStore>[];
  StudioMailDraftAccount? _draftIdentity;
  bool _submissionUncertain = false;
  bool _connected = false;
  bool _busy = false;
  bool _refreshingHeaders = false;
  Completer<void>? _foregroundHeaderRefresh;
  Object? _cacheOpenTicket;

  /// The running write of [_markOpenedRead], and the latest message that waits
  /// for it.
  Future<void>? _markingRead;
  Object? _openAfterMarking;
  MailMailbox? _openingFolder;
  bool _dialogOpen = false;
  bool _navigating = false;
  bool _routeRetired = false;
  bool _allowPop = false;
  int _accountEpoch = 0;
  int _inboxActivation = 0;
  StudioCredentialStorage? get _sharedStorage =>
      widget.sharedCredentialStorage ??
      (widget.providerFactory == null && widget.cloudProviderFactory == null
          ? StudioCredentialStorage.instance
          : null);

  Future<List<StudioMailAccountNavigationTarget>>? _savedExchangeAccounts;
  TaskAccountId? _usingSharedAccount;
  StudioMailAccountNavigationTarget? _initialAccountSource;
  StudioMailAccountNavigationTarget? _expectedAccount;
  StudioMailAccountNavigationTarget? _connectionTarget;
  StudioMailLocalAccountStore? _connectionDirectory;
  bool _showMessage = false;
  bool _needsRefresh = false;
  int _mailboxGeneration = 0;
  Future<void>? _pendingFlagWrite;
  _SubmissionStorage? _submissionStorage;

  /// Server copies of drafts are written one after another, in the background.
  Future<void> _serverDraftWork = Future<void>.value();
  MailCancellationSource? _bulkCancellation;
  MailBulkFlagReport? _bulkReport;
  Map<MailRemoteIdentity, String> _bulkSubjects = const {};
  String? _error;
  ({Uri endpoint, Duration timeout})? _activeSyncLock;
  String? _notice;
  String? _localAccountWarning;
  String? _cacheViewWarning;
  String? _cacheBodyWarning;
  String? get _cacheWarning => _cacheViewWarning ?? _cacheBodyWarning;
  String _sender = '';
  int _serial = 0;
  MailAccountId? _bgSyncAccount;

  void _registerBackgroundSync(
    MailProvider provider,
    MailMailboxId inboxId,
    String label,
  ) {
    _unregisterBackgroundSync();
    final id = provider.account;
    _bgSyncAccount = id;
    StudioBackgroundSyncService.instance.registerAccount(id, (
      bgLease, {
      folderId,
    }) async {
      if (!mounted || !identical(_provider, provider)) return 0;
      final target = folderId != null
          ? MailMailboxId(folderId, account: inboxId.account)
          : (_mailbox?.id ?? inboxId);
      final res = await provider.fetchHeaders(
        target,
        limit: _pageSize,
        lease: bgLease,
      );
      if (res case MailSuccess(:final value)) {
        final previousIds = {for (final h in _headers) h.id};
        final delta = value.messages
            .where((h) => !previousIds.contains(h.id))
            .length;
        if (mounted &&
            identical(_provider, provider) &&
            _mailbox?.id == target) {
          setState(() {
            _headers = value.messages;
            _next = value.next;
          });
        }
        return delta > 0 ? delta : value.messages.length;
      }
      return 0;
    });
    StudioBackgroundSyncService.instance.coordinator.addAccount(
      account: id,
      label: label.isNotEmpty ? label : _title,
      provider: provider,
    );
  }

  void _unregisterBackgroundSync() {
    final id = _bgSyncAccount;
    if (id == null) return;
    _bgSyncAccount = null;
    StudioBackgroundSyncService.instance.unregisterAccount(id);
    StudioBackgroundSyncService.instance.coordinator.removeAccount(id);
  }

  bool get _cloud => widget.cloudService != null;
  bool get _jmap => widget.jmapMode;
  bool get _pop3 => widget.pop3Mode;
  MailProviderKind get _providerKind => _jmap
      ? MailProviderKind.jmap
      : _pop3
      ? MailProviderKind.pop3
      : switch (widget.cloudService) {
          MailCloudService.gmail => MailProviderKind.gmail,
          MailCloudService.microsoft365 => MailProviderKind.graph,
          null => MailProviderKind.ews,
        };
  String get _title => _jmap
      ? 'JMAP'
      : _pop3
      ? 'POP3'
      : switch (widget.cloudService) {
          MailCloudService.gmail => 'Gmail',
          MailCloudService.microsoft365 => 'Microsoft 365 / Outlook',
          null => widget.strings.ewsTitle,
        };

  @override
  void initState() {
    super.initState();
    _prefillAccount();
    _prefillClientId();
    final storage = _sharedStorage;
    if (!_cloud && storage != null) {
      studioProductivityAccountChanges.addListener(_sharedAccountsChanged);
      storage.addListener(_sharedAccountsChanged);
      _savedExchangeAccounts = _jmap
          ? StudioMailAccountNavigationTarget.savedJmap(
              storage,
              allowKeychainPrompt: false,
            )
          : _pop3
          ? StudioMailAccountNavigationTarget.savedPop3(
              storage,
              allowKeychainPrompt: false,
            )
          : StudioMailAccountNavigationTarget.savedExchange(
              storage,
              allowKeychainPrompt: false,
            );
    }
    _scheduleSavedSignIn();
  }

  /// Runs while a saved account signs in by itself. The sign-in form stays
  /// hidden until that fails or takes unusually long.
  Object? _savedSignIn;
  Timer? _savedSignInLimit;

  void _endSavedSignIn(Object ticket) {
    if (!identical(_savedSignIn, ticket)) return;
    _savedSignInLimit?.cancel();
    _savedSignIn = null;
    if (mounted) setState(() {});
  }

  void _limitSavedSignIn(Object ticket, Duration limit) {
    if (!identical(_savedSignIn, ticket)) return;
    _savedSignInLimit?.cancel();
    _savedSignInLimit = Timer(limit, () => _endSavedSignIn(ticket));
  }

  void _scheduleSavedSignIn() {
    _savedSignInLimit?.cancel();
    _savedSignIn = null;
    final selected = _expectedAccount;
    if (_cloud || !widget.autoConnectSaved || selected == null) return;
    final ticket = _savedSignIn = Object();
    // A locked credential store must not keep anyone from typing a password.
    _limitSavedSignIn(ticket, const Duration(seconds: 3));
    bool current() =>
        mounted &&
        identical(_expectedAccount, selected) &&
        _password.text.isEmpty &&
        !_blocked &&
        !_connected;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!current()) return;
        if (selected.sharedExchangeId == null) {
          // Mail's own record has no password when the account was added in
          // Connections. Sign in through that account instead.
          final saved = await _savedExchangeAccounts;
          if (!current()) return;
          final shared = saved
              ?.where((target) => target.record.id == selected.record.id)
              .firstOrNull;
          if (shared != null) _expectedAccount = shared;
        }
        _limitSavedSignIn(ticket, const Duration(seconds: 15));
        await _connect(quietIfMissing: true);
      } finally {
        _endSavedSignIn(ticket);
      }
    });
  }

  void _sharedAccountsChanged() {
    final active = _usingSharedAccount;
    final storage = _sharedStorage;
    if (storage == null) return;
    final revision = storage.revision;
    final reading = StudioMailAccountNavigationTarget.savedExchangeStatus(
      storage,
      allowKeychainPrompt: false,
    );
    final accounts = reading.then((result) => result.accounts);
    setState(() {
      _savedExchangeAccounts = accounts;
    });
    if (active == null) return;
    unawaited(() async {
      final available = await reading;
      if (!mounted ||
          _usingSharedAccount != active ||
          !identical(accounts, _savedExchangeAccounts)) {
        return;
      }
      if (_sharedVaultRevision != revision ||
          (!available.unavailable &&
              !available.accounts.any(
                (row) =>
                    row.sharedExchangeId == active &&
                    row.identity.account == _draftIdentity?.account,
              ))) {
        _usingSharedAccount = null;
        if (_session != null) await _disconnectFromUi();
      }
    }());
  }

  int? _sharedVaultRevision;

  Future<void> _useSavedExchange(
    StudioMailAccountNavigationTarget target,
  ) async {
    if (_blocked || _connected || widget.initialAccount != null) return;
    _prefillAccount(target);
    await _connect();
  }

  void _prefillClientId() {
    _clientId.text =
        widget.initialClientId ??
        switch (widget.cloudService) {
          MailCloudService.gmail => const String.fromEnvironment(
            'CRISPOFFICE_GOOGLE_CLIENT_ID',
          ),
          MailCloudService.microsoft365 => const String.fromEnvironment(
            'CRISPOFFICE_MICROSOFT_CLIENT_ID',
          ),
          null => '',
        };
  }

  void _prefillAccount([StudioMailAccountNavigationTarget? saved]) {
    final target = saved ?? widget.initialAccount;
    _initialAccountSource = widget.initialAccount;
    _expectedAccount = target;
    _useSavedPassword = true;
    _rememberEwsPassword = false;
    _password.clear();
    _email.clear();
    _endpoint.clear();
    _domain.clear();
    _login.clear();
    _tenant.text = 'common';
    if (target != null && target.provider == _providerKind) {
      _email.text = target.identity.sender;
      if (target.provider == MailProviderKind.ews) {
        _endpoint.text = target.identity.endpoint;
        _domain.text = target.ewsDomain ?? '';
        _login.text = target.ewsLogin ?? '';
      } else if (target.provider == MailProviderKind.jmap ||
          target.provider == MailProviderKind.pop3) {
        _endpoint.text = target.identity.endpoint;
        _login.text = target.identity.login;
      } else if (target.provider == MailProviderKind.graph) {
        _tenant.text = target.graphTenant ?? 'common';
      }
    }
  }

  @override
  void didUpdateWidget(covariant StudioMailEwsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inboxActive != widget.inboxActive) {
      _inboxActivation++;
      if (!widget.inboxActive) {
        _mailboxCapture?.cancelBodyPrefetch();
        _offlineHistory.cancel();
      }
    }
    if (!identical(oldWidget.initialAccount, widget.initialAccount) ||
        !identical(oldWidget.localAccountStore, widget.localAccountStore) ||
        !identical(oldWidget.draftStoreFactory, widget.draftStoreFactory) ||
        oldWidget.cloudService != widget.cloudService ||
        oldWidget.jmapMode != widget.jmapMode ||
        oldWidget.pop3Mode != widget.pop3Mode ||
        oldWidget.initialClientId != widget.initialClientId) {
      // The host replaced a routing or storage dependency. Retire pending
      // callbacks and keep a late owner in the release queue before allowing
      // explicit sign-in with the new settings.
      _accountEpoch++;
      _disconnect(
        forNavigation: true,
        deferLocalClose:
            _retiredDraftStore != null ||
            _navigationClosing != null ||
            _mailboxViewReleaseFailed,
      );
      _navigating = false;
      _routeRetired = false;
      if (_retiredDraftStore != null || _mailboxViewReleaseFailed) {
        _error = widget.strings.mailAccountNavigationReleaseFailed;
      }
      _prefillAccount();
      _scheduleSavedSignIn();
      if (oldWidget.cloudService != widget.cloudService ||
          oldWidget.initialClientId != widget.initialClientId) {
        _prefillClientId();
      }
    }
  }

  void _closeCloud() {
    final provider = _cloudProvider;
    final offline = _cloudOfflineProvider;
    final tokens = _tokens;
    _cloudProvider = null;
    _cloudOfflineProvider = null;
    _openCloudOfflineProvider = null;
    _openCloudDownloadProvider = null;
    _tokens = null;
    for (final connection in [offline, provider]) {
      try {
        connection?.dispose();
      } on Object {
        /* Complete independent cleanup. */
      }
    }
    try {
      tokens?.dispose();
    } on Object {
      /* Never expose a credential error. */
    }
  }

  bool get _blocked => _busy || _workspaceBlocked;

  bool get _workspaceBlocked =>
      _dialogOpen ||
      _navigating ||
      _routeRetired ||
      _retiredDraftStore != null ||
      _mailboxViewReleaseFailed ||
      _draftAdmission != null ||
      _unreleasedDraftStores.isNotEmpty;
  bool get _canOpenCachedDuringRefresh =>
      _foregroundHeaderRefresh != null &&
      _mailboxCapture != null &&
      !_needsRefresh &&
      !_showingUnverifiedFolder &&
      !_workspaceBlocked &&
      _outboxFolder == null;

  bool get _canSend => _capabilities.supports(MailCapability.send);

  bool get _canArchive => widget.cloudService == MailCloudService.gmail
      ? _capabilities.supports(MailCapability.archive) &&
            _mailbox?.id.value == 'INBOX'
      : _capabilities.supports(MailCapability.move);
  bool? _isRead(MailHeaderRecord? header) => header == null
      ? null
      : _confirmedRead[header.remote] ?? header.flags?.isRead;
  bool? _isFlagged(MailHeaderRecord? header) => header == null
      ? null
      : _confirmedFlagged[header.remote] ?? header.flags?.isFlagged;
  bool _current(MailProvider provider, MailOperationLease lease) =>
      mounted &&
      identical(_provider, provider) &&
      lease.isCurrent &&
      identical(_initialAccountSource, widget.initialAccount) &&
      (_connectionTarget == null ||
          identical(_connectionDirectory, _localAccounts));

  Future<bool> _prepareConnection(StudioMailDraftAccount identity) async {
    final target = _expectedAccount;
    final directory = _localAccounts;
    final epoch = ++_accountEpoch;
    final service = widget.cloudService;
    bool current() =>
        mounted &&
        epoch == _accountEpoch &&
        identical(target, _expectedAccount) &&
        identical(_initialAccountSource, widget.initialAccount) &&
        identical(directory, _localAccounts) &&
        service == widget.cloudService &&
        !_connected &&
        !_navigating &&
        !_routeRetired;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _connectionTarget = target;
      _connectionDirectory = directory;
    });
    try {
      target?.requireMatches(identity);
    } on Object {
      if (current()) {
        setState(() {
          _busy = false;
          _error = widget.strings.mailAccountNavigationIdentityMismatch;
        });
      }
      return false;
    }
    try {
      await _draftAdmission;
      if (!current()) return false;
      await _requireReleasedDraftStores();
      if (!current()) return false;
      if (target != null) {
        if (directory == null || target.provider != _providerKind) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.permissionDenied,
          );
        }
        await target.validateCurrent(directory);
      }
      if (!current()) return false;
      if (widget.claimWorkspaceAccount?.call(identity) == false) {
        setState(() {
          _busy = false;
          _error = widget.strings.mailAccountAlreadyOpen;
        });
        return false;
      }
      return true;
    } on Object catch (error) {
      if (current()) {
        setState(() {
          _busy = false;
          _error = error is _AccountOwnerReleaseFailure
              ? widget.strings.mailAccountNavigationReleaseFailed
              : widget.strings.mailAccountNavigationChanged;
        });
      }
      return false;
    }
  }

  Future<void> _validateActiveAccount() async {
    final target = _connectionTarget;
    if (target == null) return;
    final directory = _connectionDirectory;
    final identity = _draftIdentity;
    bool current() =>
        directory != null &&
        identity != null &&
        identical(target, _expectedAccount) &&
        identical(target, _connectionTarget) &&
        identical(_initialAccountSource, widget.initialAccount) &&
        identical(directory, _localAccounts) &&
        target.provider == _providerKind;
    if (directory == null || identity == null || !current()) {
      throw const _AccountNavigationExpired();
    }
    try {
      target.requireMatches(identity);
      await target.validateCurrent(directory);
    } on Object {
      throw const _AccountNavigationExpired();
    }
    if (!current()) throw const _AccountNavigationExpired();
  }

  T _value<T>(MailResult<T> result) => switch (result) {
    MailSuccess<T>(:final value) => value,
    MailFailure<T>(:final problem) => throw _EwsUiFailure(problem),
  };

  String _problem(MailProblem problem, String fallback) {
    if (problem.requiredDeviceInactivityLock case final timeout?) {
      return widget.strings.ewsActiveSyncLockRequired(timeout.inSeconds);
    }
    final delay = problem.retryAfter;
    if (_cloud && delay != null && delay > Duration.zero) {
      return widget.strings.mailCloudRetryAfter(
        (delay.inMilliseconds + 999) ~/ 1000,
      );
    }
    return switch (problem.code) {
      MailProblemCode.authenticationRequired =>
        _cloud
            ? widget.strings.mailCloudAuthenticationFailed
            : widget.strings.ewsAuthenticationFailed,
      MailProblemCode.permissionDenied =>
        _cloud
            ? widget.strings.mailCloudAccessFailed
            : _readerConfiguration?.usesActiveSync == true
            ? widget.strings.ewsActiveSyncAccessFailed
            : widget.strings.ewsAccessFailed,
      MailProblemCode.unsupported =>
        _cloud
            ? widget.strings.mailCloudUnsupported
            : widget.strings.ewsUnsupported,
      MailProblemCode.quotaExceeded => widget.strings.ewsBudgetExceeded,
      _ => fallback,
    };
  }

  void _retire(MailReaderController? reader) {
    if (reader != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => reader.dispose());
    }
  }

  @override
  void dispose() {
    _unregisterBackgroundSync();
    _offlineDownloads.dispose();
    _savedSignInLimit?.cancel();
    _offlineHistory.dispose();
    _cancelMailPolling();
    _pollLog.dispose();
    _inboxChecks.dispose();
    _fetchActivity.dispose();
    _folderActivity.dispose();
    if (!_cloud) {
      studioProductivityAccountChanges.removeListener(_sharedAccountsChanged);
      _sharedStorage?.removeListener(_sharedAccountsChanged);
    }
    _accountEpoch++;
    _bulkCancellation?.cancel(MailCancellationReason.disposed);
    final admitting = _draftAdmission != null;
    if (!admitting) {
      unawaited(
        _stopCachedView().catchError((Object _, StackTrace _) {
          // Retained observation handles still prevent a failed drain from
          // releasing its storage owner during best-effort widget disposal.
        }),
      );
    }
    _offlineHistory.cancel();
    _mailboxCapture?.dispose();
    _session?.dispose();
    if (admitting) _retireAdmittingView();
    _credentials?.clear();
    _releaseOrganizerExchange?.call();
    _releaseOrganizerExchange = null;
    _closeCloud();
    _reader?.dispose();
    _reader = null;
    _draft = null;
    if (admitting) {
      // The admission continuation owns its late candidate and observer drain.
      // Do not race it with a second, best-effort close during disposal.
      _retiredDraftStore ??= _draftStore;
    } else {
      unawaited(_closeDraftStore(_draftStore));
      if (_navigationClosing == null) {
        unawaited(_closeDraftStore(_retiredDraftStore));
      }
    }
    _draftStore = null;
    _headers = const [];
    _confirmedRead.clear();
    _confirmedFlagged.clear();
    _password.clear();
    for (final controller in [
      _endpoint,
      _email,
      _login,
      _domain,
      _password,
      _clientId,
      _tenant,
      _clientSecret,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  StudioMailDraftAccount _ewsIdentity() {
    final sender = _email.text.trim();
    if (!StudioMailDraft.isSupportedAddress(sender)) {
      throw const FormatException();
    }
    return StudioMailDraftAccount(
      provider: 'ews',
      endpoint: Uri.parse(_endpoint.text.trim()).toString(),
      login: jsonEncode([
        _domain.text.trim(),
        _login.text.trim().isEmpty ? sender : _login.text.trim(),
      ]),
      sender: sender,
    );
  }

  Uri? _activeSyncAlternative(String address) {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !const {
          '',
          '/',
          '/ews/exchange.asmx',
        }.contains(uri.path.toLowerCase())) {
      return null;
    }
    return uri.replace(path: '/Microsoft-Server-ActiveSync');
  }

  void _selectActiveSync(Uri endpoint) {
    if (_blocked ||
        _connected ||
        _activeSyncAlternative(_endpoint.text) != endpoint) {
      return;
    }
    setState(() {
      // The new route has its own saved account and credentials. Leave the
      // original account intact even when switching from a saved connection.
      _accountEpoch++;
      _expectedAccount = null;
      _useSavedPassword = false;
      _endpoint.text = endpoint.toString();
      _activeSyncLock = null;
      _error = null;
      _notice = null;
    });
  }

  MailEwsConfiguration _ewsConfiguration(
    StudioMailDraftAccount identity, {
    MailEwsAuthentication? savedAuthentication,
  }) => MailEwsConfiguration(
    account: identity.account,
    endpoint: Uri.parse(identity.endpoint),
    username: _login.text.trim().isEmpty ? identity.sender : _login.text.trim(),
    domain: _domain.text.trim(),
    mailboxAddress: identity.sender,
    verifyActiveSyncInactivityLock: verifyStudioExchangeInactivityLock,
    activeSyncStateStore: studioActiveSyncStateStore,
    authentication:
        MailEwsConfiguration.isActiveSyncEndpoint(Uri.parse(identity.endpoint))
        ? MailEwsAuthentication.basic
        : _expectedAccount?.sharedExchangeId == null
        ? savedAuthentication ?? _authentication
        : MailEwsAuthentication.ntlm,
    credential: MailCredentialReference(
      account: identity.account,
      key: 'session-password',
    ),
  );

  Future<StudioMailEwsCredentialSnapshot> _openEwsCredential(
    StudioCredentialStorage storage,
    StudioMailDraftAccount identity,
    MailEwsAuthentication authentication, {
    required bool Function() current,
    bool forRemoval = false,
    bool allowUnlock = true,
  }) async {
    await storage.loadSelection();
    final revision = storage.revision;
    if (!mounted || !current()) throw StateError('Exchange setup changed.');
    if (storage.mode == StudioCredentialMode.encryptedVault &&
        !storage.vaultUnlocked) {
      if (!allowUnlock) {
        throw StateError('Exchange credential store is locked.');
      }
      final unlocked = await unlockStudioCredentialVault(
        context,
        manager: storage,
        strings: widget.strings,
      );
      if (unlocked == StudioVaultUnlockOutcome.cancelled) {
        throw StateError('Exchange credential use cancelled.');
      }
    }
    if (!current() || storage.revision != revision) {
      throw StateError('Exchange credential selection changed.');
    }
    return StudioMailEwsCredentials(
      storage,
    ).open(identity, authentication, forRemoval: forRemoval);
  }

  Future<void> _forgetEwsCredential() async {
    final storage = _sharedStorage;
    if (_blocked ||
        storage == null ||
        _expectedAccount?.sharedExchangeId != null) {
      return;
    }
    final StudioMailDraftAccount identity;
    final MailEwsConfiguration configuration;
    try {
      identity = _ewsIdentity();
      _expectedAccount?.requireMatches(identity);
      configuration = _ewsConfiguration(identity);
    } on Object {
      setState(() => _error = widget.strings.ewsInvalidSettings);
      return;
    }
    final epoch = _accountEpoch;
    final source = widget.initialAccount;
    final revision = storage.revision;
    bool current() =>
        mounted &&
        epoch == _accountEpoch &&
        identical(source, widget.initialAccount) &&
        identical(storage, _sharedStorage);
    setState(() {
      _dialogOpen = true;
      _error = null;
      _notice = null;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(widget.strings.ewsForgetSavedPassword),
          content: Text(
            [
              identity.sender,
              identity.endpoint,
              [
                if (configuration.domain.isNotEmpty) configuration.domain,
                configuration.username,
              ].join(' · '),
              configuration.authentication == MailEwsAuthentication.basic
                  ? widget.strings.ewsBasic
                  : widget.strings.ewsNtlm,
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(widget.strings.cancel),
            ),
            FilledButton(
              key: const ValueKey('ews-confirm-forget-password'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(widget.strings.ewsForgetSavedPassword),
            ),
          ],
        ),
      );
      if (confirmed != true || !current()) return;
      if (revision != storage.revision) {
        throw StateError('Credential store changed.');
      }
      final snapshot = await _openEwsCredential(
        storage,
        identity,
        configuration.authentication,
        current: current,
        forRemoval: true,
      );
      if (!current()) return;
      await snapshot.forget(isCurrent: current);
      if (current()) {
        setState(() {
          _rememberEwsPassword = false;
          _notice = widget.strings.ewsSavedPasswordForgotten;
        });
      }
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.mailKeychainClearFailed);
      }
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _chooseEwsAccount() async {
    final directory = _localAccounts;
    if (_blocked || directory == null || widget.initialAccount != null) return;
    final epoch = _accountEpoch;
    bool current() =>
        mounted &&
        epoch == _accountEpoch &&
        widget.initialAccount == null &&
        identical(directory, _localAccounts);
    setState(() => _dialogOpen = true);
    try {
      final target = await showStudioMailAccountNavigation(
        context: context,
        strings: widget.strings,
        store: directory,
        isCurrent: current,
        provider: MailProviderKind.ews,
      );
      if (target != null && current()) {
        setState(() {
          _prefillAccount(target);
          _error = null;
          _notice = null;
        });
      }
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _openEwsCredentialSettings() async {
    final storage = _sharedStorage;
    if (_blocked || storage == null) return;
    final epoch = _accountEpoch;
    bool current() =>
        mounted && epoch == _accountEpoch && identical(storage, _sharedStorage);
    setState(() => _dialogOpen = true);
    try {
      await showStudioCredentialSettings(
        context,
        manager: storage,
        strings: widget.strings,
      );
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.ewsSavedCredentialUnavailable);
      }
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _enableExchangeInactivityLock() async {
    final request = _activeSyncLock;
    if (_blocked ||
        request == null ||
        Uri.tryParse(_endpoint.text.trim()) != request.endpoint) {
      return;
    }
    final epoch = _accountEpoch;
    setState(() => _busy = true);
    final applied = await applyStudioExchangeInactivityLock(request.timeout);
    if (!mounted || epoch != _accountEpoch) return;
    setState(() {
      _busy = false;
      if (applied) {
        _activeSyncLock = null;
        _error = null;
        _notice = widget.strings.ewsActiveSyncLockReady;
      } else {
        _error = widget.strings.ewsActiveSyncLockFailed;
      }
    });
  }

  Future<void> _connect({
    bool useRemembered = false,
    bool quietIfMissing = false,
  }) => runStudioMailOperation(() async {
    if (_blocked || _connected) return;
    if (_cloud) {
      await _connectCloud();
      return;
    }
    if (_jmap) {
      await _connectJmap(quietIfMissing: quietIfMissing);
      return;
    }
    if (_pop3) {
      await _connectPop3(quietIfMissing: quietIfMissing);
      return;
    }
    _activeSyncLock = null;
    final target = _expectedAccount;
    final sharedAccount = _useSavedPassword ? target?.sharedExchangeId : null;
    final sharedStorage = _sharedStorage;
    final sharedRevision = sharedStorage?.revision;
    var password = _password.text;
    final lookupSaved =
        useRemembered ||
        (password.isEmpty && sharedStorage != null && sharedAccount == null);
    var remember =
        _rememberEwsPassword &&
        !lookupSaved &&
        target?.sharedExchangeId == null;
    if (quietIfMissing && sharedAccount == null && !lookupSaved) return;
    final StudioMailDraftAccount identity;
    MailEwsConfiguration configuration;
    try {
      identity = _ewsIdentity();
      configuration = _ewsConfiguration(identity);
      if (sharedAccount == null &&
          !lookupSaved &&
          !StudioMailEwsCredentials.validPassword(password)) {
        throw const FormatException();
      }
    } on Object {
      setState(() => _error = widget.strings.ewsInvalidSettings);
      return;
    }
    if (!await _prepareConnection(identity)) return;
    StudioMailEwsCredentialSnapshot? savedCredential;
    // A typed password must also replace an existing saved one: a password
    // changed at the server otherwise left the stale secret in place, and the
    // next launch kept failing the saved-password connect.
    final bool probeSavedCredential =
        password.isNotEmpty &&
        !lookupSaved &&
        !remember &&
        sharedStorage != null &&
        target?.sharedExchangeId == null;
    if (lookupSaved || remember || probeSavedCredential) {
      final epoch = _accountEpoch;
      bool current() =>
          mounted &&
          epoch == _accountEpoch &&
          identical(sharedStorage, _sharedStorage) &&
          identical(_expectedAccount, target) &&
          identical(_initialAccountSource, widget.initialAccount);
      try {
        if (sharedStorage == null || sharedRevision != sharedStorage.revision) {
          throw StateError('Credential store changed.');
        }
        final authentication = configuration.authentication;
        var opened = await _openEwsCredential(
          sharedStorage,
          identity,
          authentication,
          current: current,
          allowUnlock: !quietIfMissing && (lookupSaved || remember),
        );
        if (!current()) return;
        // Directory records identify an exact route but predate storing the
        // authentication choice. Reuse an existing credential's own method.
        if (lookupSaved &&
            opened.password == null &&
            !configuration.usesActiveSync) {
          final alternative = authentication == MailEwsAuthentication.basic
              ? MailEwsAuthentication.ntlm
              : MailEwsAuthentication.basic;
          opened = await _openEwsCredential(
            sharedStorage,
            identity,
            alternative,
            current: current,
            allowUnlock: !quietIfMissing,
          );
          if (!current()) return;
          if (sharedStorage.revision != sharedRevision) {
            throw StateError('Credential store changed.');
          }
          if (opened.password != null) {
            configuration = _ewsConfiguration(
              identity,
              savedAuthentication: alternative,
            );
          }
        }
        if (lookupSaved) {
          password =
              opened.password ?? (throw StateError('No saved credential.'));
          _authentication = configuration.authentication;
        }
        savedCredential = opened;
        if (probeSavedCredential && opened.password != null) {
          // The account already opted into a saved sign-in; rotate it to the
          // password that just authenticated.
          remember = true;
        }
      } on Object {
        if (!current()) return;
        if (lookupSaved) {
          setState(() {
            _busy = false;
            if (!quietIfMissing) {
              _error = widget.strings.ewsSavedCredentialUnavailable;
            }
          });
          return;
        }
      }
    }
    if (sharedAccount != null) {
      final epoch = _accountEpoch;
      bool current() =>
          mounted &&
          epoch == _accountEpoch &&
          identical(_expectedAccount, target);
      try {
        password = await target!.loadSharedExchangePassword();
        if (!current()) return;
        if (sharedStorage?.revision != sharedRevision) {
          throw const StudioMailDraftStoreException(
            MailProblemCode.staleOperation,
          );
        }
      } on Object {
        if (current()) {
          setState(() {
            _busy = false;
            _error = widget.strings.mailAccountNavigationChanged;
          });
        }
        return;
      }
    }
    _usingSharedAccount = target?.sharedExchangeId;
    _sharedVaultRevision = sharedRevision;
    final credentials = _SessionCredentials(
      MailCredentialRecord(
        reference: configuration.credential,
        opaqueData: MailBytes(utf8.encode(password)),
      ),
    );
    final session = MailAccountSession(configuration.account);
    MailEwsProvider provider;
    try {
      provider =
          widget.providerFactory?.call(configuration, credentials) ??
          createMailEwsProvider(
            configuration: configuration,
            credentialStore: credentials,
          );
      if (provider.account != configuration.account) {
        throw const FormatException();
      }
    } on Object {
      credentials.clear();
      session.dispose();
      setState(() {
        _busy = false;
        _error = widget.strings.mailConnectionFailed;
      });
      return;
    }
    final lease = session.begin();
    setState(() {
      _provider = provider;
      _submission = provider;
      _session = session;
      _credentials = credentials;
      _readerConfiguration = configuration;
      final contacts =
          widget.contactProviderFactory ??
          (widget.providerFactory == null ? createStudioContactProvider : null);
      _contactSuggestions = contacts == null
          ? null
          : StudioContactSuggestions(
              contacts(configuration, credentials),
              session,
            );
      _bodyPrefetchConfiguration = widget.providerFactory == null
          ? configuration
          : null;
      _draftIdentity = identity;
      _busy = true;
      _error = null;
      _notice = null;
    });
    final snapshot = savedCredential;
    await _establish(
      provider,
      session,
      lease,
      identity.sender,
      onConnected: () {
        if (_connected && _current(provider, lease)) {
          _releaseOrganizerExchange = registerStudioOrganizerExchange(
            StudioOrganizerExchangeRoute(
              identity,
              configuration.username,
              configuration.domain,
              configuration.authentication,
              () async {
                if (!mounted ||
                    !identical(session, _session) ||
                    session.isDisposed ||
                    sharedStorage?.revision != sharedRevision) {
                  return null;
                }
                final result = await credentials.load(configuration.credential);
                if (!mounted ||
                    !identical(session, _session) ||
                    session.isDisposed ||
                    sharedStorage?.revision != sharedRevision) {
                  return null;
                }
                return switch (result) {
                  MailSuccess(:final value) =>
                    value == null
                        ? null
                        : utf8.decode(value.opaqueData.copyBytes()),
                  _ => null,
                };
              },
            ),
          );
        }
      },
      validateCredential: lookupSaved ? snapshot!.checkCurrent : null,
      saveCredential: remember
          ? (current) async {
              try {
                if (snapshot == null) return false;
                await snapshot.save(password, isCurrent: current);
                return true;
              } on Object {
                return false;
              }
            }
          : null,
    );
  });

  Future<void> _establish(
    MailProvider provider,
    MailAccountSession session,
    MailOperationLease lease,
    String sender, {
    VoidCallback? onConnected,
    Future<void> Function()? validateCredential,
    Future<bool> Function(bool Function())? saveCredential,
  }) async {
    try {
      await _validateActiveAccount();
      await validateCredential?.call();
      if (!_current(provider, lease)) return;
      final capabilities = await provider.capabilities(lease);
      if (!_current(provider, lease)) return;
      final supported = _value(capabilities);
      if (!supported.supports(MailCapability.mail)) {
        throw const _EwsUiFailure(MailProblem(MailProblemCode.unsupported));
      }
      await _validateActiveAccount();
      if (!_current(provider, lease)) return;
      final folders = await provider.listMailboxes(lease);
      if (!_current(provider, lease)) return;
      var boxes = _value(folders);
      if (boxes.isEmpty) {
        throw const _EwsUiFailure(MailProblem(MailProblemCode.unavailable));
      }
      if (_knownInbox(boxes) == null && provider is MailCloudInboxResolver) {
        final resolved = await (provider as MailCloudInboxResolver)
            .resolveInbox(lease);
        if (!_current(provider, lease)) return;
        if (resolved case MailSuccess<MailMailboxId?>(value: final id?)) {
          boxes = [
            for (final box in boxes)
              if (box.id == id) _withInboxRole(box) else box,
          ];
        }
      }
      final inbox = _knownInbox(boxes) ?? boxes.first;
      await _validateActiveAccount();
      await validateCredential?.call();
      bool current() => _current(provider, lease);
      if (!current()) return;
      // The provider already authenticated and listed this mailbox. Commit
      // the requested password independently of the first header refresh.
      final saved = await saveCredential?.call(current);
      if (!current()) return;
      setState(() {
        _usedHeaderCursors.clear();
        _confirmedRead.clear();
        _confirmedFlagged.clear();
        _connected = true;
        _capabilities = supported;
        _busy = true;
        _refreshingHeaders = true;
        _sender = sender;
        _mailboxes = boxes;
        _sentFolder = boxes.where(_isSentFolder).firstOrNull;
        _mailbox = inbox;
        _headers = const [];
        _recentFolderHeaders.clear();
        _showingUnverifiedFolder = false;
        _next = null;
        _password.clear();
        _clientSecret.clear();
        _rememberEwsPassword = false;
      });
      unawaited(_inboxChecks.attach(provider.account.value));
      final response = await _fetchActivity.run(
        MailMessageFetchStage.openingFolder,
        () => provider.fetchHeaders(inbox.id, limit: _pageSize, lease: lease),
      );
      if (!_current(provider, lease)) return;
      final page = _value(response);
      _validateHeaderPage(page, inbox.id, limit: _pageSize);
      await _validateActiveAccount();
      await validateCredential?.call();
      if (!_current(provider, lease)) return;
      unawaited(_inboxChecks.succeeded());
      setState(() {
        _headers = page.messages;
        _next = page.next;
      });
      _registerBackgroundSync(provider, inbox.id, sender);
      await _restoreDraftStore(provider, session, lease);
      await _validateActiveAccount();
      if (!_current(provider, lease)) return;
      onConnected?.call();
      if (_current(provider, lease)) {
        // The selected sign-in intent is fulfilled. Remembering this successful
        // connection may advance its directory revision; later explicit
        // reconnects must not reject that revision as a stale pending choice.
        _expectedAccount = null;
        _connectionTarget = null;
        _connectionDirectory = null;
        setState(() {
          _busy = false;
          _refreshingHeaders = false;
          if (saved == false) _notice = widget.strings.mailKeychainSaveFailed;
        });
        _attachOfflineDownloads(provider, lease);
        final source = widget.unifiedInboxSource;
        if (source != null && _knownInbox(_mailboxes)?.id == inbox.id) {
          source.attach(
            inbox.id,
            label: sender,
            refresh: () => _pollInbox(fromUnified: true),
            scheduledRefresh: () async {
              if (_pollMinutes != 0) await _pollInbox(fromUnified: true);
            },
            openAccountMessage: _openUnifiedMessage,
            flagCommand: _applyUnifiedFlag,
            store: _mailboxCapture?.store,
          );
          source.update(inbox.id, page.messages, hasOlder: page.next != null);
        }
        unawaited(_startMailPolling(provider, lease, inbox));
      }
    } on Object catch (error) {
      if (!_current(provider, lease)) return;
      if (error is _AccountNavigationExpired) {
        _disconnect(
          forNavigation: true,
          deferLocalClose: _retiredDraftStore != null,
        );
        setState(() {
          _navigating = false;
          _error = _retiredDraftStore == null
              ? widget.strings.mailAccountNavigationChanged
              : widget.strings.mailAccountNavigationReleaseFailed;
        });
        return;
      }
      final configuration = _readerConfiguration;
      final message = error is _EwsUiFailure
          ? _problem(error.problem, widget.strings.mailConnectionFailed)
          : widget.strings.mailConnectionFailed;
      final timeout = error is _EwsUiFailure
          ? error.problem.requiredDeviceInactivityLock
          : null;
      _disconnect();
      setState(() {
        if (configuration != null && timeout != null) {
          _activeSyncLock = (
            endpoint: configuration.endpoint,
            timeout: timeout,
          );
        }
        _error = message;
      });
    }
  }

  MailMailbox? _knownInbox(List<MailMailbox> boxes) =>
      boxes.where((box) => box.isInbox).firstOrNull ??
      boxes
          .where(
            (box) => const {
              'inbox',
              'posteingang',
              'علبة الوارد',
            }.contains(box.displayName.trim().toLowerCase()),
          )
          .singleOrNull;

  MailMailbox _withInboxRole(MailMailbox mailbox) => MailMailbox(
    id: mailbox.id,
    displayName: mailbox.displayName,
    isLabel: mailbox.isLabel,
    isInbox: true,
    totalCount: mailbox.totalCount,
  );

  Future<void> _connectJmap({bool quietIfMissing = false}) async {
    final target = _expectedAccount;
    final sharedAccount = _useSavedPassword ? target?.sharedExchangeId : null;
    final sharedStorage = _sharedStorage;
    final sharedRevision = sharedStorage?.revision;
    var secret = _password.text;
    if (quietIfMissing && sharedAccount == null && secret.isEmpty) return;
    final endpointText = _endpoint.text.trim();
    final loginText = _login.text.trim();
    final emailText = _email.text.trim().isNotEmpty
        ? _email.text.trim()
        : loginText;
    late final StudioMailDraftAccount identity;
    late final MailJmapConfiguration configuration;
    try {
      final endpoint = Uri.parse(endpointText);
      identity = StudioMailDraftAccount(
        provider: 'jmap',
        endpoint: endpoint.toString(),
        login: loginText,
        sender: emailText,
      );
      configuration = MailJmapConfiguration(
        account: identity.account,
        sessionEndpoint: endpoint,
        username: loginText,
        credential: MailCredentialReference(
          account: identity.account,
          key: 'jmap-session',
        ),
        authentication: _jmapAuthentication,
        mailboxAddress: emailText,
      );
      if (sharedAccount == null && secret.isEmpty) {
        throw const FormatException();
      }
    } on Object {
      setState(() => _error = widget.strings.ewsInvalidSettings);
      return;
    }
    if (!await _prepareConnection(identity)) return;
    if (sharedAccount != null) {
      try {
        secret = await target!.loadSharedExchangePassword();
        if (!mounted || sharedStorage?.revision != sharedRevision) {
          return;
        }
      } on Object {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = widget.strings.mailAccountNavigationChanged;
          });
        }
        return;
      }
    }
    _usingSharedAccount = target?.sharedExchangeId;
    _sharedVaultRevision = sharedRevision;
    final credentials = _SessionCredentials(
      MailCredentialRecord(
        reference: configuration.credential,
        opaqueData: MailBytes(utf8.encode(secret)),
      ),
    );
    final session = MailAccountSession(configuration.account);
    final MailJmapProvider provider;
    try {
      provider =
          widget.jmapProviderFactory?.call(configuration, credentials) ??
          createMailJmapProvider(
            configuration: configuration,
            credentialStore: credentials,
          );
      if (provider.account != configuration.account) {
        throw const FormatException();
      }
    } on Object {
      credentials.clear();
      session.dispose();
      setState(() {
        _busy = false;
        _error = widget.strings.mailConnectionFailed;
      });
      return;
    }
    final lease = session.begin();
    setState(() {
      _provider = provider;
      _submission = provider;
      _session = session;
      _credentials = credentials;
      _draftIdentity = identity;
      _busy = true;
      _error = null;
      _notice = null;
    });
    await _establish(provider, session, lease, emailText);
  }

  Future<void> _connectPop3({bool quietIfMissing = false}) async {
    final target = _expectedAccount;
    final sharedAccount = _useSavedPassword ? target?.sharedExchangeId : null;
    final sharedStorage = _sharedStorage;
    final sharedRevision = sharedStorage?.revision;
    var secret = _password.text;
    if (quietIfMissing && sharedAccount == null && secret.isEmpty) return;
    final endpointText = _endpoint.text.trim();
    final loginText = _login.text.trim();
    final emailText = _email.text.trim().isNotEmpty
        ? _email.text.trim()
        : loginText;
    late final StudioMailDraftAccount identity;
    late final MailPop3Configuration configuration;
    try {
      final parsed = endpointText.contains('://')
          ? Uri.parse(endpointText)
          : Uri.parse('pop3s://$endpointText');
      final host = parsed.host.trim();
      if (host.isEmpty || loginText.isEmpty) throw const FormatException();
      final port = parsed.hasPort ? parsed.port : 995;
      final tls = parsed.scheme == 'pop3' || port == 110
          ? MailTlsMode.startTls
          : MailTlsMode.implicitTls;
      identity = StudioMailDraftAccount(
        provider: 'pop3',
        endpoint:
            '${tls == MailTlsMode.startTls ? 'pop3' : 'pop3s'}://$host:$port',
        login: loginText,
        sender: emailText,
      );
      configuration = MailPop3Configuration(
        account: identity.account,
        endpoint: MailServerEndpoint(host: host, port: port, tls: tls),
        username: loginText,
        credential: MailCredentialReference(
          account: identity.account,
          key: 'pop3-session',
        ),
      );
      if (sharedAccount == null && secret.isEmpty) {
        throw const FormatException();
      }
    } on Object {
      setState(() => _error = widget.strings.ewsInvalidSettings);
      return;
    }
    if (!await _prepareConnection(identity)) return;
    if (sharedAccount != null) {
      try {
        secret = await target!.loadSharedExchangePassword();
        if (!mounted || sharedStorage?.revision != sharedRevision) {
          return;
        }
      } on Object {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = widget.strings.mailAccountNavigationChanged;
          });
        }
        return;
      }
    }
    _usingSharedAccount = target?.sharedExchangeId;
    _sharedVaultRevision = sharedRevision;
    final credentials = _SessionCredentials(
      MailCredentialRecord(
        reference: configuration.credential,
        opaqueData: MailBytes(utf8.encode(secret)),
      ),
    );
    final session = MailAccountSession(configuration.account);
    final MailProvider provider;
    try {
      provider =
          widget.pop3ProviderFactory?.call(configuration, credentials) ??
          createMailPop3Provider(
            configuration: configuration,
            credentialStore: credentials,
          );
      if (provider.account != configuration.account) {
        throw const FormatException();
      }
    } on Object {
      credentials.clear();
      session.dispose();
      setState(() {
        _busy = false;
        _error = widget.strings.mailConnectionFailed;
      });
      return;
    }
    final lease = session.begin();
    setState(() {
      _provider = provider;
      _submission = null;
      _session = session;
      _credentials = credentials;
      _draftIdentity = identity;
      _busy = true;
      _error = null;
      _notice = null;
    });
    await _establish(provider, session, lease, emailText);
  }

  Future<void> _connectCloud() async {
    final sender = _email.text.trim();
    late final StudioMailDraftAccount identity;
    late final MailOAuthConfiguration authorization;
    late final MailCloudConfiguration configuration;
    try {
      authorization = MailOAuthConfiguration(
        service: widget.cloudService!,
        clientId: _clientId.text.trim(),
        tenant: _tenant.text.trim(),
        clientSecret: _clientSecret.text.isEmpty ? null : _clientSecret.text,
        includeCalendar: _includeCalendarScope,
        includeContacts: _includeContactsScope,
        includeMailboxSettings:
            widget.cloudService == MailCloudService.microsoft365 &&
            _includeMailboxSettingsScope,
      );
      identity = StudioMailDraftAccount(
        provider: widget.cloudService == MailCloudService.gmail
            ? 'gmail'
            : 'graph',
        endpoint: widget.cloudService == MailCloudService.gmail
            ? 'https://gmail.googleapis.com/gmail/v1'
            : 'https://graph.microsoft.com/v1.0',
        login: widget.cloudService == MailCloudService.gmail
            ? sender
            : jsonEncode([authorization.tenant, sender]),
        sender: sender,
      );
      configuration = MailCloudConfiguration(
        account: identity.account,
        service: widget.cloudService!,
        mailboxAddress: sender,
      );
    } on Object {
      setState(() => _error = widget.strings.mailCloudInvalidSettings);
      return;
    }
    if (!await _prepareConnection(identity)) return;
    final session = MailAccountSession(configuration.account);
    final lease = session.begin();
    final MailCloudLogSink? log = _diagnostics
        ? (event) => debugPrint(jsonEncode(event.toJson()))
        : null;
    bool current() =>
        mounted &&
        identical(_session, session) &&
        lease.isCurrent &&
        identical(_initialAccountSource, widget.initialAccount) &&
        (_connectionTarget == null ||
            identical(_connectionDirectory, _localAccounts));
    setState(() {
      _session = session;
      _draftIdentity = identity;
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final useMobileAuth =
          widget.mobileAuthenticate != null ||
          (widget.cloudAuthorizer == null && studioUsesMobileOAuth);
      final result = useMobileAuth
          ? await authorizeMobileMailCloud(
              configuration: authorization,
              account: configuration.account,
              redirectUri:
                  widget.mobileRedirectUri ??
                  studioDefaultMobileOAuthRedirectUri,
              authenticate:
                  widget.mobileAuthenticate ?? studioInvokeMobileWebAuth,
              lease: lease,
              log: log,
            )
          : await (widget.cloudAuthorizer ?? authorizeMailCloud)(
              configuration: authorization,
              account: configuration.account,
              openBrowser:
                  widget.openBrowser ??
                  (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
              lease: lease,
              log: log,
            );
      if (!current()) {
        if (result case MailSuccess<MailCloudTokenSource>(:final value)) {
          try {
            value.dispose();
          } on Object {
            /* Stale tokens must be retired. */
          }
        }
        return;
      }
      final tokens = _value(result);
      _tokens = tokens;
      await _validateActiveAccount();
      if (!current()) return;
      final accountTokens = _AccountCloudTokens(tokens, session);
      final foregroundFactory = widget.cloudProviderFactory;
      final offlineFactory = widget.offlineCloudProviderFactory;
      final provider = (foregroundFactory ?? createMailCloudProvider)(
        configuration: configuration,
        tokenSource: foregroundFactory == null ? accountTokens : tokens,
        log: log,
      );
      _cloudProvider = provider;
      if (offlineFactory != null) {
        _openCloudOfflineProvider = () => offlineFactory(
          configuration: configuration,
          tokenSource: accountTokens,
          log: log,
        );
        _openCloudDownloadProvider = _openCloudOfflineProvider;
      } else if (foregroundFactory == null) {
        _openCloudOfflineProvider = () => createMailCloudProvider(
          configuration: configuration,
          tokenSource: accountTokens,
          log: log,
        );
        _openCloudDownloadProvider = () => createMailCloudProvider(
          configuration: configuration,
          tokenSource: accountTokens,
          log: log,
        );
      }
      if (provider.account != configuration.account) {
        throw const FormatException();
      }
      setState(() {
        _provider = provider;
        _submission = provider;
      });
      await _establish(provider, session, lease, sender);
    } on Object catch (error) {
      if (!current()) return;
      session.dispose();
      _closeCloud();
      setState(() {
        _session = null;
        _provider = null;
        _submission = null;
        _busy = false;
        _clientSecret.clear();
        _error = error is _AccountNavigationExpired
            ? widget.strings.mailAccountNavigationChanged
            : error is _EwsUiFailure
            ? _problem(error.problem, widget.strings.mailCloudSignInFailed)
            : widget.strings.mailCloudSignInFailed;
      });
    }
  }

  Future<void> _disconnectFromUi() async {
    // A captured host callback may cancel this exact session during ordinary
    // modal review. Account selection and handoff have their own navigation fence.
    if (_session == null ||
        _navigating ||
        _routeRetired ||
        _retiredDraftStore != null ||
        _mailboxViewReleaseFailed) {
      return;
    }
    final epoch = ++_accountEpoch;
    bool current() => mounted && epoch == _accountEpoch;
    // Cancel provider work and the first-snapshot waiter before awaiting a
    // pending factory/load. Admission exclusively owns its candidate's cleanup.
    _disconnect(forNavigation: true, deferLocalClose: true);
    try {
      if (await _draftAdmission == false) {
        throw const _AccountOwnerReleaseFailure();
      }
      if (!current()) return;
      await _releaseRetiredAccount();
      _checkDraftStoresReleased();
    } on Object {
      if (current()) {
        setState(
          () => _error = widget.strings.mailAccountNavigationReleaseFailed,
        );
      }
    } finally {
      if (current()) setState(() => _navigating = false);
    }
  }

  void _disconnect({bool forNavigation = false, bool deferLocalClose = false}) {
    _unregisterBackgroundSync();
    _offlineDownloads.detach();
    _offlineHistory.reset();
    if (!forNavigation &&
        (_navigating || _routeRetired || _retiredDraftStore != null)) {
      return;
    }
    _cancelMailPolling();
    _inboxChecks.detach();
    _fetchActivity.clear();
    _usingSharedAccount = null;
    _sharedVaultRevision = null;
    if (!forNavigation) _accountEpoch++;
    final deferRelease = deferLocalClose || _draftAdmission != null;
    _mailboxGeneration++;
    _bulkCancellation?.cancel(MailCancellationReason.accountChanged);
    _bulkCancellation = null;
    _offlineHistory.cancel();
    _mailboxCapture?.dispose();
    _mailboxCapture = null;
    final draftStore = _draftStore;
    _draftStore = null;
    _draftIdentity = null;
    _connectionTarget = null;
    _connectionDirectory = null;
    _session?.dispose();
    _retireAdmittingView();
    _credentials?.clear();
    _releaseOrganizerExchange?.call();
    _releaseOrganizerExchange = null;
    _closeCloud();
    _folderActivity.clear();
    final old = _reader;
    setState(() {
      _outboxFolder = null;
      _session = null;
      _provider = null;
      _submission = null;
      _credentials = null;
      _bodyPrefetchConfiguration = null;
      _readerConfiguration = null;
      _activeSyncLock = null;
      _correspondents = null;
      _contactSuggestions = null;
      _capabilities = const MailCapabilities.none();
      _connected = false;
      _busy = false;
      _refreshingHeaders = false;
      _foregroundHeaderRefresh = null;
      _cacheOpenTicket = null;
      _openingFolder = null;
      _dialogOpen = false;
      _navigating = forNavigation;
      _mailboxes = const [];
      _sentFolder = null;
      _mailbox = null;
      _headers = const [];
      _recentFolderHeaders.clear();
      _showingUnverifiedFolder = false;
      _confirmedRead.clear();
      _confirmedFlagged.clear();
      _next = null;
      _selected = null;
      _reader = null;
      _draft = null;
      _submissionUncertain = false;
      _showMessage = false;
      _needsRefresh = false;
      _bulkReport = null;
      _bulkSubjects = const {};
      _password.clear();
      _clientSecret.clear();
      _usedHeaderCursors.clear();
      _error = null;
      _notice = null;
      _cacheViewWarning = null;
      _cacheBodyWarning = null;
      _sender = '';
    });
    _retire(old);
    if (deferRelease) {
      _retiredDraftStore ??= draftStore;
    } else {
      _draftStoreClosing = _draftStoreClosing.then(
        (_) => _closeDraftStore(draftStore),
      );
      unawaited(_draftStoreClosing);
    }
  }

  void _retireAdmittingView() {
    final view = _mailboxViewSession;
    if (_draftAdmission == null ||
        view == null ||
        _admissionViewClosing != null ||
        _navigationClosing != null) {
      return;
    }
    // close() retires the first-observation waiter synchronously. Keep this
    // exact attempt so admission can drain a watcher that never emitted, and
    // cannot retry a failed cancellation before the user sees the failure.
    final closing = view.close();
    _admissionViewClosing = closing;
    unawaited(closing.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }

  Future<void> _releaseRetiredAccount({bool retryFailed = false}) {
    if (_navigationClosing case final pending?) return pending;
    final releasing = () async {
      await _draftStoreClosing;
      final owner = _retiredDraftStore;
      // Retain both handles until their cleanup succeeds. Unlike best-effort
      // widget disposal, a visible account transition must report a failed
      // release and must not open the next account while the owner is held.
      final admissionViewClosing = _admissionViewClosing;
      try {
        await _stopCachedView(
          retryFailed: retryFailed,
          admissionClosing: admissionViewClosing,
        );
      } finally {
        if (identical(_admissionViewClosing, admissionViewClosing)) {
          _admissionViewClosing = null;
        }
      }
      await _pendingFlagWrite;
      final submission = _submissionStorage;
      if (submission != null && identical(submission.owner, owner)) {
        await submission.completed;
      }
      await owner?.close();
      if (identical(_retiredDraftStore, owner)) _retiredDraftStore = null;
    }();
    _navigationClosing = releasing;
    unawaited(
      releasing.then<void>(
        (_) {
          if (identical(_navigationClosing, releasing)) {
            _navigationClosing = null;
          }
        },
        onError: (Object _, StackTrace _) {
          if (identical(_navigationClosing, releasing)) {
            _navigationClosing = null;
          }
        },
      ),
    );
    return releasing;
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
      await _pendingFlagWrite;
      final submission = _submissionStorage;
      if (submission != null && identical(submission.owner, store)) {
        await submission.completed;
      }
      if (mailboxStore != null &&
          identical(_mailboxCapture?.store, mailboxStore)) {
        _mailboxCapture?.dispose();
        _mailboxCapture = null;
      }
      await store?.close();
      _unreleasedDraftStores.removeWhere((owner) => identical(owner, store));
    } on Object {
      // A custom owner may still hold an exclusive lease after failure. Keep
      // the reference and require an explicit retry before another sign-in.
      if (store != null &&
          !_unreleasedDraftStores.any((owner) => identical(owner, store))) {
        _unreleasedDraftStores.add(store);
      }
    }
  }

  Future<void> _requireReleasedDraftStores() async {
    try {
      await _navigationClosing;
    } on Object {
      throw const _AccountOwnerReleaseFailure();
    }
    await _draftStoreClosing;
    for (final store in List<StudioMailDraftStore>.of(_unreleasedDraftStores)) {
      await _closeDraftStore(store);
    }
    _checkDraftStoresReleased();
  }

  void _checkDraftStoresReleased() {
    if (_unreleasedDraftStores.isNotEmpty ||
        _mailboxViewReleaseFailed ||
        _retiredDraftStore != null) {
      throw const _AccountOwnerReleaseFailure();
    }
  }

  Future<bool> _restoreDraftStore(
    MailProvider provider,
    MailAccountSession session,
    MailOperationLease lease,
  ) async {
    if (_draftAdmission != null ||
        _navigating ||
        _routeRetired ||
        !_current(provider, lease)) {
      return false;
    }
    if (_draftStore != null) return true;
    final settled = Completer<bool>();
    var released = true;
    _draftAdmission = settled.future;
    try {
      return await _restoreDraftStoreForConnection(
        provider,
        session,
        lease,
        onReleaseFailure: () => released = false,
      );
    } finally {
      await _draftStoreClosing;
      if (_unreleasedDraftStores.isNotEmpty) released = false;
      if (identical(_draftAdmission, settled.future)) _draftAdmission = null;
      if (mounted) {
        setState(() {
          if (!released) {
            _error = _retiredDraftStore != null
                ? widget.strings.mailDraftStorageFailed
                : widget.strings.mailAccountNavigationReleaseFailed;
          }
        });
      }
      settled.complete(released);
    }
  }

  Future<bool> _restoreDraftStoreForConnection(
    MailProvider provider,
    MailAccountSession session,
    MailOperationLease lease, {
    required void Function() onReleaseFailure,
  }) async {
    if (!_current(provider, lease)) return false;
    if (_draftStore != null) return true;
    final identity = _draftIdentity;
    if (identity == null) return false;
    StudioMailDraftStore? candidate;
    var adopted = false;
    var failed = false;
    setState(() {
      _busy = true;
      _localAccountWarning = null;
    });
    try {
      await _requireReleasedDraftStores();
      if (!_current(provider, lease)) return false;
      await _validateActiveAccount();
      if (!_current(provider, lease)) return false;
      candidate = await (widget.draftStoreFactory ?? openStudioMailDraftStore)(
        identity,
      );
      await _validateActiveAccount();
      if (!_current(provider, lease)) return false;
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
      final restored = await candidate.load();
      await _validateActiveAccount();
      if (!_current(provider, lease)) return false;
      final mailboxOwner = switch (candidate) {
        StudioMailMailboxStoreOwner owner => owner,
        _ => null,
      };
      if (mailboxOwner != null) {
        final owner = candidate;
        await _stopCachedView();
        await _validateActiveAccount();
        if (!_current(provider, lease)) return false;
        _mailboxCapture?.dispose();
        _mailboxCapture = StudioMailMailboxCapture(
          store: mailboxOwner.mailboxStore,
          sourceAccount: provider.account,
          provider: identity.provider,
          isCurrent: () =>
              _current(provider, lease) &&
              (adopted
                  ? identical(owner, _draftStore)
                  : identical(owner, candidate)),
        );
        await _saveCachedView(provider, lease);
        await _validateActiveAccount();
        if (!_current(provider, lease)) return false;
      }
      final directory = _localAccounts;
      final target = _connectionTarget;
      if (target != null && candidate is StudioMailDraftCatalog) {
        try {
          if (directory == null) throw const _AccountNavigationExpired();
          // Cache setup is still owned by this admission. Adopt the draft only
          // after all asynchronous boundaries and the exact selected-route CAS.
          await target.rememberConnection(
            directory,
            identity,
            isCurrent: () =>
                _current(provider, lease) &&
                identical(target, _connectionTarget) &&
                identical(target, _expectedAccount) &&
                identical(_initialAccountSource, widget.initialAccount) &&
                identical(directory, _connectionDirectory) &&
                identical(directory, _localAccounts),
          );
        } on Object {
          throw const _AccountNavigationExpired();
        }
        if (!_current(provider, lease)) return false;
        // The atomic refresh advances the selected revision. All pre-adoption
        // validation is complete, so later checks must not reject our own write.
        _expectedAccount = null;
        _connectionTarget = null;
        _connectionDirectory = null;
      }
      adopted = true;
      setState(() {
        _draftStore = candidate;
        _draft = restored?.draft;
        _submissionUncertain = restored?.submissionUncertain ?? false;
        _error = _submissionUncertain
            ? widget.strings.mailSubmissionUncertain
            : null;
        if (restored != null) _notice = widget.strings.mailDraftRestored;
      });
      if (target == null &&
          directory != null &&
          candidate is StudioMailDraftCatalog) {
        try {
          await _validateActiveAccount();
          if (!_current(provider, lease)) return false;
          await directory.remember(identity);
        } on _AccountNavigationExpired {
          rethrow;
        } on Object {
          if (_current(provider, lease)) {
            setState(
              () => _localAccountWarning =
                  widget.strings.mailLocalAccountsSaveFailed,
            );
          }
        }
      }
      return _current(provider, lease);
    } on Object catch (error) {
      failed = true;
      if (error is _AccountNavigationExpired) rethrow;
      if (_current(provider, lease)) {
        setState(() => _error = widget.strings.mailDraftStorageFailed);
      }
      return false;
    } finally {
      final owner = candidate;
      final ownsCandidate =
          owner != null &&
          (!adopted ||
              identical(owner, _draftStore) ||
              identical(owner, _retiredDraftStore));
      if (ownsCandidate && (!adopted || failed || !_current(provider, lease))) {
        candidate = null;
        if (identical(owner, _draftStore)) {
          _draftStore = null;
          _draft = null;
          _submissionUncertain = false;
        }
        _mailboxCapture?.dispose();
        _mailboxCapture = null;
        _retiredDraftStore ??= owner;
        try {
          // This primitive never awaits admission: Close waits for us before
          // taking a fresh release snapshot, avoiding a circular dependency.
          await _releaseRetiredAccount();
        } on Object {
          onReleaseFailure();
        }
      }
      if (_current(provider, lease)) setState(() => _busy = _refreshingHeaders);
    }
  }

  MailServerDraftProvider? get _serverDrafts => switch (_provider) {
    MailServerDraftProvider value => value,
    _ => null,
  };

  /// [action] returns whether the mailbox changed, and throws on failure.
  void _queueServerDraftWork(
    Future<bool> Function(MailServerDraftProvider, MailAccountSession) action, {
    bool reportFailure = false,
  }) {
    final provider = _provider;
    final session = _session;
    if (provider == null || session == null || _serverDrafts == null) return;
    final lease = session.begin();
    _serverDraftWork = _serverDraftWork.then((_) async {
      if (!_current(provider, lease)) return;
      MailProvider? separate;
      var changed = false;
      var failed = false;
      try {
        // The mailbox connection stays free for reading meanwhile.
        separate = _openSeparateReader();
        final writer = switch (separate) {
          MailServerDraftProvider value => value,
          _ => _serverDrafts,
        };
        if (writer != null) changed = await action(writer, session);
      } on Object {
        // The local draft is complete, and the next close tries again.
        failed = true;
      } finally {
        if (separate is MailCloudProvider && !identical(separate, _provider)) {
          separate.dispose();
        }
      }
      if (!_current(provider, lease)) return;
      if (failed && reportFailure) {
        setState(() => _notice = widget.strings.mailDraftServerSaveFailed);
      }
      final mailbox = _mailbox;
      if (changed &&
          mailbox != null &&
          !_blocked &&
          _headers.any((header) => header.flags?.isDraft == true)) {
        unawaited(_loadHeaders(mailbox, keepOutbox: true));
      }
    });
  }

  void _removeServerDraft(MailDraftServerCopy copy) => _queueServerDraftWork(
    (provider, session) async =>
        switch (await provider.removeServerDraft(copy, session.begin())) {
          MailSuccess<bool>(:final value) => value,
          MailFailure<bool>() => false,
        },
  );

  /// Runs [clear], which sends or discards the selected draft, and then takes
  /// its copy out of the mailbox.
  Future<T> _clearingServerDraft<T>(
    StudioMailDraftStore store,
    Future<T> Function() clear,
  ) async {
    MailDraftServerCopy? copy;
    if (_serverDrafts != null) {
      final draftId = switch (store) {
        StudioMailDraftCatalog value => value.selectedDraftId,
        _ => null,
      };
      if ((draftId, store) case (
        final String id,
        final StudioMailServerDraftStore links,
      )) {
        try {
          await _serverDraftWork.timeout(const Duration(seconds: 5));
        } on TimeoutException {
          // A copy still being written removes itself once the draft is gone.
        }
        try {
          copy = await links.loadServerCopy(id);
        } on Object {
          // The draft itself decides whether clearing works.
        }
      }
    }
    final result = await clear();
    if (copy != null && mounted) _removeServerDraft(copy);
    return result;
  }

  /// Opens the displayed message from the Drafts folder in the composer.
  Future<void> _continueServerDraft() => runStudioMailOperation(() async {
    final provider = _provider;
    final session = _session;
    final server = _serverDrafts;
    final selected = _selected;
    if (provider == null ||
        session == null ||
        server == null ||
        selected == null ||
        !_connected ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    if (!await _restoreDraftStore(provider, session, lease)) return;
    if (!mounted || !_current(provider, lease)) return;
    final store = _draftStore!;
    final catalog = switch (store) {
      StudioMailDraftCatalog value => value,
      _ => null,
    };
    final links = switch (store) {
      StudioMailServerDraftStore value => value,
      _ => null,
    };
    if (catalog == null || links == null) {
      setState(() => _error = widget.strings.mailDraftContinueFailed);
      return;
    }
    bool current() =>
        _current(provider, lease) && identical(store, _draftStore);
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    var ready = false;
    try {
      await _serverDraftWork;
      final retained = _draft;
      if (retained != null) {
        await store.save(retained, submissionUncertain: _submissionUncertain);
      }
      if (!current()) return;
      final loaded = _value<MailServerDraft>(
        await server.loadServerDraft(
          selected.remote,
          budget: const MailReadBudget(),
          lease: lease,
        ),
      );
      if (!current()) return;
      final local = await links.findServerCopy(loaded.copy.itemId);
      if (!mounted || !current()) return;
      StudioMailStoredDraft opened;
      if (local != null && local.serverCopy!.sameVersion(loaded.copy)) {
        opened = await catalog.selectDraft(local);
      } else {
        if (studioMailServerDraftLosesFormatting(loaded.message)) {
          final accepted = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(widget.strings.mailDraftContinue),
              content: Text(widget.strings.mailDraftContinueSimplified),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(widget.strings.cancel),
                ),
                FilledButton(
                  key: const ValueKey('studio-mail-continue-simplified'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(widget.strings.mailDraftContinue),
                ),
              ],
            ),
          );
          if (accepted != true || !current()) return;
        }
        final draft = buildStudioMailDraftFromServer(loaded.message);
        final older = local == null ? null : await catalog.selectDraft(local);
        opened = await catalog.createDraft(draft);
        await links.linkServerCopy(
          catalog.selectedDraftId,
          MailDraftServerCopy(
            itemId: loaded.copy.itemId,
            changeKey: loaded.copy.changeKey,
            fingerprint: studioMailDraftFingerprint(draft),
          ),
        );
        if (local != null && older != null) {
          if (!older.submissionUncertain &&
              studioMailDraftFingerprint(older.draft) ==
                  local.serverCopy!.fingerprint) {
            // Everything in it was in the version that was edited elsewhere.
            await catalog.discardDraft(local);
          } else {
            // Edited in both places: keep it as a draft of its own.
            await links.linkServerCopy(local.id, null);
          }
        }
      }
      if (!current()) return;
      setState(() {
        _draft = opened.draft;
        _submissionUncertain = opened.submissionUncertain;
      });
      ready = true;
    } on Object {
      if (current()) {
        // The selected draft may have changed before the failure.
        StudioMailStoredDraft? selectedDraft;
        var restored = false;
        try {
          selectedDraft = await store.load();
          restored = true;
        } on Object {
          // Release the store below; the next use opens it again.
        }
        if (current()) {
          setState(() {
            _error = widget.strings.mailDraftContinueFailed;
            if (!restored) _draftStore = null;
            _draft = selectedDraft?.draft;
            _submissionUncertain = selectedDraft?.submissionUncertain ?? false;
          });
          if (!restored) await _closeDraftStore(store);
        }
      }
    } finally {
      if (_current(provider, lease)) setState(() => _busy = false);
    }
    if (ready && current()) await _compose();
  });

  Future<bool> _clearAcceptedDraft(StudioMailDraftStore store) async {
    try {
      await _clearingServerDraft(store, store.clear);
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _saveCachedView(
    MailProvider provider,
    MailOperationLease lease, {
    bool discoverHistory = false,
  }) async {
    final capture = _mailboxCapture;
    final mailbox = _mailbox;
    if (capture == null || mailbox == null || !_current(provider, lease)) {
      return;
    }
    final generation = _mailboxGeneration;
    final headers = [for (final header in _headers) _capturedHeader(header)];
    bool current() =>
        _current(provider, lease) &&
        generation == _mailboxGeneration &&
        identical(capture, _mailboxCapture) &&
        identical(mailbox, _mailbox);
    try {
      await _stopCachedView();
      if (!current()) return;
      final saved = await capture.saveView(
        _knownInbox(_mailboxes)?.id == mailbox.id
            ? _withInboxRole(mailbox)
            : mailbox,
        headers,
        hasMore: _next != null,
      );
      if (!current()) return;
      final session = StudioMailMailboxSession(
        store: capture.store,
        provider: capture.provider,
      );
      _mailboxViewSession = session;
      final viewGeneration = _mailboxViewGeneration;
      final repositoryFlags = <MailRemoteIdentity, MailMessageFlags?>{};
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
          setState(() {
            _headers = projected;
            if (_selected case final selected?) {
              _selected = projected
                  .where((header) => header.remote == selected.remote)
                  .firstOrNull;
            }
            for (final header in projected) {
              final flags = header.flags;
              final previous = repositoryFlags[header.remote];
              final hadPrevious = repositoryFlags.containsKey(header.remote);
              if (flags != null) {
                if (_confirmedRead[header.remote] == flags.isRead ||
                    hadPrevious && previous?.isRead != flags.isRead) {
                  _confirmedRead.remove(header.remote);
                }
                if (_confirmedFlagged[header.remote] == flags.isFlagged ||
                    hadPrevious && previous?.isFlagged != flags.isFlagged) {
                  _confirmedFlagged.remove(header.remote);
                }
              }
              repositoryFlags[header.remote] = flags;
            }
            _cacheViewWarning = null;
          });
        } on Object {
          setState(
            () => _cacheViewWarning = widget.strings.mailCacheSaveFailed,
          );
        }
      }

      _mailboxViewSubscription = session.changes.listen(accept);
      await session.select(saved.mailbox.id);
      if (current()) {
        _scheduleOfflineBodies(
          capture,
          mailbox,
          headers,
          discoverHistory: discoverHistory,
        );
      }
    } on Object {
      if (current()) {
        setState(() => _cacheViewWarning = widget.strings.mailCacheSaveFailed);
      }
    }
  }

  void _attachOfflineDownloads(
    MailProvider provider,
    MailOperationLease lease,
  ) {
    final owner = _draftStore;
    final store = _mailboxCapture?.store;
    final openCloud = _openCloudDownloadProvider;
    final configuration = _bodyPrefetchConfiguration;
    final credentials = _credentials;
    if (store is! StudioMailOfflineDownloadStore ||
        (openCloud == null && (configuration == null || credentials == null))) {
      return;
    }
    _offlineDownloads.attach(
      store,
      openProvider: () {
        final MailProvider background = openCloud != null
            ? openCloud()
            : createMailEwsProvider(
                configuration: configuration!,
                credentialStore: credentials!,
              );
        if (identical(background, provider) ||
            identical(background, _cloudOfflineProvider)) {
          throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
        }
        return background;
      },
      closeProvider: (background) {
        if (background is MailCloudProvider) background.dispose();
      },
      isCurrent: () =>
          _current(provider, lease) && identical(owner, _draftStore),
    );
  }

  void _scheduleOfflineBodies(
    StudioMailMailboxCapture capture,
    MailMailbox mailbox,
    List<MailHeaderRecord> headers, {
    bool discoverHistory = false,
  }) {
    final session = _session;
    final provider = _provider;
    if (session == null ||
        provider == null ||
        !widget.inboxActive ||
        _dialogOpen) {
      return;
    }
    final configuration = _bodyPrefetchConfiguration;
    final credentials = _credentials;
    if (_openCloudOfflineProvider == null &&
        (configuration == null || credentials == null)) {
      return;
    }
    _correspondents ??= _readCorrespondents(session);
    unawaited(_contactSuggestions?.contacts());
    final lease = session.begin();
    final generation = _mailboxGeneration;
    final viewGeneration = _mailboxViewGeneration;
    bool current() =>
        _current(provider, lease) &&
        widget.inboxActive &&
        !_offlineDownloads.running &&
        !_dialogOpen &&
        _mailboxGeneration == generation &&
        _mailboxViewGeneration == viewGeneration &&
        _mailbox?.id == mailbox.id &&
        identical(_mailboxCapture, capture);
    if (!current()) return;
    if (_offlinePass case final pending?) {
      if (discoverHistory && !_queuedOfflineHistory) {
        _queuedOfflineHistory = true;
        unawaited(
          pending.whenComplete(() {
            _queuedOfflineHistory = false;
            if (current()) {
              _scheduleOfflineBodies(
                capture,
                mailbox,
                headers,
                discoverHistory: true,
              );
            }
          }),
        );
      }
      return;
    }
    final scope = !mailbox.isInbox && _knownInbox(_mailboxes)?.id == mailbox.id
        ? _withInboxRole(mailbox)
        : mailbox;
    MailProvider? background;
    MailProvider open() {
      if (background case final connection?) return connection;
      final MailProvider connection =
          configuration != null && credentials != null
          ? createMailEwsProvider(
              configuration: configuration,
              credentialStore: credentials,
            )
          : _offlineCloudConnection(lease);
      background = connection;
      return connection;
    }

    Future<void> prefetch() => _offlineHistory.prefetchRecent(
      scope.id,
      (onProgress) => capture.prefetchBodies(
        headers,
        (identity, budget, bodyLease) =>
            open().fetchMessage(identity, budget: budget, lease: bodyLease),
        mailbox: scope,
        onProgress: onProgress,
      ),
    );

    late final Future<void> pass;
    pass =
        (discoverHistory
                ? _offlineHistory.advanceAfterRefresh(
                    mailbox: scope,
                    availableFolders: _mailboxes,
                    session: session,
                    store: capture.store,
                    openProvider: open,
                    isCurrent: current,
                    prefetchCurrent: prefetch,
                  )
                : prefetch())
            .whenComplete(() {
              if (identical(_offlinePass, pass)) _offlinePass = null;
            });
    _offlinePass = pass;
    unawaited(pass);
  }

  MailCloudProvider _offlineCloudConnection(MailOperationLease lease) {
    final open = _openCloudOfflineProvider;
    if (open == null || lease.account != _cloudProvider?.account) {
      throw const StudioMailMailboxStoreException(
        MailProblemCode.staleOperation,
      );
    }
    lease.checkCurrent();
    var connection = _cloudOfflineProvider;
    if (connection == null) {
      connection = open();
      if (identical(connection, _cloudProvider)) {
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      if (connection.account != lease.account) {
        connection.dispose();
        throw const StudioMailMailboxStoreException(MailProblemCode.conflict);
      }
      _cloudOfflineProvider = connection;
    }
    return connection;
  }

  MailHeaderRecord _capturedHeader(MailHeaderRecord observed) {
    final flags = observed.flags;
    return MailHeaderRecord(
      id: observed.id,
      remote: observed.remote,
      envelope: observed.envelope,
      conversationId: observed.conversationId,
      tags: observed.tags,
      flags: flags == null
          ? null
          : MailMessageFlags(
              isRead: _confirmedRead[observed.remote] ?? flags.isRead,
              isFlagged: _confirmedFlagged[observed.remote] ?? flags.isFlagged,
              isAnswered: flags.isAnswered,
              isDraft: flags.isDraft,
              isDeleted: flags.isDeleted,
            ),
    );
  }

  Future<void> _stopCachedView({
    bool retryFailed = false,
    Future<void>? admissionClosing,
  }) {
    _mailboxViewGeneration++;
    _offlineHistory.cancel();
    _mailboxCapture?.invalidateView();
    final previous = _mailboxViewClosing;
    final stopping = () async {
      await previous;
      if (_mailboxViewReleaseFailed && !retryFailed) {
        throw const _AccountOwnerReleaseFailure();
      }
      final session = _mailboxViewSession;
      final subscription = _mailboxViewSubscription;
      try {
        await Future.wait<void>([
          if (admissionClosing != null)
            admissionClosing
          else if (session != null)
            session.close(),
          if (subscription != null) subscription.cancel(),
        ]);
      } on Object {
        _mailboxViewReleaseFailed = true;
        if (mounted) {
          setState(
            () => _error = widget.strings.mailAccountNavigationReleaseFailed,
          );
        }
        throw const _AccountOwnerReleaseFailure();
      }
      if (identical(_mailboxViewSession, session)) _mailboxViewSession = null;
      if (identical(_mailboxViewSubscription, subscription)) {
        _mailboxViewSubscription = null;
      }
      _mailboxViewReleaseFailed = false;
    }();
    // Later cleanup must reach the retained handles, not inherit a poisoned
    // future. Only an explicit release may retry a failed ordinary replacement.
    _mailboxViewClosing = stopping.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return stopping;
  }

  void _validateHeaderPage(
    MailHeaderPage page,
    MailMailboxId mailbox, {
    MailCursor? cursor,
    required int limit,
    bool continuing = true,
  }) {
    final next = page.next;
    final kind = _providerKind;
    if (page.messages.length > limit ||
        continuing && _usedHeaderCursors.length >= _maxHeaders) {
      throw const _EwsUiFailure(MailProblem(MailProblemCode.quotaExceeded));
    }
    if (page.messages.any(
          (header) =>
              header.remote.account != mailbox.account ||
              header.remote.provider != kind,
        ) ||
        page.messages.map((header) => header.remote).toSet().length !=
            page.messages.length ||
        page.messages.map((header) => header.id).toSet().length !=
            page.messages.length ||
        next != null &&
            (next.mailbox != mailbox ||
                next.value.isEmpty ||
                next.value == cursor?.value ||
                continuing && _usedHeaderCursors.contains(next.value))) {
      throw const _EwsUiFailure(MailProblem(MailProblemCode.conflict));
    }
  }

  Future<void> _loadHeaders(
    MailMailbox mailbox, {
    bool more = false,
    bool keepOutbox = false,
  }) async {
    final provider = _provider;
    final session = _session;
    if (provider == null ||
        session == null ||
        _blocked ||
        more &&
            (_needsRefresh ||
                _next == null ||
                _headers.length >= _maxHeaders)) {
      return;
    }
    final refreshing =
        !more &&
        mailbox.id == _mailbox?.id &&
        (_outboxFolder == null || keepOutbox);
    final checkingInbox = refreshing && mailbox.id == _pollInboxMailbox?.id;
    final replacing = !more && !refreshing;
    final retained = replacing ? _recentFolderHeaders[mailbox.id] : null;
    final lease = session.begin();
    final cursor = more ? _next : null;
    final foregroundRefresh = refreshing ? Completer<void>() : null;
    _foregroundHeaderRefresh = foregroundRefresh;
    _cacheOpenTicket = null;
    setState(() {
      if (!keepOutbox) _outboxFolder = null;
      _busy = true;
    });
    if (!refreshing) {
      try {
        await _stopCachedView();
      } on _AccountOwnerReleaseFailure {
        if (_current(provider, lease)) setState(() => _busy = false);
        return;
      }
    }
    if (!_current(provider, lease)) return;
    var replaced = false;
    void replaceFolder() {
      if (!replacing || replaced) return;
      replaced = true;
      final previous = _reader;
      final previousMailbox = _mailbox?.id;
      if (previousMailbox != null &&
          previousMailbox != mailbox.id &&
          !_needsRefresh &&
          !_showingUnverifiedFolder &&
          _headers.isNotEmpty) {
        _recentFolderHeaders.remove(previousMailbox);
        _recentFolderHeaders[previousMailbox] = List.unmodifiable(
          _confirmedRead.isEmpty && _confirmedFlagged.isEmpty
              ? _headers
              : _headers.map(_capturedHeader),
        );
        if (_recentFolderHeaders.length > _rememberedFolderLimit) {
          _recentFolderHeaders.remove(_recentFolderHeaders.keys.first);
        }
      }
      _mailboxGeneration++;
      _bulkReport = null;
      _bulkSubjects = const {};
      _mailbox = mailbox;
      _selected = null;
      _reader = null;
      _headers = retained ?? const [];
      _showingUnverifiedFolder = retained != null;
      _needsRefresh = _showingUnverifiedFolder;
      _confirmedRead.clear();
      _confirmedFlagged.clear();
      _next = null;
      _usedHeaderCursors.clear();
      _showMessage = false;
      _retire(previous);
    }

    setState(() {
      _error = null;
      _notice = null;
      _openingFolder = replacing ? mailbox : null;
      if (retained != null) replaceFolder();
    });

    final remaining = _maxHeaders - (more ? _headers.length : 0);
    final limit = remaining < _pageSize ? remaining : _pageSize;
    try {
      final response = await _fetchActivity.run(
        more
            ? MailMessageFetchStage.olderHeaders
            : refreshing
            ? MailMessageFetchStage.checkingInbox
            : MailMessageFetchStage.openingFolder,
        () => provider.fetchHeaders(
          mailbox.id,
          cursor: cursor,
          limit: limit,
          lease: lease,
        ),
        loaded: more ? _headers.length : null,
        total: more ? mailbox.totalCount : null,
      );
      if (!_current(provider, lease)) return;
      final page = _value(response);
      _validateHeaderPage(
        page,
        mailbox.id,
        cursor: cursor,
        limit: limit,
        continuing: more,
      );
      final byId = <MailRemoteIdentity, MailHeaderRecord>{
        if (more)
          for (final header in _headers) header.remote: header,
        for (final header in page.messages) header.remote: header,
      };
      if ((refreshing || retained != null) && page.next != null) {
        // An overlapping first page establishes where already-loaded older
        // rows can follow it. An exhausted page is authoritative by itself.
        final lastMatch = _headers.lastIndexWhere(
          (header) => byId.containsKey(header.remote),
        );
        if (lastMatch >= 0) {
          for (final header in _headers.skip(lastMatch + 1)) {
            if (byId.length == _maxHeaders) break;
            byId.putIfAbsent(header.remote, () => header);
          }
        }
      }
      if (byId.values.map((header) => header.id).toSet().length !=
          byId.length) {
        throw const _EwsUiFailure(MailProblem(MailProblemCode.conflict));
      }
      if (refreshing) {
        // The current snapshot stays readable while fetching. Do not publish
        // new headers until its repository observer has settled.
        await _stopCachedView();
        if (!_current(provider, lease)) return;
      }
      if (checkingInbox) unawaited(_inboxChecks.succeeded());
      setState(() {
        replaceFolder();
        if (cursor != null) _usedHeaderCursors.add(cursor.value);
        if (refreshing) {
          _mailboxGeneration++;
          _usedHeaderCursors.clear();
          _bulkReport = null;
          _bulkSubjects = const {};
          final refreshed = page.messages
              .map((header) => header.remote)
              .toSet();
          bool superseded(MailRemoteIdentity id, bool _) =>
              refreshed.contains(id) || !byId.containsKey(id);
          _confirmedRead.removeWhere(superseded);
          _confirmedFlagged.removeWhere(superseded);
        } else {
          for (final header in page.messages) {
            // An appended page supersedes local flags only where observed.
            if (header.flags != null) {
              _confirmedRead.remove(header.remote);
              _confirmedFlagged.remove(header.remote);
            }
          }
        }
        _headers = byId.values.toList();
        if (_selected case final selected?) _selected = byId[selected.remote];
        _next = page.next;
        if (!more) {
          _recentFolderHeaders.remove(mailbox.id);
          _showingUnverifiedFolder = false;
          _needsRefresh = false;
        }
        if (_headers.length >= _maxHeaders && _next != null) {
          _notice = widget.strings.mailWorkspaceLimit;
        }
      });
      if (!more) {
        widget.unifiedInboxSource?.update(
          mailbox.id,
          page.messages,
          hasOlder: page.next != null,
        );
      }
      await _saveCachedView(provider, lease, discoverHistory: refreshing);
      if (_current(provider, lease)) {
        setState(() {
          _busy = false;
          _refreshingHeaders = false;
          _openingFolder = null;
        });
      }
    } on Object catch (error) {
      if (!_current(provider, lease)) return;
      if (checkingInbox) {
        final delay = error is _EwsUiFailure ? error.problem.retryAfter : null;
        _inboxChecks.failed(
          retryAt: delay == null ? null : DateTime.now().add(delay),
        );
      }
      setState(() {
        replaceFolder();
        _busy = false;
        _refreshingHeaders = false;
        _openingFolder = null;
        if (_mailboxViewReleaseFailed) {
          _error = widget.strings.mailAccountNavigationReleaseFailed;
        } else if (error is _EwsUiFailure &&
            error.problem.code == MailProblemCode.conflict) {
          _needsRefresh = true;
          if (_showingUnverifiedFolder) {
            _recentFolderHeaders.remove(mailbox.id);
            _headers = const [];
            _showingUnverifiedFolder = false;
          }
          _error = widget.strings.mailWorkspaceRefreshRequired;
        } else {
          final fallback = refreshing || retained != null
              ? widget.strings.mailMailboxRefreshFailed
              : widget.strings.mailMailboxFailed;
          _error = error is _EwsUiFailure
              ? _problem(error.problem, fallback)
              : fallback;
        }
      });
    } finally {
      if (foregroundRefresh != null) {
        if (identical(_foregroundHeaderRefresh, foregroundRefresh)) {
          _foregroundHeaderRefresh = null;
        }
        foregroundRefresh.complete();
      }
    }
  }

  void _cancelMailPolling() {
    widget.unifiedInboxSource?.detach();
    _mailPollTimer?.cancel();
    _mailPollTimer = null;
    _pushGeneration++;
    _pushCancellation?.cancel(MailCancellationReason.accountChanged);
    _pushCancellation = null;
    _pollInboxMailbox = null;
    _pollAttempt = null;
    _pollRetryAfter = null;
    _smartComposeSource = null;
    _meetingResponseBusy = false;
  }

  Future<void> _startMailPolling(
    MailProvider provider,
    MailOperationLease lease,
    MailMailbox inbox,
  ) async {
    if (!_current(provider, lease)) return;
    setState(() {
      _pollInboxMailbox = inbox;
      _pollLog.value = const [];
    });
    var interval = StudioMailPollPreferences.defaultMinutes;
    try {
      interval = await StudioMailPollPreferences.load(provider.account.value);
    } on Object {
      // The default continues to apply if the preferences cannot be read.
    }
    if (!_current(provider, lease)) return;
    setState(() {
      _scheduleMailPolling(interval);
    });
  }

  void _scheduleMailPolling(int minutes) {
    _mailPollTimer?.cancel();
    _pushGeneration++;
    _pushCancellation?.cancel(MailCancellationReason.accountChanged);
    _pushCancellation = null;
    _pollMinutes = minutes;
    _mailPollTimer = minutes == 0
        ? null
        : Timer.periodic(Duration(minutes: minutes), (_) {
            final source = widget.unifiedInboxSource;
            if (source == null ||
                widget.unifiedInboxScheduler?.schedule(source) != true) {
              unawaited(_pollInbox());
            }
          });
    if (minutes > 0 &&
        _provider is MailFolderPushProvider &&
        _pollInboxMailbox != null) {
      unawaited(_runMailPushLoop(++_pushGeneration));
    }
  }

  Future<void> _runMailPushLoop(int generation) async {
    var heartbeat = 480;
    while (mounted && generation == _pushGeneration && _pollMinutes > 0) {
      final provider = _provider;
      final MailFolderPushProvider? pushProvider =
          provider is MailFolderPushProvider
          ? provider as MailFolderPushProvider
          : null;
      final session = _session;
      final inbox = _pollInboxMailbox;
      if (pushProvider == null ||
          session == null ||
          session.isDisposed ||
          inbox == null ||
          _blocked) {
        return;
      }
      final cancellation = MailCancellationSource();
      _pushCancellation = cancellation;
      final MailOperationLease pushLease;
      try {
        pushLease = session.begin(cancellation: cancellation.token);
      } on MailCancelled {
        return;
      }
      final result = await pushProvider.waitForFolderChanges(
        inbox.id,
        heartbeatSeconds: heartbeat,
        lease: pushLease,
      );
      if (identical(_pushCancellation, cancellation)) {
        _pushCancellation = null;
      }
      if (!mounted || generation != _pushGeneration || !pushLease.isCurrent) {
        return;
      }
      switch (result) {
        case MailSuccess(:final value):
          if (value.recommendedHeartbeatSeconds case final next?
              when next >= 60 && next <= 3540) {
            heartbeat = next;
          }
          if (value.hasChanges) {
            _recordMailPoll('push-change');
            final source = widget.unifiedInboxSource;
            if (source == null ||
                widget.unifiedInboxScheduler?.schedule(source) != true) {
              unawaited(_pollInbox());
            }
          }
        case MailFailure(:final problem):
          if (problem.code == MailProblemCode.cancelled ||
              problem.code == MailProblemCode.staleOperation ||
              problem.code == MailProblemCode.authenticationRequired ||
              problem.code == MailProblemCode.permissionDenied ||
              problem.code == MailProblemCode.unsupported) {
            return;
          }
          await Future<void>.delayed(const Duration(seconds: 30));
      }
    }
  }

  void _recordMailPoll(String event) {
    final entries = _pollLog.value;
    _pollLog.value = [
      ...entries.skip(entries.length >= 80 ? entries.length - 79 : 0),
      '${DateTime.now().toUtc().toIso8601String()} $event',
    ];
  }

  Future<void> _pollInbox({bool fromUnified = false}) async {
    final provider = _provider;
    final session = _session;
    final inbox = _pollInboxMailbox;
    final retryAfter = _pollRetryAfter;
    if ((!widget.inboxActive && !fromUnified) ||
        provider == null ||
        session == null ||
        inbox == null ||
        _blocked ||
        _pollAttempt != null ||
        retryAfter != null && DateTime.now().isBefore(retryAfter)) {
      return;
    }
    final lease = session.begin();
    final attempt = Object();
    final priorHeaders = _headers;
    final originatedInInbox = _mailbox?.id == inbox.id;
    final mailboxGeneration = _mailboxGeneration;
    _pollAttempt = attempt;
    bool current() =>
        _current(provider, lease) && identical(_pollAttempt, attempt);
    try {
      final result = await _fetchActivity.run(
        MailMessageFetchStage.checkingInbox,
        () => provider.fetchHeaders(inbox.id, limit: _pageSize, lease: lease),
      );
      if (!current()) return;
      final page = _value(result);
      _validateHeaderPage(page, inbox.id, limit: _pageSize, continuing: false);
      _pollRetryAfter = null;
      final priorFailure = _pollFailure;
      _pollFailure = null;
      if (priorFailure != null && _error == priorFailure) {
        setState(() => _error = null);
      }
      widget.unifiedInboxSource?.update(
        inbox.id,
        page.messages,
        hasOlder: page.next != null,
      );
      unawaited(_inboxChecks.succeeded());
      _recordMailPoll('Inbox check complete, headers=${page.messages.length}');
      if (fromUnified) return;
      final mailbox = _mailbox;
      if (!widget.inboxActive ||
          _blocked ||
          _needsRefresh ||
          mailbox == null ||
          mailboxGeneration != _mailboxGeneration ||
          !identical(priorHeaders, _headers)) {
        return;
      }
      if (!originatedInInbox || _sameInboxHead(priorHeaders, page, _next)) {
        if (_mailboxCapture case final capture?) {
          _scheduleOfflineBodies(
            capture,
            mailbox,
            priorHeaders,
            discoverHistory: true,
          );
        }
        return;
      }
      final observed = {
        for (final header in page.messages) header.remote: header,
      };
      // Keep the loaded older rows and reader. Continue from the refreshed head
      // since server offsets/tokens may have shifted since the previous fetch.
      final priorPositions = {
        for (var index = 0; index < priorHeaders.length; index++)
          priorHeaders[index].remote: index,
      };
      var lastCommon = -1;
      for (final remote in observed.keys) {
        final index = priorPositions[remote];
        if (index != null && index > lastCommon) lastCommon = index;
      }
      final retained = [
        ...observed.values,
        if (page.next != null)
          for (final header in priorHeaders.skip(lastCommon + 1))
            if (!observed.containsKey(header.remote)) header,
      ].take(_maxHeaders).toList();
      if (retained.map((header) => header.id).toSet().length !=
          retained.length) {
        throw const _EwsUiFailure(MailProblem(MailProblemCode.conflict));
      }
      setState(() {
        _busy = true;
        _headers = retained;
        _next = page.next;
        _usedHeaderCursors.clear();
        for (final header in page.messages) {
          if (header.flags == null) continue;
          _confirmedRead.remove(header.remote);
          _confirmedFlagged.remove(header.remote);
        }
      });
      try {
        await _saveCachedView(provider, lease, discoverHistory: true);
      } finally {
        if (current()) setState(() => _busy = false);
      }
    } on Object catch (error) {
      if (!current()) return;
      final String failure = error is _EwsUiFailure
          ? _problem(error.problem, widget.strings.mailConnectionFailed)
          : widget.strings.mailConnectionFailed;
      _pollFailure = failure;
      if (error case _EwsUiFailure(:final problem)) {
        if (problem.retryAfter case final delay?) {
          _pollRetryAfter = DateTime.now().add(delay);
        }
        _recordMailPoll('Inbox check failed (${problem.code.name})');
      } else {
        _recordMailPoll('Inbox check failed (${error.runtimeType})');
      }
      // A dropped or rejected session used to fail silently in the background;
      // the user only saw a mailbox that stopped updating. Show the reason in
      // the existing banner and clear it once a poll succeeds again.
      if (mounted && _error != failure) {
        setState(() => _error = failure);
      }
      widget.unifiedInboxSource?.failed();
      _inboxChecks.failed(retryAt: _pollRetryAfter);
    } finally {
      if (identical(_pollAttempt, attempt)) _pollAttempt = null;
    }
  }

  bool _sameInboxHead(
    List<MailHeaderRecord> current,
    MailHeaderPage observed,
    MailCursor? cursor,
  ) {
    final count = observed.messages.length;
    if (current.length < count ||
        observed.next == null && current.length != count ||
        current.length == count &&
            (cursor == null) != (observed.next == null)) {
      return false;
    }
    for (var index = 0; index < count; index++) {
      final before = current[index];
      final after = observed.messages[index];
      if (before.remote != after.remote ||
          _isRead(before) != (after.flags?.isRead ?? _isRead(before)) ||
          _isFlagged(before) !=
              (after.flags?.isFlagged ?? _isFlagged(before))) {
        return false;
      }
    }
    return true;
  }

  bool get _pollButtonInRibbon =>
      widget.onClose != null || MediaQuery.sizeOf(context).width >= 1000;

  Widget
  _pollSettingsButton() => ValueListenableBuilder<StudioMailInboxCheckStatus?>(
    valueListenable: _inboxChecks,
    builder: (context, status, _) {
      final title = widget.strings.productivity('Inbox polling');
      return IconButton(
        key: const ValueKey('studio-mail-account-settings'),
        tooltip: status == null
            ? title
            : '$title\n${studioMailInboxCheckLabel(context, widget.strings, status)}',
        icon: const Icon(Icons.manage_history_outlined),
        onPressed: _blocked ? null : _openInboxPolling,
      );
    },
  );

  Future<void> _openInboxPolling() async {
    final provider = _provider;
    final session = _session;
    if (provider == null || session == null || _pollInboxMailbox == null) {
      return;
    }
    final lease = session.begin();
    await showStudioMailPolling(
      context,
      strings: widget.strings,
      label: _sender,
      interval: _pollMinutes,
      activity: _pollLog,
      status: _inboxChecks,
      save: (minutes) async {
        if (!_current(provider, lease)) return;
        await StudioMailPollPreferences.save(provider.account.value, minutes);
        if (_current(provider, lease)) _scheduleMailPolling(minutes);
      },
      poll: _pollInbox,
    );
  }

  MailHeaderRecord? _unifiedObservedHeader(MailRemoteIdentity remote) {
    final inbox = _pollInboxMailbox;
    if (inbox == null ||
        _mailbox?.id != inbox.id ||
        _outboxFolder != null ||
        _needsRefresh ||
        remote.account != inbox.id.account) {
      return null;
    }
    return _headers.where((header) => header.remote == remote).singleOrNull;
  }

  Future<MailBulkFlagReport?> _applyUnifiedFlag(
    MailRemoteIdentity remote,
    MailBulkFlagAction action,
  ) async {
    if (!action.isFlagAction || _blocked) return null;
    final header = _unifiedObservedHeader(remote);
    if (header == null) return null;
    MailBulkFlagReport? report;
    await _applyCommands(
      action,
      ['ews-message-${header.id.value}'],
      mailboxGeneration: _mailboxGeneration,
      singleMessage: true,
      frozenSelection: [header],
      onResult: (value) => report = value,
    );
    return report;
  }

  Future<void> _openUnifiedMessage(
    MailRemoteIdentity remote,
    bool Function() current,
  ) async {
    final inbox = _pollInboxMailbox;
    final provider = _provider;
    if (!current() ||
        !widget.inboxActive ||
        _blocked ||
        inbox == null ||
        provider == null ||
        remote.account != inbox.id.account) {
      return;
    }
    var header = _unifiedObservedHeader(remote);
    if (header == null) {
      await _loadHeaders(inbox);
      if (!current() || !identical(provider, _provider)) return;
      header = _unifiedObservedHeader(remote);
    }
    if (header == null) {
      setState(() => _notice = widget.strings.mailUnifiedMessageOutsideInbox);
      return;
    }
    await _openMessage(header, handoffIsCurrent: current);
  }

  Future<void> _openCachedWhileRefreshing(MailHeaderRecord header) async {
    final refresh = _foregroundHeaderRefresh;
    final capture = _mailboxCapture;
    if (refresh == null || capture == null || !_canOpenCachedDuringRefresh) {
      return;
    }
    final session = _session;
    final mailbox = _mailbox?.id;
    final accountEpoch = _accountEpoch;
    final ticket = _cacheOpenTicket = Object();
    MailHeaderRecord? currentHeader() {
      if (!mounted ||
          !identical(_cacheOpenTicket, ticket) ||
          !identical(_session, session) ||
          !identical(_mailboxCapture, capture) ||
          _accountEpoch != accountEpoch ||
          _mailbox?.id != mailbox ||
          _needsRefresh ||
          _workspaceBlocked ||
          _outboxFolder != null ||
          (_busy && !identical(_foregroundHeaderRefresh, refresh))) {
        return null;
      }
      return _headers
          .where((row) => row.id == header.id && row.remote == header.remote)
          .firstOrNull;
    }

    MailMessage? cached;
    if (header.flags?.isDraft != true &&
        (_mailbox?.isInbox == true || header.flags != null)) {
      try {
        cached = await capture.loadMessage(header);
      } on Object {
        // The ordinary read path can retry after the refresh finishes.
      }
    }
    if (cached != null) {
      final current = currentHeader();
      if (current == null) return;
      _displayMessage(current, cached);
      await refresh.future;
      if (currentHeader() != null && _selected?.remote == header.remote) {
        await _markOpenedRead();
      }
      return;
    }
    // The mailbox connection serves the refresh. Read over a second one.
    final fetched = await _fetchDuringRefresh(header, session);
    if (fetched != null) {
      final current = currentHeader();
      if (current == null) return;
      _displayMessage(current, fetched);
      try {
        await capture.cacheMessage(current, fetched);
        _offlineHistory.cacheChanged();
      } on Object {
        // The message is on screen; the next pass can save it.
      }
      await refresh.future;
      if (currentHeader() != null && _selected?.remote == header.remote) {
        await _markOpenedRead();
      }
      return;
    }
    await refresh.future;
    final current = currentHeader();
    if (current != null) await _openMessage(current, reload: true);
  }

  /// Returns null when no second connection is available or the read fails.
  Future<MailMessage?> _fetchDuringRefresh(
    MailHeaderRecord header,
    MailAccountSession? session,
  ) async {
    if (session == null) return null;
    MailProvider? reader;
    try {
      reader = _openSeparateReader();
      if (reader == null || identical(reader, _provider)) return null;
      final result = await reader.fetchMessage(
        header.remote,
        budget: const MailReadBudget(),
        lease: session.begin(),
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
      if (reader is MailCloudProvider && !identical(reader, _provider)) {
        reader.dispose();
      }
    }
  }

  /// People from recent mail, then the contacts of this mailbox.
  Future<List<MailRecentCorrespondent>>? _knownPeople() {
    final recent = _correspondents;
    final contacts = _contactSuggestions?.contacts().timeout(
      const Duration(seconds: 4),
      onTimeout: () => const [],
    );
    if (recent == null || contacts == null) return recent ?? contacts;
    return Future.wait([
      recent.timeout(const Duration(seconds: 4), onTimeout: () => const []),
      contacts,
    ]).then((people) => [...people.first, ...people.last]);
  }

  Future<List<MailRecentCorrespondent>> _readCorrespondents(
    MailAccountSession session,
  ) async {
    MailProvider? reader;
    var people = const <MailRecentCorrespondent>[];
    try {
      reader = _openSeparateReader();
      if (reader == null || identical(reader, _provider)) return people;
      return people = await loadStudioMailCorrespondents(
        provider: reader,
        session: session,
        sent: _sentFolder?.id,
        inbox: _knownInbox(_mailboxes)?.id,
      );
    } on Object {
      return people;
    } finally {
      if (reader is MailCloudProvider && !identical(reader, _provider)) {
        reader.dispose();
      }
      // Try again at the next check if nothing could be read.
      if (people.isEmpty && identical(session, _session)) {
        _correspondents = null;
      }
    }
  }

  MailProvider? _openSeparateReader() {
    if (_openCloudDownloadProvider case final open?) return open();
    final configuration = _readerConfiguration;
    final credentials = _credentials;
    if (configuration == null || credentials == null) return null;
    return widget.providerFactory?.call(configuration, credentials) ??
        createMailEwsProvider(
          configuration: configuration,
          credentialStore: credentials,
        );
  }

  void _displayMessage(MailHeaderRecord header, MailMessage message) {
    final effective = _loadedKeyring.isEmpty
        ? message
        : verifyOrDecryptStudioMessage(message, _loadedKeyring);
    final next = MailReaderController(
      result: MailParseResult(
        status: MailParseStatus.complete,
        message: effective,
      ),
      includeHeaders: false,
      labels: StudioMailReaderLabels(widget.strings.language),
    );
    final old = _reader;
    setState(() {
      _reader = next;
      _selected = header;
      _showMessage = true;
    });
    _retire(old);
  }

  Future<void> _openMessage(
    MailHeaderRecord header, {
    bool reload = false,
    bool Function()? handoffIsCurrent,
  }) async {
    if (_markingRead case final marking?) {
      final ticket = _openAfterMarking = Object();
      await marking;
      if (!mounted || !identical(_openAfterMarking, ticket)) return;
    }
    final provider = _provider;
    final session = _session;
    if (provider == null ||
        session == null ||
        _blocked ||
        _showingUnverifiedFolder) {
      return;
    }
    _cacheOpenTicket = null;
    final lease = session.begin();
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final capture = _mailboxCapture;
      MailMessage? cached;
      if (!reload &&
          capture != null &&
          header.flags?.isDraft != true &&
          (_mailbox?.isInbox == true || header.flags != null)) {
        try {
          cached = await capture.loadMessage(header);
        } on StudioMailMailboxStoreException {
          // Fall back to a live read if the local copy cannot be opened.
        }
      }
      if (!_current(provider, lease)) return;
      if (handoffIsCurrent?.call() == false) {
        setState(() => _busy = false);
        return;
      }
      final message =
          cached ??
          _value<MailMessage>(
            await provider.fetchMessage(
              header.remote,
              budget: const MailReadBudget(),
              lease: lease,
            ),
          );
      if (!_current(provider, lease)) return;
      if (handoffIsCurrent?.call() == false) {
        setState(() => _busy = false);
        return;
      }
      if (message.remoteIdentity != header.remote ||
          message.localId != null && message.localId != header.id) {
        throw const _EwsUiFailure(MailProblem(MailProblemCode.conflict));
      }
      _displayMessage(header, message);
      if (cached == null && capture != null) {
        try {
          await capture.cacheMessage(header, message);
          _offlineHistory.cacheChanged();
          if (_current(provider, lease)) {
            setState(() => _cacheBodyWarning = null);
          }
        } on Object catch (error) {
          final expected =
              error is StudioMailMailboxStoreException &&
              (error.code == MailProblemCode.permissionDenied ||
                  error.code == MailProblemCode.quotaExceeded);
          if (_current(provider, lease)) {
            setState(
              () => _cacheBodyWarning = expected
                  ? null
                  : widget.strings.mailCacheSaveFailed,
            );
          }
        }
      }
      if (!_current(provider, lease)) return;
      setState(() => _busy = false);
      await _markOpenedRead();
    } on Object catch (error) {
      if (!_current(provider, lease)) return;
      setState(() {
        _busy = false;
        _error = error is _EwsUiFailure
            ? _problem(error.problem, widget.strings.mailMessageFailed)
            : widget.strings.mailMessageFailed;
      });
    }
  }

  /// Marks the displayed message as read on the server. A failure needs no
  /// report, because the message just stays unread.
  Future<void> _markOpenedRead() async {
    final provider = _provider;
    final session = _session;
    final opened = _selected;
    if (provider == null ||
        session == null ||
        opened == null ||
        _blocked ||
        _needsRefresh ||
        _showingUnverifiedFolder ||
        opened.flags?.isDraft == true ||
        _isRead(opened) != false) {
      return;
    }
    final lease = session.begin();
    final done = Completer<void>();
    setState(() {
      _markingRead = done.future;
      _busy = true;
    });
    var marked = false;
    try {
      marked =
          await provider.apply(
                MailSetRead(
                  id: newStudioMailFlagOperationId(),
                  message: opened.remote,
                  read: true,
                ),
                lease,
              )
              is MailSuccess<MailUnit>;
    } on Object {
      // The next refresh shows what the server has.
    } finally {
      if (identical(_markingRead, done.future)) _markingRead = null;
      if (_current(provider, lease)) {
        setState(() {
          _busy = false;
          if (marked) _confirmedRead[opened.remote] = true;
        });
      }
      done.complete();
    }
  }

  Future<void> _apply(MailOperation command) async {
    final provider = _provider;
    final session = _session;
    final selected = _selected;
    if (provider == null ||
        session == null ||
        selected == null ||
        _blocked ||
        _needsRefresh ||
        command.message != selected.remote) {
      return;
    }
    await _applyCommands(
      switch (command) {
        MailSetRead(:final read) =>
          read ? MailBulkFlagAction.markRead : MailBulkFlagAction.markUnread,
        MailSetFlagged(:final flagged) =>
          flagged ? MailBulkFlagAction.flag : MailBulkFlagAction.unflag,
        MailMove() => MailBulkFlagAction.move,
        MailDelete() => MailBulkFlagAction.delete,
        MailArchive() => MailBulkFlagAction.archive,
      },
      ['ews-message-${selected.id.value}'],
      mailboxGeneration: _mailboxGeneration,
      singleMessage: true,
      membershipConfirmed: true,
      destination: command is MailMove ? command.destination : null,
    );
  }

  Future<List<MailMailbox>> _archiveFolders(
    MailProvider provider,
    MailOperationLease lease,
  ) async {
    final result = await provider.listMailboxes(lease);
    return switch (result) {
      MailSuccess<List<MailMailbox>>(:final value) => value,
      MailFailure<List<MailMailbox>>() =>
        throw const StudioMailArchiveDestinationException(
          StudioMailArchiveDestinationFailure.unavailable,
        ),
    };
  }

  Future<void> _openArchiveDestination() async {
    final provider = _provider;
    final session = _session;
    final owner = _draftStore;
    if (provider == null ||
        session == null ||
        owner is! StudioMailArchiveSettingsStore ||
        widget.cloudService == MailCloudService.gmail ||
        !_capabilities.supports(MailCapability.move) ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    bool current() =>
        _current(provider, lease) &&
        identical(session, _session) &&
        identical(owner, _draftStore) &&
        !_routeRetired &&
        !_navigating;
    setState(() => _dialogOpen = true);
    try {
      final saved = await showStudioMailArchiveSettings(
        context,
        strings: widget.strings,
        accountLabel: _sender,
        providerAccount: provider.account,
        store: owner as StudioMailArchiveSettingsStore,
        loadFolders: () => _archiveFolders(provider, lease),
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
      if (mounted &&
          identical(provider, _provider) &&
          identical(session, _session)) {
        setState(() => _dialogOpen = false);
      }
    }
  }

  Future<void> _applyBulkAction(
    MailBulkFlagAction action,
    List<String> ids, {
    required int mailboxGeneration,
    bool singleMessage = false,
  }) async {
    if (action.isFlagAction) {
      await _applyCommands(action, ids, mailboxGeneration: mailboxGeneration);
      return;
    }
    final provider = _provider;
    final session = _session;
    final mailbox = _mailbox;
    final owner = _draftStore;
    if (!mounted ||
        provider == null ||
        session == null ||
        mailbox == null ||
        _blocked ||
        _needsRefresh ||
        mailboxGeneration != _mailboxGeneration ||
        ids.isEmpty ||
        ids.length > MailBulkFlagPlan.maxMessages ||
        ids.toSet().length != ids.length ||
        (action == MailBulkFlagAction.move &&
            (widget.cloudService == MailCloudService.gmail ||
                !_capabilities.supports(MailCapability.move))) ||
        (action == MailBulkFlagAction.delete &&
            !_capabilities.supports(MailCapability.delete)) ||
        (action == MailBulkFlagAction.archive && !_canArchive)) {
      return;
    }
    final frozenIds = List<String>.unmodifiable(ids);
    final selected = <MailHeaderRecord>[];
    for (final id in frozenIds) {
      final matches = _headers.where(
        (header) => 'ews-message-${header.id.value}' == id,
      );
      if (matches.length != 1) return;
      selected.add(matches.single);
    }
    final frozenSelection = List<MailHeaderRecord>.unmodifiable(selected);
    if (singleMessage &&
        (frozenSelection.length != 1 ||
            !identical(_selected, frozenSelection.single))) {
      return;
    }
    final archive = action == MailBulkFlagAction.archive;
    final gmailArchive =
        archive && widget.cloudService == MailCloudService.gmail;
    final lease = session.begin();
    bool currentScope() {
      if (!_current(provider, lease) ||
          !identical(_session, session) ||
          !identical(_draftStore, owner) ||
          !identical(_mailbox, mailbox) ||
          mailboxGeneration != _mailboxGeneration ||
          (singleMessage && !identical(_selected, frozenSelection.single)) ||
          _busy ||
          _needsRefresh) {
        return false;
      }
      final current = {for (final header in _headers) header.id: header.remote};
      return frozenSelection.every(
        (target) => current[target.id] == target.remote,
      );
    }

    MailMailboxId? destination;
    MailMailbox? resolvedArchive;
    final archiveStore =
        !gmailArchive && owner is StudioMailArchiveSettingsStore
        ? owner as StudioMailArchiveSettingsStore
        : null;
    MailArchiveDestinationSettings? archiveSettings;
    var confirmed = false;
    setState(() => _dialogOpen = true);
    try {
      if (archive && archiveStore != null) {
        archiveSettings = await readStudioMailArchiveSettings(
          archiveStore,
          isCurrent: currentScope,
        );
        resolvedArchive = await resolveStudioMailSavedArchiveDestination(
          settings: archiveSettings,
          providerAccount: provider.account,
          loadFolders: () => _archiveFolders(provider, lease),
          isCurrent: currentScope,
        );
        if (!currentScope()) return;
        if (resolvedArchive?.id == mailbox.id) {
          setState(() => _notice = widget.strings.mailArchiveSameFolder);
          return;
        }
      }
      if (archive &&
          !gmailArchive &&
          resolvedArchive == null &&
          provider is MailArchiveDestinationResolver) {
        final resolution = await (provider as MailArchiveDestinationResolver)
            .resolveArchiveDestination(lease);
        if (!currentScope()) return;
        switch (resolution) {
          case MailSuccess<MailMailbox>(:final value):
            if (value.id.account != provider.account || value.isLabel) {
              setState(() => _error = widget.strings.mailMutationCheckFailed);
              return;
            }
            if (value.id == mailbox.id) {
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
      if (!mounted || !currentScope()) return;
      if (gmailArchive) {
        confirmed = await confirmStudioMailGmailArchiveSelection(
          context,
          strings: widget.strings,
          count: frozenSelection.length,
          accountLabel: _sender,
          source: mailbox,
        );
      } else if (archive) {
        destination = await showStudioMailArchiveSelection(
          context,
          strings: widget.strings,
          count: frozenSelection.length,
          accountLabel: _sender,
          source: mailbox,
          destinations: List<MailMailbox>.unmodifiable(_mailboxes),
          resolvedDestination: resolvedArchive,
          rememberedDestination: archiveSettings?.destination != null,
        );
        confirmed = destination != null;
      } else if (action == MailBulkFlagAction.move) {
        destination = await showStudioMailMoveSelection(
          context,
          strings: widget.strings,
          count: frozenSelection.length,
          accountLabel: _sender,
          source: mailbox,
          destinations: List<MailMailbox>.unmodifiable(_mailboxes),
        );
        confirmed = destination != null;
      } else {
        confirmed = await confirmStudioMailDeleteSelection(
          context,
          strings: widget.strings,
          count: frozenSelection.length,
          accountLabel: _sender,
          source: mailbox,
          provider: frozenSelection.first.remote.provider,
        );
      }
      if (confirmed && archiveSettings != null && archiveStore != null) {
        await verifyStudioMailArchiveSettings(
          archiveStore,
          archiveSettings,
          isCurrent: currentScope,
        );
      }
    } on StudioMailArchiveDestinationException catch (problem) {
      confirmed = false;
      if (currentScope()) {
        setState(
          () => _error = widget.strings.mailArchiveDestinationFailure(
            problem.failure,
          ),
        );
      }
    } on Object {
      confirmed = false;
      if (currentScope()) {
        setState(
          () => _error = archive && !gmailArchive
              ? widget.strings.mailArchiveSettingsLoadFailed
              : widget.strings.mailMutationCheckFailed,
        );
      }
    } finally {
      if (mounted &&
          identical(_provider, provider) &&
          identical(_session, session)) {
        setState(() => _dialogOpen = false);
      }
    }
    if (!confirmed || !currentScope()) return;
    await _applyCommands(
      archive && !gmailArchive ? MailBulkFlagAction.move : action,
      frozenIds,
      mailboxGeneration: mailboxGeneration,
      membershipConfirmed: true,
      frozenSelection: frozenSelection,
      destination: destination,
      singleMessage: singleMessage,
      resolvedArchiveDestination: resolvedArchive?.id,
    );
  }

  Future<void> _applyCommands(
    MailBulkFlagAction action,
    List<String> ids, {
    required int mailboxGeneration,
    bool singleMessage = false,
    bool membershipConfirmed = false,
    List<MailHeaderRecord>? frozenSelection,
    MailMailboxId? destination,
    MailMailboxId? resolvedArchiveDestination,
    ValueChanged<MailBulkFlagReport>? onResult,
  }) async {
    final provider = _provider;
    final session = _session;
    final mailbox = _mailbox;
    if (!mounted ||
        provider == null ||
        session == null ||
        mailbox == null ||
        _blocked ||
        _needsRefresh ||
        mailboxGeneration != _mailboxGeneration ||
        ids.isEmpty ||
        ids.length > MailBulkFlagPlan.maxMessages ||
        ids.toSet().length != ids.length ||
        (!action.isFlagAction && !membershipConfirmed) ||
        (action == MailBulkFlagAction.move &&
            (widget.cloudService == MailCloudService.gmail ||
                !_capabilities.supports(MailCapability.move) ||
                destination == null ||
                destination == mailbox.id ||
                destination.account != provider.account ||
                (destination != resolvedArchiveDestination &&
                    !_mailboxes.any((folder) => folder.id == destination)))) ||
        (action == MailBulkFlagAction.delete &&
            !_capabilities.supports(MailCapability.delete)) ||
        (action == MailBulkFlagAction.archive && !_canArchive) ||
        (action != MailBulkFlagAction.move && destination != null)) {
      return;
    }
    if (frozenSelection != null && frozenSelection.length != ids.length) {
      return;
    }
    final selected = <MailHeaderRecord>[];
    for (var index = 0; index < ids.length; index++) {
      final matches = _headers.where(
        (header) => 'ews-message-${header.id.value}' == ids[index],
      );
      if (matches.length != 1) return;
      final frozen = frozenSelection?[index];
      if (frozen != null &&
          (frozen.id != matches.single.id ||
              frozen.remote != matches.single.remote)) {
        return;
      }
      selected.add(frozen ?? matches.single);
    }
    final lease = session.begin();
    final plan = MailBulkFlagPlan(
      id: newStudioMailFlagOperationId(),
      mailbox: mailbox.id,
      provider: selected.first.remote.provider,
      messages: [for (final header in selected) header.remote],
      action: action,
      destination: destination,
    );
    bool currentScope() {
      if (!_current(provider, lease) ||
          !identical(_session, session) ||
          mailboxGeneration != _mailboxGeneration ||
          !identical(_mailbox, mailbox)) {
        return false;
      }
      final current = {for (final header in _headers) header.id: header.remote};
      return selected.every((target) => current[target.id] == target.remote);
    }

    final cancellation = MailCancellationSource();
    final owner = _draftStore;
    // Foreground-only custom hosts have no receipt to write after a late reply.
    // Durable owners must remain open until their coordinator finishes it.
    final settled = owner is StudioMailFlagJournalOwner
        ? Completer<void>()
        : null;
    if (settled != null) _pendingFlagWrite = settled.future;
    setState(() {
      _bulkCancellation = cancellation;
      _bulkReport = null;
      _bulkSubjects = Map.unmodifiable({
        for (final header in selected) header.remote: header.envelope.subject,
      });
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (!action.isFlagAction) {
        // Retire the saved observation before a membership change. Neither a
        // late cache event nor a stale capture can restore a moved row.
        await _stopCachedView();
      }
      final report = await MailBulkFlagCoordinator().run(
        plan: plan,
        lease: lease,
        cancellation: cancellation.token,
        isScopeCurrent: currentScope,
        journal: studioMailFlagJournal(
          owner: owner,
          requireDurable: widget.draftStoreFactory == null,
          sourceAccount: provider.account,
          provider: plan.provider,
          subjects: [for (final header in selected) header.envelope.subject],
          isCurrent: () => currentScope() && identical(owner, _draftStore),
        ),
        onProgress: (report) {
          if (currentScope() && identical(_bulkCancellation, cancellation)) {
            setState(() => _bulkReport = report);
          }
        },
        apply: (operation, operationLease) async {
          if (provider is MailMutationReceiptProvider) {
            return MailBulkFlagAttempt.fromReceiptResult(
              await (provider as MailMutationReceiptProvider).applyWithReceipt(
                operation,
                operationLease,
              ),
            );
          }
          return MailBulkFlagAttempt.fromResult(
            await provider.apply(operation, operationLease),
          );
        },
      );
      if (!currentScope()) return;
      MailReaderController? retiredReader;
      setState(() {
        _bulkReport = report;
        final updates = <MailRemoteIdentity, MailHeaderRecord>{};
        for (var i = 0; i < report.items.length; i++) {
          final result = report.items[i];
          if (result.outcome != MailBulkFlagOutcome.confirmed) continue;
          final header = selected[i];
          final operation = result.operation;
          if (operation is MailMove ||
              operation is MailDelete ||
              operation is MailArchive) {
            _confirmedRead.remove(header.remote);
            _confirmedFlagged.remove(header.remote);
            _headers = _headers
                .where((row) => row.remote != header.remote)
                .toList();
            if (_selected?.remote == header.remote) {
              retiredReader = _reader;
              _reader = null;
              _selected = null;
              _showMessage = false;
            }
            _next = null;
            continue;
          }
          if (operation is MailSetRead) {
            _confirmedRead[header.remote] = operation.read;
          } else if (operation is MailSetFlagged) {
            _confirmedFlagged[header.remote] = operation.flagged;
          }
          final flags = header.flags;
          updates[header.remote] = MailHeaderRecord(
            id: header.id,
            remote: header.remote,
            envelope: header.envelope,
            conversationId: header.conversationId,
            tags: header.tags,
            flags: flags == null
                ? null
                : MailMessageFlags(
                    isRead: operation is MailSetRead
                        ? operation.read
                        : flags.isRead,
                    isFlagged: operation is MailSetFlagged
                        ? operation.flagged
                        : flags.isFlagged,
                    isAnswered: flags.isAnswered,
                    isDraft: flags.isDraft,
                    isDeleted: flags.isDeleted,
                  ),
          );
        }
        _headers = [
          for (final header in _headers) updates[header.remote] ?? header,
        ];
        if (_selected case final opened?) {
          _selected = updates[opened.remote] ?? opened;
        }
        _notice = !action.isFlagAction && report.confirmedCount == 1
            ? (_cloud
                  ? widget.strings.mailCloudFolderChanged
                  : widget.strings.ewsFolderChanged)
            : singleMessage && report.confirmedCount == 1
            ? (_cloud
                  ? widget.strings.mailCloudActionConfirmed
                  : widget.strings.ewsActionConfirmed)
            : widget.strings.mailBulkSummary(report);
        if (report.requiresRefresh) {
          _needsRefresh = true;
          final problem =
              report.items.singleOrNull?.problem ?? report.stopProblem;
          _error = !action.isFlagAction && report.confirmedCount == 1
              ? null
              : singleMessage
              ? (problem == null
                    ? widget.strings.ewsMutationFailed
                    : _problem(problem, widget.strings.ewsMutationFailed))
              : widget.strings.mailWorkspaceRefreshRequired;
        }
      });
      _retire(retiredReader);
      onResult?.call(report);
      // These are per-command confirmations. Persisting a synthetic full snapshot
      // here would turn unknown flags into invented observations.
    } on _AccountOwnerReleaseFailure {
      // The cache stop reports the failure and retains its observer handles.
      // No membership command may dispatch until explicit cleanup succeeds.
    } finally {
      if (settled != null) {
        settled.complete();
        if (identical(_pendingFlagWrite, settled.future)) {
          _pendingFlagWrite = null;
        }
      }
      if (_current(provider, lease) &&
          identical(_bulkCancellation, cancellation)) {
        setState(() {
          _bulkCancellation = null;
          _busy = false;
        });
      }
    }
  }

  Future<void> _delete() async {
    final provider = _provider;
    final session = _session;
    final selected = _selected;
    if (provider == null ||
        session == null ||
        selected == null ||
        _blocked ||
        _needsRefresh ||
        !_capabilities.supports(MailCapability.delete)) {
      return;
    }
    final mailboxGeneration = _mailboxGeneration;
    final lease = session.begin();
    setState(() => _dialogOpen = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _cloud ? widget.strings.mailCloudDelete : widget.strings.ewsDelete,
        ),
        content: Text(
          _cloud
              ? widget.strings.mailCloudDeleteExplanation
              : widget.strings.ewsDeleteExplanation,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(widget.strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _cloud
                  ? widget.strings.mailCloudDelete
                  : widget.strings.ewsDelete,
            ),
          ),
        ],
      ),
    );
    if (!_current(provider, lease)) return;
    setState(() => _dialogOpen = false);
    if (confirmed == true &&
        mailboxGeneration == _mailboxGeneration &&
        _selected?.id == selected.id &&
        _selected?.remote == selected.remote) {
      await _apply(
        MailDelete(id: 'delete-${++_serial}', message: selected.remote),
      );
    }
  }

  StudioMailOutboxSubmit _outboxSubmit(
    MailProvider provider,
    MailSubmissionProvider submission,
    MailOperationLease lease,
    StudioMailOutboxStore store,
    String sender,
  ) => (message, {required attemptId}) async {
    if (!_current(provider, lease) ||
        message.account != store.account ||
        message.envelope.sender != sender) {
      return MailSubmissionResult(
        attemptId: attemptId,
        outcome: MailSubmissionOutcome.rejected,
      );
    }
    // The disk identity is stable across connections; provider identities belong
    // to this verified live session. Rebind only identity, never MIME/envelope.
    final prepared = MailPreparedMessage(
      account: provider.account,
      draftId: message.draftId,
      draftRevision: message.draftRevision,
      wire: message.wire,
      envelope: message.envelope,
    );
    final smart = _smartComposeSource;
    final MailSmartComposeProvider? smartProvider =
        submission is MailSmartComposeProvider
        ? submission as MailSmartComposeProvider
        : null;
    final result =
        smartProvider != null &&
            smart != null &&
            // It would compose the text anew, without the protection.
            !isMailMimeProtected(message.wire) &&
            smart.source.account == provider.account
        ? await smartProvider.sendSmartReplyOrForward(
            forward: smart.forward,
            source: smart.source,
            message: prepared,
            attemptId: attemptId,
            lease: lease,
            replaceMime: smart.replaceMime,
          )
        : await submission.submit(prepared, attemptId: attemptId, lease: lease);
    if (_current(provider, lease) &&
        result.attemptId == attemptId &&
        result.outcome == MailSubmissionOutcome.accepted) {
      _smartComposeSource = null;
      if (result.sentCopySaved == true) {
        _folderActivity.add(StudioMailFolderActivityKind.sent);
      }
    }
    return result;
  };

  Future<MailOutboxEntry> _runOutboxSubmission(
    StudioMailDraftStore owner,
    bool Function() current,
    Future<MailOutboxEntry> Function() action,
  ) async {
    if (!current() || _submissionStorage != null) {
      throw const StudioMailDraftStoreException(MailProblemCode.unavailable);
    }
    // This queue entry is already durable. Retain its owner from the attempt
    // marker through the final receipt, even if its modal session is retired.
    final storage = _SubmissionStorage(owner)..markPreserved();
    _submissionStorage = storage;
    try {
      return await action();
    } finally {
      storage.complete();
      if (identical(_submissionStorage, storage)) _submissionStorage = null;
    }
  }

  Future<void> _openOutbox() => runStudioMailOperation(() async {
    final provider = _provider;
    final session = _session;
    final submission = _submission;
    if (provider == null ||
        session == null ||
        submission == null ||
        !_connected ||
        (_blocked || _outboxFolder != null)) {
      return;
    }
    final lease = session.begin();
    if (!await _restoreDraftStore(provider, session, lease)) return;
    if (!mounted || !_current(provider, lease)) return;
    final store = switch (_draftStore) {
      StudioMailOutboxStore value => value,
      _ => null,
    };
    if (store == null) {
      setState(() => _error = widget.strings.mailOutboxFailed);
      return;
    }
    final sender = _sender;
    final draftOwner = _draftStore!;
    final folderKey = GlobalKey();
    bool current() =>
        _current(provider, lease) && identical(store, _draftStore);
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
          submit: _outboxSubmit(provider, submission, lease, store, sender),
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
            unawaited(_compose());
          },
        );
      });
    } on Object {
      if (current()) setState(() => _error = widget.strings.mailOutboxFailed);
    } finally {
      if (_current(provider, lease)) setState(() => _dialogOpen = false);
    }
  });

  Future<MailOutboxEntry?> _sendThroughOutbox(
    StudioMailDraft draft,
    StudioMailOutboxStore store,
    MailProvider provider,
    MailOperationLease lease, {
    bool Function()? allowDispatch,
  }) async {
    final priorUncertainty = _submissionUncertain;
    final sender = _sender;
    final submission = _submission!;
    final accountEpoch = _accountEpoch;
    final storage = _SubmissionStorage(_draftStore!);
    _submissionStorage = storage;
    setState(() {
      _draft = draft;
      _busy = true;
      _error = null;
      _notice = null;
    });
    var queued = false;
    try {
      final entry = await _clearingServerDraft(
        _draftStore!,
        () => store.enqueueOutbox(draft, sender, keyring: _cryptoKeyring),
      );
      queued = true;
      storage.markPreserved();
      if (!_current(provider, lease)) return null;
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
        submit: _outboxSubmit(provider, submission, lease, store, sender),
        isCurrent: () =>
            !_navigating &&
            accountEpoch == _accountEpoch &&
            _current(provider, lease) &&
            identical(store, _draftStore) &&
            (allowDispatch?.call() ?? true),
        acknowledgeUncertain: priorUncertainty,
      );
      if (!_current(provider, lease)) return null;
      setState(() {
        _notice = completed.state == MailOutboxState.submitted
            ? (_cloud && completed.result?.sentCopySaved != true
                  ? widget.strings.mailCloudSubmissionAccepted
                  : null)
            : '${widget.strings.mailOutboxState(completed.state)}. ${widget.strings.mailOutboxInspect}';
        if (completed.state == MailOutboxState.uncertain ||
            (completed.priorSubmissionUncertain &&
                completed.state != MailOutboxState.submitted)) {
          _error = widget.strings.mailOutboxUncertainExplanation;
        }
      });
      return completed;
    } on Object catch (error) {
      if (_current(provider, lease)) {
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
      storage.complete();
      if (identical(_submissionStorage, storage)) _submissionStorage = null;
      if (_current(provider, lease)) setState(() => _busy = false);
    }
  }

  Future<void> _openDrafts() => runStudioMailOperation(() async {
    final provider = _provider;
    final session = _session;
    if (provider == null || session == null || !_connected || _blocked) return;
    final lease = session.begin();
    if (!await _restoreDraftStore(provider, session, lease)) return;
    if (!_current(provider, lease)) return;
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
        _current(provider, lease) && identical(store, _draftStore);
    StudioMailStoredDraft? chosen;
    var catalogOpened = false;
    setState(() => _dialogOpen = true);
    try {
      final retained = _draft;
      if (retained != null) {
        await store.save(retained, submissionUncertain: _submissionUncertain);
      }
      if (!mounted || !current()) return;
      await _serverDraftWork;
      if (!mounted || !current()) return;
      catalogOpened = true;
      chosen = await showDialog<StudioMailStoredDraft>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StudioMailDraftsDialog(
          strings: widget.strings,
          catalog: catalog,
          isCurrent: current,
          onDeleted: _serverDrafts == null
              ? null
              : (summary) {
                  if (summary.serverCopy case final copy?) {
                    _removeServerDraft(copy);
                  }
                },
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
            _draftStore = null;
            _draft = null;
            _submissionUncertain = false;
          }
        });
        if (catalogOpened) await _closeDraftStore(store);
      }
      chosen = null;
    } finally {
      if (_current(provider, lease)) setState(() => _dialogOpen = false);
    }
    if (chosen != null && current()) await _compose();
  });

  Future<void> _compose({
    StudioMailDraft? initial,
    MailParseResult? originalMessage,
    ({MailRemoteIdentity source, bool forward, bool replaceMime})? smartSource,
  }) => runStudioMailOperation(() async {
    _smartComposeSource = smartSource;
    final provider = _provider;
    final session = _session;
    if (provider == null || session == null || !_connected || _blocked) {
      return;
    }
    final lease = session.begin();
    if (!await _restoreDraftStore(provider, session, lease)) return;
    if (!mounted || !_current(provider, lease)) return;
    final store = _draftStore!;
    final outbox = switch (store) {
      StudioMailOutboxStore value => value,
      _ => null,
    };
    final catalog = switch (store) {
      StudioMailDraftCatalog value => value,
      _ => null,
    };
    final fresh = initial != null || _draft == null;
    if (initial != null && (catalog != null || _draft == null)) {
      setState(() => _busy = true);
      try {
        final retained = _draft;
        if (retained != null) {
          await store.save(retained, submissionUncertain: _submissionUncertain);
        }
        if (!_current(provider, lease)) return;
        final prepared = await prepareStudioMailComposeDraft(
          store,
          initial,
          replyOrForward: originalMessage != null,
          isCurrent: () =>
              _current(provider, lease) && identical(store, _draftStore),
        );
        if (!_current(provider, lease)) return;
        final created = catalog == null
            ? StudioMailStoredDraft(draft: prepared, submissionUncertain: false)
            : await catalog.createDraft(prepared);
        if (!_current(provider, lease)) return;
        setState(() {
          _draft = created.draft;
          _submissionUncertain = created.submissionUncertain;
          _error = null;
          _notice = null;
        });
      } on Object {
        if (_current(provider, lease)) {
          setState(() => _error = widget.strings.mailDraftListFailed);
        }
        return;
      } finally {
        if (_current(provider, lease)) setState(() => _busy = false);
      }
    } else if (initial != null && _draft != null) {
      setState(() => _error = widget.strings.mailRetainedDraft);
      return;
    }
    if (!mounted || !_current(provider, lease)) return;
    final selectedId = catalog?.selectedDraftId;
    final selectionEpoch = catalog?.selectionEpoch;
    final mailbox = switch (store) {
      StudioMailMailboxStoreOwner value => value.mailboxStore,
      _ => null,
    };
    bool currentDraft() =>
        _current(provider, lease) &&
        identical(store, _draftStore) &&
        catalog?.selectedDraftId == selectedId &&
        catalog?.selectionEpoch == selectionEpoch;
    setState(() => _dialogOpen = true);
    final links = _serverDrafts == null
        ? null
        : switch (store) {
            StudioMailServerDraftStore value => value,
            _ => null,
          };
    StudioMailDraft? openedDraft;
    var syncedWhenOpened = false;
    if (links != null && selectedId != null) {
      try {
        final copy = await links.loadServerCopy(selectedId);
        final draft = _draft;
        syncedWhenOpened =
            copy != null &&
            draft != null &&
            copy.fingerprint == studioMailDraftFingerprint(draft);
      } on Object {
        // Unknown counts as changed.
      }
      if (!mounted || !_current(provider, lease)) return;
    }
    final draft = await showStudioKeyboardDialog<StudioMailDraft>(
      context: context,
      builder: (context) => StudioMailComposeDialog(
        strings: widget.strings,
        from: _sender,
        canSend: _canSend,
        initialDraft: _draft ?? initial,
        originalMessage: originalMessage,
        previousSubmissionUncertain: _submissionUncertain,
        onReady: (snapshot) => openedDraft = snapshot,
        composeToolsStore: switch (store) {
          StudioMailComposeToolsStore value => value,
          _ => null,
        },
        isComposeToolsCurrent: currentDraft,
        loadRecentRecipients: studioMailRecentRecipientLoader(
          mailbox,
          isCurrent: currentDraft,
          history: _knownPeople(),
          sentPath: _sentFolder?.id.value,
          inboxPath: _mailboxes
              .where((folder) => folder.isInbox)
              .firstOrNull
              ?.id
              .value,
          excludedPaths: [
            for (final folder in _mailboxes)
              if (studioMailExcludedRecentRecipientFolder(folder.displayName))
                folder.id.value,
          ],
        ),
        searchDirectory: _contactSuggestions?.searchDirectory,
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
        onQueueDraft: outbox != null && _canSend
            ? (snapshot) async {
                if (!currentDraft()) {
                  throw const StudioMailDraftStoreException(
                    MailProblemCode.unavailable,
                  );
                }
                await _clearingServerDraft(
                  store,
                  () => outbox.enqueueOutbox(
                    snapshot,
                    _sender,
                    keyring: _cryptoKeyring,
                  ),
                );
                if (_current(provider, lease)) {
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
          await _clearingServerDraft(store, store.clear);
          if (_current(provider, lease) && identical(store, _draftStore)) {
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
          await store.save(snapshot, submissionUncertain: _submissionUncertain);
        },
      ),
    );
    if (!_current(provider, lease)) return;
    setState(() => _dialogOpen = false);
    final kept = _draft;
    if (draft == null &&
        kept != null &&
        // The mailbox must not get a readable copy.
        kept.encryptMode == StudioMailCryptoMode.none &&
        links != null &&
        selectedId != null &&
        currentDraft() &&
        !_submissionUncertain) {
      final sender = _sender;
      _queueServerDraftWork((server, session) async {
        final copy = await links.loadServerCopy(selectedId);
        if (studioMailDraftNeedsUpload(
          draft: kept,
          opened: openedDraft,
          fresh: fresh,
          syncedWhenOpened: syncedWhenOpened,
          copy: copy,
        )) {
          await saveStudioMailServerDraft(
            provider: server,
            store: links,
            draftId: selectedId,
            draft: kept,
            sender: sender,
            session: session,
          );
          return true;
        }
        final fingerprint = studioMailDraftFingerprint(kept);
        if (copy != null && copy.fingerprint != fingerprint) {
          // The same content as the editor writes it.
          await links.linkServerCopy(
            selectedId,
            MailDraftServerCopy(
              itemId: copy.itemId,
              changeKey: copy.changeKey,
              fingerprint: fingerprint,
            ),
          );
        }
        return false;
      }, reportFailure: true);
    }
    if (draft == null || !currentDraft() || !_canSend) return;
    if (outbox != null) {
      await _sendThroughOutbox(draft, outbox, provider, lease);
      return;
    }
    setState(() {
      _draft = draft;
      _busy = true;
      _error = null;
      _notice = widget.strings.sending;
    });
    var attempted = false;
    final wasPreviouslyUncertain = _submissionUncertain;
    final accountEpoch = _accountEpoch;
    final storage = _SubmissionStorage(store);
    _submissionStorage = storage;
    try {
      final rawWire = buildStudioMailMessage(draft, _sender).renderMessage();
      Uint8List wireBytes = Uint8List.fromList(utf8.encode(rawWire));
      if (draft.isProtected) {
        wireBytes = protectMailMime(
          plainMime: wireBytes,
          keyring: await _cryptoKeyring(),
          sender: draft.sender?.address ?? _sender,
          recipients: draft.recipients.envelope,
          signMode: draft.signMode,
          encryptMode: draft.encryptMode,
        );
      }
      final attempt =
          '${_cloud ? 'cloud' : (_jmap ? 'jmap' : 'ews')}-send-${++_serial}';
      final message = MailPreparedMessage(
        account: provider.account,
        draftId: 'session-draft',
        draftRevision: _serial,
        wire: MailBytes(wireBytes),
        envelope: MailTransportEnvelope(
          sender: _sender,
          recipients: draft.recipients.envelope,
        ),
      );
      lease.checkCurrent();
      await store.save(draft, submissionUncertain: true);
      storage.markPreserved();
      lease.checkCurrent();
      _submissionUncertain = true;
      // Closing can wait for this preservation. Its intent must still stop the
      // first dispatch; a response already in flight keeps its persistence path.
      if (_navigating || accountEpoch != _accountEpoch) {
        setState(() => _notice = null);
        return;
      }
      attempted = true;
      final submission = _submission!;
      final smart = _smartComposeSource;
      final MailSmartComposeProvider? smartProvider =
          submission is MailSmartComposeProvider
          ? submission as MailSmartComposeProvider
          : null;
      final result =
          smartProvider != null &&
              smart != null &&
              !isMailMimeProtected(message.wire) &&
              smart.source.account == provider.account
          ? await smartProvider.sendSmartReplyOrForward(
              forward: smart.forward,
              source: smart.source,
              message: message,
              attemptId: attempt,
              lease: lease,
              replaceMime: smart.replaceMime,
            )
          : await submission.submit(message, attemptId: attempt, lease: lease);
      if (result.attemptId == attempt &&
          result.outcome == MailSubmissionOutcome.accepted) {
        _smartComposeSource = null;
      }
      final outcome = result.attemptId == attempt
          ? result.outcome
          : MailSubmissionOutcome.uncertain;
      if (outcome == MailSubmissionOutcome.rejected ||
          outcome == MailSubmissionOutcome.retryableFailure) {
        // Only a matching, definite provider result can retire this attempt's
        // marker. An earlier uncertain attempt remains guarded independently.
        await store.saveRejectedDraft(
          draft,
          wasPreviouslyUncertain: wasPreviouslyUncertain,
        );
      }
      final cleared = outcome == MailSubmissionOutcome.accepted
          ? await _clearAcceptedDraft(store)
          : false;
      if (!_current(provider, lease)) return;
      if (outcome == MailSubmissionOutcome.accepted &&
          result.sentCopySaved == true) {
        _folderActivity.add(StudioMailFolderActivityKind.sent);
      }
      setState(() {
        _busy = false;
        _notice = null;
        _submissionUncertain = outcome == MailSubmissionOutcome.accepted
            ? !cleared
            : outcome == MailSubmissionOutcome.uncertain ||
                  wasPreviouslyUncertain;
        if (outcome == MailSubmissionOutcome.accepted) {
          _draft = cleared ? null : draft;
          if (!cleared) {
            _notice = widget.strings.mailDraftAcceptedCleanupFailed;
          } else if (_cloud && result.sentCopySaved != true) {
            _notice = widget.strings.mailCloudSubmissionAccepted;
          }
        } else {
          final feedback = _cloud && result.problem != null
              ? _problem(result.problem!, '')
              : '';
          _error = outcome == MailSubmissionOutcome.uncertain
              ? widget.strings.mailSubmissionUncertain
              : [
                  if (feedback.isNotEmpty) feedback,
                  widget.strings.ewsSubmissionRejected,
                ].join(' ');
        }
      });
    } on Object catch (error) {
      if (!_current(provider, lease)) return;
      setState(() {
        _busy = false;
        _notice = null;
        _submissionUncertain = _submissionUncertain || attempted;
        _error = _submissionUncertain
            ? widget.strings.mailSubmissionUncertain
            : error is MailProtectionException
            ? widget.strings.mailProtectionProblem(error.problem)
            : error is StudioMailDraftStoreException
            ? widget.strings.mailDraftStorageFailed
            : widget.strings.ewsSubmissionRejected;
      });
    } finally {
      storage.complete();
      if (identical(_submissionStorage, storage)) _submissionStorage = null;
      if (_current(provider, lease) && _busy) {
        setState(() => _busy = false);
      }
    }
  });

  Future<void> _reply({
    required bool forward,
    bool replyAll = false,
    bool includeAttachments = false,
  }) async {
    final result = _reader?.result;
    final message = result?.message;
    if (result == null || message == null || !_canSend || _blocked) return;
    // Legacy injected stores expose one slot; catalogs keep independent replies.
    // _compose also guards after asynchronous account-store restoration.
    if (_draft != null && _draftStore is! StudioMailDraftCatalog) {
      setState(() {
        _error = widget.strings.mailRetainedDraft;
        _notice = null;
      });
      return;
    }
    final selectedRemote = _selected?.remote;
    final canSmartCompose =
        selectedRemote != null && _submission is MailSmartComposeProvider;
    try {
      await _compose(
        originalMessage: result,
        smartSource: canSmartCompose
            ? (source: selectedRemote, forward: forward, replaceMime: true)
            : null,
        initial: includeAttachments
            ? buildStudioMailForwardWithAttachmentsDraft(
                result,
                truncationNotice: widget.strings.mailQuotedTextTruncated,
                forwardNotice: widget.strings.mailAttachedForwardNotice,
              )
            : replyAll
            ? buildStudioMailReplyAllDraft(
                message,
                sender: _sender,
                sourceStatus: result.status,
                truncationNotice: widget.strings.mailQuotedTextTruncated,
              )
            : buildStudioMailReplyDraft(
                message,
                forward: forward,
                sourceStatus: result.status,
                truncationNotice: widget.strings.mailQuotedTextTruncated,
                forwardNotice: widget.strings.mailTextOnlyForward,
              ),
      );
    } on StudioMailForwardAttachmentsUnavailable {
      if (includeAttachments && canSmartCompose) {
        await _compose(
          originalMessage: result,
          smartSource: (
            source: selectedRemote,
            forward: true,
            replaceMime: false,
          ),
          initial: buildStudioMailReplyDraft(
            message,
            forward: true,
            sourceStatus: result.status,
            truncationNotice: widget.strings.mailQuotedTextTruncated,
            forwardNotice: widget.strings.mailSmartForwardServerNotice,
          ),
        );
        return;
      }
      if (mounted) {
        setState(() {
          _error = widget.strings.mailForwardAttachmentsUnavailable;
          _notice = null;
        });
      }
    } on StudioMailReplyRecipientsUnavailable {
      if (mounted) {
        setState(() => _error = widget.strings.mailReplyRecipientsUnavailable);
      }
    } on StudioMailReplyUnavailable {
      if (mounted) {
        setState(() => _error = widget.strings.mailPlainTextUnavailable);
      }
    }
  }

  Future<void> _openIndexedSearch({String initialQuery = ''}) async {
    final provider = _provider;
    final session = _session;
    final store = _mailboxCapture?.store;
    final mailbox = _mailbox;
    if (_blocked ||
        provider == null ||
        session == null ||
        store is! StudioMailIndexedSearchStore ||
        mailbox == null) {
      return;
    }
    final lease = session.begin();
    bool current() =>
        _current(provider, lease) && identical(store, _mailboxCapture?.store);
    setState(() => _dialogOpen = true);
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => StudioMailIndexedSearchDialog(
          strings: widget.strings,
          store: store,
          currentMailbox: mailbox.id,
          isCurrent: current,
          initialQuery: initialQuery,
        ),
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _openServerSearch({String initialQuery = ''}) async {
    final provider = _provider;
    final session = _session;
    final mailbox = _mailbox;
    if (_blocked ||
        provider == null ||
        provider is! MailProviderSearch ||
        session == null ||
        mailbox == null) {
      return;
    }
    final searchProvider = provider as MailProviderSearch;
    if (searchProvider.searchFields.isEmpty) return;
    final lease = session.begin();
    final generation = _mailboxGeneration;
    bool current() =>
        _current(provider, lease) &&
        identical(session, _session) &&
        identical(mailbox, _mailbox) &&
        generation == _mailboxGeneration;
    MailHeaderRecord? chosen;
    setState(() => _dialogOpen = true);
    try {
      chosen = await showStudioMailProviderSearchDialog(
        context,
        strings: widget.strings,
        mailboxName: mailbox.displayName,
        fields: searchProvider.searchFields,
        initialQuery: initialQuery,
        search: (field, range, query, cancellation) async {
          if (!current()) {
            throw const MailCancelled(MailCancellationReason.accountChanged);
          }
          final result = await runStudioMailProviderSearch(
            provider: searchProvider,
            request: studioMailProviderSearchRequest(
              mailbox: mailbox.id,
              field: field,
              range: range,
              query: query,
            ),
            lease: session.begin(cancellation: cancellation),
          );
          if (!current()) {
            throw const MailCancelled(MailCancellationReason.accountChanged);
          }
          return result;
        },
      );
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
    if (chosen != null && current()) await _openMessage(chosen);
  }

  Future<void> _openSynchronization() async {
    final provider = _provider;
    final session = _session;
    final owner = _draftStore;
    final mailbox = _mailbox;
    final store = switch (owner) {
      StudioMailMailboxStoreOwner value => value.mailboxStore,
      _ => null,
    };
    if (_blocked ||
        provider == null ||
        session == null ||
        mailbox == null ||
        store == null ||
        store is! StudioMailSyncStore ||
        store.account != provider.account) {
      return;
    }
    final syncStore = store as StudioMailSyncStore;
    final lease = session.begin();
    final mailboxGeneration = _mailboxGeneration;
    bool current() =>
        _current(provider, lease) &&
        mailboxGeneration == _mailboxGeneration &&
        identical(owner, _draftStore) &&
        _mailbox?.id == mailbox.id;
    _offlineHistory.cancel();
    _mailboxCapture?.cancelBodyPrefetch();
    setState(() => _dialogOpen = true);
    try {
      await showStudioKeyboardDialog<void>(
        context: context,
        builder: (_) => StudioMailSyncDialog(
          supportsFolderAutoDownload:
              !_cloud || _openCloudOfflineProvider != null,
          strings: widget.strings,
          mailboxStore: store,
          syncStore: syncStore,
          mailbox: mailbox,
          isCurrent: current,
          downloadQueue: _offlineDownloads.available ? _offlineDownloads : null,
          download:
              ({
                required headers,
                required cancellation,
                required onProgress,
              }) =>
                  MailBodyDownloadRunner(
                    provider: provider,
                    cache: StudioMailBodyDownloadCache(store),
                    session: session,
                  ).run(
                    mailbox: mailbox.id,
                    headers: headers,
                    cancellation: cancellation,
                    onProgress: onProgress,
                    isCurrent: current,
                  ),
          run: ({required cancellation, required onProgress}) async {
            lease.checkCurrent();
            if (!current()) {
              throw const _EwsUiFailure(
                MailProblem(MailProblemCode.staleOperation),
              );
            }
            final saved = await syncStore.saveSyncMailbox(mailbox);
            if (saved case MailFailure<MailUnit>(:final problem)) {
              throw _EwsUiFailure(problem);
            }
            lease.checkCurrent();
            return const MailSyncRunner().run(
              provider: provider,
              repository: syncStore,
              session: session,
              mailbox: mailbox.id,
              cancellation: cancellation,
              onProgress: onProgress,
            );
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

  Future<void> _discardDraft() async {
    final provider = _provider;
    final session = _session;
    if (provider == null || session == null || _draft == null || _blocked) {
      return;
    }
    final lease = session.begin();
    setState(() => _dialogOpen = true);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.strings.mailDiscardDraft),
        content: Text(widget.strings.mailDiscardDraftExplanation),
        actions: [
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
    if (!_current(provider, lease)) return;
    if (discard == true) {
      try {
        final store = _draftStore!;
        await _clearingServerDraft(store, store.clear);
      } on Object {
        if (_current(provider, lease)) {
          setState(() {
            _dialogOpen = false;
            _error = widget.strings.mailDraftSaveFailed;
          });
        }
        return;
      }
      if (!_current(provider, lease)) return;
    }
    setState(() {
      _dialogOpen = false;
      if (discard == true) {
        _draft = null;
        _submissionUncertain = false;
        _error = null;
        _notice = null;
      }
    });
  }

  Future<void> _openLocalAccounts() async {
    final directory = _localAccounts;
    if (directory == null || _connected || _session != null || _blocked) return;
    bool current() => mounted && !_connected && _session == null;
    setState(() => _dialogOpen = true);
    try {
      await _draftStoreClosing;
      if (!mounted || !current()) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StudioMailLocalAccountsDialog(
          strings: widget.strings,
          store: directory,
          provider: _providerKind,
          isCurrent: current,
          draftStoreFactory: widget.draftStoreFactory,
        ),
      );
    } on Object {
      if (current()) {
        setState(() => _error = widget.strings.mailLocalAccountsFailed);
      }
    } finally {
      if (current()) setState(() => _dialogOpen = false);
    }
  }

  Future<void> _saveRetainedDraft() async {
    final submission = _submissionStorage;
    if (submission != null && identical(submission.owner, _draftStore)) {
      // The submission owns this revision until its final outcome is stored.
      // Another save could recreate an accepted draft or one moved to outbox.
      if (!await submission.preserved) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.storageFailure,
        );
      }
      return;
    }
    final draft = _draft;
    if (draft == null) return;
    final store = _draftStore;
    if (store == null) {
      throw const StudioMailDraftStoreException(MailProblemCode.storageFailure);
    }
    await store.save(draft, submissionUncertain: _submissionUncertain);
  }

  Future<void> _navigateAccount() async {
    final directory = _localAccounts;
    final navigate = widget.onAccountNavigation;
    if (directory == null || navigate == null || _blocked) return;
    final epoch = ++_accountEpoch;
    final provider = _provider;
    final session = _session;
    final owner = _draftStore;
    final initialTarget = widget.initialAccount;
    final service = widget.cloudService;
    bool active() =>
        mounted &&
        epoch == _accountEpoch &&
        widget.onAccountNavigation != null &&
        identical(initialTarget, widget.initialAccount) &&
        service == widget.cloudService &&
        identical(directory, _localAccounts);
    bool current() =>
        active() &&
        identical(provider, _provider) &&
        identical(session, _session) &&
        identical(owner, _draftStore);
    var retired = false;
    var saving = false;
    setState(() {
      _dialogOpen = true;
      _navigating = true;
    });
    try {
      await _draftAdmission;
      if (!current()) return;
      await _requireReleasedDraftStores();
      if (!mounted || !current()) return;
      final target = await showStudioMailAccountNavigation(
        context: context,
        strings: widget.strings,
        store: directory,
        isCurrent: current,
        currentAccount: _connected ? _draftIdentity : null,
        sharedCredentialStorage: _sharedStorage,
      );
      if (target == null || !current()) return;
      await target.validateCurrent(directory);
      if (!current()) return;
      if (widget.inboxTab) {
        navigate(target);
        return;
      }
      saving = true;
      await _saveRetainedDraft();
      saving = false;
      if (!current()) return;
      // A target can be forgotten or replaced while the current draft saves.
      // Keep the current connection alive until that final pre-retirement check.
      await target.validateCurrent(directory);
      if (!current()) return;
      _disconnect(forNavigation: true, deferLocalClose: true);
      retired = true;
      await _releaseRetiredAccount();
      if (!active()) return;
      await target.validateCurrent(directory);
      if (!active()) return;
      setState(() => _routeRetired = true);
      navigate(target);
    } on Object catch (error) {
      if (active()) {
        setState(() {
          _routeRetired = false;
          _error =
              error is _AccountOwnerReleaseFailure || _retiredDraftStore != null
              ? widget.strings.mailAccountNavigationReleaseFailed
              : saving
              ? widget.strings.mailDraftSaveFailed
              : widget.strings.mailAccountNavigationChanged;
        });
      }
    } finally {
      if (active() && !_routeRetired && (retired || current())) {
        setState(() {
          _dialogOpen = false;
          _navigating = false;
        });
      }
    }
  }

  Future<void> _requestClose() async {
    if (_dialogOpen || _navigating || _routeRetired) {
      return;
    }
    final epoch = ++_accountEpoch;
    // A failure that arrives while this Close waits still needs a later,
    // explicit retry. Only failures already visible at entry may be retried.
    final retryObserverRelease = _mailboxViewReleaseFailed;
    final previouslyFailed = List<StudioMailDraftStore>.of(
      _unreleasedDraftStores,
    );
    // Stop after the current reply even while preserving the retained draft.
    // The strict release below still drains that reply's durable receipt.
    _bulkCancellation?.cancel();
    bool current() => mounted && epoch == _accountEpoch;
    var saving = false;
    setState(() => _navigating = true);
    try {
      if (_retiredDraftStore == null) {
        saving = true;
        await _saveRetainedDraft();
        if (!current()) return;
        saving = false;
      }
      // Retire transport authority before waiting for a factory, local load,
      // observer setup, or selected-route refresh to finish. Admission owns
      // its candidate's cleanup and reports failure without retrying it here.
      _disconnect(forNavigation: true, deferLocalClose: true);
      final admission = _draftAdmission;
      if (await admission == false) {
        throw const StudioMailDraftStoreException(
          MailProblemCode.storageFailure,
        );
      }
      if (!current()) return;
      await _draftStoreClosing;
      if (_unreleasedDraftStores.any(
        (owner) => !previouslyFailed.any((old) => identical(old, owner)),
      )) {
        throw const _AccountOwnerReleaseFailure();
      }
      await _releaseRetiredAccount(retryFailed: retryObserverRelease);
      if (!current()) return;
      await _requireReleasedDraftStores();
      _checkDraftStoresReleased();
      if (!mounted || !current()) return;
      if (widget.onClose case final close?) {
        close();
      } else {
        setState(() => _allowPop = true);
        Navigator.pop(context);
      }
    } on Object catch (error) {
      if (current()) {
        setState(() {
          _navigating = false;
          _error =
              error is _AccountOwnerReleaseFailure || _retiredDraftStore != null
              ? widget.strings.mailAccountNavigationReleaseFailed
              : saving
              ? widget.strings.mailDraftSaveFailed
              : widget.strings.mailAccountNavigationReleaseFailed;
        });
      }
    }
  }

  Future<void> _openFlagHistory() async {
    final provider = _provider;
    final session = _session;
    final owner = _draftStore;
    if (provider == null ||
        session == null ||
        owner is! StudioMailFlagJournalOwner ||
        _blocked) {
      return;
    }
    final lease = session.begin();
    bool current() =>
        _current(provider, lease) && identical(owner, _draftStore);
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
            observer: provider,
            provider: _providerKind,
            isCurrent: current,
            onChecked: () => setState(() {
              _needsRefresh = true;
              _error = widget.strings.mailWorkspaceRefreshRequired;
            }),
          ),
          onReconcileMembership: studioMailMembershipRecovery(
            store: store,
            observer: provider,
            provider: _providerKind,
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

  Widget _localAccountsButton() => OutlinedButton.icon(
    key: const ValueKey('studio-mail-known-drafts'),
    onPressed: _blocked ? null : _openLocalAccounts,
    icon: const Icon(Icons.folder_open_outlined),
    label: Text(widget.strings.mailLocalAccounts),
  );

  VoidCallback _forCurrentConnection(VoidCallback action) {
    final provider = _provider;
    final session = _session;
    final mailbox = _mailbox;
    final mailboxGeneration = _mailboxGeneration;
    final initialAccount = widget.initialAccount;
    final directory = _localAccounts;
    return () {
      if (!mounted ||
          !identical(provider, _provider) ||
          !identical(session, _session) ||
          !identical(mailbox, _mailbox) ||
          mailboxGeneration != _mailboxGeneration ||
          !identical(initialAccount, widget.initialAccount) ||
          !identical(directory, _localAccounts)) {
        return;
      }
      // Admission remains action-specific: Disconnect must still cancel an
      // authorization or restoration while the ordinary toolbar is busy.
      action();
    };
  }

  VoidCallback? _loadCurrentHeadersAction({bool more = false}) {
    final mailbox = _mailbox;
    if (mailbox == null) return null;
    return _forCurrentConnection(
      () => unawaited(_loadHeaders(mailbox, more: more, keepOutbox: !more)),
    );
  }

  Future<void> _exportLoadedMail() {
    final generation = _mailboxGeneration;
    final session = _session;
    return exportStudioProductivityView(
      context,
      kind: ProductivityKind.mail,
      scope: 'the loaded headers in this mailbox',
      translate: widget.strings.productivity,
      isCurrent: () =>
          mounted &&
          !_routeRetired &&
          generation == _mailboxGeneration &&
          identical(_session, session),
      rows: _mailDisplayRows(),
    );
  }

  Iterable<Map<String, Object>> _mailDisplayRows() => _headers.map(
    (header) => {
      'subject': header.envelope.subject,
      if (header.envelope.sentAt case final date?)
        'date': date.toUtc().toIso8601String(),
      if (_isRead(header) case final read?) 'unread': !read,
    },
  );

  Object? _liveScope() =>
      !widget.inboxActive ||
          _mailbox == null ||
          _session == null ||
          _routeRetired
      ? null
      : (_session, _mailbox!.id, _inboxActivation);

  ProductivityMailSelection? _captureMcpMailbox() {
    final provider = _provider;
    final mailbox = _mailbox;
    final session = _session;
    if (provider is! MailMembershipObserver ||
        mailbox == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return null;
    }
    final headers = _headers.take(ProductivitySnapshot.maxRows).toList();
    final lease = session.begin();
    final observer = provider as MailMembershipObserver;
    return ProductivityMailSelection(
      headers.map((header) => header.envelope.subject),
      (index, current) async {
        bool allowed() =>
            current() &&
            mounted &&
            !_blocked &&
            _current(provider as MailProvider, lease) &&
            _mailbox?.id == mailbox.id;
        if (!allowed()) return null;
        return _fetchMcpText(
          provider as MailProvider,
          observer,
          mailbox.id,
          headers[index].remote,
          lease,
          allowed,
        );
      },
    );
  }

  Future<ProductivityMailText?> _fetchMcpText(
    MailProvider provider,
    MailMembershipObserver observer,
    MailMailboxId mailbox,
    MailRemoteIdentity identity,
    MailOperationLease lease,
    bool Function() allowed,
  ) async {
    if (!allowed()) return null;
    Future<bool> inFolder() async {
      final membership = await observer.observeMembership(
        identity,
        lease: lease,
      );
      return allowed() &&
          membership is MailSuccess<MailMembershipObservation> &&
          membership.value.identity == identity &&
          membership.value.kind == MailMembershipObservationKind.present &&
          membership.value.mailboxes.contains(mailbox);
    }

    if (!await inFolder()) return null;
    final result = await provider.fetchMessage(
      identity,
      budget: const MailReadBudget(maxRawBytes: 2 * 1024 * 1024),
      lease: lease,
    );
    if (!allowed() ||
        result is! MailSuccess<MailMessage> ||
        result.value.remoteIdentity != identity ||
        result.value.body.plainText == null ||
        !await inFolder()) {
      return null;
    }
    return ProductivityMailText(
      subject: result.value.envelope.subject,
      text: result.value.body.plainText!,
    );
  }

  ProductivityFolderBrowser? _captureMcpFolder(bool allowText) {
    final provider = _provider;
    final mailbox = _mailbox;
    final session = _session;
    if (provider == null ||
        mailbox == null ||
        session == null ||
        session.isDisposed ||
        _blocked) {
      return null;
    }
    final id = mailbox.id;
    final lease = session.begin();
    final observer = provider is MailMembershipObserver
        ? provider as MailMembershipObserver
        : null;
    return studioMcpMailFolder(
      mailbox: id,
      allowText: allowText && observer != null,
      isScoped: () =>
          mounted &&
          !_blocked &&
          _current(provider, lease) &&
          _mailbox?.id == id,
      load: (after) async {
        final page = await provider.fetchHeaders(
          id,
          cursor: after == null ? null : MailCursor(mailbox: id, value: after),
          limit: ProductivityFolderBrowser.pageSize,
          lease: lease,
        );
        return page is MailSuccess<MailHeaderPage> ? page.value : null;
      },
      read: (identity, current) async => observer == null
          ? null
          : _fetchMcpText(provider, observer, id, identity, lease, current),
    );
  }

  ProductivityActions _captureMailActions() {
    final session = _session;
    final provider = _provider;
    final mailbox = _mailbox;
    final scope = _liveScope();
    final sender = _sender;
    final owner = _draftStore;
    final header = _selected;
    final generation = _mailboxGeneration;
    if (session == null ||
        session.isDisposed ||
        provider == null ||
        mailbox == null ||
        scope == null) {
      return ProductivityActions(const []);
    }
    final lease = session.begin();
    bool inScope() =>
        mounted && scope == _liveScope() && _current(provider, lease);
    final actions = <ProductivityAction>[];
    if (owner is StudioMailDraftCatalog &&
        owner is StudioMailOutboxStore &&
        _canSend &&
        _submission != null &&
        _draft == null &&
        !_submissionUncertain) {
      final catalog = owner as StudioMailDraftCatalog;
      final outbox = owner as StudioMailOutboxStore;
      actions.add(
        studioMcpSendAction(
          strings: widget.strings,
          sender: sender,
          send: (draft, current) async {
            bool allowed() =>
                current() &&
                inScope() &&
                identical(owner, _draftStore) &&
                _canSend &&
                _submission != null;
            if (!allowed() ||
                _blocked ||
                _draft != null ||
                _submissionUncertain) {
              return null;
            }
            setState(() => _busy = true);
            final StudioMailStoredDraft created;
            try {
              created = await catalog.createDraft(draft);
              if (!allowed()) return null;
              setState(() => _draft = created.draft);
            } finally {
              if (_current(provider, lease)) setState(() => _busy = false);
            }
            return _sendThroughOutbox(
              created.draft,
              outbox,
              provider,
              lease,
              allowDispatch: allowed,
            );
          },
        ),
      );
    }
    if (header != null &&
        provider is MailMembershipObserver &&
        _capabilities.supports(MailCapability.delete)) {
      final observer = provider as MailMembershipObserver;
      actions.add(
        ProductivityAction(
          label: 'Delete the open message',
          destination: mailbox.displayName,
          subject: header.envelope.subject,
          fields: const {},
          prepare: (_) => ProductivityActionPlan(
            label: widget.strings.productivity('Approve and delete message'),
            destination: mailbox.displayName,
            subject: header.envelope.subject,
            details: widget.strings.productivity(
              'Use this account’s normal Delete action.',
            ),
            execute: (current) async {
              bool approved() =>
                  current() &&
                  inScope() &&
                  !_blocked &&
                  !_needsRefresh &&
                  generation == _mailboxGeneration &&
                  _selected?.remote == header.remote &&
                  _capabilities.supports(MailCapability.delete);
              if (!approved()) return ProductivityApprovalOutcome.rejected;
              final evidence = await observer.observeMembership(
                header.remote,
                lease: lease,
              );
              if (!approved() ||
                  evidence is! MailSuccess<MailMembershipObservation> ||
                  evidence.value.identity != header.remote ||
                  !evidence.value.mailboxes.contains(mailbox.id)) {
                return ProductivityApprovalOutcome.rejected;
              }
              final before = _bulkReport;
              await _apply(
                MailDelete(
                  id: 'mcp-delete-${++_serial}',
                  message: header.remote,
                ),
              );
              return studioMcpDeleteOutcome(_bulkReport, before, header.remote);
            },
          ),
        ),
      );
    }
    return ProductivityActions(actions);
  }

  Widget _liveButton() {
    final scope = _liveScope();
    final session = _session;
    final lease = session == null || session.isDisposed
        ? null
        : session.begin();
    return StudioLiveProductivityButton(
      kind: ProductivityKind.mail,
      scope: widget.strings.filled('loaded headers in {}', [
        _mailbox?.displayName ??
            widget.strings.productivity('the current mailbox'),
      ]),
      scopeKey: scope,
      scopeIsCurrent: () =>
          mounted && lease?.isCurrent == true && scope == _liveScope(),
      readRows: () {
        if (_blocked) throw StateError('Mailbox is unavailable');
        return _mailDisplayRows();
      },
      reviewProposal: (proposal, current) async {
        if (current()) {
          await _compose(
            initial: StudioMailDraft(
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
      captureFolder: _provider is MailMembershipObserver
          ? _captureMcpFolder
          : null,
      enabled: !_blocked,
    );
  }

  @override
  Widget build(BuildContext context) {
    widget.registerNewItem?.call(
      _provider != null && !_blocked
          ? _forCurrentConnection(
              () => _compose(initial: takeStudioMailRequest()),
            )
          : null,
    );
    final theme = Theme.of(context);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final compactAppBarActions = viewportWidth < 700;
    final actions = <Widget>[
      if (widget.openConnections != null &&
          widget.workspaceAccountHeader == null)
        IconButton(
          key: const ValueKey('studio-mail-provider-connections'),
          tooltip: widget.strings.productivity('Connections'),
          onPressed: _blocked ? null : widget.openConnections,
          icon: const Icon(Icons.settings_outlined),
        ),
      if (widget.onAccountNavigation != null &&
          _localAccounts != null &&
          widget.workspaceAccountHeader == null)
        IconButton(
          key: const ValueKey('studio-mail-switch-account'),
          tooltip: widget.strings.mailAccountNavigationTitle,
          icon: const Icon(Icons.switch_account_outlined),
          onPressed: _blocked ? null : _forCurrentConnection(_navigateAccount),
        ),
      if (_connected) ...[
        IconButton(
          tooltip: widget.strings.compose,
          icon: const Icon(Icons.edit_outlined),
          onPressed: _blocked ? null : _forCurrentConnection(() => _compose()),
        ),
        IconButton(
          key: const ValueKey('studio-mail-open-drafts'),
          tooltip: widget.strings.mailDrafts,
          icon: const Icon(Icons.drafts_outlined),
          onPressed: _blocked ? null : _forCurrentConnection(_openDrafts),
        ),
        IconButton(
          key: const ValueKey('studio-mail-open-outbox'),
          tooltip: widget.strings.mailOutbox,
          icon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [const Icon(Icons.outbox_outlined), _outboxActivity()],
          ),
          onPressed: _blocked || !_canSend
              ? null
              : _forCurrentConnection(_openOutbox),
        ),
        IconButton(
          tooltip: widget.strings.refresh,
          icon: const Icon(Icons.refresh),
          onPressed: _blocked ? null : _loadCurrentHeadersAction(),
        ),
        _liveButton(),
        IconButton(
          tooltip: widget.strings.productivity(studioProductivityExportLabel),
          icon: const Icon(Icons.file_download_outlined),
          onPressed: _blocked || _mailbox == null || _headers.isEmpty
              ? null
              : _forCurrentConnection(_exportLoadedMail),
        ),
        if (_mailboxCapture?.store is StudioMailIndexedSearchStore)
          IconButton(
            key: const ValueKey('studio-mail-open-indexed-search'),
            tooltip: widget.strings.mailIndexedSearch,
            icon: const Icon(Icons.find_in_page_outlined),
            onPressed: _blocked || _mailbox == null
                ? null
                : _forCurrentConnection(_openIndexedSearch),
          ),
        if (_provider case final MailProviderSearch searchProvider
            when searchProvider.searchFields.isNotEmpty)
          IconButton(
            key: const ValueKey('studio-mail-open-server-search'),
            tooltip: widget.strings.mailServerSearch,
            icon: const Icon(Icons.manage_search),
            onPressed: _blocked || _mailbox == null
                ? null
                : _forCurrentConnection(_openServerSearch),
          ),
        if (_sentFolder == null || MediaQuery.sizeOf(context).width < 1000)
          _folderActivity.indicator(
            StudioMailFolderActivityKind.sent,
            _sentLabel,
            showLabel: true,
          ),
        if (_draftStore is StudioMailMailboxStoreOwner)
          IconButton(
            key: const ValueKey('studio-mail-open-sync'),
            tooltip: widget.strings.mailSync,
            icon: const Icon(Icons.sync),
            onPressed: _blocked || _mailbox == null
                ? null
                : _forCurrentConnection(_openSynchronization),
          ),
        if (widget.cloudService != MailCloudService.gmail &&
            _draftStore is StudioMailArchiveSettingsStore &&
            _capabilities.supports(MailCapability.move))
          IconButton(
            key: const ValueKey('studio-mail-archive-settings'),
            icon: const Icon(Icons.archive_outlined),
            tooltip: widget.strings.mailArchiveSettingsTitle,
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openArchiveDestination),
          ),
        if (_draftStore is StudioMailFlagJournalOwner)
          IconButton(
            key: const ValueKey('studio-mail-open-activity'),
            icon: const Icon(Icons.history),
            tooltip: widget.strings.mailActivity,
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openFlagHistory),
          ),
        if (_pollInboxMailbox != null && _pollButtonInRibbon)
          _pollSettingsButton(),
        if (_provider is MailOofProvider)
          IconButton(
            key: const ValueKey('studio-mail-out-of-office'),
            tooltip: widget.strings.mailOutOfOffice,
            icon: const Icon(Icons.beach_access_outlined),
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openOutOfOffice),
          ),
        if (_provider is MailServerRulesProvider)
          IconButton(
            key: const ValueKey('studio-mail-server-rules'),
            tooltip: widget.strings.productivity('Server Inbox Rules'),
            icon: const Icon(Icons.rule_folder_outlined),
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openServerRules),
          ),
        if (_provider is EwsPublicFolderProvider)
          IconButton(
            key: const ValueKey('studio-mail-public-folders'),
            tooltip: widget.strings.productivity('Exchange Public Folders'),
            icon: const Icon(Icons.folder_shared_outlined),
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openPublicFolders),
          ),
        if (!_cloud && !_jmap && !_pop3 && _readerConfiguration != null)
          IconButton(
            key: const ValueKey('studio-mail-shared-mailbox'),
            tooltip: widget.strings.productivity('Open Shared Mailbox'),
            icon: const Icon(Icons.group_outlined),
            onPressed: _blocked
                ? null
                : _forCurrentConnection(_openSharedMailboxPrompt),
          ),
        IconButton(
          key: const ValueKey('studio-mail-crypto-keyring'),
          tooltip: widget.strings.productivity(
            'Encryption Keys (S/MIME & OpenPGP)',
          ),
          icon: const Icon(Icons.vpn_key_outlined),
          onPressed: _blocked
              ? null
              : _forCurrentConnection(_openCryptoKeyring),
        ),
        if (_draft != null)
          IconButton(
            tooltip: widget.strings.mailDiscardDraft,
            icon: const Icon(Icons.delete_outline),
            onPressed: _blocked ? null : _forCurrentConnection(_discardDraft),
          ),
      ],
      if (_session != null)
        IconButton(
          tooltip: widget.strings.disconnect,
          icon: const Icon(Icons.logout),
          onPressed:
              _dialogOpen ||
                  _navigating ||
                  _routeRetired ||
                  _mailboxViewReleaseFailed ||
                  _retiredDraftStore != null
              ? null
              : _forCurrentConnection(_disconnectFromUi),
        ),
      if (widget.onClose == null || widget.closeInboxTab)
        IconButton(
          key: widget.closeInboxTab
              ? const ValueKey('studio-mail-close-inbox-tab')
              : null,
          tooltip: widget.closeInboxTab
              ? widget.strings.mailCloseInboxTab
              : widget.strings.close,
          icon: const Icon(Icons.close),
          onPressed: _dialogOpen || _navigating || _routeRetired
              ? null
              : _requestClose,
        ),
    ];
    final content = _connected
        ? _inbox()
        : _cloud
        ? _cloudSetup()
        : _jmap
        ? _jmapSetup()
        : _pop3
        ? _pop3Setup()
        : _savedSignIn != null
        ? _openingSavedAccount()
        : _setup();
    if (widget.onClose != null) {
      return Column(
        children: [
          StudioRibbon(
            compact: true,
            showCommandLabels: false,
            showGroupLabels: false,
            previousTooltip: widget.strings.productivity('Previous commands'),
            nextTooltip: widget.strings.productivity('More commands'),
            allTooltip: widget.strings.productivity('All commands'),
            showDividers: false,
            groups: [
              if (!widget.inboxTab)
                StudioRibbonGroup(
                  id: 'provider-navigation',
                  title: widget.strings.productivity('Accounts'),
                  children: [
                    IconButton(
                      key: const ValueKey('studio-mail-provider-back'),
                      tooltip: widget.strings.mailBackToPreviousAccount,
                      icon: const Icon(Icons.arrow_back),
                      onPressed: _dialogOpen || _navigating || _routeRetired
                          ? null
                          : _requestClose,
                    ),
                  ],
                ),
              StudioRibbonGroup(
                id: 'provider-actions',
                title: widget.strings.mail,
                children: actions,
              ),
            ],
          ),
          Expanded(child: content),
        ],
      );
    }
    return PopScope<Object?>(
      canPop: _allowPop || _routeRetired,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: Dialog.fullscreen(
        backgroundColor: theme.colorScheme.surface,
        child: Scaffold(
          backgroundColor: theme.colorScheme.surface,
          appBar: AppBar(
            title: Text(_title, overflow: TextOverflow.ellipsis),
            actions: compactAppBarActions
                ? <Widget>[
                    SizedBox(
                      width: (viewportWidth - 190).clamp(140.0, 520.0),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: actions,
                        ),
                      ),
                    ),
                  ]
                : actions,
          ),
          body: content,
        ),
      ),
    );
  }

  Widget _openingSavedAccount() => Center(
    key: const ValueKey('ews-opening-saved-account'),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(
          _expectedAccount?.identity.sender ?? '',
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _field(
    TextEditingController controller,
    String key,
    String label, {
    String? hint,
    bool readOnly = false,
    bool secret = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      enabled: !_blocked,
      readOnly: readOnly,
      obscureText: secret,
      enableSuggestions: !secret,
      enableIMEPersonalizedLearning: !secret,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _cloudSetup() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.workspaceAccountHeader case final header?)
              header(_email.text),

            if (_localAccounts != null) _localAccountsButton(),
            const Icon(Icons.cloud_outlined, size: 44),
            const SizedBox(height: 12),
            Text(
              widget.strings.mailCloudSetupHelp,
              textAlign: TextAlign.center,
            ),
            if (widget.initialAccount != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(widget.strings.mailAccountNavigationReconnectHelp),
              ),
            _field(_email, 'cloud-mailbox', widget.strings.emailAddress),
            _field(
              _clientId,
              'cloud-client-id',
              widget.strings.mailCloudClientId,
            ),
            if (widget.cloudService == MailCloudService.microsoft365)
              _field(_tenant, 'cloud-tenant', widget.strings.mailCloudTenant),
            if (widget.cloudService == MailCloudService.gmail)
              _field(
                _clientSecret,
                'cloud-client-secret',
                widget.strings.mailCloudClientSecret,
                secret: true,
              ),
            const SizedBox(height: 8),
            Text(
              widget.cloudService == MailCloudService.gmail
                  ? widget.strings.mailCloudGoogleRegistration
                  : widget.strings.mailCloudMicrosoftRegistration,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            CheckboxListTile(
              key: const ValueKey('cloud-scope-calendar'),
              contentPadding: EdgeInsets.zero,
              value: _includeCalendarScope,
              title: Text(widget.strings.mailCloudScopeCalendar),
              subtitle: Text(widget.strings.mailCloudScopeCalendarHelp),
              onChanged: _blocked
                  ? null
                  : (value) =>
                        setState(() => _includeCalendarScope = value ?? false),
            ),
            CheckboxListTile(
              key: const ValueKey('cloud-scope-contacts'),
              contentPadding: EdgeInsets.zero,
              value: _includeContactsScope,
              title: Text(widget.strings.mailCloudScopeContacts),
              subtitle: Text(widget.strings.mailCloudScopeContactsHelp),
              onChanged: _blocked
                  ? null
                  : (value) =>
                        setState(() => _includeContactsScope = value ?? false),
            ),
            if (widget.cloudService == MailCloudService.microsoft365)
              CheckboxListTile(
                key: const ValueKey('cloud-scope-mailbox-settings'),
                contentPadding: EdgeInsets.zero,
                value: _includeMailboxSettingsScope,
                title: Text(widget.strings.mailCloudScopeSettings),
                subtitle: Text(widget.strings.mailCloudScopeSettingsHelp),
                onChanged: _blocked
                    ? null
                    : (value) => setState(
                        () => _includeMailboxSettingsScope = value ?? false,
                      ),
              ),
            CheckboxListTile(
              key: const ValueKey('cloud-diagnostics'),
              contentPadding: EdgeInsets.zero,
              value: _diagnostics,
              title: Text(widget.strings.mailCloudDiagnostics),
              subtitle: Text(widget.strings.mailCloudDiagnosticsHelp),
              onChanged: _blocked
                  ? null
                  : (value) => setState(() => _diagnostics = value ?? false),
            ),
            if (_busy) ...[
              Text(
                widget.strings.mailCloudBrowserPending,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton.icon(
              key: const ValueKey('cloud-connect'),
              onPressed: _blocked ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login),
              label: Text(widget.strings.mailCloudSignIn),
            ),
            if (_busy)
              TextButton(
                onPressed: _disconnect,
                child: Text(widget.strings.cancel),
              ),
            const SizedBox(height: 12),
            Text(
              widget.strings.ewsSessionNotice,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _jmapSetup() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.workspaceAccountHeader case final header?)
              header(_email.text),
            if (_localAccounts != null) _localAccountsButton(),
            const Icon(Icons.alternate_email, size: 40),
            const SizedBox(height: 12),
            Text(
              widget.strings.productivity(
                'Connect to a JMAP (RFC 8620/8621) mail server over HTTPS.',
              ),
              textAlign: TextAlign.center,
            ),
            _field(
              _endpoint,
              'jmap-endpoint',
              widget.strings.productivity('JMAP Session URL'),
              hint: 'https://api.fastmail.com/jmap/session',
            ),
            _field(
              _login,
              'jmap-login',
              widget.strings.productivity('Username / Email'),
            ),
            _field(
              _email,
              'jmap-mailbox',
              widget.strings.productivity('Sender Email (optional)'),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DropdownButtonFormField<MailJmapAuthentication>(
                key: const ValueKey('jmap-auth'),
                isExpanded: true,
                initialValue: _jmapAuthentication,
                decoration: InputDecoration(
                  labelText: widget.strings.productivity('Authentication'),
                  border: OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem(
                    value: MailJmapAuthentication.bearer,
                    child: Text(
                      widget.strings.productivity('Bearer API Token / OAuth2'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: MailJmapAuthentication.basic,
                    child: Text(
                      widget.strings.productivity('Basic (App Password)'),
                    ),
                  ),
                ],
                onChanged: _blocked
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _jmapAuthentication = value);
                        }
                      },
              ),
            ),
            _field(
              _password,
              'jmap-secret',
              _jmapAuthentication == MailJmapAuthentication.bearer
                  ? widget.strings.productivity('API Token')
                  : widget.strings.productivity('Password'),
              secret: true,
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton.icon(
              key: const ValueKey('jmap-connect'),
              onPressed: _blocked ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login),
              label: Text(widget.strings.productivity('Connect JMAP')),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _pop3Setup() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.workspaceAccountHeader case final header?)
              header(_email.text),
            if (_localAccounts != null) _localAccountsButton(),
            const Icon(Icons.mark_email_read_outlined, size: 40),
            const SizedBox(height: 12),
            Text(
              widget.strings.productivity(
                'Connect to a POP3 (RFC 1939) mail server over TLS (995) or STARTTLS (110).',
              ),
              textAlign: TextAlign.center,
            ),
            _field(
              _endpoint,
              'pop3-endpoint',
              widget.strings.productivity('POP3 Host / URL'),
              hint: 'pop3s://pop3.mailbox.org:995',
            ),
            _field(
              _login,
              'pop3-login',
              widget.strings.productivity('Username / Email'),
            ),
            _field(
              _password,
              'pop3-secret',
              widget.strings.productivity('Password'),
              secret: true,
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton.icon(
              key: const ValueKey('pop3-connect'),
              onPressed: _blocked ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login),
              label: Text(widget.strings.productivity('Connect POP3')),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _setup() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.workspaceAccountHeader case final header?)
              header(_email.text),

            if (_localAccounts != null) _localAccountsButton(),
            if (_sharedStorage != null &&
                _localAccounts != null &&
                widget.initialAccount == null)
              TextButton(
                key: const ValueKey('ews-choose-account'),
                onPressed: _blocked ? null : _chooseEwsAccount,
                child: Text(widget.strings.ewsChooseAccount),
              ),
            if (widget.initialAccount == null && _expectedAccount != null)
              TextButton(
                onPressed: _blocked
                    ? null
                    : () => setState(() {
                        _prefillAccount();
                        _error = null;
                        _notice = null;
                      }),
                child: Text(widget.strings.ewsNewAccount),
              ),
            if (widget.initialAccount == null && _savedExchangeAccounts != null)
              FutureBuilder<List<StudioMailAccountNavigationTarget>>(
                future: _savedExchangeAccounts,
                builder: (context, snapshot) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in snapshot.data ?? const [])
                      OutlinedButton.icon(
                        onPressed: _blocked
                            ? null
                            : () => _useSavedExchange(row),
                        icon: const Icon(Icons.account_circle_outlined),
                        label: Text(row.choiceLabel),
                      ),
                  ],
                ),
              ),
            const Icon(Icons.dns_outlined, size: 44),
            const SizedBox(height: 12),
            Text(widget.strings.ewsSetupHelp, textAlign: TextAlign.center),
            if (widget.initialAccount != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(widget.strings.mailAccountNavigationReconnectHelp),
              ),
            _field(
              _endpoint,
              'ews-endpoint',
              widget.strings.ewsEndpoint,
              hint: 'https://mail.example.com/EWS/Exchange.asmx',
              readOnly: _expectedAccount?.sharedExchangeId != null,
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _endpoint,
              builder: (context, address, _) {
                final alternative = _activeSyncAlternative(address.text);
                if (alternative != null) {
                  return Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      key: const ValueKey('ews-use-activesync'),
                      onPressed: _blocked
                          ? null
                          : () => _selectActiveSync(alternative),
                      icon: const Icon(Icons.sync_alt),
                      label: Text(widget.strings.ewsUseActiveSync),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(widget.strings.ewsActiveSyncEndpointHelp),
                );
              },
            ),
            _field(
              _email,
              'ews-mailbox',
              widget.strings.emailAddress,
              hint: 'user@example.com',
              readOnly: _expectedAccount?.sharedExchangeId != null,
            ),
            _field(
              _login,
              'ews-login',
              widget.strings.ewsLogin,
              hint: r'DOMAIN\user or user@example.com',
              readOnly: _expectedAccount?.sharedExchangeId != null,
            ),
            _field(
              _domain,
              'ews-domain',
              widget.strings.ewsDomain,
              readOnly: _expectedAccount?.sharedExchangeId != null,
            ),
            if (_expectedAccount?.sharedExchangeId != null)
              CheckboxListTile(
                key: const ValueKey('ews-use-saved-password'),
                contentPadding: EdgeInsets.zero,
                title: Text(widget.strings.ewsUseSavedPassword),
                value: _useSavedPassword,
                onChanged: _blocked
                    ? null
                    : (value) => setState(() {
                        _useSavedPassword = value == true;
                        if (_useSavedPassword) _password.clear();
                      }),
              ),
            if (_expectedAccount?.sharedExchangeId == null ||
                !_useSavedPassword)
              _field(
                _password,
                'ews-password',
                widget.strings.password,
                secret: true,
              ),
            if (_expectedAccount?.sharedExchangeId == null) ...[
              const SizedBox(height: 12),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _endpoint,
                builder: (context, endpoint, _) {
                  final uri = Uri.tryParse(endpoint.text.trim());
                  final activeSync =
                      uri != null &&
                      MailEwsConfiguration.isActiveSyncEndpoint(uri);
                  return DropdownButtonFormField<MailEwsAuthentication>(
                    key: ValueKey(activeSync),
                    isExpanded: true,
                    initialValue: activeSync
                        ? MailEwsAuthentication.basic
                        : _authentication,
                    decoration: InputDecoration(
                      labelText: widget.strings.ewsAuthentication,
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: MailEwsAuthentication.ntlm,
                        child: Text(widget.strings.ewsNtlm),
                      ),
                      DropdownMenuItem(
                        value: MailEwsAuthentication.basic,
                        child: Text(widget.strings.ewsBasic),
                      ),
                    ],
                    onChanged: _blocked || activeSync
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _authentication = value);
                            }
                          },
                  );
                },
              ),
            ],
            if (_sharedStorage != null &&
                _expectedAccount?.sharedExchangeId == null)
              CheckboxListTile(
                key: const ValueKey('ews-remember-password'),
                contentPadding: EdgeInsets.zero,
                title: Text(widget.strings.ewsRememberPassword),
                value: _rememberEwsPassword,
                onChanged: _blocked
                    ? null
                    : (value) => setState(() {
                        _rememberEwsPassword = value == true;
                      }),
              ),
            if (_notice case final notice?) Text(notice),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_activeSyncLock case final policy?
                when studioSupportsExchangeDevicePolicies &&
                    Uri.tryParse(_endpoint.text.trim()) == policy.endpoint)
              OutlinedButton.icon(
                key: const ValueKey('ews-enable-device-lock'),
                onPressed: _blocked ? null : _enableExchangeInactivityLock,
                icon: const Icon(Icons.lock_outline),
                label: Text(widget.strings.ewsActiveSyncEnableLock),
              ),
            FilledButton.icon(
              key: const ValueKey('ews-connect'),
              onPressed: _blocked ? null : _connect,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login),
              label: Text(widget.strings.connect),
            ),
            if (_sharedStorage != null &&
                _expectedAccount?.sharedExchangeId == null)
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    key: const ValueKey('ews-connect-saved'),
                    onPressed: _blocked
                        ? null
                        : () => _connect(useRemembered: true),
                    child: Text(widget.strings.ewsConnectSavedPassword),
                  ),
                  TextButton(
                    key: const ValueKey('ews-forget-password'),
                    onPressed: _blocked ? null : _forgetEwsCredential,
                    child: Text(widget.strings.ewsForgetSavedPassword),
                  ),
                  TextButton(
                    onPressed: _blocked ? null : _openEwsCredentialSettings,
                    child: Text(widget.strings.ewsCredentialStorage),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Text(
              _expectedAccount?.sharedExchangeId != null
                  ? widget.strings.ewsSharedSessionNotice
                  : _sharedStorage != null
                  ? widget.strings.ewsRememberedSessionNotice
                  : widget.strings.ewsSessionNotice,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _folderArchiveButton() {
    final provider = _provider;
    final session = _session;
    final mailbox = _mailbox;
    if (provider == null || session == null || mailbox == null) {
      return const SizedBox.shrink();
    }
    final source = '${widget.cloudService?.name ?? 'Exchange'} · $_sender';
    return StudioArchiveFolderButton(
      strings: widget.strings,
      source: source,
      folder: mailbox.displayName,
      profileId: studioArchiveFolderProfileId(
        widget.cloudService?.name ?? 'ews:${_endpoint.text.trim()}',
        source,
        mailbox.id.value,
      ),
      sessionKey: session,
      enabled: !_blocked && !_needsRefresh,
      writer: widget.archiveFolderWriter,
      onDialogChanged: (open) {
        if (mounted) setState(() => _dialogOpen = open);
      },
      runner: (archive, profile, {cancellation, onProgress}) =>
          MailArchiveRunner(
            archive: archive,
            provider: provider,
            session: session,
          ).archiveMailbox(
            mailbox,
            profile: profile,
            cancellation: cancellation,
            onProgress: onProgress,
          ),
    );
  }

  Widget? _offlineStatus() {
    final store = _mailboxCapture?.store;
    final mailbox = _mailbox?.id;
    if (store is! StudioMailFolderOfflineStore || mailbox == null) return null;
    return StudioMailOfflineStatus(
      store: store as StudioMailFolderOfflineStore,
      mailbox: mailbox,
      history: _offlineHistory,
      downloads: _offlineDownloads,
      strings: widget.strings,
    );
  }

  Widget _cachedDuringRefresh(Widget child) {
    final store = _mailboxCapture?.store;
    final id = (_openingFolder ?? _mailbox)?.id.value;
    if (store == null || id == null || _outboxFolder != null) return child;
    return StudioMailCacheFirstView(
      key: ValueKey(store),
      store: store,
      mailbox: MailMailboxId(id, account: store.account),
      refreshing: _refreshingHeaders || _openingFolder != null,
      fetchStatus: _fetchActivity,
      strings: widget.strings,
      messageListWidth: 330,
      child: child,
    );
  }

  Widget _inbox() => Column(
    children: [
      SizedBox(
        height: 2,
        child: _busy ? const LinearProgressIndicator() : null,
      ),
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
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_notice != null) Text(_notice!),
                        if (_error != null) Text(_error!),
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
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 1000;
            if (compact) {
              if (_outboxFolder case final outbox?) return outbox;
              return _cachedDuringRefresh(
                IndexedStack(
                  index: _reader != null && _showMessage ? 1 : 0,
                  children: [
                    ExcludeFocus(
                      excluding: _reader != null && _showMessage,
                      child: _messageList(compact: true),
                    ),
                    if (_reader != null) _messageReader(compact: true),
                  ],
                ),
              );
            }
            return Row(
              children: [
                SizedBox(
                  width: 190,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child:
                                  widget.workspaceAccountHeader?.call(
                                    _sender,
                                  ) ??
                                  Text(
                                    _sender,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            ),
                            if (_provider is MailFolderManagementProvider)
                              IconButton(
                                key: const ValueKey(
                                  'studio-mail-create-folder',
                                ),
                                tooltip: widget.strings.mailNewFolder,
                                icon: const Icon(
                                  Icons.create_new_folder_outlined,
                                  size: 18,
                                ),
                                onPressed: _blocked
                                    ? null
                                    : _forCurrentConnection(_createMailFolder),
                              ),
                            _folderArchiveButton(),
                          ],
                        ),
                      ),
                      Expanded(
                        child: RepaintBoundary(
                          child: ListView(
                            children: [
                              if (_draftStore is StudioMailOutboxStore)
                                ListTile(
                                  dense: true,
                                  selected: _outboxFolder != null,
                                  leading: const Icon(
                                    Icons.outbox_outlined,
                                    size: 18,
                                  ),
                                  title: Text(widget.strings.mailOutbox),
                                  trailing: _outboxActivity(),
                                  onTap: _blocked ? null : _openOutbox,
                                ),
                              for (final box in _mailboxes)
                                ListTile(
                                  dense: true,
                                  selected:
                                      _outboxFolder == null &&
                                      box.id ==
                                          (_openingFolder ?? _mailbox)?.id,
                                  leading: const Icon(
                                    Icons.folder_outlined,
                                    size: 18,
                                  ),
                                  title: Text(
                                    box.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: _folderDetails(
                                    box,
                                    showFolderMenu: true,
                                  ),
                                  onTap: _blocked
                                      ? null
                                      : () => _loadHeaders(box),
                                ),
                            ],
                          ),
                        ),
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
                            width: 330,
                            child: RepaintBoundary(
                              child: _messageList(compact: false),
                            ),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: RepaintBoundary(
                              child: _reader == null
                                  ? Center(
                                      child: Text(widget.strings.noMessage),
                                    )
                                  : _messageReader(compact: false),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );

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

  Widget _messageList({required bool compact}) {
    final mailboxGeneration = _mailboxGeneration;
    final cancellation = _bulkCancellation;
    final provider = _provider;
    final canSearchFolder =
        !_blocked &&
        provider is MailProviderSearch &&
        (provider as MailProviderSearch).searchFields.contains(
          MailProviderSearchField.any,
        );
    return Column(
      children: [
        if (compact && widget.workspaceAccountHeader != null)
          widget.workspaceAccountHeader!(_sender),
        if (compact)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButton<MailMailboxId>(
                    isExpanded: true,
                    value: _mailbox?.id,
                    items: [
                      for (final box in _mailboxes)
                        DropdownMenuItem(
                          value: box.id,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  box.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              _folderDetails(box),
                            ],
                          ),
                        ),
                    ],
                    onChanged: _blocked
                        ? null
                        : (id) {
                            if (id != null) {
                              unawaited(
                                _loadHeaders(
                                  _mailboxes.firstWhere((box) => box.id == id),
                                ),
                              );
                            }
                          },
                  ),
                ),
                if (_provider is MailFolderManagementProvider)
                  IconButton(
                    key: const ValueKey('studio-mail-create-folder'),
                    tooltip: widget.strings.mailNewFolder,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    onPressed: _blocked
                        ? null
                        : _forCurrentConnection(_createMailFolder),
                  ),
                _folderArchiveButton(),
                if (_pollInboxMailbox != null && !_pollButtonInRibbon)
                  _pollSettingsButton(),
              ],
            ),
          ),
        Expanded(
          child: MailMessageList(
            normalizeSearch: mailSearchText,
            compareText: compareOfficeText,
            key: _messageListKey,
            fetchStatus: _fetchActivity,
            searchFolderLabel: widget.strings.mailServerSearch,
            searchSavedLabel: widget.strings.mailIndexedSearch,
            onSearchSaved:
                !_blocked &&
                    _mailboxCapture?.store is StudioMailIndexedSearchStore
                ? (query) => unawaited(_openIndexedSearch(initialQuery: query))
                : null,
            onSearchFolder: canSearchFolder
                ? (query) => unawaited(_openServerSearch(initialQuery: query))
                : null,
            idleFooter: _offlineStatus(),
            scopeId: '${identityHashCode(_provider)}:${_mailbox?.id.value}',
            rememberFolderScroll: true,
            folderTotal: _mailbox == null ? null : _folderTotal(_mailbox!),
            selectionScopeId: '$mailboxGeneration',
            bulkStatus: _bulkStatus(),
            strings: widget.strings.mailMessageListStrings,
            items: [
              for (final header in _headers)
                MailMessageListItem(
                  id: 'ews-message-${header.id.value}',
                  subject: header.envelope.subject,
                  accountId: [
                    header.remote.account.profile.hostId,
                    header.remote.account.profile.value,
                    header.remote.account.value,
                  ].map(Uri.encodeComponent).join('/'),
                  conversationId: header.conversationId,
                  tags: header.tags,
                  messageId: header.envelope.messageId,
                  inReplyTo: header.envelope.inReplyTo,
                  references: header.envelope.references,
                  sender: header.envelope.from
                      .map(
                        (address) =>
                            address.displayName == null ||
                                address.displayName!.isEmpty
                            ? address.address
                            : '${address.displayName} <${address.address}>',
                      )
                      .join(', '),
                  to: header.envelope.to
                      .map(
                        (address) => address.displayName?.isNotEmpty == true
                            ? '${address.displayName} <${address.address}>'
                            : address.address,
                      )
                      .join(', '),
                  cc: header.envelope.cc
                      .map(
                        (address) => address.displayName?.isNotEmpty == true
                            ? '${address.displayName} <${address.address}>'
                            : address.address,
                      )
                      .join(', '),
                  date: header.envelope.sentAt,
                  dateLabel: studioMailListDate(
                    header.envelope.sentAt,
                    widget.strings.language,
                  ),
                  isRead: _isRead(header),
                  isFlagged: _isFlagged(header),
                ),
            ],
            selectedId: _selected == null
                ? null
                : 'ews-message-${_selected!.id.value}',
            busy: _blocked || _showingUnverifiedFolder,
            allowOpenWhileBusy:
                _canOpenCachedDuringRefresh || _markingRead != null,
            onBulkAction: (action, ids) => unawaited(
              _applyBulkAction(
                action,
                ids,
                mailboxGeneration: mailboxGeneration,
              ),
            ),
            supportedBulkActions: {
              MailBulkFlagAction.markRead,
              MailBulkFlagAction.markUnread,
              MailBulkFlagAction.flag,
              MailBulkFlagAction.unflag,
              if (widget.cloudService != MailCloudService.gmail &&
                  _capabilities.supports(MailCapability.move))
                MailBulkFlagAction.move,
              if (_capabilities.supports(MailCapability.delete))
                MailBulkFlagAction.delete,
              if (_canArchive) MailBulkFlagAction.archive,
            },
            bulkActionsEnabled: !_needsRefresh,
            onCancelBulk: cancellation == null
                ? null
                : () {
                    if (identical(_bulkCancellation, cancellation)) {
                      cancellation.cancel();
                    }
                  },
            autoLoadMore: !io.Platform.environment.containsKey('FLUTTER_TEST'),
            hasMore: _next != null && _headers.length < _maxHeaders,
            loadMoreKey: const ValueKey('ews-load-more'),
            onLoadMore: _needsRefresh
                ? null
                : _loadCurrentHeadersAction(more: true),
            limitNotice: _headers.length >= _maxHeaders && _next != null
                ? widget.strings.mailWorkspaceLimit
                : null,
            onOpen: (id) {
              final header = _headers
                  .where((item) => 'ews-message-${item.id.value}' == id)
                  .firstOrNull;
              if (header == null) return;
              unawaited(
                _canOpenCachedDuringRefresh
                    ? _openCachedWhileRefreshing(header)
                    : _openMessage(header),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _messageReader({required bool compact}) {
    final selected = _selected;
    final message = _reader?.result.message;
    return StudioArchiveMessageButton(
      strings: widget.strings,
      message: _blocked ? null : message,
      origin: MailArchiveOrigin(
        source: '${widget.cloudService?.name ?? 'Exchange'} · $_sender',
        folder: _mailbox?.displayName ?? '/',
        sourceMessageId: switch (selected?.remote ?? message?.remoteIdentity) {
          final MailOpaqueIdentity remote => studioArchiveSourceMessageId(
            remote.value,
          ),
          final MailImapIdentity remote =>
            'imap:${remote.uidValidity}:${remote.uid}',
          _ => '',
        },
      ),
      writer: widget.archiveWriter,

      buttonBuilder: (archive) {
        final viewer = StudioMailRemoteMessageView(
          controller: _reader!,
          compact: compact,
          messageActions: _messageActions(archive, compact: compact),
          messageSubject: selected?.envelope.subject,
        );
        final showMeetingBar =
            selected != null &&
            message != null &&
            ((_provider is MailMeetingResponder &&
                    _isMeetingInviteMessage(message)) ||
                (_submission != null && _itipInvite(message) != null));
        if (!showMeetingBar) return viewer;
        final scheme = Theme.of(context).colorScheme;
        final disabled = _blocked || _meetingResponseBusy;
        return Column(
          children: [
            Container(
              key: const ValueKey('studio-mail-meeting-banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer.withValues(alpha: 0.45),
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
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
                        : () => _respondToMeetingMessage(
                            selected,
                            EwsMeetingResponse.accept,
                            message: message,
                          ),
                    child: Text(widget.strings.mailMeetingAccept),
                  ),
                  OutlinedButton(
                    key: const ValueKey('mail-meeting-tentative'),
                    onPressed: disabled
                        ? null
                        : () => _respondToMeetingMessage(
                            selected,
                            EwsMeetingResponse.tentative,
                            message: message,
                          ),
                    child: Text(widget.strings.mailMeetingTentative),
                  ),
                  OutlinedButton(
                    key: const ValueKey('mail-meeting-decline'),
                    onPressed: disabled
                        ? null
                        : () => _respondToMeetingMessage(
                            selected,
                            EwsMeetingResponse.decline,
                            message: message,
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
  }

  List<MailReaderAction> _messageActions(
    IconButton archive, {
    required bool compact,
  }) {
    final selected = _selected;
    final canChange = selected != null && !_blocked && !_needsRefresh;
    final mailboxGeneration = _mailboxGeneration;
    return [
      for (final button in <IconButton>[
        if (compact)
          IconButton(
            tooltip: widget.strings.backToMessages,
            icon: const Icon(Icons.arrow_back),
            onPressed: () => setState(() {
              _cacheOpenTicket = null;
              _showMessage = false;
            }),
          ),

        if (selected?.flags?.isDraft == true && _serverDrafts != null)
          IconButton(
            key: const ValueKey('studio-mail-continue-draft'),
            tooltip: widget.strings.mailDraftContinue,
            icon: const Icon(Icons.edit_outlined),
            onPressed: canChange ? _continueServerDraft : null,
          ),
        IconButton(
          tooltip: widget.strings.reply,
          icon: const Icon(Icons.reply_outlined),
          onPressed: _blocked || !_canSend
              ? null
              : () => _reply(forward: false),
        ),
        IconButton(
          tooltip: widget.strings.replyAll,
          icon: const Icon(Icons.reply_all_outlined),
          onPressed: _blocked || !_canSend
              ? null
              : () => _reply(forward: false, replyAll: true),
        ),
        IconButton(
          tooltip: widget.strings.forward,
          icon: const Icon(Icons.forward_outlined),
          onPressed: _blocked || !_canSend ? null : () => _reply(forward: true),
        ),
        IconButton(
          tooltip: _isRead(selected) == true
              ? widget.strings.ewsMarkUnread
              : widget.strings.markRead,
          icon: Icon(
            _isRead(selected) == true
                ? Icons.mark_email_unread_outlined
                : Icons.mark_email_read_outlined,
          ),
          onPressed: !canChange
              ? null
              : () => _apply(
                  MailSetRead(
                    id: 'read-${++_serial}',
                    message: selected.remote,
                    read: _isRead(selected) != true,
                  ),
                ),
        ),
        IconButton(
          tooltip: _isFlagged(selected) == true
              ? widget.strings.ewsUnflag
              : widget.strings.ewsFlag,
          icon: Icon(
            _isFlagged(selected) == true ? Icons.flag : Icons.outlined_flag,
          ),
          onPressed: !canChange
              ? null
              : () => _apply(
                  MailSetFlagged(
                    id: 'flag-${++_serial}',
                    message: selected.remote,
                    flagged: _isFlagged(selected) != true,
                  ),
                ),
        ),
        if (_canArchive)
          IconButton(
            key: const ValueKey('studio-mail-archive-message'),
            tooltip: widget.strings.mailArchiveMessages,
            icon: const Icon(Icons.archive_outlined),
            onPressed: !canChange
                ? null
                : () {
                    if (mailboxGeneration != _mailboxGeneration ||
                        !identical(selected, _selected)) {
                      return;
                    }
                    unawaited(
                      _applyBulkAction(
                        MailBulkFlagAction.archive,
                        ['ews-message-${selected.id.value}'],
                        mailboxGeneration: mailboxGeneration,
                        singleMessage: true,
                      ),
                    );
                  },
          ),

        IconButton(
          tooltip: widget.strings.ewsMove,
          icon: const Icon(Icons.drive_file_move_outline),
          onPressed:
              canChange &&
                  widget.cloudService != MailCloudService.gmail &&
                  _capabilities.supports(MailCapability.move) &&
                  _mailboxes.any((box) => box.id != _mailbox?.id)
              ? () => _pickMoveDestination(selected, mailboxGeneration)
              : null,
        ),
        IconButton(
          tooltip: _cloud
              ? widget.strings.mailCloudDelete
              : widget.strings.ewsDelete,
          icon: const Icon(Icons.delete_outline),
          onPressed: canChange && _capabilities.supports(MailCapability.delete)
              ? _delete
              : null,
        ),
      ])
        MailReaderAction.fromButton(button),
      for (final button in [
        IconButton(
          tooltip: widget.strings.mailForwardWithAttachments,
          icon: const Icon(Icons.attach_email_outlined),
          onPressed: _blocked || !_canSend
              ? null
              : () => _reply(forward: true, includeAttachments: true),
        ),
        IconButton(
          key: const ValueKey('studio-mail-reload-message'),
          tooltip: widget.strings.mailReloadMessage,
          icon: const Icon(Icons.refresh),
          onPressed: canChange
              ? () => unawaited(_openMessage(selected, reload: true))
              : null,
        ),
        StudioMailFollowUpButton(
          strings: widget.strings,
          subject: _blocked ? null : selected?.envelope.subject,
          senders:
              selected?.envelope.from.map((address) => address.address) ??
              const [],
        ).button(context),
        archive,
      ])
        MailReaderAction.fromButton(button, secondary: true),
    ];
  }

  Future<void> _pickMoveDestination(
    MailHeaderRecord selected,
    int generation,
  ) async {
    if (!identical(selected, _selected) || generation != _mailboxGeneration) {
      return;
    }
    final box = await showDialog<MailMailbox>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(widget.strings.ewsMove),
        children: [
          for (final box in _mailboxes)
            if (box.id != _mailbox?.id)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, box),
                child: Text(box.displayName),
              ),
        ],
      ),
    );
    if (!mounted ||
        box == null ||
        _blocked ||
        _needsRefresh ||
        generation != _mailboxGeneration ||
        !identical(selected, _selected)) {
      return;
    }
    await _apply(
      MailMove(
        id: 'move-${++_serial}',
        message: selected.remote,
        destination: box.id,
      ),
    );
  }
}

final class _EwsUiFailure implements Exception {
  const _EwsUiFailure(this.problem);
  final MailProblem problem;
}

final class _AccountNavigationExpired implements Exception {
  const _AccountNavigationExpired();
}

final class _AccountOwnerReleaseFailure implements Exception {
  const _AccountOwnerReleaseFailure();
}

/// Preserves one submitted revision before retirement and keeps its owner alive
/// until any accepted/rejected outcome has completed its local persistence.
final class _SubmissionStorage {
  _SubmissionStorage(this.owner);

  final StudioMailDraftStore owner;
  final _preserved = Completer<bool>();
  final _completed = Completer<void>();

  Future<bool> get preserved => _preserved.future;
  Future<void> get completed => _completed.future;

  void markPreserved() => _preserved.complete(true);

  void complete() {
    if (!_preserved.isCompleted) _preserved.complete(false);
    _completed.complete();
  }
}

/// Session-scoped vault implementation. No preferences, files or logs are used.
final class _SessionCredentials implements MailCredentialStore {
  _SessionCredentials(MailCredentialRecord record)
    : _record = record,
      _reference = record.reference;
  final MailCredentialReference _reference;
  MailCredentialRecord? _record;
  bool _closed = false;
  void clear() {
    _closed = true;
    _record = null;
  }

  bool _matches(MailCredentialReference reference) =>
      reference.account == _reference.account &&
      reference.key == _reference.key;

  @override
  Future<MailResult<MailCredentialRecord?>> load(
    MailCredentialReference reference,
  ) async => MailSuccess(!_closed && _matches(reference) ? _record : null);
  @override
  Future<MailResult<MailUnit>> store(MailCredentialRecord record) async {
    if (_closed || !_matches(record.reference)) {
      return const MailFailure(MailProblem(MailProblemCode.invalidInput));
    }
    _record = record;
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> delete(MailCredentialReference reference) async {
    if (_matches(reference)) clear();
    return const MailSuccess(MailUnit.value);
  }

  @override
  Future<MailResult<MailUnit>> deleteAccount(MailAccountId account) async {
    if (account == _reference.account) clear();
    return const MailSuccess(MailUnit.value);
  }
}

final class _StudioMailOofDialog extends StatefulWidget {
  const _StudioMailOofDialog({required this.initial, required this.strings});

  final MailOofSettings initial;
  final StudioStrings strings;

  @override
  State<_StudioMailOofDialog> createState() => _StudioMailOofDialogState();
}

final class _StudioMailOofDialogState extends State<_StudioMailOofDialog> {
  late MailOofState _state = widget.initial.state;
  late final TextEditingController _internalCtrl = TextEditingController(
    text: widget.initial.internal?.body ?? '',
  );
  late final TextEditingController _externalCtrl = TextEditingController(
    text:
        widget.initial.externalKnown?.body ??
        widget.initial.externalUnknown?.body ??
        '',
  );

  @override
  void dispose() {
    _internalCtrl.dispose();
    _externalCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.strings.mailOutOfOffice),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<MailOofState>(
              key: const ValueKey('mail-oof-state'),
              segments: [
                ButtonSegment(
                  value: MailOofState.disabled,
                  label: Text(widget.strings.mailOofOff),
                ),
                ButtonSegment(
                  value: MailOofState.enabled,
                  label: Text(widget.strings.mailOofOn),
                ),
                ButtonSegment(
                  value: MailOofState.scheduled,
                  label: Text(widget.strings.mailOofScheduled),
                ),
              ],
              selected: {_state},
              onSelectionChanged: (next) {
                if (next.isNotEmpty) setState(() => _state = next.first);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('mail-oof-internal'),
              controller: _internalCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: widget.strings.mailOofInternalMessage,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('mail-oof-external'),
              controller: _externalCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: widget.strings.mailOofExternalMessage,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.strings.cancel),
      ),
      FilledButton(
        key: const ValueKey('mail-oof-save'),
        onPressed: () {
          final internalText = _internalCtrl.text.trim();
          final externalText = _externalCtrl.text.trim();
          final enabled = _state != MailOofState.disabled;
          Navigator.pop<MailOofSettings>(context, (
            state: _state,
            startTime: _state == MailOofState.scheduled
                ? (widget.initial.startTime ?? DateTime.now().toUtc())
                : null,
            endTime: _state == MailOofState.scheduled
                ? (widget.initial.endTime ??
                      DateTime.now().toUtc().add(const Duration(days: 7)))
                : null,
            internal: (
              enabled: enabled && internalText.isNotEmpty,
              body: internalText,
              html: false,
            ),
            externalKnown: (
              enabled: enabled && externalText.isNotEmpty,
              body: externalText,
              html: false,
            ),
            externalUnknown: (
              enabled: enabled && externalText.isNotEmpty,
              body: externalText,
              html: false,
            ),
          ));
        },
        child: Text(widget.strings.save),
      ),
    ],
  );
}

final class _StudioMailFolderNameDialog extends StatefulWidget {
  const _StudioMailFolderNameDialog({
    required this.title,
    required this.initialName,
    required this.strings,
  });

  final String title;
  final String initialName;
  final StudioStrings strings;

  @override
  State<_StudioMailFolderNameDialog> createState() =>
      _StudioMailFolderNameDialogState();
}

final class _StudioMailFolderNameDialogState
    extends State<_StudioMailFolderNameDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const ValueKey('mail-folder-name-input'),
      controller: _ctrl,
      autofocus: true,
      decoration: InputDecoration(labelText: widget.strings.mailFolderName),
      onSubmitted: (value) => Navigator.pop(context, value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.strings.cancel),
      ),
      FilledButton(
        key: const ValueKey('mail-folder-confirm'),
        onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
        child: Text(widget.strings.save),
      ),
    ],
  );
}
