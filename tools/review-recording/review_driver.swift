// Line-oriented UI driver for App Review screen recordings.
//
// Reads one JSON object per line on stdin and writes one JSON response per
// line on stdout. It uses the macOS Accessibility API (window placement) and
// Quartz event taps (mouse, keyboard, scroll). Build with:
//
//   swiftc -O tools/review-recording/review_driver.swift -o <cache>/review-driver

import AppKit
import ApplicationServices
import Darwin
import Foundation

let eventSource = CGEventSource(stateID: .hidSystemState)

func reply(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

func fail(_ message: String) -> [String: Any] {
    ["ok": false, "error": message]
}

func runningApp(_ bundle: String) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        .first { !$0.isTerminated }
}

func axWindow(_ pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute, kAXWindowsAttribute] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
              let value else { continue }
        if let window = value as! AXUIElement? {
            return window
        }
        if let windows = value as? [AXUIElement], let first = windows.first {
            return first
        }
    }
    return nil
}

func windowBounds(_ window: AXUIElement) -> [String: Double]? {
    var positionValue: CFTypeRef?
    var sizeValue: CFTypeRef?
    guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
          AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
          let positionValue, let sizeValue else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
          AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
    return ["x": point.x, "y": point.y, "w": size.width, "h": size.height]
}

func windowTitle(_ window: AXUIElement) -> String {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success,
          let title = value as? String else { return "" }
    return title
}

func setWindowBounds(_ window: AXUIElement, x: Double, y: Double, w: Double, h: Double) -> Bool {
    var size = CGSize(width: w, height: h)
    var point = CGPoint(x: x, y: y)
    guard let sizeValue = AXValueCreate(.cgSize, &size),
          let pointValue = AXValueCreate(.cgPoint, &point) else { return false }
    let sizeResult = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
    let pointResult = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pointValue)
    return sizeResult == .success && pointResult == .success
}

func normalizeKey(_ raw: String) -> String {
    let lowered = raw.lowercased()
    switch lowered {
    case "enter": return "return"
    case "esc": return "escape"
    case "backspace": return "delete"
    case "del": return "forwarddelete"
    case "arrowleft": return "left"
    case "arrowright": return "right"
    case "arrowup": return "up"
    case "arrowdown": return "down"
    default: return lowered
    }
}

let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
    "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
    "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22,
    "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
    "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
    "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43,
    "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49,
    "`": 50, "delete": 51, "escape": 53, "forwarddelete": 117,
    "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
    "left": 123, "right": 124, "down": 125, "up": 126,
    "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
    "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103,
    "f12": 111, "f13": 105, "f14": 107, "f15": 113,
]

func modifierFlags(_ mods: [String]) -> CGEventFlags {
    var flags: CGEventFlags = []
    for mod in mods.map({ $0.lowercased() }) {
        switch mod {
        case "cmd", "command": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "alt", "option", "opt": flags.insert(.maskAlternate)
        case "ctrl", "control": flags.insert(.maskControl)
        case "fn": flags.insert(.maskSecondaryFn)
        case "capslock": flags.insert(.maskAlphaShift)
        default: break
        }
    }
    return flags
}

func activateApp(_ app: NSRunningApplication) {
    // Do not touch NSApp in this command-line tool; it is nil and traps.
    // NSRunningApplication.activate is cooperative on current macOS and can
    // be declined when another app is frontmost, so also set AXFrontmost and
    // raise the accessible window directly.
    let axApp = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    app.activate(options: [.activateAllWindows])
    if let window = axWindow(app.processIdentifier) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
}

func postKey(_ key: String, mods: [String]) -> Bool {
    let name = normalizeKey(key)
    var flags = modifierFlags(mods)
    if name.count == 1, let original = key.first, original.isUppercase {
        flags.insert(.maskShift)
    }
    guard let code = keyCodes[name] else { return false }
    let down = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: true)
    let up = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: false)
    down?.flags = flags
    up?.flags = flags
    down?.post(tap: .cghidEventTap)
    usleep(25_000)
    up?.post(tap: .cghidEventTap)
    return true
}

