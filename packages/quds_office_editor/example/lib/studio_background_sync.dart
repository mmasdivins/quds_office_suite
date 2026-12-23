import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_transport/quds_mail_transport.dart';

import 'studio_mail_multi_account_sync.dart';

/// Flutter platform-channel bridge connecting native iOS (`BGTaskScheduler` /
/// APNs) and Android (`JobScheduler` / `WorkManager` / FCM) background wakeups
/// to [MailBackgroundSyncDispatcher].
final class StudioBackgroundSyncChannel implements MailBackgroundPlatformAdapter {
  StudioBackgroundSyncChannel({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('crispoffice/background_sync');

  final MethodChannel _channel;

  /// Attaches incoming native `onBackgroundFetch` and `onPushWake` callbacks to
  /// [dispatcher].
  void attachDispatcher(MailBackgroundSyncDispatcher dispatcher) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onBackgroundFetch':
          final reports = await dispatcher.handleWake(
            const MailPushWakePayload(platform: 'background_fetch'),
          );
          return reports.any((r) => r.changedCount > 0);
        case 'onPushWake':
          final args = (call.arguments as Map?)?.cast<String, Object?>() ?? const {};
          final reports = await dispatcher.handleWake(
            MailPushWakePayload(
              platform: args['platform'] as String? ?? 'push',
              accountId: args['accountId'] as String?,
              folderId: args['folderId'] as String?,
              providerHint: args['providerHint'] as String?,
            ),
          );
          return reports.any((r) => r.succeeded);
        default:
          return null;
      }
    });
  }

  /// Detaches the method-call handler (useful in tests or shutdown).
  void detach() {
    _channel.setMethodCallHandler(null);
  }

  @override
  Future<bool> registerPeriodicSync(MailBackgroundSyncSchedule schedule) async {
    try {
      final ok = await _channel.invokeMethod<bool>('registerPeriodicSync', {
        'taskIdentifier': schedule.taskIdentifier,
        'minimumIntervalSeconds': schedule.minimumInterval.inSeconds,
        'requiresNetwork': schedule.requiresNetwork,
        'requiresCharging': schedule.requiresCharging,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> cancelPeriodicSync(String taskIdentifier) async {
    try {
      await _channel.invokeMethod<void>('cancelPeriodicSync', {
        'taskIdentifier': taskIdentifier,
      });
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  Future<String?> registerPushToken() async {
    try {
      return await _channel.invokeMethod<String>('registerPushToken');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// App-wide singleton wiring native mobile background-sync/push wakeups into
/// [MailBackgroundSyncDispatcher] and [StudioMailMultiAccountSyncCoordinator].
final class StudioBackgroundSyncService {
  StudioBackgroundSyncService({
    StudioBackgroundSyncChannel? channel,
    StudioMailMultiAccountSyncCoordinator? coordinator,
  }) : channel = channel ?? StudioBackgroundSyncChannel(),
       coordinator = coordinator ?? StudioMailMultiAccountSyncCoordinator() {
    dispatcher = MailBackgroundSyncDispatcher(platformAdapter: this.channel);
  }

  static final StudioBackgroundSyncService instance =
      StudioBackgroundSyncService();

  static const defaultTaskIdentifier = 'com.crispoffice.studio.mail_sync';

  final StudioBackgroundSyncChannel channel;
  final StudioMailMultiAccountSyncCoordinator coordinator;
  late final MailBackgroundSyncDispatcher dispatcher;
  bool _started = false;

  bool get isStarted => _started;

  /// Attaches the platform channel handler and registers periodic background
  /// sync on mobile platforms (safely no-oping on Desktop/Web/tests).
  Future<void> ensureStarted({
    Duration minimumInterval = const Duration(minutes: 15),
  }) async {
    if (_started) return;
    _started = true;
    channel.attachDispatcher(dispatcher);
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android)) {
      await dispatcher.enablePeriodicSync(
        MailBackgroundSyncSchedule(
          taskIdentifier: defaultTaskIdentifier,
          minimumInterval: minimumInterval,
        ),
      );
    }
  }

  /// Registers an account sync callback for native background/push wakes.
  void registerAccount(MailAccountId account, MailBackgroundSyncWorker worker) {
    dispatcher.registerAccount(account, worker);
  }

  /// Unregisters an account from native background/push wakes.
  void unregisterAccount(MailAccountId account) {
    dispatcher.unregisterAccount(account);
  }
}
