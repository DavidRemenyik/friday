import AppKit
import FridayUI
import Vision

@MainActor
final class TakeOver {
    static let shared = TakeOver()

    struct Desk {
        var capture: (_ maxWidth: Double, _ quality: Double) async -> Data? = { try? await Screen.capture(maxWidth: $0, quality: $1) }
        var act: (_ name: String, _ arguments: JSON) async -> JSON = TakeOver.act
        var settle: () async -> Void = { await Screen.settle() }
        var real = true
    }

    var desk = Desk()
    var accepted: () -> Void = {}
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
    private(set) static var looks = 0
    private var movedAt = Date.distantPast
    private var lastMoveAt = Date.distantPast
    private var movingSince = Date.distantPast
    private var travel = 0.0
    private var paused = false
    private var offeredAt = Date.distantPast
    private var finishedAt = Date.distantPast
    private let hold = InputHold()

    static let maxSteps = 40
    private static let shotWidth = 1440.0
    private static let maxSeconds = 300.0
    private static let rest = 1.0
    nonisolated static let pauseTravel = 24.0
    private static let spokenWindow = 30.0
    private static let recentDrive = 600.0

    nonisolated static func standardSize(width: Double, height: Double) -> CGSize {
        let sizes = [CGSize(width: 1024, height: 768), CGSize(width: 1280, height: 800), CGSize(width: 1366, height: 768)]
        guard width > 0, height > 0 else { return sizes[1] }
        return sizes.min { abs($0.width / $0.height - width / height) < abs($1.width / $1.height - width / height) } ?? sizes[1]
    }

