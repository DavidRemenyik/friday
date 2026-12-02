import Foundation

@MainActor
final class CascadeSession: VoiceSession {
    var onEvent: (LiveSession.Event) -> Void = { _ in }
    var holdsTurns: @MainActor () -> Bool = { false }
    private(set) var reconnects = 0
    private(set) var isReady = false
    let wantsAutomaticFrames = false
    let supportsDeferredToolReply = false

    static let maxRounds = 5
    nonisolated static let mouthRestSeconds = 600.0
    private static let endSilenceMs = 550
    private static let startMs = 120
    private static let bargeInMs = 280
    private static let minSpeechBytes = 16000 * 2 * 3 / 10
    private static let maxSpeechBytes = 16000 * 2 * 60
    private static let prerollBytes = 16000 * 2 * 4 / 10
    private static let note = "\n\nYour reply is read aloud by a separate voice: write only the words to say, as plain sentences, with no markdown, lists or stage directions."
    private static let thinkHarder: JSON = [
        "name": "think_harder",
        "description": "Hand this turn to a stronger, slower model. Use it when the answer needs careful reasoning, a long or precise explanation, exact reading of dense text on the screen, or a plan with several steps. Say one short line first, such as \"Let me think about that.\", then call it. Answer everyday questions and do simple actions yourself.",
    ]
    private(set) var escalations = 0
    private static var mouthDownUntil = Date.distantPast

    private let instruction: String
    private let declarations: [JSON]
    private let sees: Bool
    private let ears = Ears()
    private var contents: [JSON] = []
    private var pendingContext: [String] = []
    private var pendingFrame: (jpeg: Data, note: String)?
    private var wanted = false
    private var generation = 0
    private var queue: [String] = []
    private var busy = false
    private var turn: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    private var toolWaiter: CheckedContinuation<(responses: [JSON], screenshot: Data?), Never>?

    private var preroll = Data()
    private var utterance = Data()
    private var speaking = false
    private var voicedMs = 0
    private var silentMs = 0
    private var noiseFloor: Float = 0.02
    private var speechEndedAt = Date()
    private var phases: [LatencyTracker.Phase] = []
    private var firstSentenceAt: Date?
    private var recorded = false

    init(instruction: String, declarations: [JSON], sees: Bool = true) {
        self.instruction = instruction + CascadeSession.note
        self.declarations = declarations.map { $0.filter { $0.key != "behavior" } }
        self.sees = sees
    }

    func open() {
        wanted = true
        isReady = true
        ears.open()
        Task { _ = try? await Parakeet.shared.prepare() }
        Task { [weak self] in
            guard let self, self.wanted else { return }
            Log.write("cascade: voice session ready (\(Config.brainModel))")
            self.onEvent(.ready(resumed: false))
        }
    }

    func close() {
        wanted = false
        isReady = false
        generation += 1
        turn?.cancel()
        turn = nil
        listening?.cancel()
        listening = nil
        toolWaiter?.resume(returning: ([], nil))
        toolWaiter = nil
        queue.removeAll()
        busy = false
        speaking = false
        ears.close()
    }

    func dropConnection() { ears.drop() }

    func sendFrame(_ jpeg: Data) {
        guard !jpeg.isEmpty else { return }
        pendingFrame = (jpeg, "")
    }

    func sendImage(_ jpeg: Data, note: String) {
        guard !jpeg.isEmpty else { return }
        pendingFrame = (jpeg, note)
    }

    func sendContext(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { pendingContext.append(trimmed) }
    }

    func sendText(_ text: String) {
        guard isReady else { return }
        speechEndedAt = Date()
        enqueue(text)
    }

    func sendToolResponses(_ responses: [JSON], screenshot: Data? = nil) {
        toolWaiter?.resume(returning: (responses, screenshot))
        toolWaiter = nil
    }

