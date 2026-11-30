import Foundation

@MainActor
final class LocalSession: VoiceSession {
    var onEvent: (LiveSession.Event) -> Void = { _ in }
    var holdsTurns: @MainActor () -> Bool = { false }
    private(set) var reconnects = 0
    private(set) var isReady = false
    let wantsAutomaticFrames = false
    let supportsDeferredToolReply = false

    private enum Input {
        case audio(Data)
        case text(String)
    }

    static let endSilenceMs = 550
    private static let startMs = 120
    private static let bargeInMs = 280
    private static let minSpeechBytes = 16000 * 2 * 3 / 10
    private static let maxSpeechBytes = 16000 * 2 * 30
    private static let prerollBytes = 16000 * 2 * 4 / 10
    private static let note = "\n\nYou are running on this Mac with a small on-device model, and your replies are spoken aloud. Keep every reply to one or two short sentences. Never promise or narrate an action without calling the tool in the same turn—if you need to open an app, click, or type, call the tool right away instead of saying 'Let me do that'. After look_at_screen or a UI action, you receive a brief screen summary plus exact 0-1000 click coordinates for interactive UI elements from macOS Accessibility—use those exact coordinates with click(x, y) instead of guessing. Call look_at_screen first whenever your answer depends on the screen; never claim screen recording is disabled unless a tool returns an error."

    static func removingWakePhrase(_ text: String, phrase: String = Config.wakePhrase) -> String {
        let key = { (word: Substring) in word.lowercased().filter { $0.isLetter || $0.isNumber } }
        let wake = phrase.split(whereSeparator: \.isWhitespace).map(key).filter { !$0.isEmpty }
        let words = text.split(whereSeparator: \.isWhitespace)
        for start in wake.indices {
            let tail = Array(wake[start...])
            guard words.count >= tail.count, words.prefix(tail.count).map(key) == tail else { continue }
            return words.dropFirst(tail.count).joined(separator: " ")
        }
        return text
    }

    static func split(_ instruction: String) -> (system: String, context: String?) {
        guard let mark = instruction.range(of: "\n\nNow: ") else { return (instruction + note, nil) }
        let context = instruction[mark.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(instruction[..<mark.lowerBound]) + note, "Context for this conversation (background, not a request):\n\(context)")
    }

    private let system: String
    private let context: String?
    private let tools: [[String: Any]]
    private var history: [[String: Any]] = []
    private var pendingContext: [String] = []
    private var pendingFrame: Data?
    private var wanted = false
    private var generation = 0
    private var queue: [Input] = []
    private var busy = false
    private var turn: Task<Void, Never>?
    private var primed: Task<Void, Never>?
    private var toolWaiter: CheckedContinuation<(responses: [JSON], screenshot: Data?), Never>?

    private var preroll = Data()
    private var utterance = Data()
    private var carried: Data?
    private var speaking = false
    private var voicedMs = 0
    private var silentMs = 0
    private var noiseFloor: Float = 0.02
    private var peakLevel: Float = 0
    private var speechEndedAt = Date()

    private var turnBase = 0
    private var currentAudio: Data?
    private var outputStarted = false
    private var spoken = ""
    private var firstAudioLogged = false
    private var turnPhases: [LatencyTracker.Phase] = []
    private var turnRecorded = false
    private var firstSentenceAt: Date?

    init(instruction: String, declarations: [JSON]) {
        (system, context) = LocalSession.split(instruction)
        tools = LocalLLM.tools(declarations: declarations)
        Log.write("local: prompt \(system.count) characters, \(tools.count) tools (\(encodeJSON(tools).count) characters)")
    }

    func open() {
        wanted = true
        Task { [weak self] in
            do {
                guard await LocalLLM.isUp() else {
                    throw FridayError("The local model server is not running at \(Config.localURL.absoluteString). Start it in Friday > Local Models")
                }
                if let self { self.primed = Task { _ = try? await LocalLLM.prime(system: self.system, tools: self.tools, lead: self.context ?? "Hi.") } }
                _ = try await Parakeet.shared.prepare()
                try await LocalTTS.shared.prepare()
                guard let self, self.wanted else { return }
                self.isReady = true
                Log.write("local: voice session ready (\(Config.localModel))")
                self.onEvent(.ready(resumed: false))
            } catch {
                guard let self, self.wanted else { return }
                self.wanted = false
                self.onEvent(.closed(error.localizedDescription))
            }
        }
    }

