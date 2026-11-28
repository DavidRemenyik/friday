import AppKit
import ApplicationServices
import FridayUI

final class Computer: @unchecked Sendable {
    static let shared = Computer()

    private let lock = NSLock()
    private var elements: [String: AXUIElement] = [:]
    private var captureFrame = CGDisplayBounds(CGMainDisplayID())
    private var shells: [Process] = []

    static var isTrusted: Bool { AXIsProcessTrusted() }

    func setCaptureFrame(_ frame: CGRect) {
        lock.lock()
        captureFrame = frame
        lock.unlock()
    }

    private func screenPoint(x: Double, y: Double) -> CGPoint {
        lock.lock()
        let frame = captureFrame
        lock.unlock()
        return CGPoint(x: frame.minX + x / 1000 * frame.width, y: frame.minY + y / 1000 * frame.height)
    }

    func openApp(_ name: String) -> JSON {
        let result = run(executable: "/usr/bin/open", arguments: ["-a", name], timeout: 15)
        return result.status == 0 ? ["ok": true] : ["error": result.output]
    }

    func openURL(_ address: String) -> JSON {
        guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
            return ["error": "Could not open \(address)"]
        }
        return ["ok": true]
    }

    private func runningApp(named wanted: String) -> NSRunningApplication? {
        let matches = { (candidate: String?) in candidate?.localizedCaseInsensitiveContains(wanted) == true }
        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && (matches($0.localizedName) || matches($0.bundleURL?.deletingPathExtension().lastPathComponent) || matches($0.bundleIdentifier))
        }
        guard candidates.count > 1 else { return candidates.first }
        return candidates.first { !windows(of: $0).isEmpty } ?? candidates.first
    }

    private func windows(of app: NSRunningApplication) -> [AXUIElement] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return ((attribute(element, kAXWindowsAttribute) as? [AXUIElement]) ?? []).filter {
            [kAXStandardWindowSubrole, kAXDialogSubrole].contains((attribute($0, kAXSubroleAttribute) as? String) ?? "")
        }
    }

    private func focusedApp() -> NSRunningApplication? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &value) == .success,
              let value else { return NSWorkspace.shared.frontmostApplication }
        var pid: pid_t = 0
        AXUIElementGetPid(value as! AXUIElement, &pid)
        return NSRunningApplication(processIdentifier: pid)
    }

    private func bringToFront(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        guard let target = runningApp(named: name) else { return "\(name) is not running; open it first" }
        for attempt in 0..<20 {
            if focusedApp()?.processIdentifier == target.processIdentifier { return nil }
            if attempt == 0, let path = target.bundleURL?.path { _ = run(executable: "/usr/bin/open", arguments: [path], timeout: 10) }
            usleep(100_000)
        }
        return "Could not bring \(name) to the front; \(focusedApp()?.localizedName ?? "another app") has the keyboard"
    }

    private func keyboardResult() -> JSON {
        ["ok": true, "received_by": focusedApp()?.localizedName ?? "unknown"]
    }

    func readUI(app name: String?, find: String?) -> JSON {
        let target = name.flatMap { runningApp(named: $0) } ?? focusedApp()
        guard let target else { return ["error": "No such app is running"] }
        guard Computer.isTrusted else { return ["error": "Accessibility permission is not granted to Friday"] }

        let application = AXUIElementCreateApplication(target.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 2)
        let windows = (attribute(application, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        let focused = attribute(application, kAXFocusedWindowAttribute).map { $0 as! AXUIElement }
        guard let root = focused ?? windows.first else {
            return ["app": target.localizedName ?? "", "ui": "(no open window)"]
        }

        let needle = find?.lowercased()
        var found: [String: AXUIElement] = [:]
        var lines: [String] = []
        var characters = 0
        var notShown = 0
        var visited = 0

        func emit(_ line: String) {
            lines.append(line)
            characters += line.count + 1
        }

        func walk(_ element: AXUIElement, depth: Int, level: Int) {
            guard visited < 3000, depth < 60 else { return }
            visited += 1
            let role = (attribute(element, kAXRoleAttribute) as? String) ?? ""
            let title = Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? "")
            let description = Computer.oneLine((attribute(element, kAXDescriptionAttribute) as? String) ?? "")
            let rawValue = attribute(element, kAXValueAttribute)
            let value = Computer.oneLine((rawValue as? String) ?? (rawValue as? NSNumber)?.stringValue ?? "")
            let label = Computer.label(title: title, description: description)
            var childLevel = level
            if Computer.interactiveRoles.contains(role) || (role == "AXStaticText" && !value.isEmpty) || !label.isEmpty {
                childLevel = level + 1
                let matches = needle.map { label.lowercased().contains($0) || value.lowercased().contains($0) } ?? true
                if matches && characters < Computer.readLimit {
                    let reference = "e\(found.count + 1)"
                    found[reference] = element
                    var line = "\(String(repeating: " ", count: min(level, 6)))\(reference) \(role.replacingOccurrences(of: "AX", with: ""))"
                    if !label.isEmpty { line += " \"\(label.prefix(70))\"" }
                    if !value.isEmpty && value != label { line += " value=\"\(value.prefix(90))\"" }
                    emit(line)
                } else if matches {
                    notShown += 1
                }
            }
            let children = (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            for (child, skipped) in collapse(children, searching: needle != nil) {
                if let child { walk(child, depth: depth + 1, level: childLevel) }
                if skipped > 0 {
                    emit("\(String(repeating: " ", count: min(childLevel, 6)))… \(skipped) more like these; read_ui with find to search them")
                }
            }
        }

        func collapse(_ children: [AXUIElement], searching: Bool) -> [(AXUIElement?, Int)] {
            guard !searching, children.count > Computer.runLimit else { return children.map { ($0, 0) } }
            let roles = children.map { (attribute($0, kAXRoleAttribute) as? String) ?? "" }
            var counts: [String: Int] = [:]
            roles.forEach { counts[$0, default: 0] += 1 }
            var result: [(AXUIElement?, Int)] = []
            var seen: [String: Int] = [:]
            var skipped: [String: Int] = [:]
            for (index, child) in children.enumerated() {
                let role = roles[index]
                seen[role, default: 0] += 1
                let selected = (attribute(child, kAXValueAttribute) as? NSNumber)?.intValue == 1
                    || (attribute(child, kAXSelectedAttribute) as? Bool) == true
                if counts[role, default: 0] <= Computer.runLimit || seen[role, default: 0] <= Computer.runKeep || selected {
                    result.append((child, 0))
                } else {
                    skipped[role, default: 0] += 1
                }
                if seen[role] == counts[role], let count = skipped[role], count > 0 {
                    result.append((nil, count))
                }
            }
            return result
        }

        walk(root, depth: 0, level: 0)
        if notShown > 0 {
            lines.append("(\(notShown) more not shown; call read_ui with find to narrow)")
        }
        if lines.isEmpty, let needle {
            lines.append("(nothing matches \"\(needle)\")")
        }

        lock.lock()
        elements = found
        lock.unlock()
        var result: JSON = [
            "app": target.localizedName ?? "",
            "window": (attribute(root, kAXTitleAttribute) as? String) ?? "",
            "ui": lines.joined(separator: "\n"),
        ]
        let large = (attribute(root, kAXSizeAttribute)).map { value -> Bool in
            var size = CGSize.zero
            AXValueGetValue(value as! AXValue, .cgSize, &size)
            return size.width * size.height > 300_000
        } ?? false
        if found.isEmpty || (large && found.count < 15) {
            result["note"] = "This app shows little to accessibility. If what you need is not listed, it is hidden from read_ui: work from the screen image, click only what you can see in it, and look at the result before the next step."
        }
        return result
    }

    private static let readLimit = 6000
    private static let runLimit = 12
    private static let runKeep = 5

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func label(title: String, description: String) -> String {
        if title.isEmpty || description.contains(title) { return description }
        if description.isEmpty || title.contains(description) { return title }
        return "\(title) / \(description)"
    }

    func pressElement(_ reference: String) -> JSON {
        guard let element = element(reference) else { return Computer.staleReference }
        if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success { return ["ok": true] }
        guard let center = center(of: element) else { return ["error": "Element cannot be pressed"] }
        click(at: center, right: false, double: false)
        return ["ok": true, "method": "click"]
    }

    func setText(_ reference: String, text: String) -> JSON {
        guard let element = element(reference) else { return Computer.staleReference }
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let status = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString)
        return status == .success ? ["ok": true] : ["error": "Element does not accept text; use type_text instead"]
    }

    func click(x: Double, y: Double, right: Bool, double: Bool) -> JSON {
        let point = screenPoint(x: x, y: y)
        let target = describeElement(at: point)
        click(at: point, right: right, double: double)
        return ["ok": true, "clicked": target, "at_screen": Screen.number(of: point) ?? 1]
    }

    func scroll(x: Double, y: Double, pages: Double, to edge: String, horizontal: Bool) -> JSON {
        let source = CGEventSource(stateID: .hidSystemState)
        let point = screenPoint(x: x, y: y)
        glide(to: point, source: source)
        usleep(150_000)
        lock.lock()
        let frame = captureFrame
        lock.unlock()
        let total: Double
        switch edge.lowercased() {
        case "top", "start", "left": total = -200_000
        case "bottom", "end", "right": total = 200_000
        case "": total = pages * (horizontal ? frame.width : frame.height) * 0.8
        default: return ["error": "to must be top or bottom"]
        }
        guard total != 0 else { return ["error": "Pass pages or to"] }
        let step = abs(total) > 20_000 ? 2000.0 : 100.0
        var left = abs(total)
        while left > 0 {
            let delta = Int32((total < 0 ? 1 : -1) * min(step, left))
            let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                wheel1: horizontal ? 0 : delta, wheel2: horizontal ? delta : 0, wheel3: 0)
            event?.location = point
            event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event?.post(tap: .cghidEventTap)
            left -= step
            usleep(8000)
        }
        return ["ok": true, "at_screen": Screen.number(of: point) ?? 1, "scrolled_over": describeElement(at: point)]
    }

    private func describeElement(at point: CGPoint) -> String {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              var element = found else { return "unknown" }
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success, pid == getpid() { return "one of Friday's own overlays" }
        var role = ""
        var label = ""
        for _ in 0..<7 {
            role = ((attribute(element, kAXRoleAttribute) as? String) ?? "").replacingOccurrences(of: "AX", with: "")
            label = Computer.label(title: Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? ""),
                                   description: Computer.oneLine((attribute(element, kAXDescriptionAttribute) as? String) ?? ""))
            guard label.isEmpty, let parent = attribute(element, kAXParentAttribute) else { break }
            element = parent as! AXUIElement
        }
        return label.isEmpty ? role : "\(role) \"\(label.prefix(60))\""
    }

    func listOpen() -> JSON {
        let displays = Screen.displays()
        let front = focusedApp()?.processIdentifier
        var apps: [String] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            var line = app.localizedName ?? "?"
            var notes: [String] = []
            if app.processIdentifier == front { notes.append("frontmost") }
            if app.isHidden { notes.append("hidden") }
            if !notes.isEmpty { line += " (\(notes.joined(separator: ", ")))" }
            let windows = windowList(app, screens: displays.count > 1)
            line += windows.isEmpty ? ": no windows on this desktop" : ": " + windows.joined(separator: "; ")
            apps.append(line)
        }
        var result: JSON = ["screens": displays.map(\.summary), "screen_in_view": Screen.shownNumber, "apps": apps]
        if runningApp(named: "Google Chrome") != nil { result["chrome_tabs"] = chromeTabs() }
        return result
    }

    private func windowList(_ app: NSRunningApplication, screens: Bool) -> [String] {
        guard Computer.isTrusted else { return [] }
        return windows(of: app).prefix(12).map { window in
            var text = "\"\(Computer.oneLine((attribute(window, kAXTitleAttribute) as? String) ?? "").prefix(70))\""
            if (attribute(window, kAXMinimizedAttribute) as? Bool) == true {
                text += " minimized"
            } else if screens, let center = center(of: window), let number = Screen.number(of: center) {
                text += " on screen \(number)"
            }
            return text
        }
    }

    private func chromeTabs() -> [String] {
        let script = """
            set sep to character id 9
            set out to ""
            tell application "Google Chrome"
                repeat with w in windows
                    set a to active tab index of w
                    set ids to id of every tab of w
                    set titles to title of every tab of w
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of ids
                        set out to out & (item i of ids) & sep & (i = a) & sep & (item i of titles) & sep & (item i of urls) & linefeed
                    end repeat
                end repeat
            end tell
            return out
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: 10)
        let lines = result.output.split(whereSeparator: \.isNewline).prefix(250).map { line in
            let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4 else { return String(line.prefix(200)) }
            return "tab \(fields[0])\(fields[1] == "true" ? " (active in its window)" : ""): \(fields[2].prefix(80)) | \(fields[3].prefix(100))"
        }
        if result.status == 0 && !lines.isEmpty { return lines }
        let fallback = accessibilityTabs()
        if !fallback.isEmpty { return fallback }
        return [result.status == 0 ? "(no tabs)" : "Could not read Chrome tabs: \(Computer.oneLine(result.output))"]
    }

    private func accessibilityTabs() -> [String] {
        guard Computer.isTrusted, let chrome = runningApp(named: "Google Chrome") else { return [] }
        var lines: [String] = []
        var found: [String: AXUIElement] = [:]
        for window in windows(of: chrome) {
            var queue = [window]
            var visited = 0
            while !queue.isEmpty && visited < 3000 && found.count < 250 {
                let element = queue.removeFirst()
                visited += 1
                let role = (attribute(element, kAXRoleAttribute) as? String) ?? ""
                if role == "AXWebArea" { continue }
                if role == "AXRadioButton" || role == "AXTab" {
                    let reference = "t\(found.count + 1)"
                    found[reference] = element
                    let active = (attribute(element, kAXValueAttribute) as? NSNumber)?.intValue == 1
                    let title = Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? "")
                    lines.append("tab \(reference)\(active ? " (active in its window)" : ""): \(title.prefix(80))")
                    continue
                }
                queue += (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            }
        }
        lock.lock()
        elements.merge(found) { $1 }
        lock.unlock()
        return lines
    }

    func switchTab(_ id: String) -> JSON {
        if id.hasPrefix("t") {
            guard let tab = element(id) else { return Computer.staleReference }
            guard AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success else { return ["error": "Could not press that tab"] }
            if let window = attribute(tab, kAXWindowAttribute) { AXUIElementPerformAction(window as! AXUIElement, kAXRaiseAction as CFString) }
            runningApp(named: "Google Chrome")?.activate()
            return ["ok": true]
        }
        let script = """
            on run argv
                set wanted to item 1 of argv
                tell application "Google Chrome"
                    repeat with w in windows
                        set ids to id of every tab of w
                        repeat with i from 1 to count of ids
                            if ((item i of ids) as text) is wanted then
                                set active tab index of w to i
                                set index of w to 1
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end tell
                return "missing"
            end run
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script, id], timeout: 10)
        let output = Computer.oneLine(result.output)
        if result.status == 0 && output == "ok" { return ["ok": true] }
        return ["error": output == "missing" ? "No Chrome tab \(id); call list_open again" : output]
    }

    func typeText(_ text: String, app: String) -> JSON {
        if let problem = bringToFront(app) { return ["error": problem] }
        let source = CGEventSource(stateID: .hidSystemState)
        for character in text {
            switch character {
            case "\n": tap(key: 36, flags: [], source: source)
            case "\t": tap(key: 48, flags: [], source: source)
            default:
                let units = Array(String(character).utf16)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event?.post(tap: .cghidEventTap)
                }
            }
            usleep(4000)
        }
        usleep(80_000)
        var result = keyboardResult()
        result["typed_into"] = focusedField()
        return result
    }

    private func focusedField() -> String {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        guard let focused = attribute(system, kAXFocusedUIElementAttribute) else { return "no focused field" }
        let element = focused as! AXUIElement
        let role = ((attribute(element, kAXRoleAttribute) as? String) ?? "").replacingOccurrences(of: "AX", with: "")
        var label = Computer.label(title: Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? ""),
                                   description: Computer.oneLine((attribute(element, kAXDescriptionAttribute) as? String) ?? ""))
        if label.isEmpty { label = Computer.oneLine((attribute(element, kAXPlaceholderValueAttribute) as? String) ?? "") }
        var text = role + (label.isEmpty ? "" : " \"\(label.prefix(60))\"")
        let secure = (attribute(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
        if !secure, let value = attribute(element, kAXValueAttribute) as? String {
            text += " now ending \"\(Computer.oneLine(String(value.suffix(80))))\""
        }
        return text
    }

    func pressKeys(_ combination: String, app: String) -> JSON {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for part in combination.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default:
                guard let code = Computer.keyCodes[part] else { return ["error": "Unknown key '\(part)'"] }
                key = code
            }
        }
        guard let key else { return ["error": "No key in '\(combination)'"] }
        if let problem = bringToFront(app) { return ["error": problem] }
        tap(key: key, flags: flags, source: CGEventSource(stateID: .hidSystemState))
        return keyboardResult()
    }

    func shell(_ command: String, timeout: TimeInterval = 60) -> JSON {
        let result = run(executable: "/bin/zsh", arguments: ["-lc", command], timeout: timeout)
        return ["exit_code": Int(result.status), "output": String(result.output.suffix(6000))]
    }

    func stopShells() {
        lock.lock()
        let active = shells
        shells = []
        lock.unlock()
        active.forEach { $0.terminate() }
    }

    private func run(executable: String, arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        lock.lock()
        shells.append(process)
        lock.unlock()
        let deadline = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        lock.lock()
        shells.removeAll { $0 === process }
        lock.unlock()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private func element(_ reference: String) -> AXUIElement? {
        lock.lock()
        defer { lock.unlock() }
        return elements[reference]
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func center(of element: AXUIElement) -> CGPoint? {
        guard let positionValue = attribute(element, kAXPositionAttribute), let sizeValue = attribute(element, kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
    }

    private func glide(to target: CGPoint, source: CGEventSource?) {
        let from = CGEvent(source: nil)?.location ?? target
        let distance = hypot(target.x - from.x, target.y - from.y)
        CursorHalo.show(at: from)
        if distance > 2 {
            let duration = min(0.55, 0.18 + Double(distance) / 3000)
            let steps = max(2, Int(duration * 120))
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                let point = CGPoint(x: from.x + (target.x - from.x) * eased, y: from.y + (target.y - from.y) * eased)
                CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
                CursorHalo.show(at: point)
                usleep(useconds_t(duration / Double(steps) * 1_000_000))
            }
        }
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
        CursorHalo.show(at: target)
    }

    private func click(at point: CGPoint, right: Bool, double: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        glide(to: point, source: source)
        usleep(70_000)
        CursorHalo.press(at: point)
        for press in 1...(double ? 2 : 1) {
            for type in [right ? CGEventType.rightMouseDown : .leftMouseDown, right ? .rightMouseUp : .leftMouseUp] {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(press))
                event?.post(tap: .cghidEventTap)
                usleep(45_000)
            }
            usleep(40_000)
        }
    }

    private func tap(key: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private static let staleReference: JSON = ["error": "Unknown element reference; call read_ui again"]

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox",
        "AXLink", "AXMenuItem", "AXMenuButton", "AXTab", "AXSlider", "AXSearchField", "AXDisclosureTriangle", "AXCell",
    ]

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
    ]
}