    nonisolated static func fitted(_ jpeg: Data) -> Data {
        guard let image = NSBitmapImageRep(data: jpeg)?.cgImage else { return jpeg }
        let size = standardSize(width: Double(image.width), height: Double(image.height))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return jpeg }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) } ?? jpeg
    }

    static func aim(_ target: String, on jpeg: Data) async -> CGPoint? {
        let reply = try? await Vertex.generate(model: Config.workerModel, body: [
            "contents": [["role": "user", "parts": [["text": "Click \(target)."], image(fitted(jpeg))]]],
            "tools": [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]],
        ], timeout: 30)
        let arguments = (((reply.flatMap(Vertex.content)?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first?["args"] as? JSON) ?? [:]
        guard let x = (arguments["x"] as? NSNumber)?.doubleValue, let y = (arguments["y"] as? NSNumber)?.doubleValue else { return nil }
        return CGPoint(x: x, y: y)
    }

    func point(_ target: String, right: Bool, double: Bool) async -> JSON {
        guard let shot = await desk.capture(Self.shotWidth, 0.7) else { return ["status": "error", "message": "I can't see the screen right now."] }
        guard let spot = await Self.aim(target, on: shot) else { return ["status": "error", "message": "Could not find \(target) on the screen. Describe it differently or look again."] }
        Log.write("take-over: aimed at \(target): \(Int(spot.x)),\(Int(spot.y))")
        return await Tools.run("click", ["x": spot.x, "y": spot.y, "right": right, "double": double])
    }

    static func motion(travel: Double, moving: TimeInterval, acted: Bool) -> (pause: Bool, handBack: Bool) {
        (travel >= pauseTravel, moving >= 8 || (acted && moving >= 3 && travel >= 150))
    }

    private init() {
        hold.escape = { [weak self] in self?.stop("you pressed Escape") }
        hold.moved = { [weak self] in self?.tapMoved($0) }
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
        offeredAt = Date()
        if Date().timeIntervalSince(finishedAt) < Self.recentDrive {
            answer = true
            Log.write("take-over: offered without a card, a drive finished under 10 minutes ago: \(text)")
            return ["ok": true, "note": "They let you drive a moment ago, so no card is shown. Say in one short line what you are about to do, then call start_takeover."]
        }
        if desk.real { TakeOverCard.shared.ask(text) { [weak self] yes in self?.answered(yes, byCard: true) } }
        Log.write("take-over: offered: \(text)")
        return ["ok": true, "note": "A card is asking them. Ask in one short line whether you should do it. When they say yes, call start_takeover. If they say no, keep guiding them instead."]
    }

    func answered(_ yes: Bool, byCard: Bool = false) {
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
        if yes && byCard { accepted() }
    }

    func consent(spokenYes: Bool) -> (goal: String?, error: String) {
        guard !driving else { return (nil, "You are already driving.") }
        guard let goal else {
            return (nil, refused ? "They chose to do it themselves. Keep guiding them and do not act." : "Offer first with offer_takeover; take over only after their yes.")
        }
        if answer == nil && spokenYes && Date().timeIntervalSince(offeredAt) < Self.spokenWindow { answered(true) }
        guard answer == true else { return (nil, "They have not said yes. Keep guiding them and do not act.") }
        return (goal, "")
    }

    func start(spokenYes: Bool) async -> JSON {
        let agreed = consent(spokenYes: spokenYes)
        guard let goal = agreed.goal else { return ["error": agreed.error] }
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

    func startUnattended(_ wanted: String) async -> JSON {
        guard !driving else { return ["error": "You are already driving."] }
        let text = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ["error": "Say what you would do in the goal."] }
        Log.write("take-over: starting unattended (automatic phone relay): \(text)")
        return await drive(text)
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

    func tapMoved(_ distance: Double = TakeOver.pauseTravel) {
        guard Date() > quietUntil else { return }
        userMoved(distance)
    }

    func userMoved(_ distance: Double = TakeOver.pauseTravel) {
        guard driving else { return }
        let now = Date()
        if now.timeIntervalSince(lastMoveAt) > Self.rest {
            travel = 0
            movingSince = now
            paused = false
        }
        lastMoveAt = now
        travel += distance
        let verdict = Self.motion(travel: travel, moving: now.timeIntervalSince(movingSince), acted: actions > 0)
        guard verdict.pause else { return }
        if !paused {
            paused = true
            pauses += 1
            Log.write("take-over: the user moved the mouse: waiting for it to rest")
        }
        movedAt = now
        if verdict.handBack { stop("you took the mouse back") }
    }

    private var began = Date()
    private var restore: () -> Void = {}

    func begin(_ goal: String) async -> (shot: Data?, error: String) {
        driving = true
        stopped = nil
        quietUntil = .distantPast
        actions = 0
        pauses = 0
        zooms = 0
        travel = 0
        paused = false
        lastMoveAt = .distantPast
        self.goal = nil
        answer = nil
        began = Date()
        held = desk.real && hold.start()
        heldLast = held
        if desk.real && !held { Log.write("take-over: no event tap, so the user's mouse stays free") }
        if desk.real { TakeOverCard.shared.driving(goal) }
        let state = AppState.shared
        let phaseBefore = state.phase
        restore = {
            state.actionText = ""
            state.phase = phaseBefore
        }
        Log.write("take-over: begin: \(goal)")
        guard Provider.shared.canUseComputerUse else {
            conclude()
            return (nil, Provider.shared.usesLocal
                ? "Screen control take-over is not available in local mode."
                : "Screen control take-over requires Friday Cloud or a Gemini API key in Account settings.")
        }
        guard let shot = await desk.capture(Self.shotWidth, 0.7) else {
            conclude()
            return (nil, "I can't see the screen right now.")
        }
        return (Self.fitted(shot), "")
    }

    var overdue: String? {
        stopped ?? (Date().timeIntervalSince(began) > Self.maxSeconds ? "it took too long" : nil)
    }

    func step(_ call: JSON) async -> (part: JSON?, ending: String?) {
        let name = (call["name"] as? String) ?? "", arguments = (call["args"] as? JSON) ?? [:]
        while Date().timeIntervalSince(movedAt) < Self.rest, stopped == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        if let stopped { return (nil, stopped) }
        let state = AppState.shared
        state.phase = .acting
        state.actionText = String(((arguments["intent"] as? String) ?? name).prefix(70))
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
            if let stopped { return (nil, stopped) }
            guard let fresh = await desk.capture(Self.shotWidth, 0.7) else { return (nil, "I couldn't see the screen after that step") }
            picture = Self.fitted(fresh)
        }
        result["url"] = "desktop"
        var response: JSON = ["name": name, "response": result]
        if let id = call["id"] { response["id"] = id }
        if let picture { response["parts"] = [Self.image(picture)] }
        return (["functionResponse": response], nil)
    }

    func end(_ stoppedBecause: String, summary: String, reached: Bool) -> JSON {
        let ending = stoppedBecause.isEmpty && summary.isEmpty ? "the step limit was reached" : stoppedBecause
        if ending.isEmpty {
            Onboarding.shared.noteGesture("drive")
            finishedAt = Date()
        }
        let seconds = Int(Date().timeIntervalSince(began))
        Log.write("take-over: \(ending.isEmpty ? "finished" : "ended: \(ending)") after \(actions) actions, \(pauses) mouse pauses, \(seconds) s: \(summary)")
        conclude()
        if !ending.isEmpty {
            return ["ok": true, "reached": false, "actions": actions, "note": "You stopped driving because \(ending). The mouse and keyboard are theirs again. Say that in one line and what is left."]
        }
        return ["ok": true, "reached": reached, "actions": actions, "summary": summary, "note": "You are done driving. Tell them the result in one line."]
    }

    private func conclude() {
        stepRequest?.cancel()
        stepRequest = nil
        hold.stop()
        held = false
        driving = false
        TakeOverCard.shared.hide()
        restore()
        restore = {}
    }

    private func drive(_ goal: String) async -> JSON {
        let start = await begin(goal)
        guard let shot = start.shot else { return ["error": start.error] }
        var contents: [JSON] = [["role": "user", "parts": [["text": "Goal: \(goal)"], Self.image(shot)]]]
        var summary = ""
        var reached = false
        var ending = ""
        steps: for _ in 0..<Self.maxSteps {
            if let overdue { ending = overdue; break }
            let body: JSON = [
                "systemInstruction": ["parts": [["text": Self.instruction]]],
                "contents": contents,
                "tools": Self.tools,
            ]
            let model = Config.workerModel
            let request = Task { try await Vertex.generate(model: model, body: body) }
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
            guard let turn = Vertex.content(of: reply) else { ending = "no answer came back"; break }
            let calls = ((turn["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }
            guard !calls.isEmpty else {
                summary = Vertex.text(of: turn)
                reached = true
                break
            }
            contents.append(turn)
            var results: [JSON] = []
            for call in calls {
                if (call["name"] as? String) == "finish" {
                    let arguments = (call["args"] as? JSON) ?? [:]
                    summary = (arguments["summary"] as? String) ?? ""
                    reached = (arguments["reached"] as? Bool) ?? false
                    break steps
                }
                let done = await step(call)
                if let stop = done.ending { ending = stop; break steps }
                if let part = done.part { results.append(part) }
            }
            contents.append(["role": "user", "parts": results])
            Self.forgetOldPictures(&contents)
        }
        return end(ending, summary: summary, reached: reached)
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

    static func forgetOldPictures(_ contents: inout [JSON]) {
        var kept = 0
        for index in contents.indices.reversed() {
            guard var parts = contents[index]["parts"] as? [JSON], parts.contains(where: { $0["functionResponse"] != nil }) else { continue }
            kept += 1
            guard kept > 3 else { continue }
            for part in parts.indices {
                guard var response = parts[part]["functionResponse"] as? JSON else { continue }
                response["parts"] = nil
                parts[part]["functionResponse"] = response
            }
            contents[index]["parts"] = parts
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
                let reply = try? await Vertex.generate(model: Config.workerModel, body: [
                    "contents": [["role": "user", "parts": [["text": "Click the text \"\(target.text)\"."], image(jpeg)]]],
                    "tools": [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]],
                ])
                seconds += Date().timeIntervalSince(began)
                asked += 1
                let arguments = (((reply.flatMap(Vertex.content)?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first?["args"] as? JSON) ?? [:]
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
            let reply = try? await Vertex.generate(model: Config.workerModel, body: [
                "contents": [["role": "user", "parts": [["text": "Click the \(target.role) named \"\(target.name)\" in the app \(front.localizedName ?? "")."], image(shot)]]],
                "tools": [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]],
            ])
            total += Date().timeIntervalSince(began)
            let call = ((reply.flatMap(Vertex.content)?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first
            let arguments = (call?["args"] as? JSON) ?? [:]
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

    static func look(_ question: String) async -> JSON {
        guard let captured = try? await Screen.captureImage(maxWidth: 2560),
              let shot = Lasso.shared.markIfRecent(captured.image, displayID: captured.displayID, quality: 0.85)
                ?? NSBitmapImageRep(cgImage: captured.image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            return ["error": "I can't see the screen right now."]
        }
        do {
            let reply = try await Vertex.generate(model: Config.workerModel, body: [
                "systemInstruction": ["parts": [["text": "You read a screenshot of the user's Mac for a voice assistant. Answer the question from what is visible, exactly and briefly: quote text and numbers as written, name the app and window you read them from, and say plainly when the answer is not on screen. Plain sentences, no markdown."]]],
                "contents": [["role": "user", "parts": [["text": question], image(shot)]]],
                "generationConfig": quick,
            ])
            let answer = Vertex.text(of: Vertex.content(of: reply)).trimmingCharacters(in: .whitespacesAndNewlines)
            looks += 1
            Log.write("screen question handed to \(Config.workerModel): \(question.prefix(80)) -> \(answer.prefix(120))")
            return answer.isEmpty ? ["error": "No answer came back."] : ["ok": true, "answer": answer]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    private static let quick: JSON = ["thinkingConfig": ["thinkingLevel": "LOW"]]

    static let tools: [JSON] = [
        ["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]],
        ["functionDeclarations": [
            ["name": "zoom", "description": "Look closer at one part of the screen before acting on a small or crowded target. Returns that region enlarged.",
             "parameters": ["type": "OBJECT", "properties": ["x1": ["type": "NUMBER"], "y1": ["type": "NUMBER"], "x2": ["type": "NUMBER"], "y2": ["type": "NUMBER"]],
                            "required": ["x1", "y1", "x2", "y2"]]],
            ["name": "finish", "description": "Call when the goal is reached, or when it cannot be reached.",
             "parameters": ["type": "OBJECT", "properties": ["summary": ["type": "STRING", "description": "One sentence: what you did, or what stopped you"],
                                                               "reached": ["type": "BOOLEAN"]], "required": ["summary", "reached"]]],
        ]],
    ]

    static let instruction = """
        You drive this Mac for its user toward one goal, one action at a time. After every action you get a fresh screenshot; act only on what it shows.
        Coordinates run from 0 to 1000 from the left and the top of the screenshot. Aim at the middle of the control.
        This is macOS. In hotkey use the names cmd, ctrl, option, shift, return, escape, tab, space, delete, up, down, left, right and single letters.
        Before clicking a small or crowded target such as a tab, a toolbar icon or a menu row, call zoom on its area and read the enlarged picture.
        Before typing, check that the right window and the right field have focus. Click the field first when you are not sure.
        After each action, check on the new screenshot that it did what you meant. Never repeat an action that changed nothing: try another way.
        Stop and call finish with reached false when a dialog asks for a decision, a password or a payment, or when the goal needs a choice only the user can make.
        Do not send messages, delete things or buy anything unless the goal says so in those words.
        Call finish as soon as the goal is reached.
        """
}

final class InputHold {
    var escape: () -> Void = {}
    var moved: (Double) -> Void = { _ in }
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
            let dx = Double(event.getIntegerValueField(.mouseEventDeltaX)), dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
            let verdict = InputHold.verdict(type: type, own: event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
                                            key: event.getIntegerValueField(.keyboardEventKeycode), still: dx == 0 && dy == 0)
            if verdict.escape { hold.escape() }
            if verdict.moved { hold.moved(hypot(dx, dy)) }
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