    func close() {
        wanted = false
        isReady = false
        generation += 1
        turn?.cancel()
        turn = nil
        toolWaiter?.resume(returning: ([], nil))
        toolWaiter = nil
        queue.removeAll()
        pendingContext.removeAll()
        pendingFrame = nil
        busy = false
        resetSpeech()
        history.removeAll()
    }

    static func prime() async throws {
        try await LocalLLM.prime(system: split(Persona.instruction()).system, tools: LocalLLM.tools(declarations: Tools.declarations(live: true)))
    }

    func dropConnection() {}

    func sendFrame(_ jpeg: Data) {
        guard !jpeg.isEmpty else { return }
        pendingFrame = jpeg
    }

    func sendImage(_ jpeg: Data, note: String) {
        sendFrame(jpeg)
    }

    func sendContext(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingContext.append(trimmed)
    }

    func consumePendingForTesting() -> (context: [String], frame: Data?) {
        let result = (pendingContext, pendingFrame)
        pendingContext.removeAll()
        pendingFrame = nil
        return result
    }

    func sendText(_ text: String) {
        guard isReady else { return }
        enqueue(.text(text))
    }

    func sendToolResponses(_ responses: [JSON], screenshot: Data? = nil) {
        toolWaiter?.resume(returning: (responses, screenshot))
        toolWaiter = nil
    }

    func sendAudio(_ pcm: Data) {
        guard isReady else { return }
        let ms = pcm.count / 32
        let level = AudioIO.level(of: pcm)
        let startLevel = max(0.06, min(AudioIO.speechLevel, noiseFloor * 2.5 + 0.025))
        let holdLevel = max(0.04, min(startLevel * 0.75, noiseFloor * 1.8 + 0.015))
        if !speaking {
            if level < startLevel { noiseFloor = noiseFloor * 0.95 + level * 0.05 }
            let voiced = level > startLevel
            preroll.append(pcm)
            if preroll.count > LocalSession.prerollBytes { preroll.removeFirst(preroll.count - LocalSession.prerollBytes) }
            voicedMs = voiced ? voicedMs + ms : 0
            let needed = busy ? LocalSession.bargeInMs : LocalSession.startMs
            guard voicedMs >= needed else { return }
            speaking = true
            silentMs = 0
            peakLevel = level
            utterance = preroll
            preroll = Data()
            Log.write(String(format: "local: speech started (level=%.3f, floor=%.3f, threshold=%.3f)", level, noiseFloor, startLevel))
            if busy || toolWaiter != nil { interrupt() }
            return
        }
        peakLevel = max(peakLevel, level)
        let voiced = level > holdLevel
        utterance.append(pcm)
        silentMs = voiced ? 0 : silentMs + ms
        if utterance.count >= LocalSession.maxSpeechBytes || (!holdsTurns() && silentMs >= LocalSession.endSilenceMs) {
            finishUtterance()
        }
    }

    func endAudioStream() {
        if speaking { finishUtterance() }
    }

    private func resetSpeech() {
        speaking = false
        voicedMs = 0
        silentMs = 0
        peakLevel = 0
        preroll = Data()
        utterance = Data()
        carried = nil
    }

    private func finishUtterance() {
        var pcm = utterance
        let peak = peakLevel
        speaking = false
        voicedMs = 0
        silentMs = 0
        peakLevel = 0
        utterance = Data()
        if let carried {
            pcm = carried + pcm
            self.carried = nil
        }
        guard pcm.count >= LocalSession.minSpeechBytes else { return }
        Log.write(String(format: "local: speech ended (%d ms, peak=%.3f)", pcm.count / 32, peak))
        speechEndedAt = Date()
        onEvent(.userStoppedSpeaking)
        enqueue(.audio(pcm))
    }