    func sendAudio(_ pcm: Data) {
        guard isReady else { return }
        if holdsTurns() {
            if !speaking { begin(with: Data()) }
            hear(pcm)
            return
        }
        let ms = pcm.count / 32
        let level = AudioIO.level(of: pcm)
        let startLevel = max(0.06, min(AudioIO.speechLevel, noiseFloor * 2.5 + 0.025))
        let holdLevel = max(0.04, min(startLevel * 0.75, noiseFloor * 1.8 + 0.015))
        guard speaking else {
            if level < startLevel { noiseFloor = noiseFloor * 0.95 + level * 0.05 }
            preroll.append(pcm)
            if preroll.count > CascadeSession.prerollBytes { preroll.removeFirst(preroll.count - CascadeSession.prerollBytes) }
            voicedMs = level > startLevel ? voicedMs + ms : 0
            if voicedMs >= (busy ? CascadeSession.bargeInMs : CascadeSession.startMs) { begin(with: preroll) }
            return
        }
        silentMs = level > holdLevel ? 0 : silentMs + ms
        hear(pcm)
        if speaking, silentMs >= CascadeSession.endSilenceMs { finishUtterance() }
    }

    func endAudioStream() {
        if speaking { finishUtterance() }
    }

    private func begin(with lead: Data) {
        speaking = true
        voicedMs = 0
        silentMs = 0
        preroll = Data()
        utterance = Data()
        if busy || toolWaiter != nil || listening != nil { interrupt() }
        ears.begin()
        if !lead.isEmpty { hear(lead) }
    }

    private func hear(_ pcm: Data) {
        utterance.append(pcm)
        ears.send(pcm)
        if utterance.count >= CascadeSession.maxSpeechBytes { finishUtterance() }
    }

    private func finishUtterance() {
        let pcm = utterance
        speaking = false
        utterance = Data()
        let kept = pcm.count >= CascadeSession.minSpeechBytes
        ears.end(keep: kept)
        guard kept else { return }
        speechEndedAt = Date()
        let gen = generation
        listening = Task { [weak self] in
            guard let self else { return }
            let started = Date()
            var text = await self.ears.final(within: 2)
            let cloud = text != nil
            if text == nil { text = try? await Parakeet.shared.transcribe(Parakeet.samples(pcm)) }
            guard gen == self.generation, !Task.isCancelled else { return }
            self.listening = nil
            let heard = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ms = CascadeSession.ms(since: started)
            Log.write("cascade: heard \"\(heard)\" (\(cloud ? "cloud" : "on-device") speech to text, \(ms) ms after release)")
            self.phases = [.init(kind: .stt, startMs: 0, durationMs: ms)]
            guard heard.count > 1 else { return }
            self.onEvent(.inputText(heard))
            self.onEvent(.userStoppedSpeaking)
            self.enqueue(heard, spoken: true)
        }
    }

    private func interrupt() {
        generation += 1
        turn?.cancel()
        turn = nil
        listening?.cancel()
        listening = nil
        toolWaiter?.resume(returning: ([], nil))
        toolWaiter = nil
        queue.removeAll()
        busy = false
        onEvent(.interrupted)
    }

    private func enqueue(_ text: String, spoken: Bool = false) {
        if !spoken { phases = [] }
        queue.append(text)
        if !busy { next() }
    }

    private func next() {
        guard wanted, !busy, !queue.isEmpty else { return }
        busy = true
        let text = queue.removeFirst()
        firstSentenceAt = nil
        recorded = false
        let gen = generation
        turn = Task { [weak self] in await self?.run(text, gen: gen) }
    }

