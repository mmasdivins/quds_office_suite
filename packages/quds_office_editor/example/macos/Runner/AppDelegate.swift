import Cocoa
import FlutterMacOS
import LocalAuthentication
import Security

@main
class AppDelegate: FlutterAppDelegate {
  private var terminationPending = false
  private let mailOcrWorker = MailOcrProcess()
  private let mailOcrQueue = DispatchQueue(label: "com.crispoffice.mail-ocr", qos: .utility)
  private var mailOcrChannel: FlutterMethodChannel?
  private var mailOcrJob: MailOcrJob?
  private var pdfArchiveChannel: FlutterMethodChannel?
  private let pdfArchiveQueue = DispatchQueue(label: "com.crispoffice.pdf-archive", qos: .utility)
  private var pdfSignatureChannel: FlutterMethodChannel?
  private let pdfSignatureQueue = DispatchQueue(label: "com.crispoffice.pdf-signatures", qos: .utility)

  private var documentPrintChannel: FlutterMethodChannel?
  private var activeDocumentPrint: NSPrintOperation?
  private var documentPrintResult: FlutterResult?
  private var exchangePolicyChannel: FlutterMethodChannel?

  func registerExchangePolicyChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard exchangePolicyChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "crispoffice/exchange-policy", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard let seconds = call.arguments as? Int, seconds > 0, seconds < 9999 else {
        result(FlutterError(code: "invalid_timeout", message: nil, details: nil))
        return
      }
      switch call.method {
      case "checkInactivityLock":
        DispatchQueue.global(qos: .userInitiated).async {
          let compliant = Self.macInactivityLockCompliant(maxSeconds: seconds)
          DispatchQueue.main.async { result(compliant) }
        }
      case "applyInactivityLock":
        DispatchQueue.global(qos: .userInitiated).async {
          let compliant = Self.macInactivityLockCompliant(maxSeconds: seconds)
          DispatchQueue.main.async {
            if compliant {
              result(true)
              return
            }
            if let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
              NSWorkspace.shared.open(url)
            }
            result(false)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    exchangePolicyChannel = channel
  }

  /// Verifies macOS display/screensaver lock compliance conservatively.
  /// Returns false whenever authentication or sleep/lock timers cannot be verified.
  private static func macInactivityLockCompliant(maxSeconds: Int) -> Bool {
    let context = LAContext()
    var authError: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
      return false
    }
    let screensaverDomain = "com.apple.screensaver" as CFString
    if let ask = CFPreferencesCopyAppValue("askForPassword" as CFString, screensaverDomain) as? NSNumber,
       ask.intValue == 0 {
      return false
    }
    var lockDelaySeconds = 300
    if let delay = CFPreferencesCopyAppValue("askForPasswordDelay" as CFString, screensaverDomain) as? NSNumber {
      lockDelaySeconds = max(0, delay.intValue)
    } else if let delay = readScreenLockDelaySeconds() {
      lockDelaySeconds = delay
    }
    var idleSeconds: Int?
    if let data = FileManager.default.contents(atPath: "/Library/Preferences/com.apple.PowerManagement.plist"),
       let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
      var worstMinutes = 0
      var sawProfile = false
      for key in ["AC Power", "Battery Power"] {
        if let profile = plist[key] as? [String: Any],
           let minutes = profile["Display Sleep Timer"] as? NSNumber {
          sawProfile = true
          // 0 means "Never" turn off display.
          if minutes.intValue <= 0 {
            worstMinutes = 0
            break
          }
          worstMinutes = max(worstMinutes, minutes.intValue)
        }
      }
      if sawProfile && worstMinutes > 0 {
        idleSeconds = worstMinutes * 60
      }
    }
    if let ssIdle = CFPreferencesCopyValue(
      "idleTime" as CFString, screensaverDomain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost
    ) as? NSNumber, ssIdle.intValue > 0 {
      idleSeconds = idleSeconds.map { min($0, ssIdle.intValue) } ?? ssIdle.intValue
    }
    guard let effectiveIdle = idleSeconds, effectiveIdle > 0 else {
      return false
    }
    return effectiveIdle + lockDelaySeconds <= maxSeconds
  }

  private static func readScreenLockDelaySeconds() -> Int? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/sysadminctl")
    process.arguments = ["-screenLock", "status"]
    let pipe = Pipe()
    process.standardError = pipe
    process.standardOutput = pipe
    do {
      try process.run()
      process.waitUntilExit()
      let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
      if output.contains("screenLock is off") { return Int.max / 4 }
      if output.contains("screenLock is immediate") { return 0 }
      let range = NSRange(output.startIndex..<output.endIndex, in: output)
      if let regex = try? NSRegularExpression(pattern: #"delay is (\d+) seconds"#),
         let match = regex.firstMatch(in: output, range: range),
         let numRange = Range(match.range(at: 1), in: output),
         let seconds = Int(output[numRange]) {
        return seconds
      }
    } catch {
      return nil
    }
    return nil
  }

  func registerDocumentPrintChannel(binaryMessenger: FlutterBinaryMessenger, window: NSWindow) {
    guard documentPrintChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/document_print", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self, weak window] call, result in
      guard call.method == "printPdf" else { return result(FlutterMethodNotImplemented) }
      guard let self, let window, self.activeDocumentPrint == nil,
            let args = call.arguments as? [String: Any],
            let bytes = (args["pdf"] as? FlutterStandardTypedData)?.data,
            let operation = StudioDocumentPrint.operation(
              pdf: bytes, name: args["name"] as? String ?? "CrispOffice"
            ) else {
        return result(FlutterError(code: "printUnavailable", message: nil, details: nil))
      }
      operation.printInfo.jobDisposition = .spool
      operation.printInfo.dictionary().removeObject(forKey: NSPrintInfo.AttributeKey.jobSavingURL)
      operation.showsPrintPanel = true
      self.activeDocumentPrint = operation
      self.documentPrintResult = result
      operation.runModal(
        for: window, delegate: self,
        didRun: #selector(self.documentPrintFinished(_:success:contextInfo:)),
        contextInfo: nil)
    }
    documentPrintChannel = channel
  }

  @objc private func documentPrintFinished(
    _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeRawPointer?
  ) {
    guard activeDocumentPrint === operation else { return }
    let result = documentPrintResult
    documentPrintResult = nil
    activeDocumentPrint = nil
    result?(success)
  }

  func registerPdfSignatureChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard pdfSignatureChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/pdf_signatures", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "verifyDetached" else { return result(FlutterMethodNotImplemented) }
      guard let self, let args = call.arguments as? [String: FlutterStandardTypedData],
            let cms = args["cms"]?.data, let signed = args["signed"]?.data,
            cms.count <= 1024 * 1024, signed.count <= 64 * 1024 * 1024
      else { return result(PdfSignatureVerifier.Result.unavailable.rawValue) }
      self.pdfSignatureQueue.async {
        let status = autoreleasepool { PdfSignatureVerifier.verify(cms: cms, detached: signed) }
        DispatchQueue.main.async { result(status.rawValue) }
      }
    }
    pdfSignatureChannel = channel
  }

  func registerPdfArchiveChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard pdfArchiveChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/pdf_archive", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "renderPage" || call.method == "readOutline"
              || call.method == "renderRedactedPage" else {
        return result(FlutterMethodNotImplemented)
      }
      guard let self,
            let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        return result(FlutterError(code: PdfArchiveRenderer.Failure.invalidRequest.rawValue,
                                   message: nil, details: nil))
      }
      let operation: @Sendable () throws -> Any
      if call.method == "readOutline" {
        operation = { try PdfArchiveRenderer.readOutline(at: path).map(\.channelValue) }
      } else if call.method == "renderRedactedPage" {
        guard let pageIndex = args["pageIndex"] as? Int,
              args["dpi"] == nil || args["dpi"] is Double,
              let regions = try? PdfArchiveRenderer.redactionRegions(from: args["regions"]) else {
          return result(FlutterError(code: PdfArchiveRenderer.Failure.invalidRequest.rawValue,
                                     message: nil, details: nil))
        }
        let dpi = args["dpi"] as? Double ?? 150
        operation = {
          let page = try PdfArchiveRenderer.renderRedactedPage(
            at: path, pageIndex: pageIndex, dpi: dpi, regions: regions)
          return [
            "png": FlutterStandardTypedData(bytes: page.png),
            "width": page.width, "height": page.height, "pageCount": page.pageCount,
            "maskCount": page.maskCount, "geometry": page.geometry
          ] as [String: Any]
        }
      } else {
        guard let pageIndex = args["pageIndex"] as? Int,
              args["dpi"] == nil || args["dpi"] is Double,
              args["includeText"] == nil || args["includeText"] is Bool,
              args["includeLinks"] == nil || args["includeLinks"] is Bool else {
          return result(FlutterError(code: PdfArchiveRenderer.Failure.invalidRequest.rawValue,
                                     message: nil, details: nil))
        }
        let dpi = args["dpi"] as? Double ?? 150
        let includeText = args["includeText"] as? Bool ?? false
        let includeLinks = args["includeLinks"] as? Bool ?? false
        operation = {
          let page = try PdfArchiveRenderer.renderPage(
            at: path, pageIndex: pageIndex, dpi: dpi, includeText: includeText,
            includeLinks: includeLinks)
          var response: [String: Any] = [
            "png": FlutterStandardTypedData(bytes: page.png),
            "width": page.width, "height": page.height,
            "pageCount": page.pageCount,
            "textLines": page.textLines.map(\.channelValue),
            "links": page.links.map(\.channelValue)
          ]
          if let label = page.label { response["label"] = label }
          return response
        }
      }
      self.pdfArchiveQueue.async {
        let response: Any = autoreleasepool {
          do {
            return try operation()
          } catch {
            let failure = error as? PdfArchiveRenderer.Failure ?? .rendering
            return FlutterError(code: failure.rawValue, message: nil, details: nil)
          }
        }
        DispatchQueue.main.async { result(response) }
      }
    }
    pdfArchiveChannel = channel
  }

  func registerMailOcrChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard mailOcrChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/mail_ocr", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "available":
        result(self.mailOcrWorker.available)
      case "cancel":
        if let job = self.mailOcrJob, job.id == (call.arguments as? Int) { job.cancel() }
        result(nil)
      case "unload":
        self.mailOcrQueue.async {
          self.mailOcrWorker.unload()
          DispatchQueue.main.async { result(nil) }
        }
      case "recognize":
        guard self.mailOcrJob == nil,
              let args = call.arguments as? [String: Any],
              let id = args["job"] as? Int,
              let model = args["model"] as? String,
              let pdf = args["pdf"] as? Bool,
              let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
              bytes.count <= MailOcrProtocol.maxBytes else { return result(nil) }
        let job = MailOcrJob(id: id)
        let request = MailOcrRequest(model: model, pdf: pdf,
          detector: args["detector"] as? String, tesseract: args["tesseract"] as? Bool,
          visualRtl: args["visualRtl"] as? Bool,
          pdfPath: args["pdfPath"] as? String, pdfPage: args["pdfPage"] as? Int,
          forceRaster: args["forceRaster"] as? Bool,
          includeTextTables: args["includeTextTables"] as? Bool)
        self.mailOcrJob = job
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 180) {
          job.cancel()
        }
        self.mailOcrQueue.async {
          let text = self.mailOcrWorker.text(from: bytes, request: request, job: job)
          DispatchQueue.main.async {
            self.mailOcrJob = nil
            result(text)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    mailOcrChannel = channel
  }

  private var mailCacheKeychainChannel: FlutterMethodChannel?
  private let mailCacheKeychainQueue = DispatchQueue(label: "com.crispoffice.mail-cache-keychain")

  func registerMailCacheKeychainChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard mailCacheKeychainChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/mail_cache_keychain", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "load" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self,
            let args = call.arguments as? [String: Any],
            let profile = args["profile"] as? String,
            profile.utf8.count == 64,
            profile.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
            let create = args["createIfMissing"] as? Bool else {
        result(FlutterError(code: "mail_cache_key_invalid", message: nil, details: nil))
        return
      }
      self.mailCacheKeychainQueue.async {
        let response = AppDelegate.loadMailCacheKey(profile: profile, create: create)
        DispatchQueue.main.async { result(response) }
      }
    }
    mailCacheKeychainChannel = channel
  }

  private static func loadMailCacheKey(profile: String, create: Bool) -> Any? {
    let context = LAContext()
    context.interactionNotAllowed = true
    let attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.crispstrobe.crispoffice.mail-cache-key.v1",
      kSecAttrAccount as String: profile,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrSynchronizable as String: false,
      kSecUseAuthenticationContext as String: context,
    ]
    var read = attributes
    read[kSecReturnData as String] = true
    read[kSecMatchLimit as String] = kSecMatchLimitOne
    func unavailable() -> FlutterError {
      FlutterError(code: "mail_cache_key_unavailable", message: nil, details: nil)
    }

    var stored: CFTypeRef?
    let initial = SecItemCopyMatching(read as CFDictionary, &stored)
    if initial == errSecSuccess {
      guard let key = stored as? Data, key.count == 32 else { return unavailable() }
      return FlutterStandardTypedData(bytes: key)
    }
    guard initial == errSecItemNotFound else { return unavailable() }
    guard create else { return nil }

    var key = Data(count: 32)
    defer { key.resetBytes(in: 0..<key.count) }
    guard key.withUnsafeMutableBytes({ bytes in
      SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
    }) == errSecSuccess else { return unavailable() }
    var insert = attributes
    insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    insert[kSecValueData as String] = key
    let write = SecItemAdd(insert as CFDictionary, nil)
    insert.removeValue(forKey: kSecValueData as String)
    // An independent app process may have created the key first. Always read
    // the canonical item back, and never replace the winner's key.
    guard write == errSecSuccess || write == errSecDuplicateItem else {
      return unavailable()
    }
    stored = nil
    guard SecItemCopyMatching(read as CFDictionary, &stored) == errSecSuccess,
          let verified = stored as? Data, verified.count == 32,
          write == errSecDuplicateItem || verified == key else {
      return unavailable()
    }
    return FlutterStandardTypedData(bytes: verified)
  }

  private var fontCatalogChannel: FlutterMethodChannel?

  func registerFontCatalogChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard fontCatalogChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "crispoffice/font-catalog", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "availableFamilies":
        result(NSFontManager.shared.availableFontFamilies)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    fontCatalogChannel = channel
  }

  private var recentFilesChannel: FlutterMethodChannel?
  private var recentScopes: [String: (url: URL, started: Bool)] = [:]

  func registerRecentFilesChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard recentFilesChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "crispoffice/recent-files", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "bookmark":
        guard let path = call.arguments as? String, path.hasPrefix("/") else {
          result(nil)
          return
        }
        let url = URL(fileURLWithPath: path)
        let bookmark = try? url.bookmarkData(options: .withSecurityScope)
        result(bookmark?.base64EncodedString())
      case "begin":
        guard let encoded = call.arguments as? String, encoded.count <= 65536,
              let bookmark = Data(base64Encoded: encoded) else {
          result(FlutterError(code: "recent_file_unavailable", message: nil, details: nil))
          return
        }
        do {
          var stale = false
          let url = try URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale)
          let started = url.startAccessingSecurityScopedResource()
          guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            if started { url.stopAccessingSecurityScopedResource() }
            result(FlutterError(code: "recent_file_unavailable", message: nil, details: nil))
            return
          }
          let token = UUID().uuidString
          self.recentScopes[token] = (url, started)
          result(["path": url.path, "token": token])
        } catch {
          result(FlutterError(code: "recent_file_unavailable", message: nil, details: nil))
        }
      case "end":
        if let token = call.arguments as? String,
           let scope = self.recentScopes.removeValue(forKey: token), scope.started {
          scope.url.stopAccessingSecurityScopedResource()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    recentFilesChannel = channel
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // The red traffic light closes the workspace window, not the application.
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag, let window = mainFlutterWindow {
      window.makeKeyAndOrderFront(self)
      sender.activate(ignoringOtherApps: true)
    }
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    mailOcrJob?.cancel()
    if terminationPending { return .terminateLater }
    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return .terminateNow
    }
    terminationPending = true
    mainFlutterWindow?.makeKeyAndOrderFront(self)
    let channel = FlutterMethodChannel(
      name: "crispoffice/window",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.invokeMethod("confirmQuit", arguments: nil) { [weak self] result in
      self?.terminationPending = false
      // Missing Flutter handlers and errors never silently discard documents.
      sender.reply(toApplicationShouldTerminate: (result as? Bool) == true)
    }
    return .terminateLater
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  @IBAction func showCrispOfficeAbout(_ sender: Any?) {
    guard let window = NSApplication.shared.windows.first(where: {
      $0.contentViewController is FlutterViewController
    }), let controller = window.contentViewController as? FlutterViewController else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "crispoffice/about",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.invokeMethod("show", arguments: nil)
  }
  // Touch ID unlock of the encrypted credential vault (see its file).
  let biometricVaultKeychain = BiometricVaultKeychain()
  private let customKeychainStore = CustomKeychainStore()
  private var customKeychainChannel: FlutterMethodChannel?

  // MainFlutterWindow registers this during engine setup, before startup can
  // request credentials. Merely registering the channel touches no keychain.
  func registerCustomKeychainChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard customKeychainChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "com.crispoffice/custom_keychain", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "custom_keychain_unavailable",
                            message: "The selected keychain is unavailable.", details: nil))
        return
      }
      let arguments = call.arguments as? [String: Any] ?? [:]
      if call.method == "chooseKeychain" {
        self.chooseCustomKeychain(initialPath: arguments["initialPath"] as? String,
                                  result: result)
        return
      }
      if call.method == "restoreKeychainAccess" {
        guard let path = arguments["path"] as? String else {
          result(FlutterError(code: "custom_keychain_invalid_path",
                              message: "A configured keychain path is required.", details: nil))
          return
        }
        self.restoreCustomKeychainAccess(configuredPath: path, result: result)
        return
      }
      if call.method == "createKeychain" {
        guard let password = arguments["password"] as? String, !password.isEmpty else {
          result(FlutterError(code: "custom_keychain_invalid_password",
                              message: "Enter a password for the new keychain.", details: nil))
          return
        }
        self.createCustomKeychain(initialPath: arguments["initialPath"] as? String,
                                  password: password, result: result)
        return
      }
      if call.method == "listKeychains" {
        do {
          result(try self.customKeychainStore.listKeychains())
        } catch {
          result(self.customKeychainFailure(error))
        }
        return
      }
      if call.method == "readSystemQuietly" || call.method == "verifySystemQuietly" {
        guard let key = arguments["key"] as? String, !key.isEmpty,
              let dataProtection = arguments["dataProtection"] as? Bool else {
          result(FlutterError(code: "system_keychain_invalid_query",
                              message: "Invalid system keychain query.", details: nil))
          return
        }
        do {
          result(try readSystemKeychainQuietly(
            key: key, dataProtection: dataProtection, probe: call.method == "verifySystemQuietly"))
        } catch let failure as CustomKeychainStoreError {
          result(FlutterError(code: failure.code, message: failure.message,
                              details: failure.status.map { Int($0) }))
        } catch {
          result(self.customKeychainFailure(error))
        }
        return
      }
      guard let path = arguments["path"] as? String else {
        result(FlutterError(code: "custom_keychain_invalid_path",
                            message: "A keychain path is required.", details: nil))
        return
      }
      let allowPrompt = arguments["allowPrompt"] as? Bool ?? true
      do {
        try withLegacyKeychainInteraction(allowed: allowPrompt) {
          switch call.method {
          case "initialize":
            try self.customKeychainStore.initialize(path: path, probeWrites: allowPrompt)
            result(nil)
          case "unlock":
            try self.customKeychainStore.unlock(path: path)
            result(nil)
          case "readLockSettings":
            result(try self.customKeychainStore.readLockSettings(path: path))
          case "writeLockSettings":
            guard let sleep = arguments["lockOnSleep"] as? Bool,
                  let inactivity = arguments["lockAfterInactivity"] as? Bool,
                  let seconds = arguments["idleSeconds"] as? Int else {
              throw CustomKeychainStoreError(
                code: "custom_keychain_invalid_settings",
                message: "Keychain lock settings are required.", status: nil)
            }
            result(try self.customKeychainStore.writeLockSettings(
              path: path, lockOnSleep: sleep, lockAfterInactivity: inactivity, idleSeconds: seconds))
          case "read", "write", "delete", "containsKey":
            guard let key = arguments["key"] as? String else {
              throw CustomKeychainStoreError(
                code: "custom_keychain_invalid_key", message: "A credential key is required.",
                status: nil)
            }
            switch call.method {
            case "read":
              result(try self.customKeychainStore.read(path: path, key: key))
            case "write":
              guard let value = arguments["value"] as? String else {
                throw CustomKeychainStoreError(
                  code: "custom_keychain_invalid_value", message: "A credential value is required.",
                  status: nil)
              }
              try self.customKeychainStore.write(path: path, key: key, value: value)
              result(nil)
            case "delete":
              try self.customKeychainStore.delete(path: path, key: key)
              result(nil)
            default:
              result(try self.customKeychainStore.containsKey(path: path, key: key))
            }
          case "readAll":
            result(try self.customKeychainStore.readAll(path: path))
          case "deleteAll":
            try self.customKeychainStore.deleteAll(path: path)
            result(nil)
          default:
            result(FlutterMethodNotImplemented)
          }
        }
      } catch {
        result(self.customKeychainFailure(error))
      }
    }
    customKeychainChannel = channel
  }

  private func customKeychainFailure(_ error: Error) -> FlutterError {
    if let failure = error as? CustomKeychainStoreError {
      return FlutterError(code: failure.code, message: failure.message,
                          details: failure.status.map { ["status": Int($0)] })
    }
    return FlutterError(code: "custom_keychain_unavailable",
                        message: "The selected keychain is unavailable.", details: nil)
  }

  private func chooseCustomKeychain(initialPath: String?, result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedFileTypes = ["keychain", "keychain-db"]
    panel.prompt = NSLocalizedString("Choose", comment: "Select a custom keychain file")
    if let path = initialPath, let url = try? CustomKeychainStore.fileURL(for: path) {
      panel.directoryURL = url.deletingLastPathComponent()
    }
    let completed: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let url = panel.url else {
        result(nil)
        return
      }
      guard let self else {
        result(FlutterError(code: "custom_keychain_unavailable",
                            message: "The selected keychain is unavailable.", details: nil))
        return
      }
      defer { url.stopAccessingSecurityScopedResource() }
      do {
        try self.customKeychainStore.rememberAccess(to: url)
        result(url.standardizedFileURL.path)
      } catch {
        result(self.customKeychainFailure(error))
      }
    }
    if let window = mainFlutterWindow {
      panel.beginSheetModal(for: window, completionHandler: completed)
    } else {
      panel.begin(completionHandler: completed)
    }
  }

  private func createCustomKeychain(initialPath: String?, password: String,
                                    result: @escaping FlutterResult) {
    let panel = NSSavePanel()
    // Use the modern suffix so macOS need not create an upgraded sibling
    // outside the exact file URL authorized by the save panel.
    panel.allowedFileTypes = ["keychain-db"]
    panel.allowsOtherFileTypes = false
    panel.canCreateDirectories = true
    panel.isExtensionHidden = false
    panel.nameFieldStringValue = "CrispCloud.keychain-db"
    panel.prompt = NSLocalizedString("Create", comment: "Create a private keychain file")
    panel.message = NSLocalizedString(
      "Choose a new keychain file. Existing files will not be replaced.",
      comment: "New custom keychain destination")
    if let path = initialPath, let url = try? CustomKeychainStore.fileURL(for: path) {
      panel.directoryURL = url.deletingLastPathComponent()
      let name = url.lastPathComponent
      panel.nameFieldStringValue = name.hasSuffix(".keychain") ? name + "-db" : name
    }
    let completed: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let url = panel.url else {
        result(nil)
        return
      }
      guard let self else {
        result(FlutterError(code: "custom_keychain_unavailable",
                            message: "Keychain creation is unavailable.", details: nil))
        return
      }
      defer { url.stopAccessingSecurityScopedResource() }
      do {
        let path = try self.customKeychainStore.create(path: url.path, password: password)
        try self.customKeychainStore.rememberAccess(to: URL(fileURLWithPath: path))
        result(path)
      } catch {
        result(self.customKeychainFailure(error))
      }
    }
    if let window = mainFlutterWindow {
      panel.beginSheetModal(for: window, completionHandler: completed)
    } else {
      panel.begin(completionHandler: completed)
    }
  }

  private func restoreCustomKeychainAccess(configuredPath: String,
                                           result: @escaping FlutterResult) {
    let configuredURL: URL
    do {
      configuredURL = try CustomKeychainStore.fileURL(for: configuredPath)
    } catch {
      result(customKeychainFailure(error))
      return
    }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedFileTypes = ["keychain", "keychain-db"]
    panel.directoryURL = configuredURL.deletingLastPathComponent()
    panel.prompt = NSLocalizedString("Restore access", comment: "Regrant access to the configured keychain")
    panel.message = NSLocalizedString(
      "Choose the originally selected keychain file at its original location. This does not change credential storage.",
      comment: "Restore access to the same custom keychain file")
    let completed: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let url = panel.url else {
        result(false)
        return
      }
      defer { url.stopAccessingSecurityScopedResource() }
      guard let self else {
        result(FlutterError(code: "custom_keychain_restore_unavailable",
                            message: "Keychain access could not be restored.", details: nil))
        return
      }
      do {
        try self.customKeychainStore.restoreAccess(
          configuredPath: configuredPath, selectedURL: url)
        result(true)
      } catch {
        result(self.customKeychainFailure(error))
      }
    }
    if let window = mainFlutterWindow {
      panel.beginSheetModal(for: window, completionHandler: completed)
    } else {
      panel.begin(completionHandler: completed)
    }
  }


  private var mailPasteboardChannel: FlutterMethodChannel?

  // Reads Finder file promises or a pasted image as bounded bytes. Flutter's
  // Clipboard API cannot expose these types on macOS.
  func registerMailPasteboardChannel(binaryMessenger: FlutterBinaryMessenger) {
    guard mailPasteboardChannel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "crispoffice/mail_pasteboard", binaryMessenger: binaryMessenger)
    mailPasteboardChannel = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "read" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let pasteboard = NSPasteboard.general
      let options: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true
      ]
      if let urls = pasteboard.readObjects(
        forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
        var items: [[String: Any]] = []
        let limit = 100 * 1024 * 1024
        for url in urls.prefix(8) {
          guard url.isFileURL,
                let data = try? Data(contentsOf: url),
                !data.isEmpty,
                data.count <= limit else { continue }
          items.append([
            "name": url.lastPathComponent,
            "bytes": FlutterStandardTypedData(bytes: data),
            "mediaType": NSNull(),
          ])
        }
        result(items)
        return
      }
      if let png = pasteboard.data(forType: .png), !png.isEmpty,
         png.count <= 20 * 1024 * 1024 {
        result([[
          "name": "pasted-image.png",
          "bytes": FlutterStandardTypedData(bytes: png),
          "mediaType": "image/png",
        ]])
        return
      }
      if let tiff = pasteboard.data(forType: .tiff),
         let rep = NSBitmapImageRep(data: tiff),
         let png = rep.representation(using: .png, properties: [:]),
         !png.isEmpty, png.count <= 20 * 1024 * 1024 {
        result([[
          "name": "pasted-image.png",
          "bytes": FlutterStandardTypedData(bytes: png),
          "mediaType": "image/png",
        ]])
        return
      }
      result([])
    }
  }

}

