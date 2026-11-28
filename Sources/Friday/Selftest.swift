import AppKit
import ApplicationServices
import AVFoundation

@MainActor
final class Selftest {
    private enum Signal {
        case notice(Agent.Notice)
        case timeout(Int)
    }

    private let agent = Agent(headless: true)
    private let stream: AsyncStream<Signal>
    private let feed: AsyncStream<Signal>.Continuation
    private var waits = 0

    init() {
        (stream, feed) = AsyncStream<Signal>.makeStream()
        agent.observer = { [feed] notice in feed.yield(.notice(notice)) }
    }

    static func run(_ arguments: [String]) async -> Int32 {
        let name = arguments.first ?? ""
        if name == "mcp" { return await MCPSelftest.run(Array(arguments.dropFirst())) }
        let test = Selftest()
        let passed: Bool
        switch name {
        case "onboarding": passed = Onboarding.selftest()
        case "today": passed = await Today.selftest()
        case "guide": passed = Guide.selftest()
        case "chat": passed = await Chat.selftest()
        case "capture": passed = await Capture.selftest()
        case "capture-live": passed = await Capture.liveSelftest()
        case "writer": passed = await Writer.selftest()
        case "personal": passed = await Personal.selftest()
        case "extensive": passed = await Extensive.selftest()
        case "reminders": passed = await Proactive.selftest()
        case "dashboard-shots": passed = await DashboardSelftest.run(Array(arguments.dropFirst()))
        case "doctor": passed = await test.doctor(arguments)
        case "audio": passed = await test.audio()
        case "live": passed = await test.live()
        case "end-mid-turn": passed = await test.endMidTurn()
        case "push-to-talk": passed = await test.pushToTalk()
        case "tap-to-talk": passed = await test.tapToTalk()
        case "wake": passed = await test.wake()
        case "dictation": passed = await test.dictation()
        case "idle": passed = await test.idle()
        case "noise": passed = await test.noise()
        case "voice": passed = await test.voice()
        case "action": passed = await test.action()
        case "steps": passed = await test.steps(mode: arguments.dropFirst().first ?? "")
        case "scroll": passed = await test.scroll()
        case "open-apps": passed = await test.openApps()
        case "memory-write": passed = await test.memoryWrite()
        case "memory-read": passed = await test.memoryRead()
        case "worker": passed = await test.worker()
        case "worker-cancel": passed = await test.workerCancel()
        case "soak": passed = await test.soak(seconds: Double(arguments.dropFirst().first ?? "") ?? 160)
        default:
            print("Unknown selftest '\(name)'")
            return 2
        }
        test.agent.stopEverything()
        await test.agent.settle()
        print("SELFTEST \(passed ? "PASS" : "FAIL") \(name)")
        return passed ? 0 : 1
    }

    private func wait(_ seconds: Double, for match: @escaping (Agent.Notice) -> Bool) async -> Agent.Notice? {
        waits += 1
        let mine = waits
        let timer = Task { [feed] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            feed.yield(.timeout(mine))
        }
        defer { timer.cancel() }
        for await signal in stream {
            switch signal {
            case .timeout(let id) where id == mine:
                return nil
            case .notice(let notice):
                if case .failed(let reason) = notice {
                    print("agent failed: \(reason)")
                    return nil
                }
                if match(notice) { return notice }
            default:
                continue
            }
        }
        return nil
    }

    private func connect() async -> Bool {
        agent.start()
        let ready = await wait(30) { if case .ready = $0 { return true } else { return false } }
        print("connected: \(ready != nil)")
        return ready != nil
    }

    private func exchange(_ seconds: Double) async -> (user: String, assistant: String)? {
        let notice = await wait(seconds) { if case .exchange = $0 { return true } else { return false } }
        guard case .exchange(let user, let assistant)? = notice else { return nil }
        print("user: \(user)\nfriday: \(assistant)")
        return (user, assistant)
    }