    private func run(_ text: String, gen: Int) async {
        var words = text
        if !pendingContext.isEmpty {
            words = "Background context from memory (reference only):\n" + pendingContext.joined(separator: "\n\n") + "\n\nUser: " + text
            pendingContext.removeAll()
        }
        var frame = pendingFrame
        pendingFrame = nil
        if frame == nil, sees, let jpeg = try? await Screen.capture(maxWidth: 1280, quality: 0.6) { frame = (jpeg, "") }
        guard gen == generation else { return }
        forgetPictures()
        var parts: [JSON] = [["text": words]]
        if let frame {
            parts.append(CascadeSession.image(frame.jpeg))
            if !frame.note.isEmpty { parts.append(["text": frame.note]) }
        }
        contents.append(["role": "user", "parts": parts])
        if contents.count > 60 { contents.removeFirst(contents.count - 60) }
        while let first = contents.first, (first["role"] as? String) != "user" || CascadeSession.answersTool(first) { contents.removeFirst() }
        do {
            var model = Config.brainModel
            for _ in 0..<CascadeSession.maxRounds {
                let reply = try await respond(gen: gen, model: model)
                guard gen == generation else { return }
                let calls = ((reply["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }
                if model != Config.workerModel, calls.contains(where: { ($0["name"] as? String) == "think_harder" }) {
                    escalations += 1
                    Log.write("cascade: thinking harder on \(Config.workerModel)")
                    model = Config.workerModel
                    continue
                }
                contents.append(reply)
                guard !calls.isEmpty else { break }
                let asked = calls.enumerated().map { index, call -> JSON in
                    ["id": (call["id"] as? String) ?? "call-\(index)", "name": call["name"] ?? "", "args": call["args"] ?? JSON()]
                }
                let toolStart = Date(), toolStartMs = CascadeSession.ms(since: speechEndedAt)
                let result: (responses: [JSON], screenshot: Data?) = await withCheckedContinuation { continuation in
                    toolWaiter = continuation
                    onEvent(.toolCalls(asked))
                }
                guard gen == generation else { return }
                phases.append(.init(kind: .tools, startMs: toolStartMs, durationMs: CascadeSession.ms(since: toolStart)))
                let answers = calls.enumerated().map { index, call -> JSON in
                    let id = asked[index]["id"] as? String
                    let match = result.responses.first { ($0["id"] as? String) == id } ?? (index < result.responses.count ? result.responses[index] : nil)
                    var answer: JSON = ["name": call["name"] ?? "", "response": match?["response"] ?? ["status": "error", "message": "no result"]]
                    if let given = call["id"] { answer["id"] = given }
                    return ["functionResponse": answer]
                }
                contents.append(["role": "user", "parts": answers])
                if let screenshot = result.screenshot {
                    forgetPictures()
                    contents.append(["role": "user", "parts": [CascadeSession.image(screenshot), ["text": LiveSession.screenshotCaption]]])
                }
            }
            guard gen == generation else { return }
            busy = false
            onEvent(.turnComplete)
            next()
        } catch is CancellationError {
        } catch {
            guard gen == generation else { return }
            Log.write("cascade: turn failed: \(error.localizedDescription)")
            busy = false
            onEvent(.closed(error.localizedDescription))
        }
    }

    private func respond(gen: Int, model: String) async throws -> JSON {
        let (lines, feed) = AsyncStream<(String, AsyncStream<Data>)>.makeStream()
        let speaker = Task { [weak self] in
            for await (sentence, audio) in lines {
                var first = true
                for await chunk in audio {
                    guard let self, gen == self.generation, !Task.isCancelled else { return }
                    if first {
                        first = false
                        self.heardFirstAudio()
                        self.onEvent(.outputText(sentence + " "))
                    }
                    self.onEvent(.audio(chunk))
                }
            }
        }
        var body: JSON = [
            "systemInstruction": ["parts": [["text": instruction]]],
            "contents": contents,
            "generationConfig": ["thinkingConfig": ["thinkingLevel": "LOW"]],
        ]
        let tools = model == Config.workerModel ? declarations : declarations + [CascadeSession.thinkHarder]
        if !tools.isEmpty { body["tools"] = [["functionDeclarations": tools]] }
        var chunker = SpeechChunker()
        let asked = Date(), askedMs = CascadeSession.ms(since: speechEndedAt)
        let say = { [weak self] (sentence: String) in
            guard let self else { return }
            let clean = SpeechChunker.speakable(sentence)
            guard !clean.isEmpty else { return }
            if self.firstSentenceAt == nil {
                self.firstSentenceAt = Date()
                self.phases.append(.init(kind: .llm, startMs: askedMs, durationMs: CascadeSession.ms(since: asked)))
            }
            feed.yield((sentence, CascadeSession.voice(clean)))
        }
        do {
            let reply = try await Vertex.stream(model: model, body: body) { piece in
                guard gen == self.generation else { return }
                chunker.push(piece).forEach(say)
            }
            if gen == generation, let tail = chunker.flush() { say(tail) }
            feed.finish()
            await speaker.value
            return reply
        } catch {
            feed.finish()
            speaker.cancel()
            throw error
        }
    }

    private func heardFirstAudio() {
        guard !recorded else { return }
        recorded = true
        let total = CascadeSession.ms(since: speechEndedAt)
        if let firstSentenceAt {
            phases.append(.init(kind: .tts, startMs: max(0, total - CascadeSession.ms(since: firstSentenceAt)), durationMs: CascadeSession.ms(since: firstSentenceAt)))
        }
        Log.write("cascade: first audio \(total) ms after you stopped speaking (\(phases.map { "\($0.kind.rawValue) \($0.durationMs)" }.joined(separator: ", ")))")
        LatencyTracker.shared.record(.init(mode: "cascade", model: Config.brainModel, totalMs: total, phases: phases))
    }

    nonisolated static func voice(_ sentence: String) -> AsyncStream<Data> {
        let (stream, feed) = AsyncStream<Data>.makeStream()
        let task = Task {
            var sent = false
            if await Date() >= mouthDownUntil {
                do {
                    var odd = Data()
                    let body: JSON = [
                        "contents": [["role": "user", "parts": [["text": sentence]]]],
                        "generationConfig": ["responseModalities": ["AUDIO"],
                                             "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": Config.voice]]]],
                    ]
                    for try await data in Vertex.chunks(model: Config.speechModel, body: body, timeout: 30) {
                        guard let chunk = decodeJSON(data) else { continue }
                        if let failure = chunk["error"] as? JSON { throw FridayError(failure["message"] as? String ?? "speech failed") }
                        for part in (Vertex.content(of: chunk)?["parts"] as? [JSON]) ?? [] {
                            guard let encoded = (part["inlineData"] as? JSON)?["data"] as? String, let audio = Data(base64Encoded: encoded) else { continue }
                            var pcm = odd + audio
                            odd = pcm.count % 2 == 1 ? pcm.suffix(1) : Data()
                            if !odd.isEmpty { pcm.removeLast() }
                            if !pcm.isEmpty {
                                feed.yield(pcm)
                                sent = true
                            }
                        }
                    }
                } catch {
                    if !Task.isCancelled, !sent {
                        Log.write("cascade: cloud speech failed, using the on-device voice for \(Int(mouthRestSeconds / 60)) minutes: \(error.localizedDescription)")
                        await MainActor.run { mouthDownUntil = Date().addingTimeInterval(mouthRestSeconds) }
                    }
                }
            }
            if !sent, !Task.isCancelled {
                let kokoro = LocalTTS.installed ? try? await LocalTTS.shared.speak(sentence) : nil
                let pcm = if let kokoro { kokoro } else { await LocalTTS.system(sentence) }
                if !pcm.isEmpty, !Task.isCancelled { feed.yield(pcm) }
            }
            feed.finish()
        }
        feed.onTermination = { _ in task.cancel() }
        return stream
    }

