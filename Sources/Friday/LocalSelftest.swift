import Foundation

extension LocalSession {
    static func routingSelftest() async -> Bool {
        let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
        let image = LocalLLM.imageMessage(bytes, caption: "")
        let messages: [[String: Any]] = [
            ["role": "tool", "tool_call_id": "call_0", "content": "{}"],
            image,
        ]
        let content = image["content"] as? [[String: Any]]
        let picture = content?.first { ($0["type"] as? String) == "image_url" }
        let url = (picture?["image_url"] as? [String: Any])?["url"] as? String
        guard LocalLLM.containsImage(messages),
              url == "data:image/jpeg;base64,\(bytes.base64EncodedString())" else {
            print("local-routing: image message routing failed")
            return false
        }

        let savedLocalMode = UserDefaults.standard.object(forKey: "localMode")
        let savedReady = LocalServer.shared.ready
        defer {
            LocalServer.shared.setReadyForTesting(savedReady)
            if let savedLocalMode { UserDefaults.standard.set(savedLocalMode, forKey: "localMode") }
            else { UserDefaults.standard.removeObject(forKey: "localMode") }
        }

        UserDefaults.standard.set(true, forKey: "localMode")
        LocalServer.shared.setReadyForTesting(false)
        guard !Provider.shared.usesLocal else {
            print("local-routing: usesLocal should stay false while servers are not ready")
            return false
        }

        LocalServer.shared.setReadyForTesting(true)
        guard Provider.shared.usesLocal,
              Provider.shared.isReady,
              Provider.shared.canTalk,
              !Provider.shared.canUseComputerUse,
              Provider.shared.snapshot().isLocal else {
            print("local-routing: Provider local override capability flags failed")
            return false
        }

        let blockedTakeOver = TakeOver.shared.offer("Open Settings")
        guard (blockedTakeOver["error"] as? String)?.localizedCaseInsensitiveContains("local mode") == true else {
            print("local-routing: TakeOver was not cleanly blocked in local mode: \(blockedTakeOver)")
            return false
        }

        let session = LocalSession(instruction: "You are Friday.", declarations: [])
        session.sendContext("Remembered note about coffee.")
        session.sendFrame(bytes)
        let pending = session.consumePendingForTesting()
        guard !session.supportsDeferredToolReply,
              !session.wantsAutomaticFrames,
              pending.context == ["Remembered note about coffee."],
              pending.frame == bytes else {
            print("local-routing: LocalSession context/frame/deferred flags failed")
            return false
        }

        let localSnap = Provider.shared.snapshot()
        let computerUseBody: JSON = [
            "contents": [["role": "user", "parts": [["text": "click"]]]],
            "tools": [["computerUse": ["environment": "ENVIRONMENT_DESKTOP"]]],
        ]
        var blockedGenerate = false
        do {
            _ = try await Provider.generate(snapshot: localSnap, model: Config.workerModel, body: computerUseBody)
        } catch {
            blockedGenerate = error.localizedDescription.localizedCaseInsensitiveContains("local mode")
        }
        var blockedStream = false
        do {
            for try await _ in Provider.streamEvents(snapshot: localSnap, model: "gemini-3.1-flash-image", body: ["contents": []]) {}
        } catch {
            blockedStream = error.localizedDescription.localizedCaseInsensitiveContains("local mode")
        }
        guard blockedGenerate, blockedStream else {
            print("local-routing: Gemini-only features were not blocked in local mode (gen=\(blockedGenerate) stream=\(blockedStream))")
            return false
        }

        if ProcessInfo.processInfo.environment["FRIDAY_LOCAL_MOCK_ROUNDTRIP"] == "1" {
            let prompt: JSON = ["contents": [["role": "user", "parts": [["text": "ping"]]]]]
            do {
                let gen = try await Vertex.generate(model: Config.workerModel, body: prompt)
                let genText = Vertex.text(of: Vertex.content(of: gen))
                guard genText == "local-generate-ok" else {
                    print("local-routing: mock Vertex.generate mismatch: \(genText)")
                    return false
                }
                var streamedText = ""
                let streamed = try await Vertex.stream(model: Config.workerModel, body: prompt) { piece in
                    streamedText += piece
                }
                guard streamedText == "local-stream-ok", Vertex.text(of: streamed) == "local-stream-ok" else {
                    print("local-routing: mock Vertex.stream mismatch: \(streamedText)")
                    return false
                }
                var chatText = ""
                var chatTool = ""
                for try await event in MacTurns().events(model: Config.workerModel, body: encodeJSON(prompt)) {
                    guard let chunk = decodeJSON(event) else { continue }
                    for part in (Vertex.content(of: chunk)?["parts"] as? [JSON]) ?? [] {
                        if let text = part["text"] as? String { chatText += text }
                        if let call = part["functionCall"] as? JSON, let name = call["name"] as? String { chatTool = name }
                    }
                }
                guard chatText == "local-stream-ok", chatTool == "remember" else {
                    print("local-routing: mock MacTurns mismatch: text=\(chatText) tool=\(chatTool)")
                    return false
                }
                print("local-routing: mock HTTP round-trips PASS (Vertex.generate, Vertex.stream, MacTurns)")
            } catch {
                print("local-routing: mock HTTP round-trip failed: \(error.localizedDescription)")
                return false
            }
        }

        LocalServer.shared.setReadyForTesting(false)
        guard !Provider.shared.usesLocal else {
            print("local-routing: fallback after ready=false failed")
            return false
        }
        return true
    }