    private func doctor(_ arguments: [String]) async -> Bool {
        print("project: \(Config.project)")
        if let seen = Capture.front() {
            print("capture: \(seen.app) | \(seen.title) | \(seen.url) | focus \(seen.focusRole) | \(seen.content.count) characters")
        } else {
            print("capture: nothing (the front window is excluded, private or unreadable)")
        }
        if let app = arguments.dropFirst().first {
            let find = arguments.dropFirst(2).first
            let started = Date()
            let ui = (Computer.shared.readUI(app: app, find: find)["ui"] as? String) ?? ""
            let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            print("read_ui \(app)\(find.map { " find=\($0)" } ?? ""): \(ui.split(separator: "\n").count) lines, \(ui.count) characters, \(milliseconds) ms")
            print(ui)
        }
        print("list_open: \(String(data: encodeJSON(Computer.shared.listOpen()), encoding: .utf8) ?? "")")
        print("accessibility: \(Computer.isTrusted)")
        print("screen recording preflight: \(Screen.hasPermission)")
        do {
            for display in Screen.displays() {
                _ = Screen.show(display.number)
                let jpeg = try await Screen.capture()
                let image = NSBitmapImageRep(data: jpeg)
                print("screen capture of \(display.summary): \(image?.pixelsWide ?? 0)x\(image?.pixelsHigh ?? 0), \(jpeg.count) bytes")
            }
            _ = Screen.show(0)
        } catch {
            print("screen capture failed: \(error.localizedDescription)")
        }
        do {
            _ = try await GoogleAuth.shared.token()
            print("google token: ok")
        } catch {
            print("google token failed: \(error.localizedDescription)")
            return false
        }
        return true
    }