func postMouseMove(to point: CGPoint, from start: CGPoint, durationMS: Int) {
    let steps = max(1, min(40, durationMS / 12))
    let duration = max(0, durationMS)
    if duration == 0 || start == point {
        let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved,
                            mouseCursorPosition: point, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
        return
    }
    for index in 1...steps {
        let t = Double(index) / Double(steps)
        // ease-out so the pointer settles visibly on the target
        let eased = 1.0 - pow(1.0 - t, 2.0)
        let current = CGPoint(x: start.x + (point.x - start.x) * eased,
                              y: start.y + (point.y - start.y) * eased)
        let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved,
                            mouseCursorPosition: current, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
        usleep(useconds_t((duration * 1000) / steps))
    }
}

func mouseButton(_ name: String) -> (CGMouseButton, CGEventType, CGEventType) {
    switch name.lowercased() {
    case "right":
        return (.right, .rightMouseDown, .rightMouseUp)
    case "middle":
        return (.center, .otherMouseDown, .otherMouseUp)
    default:
        return (.left, .leftMouseDown, .leftMouseUp)
    }
}

func currentPointer() -> CGPoint {
    CGEvent(source: nil)?.location ?? .zero
}

func parsePoint(_ value: Any?, label: String) -> CGPoint? {
    if let dict = value as? [String: Any],
       let x = (dict["x"] as? NSNumber)?.doubleValue,
       let y = (dict["y"] as? NSNumber)?.doubleValue {
        return CGPoint(x: x, y: y)
    }
    if let array = value as? [Any], array.count == 2,
       let x = (array[0] as? NSNumber)?.doubleValue,
       let y = (array[1] as? NSNumber)?.doubleValue {
        return CGPoint(x: x, y: y)
    }
    return nil
}

func doubleValue(_ value: Any?, _ fallback: Double = 0) -> Double {
    (value as? NSNumber)?.doubleValue ?? fallback
}