    static func restMouth(_ down: Bool) {
        mouthDownUntil = down ? Date().addingTimeInterval(mouthRestSeconds) : .distantPast
    }

    private func forgetPictures() {
        for index in contents.indices {
            guard var parts = contents[index]["parts"] as? [JSON], parts.contains(where: { $0["inlineData"] != nil }) else { continue }
            parts.removeAll { $0["inlineData"] != nil }
            contents[index]["parts"] = parts.isEmpty ? [["text": "(an earlier screenshot)"]] : parts
        }
    }

    private static func answersTool(_ content: JSON) -> Bool {
        ((content["parts"] as? [JSON]) ?? []).contains { $0["functionResponse"] != nil }
    }

    private static func image(_ jpeg: Data) -> JSON {
        ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
    }

    private static func ms(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

@MainActor
final class Ears {
    private var socket: URLSessionWebSocketTask?
    private var ready = false
    private var pending: [JSON] = []
    private var epoch = 0
    private var keep = false
    private var stashed: String?
    private var waiter: CheckedContinuation<String?, Never>?
    private var waits = 0

    func open() {
        guard socket == nil else { return }
        epoch += 1
        let mine = epoch
        ready = false
        Task { [weak self] in
            do {
                let request = try await Provider.shared.liveRequest(ears: true)
                guard let self, mine == self.epoch else { return }
                let socket = URLSession.shared.webSocketTask(with: request)
                self.socket = socket
                socket.resume()
                self.write(["setup": ["model": "models/\(Config.earsModel)", "inputAudioTranscription": JSON(),
                                      "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]]]])
                while true {
                    let message = try await socket.receive()
                    guard mine == self.epoch else { return }
                    switch message {
                    case .data(let data): self.receive(data)
                    case .string(let text): self.receive(Data(text.utf8))
                    @unknown default: break
                    }
                }
            } catch {
                guard let self, mine == self.epoch else { return }
                Log.write("ears: connection lost: \(error.localizedDescription)")
                self.drop()
            }
        }
    }

    func close() {
        drop()
    }

    func drop() {
        epoch += 1
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        ready = false
        pending = []
        keep = false
        resolve(nil)
    }

    func begin() {
        open()
        stashed = nil
        keep = false
        send(["realtimeInput": ["activityStart": JSON()]])
    }

    func send(_ pcm: Data) {
        send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": pcm.base64EncodedString()]]])
    }

    func end(keep: Bool) {
        self.keep = keep
        send(["realtimeInput": ["activityEnd": JSON()]])
    }

    func final(within seconds: Double) async -> String? {
        if let text = stashed {
            stashed = nil
            return text
        }
        guard socket != nil else { return nil }
        waits += 1
        let mine = waits
        return await withCheckedContinuation { continuation in
            waiter = continuation
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard let self, mine == self.waits, self.waiter != nil else { return }
                Log.write("ears: no transcript within \(seconds) s")
                self.drop()
            }
        }
    }

    private func resolve(_ text: String?) {
        guard let waiter else {
            if let text { stashed = text }
            return
        }
        self.waiter = nil
        waiter.resume(returning: text)
    }

    private func receive(_ data: Data) {
        guard let message = decodeJSON(data) else { return }
        if message["setupComplete"] != nil {
            ready = true
            let waiting = pending
            pending = []
            waiting.forEach(write)
        }
        if message["goAway"] != nil { return drop() }
        guard keep, let content = message["serverContent"] as? JSON else { return }
        if let text = (content["inputTranscription"] as? JSON)?["text"] as? String {
            keep = false
            resolve(text)
        } else if (content["generationComplete"] as? Bool) == true {
            keep = false
            resolve("")
        }
    }

    private func send(_ message: JSON) {
        if ready { write(message) } else { pending.append(message) }
    }

    private func write(_ message: JSON) {
        guard let socket, let text = String(data: encodeJSON(message), encoding: .utf8) else { return }
        socket.send(.string(text)) { failure in
            if failure != nil { Log.write("ears: send failed") }
        }
    }
}

extension CascadeSession {
    private static func ask(_ pcm: Data, also rule: String = "") async -> (heard: String, said: String, audio: Int, failure: String, escalations: Int) {
        let session = CascadeSession(instruction: "You are Friday, a voice assistant. Answer in one short sentence." + rule, declarations: [], sees: false)
        var heard = "", said = "", audio = 0, failure = ""
        let (done, signal) = AsyncStream<Void>.makeStream()
        session.holdsTurns = { true }
        session.onEvent = { event in
            switch event {
            case .inputText(let text): heard += text
            case .outputText(let text): said += text
            case .audio(let chunk): audio += chunk.count
            case .turnComplete: signal.yield()
            case .closed(let reason):
                failure = reason
                signal.yield()
            default: break
            }
        }
        session.open()
        var offset = 0
        while offset < pcm.count {
            session.sendAudio(pcm.subdata(in: offset..<min(offset + 3200, pcm.count)))
            offset += 3200
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        session.endAudioStream()
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            signal.yield()
        }
        for await _ in done { break }
        watchdog.cancel()
        session.close()
        return (heard, said, audio, failure, session.escalations)
    }

    static func selftest() async -> Bool {
        guard Provider.shared.canTalk else {
            print("cascade: needs a signed-in home or GEMINI_API_KEY")
            return false
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("friday-cascade-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appendingPathComponent("q.wav")
        _ = await Updater.runProcess("/usr/bin/say", ["-o", wav.path, "--data-format=LEI16@16000", "What is the capital of Norway?"], timeout: 30)
        guard let wave = FileManager.default.contents(atPath: wav.path), let marker = wave.range(of: Data("data".utf8)) else {
            print("cascade: could not synthesize the question")
            return false
        }
        let pcm = wave.subdata(in: (marker.upperBound + 4)..<wave.count)

        let agent = Agent(headless: true)
        agent.start()
        let byKey = agent.session is CascadeSession
        agent.end()
        agent.start(woken: true)
        let byWake = agent.session is LiveSession
        agent.end()
        print("cascade: the talk key opens the cascade \(byKey), the wake word opens the speech-to-speech session \(byWake)")
        guard byKey, byWake else { return false }

        let before = LatencyTracker.shared.turns.first?.id
        let cloud = await ask(pcm)
        let turn = LatencyTracker.shared.turns.first
        let timed = turn?.id != before && turn?.mode == "cascade"
        print("cascade: heard=\(cloud.heard) | said=\(cloud.said) | audio=\(cloud.audio) bytes | first audio \(turn?.totalMs ?? 0) ms (\(turn?.phases.map { "\($0.kind.rawValue) \($0.durationMs)" }.joined(separator: ", ") ?? "")) | failure=\(cloud.failure)")
        guard cloud.failure.isEmpty, cloud.heard.lowercased().contains("norway"), cloud.said.lowercased().contains("oslo"), cloud.audio > 24000, timed else { return false }

        let hard = await ask(pcm, also: " For this question, call think_harder before you answer.")
        print("cascade, thinking harder: said=\(hard.said) | hand-ups=\(hard.escalations) | failure=\(hard.failure)")
        guard hard.failure.isEmpty, hard.escalations == 1, hard.said.lowercased().contains("oslo") else { return false }

        let liveBase = Provider.shared.geminiLiveBase
        Provider.shared.geminiLiveBase = "ws://127.0.0.1:1"
        restMouth(true)
        defer {
            Provider.shared.geminiLiveBase = liveBase
            restMouth(false)
        }
        let local = await ask(pcm)
        print("cascade, speech services down: heard=\(local.heard) | said=\(local.said) | audio=\(local.audio) bytes | failure=\(local.failure)")
        return local.failure.isEmpty && local.heard.lowercased().contains("capital") && !local.said.isEmpty && local.audio > 24000
    }
}