// Scoped file-keychain adapter ported from CrispCloud 4ee4eef5.

struct CustomKeychainStoreError: LocalizedError {
  let code: String
  let message: String
  let status: OSStatus?

  var errorDescription: String? { message }
}

/// Accesses one explicitly selected file-based keychain. It never changes the
/// user's default keychain or search list, and never retries in another store.
final class CustomKeychainStore {
  // File-based keychains do not use data-protection access-group isolation.
  // Never claim or delete the generic service shared by other Flutter apps.
  // Experimental items written there by PR26 are deliberately left untouched.
  static let service = "com.crispoffice.credentials.v1"
  static let bookmarksPreference = "com.crispoffice.custom-keychain-bookmarks.v1"

  private let defaults: UserDefaults
  private let requestUnlock: (SecKeychain) -> OSStatus

  init(defaults: UserDefaults = .standard,
       requestUnlock: @escaping (SecKeychain) -> OSStatus = {
         SecKeychainUnlock($0, 0, nil, false)
       }) {
    self.defaults = defaults
    self.requestUnlock = requestUnlock
  }

  static func fileURL(for path: String) throws -> URL {
    let expanded = (path as NSString).expandingTildeInPath
    guard !expanded.isEmpty, expanded.hasPrefix("/"), !expanded.contains("\0") else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_path",
        message: "Choose an absolute path to a keychain file.", status: nil)
    }
    return URL(fileURLWithPath: expanded).standardizedFileURL
  }

  /// Discovery never selects a keychain or grants sandbox access. A path from
  /// this list must still pass the same scoped initialization as a manual path.
  func listKeychains() throws -> [[String: String]] {
    var searchList: CFArray?
    let status = SecKeychainCopySearchList(&searchList)
    guard status == errSecSuccess else { throw securityError(status, operation: "list") }
    guard let keychains = searchList as? [SecKeychain] else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_unavailable", message: "Could not list keychain files.", status: nil)
    }
    var paths = Set<String>()
    for keychain in keychains { paths.insert(try keychainURL(keychain).path) }
    let manager = FileManager.default
    let directories = [
      manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains"),
      URL(fileURLWithPath: "/Library/Keychains", isDirectory: true),
    ]
    for directory in directories {
      // Sandboxed apps may not enumerate these folders. Browse remains
      // available and grants access only to the file explicitly selected.
      guard let entries = try? manager.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
      for entry in entries where Self.isKeychainFilename(entry.lastPathComponent) {
        if (try? entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
          paths.insert(entry.path)
        }
      }
    }
    return paths.sorted().map { path in
      let name = URL(fileURLWithPath: path).lastPathComponent
      let label = name.hasSuffix(".keychain-db") ? String(name.dropLast(12))
        : (name.hasSuffix(".keychain") ? String(name.dropLast(9)) : name)
      return ["path": path, "label": label]
    }
  }

  private static func isKeychainFilename(_ name: String) -> Bool {
    let lower = name.lowercased()
    return lower.hasSuffix(".keychain") || lower.hasSuffix(".keychain-db")
  }

  private func keychainURL(_ keychain: SecKeychain) throws -> URL {
    var length: UInt32 = 4096
    var buffer = [CChar](repeating: 0, count: Int(length))
    let status = SecKeychainGetPath(keychain, &length, &buffer)
    guard status == errSecSuccess else { throw securityError(status, operation: "locate") }
    return try Self.fileURL(for: String(cString: buffer))
  }

  private func requireUnoccupied(_ url: URL) throws {
    do {
      _ = try FileManager.default.attributesOfItem(atPath: url.path)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
      (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
      return
    } catch {
      throw CustomKeychainStoreError(
        code: "custom_keychain_access_required",
        message: "The destination could not be checked. Choose an accessible folder.", status: nil)
    }
    // attributesOfItem also detects symlinks, including dangling symlinks.
    throw CustomKeychainStoreError(
      code: "custom_keychain_exists",
      message: "A file already exists at this keychain destination. Choose another name.", status: nil)
  }

  /// Creates a new private file keychain without replacing an existing file,
  /// changing the user's default/search list, or selecting an app backend.
  /// The caller retains a bookmark after creation when using a save panel.
  func create(path: String, password: String) throws -> String {
    let requested = try Self.fileURL(for: path)
    guard Self.isKeychainFilename(requested.lastPathComponent) else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_path",
        message: "Use a .keychain or .keychain-db filename.", status: nil)
    }
    let resolved = requested.resolvingSymlinksInPath()
    let lowerPath = resolved.path.lowercased()
    // Apple's file-keychain implementation treats login/System specially and
    // may update user preferences when creating them. Only private names are
    // accepted here; a symlinked parent cannot bypass this check.
    guard !lowerPath.contains("/login.keychain"),
          !lowerPath.contains("/system.keychain") else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_path",
        message: "Choose a private keychain name, not login or System.", status: nil)
    }
    guard !password.isEmpty, password.utf8.count <= Int(UInt32.max) else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_password",
        message: "Enter a password for the new keychain.", status: nil)
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(
      atPath: requested.deletingLastPathComponent().path, isDirectory: &isDirectory),
      isDirectory.boolValue else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_path",
        message: "Choose an existing, accessible folder for the keychain.", status: nil)
    }
    let accessing = requested.startAccessingSecurityScopedResource()
    defer { if accessing { requested.stopAccessingSecurityScopedResource() } }
    try requireUnoccupied(requested)
    // macOS can map .keychain to its upgraded .keychain-db counterpart.
    // Refuse both spellings so creation cannot reset or shadow an old store.
    let counterpart = requested.path.lowercased().hasSuffix("-db")
      ? String(requested.path.dropLast(3)) : requested.path + "-db"
    try requireUnoccupied(URL(fileURLWithPath: counterpart))

    let bytes = Array(password.utf8)
    var created: SecKeychain?
    let status = requested.path.withCString { fileName in
      bytes.withUnsafeBytes { buffer in
        SecKeychainCreate(fileName, UInt32(bytes.count), buffer.baseAddress, false, nil, &created)
      }
    }
    guard status == errSecSuccess, let created else {
      throw securityError(status, operation: "create")
    }
    // After creation, never delete the new file as error recovery: the user
    // may already be accessing it from another application. Report failures.
    let unlocked = bytes.withUnsafeBytes { buffer in
      SecKeychainUnlock(created, UInt32(bytes.count), buffer.baseAddress, true)
    }
    guard unlocked == errSecSuccess else { throw securityError(unlocked, operation: "unlock") }
    _ = try updateLockSettings(created, lockOnSleep: false,
                               lockAfterInactivity: false, idleSeconds: 900)
    try probe(created)
    return try keychainURL(created).path
  }

  /// Browse grants access only. The Dart settings dialog saves the selected
  /// backend/path separately, after the user confirms their choice.
  func rememberAccess(to url: URL) throws {
    try rememberAccess(to: url, selectionKey: url.standardizedFileURL.path)
  }

  /// A recovery picker may repair access only to the configured existing file.
  /// Canonical paths must match and both file/volume identities must be readable
  /// and equal. A moved or missing original is not permission to select another
  /// store whose App Lock policy may differ.
  static func restoredSelectionKey(configuredPath: String, selectedURL: URL) throws -> String {
    let configured = try fileURL(for: configuredPath)
    let unavailable = CustomKeychainStoreError(
      code: "custom_keychain_restore_unavailable",
      message: "Could not verify the original keychain file. Restore it to its original location and choose it again.",
      status: nil)
    guard selectedURL.isFileURL else { throw unavailable }
    let expected = configured.resolvingSymlinksInPath()
    let selected = selectedURL.standardizedFileURL.resolvingSymlinksInPath()
    guard expected.path == selected.path else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_different_file",
        message: "Choose the originally selected keychain file. A different file cannot restore access to this profile.",
        status: nil)
    }
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .fileResourceIdentifierKey, .volumeIdentifierKey,
    ]
    do {
      let originalValues = try expected.resourceValues(forKeys: keys)
      let selectedValues = try selected.resourceValues(forKeys: keys)
      guard originalValues.isRegularFile == true, selectedValues.isRegularFile == true,
            let originalFile = originalValues.fileResourceIdentifier as? NSObject,
            let selectedFile = selectedValues.fileResourceIdentifier as? NSObject,
            let originalVolume = originalValues.volumeIdentifier as? NSObject,
            let selectedVolume = selectedValues.volumeIdentifier as? NSObject,
            originalFile.isEqual(selectedFile), originalVolume.isEqual(selectedVolume) else {
        throw unavailable
      }
    } catch {
      // Filesystem paths, bookmark contents and underlying OS errors do not
      // belong in the recovery UI or diagnostic logs.
      throw unavailable
    }
    return configured.path
  }

  func restoreAccess(configuredPath: String, selectedURL: URL) throws {
    let selectionKey = try Self.restoredSelectionKey(
      configuredPath: configuredPath, selectedURL: selectedURL)
    // Preserve the original selection key even for a canonical path alias.
    // Validation precedes both bookmark creation and preference mutation.
    try rememberAccess(to: selectedURL, selectionKey: selectionKey)
  }

  private func rememberAccess(to url: URL, selectionKey: String) throws {
    guard url.isFileURL else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_path",
        message: "Choose a local keychain file.", status: nil)
    }
    let selected = url.standardizedFileURL
    do {
      let bookmark = try selected.bookmarkData(
        options: .withSecurityScope, includingResourceValuesForKeys: nil,
        relativeTo: nil)
      var bookmarks = defaults.dictionary(forKey: Self.bookmarksPreference) ?? [:]
      bookmarks[selectionKey] = bookmark
      defaults.set(bookmarks, forKey: Self.bookmarksPreference)
    } catch {
      throw CustomKeychainStoreError(
        code: "custom_keychain_access_required",
        message: "Could not retain access to this keychain. Choose it again using Browse.",
        status: nil)
    }
  }

  private func accessibleURL(for path: String) throws -> URL {
    let requested = try Self.fileURL(for: path)
    let bookmarks = defaults.dictionary(forKey: Self.bookmarksPreference) ?? [:]
    guard let stored = bookmarks[requested.path] else {
      // A manually entered path may already be readable, including files in
      // the app container. Test the actual file grant without reading data.
      do {
        let handle = try FileHandle(forReadingFrom: requested)
        try handle.close()
      } catch {
        throw CustomKeychainStoreError(
          code: "custom_keychain_access_required",
          message: "Restore access to the selected keychain file.",
          status: nil)
      }
      return requested
    }
    guard let bookmark = stored as? Data else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_access_required",
        message: "The saved keychain access is invalid. Choose the file again using Browse.",
        status: nil)
    }
    do {
      var stale = false
      let resolved = try URL(
        resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
        relativeTo: nil, bookmarkDataIsStale: &stale)
      guard resolved.isFileURL else {
        throw CustomKeychainStoreError(
          code: "custom_keychain_access_required",
          message: "Choose the keychain file again using Browse.", status: nil)
      }
      // Keep the stored selection key unchanged when a bookmark follows a
      // moved file. The resolved URL represents the file the user selected.
      if stale {
        let accessing = resolved.startAccessingSecurityScopedResource()
        defer { if accessing { resolved.stopAccessingSecurityScopedResource() } }
        let refreshed = try resolved.bookmarkData(
          options: .withSecurityScope, includingResourceValuesForKeys: nil,
          relativeTo: nil)
        var updated = bookmarks
        updated[requested.path] = refreshed
        defaults.set(updated, forKey: Self.bookmarksPreference)
      }
      return resolved
    } catch {
      throw CustomKeychainStoreError(
        code: "custom_keychain_access_required",
        message: "The saved keychain access is unavailable. Choose the file again using Browse.",
        status: nil)
    }
  }

  /// Uses Security.framework's own password dialog. No password enters Dart,
  /// preferences or logs, and the selected file/bookmark is never replaced.
  func unlock(path: String) throws {
    try withKeychain(path: path, unlockIfNeeded: true) { _ in () }
  }

  private func withKeychain<T>(path: String, unlockIfNeeded: Bool = false,
                              operation: (SecKeychain) throws -> T) throws -> T {
    let url = try accessibleURL(for: path)
    let accessing = url.startAccessingSecurityScopedResource()
    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
    var keychain: SecKeychain?
    let opened = url.path.withCString { SecKeychainOpen($0, &keychain) }
    guard opened == errSecSuccess, let keychain else {
      throw securityError(opened, operation: "open")
    }
    // SecKeychainOpen can return a reference before accessing the file. Force
    // validation, and reject a locked keychain before issuing any item query.
    var state: SecKeychainStatus = 0
    let checked = SecKeychainGetStatus(keychain, &state)
    guard checked == errSecSuccess else { throw securityError(checked, operation: "open") }
    if state & SecKeychainStatus(kSecUnlockStateStatus) == 0 && unlockIfNeeded {
      let unlocked = requestUnlock(keychain)
      guard unlocked == errSecSuccess else {
        let cancelled = unlocked == errSecUserCanceled
        let reason = SecCopyErrorMessageString(unlocked, nil) as String? ?? "Unknown security error"
        throw CustomKeychainStoreError(
          code: cancelled ? "custom_keychain_unlock_cancelled" : "custom_keychain_unlock_failed",
          message: "Could not unlock the selected keychain: \(reason). The saved file-access grant is unchanged.",
          status: unlocked)
      }
      let rechecked = SecKeychainGetStatus(keychain, &state)
      guard rechecked == errSecSuccess else { throw securityError(rechecked, operation: "check unlock state of") }
    }
    guard state & SecKeychainStatus(kSecUnlockStateStatus) != 0 else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_locked",
        message: "macOS locked the selected keychain. Retry to request its system unlock dialog. The saved file-access grant is unchanged.",
        status: errSecInteractionNotAllowed)
    }
    return try operation(keychain)
  }

  private func securityError(_ status: OSStatus, operation: String) -> CustomKeychainStoreError {
    let reason = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown security error"
    return CustomKeychainStoreError(
      code: "custom_keychain_unavailable",
      message: "Could not \(operation) the selected keychain: \(reason).",
      status: status)
  }

  private func query(_ keychain: SecKeychain, key: String? = nil) -> [CFString: Any] {
    var attributes: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: Self.service,
      kSecMatchSearchList: [keychain] as CFArray,
    ]
    if let key { attributes[kSecAttrAccount] = key }
    return attributes
  }

  private func validateKey(_ key: String) throws {
    guard !key.isEmpty else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_key", message: "A credential key is required.", status: nil)
    }
  }

  func initialize(path: String, probeWrites: Bool = true) throws {
    try withKeychain(path: path) { keychain in
      if probeWrites { try probe(keychain) }
    }
  }

  /// macOS persists these settings on the selected keychain, for every app
  /// using that file. Reading them never unlocks a keychain or changes policy.
  func readLockSettings(path: String) throws -> [String: Any] {
    try withKeychain(path: path) { try lockSettings($0) }
  }

  func writeLockSettings(path: String, lockOnSleep: Bool,
                         lockAfterInactivity: Bool, idleSeconds: Int) throws -> [String: Any] {
    guard (1...86400).contains(idleSeconds) else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_settings",
        message: "Choose an inactivity timeout between one second and one day.", status: nil)
    }
    return try withKeychain(path: path) {
      try updateLockSettings($0, lockOnSleep: lockOnSleep,
                             lockAfterInactivity: lockAfterInactivity, idleSeconds: idleSeconds)
    }
  }

  private func updateLockSettings(_ keychain: SecKeychain, lockOnSleep: Bool,
                                  lockAfterInactivity: Bool, idleSeconds: Int) throws -> [String: Any] {
    var settings = SecKeychainSettings(version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1),
                                       lockOnSleep: DarwinBoolean(lockOnSleep),
                                       useLockInterval: DarwinBoolean(lockAfterInactivity),
                                       lockInterval: lockAfterInactivity ? UInt32(idleSeconds) : UInt32(Int32.max))
    let status = SecKeychainSetSettings(keychain, &settings)
    guard status == errSecSuccess else { throw securityError(status, operation: "update lock settings of") }
    return try lockSettings(keychain)
  }

  private func lockSettings(_ keychain: SecKeychain) throws -> [String: Any] {
    var settings = SecKeychainSettings(version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1),
                                       lockOnSleep: false, useLockInterval: false, lockInterval: 900)
    let status = SecKeychainCopySettings(keychain, &settings)
    guard status == errSecSuccess else { throw securityError(status, operation: "read lock settings of") }
    return ["lockOnSleep": settings.lockOnSleep.boolValue,
            // SecKeychainCopySettings does not populate useLockInterval. macOS
            // stores INT_MAX for no timeout (Apple Security/SecKeychain.cpp).
            "lockAfterInactivity": settings.lockInterval != UInt32(Int32.max),
            "idleSeconds": Int(settings.lockInterval)]
  }

  private func probe(_ keychain: SecKeychain) throws {
    let key = "__crispcloud_custom_keychain_probe__\(UUID().uuidString)"
    let value = UUID().uuidString
    try write(keychain, key: key, value: value)
    do {
      guard try read(keychain, key: key) == value else {
        throw CustomKeychainStoreError(
          code: "custom_keychain_probe_failed",
          message: "The selected keychain did not return the value it stored.", status: nil)
      }
    } catch {
      try? delete(keychain, key: key)
      throw error
    }
    try delete(keychain, key: key)
  }

  func read(path: String, key: String) throws -> String? {
    try validateKey(key)
    return try withKeychain(path: path) { try read($0, key: key) }
  }

  private func read(_ keychain: SecKeychain, key: String) throws -> String? {
    var attributes = query(keychain, key: key)
    attributes[kSecReturnData] = true
    attributes[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(attributes as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw securityError(status, operation: "read") }
    guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
      throw CustomKeychainStoreError(
        code: "custom_keychain_invalid_data",
        message: "The selected keychain contains an unreadable credential.", status: nil)
    }
    return value
  }

  func containsKey(path: String, key: String) throws -> Bool {
    try validateKey(key)
    return try withKeychain(path: path) { keychain in
      var attributes = query(keychain, key: key)
      attributes[kSecMatchLimit] = kSecMatchLimitOne
      let status = SecItemCopyMatching(attributes as CFDictionary, nil)
      if status == errSecItemNotFound { return false }
      guard status == errSecSuccess else { throw securityError(status, operation: "read") }
      return true
    }
  }

  func write(path: String, key: String, value: String) throws {
    try validateKey(key)
    try withKeychain(path: path) { try write($0, key: key, value: value) }
  }

  private func write(_ keychain: SecKeychain, key: String, value: String) throws {
    let attributes = query(keychain, key: key)
    let updated: [CFString: Any] = [kSecValueData: Data(value.utf8)]
    var status = SecItemUpdate(attributes as CFDictionary, updated as CFDictionary)
    if status == errSecItemNotFound {
      // Search attributes must not be reused as insertion attributes. Explicit
      // kSecUseKeychain is what keeps new items out of the user's default.
      let added: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: Self.service,
        kSecAttrAccount: key,
        kSecValueData: Data(value.utf8),
        kSecUseKeychain: keychain,
      ]
      status = SecItemAdd(added as CFDictionary, nil)
      if status == errSecDuplicateItem {
        status = SecItemUpdate(attributes as CFDictionary, updated as CFDictionary)
      }
    }
    guard status == errSecSuccess else { throw securityError(status, operation: "write to") }
  }

  func delete(path: String, key: String) throws {
    try validateKey(key)
    try withKeychain(path: path) { try delete($0, key: key) }
  }

  private func delete(_ keychain: SecKeychain, key: String?) throws {
    var attributes = query(keychain, key: key)
    // File-based keychains default to one match even for SecItemDelete.
    // Explicitly remove every app-owned item for a service-wide deletion.
    attributes[kSecMatchLimit] = key == nil ? kSecMatchLimitAll : kSecMatchLimitOne
    let status = SecItemDelete(attributes as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw securityError(status, operation: "delete from")
    }
  }

  func deleteAll(path: String) throws {
    try withKeychain(path: path) { try delete($0, key: nil) }
  }

  func readAll(path: String) throws -> [String: String] {
    try withKeychain(path: path) { keychain in
      var attributes = query(keychain)
      // File-based password keychains reject ReturnData with MatchLimitAll.
      // Enumerate only account attributes, then read each password separately
      // through the same explicitly scoped keychain and service query.
      attributes[kSecReturnAttributes] = true
      attributes[kSecMatchLimit] = kSecMatchLimitAll
      var items: CFTypeRef?
      let status = SecItemCopyMatching(attributes as CFDictionary, &items)
      if status == errSecItemNotFound { return [:] }
      guard status == errSecSuccess else { throw securityError(status, operation: "read") }
      guard let records = items as? [[String: Any]] else {
        throw CustomKeychainStoreError(
          code: "custom_keychain_invalid_data",
          message: "The selected keychain returned unreadable credentials.", status: nil)
      }
      var values: [String: String] = [:]
      for record in records {
        guard let key = record[kSecAttrAccount as String] as? String,
              !key.isEmpty, values[key] == nil else {
          throw CustomKeychainStoreError(
            code: "custom_keychain_invalid_data",
            message: "The selected keychain contains an unreadable credential.", status: nil)
        }
        guard let value = try read(keychain, key: key) else {
          // A concurrent deletion must not turn a failed enumeration into a
          // successful partial result that looks like a complete credential set.
          throw securityError(errSecItemNotFound, operation: "read")
        }
        values[key] = value
      }
      return values
    }
  }
}