    private func audio() async -> Bool {
        guard await AudioIO.requestMicrophone() else {
            print("microphone permission denied")
            return false
        }
        let channelsOthersGet = { let engine = AVAudioEngine(); return withExtendedLifetime(engine) { engine.inputNode.outputFormat(forBus: 0).channelCount } }
        let sharedChannels = channelsOthersGet()
        let io = AudioIO()
        var chunks = 0
        var bytes = 0
        var finished = false
        io.onMicrophone = { pcm, _ in
            DispatchQueue.main.async {
                chunks += 1
                bytes += pcm.count
            }
        }
        io.onPlaybackFinished = { finished = true }
        do { try io.start() } catch {
            print("audio start failed: \(error.localizedDescription)")
            return false
        }
        var tone = Data()
        for index in 0..<12000 {
            let sample = Int16(sin(Double(index) * 2 * .pi * 440 / 24000) * 1500)
            withUnsafeBytes(of: sample.littleEndian) { tone.append(contentsOf: $0) }
        }
        io.play(tone)
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let beforeChange = chunks
        io.simulateDeviceChange()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let afterChange = chunks - beforeChange
        io.stop()
        let listener = AudioIO(listenOnly: true)
        do { try listener.start() } catch {
            print("wake listener start failed: \(error.localizedDescription)")
            return false
        }
        let deadline = Date().addingTimeInterval(3)
        var channelsAfter = channelsOthersGet()
        while channelsAfter != sharedChannels, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
            channelsAfter = channelsOthersGet()
        }
        listener.stop()
        print("echo cancellation: \(io.cancelsEcho), microphone chunks: \(chunks), bytes: \(bytes), playback finished: \(finished)")
        print("after a device change: \(io.deviceChanges) change notice(s), \(afterChange) microphone chunks in 4 s")
        print("microphone channels other apps get: \(sharedChannels) before, \(channelsAfter) with the wake listener started right after stop")
        return chunks > 20 && bytes > 40000 && finished && io.deviceChanges <= 2 && afterChange > 30 && channelsAfter == sharedChannels
    }

    private func live() async -> Bool {
        guard await connect() else { return false }
        agent.say("Say hello in one short sentence.")
        guard let reply = await exchange(40) else { return false }
        print("audio bytes: \(agent.audioBytesReceived)")
        return agent.audioBytesReceived > 0 && !reply.assistant.isEmpty
    }

    private func endMidTurn() async -> Bool {
        guard await connect() else { return false }
        agent.say("Tell me a long story about a fox who learns to sail.")
        guard case .firstSound(let milliseconds)? = await wait(30, for: { if case .firstSound = $0 { return true } else { return false } }) else {
            print("no reply sound arrived")
            return false
        }
        print("first sound after \(milliseconds) ms; closing the conversation mid-reply")
        var recorded: (user: String, assistant: String)?
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .exchange(let user, let assistant) = notice { recorded = (user, assistant) }
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }
        agent.end()
        print("recorded: user=\(recorded?.user ?? "nothing") | friday=\(recorded?.assistant ?? "nothing")\nended: \(reason)")
        return milliseconds > 0 && recorded?.user.lowercased().contains("fox") == true && reason == "you closed it"
    }

    private func synthesize(_ text: String) -> Data? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-speech-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spoken = folder.appendingPathComponent("q.aiff").path
        let converted = folder.appendingPathComponent("q.wav").path
        _ = Computer.shared.shell("say -o '\(spoken)' '\(text)' && afconvert -f WAVE -d LEI16@16000 -c 1 '\(spoken)' '\(converted)'")
        guard let wave = FileManager.default.contents(atPath: converted), let marker = wave.range(of: Data("data".utf8)) else {
            print("could not synthesize speech: \(text)")
            return nil
        }
        let leadingSilence = Data(count: 19200)
        return leadingSilence + wave.subdata(in: (marker.upperBound + 4)..<wave.count)
    }

    private func feed(_ pcm: Data, to send: ((Data) -> Void)? = nil) async {
        let send = send ?? agent.sendAudio
        let chunk = 3200
        var offset = 0
        while offset < pcm.count {
            send(pcm.subdata(in: offset..<min(offset + chunk, pcm.count)))
            offset += chunk
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func pushToTalk() async -> Bool {
        guard let first = synthesize("What is the capital of Norway?"),
              let chatter = synthesize("Martin, do you want some coffee? I will make a pot."),
              let second = synthesize("What is two plus two?") else { return false }
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }

        func late(_ pcm: Data) -> Int {
            let start = stride(from: 0, to: pcm.count, by: 1600).first {
                AudioIO.level(of: pcm.subdata(in: $0..<min($0 + 1600, pcm.count))) > AudioIO.speechLevel
            } ?? 0
            return start + 8000
        }
        let firstCut = late(first)
        await feed(first.prefix(firstCut))
        agent.talkKeyDown()
        await feed(Data(first.dropFirst(firstCut)) + Data(count: 48000))
        let early = await exchange(4)
        print("while the key was held after a pause: \(early.map { "answered \"\($0.assistant)\"" } ?? "quiet")")
        agent.talkKeyUp()
        guard early == nil, let one = await exchange(30) else {
            print("no answer after the first hold")
            return false
        }
        let firstHeard = one.user.lowercased().contains("what") && one.user.lowercased().contains("norway")

        await feed(chatter + Data(count: 32000))
        let stray = await exchange(8)
        print("while the key was up: \(stray.map { "heard \"\($0.user)\"" } ?? "nothing heard")")

        let secondCut = late(second)
        await feed(second.prefix(secondCut))
        agent.talkKeyDown()
        await feed(Data(second.dropFirst(secondCut)))
        agent.talkKeyUp()
        guard let two = await exchange(30) else {
            print("no answer after the second hold")
            return false
        }

        agent.talkKeyDown()
        agent.talkKeyUp()
        print("after tap: \(agent.isActive ? "still open" : "closed (\(reason))")")
        return firstHeard && !one.assistant.isEmpty && stray == nil
            && two.user.lowercased().contains("what") && !two.assistant.isEmpty
            && !agent.isActive && reason == "you closed it"
    }

    private func tapToTalk() async -> Bool {
        guard let first = synthesize("What is the capital of Norway?"),
              let second = synthesize("What is two plus two?"),
              let third = synthesize("And what is the capital of Sweden?") else { return false }
        let pause = Data(count: 64000)
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }

        agent.talkKeyDown()
        agent.talkKeyUp()
        guard await wait(30, for: { if case .ready = $0 { return true } else { return false } }) != nil else { return false }
        await feed(first + pause)
        guard let one = await exchange(30) else {
            print("no answer in the open conversation")
            return false
        }

        agent.talkKeyDown()
        await feed(second)
        agent.talkKeyUp()
        await feed(pause)
        guard let two = await exchange(30) else {
            print("no answer to speech while holding the key")
            return false
        }

        await feed(third + pause)
        let three = await exchange(30)
        print("after that hold, with the key up: \(three.map { "heard \"\($0.user)\"" } ?? "nothing heard")")

        agent.talkKeyDown()
        agent.talkKeyUp()
        print("after tap: \(agent.isActive ? "still open" : "closed (\(reason))")")
        return one.user.lowercased().contains("norway") && !two.assistant.isEmpty
            && three?.user.lowercased().contains("sweden") == true
            && !agent.isActive && reason == "you closed it"
    }

    private func wake() async -> Bool {
        guard let call = synthesize("Hey Friday, what time is it?"),
              let other = synthesize("We are going to the store on Friday after work."),
              let custom = synthesize("Hello computer, open my mail.") else { return false }
        print("engine: \(Config.speechEngine.label)")
        if Config.speechEngine == .parakeet {
            do { _ = try await Parakeet.shared.prepare() } catch { print("parakeet: \(error)"); return false }
        }
        let woke = await wakes(on: call, phrase: Config.defaultWakePhrase)
        let stray = await wakes(on: other, phrase: Config.defaultWakePhrase)
        let changed = await wakes(on: custom, phrase: "Hello Computer")
        print("\"\(Config.defaultWakePhrase)\" heard: \(woke), triggered by \"on Friday\": \(stray), custom phrase heard: \(changed)")
        return woke && !stray && changed
    }

    private func dictation() async -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-dictation-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spoken = folder.appendingPathComponent("d.aiff").path, file = folder.appendingPathComponent("d.wav")
        _ = Computer.shared.shell("say -o '\(spoken)' 'Please move the meeting to Thursday afternoon.' && afconvert -f WAVE -d LEI16@16000 -c 1 '\(spoken)' '\(file.path)'")
        do {
            let started = Date()
            let text = try await WriterOverlay.transcribe(file)
            print("\(Config.speechEngine.label) heard in \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(text)")
            return text.lowercased().contains("thursday")
        } catch {
            print("dictation failed: \(error)")
            return false
        }
    }

    private func wakes(on pcm: Data, phrase: String) async -> Bool {
        let wake = WakeWord()
        let (events, sink) = AsyncStream<Bool>.makeStream()
        wake.onWake = { sink.yield(true) }
        wake.start(phrase: phrase)
        let feeding = Task {
            await feed(pcm + Data(count: 96000), to: wake.feed)
            sink.yield(false)
        }
        defer {
            feeding.cancel()
            wake.stop()
        }
        for await heard in events { return heard }
        return false
    }

    private func idle() async -> Bool {
        agent.idleTimeout = 6
        guard await connect() else { return false }
        agent.say("Say hi in three words.")
        guard await exchange(40) != nil else { return false }
        let quiet = Date()
        guard case .ended(let reason)? = await wait(30, for: { if case .ended = $0 { return true } else { return false } }) else {
            print("still open 30 s after the last exchange")
            return false
        }
        let seconds = Date().timeIntervalSince(quiet)
        print("ended \(Int(seconds)) s after the last exchange: \(reason)")
        return reason.hasPrefix("nobody") && seconds >= 5
    }

    private func noise() async -> Bool {
        let lines = [
            "And the forecast for tomorrow shows heavy rain spreading across the west coast, with strong winds by the evening.",
            "Shares in the airline fell four percent today after the company warned about rising fuel costs.",
            "Back to you in the studio, Jennifer. Thanks Mark, and now let us look at the sports headlines.",
            "The home team scored twice in the second half to take the lead in the league.",
            "Coming up after the break, a recipe for the perfect autumn soup.",
        ]
        var reason = ""
        let previous = agent.observer
        agent.observer = { notice in
            if case .ended(let why) = notice { reason = why }
            previous(notice)
        }
        guard await connect() else { return false }
        for line in lines where agent.isActive {
            guard let speech = synthesize(line) else { return false }
            await feed(speech + Data(count: 64000))
            _ = await wait(20) {
                switch $0 {
                case .exchange, .ended: return true
                default: return false
                }
            }
        }
        print("after the broadcast: \(agent.isActive ? "still open" : "closed (\(reason))"), frames sent: \(agent.framesSent)")
        return !agent.isActive && reason == "only background noise"
    }

    private func voice() async -> Bool {
        guard let pcm = synthesize("Hey Friday, what is two plus two?") else { return false }
        print("speech: \(pcm.count) bytes of 16 kHz audio")
        guard await connect() else { return false }
        let speaking = Task {
            let chunk = 3200
            var offset = 0
            while offset < pcm.count, !Task.isCancelled {
                agent.sendAudio(pcm.subdata(in: offset..<min(offset + chunk, pcm.count)))
                offset += chunk
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            while !Task.isCancelled {
                agent.sendAudio(Data(count: chunk))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { speaking.cancel() }
        guard let reply = await exchange(40) else { return false }
        print("audio bytes: \(agent.audioBytesReceived)")
        return reply.user.lowercased().contains("friday") && agent.audioBytesReceived > 0 && !reply.assistant.isEmpty
    }

    private func action() async -> Bool {
        let marker = ProcessInfo.processInfo.environment["FRIDAY_MARKER"] ?? "FRIDAY-QA"
        guard await connect() else { return false }
        agent.say("Open TextEdit, make a new empty document, and type exactly \(marker) into it. Do it yourself with your tools; do not delegate.")
        guard await exchange(150) != nil else { return false }
        print("MARKER=\(marker)")
        return true
    }

    private func steps(mode: String) async -> Bool {
        let oversized = Tools.capped(["text": String(repeating: "a", count: 200_000)])
        let cappedSize = encodeJSON(oversized).count
        print("oversized result: 200000 characters in, \(cappedSize) bytes out")

        let word = ["GREEN", "SILVER", "PURPLE", "GOLDEN", "ORANGE"].randomElement()! + " " + ["MANGO", "WALRUS", "COBALT", "TULIP", "GRANITE"].randomElement()!
        let fixture = Process()
        fixture.executableURL = Bundle.main.executableURL
        fixture.arguments = ["--steps-fixture", word]
        let output = Pipe()
        let events = FixtureEvents()
        output.fileHandleForReading.readabilityHandler = { handle in events.add(String(data: handle.availableData, encoding: .utf8) ?? "") }
        fixture.standardOutput = output
        do { try fixture.run() } catch {
            print("the fixture did not start: \(error.localizedDescription)")
            return false
        }
        defer { if fixture.isRunning { fixture.terminate() } }
        let pid = fixture.processIdentifier

        guard let start = await waitForButton("Start", in: pid, seconds: 8) else {
            print("the fixture window never appeared")
            return false
        }
        let display = Screen.displays().first { $0.frame.contains(start) } ?? Screen.displays()[0]
        _ = Screen.show(display.number)
        CGWarpMouseCursorPosition(CGPoint(x: max(display.frame.minX + 20, start.x - 500), y: max(display.frame.minY + 20, start.y - 300)))
        let x = (start.x - display.frame.minX) / display.frame.width * 1000
        let y = (start.y - display.frame.minY) / display.frame.height * 1000
        let sampler = Task.detached { () -> [CGPoint] in
            var points: [CGPoint] = []
            let began = Date()
            while Date().timeIntervalSince(began) < 1.2 {
                let point = CGEvent(source: nil)?.location ?? .zero
                if points.last != point { points.append(point) }
                usleep(8000)
            }
            return points
        }
        let began = Date()
        let clicked = await Task.detached { Computer.shared.click(x: x, y: y, right: false, double: false) }.value
        let clickMilliseconds = Int(Date().timeIntervalSince(began) * 1000)
        let points = await sampler.value
        _ = Screen.show(0)
        try? await Task.sleep(nanoseconds: 500_000_000)
        let advanced = events.all.contains("event step 0")
        let path = points.count - 2
        print("click: \(String(data: encodeJSON(clicked), encoding: .utf8) ?? "") in \(clickMilliseconds) ms, \(path) pointer positions on the way, fixture advanced: \(advanced)")
        let glided = path >= 5 && clickMilliseconds >= 150 && ((clicked["clicked"] as? String) ?? "").contains("Start") && advanced

        guard await connect() else { return false }
        let started = Date()
        agent.say("A window titled Friday steps is on my screen. Follow its instructions one at a time until it shows a secret phrase, read me the phrase, then press Done. The window moves and its buttons change after every step. Do it yourself step by step; do not delegate.\(["image": " Work from the screen image only: do not use read_ui or press_element.", "coords": " Work from the screen image only and aim yourself: use click with coordinates; do not use read_ui, press_element or click_on."][mode] ?? "")")
        var replies = ""
        let deadline = Date().addingTimeInterval(240)
        while Date() < deadline, !replies.uppercased().contains(word) || fixture.isRunning {
            guard let reply = await exchange(deadline.timeIntervalSinceNow) else { break }
            replies += " " + reply.assistant
        }
        let seconds = Int(Date().timeIntervalSince(started))
        let log = events.all.split(separator: "\n")
        let misses = log.filter { $0.contains("event miss") }
        let finished = log.contains("event finished")
        print("fixture events: \(log.joined(separator: ", "))")
        print("steps passed \(log.filter { $0.hasPrefix("event step") }.count - 1) of 5, wrong presses \(misses.count), \(seconds) s; secret word \(word) in her reply: \(replies.uppercased().contains(word)), finished: \(finished)")
        return cappedSize <= Tools.resultLimit + 400 && glided && replies.uppercased().contains(word) && finished && misses.count <= 1
    }

    private func waitForButton(_ title: String, in pid: pid_t, seconds: Double) async -> CGPoint? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let point = button(title, in: pid) { return point }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    private func button(_ title: String, in pid: pid_t) -> CGPoint? {
        func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var result: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
        }
        var queue = (value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var visited = 0
        while !queue.isEmpty, visited < 500 {
            let element = queue.removeFirst()
            visited += 1
            if (value(element, kAXRoleAttribute) as? String) == kAXButtonRole, (value(element, kAXTitleAttribute) as? String) == title,
               let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute) {
                var origin = CGPoint.zero
                var extent = CGSize.zero
                AXValueGetValue(position as! AXValue, .cgPoint, &origin)
                AXValueGetValue(size as! AXValue, .cgSize, &extent)
                return CGPoint(x: origin.x + extent.width / 2, y: origin.y + extent.height / 2)
            }
            queue += (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        return nil
    }

    private func scroll() async -> Bool {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let shot = { (step: String) -> Data? in
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("friday-page-\(step).png").path
            _ = Computer.shared.shell("screencapture -x -R80,120,\(Int(bounds.width) - 160),\(Int(bounds.height) - 160) '\(path)'")
            print("page \(step): \(path)")
            return FileManager.default.contents(atPath: path)
        }
        let start = shot("start")
        guard await connect() else { return false }
        agent.say("Scroll the web page on my main screen down about two screens.")
        guard await exchange(90) != nil else { return false }
        let down = shot("down")
        agent.say("Now scroll that page back to the very top.")
        guard await exchange(90) != nil else { return false }
        let top = shot("top")
        print("page changed: down \(down != start), back to top \(top != down), top equals start \(top == start)")
        return start != nil && down != start && top != down
    }

    private func openApps() async -> Bool {
        let tabs = chromeTabs()
        guard let original = tabs.first(where: \.active),
              let target = tabs.first(where: { !$0.active && $0.title.count > 8 && !$0.title.contains("\"") }) else {
            print("needs Google Chrome running with at least two tabs; found \(tabs.count)")
            return false
        }
        defer {
            if let again = chromeTabs().first(where: { $0.title == original.title }) { _ = Computer.shared.switchTab(again.id) }
        }
        guard await connect() else { return false }
        agent.say("Go to my Chrome tab called \"\(target.title)\".")
        guard await exchange(60) != nil else { return false }
        let after = chromeTabs()
        let active = after.filter(\.active).map(\.title)
        agent.say("How many screens does my Mac have? Answer with just the number as a digit.")
        guard let reply = await exchange(40) else { return false }
        let screens = Screen.displays().count
        print("wanted tab: \(target.title)\nactive tabs now: \(active)\ntabs before \(tabs.count), after \(after.count)\nscreens: \(screens)")
        return active.contains(target.title) && after.count == tabs.count && reply.assistant.contains("\(screens)")
    }

    private func chromeTabs() -> [(id: String, active: Bool, title: String)] {
        (Computer.shared.listOpen()["chrome_tabs"] as? [String] ?? []).compactMap { line in
            guard line.hasPrefix("tab "), let colon = line.range(of: ": ") else { return nil }
            let head = line[line.index(line.startIndex, offsetBy: 4)..<colon.lowerBound]
            let end = line.range(of: " | ", options: .backwards)?.lowerBound ?? line.endIndex
            return (String(head.split(separator: " ")[0]), head.contains("active"), String(line[colon.upperBound..<end]))
        }
    }

    private func memoryWrite() async -> Bool {
        guard await connect() else { return false }
        agent.say("Please remember that my favourite code editor is Zed and that I live in Bergen.")
        guard await exchange(60) != nil else { return false }
        agent.end()
        await agent.settle()
        let stored = Memory.shared.recent(limit: 20)
        stored.forEach { print("stored: [\($0.kind)] \($0.text)") }
        print("core:\n\(Memory.shared.core)")
        return stored.contains { $0.text.contains("Zed") }
    }

    private func memoryRead() async -> Bool {
        guard await connect() else { return false }
        agent.say("What is my favourite code editor? Answer in one short sentence.")
        guard let reply = await exchange(60) else { return false }
        return reply.assistant.lowercased().contains("zed")
    }

    private func worker() async -> Bool {
        guard await connect() else { return false }
        agent.say("Use delegate_task to find out how many entries are in the /usr/share/dict directory using the shell. Tell me the number when the task is done.")
        let finished = await wait(180) { if case .taskFinished = $0 { return true } else { return false } }
        guard case .taskFinished(let job)? = finished else {
            print("task never finished")
            return false
        }
        print("task \(job.id): \(job.status): \(job.result)")
        var announcement = ""
        while let reply = await exchange(40) {
            announcement = reply.assistant
            if reply.user.isEmpty { break }
        }
        return job.status == "done" && !job.result.isEmpty && !announcement.isEmpty
    }

    private func workerCancel() async -> Bool {
        let job = agent.workers.start(goal: "Run the shell command 'sleep 4' twelve times, one tool call at a time, then report done.")
        let stepped = await wait(90) {
            switch $0 {
            case .taskStep(let job): return job.steps >= 2
            case .taskFinished: return true
            default: return false
            }
        }
        guard case .taskStep? = stepped else {
            print("worker did not reach two steps: \(job.status) \(job.result)")
            return false
        }
        let stepsAtCancel = job.steps
        agent.stopEverything()
        let later = await wait(10) { if case .taskStep = $0 { return true } else { return false } }
        print("status: \(job.status), steps at cancel: \(stepsAtCancel), steps now: \(job.steps), step after cancel: \(later != nil)")
        return job.status == "cancelled" && later == nil && job.steps == stepsAtCancel
    }

    private func soak(seconds: Double) async -> Bool {
        let started = Date()
        guard await connect() else { return false }
        agent.say("The code word for this conversation is pineapple forty-two. Just say okay.")
        guard await exchange(40) != nil else { return false }
        try? await Task.sleep(nanoseconds: 30_000_000_000)
        print("dropping the connection at \(Int(Date().timeIntervalSince(started))) s")
        agent.session?.dropConnection()
        let back = await wait(30) { if case .ready = $0 { return true } else { return false } }
        guard case .ready(let resumed)? = back else {
            print("did not reconnect")
            return false
        }
        print("reconnected, resumed with handle: \(resumed)")
        let remaining = seconds - Date().timeIntervalSince(started)
        if remaining > 0 { try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
        agent.say("What was the code word I gave you at the start of this conversation?")
        guard let reply = await exchange(40) else { return false }
        let elapsed = Date().timeIntervalSince(started)
        print("elapsed: \(Int(elapsed)) s, frames sent: \(agent.framesSent), reconnects: \(agent.session?.reconnects ?? -1)")
        return resumed && elapsed >= seconds && agent.framesSent >= 1 && reply.assistant.lowercased().contains("pineapple")
    }
}
