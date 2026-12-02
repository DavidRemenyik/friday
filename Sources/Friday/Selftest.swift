import AppKit
import FridayUI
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
        case "startup": passed = LaunchAtLogin.selftest()
        case "updater": passed = await Updater.selftest()
        case "provider": passed = await Provider.selftest()
        case "skills": passed = await Skills.selftest()
        case "friday-onboarding": passed = test.fridayOnboarding()
        case "voice-preview": passed = Onboarding.previewSelftest()
        case "permissions": passed = await Permissions.selftest()
        case "today": passed = await Today.selftest()
        case "guide": passed = Guide.selftest()
        case "keyboard": passed = await Computer.selftest()
        case "chat": passed = await Chat.selftest()
        case "local": passed = await LocalSession.selftest()
        case "local-routing": passed = await LocalSession.routingSelftest()
        case "local-server": passed = await LocalServer.selftest()
        case "capture": passed = await Capture.selftest()
        case "capture-live": passed = await Capture.liveSelftest()
        case "writer": passed = await Writer.selftest()
        case "lessons": passed = await Lessons.selftest()
        case "manim": passed = await Manim.selftest()
        case "lasso": passed = Lasso.selftest(shot: arguments.dropFirst().first)
        case "lasso-live": passed = await test.lassoLive(saveMarked: arguments.dropFirst().first)
        case "screen": passed = await Screen.selftest()
        case "memory": passed = await Memory.selftest()
        case "reminders": passed = await Proactive.selftest()
        case "cloud-context": passed = await CloudContext.selftest()
        case "agent-bridge": passed = await AgentBridge.selftest()
        case "dashboard": passed = await DashboardSelftest.selftest()
        case "dashboard-shot": passed = await DashboardSelftest.shot(Array(arguments.dropFirst()))
        case "chat-shots": passed = await ChatWindow.shots(Array(arguments.dropFirst()))
        case "doctor": passed = await test.doctor(arguments)
        case "audio": passed = await test.audio()
        case "live": passed = await test.live()
        case "web-search": passed = await test.webSearch()
        case "end-mid-turn": passed = await test.endMidTurn()
        case "push-to-talk": passed = await test.pushToTalk()
        case "open-talk": passed = await test.openTalk()
        case "wake": passed = await test.wake()
        case "dictation": passed = await test.dictation()
        case "idle": passed = await test.idle()
        case "noise": passed = await test.noise()
        case "voice": passed = await test.voice()
        case "action": passed = await test.action()
        case "steps": passed = await test.steps()
        case "takeover": passed = await test.takeOver() && Agent.refusalSelftest()
        case "refusal": passed = Agent.refusalSelftest()
        case "aim": passed = await TakeOver.aimSelftest(images: Array(arguments.dropFirst()))
        case "ask-screen": passed = await test.askScreen()
        case "draw-aloud": passed = await test.drawAloud(arguments.dropFirst().first ?? "Draw a ring around the Save button on my screen.")
        case "scroll": passed = await test.scroll()
        case "open-apps": passed = await test.openApps()
        case "memory-write": passed = await test.memoryWrite()
        case "memory-read": passed = await test.memoryRead()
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

    private func fridayOnboarding() -> Bool {
        guard FridayOnboardingState.selftest() else {
            print("friday-onboarding: base state selftest failed")
            return false
        }

        let hooksState = FridayOnboardingState()
        var chosenPlan: String?
        var pickedDiscovery: (String, String?)?
        var chosenSkills: [String]?
        hooksState.onPlanChosen = { chosenPlan = $0 }
        hooksState.onDiscoveryPicked = { pickedDiscovery = ($0, $1) }
        hooksState.onSkillsChosen = { chosenSkills = $0 }

        hooksState.jump(to: .whereHeardAbout)
        hooksState.pickedDiscoveryChannel = .other
        hooksState.otherDiscoveryDetail = "Hacker News"
        hooksState.advancePreSignIn()
        guard pickedDiscovery?.0 == "other", pickedDiscovery?.1 == "Hacker News" else {
            print("friday-onboarding: onDiscoveryPicked mismatch: \(String(describing: pickedDiscovery))")
            return false
        }

        hooksState.jump(to: .skillSelection)
        hooksState.selectedSkillIDs = ["apple-notes", "notion", "spotify"]
        hooksState.unavailableSkillIDs = ["notion"]
        hooksState.advancePreSignIn()
        guard chosenSkills == ["apple-notes", "spotify"] else {
            print("friday-onboarding: onSkillsChosen mismatch: \(String(describing: chosenSkills))")
            return false
        }

        hooksState.jump(to: .paywallPlans)
        hooksState.choosePlan(.pro)
        guard chosenPlan == "pro" else {
            print("friday-onboarding: onPlanChosen mismatch: \(String(describing: chosenPlan))")
            return false
        }

        let interviewState = FridayOnboardingState()
        var savedPairs: [(question: String, answer: String)] = []
        interviewState.onInterviewFinished = { pairs in
            savedPairs = pairs
            Onboarding.saveInterviewToMemory(pairs)
        }
        interviewState.jump(to: .fridayInterview)
        interviewState.submitInterviewAnswer("Building a Swift macOS voice assistant")
        interviewState.submitInterviewAnswer("Triaging email and PR reviews")
        interviewState.skipInterview()
        let recentNotes = Memory.shared.recent(limit: 10)
        let savedToMemory = savedPairs.count == 2
            && recentNotes.contains(where: { $0.text.contains("Building a Swift macOS voice assistant") })
            && recentNotes.contains(where: { $0.text.contains("Triaging email and PR reviews") })
        guard savedToMemory else {
            print("friday-onboarding: interview memory save failed (pairs=\(savedPairs.count), recent=\(recentNotes.count))")
            return false
        }

        let prevAppLang = Config.appLanguage
        let prevVoiceLang = Config.voiceLanguage
        defer {
            Config.appLanguage = prevAppLang
            Config.voiceLanguage = prevVoiceLang
        }
        Config.appLanguage = "fr"
        Config.voiceLanguage = "es"
        let voiceInst = Persona.instruction(chat: false)
        let chatInst = Persona.instruction(chat: true)
        let langOK = Config.appLanguage == "fr"
            && Config.voiceLanguage == "es"
            && voiceInst.contains("Speak Spanish.")
            && voiceInst.contains("Reply in French.")
            && chatInst.contains("Reply in French.")
            && LiveSession.speechLanguageCode(for: "es") == "es-US"
            && LiveSession.speechLanguageCode(for: "auto") == nil
        guard langOK else {
            print("friday-onboarding: language instruction/setup check failed")
            return false
        }

        var detector = TalkKey.ControlDoubleTap()
        let tap1Down = !detector.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        let tap1Up = !detector.flagsChanged(control: false, otherModifiers: false, time: 1.1)
        let tap2Down = !detector.flagsChanged(control: true, otherModifiers: false, time: 1.25)
        let tap2Up = detector.flagsChanged(control: false, otherModifiers: false, time: 1.32)

        var slow = TalkKey.ControlDoubleTap()
        _ = slow.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = slow.flagsChanged(control: false, otherModifiers: false, time: 1.1)
        _ = slow.flagsChanged(control: true, otherModifiers: false, time: 2.0)
        let slowRejected = !slow.flagsChanged(control: false, otherModifiers: false, time: 2.05)

        var chorded = TalkKey.ControlDoubleTap()
        _ = chorded.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = chorded.flagsChanged(control: false, otherModifiers: false, time: 1.05)
        _ = chorded.flagsChanged(control: true, otherModifiers: true, time: 1.15)
        let chordRejected = !chorded.flagsChanged(control: false, otherModifiers: false, time: 1.2)

        var interrupted = TalkKey.ControlDoubleTap()
        _ = interrupted.flagsChanged(control: true, otherModifiers: false, time: 1.0)
        _ = interrupted.flagsChanged(control: false, otherModifiers: false, time: 1.05)
        interrupted.otherKey()
        _ = interrupted.flagsChanged(control: true, otherModifiers: false, time: 1.15)
        let keyRejected = !interrupted.flagsChanged(control: false, otherModifiers: false, time: 1.2)

        guard tap1Down && tap1Up && tap2Down && tap2Up && slowRejected && chordRejected && keyRejected else {
            print("friday-onboarding: double-tap Control detection failed")
            return false
        }

        if let original = FridaySystemAudio.readOutputVolume() {
            defer { _ = FridaySystemAudio.restoreOutputVolume(original) }
            let target = original.percent == 50 ? 40 : 50
            let setOK = FridaySystemAudio.setOutputVolume(percent: target, unmute: true)
            let readBack = FridaySystemAudio.readOutputVolume()
            let volOK = setOK && readBack != nil && abs((readBack?.percent ?? -100) - target) <= 4 && readBack?.muted == false
            guard volOK else {
                print("friday-onboarding: CoreAudio volume set/read failed (target=\(target), read=\(String(describing: readBack)))")
                return false
            }
        }

        guard FridayOnboardingVariant(parsing: "animation") == .animation,
              FridayOnboardingVariant(parsing: "hologram") == .hologram,
              FridayOnboardingVariant(parsing: "unknown") == .hologram,
              FridayOnboardingVariant(parsing: nil) == .hologram,
              FridayOnboardingVariant.fromArguments(["Friday"]) == .hologram,
              FridayOnboardingVariant.fromArguments(["Friday", "--friday-variant", "animation"]) == .animation,
              FridayOnboardingVariant.fromArguments(["Friday", "--friday-variant", "bogus"]) == .hologram else {
            print("friday-onboarding: variant parsing/fallback failed")
            return false
        }

        let cueTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-variant-cues-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cueTestDir) }
        let cueRepo = cueTestDir.appendingPathComponent("repo", isDirectory: true)
        let cuesDir = cueRepo.appendingPathComponent("films-onboarding/cues", isDirectory: true)
        try? FileManager.default.createDirectory(at: cuesDir, withIntermediateDirectories: true)

        let animJSON = """
        [
          { "t": 2.0, "cue": "draw", "detail": { "playerCorner": "topRight", "program": "ring(320, 200, 120, 50, \\"Focus\\");", "description": "Circle target" } },
          { "t": 4.0, "cue": "writer", "detail": { "playerCorner": "bottomLeft", "text": "Hello from writer", "targetLabel": "Reply field" } },
          { "t": 6.0, "cue": "today", "detail": { "playerCorner": "bottomRight", "action": "open" } }
        ]
        """
        let holoJSON = """
        [
          { "t": 3.0, "cue": "today", "detail": { "playerCorner": "topLeft", "action": "toggle" } }
        ]
        """
        let legacyJSON = """
        [
          { "t": 5.0, "cue": "skipHint", "detail": { "playerCorner": "heroCenter", "hint": "Legacy fallback" } }
        ]
        """
        let animCueURL = cuesDir.appendingPathComponent("animation.json")
        let holoCueURL = cuesDir.appendingPathComponent("hologram.json")
        let legacyCueURL = cueRepo.appendingPathComponent("films-onboarding/cues.json")
        try? Data(animJSON.utf8).write(to: animCueURL)
        try? Data(holoJSON.utf8).write(to: holoCueURL)
        try? Data(legacyJSON.utf8).write(to: legacyCueURL)

        let animCues = FridayIntroVideoSchedule.resolvedCues(variant: .animation, repo: cueRepo, environment: [:])
        let holoCues = FridayIntroVideoSchedule.resolvedCues(variant: .hologram, repo: cueRepo, environment: [:])
        guard animCues.count == 3,
              case .draw(let drawProg, let drawLabel) = animCues[0].action,
              drawProg.contains("ring("), drawLabel == "Circle target",
              case .writer(let writerText, let writerTarget) = animCues[1].action,
              writerText == "Hello from writer", writerTarget == "Reply field",
              case .today(let todayAct) = animCues[2].action,
              todayAct == "open",
              holoCues.count == 1,
              case .today(let holoTodayAct) = holoCues[0].action,
              holoTodayAct == "toggle" else {
            print("friday-onboarding: per-variant cue decode mismatch")
            return false
        }

        try? FileManager.default.removeItem(at: holoCueURL)
        let fallbackCues = FridayIntroVideoSchedule.resolvedCues(variant: .hologram, repo: cueRepo, environment: [:])
        guard fallbackCues.count == 1, case .showSkipHint = fallbackCues[0].action else {
            print("friday-onboarding: legacy cues.json fallback failed")
            return false
        }

        let director = FridayLiveDesktopDirector.shared
        let prevExecutor = director.cueExecutor
        let prevActiveCues = director.activeCues
        defer {
            director.cueExecutor = prevExecutor
            director.activeCues = prevActiveCues
            director.reset(tearDownPanels: true)
        }
        var dispatched: [FridayVideoDemoAction] = []
        director.reset(tearDownPanels: true)
        director.activeCues = animCues
        director.cueExecutor = { cue, _ in
            dispatched.append(cue.action)
        }
        let dispatchState = FridayOnboardingState()
        dispatchState.variant = .animation
        dispatchState.cleanCaptureMode = true
        director.syncToPlaybackTime(7.0, state: dispatchState, liveDesktopPanels: false)
        guard dispatched == animCues.map(\.action) else {
            print("friday-onboarding: new cue kinds dispatch mismatch: \(dispatched)")
            return false
        }

        let expectedRepoCues: [(Double, String)] = [
            (5.0, "skipHint"),
            (20.0, "writer"),
            (25.5, "draw"),
            (36.0, "typeAndPoint"),
            (60.0, "openURL"),
            (67.0, "launchAgent"),
            (72.0, "progress"),
            (85.0, "launchAgent"),
            (95.0, "today"),
            (104.0, "showDock"),
            (110.0, "mailDraft"),
        ]
        let repoRoot = FridayAssetLoader.repositoryRoot()
        for variant in FridayOnboardingVariant.allCases {
            let fileURL = repoRoot.appendingPathComponent("films-onboarding/cues/\(variant.rawValue).json")
            if FileManager.default.fileExists(atPath: fileURL.path) {
                guard let data = try? Data(contentsOf: fileURL),
                      let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    print("friday-onboarding: failed to read cue table \(fileURL.path)")
                    return false
                }
                let actual: [(Double, String)] = raw.compactMap { item in
                    guard let t = (item["t"] as? NSNumber)?.doubleValue,
                          let kind = item["cue"] as? String else { return nil }
                    return (t, kind)
                }
                let matches = actual.count == expectedRepoCues.count && zip(actual, expectedRepoCues).allSatisfy { lhs, rhs in
                    abs(lhs.0 - rhs.0) < 0.001 && lhs.1 == rhs.1
                }
                guard matches else {
                    print("friday-onboarding: cue table mismatch for \(variant.rawValue): \(actual)")
                    return false
                }
            }
        }

        guard case .none = FridaySpatialStrokePhase.phase(at: 0.5),
              case .drawing(let drawP) = FridaySpatialStrokePhase.phase(at: 2.0), drawP > 0 && drawP < 1,
              case .holding = FridaySpatialStrokePhase.phase(at: 3.5),
              case .completing(let compP) = FridaySpatialStrokePhase.phase(at: 4.6), compP > 0 && compP < 1,
              case .none = FridaySpatialStrokePhase.phase(at: 5.5),
              case .drawing = FridaySpatialStrokePhase.phase(at: 7.0) else {
            print("friday-onboarding: spatial stroke phase check failed")
            return false
        }

        return true
    }

    private func doctor(_ arguments: [String]) async -> Bool {
        print("provider: \(Provider.shared.statusTitle) — \(Provider.shared.statusSubtitle)")
        if let seen = Capture.front() {
            print("capture: \(seen.app) | \(seen.title) | \(seen.url) | focus \(seen.focusRole) | \(seen.content.count) characters")
        } else {
            print("capture: nothing (the front window is excluded, private or unreadable)")
        }
        print("list_open: \(String(data: encodeJSON(Computer.shared.listOpen()), encoding: .utf8) ?? "")")
        print("front: \(Computer.shared.front())")
        if arguments.count >= 3, let x = Double(arguments[1]), let y = Double(arguments[2]) {
            print("at \(Int(x)), \(Int(y)): \(Computer.shared.describeElement(at: CGPoint(x: x, y: y)))")
        }
        await Permissions.shared.refresh()
        for kind in Permissions.Kind.allCases { print("\(kind.title): \(Permissions.shared[kind].rawValue)") }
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
            if Provider.shared.usesCloud {
                _ = try await Account.shared.idToken()
                print("friday cloud token: ok")
            } else {
                let status = try await Provider.shared.testConnection()
                print("provider check: \(status)")
            }
        } catch {
            print("provider check failed: \(error.localizedDescription)")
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
        do {
            async let first: Void = listener.startWhenReady()
            async let second: Void = listener.startWhenReady()
            _ = try await (first, second)
        } catch {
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

    private func webSearch() async -> Bool {
        guard await connect() else { return false }
        agent.say("Search the web right now for the latest released version of Bun and answer in one short sentence.")
        guard let searched = await exchange(45) else { return false }
        let queries = agent.webSearchQueries
        print("web search queries: \(queries)")
        agent.say("Check Friday's guide for how the talk key works and answer in one short sentence.")
        guard let guided = await exchange(45) else { return false }
        print("tools run: \(agent.toolsRun), audio bytes: \(agent.audioBytesReceived)")
        return agent.audioBytesReceived > 0 && !searched.assistant.isEmpty && !queries.isEmpty
            && !guided.assistant.isEmpty && agent.toolsRun.contains(Guide.name)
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

    private func synthesize(_ text: String, voice: String? = nil) -> Data? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-speech-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let spoken = folder.appendingPathComponent("q.aiff").path
        let converted = folder.appendingPathComponent("q.wav").path
        let voiceArg = voice.map { "-v '\($0)' " } ?? ""
        _ = Computer.shared.shell("say \(voiceArg)-o '\(spoken)' '\(text)' && afconvert -f WAVE -d LEI16@16000 -c 1 '\(spoken)' '\(converted)'")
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
        guard let hello = synthesize("Hello."),
              let first = synthesize("What is the capital of Norway?"),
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

        let helloCut = late(hello)
        await feed(hello.prefix(helloCut))
        agent.talkKeyDown()
        await feed(Data(hello.dropFirst(helloCut)))
        while agent.isActive, agent.session?.isReady != true { await feed(Data(count: 3200)) }
        await feed(Data(count: 32000))
        agent.talkKeyUp()
        let greeted = await exchange(15)
        print("cold hold released 1 s after Live was ready: \(greeted.map { "answered \"\($0.assistant)\"" } ?? "no answer")")
        agent.end()
        guard greeted != nil else { return false }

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

    private func openTalk() async -> Bool {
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

        agent.start()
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
        let gateOK = WakeWord.gateSelftest()
        let woke = await wakes(on: call, phrase: Config.defaultWakePhrase)
        let stray = await wakes(on: other, phrase: Config.defaultWakePhrase)
        let changed = await wakes(on: custom, phrase: "Hello Computer")
        print("\"\(Config.defaultWakePhrase)\" heard: \(woke), triggered by \"on Friday\": \(stray), custom phrase heard: \(changed), gate: \(gateOK)")
        return gateOK && woke && !stray && changed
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
        agent.say("Open TextEdit, make a new empty document, and type exactly \(marker) into it.")
        func documents() -> String {
            let reader = Process(), output = Pipe()
            reader.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            reader.arguments = ["-e", "tell application \"TextEdit\" to get text of every document"]
            reader.standardOutput = output
            reader.standardError = Pipe()
            try? reader.run()
            reader.waitUntilExit()
            return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        }
        let deadline = Date().addingTimeInterval(150)
        var turns = 0
        while !documents().contains(marker), deadline.timeIntervalSinceNow > 0, await exchange(deadline.timeIntervalSinceNow) != nil { turns += 1 }
        let found = documents()
        print("MARKER=\(marker); \(turns) turns; TextEdit documents read back: \(found.prefix(200).replacingOccurrences(of: "\n", with: " "))")
        return found.contains(marker)
    }

    private func steps() async -> Bool {
        let oversized = Tools.finished(["text": String(repeating: "a", count: 200_000)])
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
        agent.say("A window titled Friday steps is on my screen. Follow its instructions one at a time until it shows a secret phrase, read me the phrase, then press Done. The window moves and its buttons change after every step.")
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

    private func drawAloud(_ request: String) async -> Bool {
        InkOverlay.shared.invisible = true
        guard await connect() else { return false }
        let asked = Date()
        agent.say(request)
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var reply = ""
        let deadline = Date().addingTimeInterval(75)
        while Date() < deadline {
            let lines = Lessons.shared.heard
            if !lines.isEmpty, lines.allSatisfy({ plain(reply).contains(plain($0)) }) { break }
            guard let exchange = await exchange(deadline.timeIntervalSinceNow) else { break }
            reply += " " + exchange.assistant
            print(String(format: "turn ended %.1f s after asking", Date().timeIntervalSince(asked)))
        }
        let lines = Lessons.shared.heard
        let kept = lines.filter { plain(reply).contains(plain($0)) }.count
        let extra = Double(plain(reply).count) / Double(max(1, lines.map(plain).joined().count)) - 1
        print("drawing lines: \(lines)\nshe said: \(reply.trimmingCharacters(in: .whitespaces))\nsaid as written: \(kept) of \(lines.count), words of her own: \(Int((extra * 100).rounded())) percent")
        return !lines.isEmpty && kept == lines.count && extra <= 0.25
    }

    private func lassoLive(saveMarked: String? = nil) async -> Bool {
        guard let display = Screen.displays().first else {
            print("lasso-live: no display")
            return false
        }
        let cards: [(label: String, rect: CGRect, color: NSColor)] = [
            ("MANGO 41", CGRect(x: 120, y: 120, width: 480, height: 220), NSColor(srgbRed: 0.96, green: 0.94, blue: 0.88, alpha: 1)),
            ("COPPER 82", CGRect(x: 1320, y: 120, width: 480, height: 220), NSColor(srgbRed: 0.90, green: 0.94, blue: 0.98, alpha: 1)),
            ("FALCON 19", CGRect(x: 120, y: 720, width: 480, height: 220), NSColor(srgbRed: 0.90, green: 0.97, blue: 0.92, alpha: 1)),
            ("QUARTZ 73", CGRect(x: 1320, y: 720, width: 480, height: 220), NSColor(srgbRed: 0.96, green: 0.91, blue: 0.96, alpha: 1)),
        ]
        let fixture = NSImage(size: NSSize(width: 1920, height: 1080), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for card in cards {
                card.color.setFill()
                let path = NSBezierPath(roundedRect: card.rect, xRadius: 20, yRadius: 20)
                path.fill()
                NSColor(white: 0.2, alpha: 0.35).setStroke()
                path.lineWidth = 3
                path.stroke()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 54),
                    .foregroundColor: NSColor.black,
                ]
                NSAttributedString(string: card.label, attributes: attrs).draw(at: NSPoint(x: card.rect.minX + 60, y: card.rect.minY + 76))
            }
            return true
        }
        guard let tiff = fixture.tiffRepresentation,
              let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85]),
              let question = synthesize("What word and number did I draw under? Reply with only that word and number.", voice: "Daniel") else {
            print("lasso-live: failed to build fixture or speech")
            return false
        }
        let shotURL = FileManager.default.temporaryDirectory.appendingPathComponent("friday-lasso-live-\(getpid()).jpg")
        try? jpeg.write(to: shotURL)
        defer {
            try? FileManager.default.removeItem(at: shotURL)
            unsetenv("FRIDAY_SCREEN")
            Lasso.shared.invisible = false
            Lasso.shared.clear()
        }
        setenv("FRIDAY_SCREEN", shotURL.path, 1)
        Lasso.shared.invisible = true

        let frame = display.frame
        let underline = (0...24).map { step -> CGPoint in
            let t = Double(step) / 24.0
            let x = frame.minX + (150.0 + t * 420.0) / 1920.0 * frame.width
            let y = frame.minY + (905.0 + sin(t * .pi) * 14.0) / 1080.0 * frame.height
            return CGPoint(x: x, y: y)
        }
        if let saveMarked, let marked = Lasso.mark(jpeg, path: underline, frame: frame, quality: 0.8) {
            try? marked.write(to: URL(fileURLWithPath: saveMarked))
        }
        agent.talkKeyDown()
        while agent.isActive, agent.session?.isReady != true { await feed(Data(count: 3200)) }
        await feed(question + Data(count: 16000))
        Lasso.shared.open(at: underline[0])
        underline.dropFirst().forEach(Lasso.shared.add)
        agent.talkKeyUp(held: true)
        guard let reply = await exchange(30) else {
            print("lasso-live: no reply after drawn stroke (push-to-talk)")
            return false
        }
        let lower = reply.assistant.lowercased()
        let right = lower.contains("falcon") && lower.contains("19")
        let wrong = lower.contains("mango") || lower.contains("copper") || lower.contains("quartz")
        print("lasso-live (ptt): reply=\"\(reply.assistant)\" right=\(right) wrong=\(wrong)")
        agent.end()
        return right && !wrong
    }

    private func askScreen() async -> Bool {
        guard await connect() else { return false }
        agent.say("Read me the exact text of the smallest print you can find on my screen right now, word for word.")
        var reply = ""
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, TakeOver.looks == 0 || reply.isEmpty {
            guard let exchange = await exchange(deadline.timeIntervalSinceNow) else { break }
            reply += " " + exchange.assistant
        }
        print("handed to the chat model \(TakeOver.looks) time(s); she said: \(reply.prefix(300))")
        return TakeOver.looks >= 1 && !reply.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func takeOver() async -> Bool {
        let hand = InputHold.verdict(type: .mouseMoved, own: false, key: 0, still: false), echo = InputHold.verdict(type: .mouseMoved, own: false, key: 0, still: true)
        let hers = InputHold.verdict(type: .leftMouseDown, own: true, key: 0, still: false), escape = InputHold.verdict(type: .keyDown, own: false, key: 53, still: true)
        let letter = InputHold.verdict(type: .keyDown, own: false, key: 0, still: true), click = InputHold.verdict(type: .leftMouseDown, own: false, key: 0, still: true)
        guard hand == (false, false, true), echo == (false, false, false), hers == (true, false, false), escape == (false, true, false),
              letter == (false, false, false), click == (false, false, false) else {
            print("the input hold decides wrongly")
            return false
        }

        let drive = TakeOver.shared
        let practice = PracticeDesk()
        var acts: [String] = []
        drive.desk = TakeOver.Desk(capture: { width, _ in practice.capture(maxWidth: width) },
                                   act: { name, arguments in
                                       let result = practice.act(name, arguments)
                                       await MainActor.run { acts.append(name) }
                                       return result
                                   },
                                   settle: {}, real: false)
        defer { drive.desk = TakeOver.Desk() }

        _ = drive.offer("Selftest: do nothing")
        drive.answered(false)
        let declined = await drive.start(spokenYes: false)
        let unoffered = await drive.start(spokenYes: true)
        print("declined: \(declined["error"] ?? "no error"); without an offer: \(unoffered["error"] ?? "no error"); actions \(acts.count)")
        guard declined["error"] != nil, unoffered["error"] != nil, acts.isEmpty, !drive.driving else { return false }

        drive.acted = { count in
            if count == 1 { drive.tapMoved() }
            if count == 2 { drive.userMoved() }
        }
        _ = drive.offer("A window called Practice desk is on the screen. Follow its instruction, one step at a time, until it shows a secret phrase, then press Done. Its buttons move after every step. Put the secret phrase in your summary.")
        drive.answered(true)
        let began = Date()
        let driven = await drive.start(spokenYes: false)
        let summary = (driven["summary"] as? String) ?? ""
        print("practice desk: \(practice.passed) of 6 steps, wrong presses \(practice.wrong), \(drive.actions) actions, \(drive.zooms) zooms, \(Int(Date().timeIntervalSince(began))) s, mouse pauses \(drive.pauses); secret \(practice.secret) in the summary: \(summary.uppercased().contains(practice.secret)); finished: \(practice.finished)")
        print("summary: \(summary)")
        guard practice.finished, practice.wrong <= 1, summary.uppercased().contains(practice.secret), drive.pauses == 1 else { return false }

        let endless = "Click the Start button, wait two seconds, and repeat that twenty times."
        let second = PracticeDesk()
        drive.desk.capture = { width, _ in second.capture(maxWidth: width) }
        drive.desk.act = { name, arguments in second.act(name, arguments) }
        var pressedAt = 0
        drive.acted = { count in
            if count == 1 {
                pressedAt = count
                drive.escapePressed()
            }
        }
        _ = drive.offer(endless)
        drive.answered(true)
        let escaped = await drive.start(spokenYes: false)
        print("escape: pressed after action \(pressedAt), stopped after action \(drive.actions): \(escaped["note"] ?? "")")
        guard ((escaped["note"] as? String) ?? "").contains("you pressed Escape"), drive.actions <= pressedAt + 1, !drive.driving else { return false }

        let third = PracticeDesk()
        drive.desk.capture = { width, _ in third.capture(maxWidth: width) }
        drive.desk.act = { name, arguments in third.act(name, arguments) }
        drive.acted = { count in if count == 1 { drive.stop("you started talking") } }
        _ = drive.offer(endless)
        drive.answered(true)
        let talked = await drive.start(spokenYes: false)
        drive.acted = { _ in }
        print("talking: stopped after action \(drive.actions): \(talked["note"] ?? "")")
        return ((talked["note"] as? String) ?? "").contains("you started talking") && drive.actions <= 2 && !drive.driving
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
        Computer.shared.chromeTabs().compactMap { line in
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
