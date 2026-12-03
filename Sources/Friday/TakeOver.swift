import AppKit
import FridayUI
import Vision

@MainActor
final class TakeOver {
    static let shared = TakeOver()

    struct Desk {
        var capture: (_ maxWidth: Double, _ quality: Double) async -> Data? = { try? await Screen.capture(maxWidth: $0, quality: $1) }
        var act: (_ name: String, _ arguments: JSON) async -> JSON = TakeOver.act
        var settle: () async -> Void = { await Screen.settle(limit: 0.5) }
        var real = true
    }

    var desk = Desk()
    var acted: (Int) -> Void = { _ in }
    private(set) var driving = false
    private(set) var actions = 0
    private(set) var pauses = 0
    private(set) var zooms = 0
    private(set) var held = false
    private(set) var heldLast = false
    private var goal: String?
    private var answer: Bool?
    private var answerWaiter: ((Bool) -> Void)?
    private var stopped: String?
    private var stepRequest: Task<JSON, Error>?
    private var refused = false
    private var quietUntil = Date.distantPast
    private var movedAt = Date.distantPast
    private let hold = InputHold()

    private static let maxSteps = 40
    private static let maxSeconds = 300.0
    private static let rest = 0.8

    private init() {
        hold.escape = { [weak self] in self?.stop("you pressed Escape") }
        hold.moved = { [weak self] in self?.tapMoved() }
    }