// Only legacy file keychains need the process's interaction flag. Restore it
// before returning to AppKit. Data Protection queries use their own LAContext.
private func withLegacyKeychainInteraction<T>(
  allowed: Bool, operation: () throws -> T
) throws -> T {
  if allowed { return try operation() }
  var previous: DarwinBoolean = false
  let read = SecKeychainGetUserInteractionAllowed(&previous)
  guard read == errSecSuccess else { throw quietKeychainError(read) }
  let changed = SecKeychainSetUserInteractionAllowed(false)
  guard changed == errSecSuccess else { throw quietKeychainError(changed) }
  defer { _ = SecKeychainSetUserInteractionAllowed(previous.boolValue) }
  return try operation()
}

private func quietKeychainError(_ status: OSStatus) -> CustomKeychainStoreError {
  CustomKeychainStoreError(
    code: "quiet_keychain_unavailable",
    message: "The saved credential is unavailable without an explicit unlock.",
    status: status)
}

private func readSystemKeychainQuietly(
  key: String, dataProtection: Bool, probe: Bool
) throws -> String? {
  let context = LAContext()
  context.interactionNotAllowed = true
  // Match flutter_secure_storage's existing macOS item namespace.
  let query: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword,
    kSecAttrAccount: key,
    kSecAttrService: "flutter_secure_storage_service",
    kSecAttrAccessible: kSecAttrAccessibleWhenUnlocked,
    kSecAttrSynchronizable: false,
    kSecUseDataProtectionKeychain: dataProtection,
  ]
  return try withLegacyKeychainInteraction(allowed: dataProtection) {
    var attributes = query
    if dataProtection { attributes[kSecUseAuthenticationContext] = context }
    if probe {
      var newItem = attributes
      newItem[kSecValueData] = Data("ok".utf8)
      let added = SecItemAdd(newItem as CFDictionary, nil)
      guard added == errSecSuccess else { throw quietKeychainError(added) }
      let removed = SecItemDelete(attributes as CFDictionary)
      guard removed == errSecSuccess else { throw quietKeychainError(removed) }
      return nil
    }
    attributes[kSecReturnData] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(attributes as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw quietKeychainError(status) }
    guard let bytes = item as? Data, let value = String(data: bytes, encoding: .utf8) else {
      throw quietKeychainError(errSecDecode)
    }
    return value
  }
}