    static func selftest() async -> Bool {
        guard Config.localEnabled else {
            print("Local mode is off: set FRIDAY_LOCAL=1")
            return false
        }
        guard await LocalLLM.isUp() else {
            print("The local model server is not running at \(Config.localURL.absoluteString). Run scripts/local-server.sh")
            return false
        }
        await LocalServer.shared.activateForLocalMode()
        guard Provider.shared.usesLocal else {
            print("The local servers did not become ready; see friday.log")
            return false
        }
        let vision = await LocalLLM.isUp(vision: true)
        print("servers: text up, vision \(vision ? "up" : "down")")
        let wake = [
            ("Thursday.", ""), ("Hey Thursday, open Safari", "open Safari"), ("thursday what time is it", "what time is it"),
            ("So yeah you can hear it.", "So yeah you can hear it."), ("Hey there", "Hey there"),
        ].allSatisfy { removingWakePhrase($0.0, phrase: "Hey Thursday") == $0.1 }
        print("wake phrase: \(wake ? "removed from the first utterance" : "NOT removed correctly")")
        guard wake else { return false }
        let translation = await checkTranslation()
        let voice = await checkVoice()
        let screen = vision ? await checkScreen() : true
        let video = vision ? await checkVideo() : true
        return translation && voice && screen && video
    }