    func offer(_ wanted: String) -> JSON {
        guard !driving else { return ["error": "You are already driving."] }
        guard Provider.shared.canUseComputerUse else {
            return ["error": Provider.shared.usesLocal
                ? "Screen control take-over is not available in local mode."
                : "Screen control take-over requires Friday Cloud or a Gemini API key in Account settings."]
        }
        let text = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ["error": "Say what you would do in the goal."] }
        goal = text
        answer = nil
        refused = false
        if desk.real { TakeOverCard.shared.ask(text) { [weak self] yes in self?.answered(yes) } }
        Log.write("take-over: offered: \(text)")
        return ["ok": true, "note": "A card is asking them."]
    }

    func answered(_ yes: Bool) {
        guard goal != nil, answer == nil else { return }
        answer = yes
        Log.write("take-over: \(yes ? "accepted" : "declined")")
        if !yes {
            goal = nil
            refused = true
            TakeOverCard.shared.hide()
        }
        answerWaiter?(yes)
        answerWaiter = nil
    }

    func start(spokenYes: Bool) async -> JSON {
        guard !driving else { return ["error": "You are already driving."] }
        guard let goal else {
            return ["error": refused ? "They chose to do it themselves. Keep guiding them and do not act." : "Offer first; take over only after their yes."]
        }
        if answer == nil && spokenYes { answered(true) }
        guard answer == true else { return ["error": "They have not said yes. Keep guiding them and do not act."] }
        return await drive(goal)
    }

    func offerAndWait(_ wanted: String) async -> JSON {
        let offered = offer(wanted)
        guard offered["error"] == nil else { return offered }
        let yes = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            answerWaiter = { continuation.resume(returning: $0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { MainActor.assumeIsolated { self.answered(false) } }
        }
        return yes ? await start(spokenYes: false) : ["error": "They chose to do it themselves. Guide them instead."]
    }

    func startUnattended(_ wanted: String, narrate: ((String) -> Void)? = nil) async -> JSON {
        guard !driving else { return ["error": "You are already driving."] }
        let text = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ["error": "Say what you would do in the goal."] }
        Log.write("take-over: starting without a card: \(text)")
        return await drive(text, narrate: narrate)
    }

    func stop(_ reason: String) {
        guard driving, stopped == nil else { return }
        stopped = reason
        hold.stop()
        held = false
        stepRequest?.cancel()
        Log.write("take-over: stopping: \(reason)")
    }

    func escapePressed() { hold.escape() }

    func tapMoved() {
        guard Date() > quietUntil else { return }
        userMoved()
    }

    func userMoved() {
        guard driving else { return }
        if Date().timeIntervalSince(movedAt) > Self.rest {
            pauses += 1
            Log.write("take-over: the user moved the mouse: waiting for it to rest")
        }
        movedAt = Date()
    }

    private func drive(_ goal: String, narrate: ((String) -> Void)? = nil) async -> JSON {
        driving = true
        stopped = nil
        quietUntil = .distantPast
        actions = 0
        pauses = 0
        zooms = 0
        self.goal = nil
        answer = nil
        held = desk.real && hold.start()
        heldLast = held
        if desk.real && !held { Log.write("take-over: no event tap, so the user's mouse stays free") }
        if desk.real { TakeOverCard.shared.driving(goal) }
        let state = AppState.shared
        let phaseBefore = state.phase
        let agentID = desk.real ? "takeover-\(UUID().uuidString.lowercased())" : nil
        if let agentID { state.launchAgentEyes(id: agentID, name: "Take over") }
        Log.write("take-over: begin: \(goal)")
        defer {
            stepRequest?.cancel()
            stepRequest = nil
            hold.stop()
            held = false
            driving = false
            TakeOverCard.shared.hide()
            state.actionText = ""
            state.phase = phaseBefore
        }
        guard Provider.shared.canUseComputerUse else {
            return ["error": Provider.shared.usesLocal
                ? "Screen control take-over is not available in local mode."
                : "Screen control take-over requires Friday Cloud, an OpenAI key or a Gemini API key in Account settings."]
        }
        let driver = Self.driverModel
        let tools = Self.tools(openAI: Provider.shared.usesOpenAIDrive)
        let openAI = Provider.shared.usesOpenAIDrive
        guard var shot = await desk.capture(1440, 0.7) else { return ["error": "I can't see the screen right now."] }
        var size = Self.pixels(shot)
        var contents: [JSON] = [["role": "user", "parts": [["text": "Goal: \(goal)" + (openAI ? "\nThe screenshot is \(Int(size.width))x\(Int(size.height)) pixels." : "")], Self.image(shot)]]]
        let began = Date()
        var summary = ""
        var reached = false
        var ending = ""
        steps: for _ in 0..<Self.maxSteps {
            if Date().timeIntervalSince(began) > Self.maxSeconds { ending = "it took too long"; break }
            if let stopped { ending = stopped; break }
            let body: JSON = [
                "systemInstruction": ["parts": [["text": Self.instruction(openAI: openAI)]]],
                "contents": contents,
                "tools": tools,
                "generationConfig": ["thinkingConfig": ["thinkingLevel": "LOW"]],
            ]
            let model = driver
            var said = false, heard = ""
            let request = Task {
                try await Vertex.stream(model: model, body: body) { piece in
                    heard += piece
                    guard !said, let narrate, heard.contains(where: { ".!?".contains($0) }) else { return }
                    said = true
                    narrate(heard.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            stepRequest = request
            let reply: JSON
            do {
                reply = try await request.value
                stepRequest = nil
            } catch {
                stepRequest = nil
                ending = stopped ?? error.localizedDescription
                break
            }
            if let stopped { ending = stopped; break }
            let turn = reply
            guard !((turn["parts"] as? [JSON]) ?? []).isEmpty else { ending = "no answer came back"; break }
            let calls = ((turn["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }
            guard !calls.isEmpty else {
                summary = Vertex.text(of: turn)
                reached = true
                break
            }
            let line = Vertex.text(of: turn).trimmingCharacters(in: .whitespacesAndNewlines)
            if let narrate, !said, !line.isEmpty { narrate(line) }
            contents.append(turn)
            var results: [JSON] = []
            for call in calls {
                let name = (call["name"] as? String) ?? "", given = (call["args"] as? JSON) ?? [:]
                let arguments = openAI ? Self.normalized(given, size) : given
                if name == "finish" {
                    summary = (arguments["summary"] as? String) ?? ""
                    reached = (arguments["reached"] as? Bool) ?? false
                    break steps
                }
                while Date().timeIntervalSince(movedAt) < Self.rest, stopped == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                if let stopped { ending = stopped; break steps }
                let intent = (arguments["intent"] as? String) ?? name
                state.phase = .acting
                state.actionText = String(intent.prefix(70))
                Log.write("take-over: \(name) \(String(data: encodeJSON(arguments), encoding: .utf8) ?? "")")
                var result: JSON
                var picture: Data?
                if name == "zoom" {
                    zooms += 1
                    picture = await zoomed(arguments)
                    result = picture == nil ? ["error": "Zoom needs x1, y1, x2, y2 from 0 to 1000, with x2 above x1 and y2 above y1."]
                        : ["status": "ok", "note": "This picture is only the enlarged region. Coordinates you give next are still for the full screenshot."]
                } else {
                    quietUntil = .distantFuture
                    result = await desk.act(name, arguments)
                    quietUntil = Date().addingTimeInterval(0.6)
                    actions += 1
                    acted(actions)
                    await desk.settle()
                    if let stopped { ending = stopped; break steps }
                    guard let fresh = await desk.capture(1440, 0.7) else {
                        ending = "I couldn't see the screen after that step"
                        break steps
                    }
                    shot = fresh
                    size = Self.pixels(fresh)
                    picture = shot
                }
                result["url"] = "desktop"
                if openAI, name != "zoom" { result["screenshot_size"] = "\(Int(size.width))x\(Int(size.height)) pixels" }
                var response: JSON = ["name": name, "response": result]
                if let id = call["id"] { response["id"] = id }
                if let picture { response["parts"] = [Self.image(picture)] }
                results.append(["functionResponse": response])
            }
            contents.append(["role": "user", "parts": results])
            Self.forgetOldPictures(&contents, keep: calls.last.flatMap { $0["name"] as? String } == "zoom" ? 2 : 1)
        }
        if ending.isEmpty && summary.isEmpty { ending = "the step limit was reached" }
        if ending.isEmpty { Onboarding.shared.noteGesture("drive") }
        let seconds = Int(Date().timeIntervalSince(began))
        Log.write("take-over: \(ending.isEmpty ? "finished" : "ended: \(ending)") after \(actions) actions, \(pauses) mouse pauses, \(seconds) s: \(summary)")
        if let agentID {
            let text = ending.isEmpty
                ? (summary.isEmpty ? "Finished: \(goal)" : summary)
                : "Stopped: \(ending)."
            state.upsertLocalAgentPrompt(IslandPromptItem(
                id: agentID,
                kind: .agentFinished,
                agent: "Friday",
                sessionID: agentID,
                sessionTitle: String(goal.prefix(36)),
                preview: String(text.prefix(100)),
                summary: text
            ))
        }
        if !ending.isEmpty {
            return ["ok": true, "reached": false, "actions": actions, "note": "You stopped driving because \(ending). The mouse and keyboard are theirs again. Say that in one line and what is left."]
        }
        return ["ok": true, "reached": reached, "actions": actions, "summary": summary, "note": "You are done driving. Tell them the result in one line."]
    }

    nonisolated static func act(_ name: String, _ arguments: JSON) async -> JSON {
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let computer = Computer.shared
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result: JSON
                switch name {
                case "click", "double_click", "right_click":
                    result = computer.click(x: number("x"), y: number("y"), right: name == "right_click", double: name == "double_click")
                case "move":
                    result = computer.move(x: number("x"), y: number("y"))
                case "drag_and_drop":
                    result = computer.drag(fromX: number("start_x"), fromY: number("start_y"), toX: number("end_x"), toY: number("end_y"))
                case "type":
                    result = computer.typeText(((arguments["text"] as? String) ?? "") + ((arguments["press_enter"] as? Bool) == true ? "\n" : ""))
                case "hotkey":
                    result = computer.pressKeys(((arguments["keys"] as? [String]) ?? []).map(key).joined(separator: "+"))
                case "scroll":
                    let direction = (arguments["direction"] as? String) ?? "down", amount = max(1, number("magnitude_in_wheel_clicks")) / 5
                    result = computer.scroll(x: number("x"), y: number("y"), pages: ["up", "left"].contains(direction) ? -amount : amount, to: "",
                                             horizontal: ["left", "right"].contains(direction))
                case "wait":
                    Thread.sleep(forTimeInterval: min(5, max(0.2, number("seconds"))))
                    result = ["ok": true]
                default:
                    result = ["error": "There is no action called \(name)."]
                }
                continuation.resume(returning: Tools.finished(result))
            }
        }
    }

    private nonisolated static func key(_ name: String) -> String {
        let plain = name.lowercased().replacingOccurrences(of: "_l", with: "").replacingOccurrences(of: "_r", with: "")
        switch plain {
        case "super", "meta", "command", "win": return "cmd"
        case "control": return "ctrl"
        case "alt": return "option"
        case "enter": return "return"
        case "plus": return "="
        case "minus": return "-"
        case "backspace": return "delete"
        case "page_up": return "pageup"
        case "page_down": return "pagedown"
        default: return plain
        }
    }

    private func zoomed(_ arguments: JSON) async -> Data? {
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let x1 = max(0, number("x1")), y1 = max(0, number("y1")), x2 = min(1000, number("x2")), y2 = min(1000, number("y2"))
        guard x2 - x1 >= 5, y2 - y1 >= 5, let sharp = await desk.capture(3456, 0.9),
              let image = NSBitmapImageRep(data: sharp)?.cgImage else { return nil }
        let width = Double(image.width), height = Double(image.height)
        let region = CGRect(x: x1 / 1000 * width, y: y1 / 1000 * height, width: (x2 - x1) / 1000 * width, height: (y2 - y1) / 1000 * height)
        guard let part = image.cropping(to: region) else { return nil }
        let scale = min(4, 1400 / region.width)
        let size = CGSize(width: (region.width * scale).rounded(), height: (region.height * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(origin: .zero, size: size))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
    }

    private static func image(_ jpeg: Data) -> JSON {
        ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
    }

    private static func forgetOldPictures(_ contents: inout [JSON], keep: Int) {
        let pictured = { (part: JSON) in part["inlineData"] != nil || (part["functionResponse"] as? JSON)?["parts"] != nil }
        var kept = 0
        for index in contents.indices.reversed() {
            guard let parts = contents[index]["parts"] as? [JSON], parts.contains(where: pictured) else { continue }
            kept += 1
            guard kept > keep else { continue }
            contents[index]["parts"] = parts.compactMap { part -> JSON? in
                if part["inlineData"] != nil { return nil }
                guard var response = part["functionResponse"] as? JSON else { return part }
                response["parts"] = nil
                var stripped = part
                stripped["functionResponse"] = response
                return stripped
            }
        }
    }

    static func aimSelftest(images: [String]) async -> Bool {
        guard !images.isEmpty else { return await aimSelftest() }
        var hits = 0, near = 0, asked = 0, seconds = 0.0
        for path in images {
            guard let source = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()), let picture = source.cgImage,
                  let jpeg = source.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
                print("aim: cannot read \(path)")
                return false
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            try? VNImageRequestHandler(cgImage: picture).perform([request])
            let lines = (request.results ?? []).compactMap { line -> (text: String, box: CGRect)? in
                guard let best = line.topCandidates(1).first, best.confidence > 0.7 else { return nil }
                let text = best.string.trimmingCharacters(in: .whitespaces)
                return text.count >= 4 && text.count <= 28 && Double(line.boundingBox.height) * Double(picture.height) >= 12 ? (text, line.boundingBox) : nil
            }
            let seen = (request.results ?? []).flatMap { $0.topCandidates(3).map { $0.string.lowercased() } }
            let unique = lines.filter { item in
                let wanted = item.text.lowercased(), first = wanted.split(separator: " ").first.map(String.init) ?? wanted
                return seen.filter { $0.contains(wanted) || wanted.contains($0) || (first.count >= 5 && $0.contains(first)) }.count <= 3
                    && lines.filter { $0.text.lowercased().contains(first) }.count == 1
            }
            let step = max(1, unique.count / 8)
            let targets = unique.enumerated().filter { $0.offset % step == 0 }.map(\.element).prefix(8)
            print("aim: \(URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent.prefix(30)): \(picture.width)x\(picture.height), \(lines.count) text lines, \(targets.count) targets")
            for target in targets {
                let began = Date()
                let reply = try? await Vertex.generate(model: driverModel, body: [
                    "systemInstruction": ["parts": [["text": instruction(openAI: Provider.shared.usesOpenAIDrive)]]],
                    "contents": [["role": "user", "parts": [["text": "Click the text \"\(target.text)\"." + aimSize(jpeg)], image(jpeg)]]],
                    "tools": aimTools,
                ])
                seconds += Date().timeIntervalSince(began)
                asked += 1
                let arguments = aimArguments((((reply.flatMap(Vertex.content)?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first?["args"] as? JSON) ?? [:], jpeg)
                guard let x = (arguments["x"] as? NSNumber)?.doubleValue, let y = (arguments["y"] as? NSNumber)?.doubleValue else {
                    print("aim: \"\(target.text)\": no click")
                    continue
                }
                let box = CGRect(x: target.box.minX * 1000, y: (1 - target.box.maxY) * 1000, width: target.box.width * 1000, height: target.box.height * 1000)
                let inside = box.insetBy(dx: -3, dy: -3).contains(CGPoint(x: x, y: y)), off = hypot(x - box.midX, y - box.midY)
                if inside { hits += 1 }
                if off <= 6 { near += 1 }
                print("aim: \"\(target.text)\" box \(Int(box.width))x\(Int(box.height)) units: answered \(Int(x)),\(Int(y)), centre \(Int(box.midX)),\(Int(box.midY)), off \(String(format: "%.1f", off)), \(inside ? "inside" : "MISS")")
            }
        }
        guard asked > 0 else { return false }
        print("aim: \(hits) of \(asked) inside the text box, \(near) of \(asked) within 6 units of its centre, \(String(format: "%.1f", seconds / Double(asked))) s each, on \(images.count) saved screenshots; no input was sent")
        return hits * 10 >= asked * 8
    }

    static func aimSelftest() async -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, let shot = try? await Screen.capture(maxWidth: 1440, quality: 0.7),
              let display = Screen.displays().first(where: { $0.frame.contains(CGEvent(source: nil)?.location ?? .zero) }) ?? Screen.displays().first else {
            print("aim: no screenshot or no front app")
            return false
        }
        func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var result: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
        }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        var queue = [value(app, kAXFocusedWindowAttribute), value(app, kAXMenuBarAttribute)].compactMap { $0 }.map { $0 as! AXUIElement }
        var found: [(name: String, role: String, frame: CGRect)] = []
        var visited = 0
        let wanted = [kAXButtonRole, kAXMenuBarItemRole, kAXRadioButtonRole, kAXCheckBoxRole, kAXPopUpButtonRole, "AXLink", kAXMenuButtonRole, kAXTextFieldRole]
        while !queue.isEmpty, visited < 1500 {
            let element = queue.removeFirst()
            visited += 1
            let role = (value(element, kAXRoleAttribute) as? String) ?? ""
            let name = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { value(element, $0) as? String }.first { !$0.isEmpty } ?? ""
            if wanted.contains(role), name.count >= 2, name.count <= 40, let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute) {
                var origin = CGPoint.zero, extent = CGSize.zero
                AXValueGetValue(position as! AXValue, .cgPoint, &origin)
                AXValueGetValue(size as! AXValue, .cgSize, &extent)
                let frame = CGRect(origin: origin, size: extent)
                if extent.width >= 8, extent.height >= 8, display.frame.contains(frame) { found.append((name, role.replacingOccurrences(of: "AX", with: ""), frame)) }
            }
            queue += (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        let unique = found.filter { item in found.filter { $0.name == item.name }.count == 1 }
        let step = max(1, unique.count / 10)
        let targets = unique.enumerated().filter { $0.offset % step == 0 }.map(\.element).prefix(10)
        guard targets.count >= 3 else {
            print("aim: only \(targets.count) named controls are visible in \(front.localizedName ?? "the front app"); put a window with buttons in front")
            return false
        }
        var hits = 0, near = 0, total = 0.0
        for target in targets {
            let began = Date()
            let reply = try? await Vertex.generate(model: driverModel, body: [
                "systemInstruction": ["parts": [["text": instruction(openAI: Provider.shared.usesOpenAIDrive)]]],
                "contents": [["role": "user", "parts": [["text": "Click the \(target.role) named \"\(target.name)\" in the app \(front.localizedName ?? "")." + aimSize(shot)], image(shot)]]],
                "tools": aimTools,
            ])
            total += Date().timeIntervalSince(began)
            let call = ((reply.flatMap(Vertex.content)?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first
            let arguments = aimArguments((call?["args"] as? JSON) ?? [:], shot)
            guard let x = (arguments["x"] as? NSNumber)?.doubleValue, let y = (arguments["y"] as? NSNumber)?.doubleValue else {
                print("aim: \(target.role) \(target.name): no click (\(call?["name"] ?? "no call"))")
                continue
            }
            let point = CGPoint(x: display.frame.minX + x / 1000 * display.frame.width, y: display.frame.minY + y / 1000 * display.frame.height)
            let inside = target.frame.insetBy(dx: -2, dy: -2).contains(point)
            let centre = CGPoint(x: (target.frame.midX - display.frame.minX) / display.frame.width * 1000, y: (target.frame.midY - display.frame.minY) / display.frame.height * 1000)
            let off = hypot(x - centre.x, y - centre.y)
            if inside { hits += 1 }
            if off <= 6 { near += 1 }
            print("aim: \(target.role) \(target.name) \(Int(target.frame.width))x\(Int(target.frame.height)) pt: answered \(Int(x)),\(Int(y)), centre \(Int(centre.x)),\(Int(centre.y)), off \(String(format: "%.1f", off)) units, \(inside ? "inside" : "MISS")")
        }
        print("aim: \(hits) of \(targets.count) inside the control, \(near) of \(targets.count) within 6 units of its centre, \(String(format: "%.1f", total / Double(targets.count))) s each, in \(front.localizedName ?? "the front app"); no input was sent")
        return hits * 10 >= targets.count * 8
    }

    private static var driverModel: String {
        Provider.shared.usesOpenAIDrive ? (ProcessInfo.processInfo.environment["FRIDAY_DRIVE_MODEL"] ?? Provider.openAIDriveModel) : Config.workerModel
    }

    static func pixels(_ jpeg: Data) -> CGSize {
        guard let rep = NSBitmapImageRep(data: jpeg) else { return CGSize(width: 1000, height: 1000) }
        return CGSize(width: max(1, rep.pixelsWide), height: max(1, rep.pixelsHigh))
    }

    static func normalized(_ arguments: JSON, _ size: CGSize) -> JSON {
        var result = arguments
        for (key, value) in arguments {
            guard let number = (value as? NSNumber)?.doubleValue else { continue }
            if ["x", "start_x", "end_x", "x1", "x2"].contains(key) { result[key] = number / size.width * 1000 }
            if ["y", "start_y", "end_y", "y1", "y2"].contains(key) { result[key] = number / size.height * 1000 }
        }
        return result
    }

    private static func aimSize(_ jpeg: Data) -> String {
        guard Provider.shared.usesOpenAIDrive else { return "" }
        let size = pixels(jpeg)
        return " The screenshot is \(Int(size.width))x\(Int(size.height)) pixels."
    }

    private static func aimArguments(_ arguments: JSON, _ jpeg: Data) -> JSON {
        Provider.shared.usesOpenAIDrive ? normalized(arguments, pixels(jpeg)) : arguments
    }

    private static var aimTools: [JSON] {
        Provider.shared.usesOpenAIDrive ? [["functionDeclarations": actionDeclarations]] : [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]]
    }

    private static func tools(openAI: Bool) -> [JSON] {
        let custom = (extraTools.first?["functionDeclarations"] as? [JSON]) ?? []
        return openAI ? [["functionDeclarations": actionDeclarations + custom]] : [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]] + extraTools
    }

    private static func point(_ what: String) -> JSON {
        ["x": ["type": "NUMBER", "description": "Pixels from the left edge of the screenshot\(what)"],
         "y": ["type": "NUMBER", "description": "Pixels from the top edge of the screenshot\(what)"]]
    }

    private static let intent: JSON = ["intent": ["type": "STRING", "description": "A few words on what this action is for"]]

    private static func action(_ name: String, _ description: String, _ properties: JSON, _ required: [String]) -> JSON {
        ["name": name, "description": description,
         "parameters": ["type": "OBJECT", "properties": properties.merging(intent) { $1 }, "required": required]]
    }

    private static let actionDeclarations: [JSON] = [
        action("click", "Left-click a point.", point(""), ["x", "y"]),
        action("double_click", "Double-click a point.", point(""), ["x", "y"]),
        action("right_click", "Right-click a point.", point(""), ["x", "y"]),
        action("move", "Move the pointer to a point without clicking.", point(""), ["x", "y"]),
        action("drag_and_drop", "Drag from one point to another.",
               ["start_x": ["type": "NUMBER"], "start_y": ["type": "NUMBER"], "end_x": ["type": "NUMBER"], "end_y": ["type": "NUMBER"]],
               ["start_x", "start_y", "end_x", "end_y"]),
        action("type", "Type text into the focused field.",
               ["text": ["type": "STRING"], "press_enter": ["type": "BOOLEAN", "description": "Press return after typing"]], ["text"]),
        action("hotkey", "Press a key or key combination, for example [\"cmd\", \"l\"].",
               ["keys": ["type": "ARRAY", "items": ["type": "STRING"]]], ["keys"]),
        action("scroll", "Scroll at a point.",
               point("").merging(["direction": ["type": "STRING", "enum": ["up", "down", "left", "right"]],
                                  "magnitude_in_wheel_clicks": ["type": "NUMBER"]]) { $1 }, ["x", "y", "direction"]),
        action("wait", "Wait for the screen to change.", ["seconds": ["type": "NUMBER"]], []),
    ]

    private static let extraTools: [JSON] = [
        ["functionDeclarations": [
            ["name": "zoom", "description": "Look closer at one part of the screen before acting on a small or crowded target. Returns that region enlarged.",
             "parameters": ["type": "OBJECT", "properties": ["x1": ["type": "NUMBER"], "y1": ["type": "NUMBER"], "x2": ["type": "NUMBER"], "y2": ["type": "NUMBER"]],
                            "required": ["x1", "y1", "x2", "y2"]]],
            ["name": "finish", "description": "Call when the goal is reached, or when it cannot be reached.",
             "parameters": ["type": "OBJECT", "properties": ["summary": ["type": "STRING", "description": "One sentence: what you did, or what stopped you"],
                                                               "reached": ["type": "BOOLEAN"]], "required": ["summary", "reached"]]],
        ]],
    ]

    private static func instruction(openAI: Bool) -> String {
        guard openAI else { return instruction }
        return instruction.replacingOccurrences(of: "Coordinates run from 0 to 1000 from the left and the top of the screenshot.",
                                                with: "Coordinates are pixels of the latest full screenshot, counted from its top-left corner; its size is given with it. Zoom takes the same pixel coordinates.")
    }

    private static let instruction = """
        You drive this Mac for its user toward one goal, one action at a time. After every action you get a fresh screenshot; act only on what it shows.
        Coordinates run from 0 to 1000 from the left and the top of the screenshot. Aim at the middle of the control.
        This is macOS. In hotkey use the names cmd, ctrl, option, shift, return, escape, tab, space, delete, up, down, left, right and single letters.
        Before clicking a small or crowded target such as a tab, a toolbar icon or a menu row, call zoom on its area and read the enlarged picture.
        Before typing, check that the right window and the right field have focus. Click the field first when you are not sure.
        After each action, check on the new screenshot that it did what you meant. Never repeat an action that changed nothing: try another way.
        Stop and call finish with reached false when a dialog asks for a decision, a password or a payment, or when the goal needs a choice only the user can make.
        Do not send messages, delete things or buy anything unless the goal says so in those words.
        With each group of actions, write one short sentence of at most eight words, in the language of the goal, saying what you are doing; it is read aloud to the user.
        Call finish as soon as the goal is reached.
        """
}

final class InputHold {
    var escape: () -> Void = {}
    var moved: () -> Void = {}
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    static func verdict(type: CGEventType, own: Bool, key: Int64, still: Bool) -> (pass: Bool, escape: Bool, moved: Bool) {
        if own { return (true, false, false) }
        let pointer = type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged
        return (false, type == .keyDown && key == 53, pointer && !still)
    }

    func start() -> Bool {
        guard port == nil else { return true }
        let kinds: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .mouseMoved,
                                    .leftMouseDragged, .rightMouseDragged, .keyDown, .keyUp, .scrollWheel]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let hold = Unmanaged<InputHold>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = hold.port { CGEvent.tapEnable(tap: port, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            let verdict = InputHold.verdict(type: type, own: event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
                                            key: event.getIntegerValueField(.keyboardEventKeycode),
                                            still: event.getIntegerValueField(.mouseEventDeltaX) == 0 && event.getIntegerValueField(.mouseEventDeltaY) == 0)
            if verdict.escape { hold.escape() }
            if verdict.moved { hold.moved() }
            return verdict.pass ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        return true
    }

    func stop() {
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        source = nil
    }
}
