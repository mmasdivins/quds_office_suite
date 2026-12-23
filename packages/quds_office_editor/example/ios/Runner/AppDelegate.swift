import AuthenticationServices
import BackgroundTasks
import Flutter
import LocalAuthentication
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  ASWebAuthenticationPresentationContextProviding
{
  private var fontCatalog: FlutterMethodChannel?
  private var exchangePolicy: FlutterMethodChannel?
  private var mobileOAuthChannel: FlutterMethodChannel?
  private var backgroundSyncChannel: FlutterMethodChannel?
  private var activeAuthSession: ASWebAuthenticationSession?
  private var registeredBgIdentifiers = Set<String>()
  private var pendingPushTokenResult: FlutterResult?
  private var cachedApnsToken: String?
  private static let iosAutoLockVerifiedKey = "crispoffice.exchange.iosAutoLockVerifiedMaxSeconds"
  private static let defaultBgTaskIdentifier = "com.crispoffice.mail.backgroundSync"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    registerBackgroundTaskIfNeeded(identifier: Self.defaultBgTaskIdentifier)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    let channel = FlutterMethodChannel(
      name: "crispoffice/font-catalog",
      binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "availableFamilies":
        result(UIFont.familyNames)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    fontCatalog = channel

    let policy = FlutterMethodChannel(
      name: "crispoffice/exchange-policy",
      binaryMessenger: messenger)
    policy.setMethodCallHandler { [weak self] call, result in
      guard let seconds = call.arguments as? Int, seconds > 0, seconds < 9999 else {
        result(FlutterError(code: "invalid_timeout", message: nil, details: nil))
        return
      }
      switch call.method {
      case "checkInactivityLock":
        result(Self.iosInactivityLockCompliant(maxSeconds: seconds))
      case "applyInactivityLock":
        DispatchQueue.main.async {
          self?.applyIosInactivityLock(maxSeconds: seconds, result: result)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    exchangePolicy = policy

    // RFC 8252 mobile OAuth2 PKCE via ASWebAuthenticationSession
    let oauthChannel = FlutterMethodChannel(
      name: "crispoffice/mobile_oauth",
      binaryMessenger: messenger)
    oauthChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "authenticate",
        let args = call.arguments as? [String: Any],
        let urlString = args["url"] as? String,
        let url = URL(string: urlString),
        let callbackScheme = args["callbackScheme"] as? String,
        !callbackScheme.isEmpty
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        self?.startWebAuthentication(url: url, callbackScheme: callbackScheme, result: result)
      }
    }
    mobileOAuthChannel = oauthChannel

    // OS background sync (BGTaskScheduler) and APNs silent push wake bridge
    let bgChannel = FlutterMethodChannel(
      name: "crispoffice/background_sync",
      binaryMessenger: messenger)
    bgChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "registerPeriodicSync":
        let args = call.arguments as? [String: Any] ?? [:]
        let identifier = args["taskIdentifier"] as? String ?? Self.defaultBgTaskIdentifier
        let interval = args["minimumIntervalSeconds"] as? Int ?? 900
        let ok = self.scheduleBackgroundRefresh(identifier: identifier, intervalSeconds: interval)
        result(ok)
      case "cancelPeriodicSync":
        let args = call.arguments as? [String: Any] ?? [:]
        let identifier = args["taskIdentifier"] as? String ?? Self.defaultBgTaskIdentifier
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        result(nil)
      case "registerPushToken":
        if let token = self.cachedApnsToken {
          result(token)
          return
        }
        self.pendingPushTokenResult = result
        DispatchQueue.main.async {
          UIApplication.shared.registerForRemoteNotifications()
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    backgroundSyncChannel = bgChannel
  }

  private func startWebAuthentication(
    url: URL,
    callbackScheme: String,
    result: @escaping FlutterResult
  ) {
    activeAuthSession?.cancel()
    let session = ASWebAuthenticationSession(
      url: url,
      callbackURLScheme: callbackScheme
    ) { [weak self] callbackUrl, error in
      self?.activeAuthSession = nil
      if let callbackUrl = callbackUrl {
        result(callbackUrl.absoluteString)
      } else if let authError = error as? ASWebAuthenticationSessionError,
        authError.code == .canceledLogin
      {
        result(nil)
      } else {
        result(nil)
      }
    }
    session.presentationContextProvider = self
    session.prefersEphemeralWebBrowserSession = false
    activeAuthSession = session
    if !session.start() {
      activeAuthSession = nil
      result(nil)
    }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    if let keyWindow = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
      return keyWindow
    }
    if let anyWindow = scenes.flatMap({ $0.windows }).first {
      return anyWindow
    }
    return ASPresentationAnchor()
  }

  private func registerBackgroundTaskIfNeeded(identifier: String) {
    guard !registeredBgIdentifiers.contains(identifier) else { return }
    registeredBgIdentifiers.insert(identifier)
    BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) {
      [weak self] task in
      guard let refreshTask = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self?.handleBackgroundRefreshTask(refreshTask, identifier: identifier)
    }
  }

  private func scheduleBackgroundRefresh(identifier: String, intervalSeconds: Int) -> Bool {
    registerBackgroundTaskIfNeeded(identifier: identifier)
    let request = BGAppRefreshTaskRequest(identifier: identifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(max(900, intervalSeconds)))
    do {
      try BGTaskScheduler.shared.submit(request)
      return true
    } catch {
      return false
    }
  }

  private func handleBackgroundRefreshTask(_ task: BGAppRefreshTask, identifier: String) {
    _ = scheduleBackgroundRefresh(identifier: identifier, intervalSeconds: 900)
    var completed = false
    task.expirationHandler = {
      if !completed {
        completed = true
        task.setTaskCompleted(success: false)
      }
    }
    guard let channel = backgroundSyncChannel else {
      completed = true
      task.setTaskCompleted(success: false)
      return
    }
    DispatchQueue.main.async {
      channel.invokeMethod("onBackgroundFetch", arguments: nil) { response in
        if !completed {
          completed = true
          task.setTaskCompleted(success: !(response is FlutterError))
        }
      }
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    cachedApnsToken = hex
    if let pending = pendingPushTokenResult {
      pendingPushTokenResult = nil
      pending(hex)
    }
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    if let pending = pendingPushTokenResult {
      pendingPushTokenResult = nil
      pending(nil)
    }
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard let channel = backgroundSyncChannel else {
      completionHandler(.noData)
      return
    }
    let args: [String: Any?] = [
      "platform": "apns",
      "accountId": userInfo["accountId"] as? String,
      "folderId": userInfo["folderId"] as? String,
      "providerHint": userInfo["provider"] as? String,
    ]
    DispatchQueue.main.async {
      channel.invokeMethod("onPushWake", arguments: args) { response in
        if let changed = response as? Bool, changed {
          completionHandler(.newData)
        } else {
          completionHandler(.noData)
        }
      }
    }
  }

  private static func iosPasscodeEnabled() -> Bool {
    let context = LAContext()
    var error: NSError?
    return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
  }

  /// Verifies that an iOS passcode/biometric lock is configured and the user
  /// explicitly confirmed Auto-Lock within [maxSeconds] (iOS does not expose
  /// the Settings -> Auto-Lock timer to third-party apps).
  private static func iosInactivityLockCompliant(maxSeconds: Int) -> Bool {
    guard iosPasscodeEnabled() else { return false }
    let verifiedMax = UserDefaults.standard.integer(forKey: iosAutoLockVerifiedKey)
    return verifiedMax > 0 && verifiedMax <= maxSeconds
  }

  private func applyIosInactivityLock(maxSeconds: Int, result: @escaping FlutterResult) {
    if Self.iosInactivityLockCompliant(maxSeconds: maxSeconds) {
      result(true)
      return
    }
    if !Self.iosPasscodeEnabled() {
      openIosSettings()
      result(false)
      return
    }
    guard let presenter = topViewController() else {
      openIosSettings()
      result(false)
      return
    }
    let limitText: String
    if maxSeconds % 60 == 0 {
      let minutes = max(1, maxSeconds / 60)
      limitText = minutes == 1 ? "1 minute" : "\(minutes) minutes"
    } else {
      limitText = "\(maxSeconds) seconds"
    }
    let alert = UIAlertController(
      title: "Confirm Auto-Lock",
      message:
        "Exchange requires this device to lock after at most \(limitText) of inactivity. "
        + "iOS does not allow apps to read your Auto-Lock timer automatically. "
        + "Ensure Settings → Display & Brightness → Auto-Lock is set to \(limitText) or less (not Never).",
      preferredStyle: .alert)
    alert.addAction(
      UIAlertAction(title: "Confirm Auto-Lock", style: .default) { _ in
        guard Self.iosPasscodeEnabled() else {
          result(false)
          return
        }
        UserDefaults.standard.set(maxSeconds, forKey: Self.iosAutoLockVerifiedKey)
        result(true)
      })
    alert.addAction(
      UIAlertAction(title: "Open Settings", style: .default) { [weak self] _ in
        self?.openIosSettings()
        result(false)
      })
    alert.addAction(
      UIAlertAction(title: "Cancel", style: .cancel) { _ in
        result(false)
      })
    presenter.present(alert, animated: true)
  }

  private func openIosSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(url)
    }
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow =
      scenes
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
      ?? scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
    var current = keyWindow?.rootViewController
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }
}