func handle(_ request: [String: Any]) -> [String: Any] {
    let op = (request["op"] as? String) ?? ""
    switch op {
    case "ping":
        return ["ok": true, "trusted": AXIsProcessTrusted()]

    case "displays":
        var displays: [[String: Any]] = []
        for (index, screen) in NSScreen.screens.enumerated() {
            let frame = screen.frame
            let visible = screen.visibleFrame
            let topFrameY = frame.height - (frame.origin.y + frame.height)
            let topVisibleY = frame.height - (visible.origin.y + visible.height)
            displays.append([
                "index": index,
                "scale": screen.backingScaleFactor,
                "frame": ["x": frame.origin.x, "y": topFrameY, "w": frame.width, "h": frame.height],
                "visible": ["x": visible.origin.x, "y": topVisibleY, "w": visible.width, "h": visible.height],
            ])
        }
        return ["ok": true, "displays": displays, "trusted": AXIsProcessTrusted()]

    case "appinfo":
        guard let bundle = request["bundle"] as? String else { return fail("bundle is required") }
        guard let app = runningApp(bundle) else { return ["ok": true, "running": false] }
        var result: [String: Any] = [
            "ok": true, "running": true, "pid": app.processIdentifier,
            "active": app.isActive, "hidden": app.isHidden,
        ]
        if let window = axWindow(app.processIdentifier) {
            result["title"] = windowTitle(window)
            if let bounds = windowBounds(window) { result["window"] = bounds }
        }
        return result

    case "window":
        guard let bundle = request["bundle"] as? String else { return fail("bundle is required") }
        guard let app = runningApp(bundle) else { return fail("app is not running: \(bundle)") }
        if request["activate"] as? Bool ?? true {
            activateApp(app)
        }
        guard let window = axWindow(app.processIdentifier) else {
            return fail("no window for \(bundle)")
        }
        if request["raise"] as? Bool ?? true {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        var set = false
        if let x = (request["x"] as? NSNumber)?.doubleValue,
           let y = (request["y"] as? NSNumber)?.doubleValue,
           let w = (request["w"] as? NSNumber)?.doubleValue,
           let h = (request["h"] as? NSNumber)?.doubleValue {
            set = setWindowBounds(window, x: x, y: y, w: w, h: h)
            usleep(250_000)
            if request["raise"] as? Bool ?? true {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
        }
        var result: [String: Any] = [
            "ok": true, "pid": app.processIdentifier, "active": app.isActive,
            "title": windowTitle(window), "set": set,
        ]
        if let bounds = windowBounds(window) { result["window"] = bounds }
        return result

    case "front":
        guard let bundle = request["bundle"] as? String else { return fail("bundle is required") }
        guard let app = runningApp(bundle) else { return fail("app is not running: \(bundle)") }
        activateApp(app)
        if let window = axWindow(app.processIdentifier) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        usleep(150_000)
        var result: [String: Any] = [
            "ok": true, "pid": app.processIdentifier, "active": app.isActive,
        ]
        if let window = axWindow(app.processIdentifier), let bounds = windowBounds(window) {
            result["window"] = bounds
        }
        return result

    case "hide":
        guard let bundle = request["bundle"] as? String else { return fail("bundle is required") }
        guard let app = runningApp(bundle) else { return fail("app is not running: \(bundle)") }
        return ["ok": app.hide(), "pid": app.processIdentifier]

    case "quitapp":
        guard let bundle = request["bundle"] as? String else { return fail("bundle is required") }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            .filter { !$0.isTerminated }
        let force = request["force"] as? Bool ?? false
        for app in apps {
            if force {
                Darwin.kill(app.processIdentifier, SIGKILL)
            } else {
                app.terminate()
            }
        }
        let deadline = Date().addingTimeInterval(doubleValue(request["timeout_ms"], 4000) / 1000.0)
        while Date() < deadline {
            if apps.allSatisfy({ $0.isTerminated }) || apps.allSatisfy({ Darwin.kill($0.processIdentifier, 0) != 0 }) {
                break
            }
            usleep(100_000)
        }
        let stillRunning = apps.filter { $0.isTerminated == false && Darwin.kill($0.processIdentifier, 0) == 0 }.count
        return ["ok": stillRunning == 0, "remaining": stillRunning]

    case "move":
        guard let point = parsePoint(request["to"] ?? request["at"], label: "to") else {
            return fail("to or at point is required")
        }
        postMouseMove(to: point, from: currentPointer(), durationMS: Int(doubleValue(request["ms"], 180)))
        return ["ok": true, "at": [point.x, point.y]]

    case "click", "doubleclick", "rightclick":
        let point: CGPoint
        if let explicit = parsePoint(request["at"] ?? request["to"], label: "at") {
            point = explicit
        } else {
            point = currentPointer()
        }
        let count = op == "doubleclick" ? 2 : max(1, Int(doubleValue(request["count"], 1)))
        let mods = (request["mods"] as? [String]) ?? []
        let flags = modifierFlags(mods)
        let (button, downType, upType) = mouseButton((request["button"] as? String) ?? (op == "rightclick" ? "right" : "left"))
        let moveMS = Int(doubleValue(request["move_ms"], 200))
        postMouseMove(to: point, from: currentPointer(), durationMS: moveMS)
        if moveMS > 0 { usleep(60_000) }
        for clickIndex in 1...count {
            let down = CGEvent(mouseEventSource: eventSource, mouseType: downType,
                               mouseCursorPosition: point, mouseButton: button)
            let up = CGEvent(mouseEventSource: eventSource, mouseType: upType,
                             mouseCursorPosition: point, mouseButton: button)
            down?.flags = flags
            up?.flags = flags
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            down?.post(tap: .cghidEventTap)
            usleep(useconds_t(doubleValue(request["hold_ms"], 45) * 1000))
            up?.post(tap: .cghidEventTap)
            if clickIndex < count { usleep(80_000) }
        }
        return ["ok": true, "at": [point.x, point.y], "count": count]

    case "drag":
        guard let from = parsePoint(request["from"], label: "from"),
              let to = parsePoint(request["to"], label: "to") else {
            return fail("from and to points are required")
        }
        let durationMS = max(1, Int(doubleValue(request["ms"], 500)))
        let flags = modifierFlags((request["mods"] as? [String]) ?? [])
        let startMoveMS = Int(doubleValue(request["move_ms"], 180))
        postMouseMove(to: from, from: currentPointer(), durationMS: startMoveMS)
        if startMoveMS > 0 { usleep(60_000) }
        let down = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown,
                           mouseCursorPosition: from, mouseButton: .left)
        down?.flags = flags
        down?.post(tap: .cghidEventTap)
        usleep(70_000)
        let steps = max(8, durationMS / 16)
        for index in 1...steps {
            let t = Double(index) / Double(steps)
            let point = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            let dragged = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDragged,
                                  mouseCursorPosition: point, mouseButton: .left)
            dragged?.flags = flags
            dragged?.post(tap: .cghidEventTap)
            usleep(useconds_t((durationMS * 1000) / steps))
        }
        usleep(60_000)
        let up = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp,
                         mouseCursorPosition: to, mouseButton: .left)
        up?.flags = flags
        up?.post(tap: .cghidEventTap)
        return ["ok": true, "from": [from.x, from.y], "to": [to.x, to.y]]

    case "scroll":
        let point = parsePoint(request["at"], label: "at") ?? currentPointer()
        if let explicit = parsePoint(request["at"], label: "at") {
            postMouseMove(to: point, from: currentPointer(), durationMS: 120)
        }
        let dx = Int32(doubleValue(request["dx"], 0))
        let dy = Int32(doubleValue(request["dy"], 0))
        let durationMS = max(1, Int(doubleValue(request["ms"], 350)))
        let steps = max(1, durationMS / 20)
        let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved,
                            mouseCursorPosition: point, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
        usleep(40_000)
        for index in 1...steps {
            let remainingFraction = Double(steps - index + 1) / Double(steps)
            let previousFraction = Double(steps - index + 2) / Double(steps)
            let stepX = Int32(Double(dx) * (remainingFraction - previousFraction))
            let stepY = Int32(Double(dy) * (remainingFraction - previousFraction))
            if let wheel = CGEvent(scrollWheelEvent2Source: eventSource, units: .pixel,
                                   wheelCount: 2, wheel1: stepY, wheel2: stepX, wheel3: 0) {
                wheel.location = point
                wheel.post(tap: .cghidEventTap)
            }
            usleep(useconds_t((durationMS * 1000) / steps))
        }
        return ["ok": true, "at": [point.x, point.y], "dx": dx, "dy": dy]

    case "key":
        guard let key = request["key"] as? String else { return fail("key is required") }
        if !postKey(key, mods: (request["mods"] as? [String]) ?? []) {
            return fail("unknown key: \(key)")
        }
        return ["ok": true, "key": key]

    case "type":
        guard let text = request["text"] as? String else { return fail("text is required") }
        let delayUS = useconds_t(max(0, doubleValue(request["delay_ms"], 28)) * 1000)
        for character in text {
            let units = Array(String(character).utf16)
            let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true)
            let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false)
            units.withUnsafeBufferPointer { buffer in
                down?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
                up?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
            }
            down?.post(tap: .cghidEventTap)
            usleep(8_000)
            up?.post(tap: .cghidEventTap)
            if delayUS > 0 { usleep(delayUS) }
        }
        return ["ok": true, "characters": text.count]

    case "paste":
        guard let text = request["text"] as? String else { return fail("text is required") }
        let pasteboard = NSPasteboard.general
        let savedItems: [[(NSPasteboard.PasteboardType, Data)]] = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        usleep(60_000)
        _ = postKey("v", mods: ["cmd"])
        let waitMS = Int(doubleValue(request["settle_ms"], 350))
        if waitMS > 0 { usleep(useconds_t(waitMS * 1000)) }
        if text.count > 0 || (request["restore"] as? Bool ?? true) {
            pasteboard.clearContents()
            for itemData in savedItems {
                let item = NSPasteboardItem()
                for (type, data) in itemData { item.setData(data, forType: type) }
                pasteboard.writeObjects([item])
            }
        }
        return ["ok": true, "characters": text.count]

    case "sleep":
        let ms = max(0, Int(doubleValue(request["ms"], 0)))
        usleep(useconds_t(ms * 1000))
        return ["ok": true, "ms": ms]

    default:
        return fail("unknown op: \(op)")
    }
}

while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    guard let data = line.data(using: .utf8),
          let value = try? JSONSerialization.jsonObject(with: data),
          let request = value as? [String: Any] else {
        reply(fail("invalid JSON request"))
        continue
    }
    reply(handle(request))
}