    private func interrupt() {
        generation += 1
        turn?.cancel()
        turn = nil
        toolWaiter?.resume(returning: ([], nil))
        toolWaiter = nil
        queue.removeAll { if case .audio = $0 { return true } else { return false } }
        if outputStarted {
            let said = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty { history.append(["role": "assistant", "content": said]) }
        } else {
            if history.count > turnBase { history.removeSubrange(turnBase...) }
            carried = currentAudio
        }
        currentAudio = nil
        busy = false
        onEvent(.interrupted)
    }

    private func enqueue(_ input: Input) {
        queue.append(input)
        if !busy { next() }
    }

    private func next() {
        guard wanted, !busy, !queue.isEmpty else { return }
        busy = true
        let input = queue.removeFirst()
        turnBase = history.count
        outputStarted = false
        spoken = ""
        firstAudioLogged = false
        turnPhases = []
        turnRecorded = false
        firstSentenceAt = nil
        if case .text = input { speechEndedAt = Date() }
        if case .audio(let pcm) = input { currentAudio = pcm }
        let gen = generation
        turn = Task { [weak self] in await self?.run(input, gen: gen) }
    }

    private func finish(_ gen: Int) {
        guard gen == generation else { return }
        busy = false
        currentAudio = nil
        onEvent(.turnComplete)
        next()
    }