    private static func checkTranslation() async -> Bool {
        let open: JSON = [
            "name": "open_app", "description": "Open an app by name",
            "parameters": ["type": "OBJECT", "properties": ["name": ["type": "STRING"]], "required": ["name"]],
        ]
        var contents: [JSON] = [["role": "user", "parts": [["text": "Open Safari for me."]]]]
        do {
            let started = Date()
            let first = try await Vertex.generate(model: Config.workerModel, body: [
                "contents": contents, "tools": [["functionDeclarations": [open]]],
            ])
            let content = Vertex.content(of: first)
            let call = ((content?["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }.first
            let name = call?["name"] as? String
            let app = ((call?["args"] as? JSON)?["name"] as? String) ?? ""
            print("translation: tool call \(name ?? "none")(\(app)) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            guard name == "open_app", app.lowercased().contains("safari"), let content else { return false }
            contents.append(content)
            contents.append(["role": "user", "parts": [["functionResponse": ["name": "open_app", "id": call?["id"] ?? "", "response": ["ok": true]]]]])
            let second = try await Vertex.generate(model: Config.workerModel, body: ["contents": contents, "tools": [["functionDeclarations": [open]]]])
            let answer = Vertex.text(of: Vertex.content(of: second))
            print("translation: after the tool result: \(answer.prefix(120))")
            guard !answer.isEmpty else { return false }
            let parsed = try await Vertex.structured(model: Config.memoryModel, instruction: "Answer with a JSON object that has one number field named answer.", prompt: "What is 2 + 2?")
            print("translation: structured: \(parsed)")
            return (parsed["answer"] as? NSNumber)?.intValue == 4
        } catch {
            print("translation failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func checkScreen() async -> Bool {
        guard let path = ProcessInfo.processInfo.environment["FRIDAY_SELFTEST_IMAGE"], let jpeg = FileManager.default.contents(atPath: path) else {
            print("screen: skipped (set FRIDAY_SELFTEST_IMAGE to a JPEG)")
            return true
        }
        do {
            let started = Date()
            let seen = try await LocalLLM.describe(screen: jpeg, about: "what is this?")
            print("screen: described in \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(seen.prefix(160))")
            return !seen.isEmpty
        } catch {
            print("screen failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func checkVideo() async -> Bool {
        guard let path = ProcessInfo.processInfo.environment["FRIDAY_SELFTEST_VIDEO"],
              let clip = FileManager.default.contents(atPath: path) else {
            print("video: skipped (set FRIDAY_SELFTEST_VIDEO to a red MP4)")
            return true
        }
        do {
            let started = Date()
            let reply = try await Vertex.generate(model: Config.workerModel, body: [
                "contents": [["role": "user", "parts": [
                    ["text": "What color fills the frames of this video? Answer with one color."],
                    ["inlineData": ["mimeType": "video/mp4", "data": clip.base64EncodedString()]],
                ]]],
            ])
            let answer = Vertex.text(of: Vertex.content(of: reply))
            print("video: recognized in \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(answer.prefix(120))")
            return answer.lowercased().contains("red")
        } catch {
            print("video failed: \(error.localizedDescription)")
            return false
        }
    }

    private struct Turn {
        let prompt: String
        let mic: Data
        let expects: [String]
        var heard = ""
        var said = ""
        var audioBytes = 0
        var sentAt: Date?
        var firstAudio: Date?
    }

    private static func checkVoice() async -> Bool {
        do {
            var turns: [Turn] = []
            for (prompt, expects) in [
                ("What is seven times six? Answer in one short sentence.", ["42", "forty"]),
                ("And what is eight times five? One short sentence.", ["40", "forty"]),
            ] {
                let spoken = try await LocalTTS.shared.speak(prompt)
                turns.append(Turn(prompt: prompt, mic: downsample(spoken), expects: expects))
            }
            let session = LocalSession(instruction: Persona.instruction(), declarations: Tools.declarations(live: true))
            let (events, feed) = AsyncStream<LiveSession.Event>.makeStream()
            session.onEvent = { feed.yield($0) }
            let timeout = Task {
                do {
                    try await Task.sleep(nanoseconds: 180_000_000_000)
                    feed.finish()
                } catch {}
            }
            defer { timeout.cancel(); session.close() }
            session.open()
            var index = 0
            var finished = false
            for await event in events {
                switch event {
                case .ready:
                    turns[index].sentAt = Date()
                    stream(turns[index].mic, into: session)
                case .inputText(let text): turns[index].heard += text
                case .outputText(let text): turns[index].said += text
                case .audio(let pcm):
                    if turns[index].firstAudio == nil { turns[index].firstAudio = Date() }
                    turns[index].audioBytes += pcm.count
                case .toolCalls(let calls):
                    session.sendToolResponses(calls.map { ["id": $0["id"] ?? "", "name": $0["name"] ?? "", "response": ["error": "not available in the selftest"]] })
                case .closed(let reason):
                    print("voice: closed: \(reason)")
                    feed.finish()
                case .turnComplete:
                    if index + 1 < turns.count {
                        index += 1
                        turns[index].sentAt = Date()
                        stream(turns[index].mic, into: session)
                    } else {
                        finished = true
                        feed.finish()
                    }
                default: break
                }
            }
            var passed = finished
            for (position, turn) in turns.enumerated() {
                let latency = turn.firstAudio.flatMap { audio in turn.sentAt.map { Int(audio.timeIntervalSince($0) * 1000) } } ?? -1
                let answered = turn.expects.contains { turn.said.lowercased().contains($0) }
                print("voice \(position + 1): heard \"\(turn.heard)\" | said \"\(turn.said.trimmingCharacters(in: .whitespaces))\" | \(turn.audioBytes / 48) ms of audio | first sound \(latency) ms after the end of speech was detected (real use adds the \(endSilenceMs) ms silence wait before that)")
                passed = passed && answered && turn.audioBytes > 24000 && !turn.heard.isEmpty
            }
            return passed
        } catch {
            print("voice failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func stream(_ mic: Data, into session: LocalSession) {
        let chunk = 1280
        var offset = 0
        while offset < mic.count {
            session.sendAudio(mic.subdata(in: offset..<min(mic.count, offset + chunk)))
            offset += chunk
        }
        let silence = Data(count: chunk)
        for _ in 0..<((endSilenceMs + 39) / 40) { session.sendAudio(silence) }
    }

    private static func downsample(_ pcm24: Data) -> Data {
        let input = pcm24.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let count = input.count * 2 / 3
        var output = Data(count: count * 2)
        output.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: Int16.self)
            for index in 0..<count {
                let position = Double(index) * 1.5
                let low = Int(position)
                let high = min(low + 1, input.count - 1)
                let fraction = position - Double(low)
                out[index] = Int16(Double(input[low]) * (1 - fraction) + Double(input[high]) * fraction).littleEndian
            }
        }
        return output
    }
}