    private func run(_ input: Input, gen: Int) async {
        let text: String
        switch input {
        case .text(let value):
            text = value
        case .audio(let pcm):
            let started = Date()
            let sttStartMs = LocalSession.ms(since: speechEndedAt)
            let heard = (try? await Parakeet.shared.transcribe(Parakeet.samples(pcm))) ?? ""
            guard gen == generation else { return }
            let sttMs = LocalSession.ms(since: started)
            turnPhases.append(.init(kind: .stt, startMs: sttStartMs, durationMs: sttMs))
            let trimmed = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            text = history.isEmpty && Config.wakeWord ? LocalSession.removingWakePhrase(trimmed) : trimmed
            Log.write("local: heard \"\(trimmed)\" (speech to text \(sttMs) ms)")
            guard text.count > 1 else { return finish(gen) }
            onEvent(.inputText(text))
        }
        stripScreenshots()
        let recalled = pendingContext
        pendingContext.removeAll()
        let circled = pendingFrame
        pendingFrame = nil
        var prefixParts: [String] = []
        if !recalled.isEmpty {
            prefixParts.append("Background context from memory (reference only):\n" + recalled.joined(separator: "\n\n"))
        }
        if let circled {
            let visStart = Date()
            let visStartMs = LocalSession.ms(since: speechEndedAt)
            let ask = "The user drew a bright blue mark on the screen. " + text
            let seen = (try? await LocalLLM.describe(screen: circled, about: ask)) ?? ""
            guard gen == generation else { return }
            let visMs = LocalSession.ms(since: visStart)
            turnPhases.append(.init(kind: .vision, startMs: visStartMs, durationMs: visMs))
            Log.write("local: drawn screen described by \(Config.localVisionModel) in \(visMs) ms")
            let ui = Computer.shared.uiSummary()
            var note = seen.isEmpty ? "The user drew on the screen, but the screen could not be read." : "The user drew a bright blue mark on screen. Screen: \(seen)"
            if !ui.isEmpty { note += "\n\n\(ui)" }
            prefixParts.append(note)
        }
        let userContent = prefixParts.isEmpty ? text : prefixParts.joined(separator: "\n\n") + "\n\nUser: " + text
        history.append(["role": "user", "content": userContent])
        trimHistory()
        do {
            var lastFailedTool = ""
            var consecutiveToolErrors = 0
            for _ in 0..<8 {
                let (said, calls) = try await respond(gen: gen)
                guard gen == generation else { return }
                if calls.isEmpty {
                    if !said.isEmpty { history.append(["role": "assistant", "content": said]) }
                    break
                }
                let toolStart = Date()
                let toolStartMs = LocalSession.ms(since: speechEndedAt)
                let result: (responses: [JSON], screenshot: Data?) = await withCheckedContinuation { continuation in
                    toolWaiter = continuation
                    onEvent(.toolCalls(calls.map(\.asGemini)))
                }
                guard gen == generation else { return }
                turnPhases.append(.init(kind: .tools, startMs: toolStartMs, durationMs: LocalSession.ms(since: toolStart)))
                history.append(["role": "assistant", "content": said, "tool_calls": calls.map { call in
                    ["id": call.id, "type": "function",
                     "function": ["name": call.name, "arguments": LocalSession.json(call.arguments)]] as [String: Any]
                }])
                let responses = result.responses
                var stepFailedTool: String?
                for (index, call) in calls.enumerated() {
                    let match = responses.first { ($0["id"] as? String) == call.id } ?? (index < responses.count ? responses[index] : nil)
                    let payload = match?["response"] ?? ["error": "no result"]
                    if let dict = payload as? JSON, (dict["status"] as? String) == "error" || dict["error"] != nil {
                        stepFailedTool = call.name
                    }
                    history.append(["role": "tool", "tool_call_id": call.id,
                                    "content": LocalSession.json(payload)])
                }
                if let failed = stepFailedTool {
                    consecutiveToolErrors = (failed == lastFailedTool) ? consecutiveToolErrors + 1 : 1
                    lastFailedTool = failed
                    if consecutiveToolErrors >= 2 {
                        Log.write("local: breaking repeated error loop on tool \(failed)")
                        stripScreenshots()
                        break
                    }
                } else {
                    lastFailedTool = ""
                    consecutiveToolErrors = 0
                }
                if let screenshot = result.screenshot {
                    stripScreenshots()
                    let visStart = Date()
                    let visStartMs = LocalSession.ms(since: speechEndedAt)
                    let width = Int(Config.visionMaxWidth(for: text))
                    let seen = (try? await LocalLLM.describe(screen: screenshot, about: text)) ?? ""
                    guard gen == generation else { return }
                    let visMs = LocalSession.ms(since: visStart)
                    turnPhases.append(.init(kind: .vision, startMs: visStartMs, durationMs: visMs))
                    Log.write("local: screen described by \(Config.localVisionModel) at \(width)px in \(visMs) ms")
                    let ui = Computer.shared.uiSummary()
                    var content = seen.isEmpty ? "(the screen could not be read)" : "Screen: \(seen)"
                    if !ui.isEmpty { content += "\n\n\(ui)" }
                    history.append(["role": "user", "content": content])
                }
            }
            stripScreenshots()
            finish(gen)
        } catch is CancellationError {
        } catch {
            guard gen == generation else { return }
            Log.write("local: turn failed: \(error.localizedDescription)")
            busy = false
            onEvent(.closed(error.localizedDescription))
        }
    }

    private func respond(gen: Int) async throws -> (String, [LocalLLM.ToolCall]) {
        let (sentences, feed) = AsyncStream<String>.makeStream()
        let speaker = Task { [weak self] in
            for await sentence in sentences {
                guard let self, gen == self.generation else { return }
                await self.speak(sentence, gen: gen)
            }
        }
        var chunker = SpeechChunker()
        var text = ""
        var calls: [LocalLLM.ToolCall] = []
        var firstToken = true
        let primeStart = Date()
        let primeStartMs = LocalSession.ms(since: speechEndedAt)
        await primed?.value
        let primeMs = LocalSession.ms(since: primeStart)
        if primeMs >= 5 {
            turnPhases.append(.init(kind: .prime, startMs: primeStartMs, durationMs: primeMs))
        }
        let started = Date()
        let reqStartMs = LocalSession.ms(since: speechEndedAt)
        let lead: [[String: Any]] = context.map { [["role": "user", "content": $0]] } ?? []
        let allHistory = lead + history
        let phaseKind: LatencyTracker.PhaseKind = LocalLLM.containsImage(allHistory) ? .vision : .llm
        do {
            for try await delta in LocalLLM.stream(system: system, history: allHistory, tools: tools) {
                guard gen == generation else { throw CancellationError() }
                switch delta {
                case .text(let piece):
                    if firstToken {
                        firstToken = false
                        let ttft = LocalSession.ms(since: started)
                        Log.write("local: first token \(ttft) ms after the request")
                        turnPhases.append(.init(kind: phaseKind, startMs: reqStartMs, durationMs: ttft))
                    }
                    text += piece
                    for sentence in chunker.push(piece) {
                        if firstSentenceAt == nil { firstSentenceAt = Date() }
                        feed.yield(sentence)
                    }
                case .calls(let found):
                    if firstToken {
                        firstToken = false
                        turnPhases.append(.init(kind: phaseKind, startMs: reqStartMs, durationMs: LocalSession.ms(since: started)))
                    }
                    calls = found
                }
            }
            if let tail = chunker.flush() {
                if firstSentenceAt == nil { firstSentenceAt = Date() }
                feed.yield(tail)
            }
        } catch {
            feed.finish()
            speaker.cancel()
            throw error
        }
        feed.finish()
        await speaker.value
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }

    private func speak(_ sentence: String, gen: Int) async {
        let clean = SpeechChunker.speakable(sentence)
        guard !clean.isEmpty, gen == generation else { return }
        let ttsStart = firstSentenceAt ?? Date()
        let ttsStartMs = LocalSession.ms(since: speechEndedAt)
        do {
            let pcm = try await LocalTTS.shared.speak(clean)
            guard gen == generation else { return }
            if !firstAudioLogged {
                firstAudioLogged = true
                let totalMs = LocalSession.ms(since: speechEndedAt)
                Log.write("local: first audio \(totalMs) ms after you stopped speaking")
                turnPhases.append(.init(kind: .tts, startMs: min(ttsStartMs, totalMs), durationMs: LocalSession.ms(since: ttsStart)))
                if !turnRecorded {
                    turnRecorded = true
                    LatencyTracker.shared.record(.init(mode: "local", model: Config.localModel, totalMs: totalMs, phases: turnPhases))
                }
            }
            outputStarted = true
            onEvent(.outputText(sentence + " "))
            spoken += sentence + " "
            var offset = 0
            while offset < pcm.count {
                let end = min(pcm.count, offset + 24000)
                onEvent(.audio(Data(pcm[offset..<end])))
                offset = end
            }
        } catch {
            Log.write("local: speech failed: \(error.localizedDescription)")
        }
    }

    private func stripScreenshots() {
        for index in history.indices.reversed() {
            guard (history[index]["role"] as? String) == "user",
                  LocalLLM.containsImage([history[index]]) else { continue }
            history.remove(at: index)
            if index < turnBase { turnBase -= 1 }
        }
    }

    private func trimHistory() {
        if history.count > 40 { history.removeFirst(history.count - 40) }
        while let first = history.first, (first["role"] as? String) != "user" { history.removeFirst() }
        turnBase = max(0, history.count - 1)
    }

    private static func json(_ value: Any) -> String {
        String(data: encodeJSON(value), encoding: .utf8) ?? "{}"
    }

    private static func ms(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

struct SpeechChunker {
    private var buffer = ""
    private var emitted = 0

    mutating func push(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let cut = nextCut() {
            let sentence = String(buffer[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[cut...])
            if !sentence.isEmpty {
                out.append(sentence)
                emitted += 1
            }
        }
        return out
    }

    mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private func nextCut() -> String.Index? {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let character = buffer[index]
            let next = buffer.index(after: index)
            if character == "\n" { return next }
            let followedBySpace = next < buffer.endIndex && buffer[next].isWhitespace
            if ".!?…".contains(character), followedBySpace { return next }
            if emitted == 0, ",;:".contains(character), followedBySpace, buffer.distance(from: buffer.startIndex, to: index) >= 24 {
                return next
            }
            index = next
        }
        return nil
    }

    static func speakable(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"https?://\S+"#, with: "link", options: .regularExpression)
        result.removeAll { "*_#`>|".contains($0) }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
