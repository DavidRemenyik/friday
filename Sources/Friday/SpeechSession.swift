import AppKit
import ImageIO

@MainActor
final class SpeechSession: VoiceSession {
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
    private static let note = "\n\nYour replies are spoken aloud. Keep every reply to one or two short sentences. Never promise or narrate an action without calling the tool in the same turn—if you need to open an app, click, or type, call the tool right away instead of saying 'Let me do that'. After look_at_screen or a UI action, you receive a brief screen summary plus exact 0-1000 click coordinates for interactive UI elements from macOS Accessibility—use those exact coordinates with click(x, y) instead of guessing. Call look_at_screen first whenever your answer depends on the screen; never claim screen recording is disabled unless a tool returns an error."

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
    private let route = Provider.shared.snapshot()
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
        (system, context) = SpeechSession.split(instruction)
        tools = declarations
        Log.write("speech: prompt \(system.count) characters, \(tools.count) tools (\(encodeJSON(tools).count) characters)")
    }

    func open() {
        wanted = true
        Task { [weak self] in
            do {
                _ = try await Parakeet.shared.prepare()
                try await SpeechTTS.shared.prepare()
                guard let self, self.wanted else { return }
                self.isReady = true
                Log.write("speech: voice session ready")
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
            if preroll.count > SpeechSession.prerollBytes { preroll.removeFirst(preroll.count - SpeechSession.prerollBytes) }
            voicedMs = voiced ? voicedMs + ms : 0
            let needed = busy ? SpeechSession.bargeInMs : SpeechSession.startMs
            guard voicedMs >= needed else { return }
            speaking = true
            silentMs = 0
            peakLevel = level
            utterance = preroll
            preroll = Data()
            Log.write(String(format: "speech: speech started (level=%.3f, floor=%.3f, threshold=%.3f)", level, noiseFloor, startLevel))
            if busy || toolWaiter != nil { interrupt() }
            return
        }
        peakLevel = max(peakLevel, level)
        let voiced = level > holdLevel
        utterance.append(pcm)
        silentMs = voiced ? 0 : silentMs + ms
        if utterance.count >= SpeechSession.maxSpeechBytes || (!holdsTurns() && silentMs >= SpeechSession.endSilenceMs) {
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
        guard pcm.count >= SpeechSession.minSpeechBytes else { return }
        Log.write(String(format: "speech: speech ended (%d ms, peak=%.3f)", pcm.count / 32, peak))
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
            if !said.isEmpty { history.append(["role": "model", "parts": [["text": said]]]) }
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
            let sttStartMs = SpeechSession.ms(since: speechEndedAt)
            let heard = (try? await Parakeet.shared.transcribe(Parakeet.samples(pcm))) ?? ""
            guard gen == generation else { return }
            let sttMs = SpeechSession.ms(since: started)
            turnPhases.append(.init(kind: .stt, startMs: sttStartMs, durationMs: sttMs))
            let trimmed = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            text = history.isEmpty && Config.wakeWord ? SpeechSession.removingWakePhrase(trimmed) : trimmed
            Log.write("speech: heard \"\(trimmed)\" (speech to text \(sttMs) ms)")
            guard text.count > 1 else { return finish(gen) }
            onEvent(.inputText(text))
        }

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
            let visStartMs = SpeechSession.ms(since: speechEndedAt)
            let ask = "The user drew a bright blue mark on the screen. " + text
            let seen = (try? await describe(screen: circled, about: ask)) ?? ""
            guard gen == generation else { return }
            let visMs = SpeechSession.ms(since: visStart)
            turnPhases.append(.init(kind: .vision, startMs: visStartMs, durationMs: visMs))
            Log.write("speech: drawn screen described in \(visMs) ms")
            let ui = Computer.shared.uiSummary()
            var note = seen.isEmpty ? "The user drew on the screen, but the screen could not be read." : "The user drew a bright blue mark on screen. Screen: \(seen)"
            if !ui.isEmpty { note += "\n\n\(ui)" }
            prefixParts.append(note)
        }
        let userContent = prefixParts.isEmpty ? text : prefixParts.joined(separator: "\n\n") + "\n\nUser: " + text
        history.append(["role": "user", "parts": [["text": userContent]]])
        trimHistory()
        do {
            var lastFailedTool = ""
            var consecutiveToolErrors = 0
            for _ in 0..<8 {
                let (said, calls) = try await respond(gen: gen)
                guard gen == generation else { return }
                if calls.isEmpty {
                    if !said.isEmpty { history.append(["role": "model", "parts": [["text": said]]]) }
                    break
                }
                let toolStart = Date()
                let toolStartMs = SpeechSession.ms(since: speechEndedAt)
                let result: (responses: [JSON], screenshot: Data?) = await withCheckedContinuation { continuation in
                    toolWaiter = continuation
                    onEvent(.toolCalls(calls))
                }
                guard gen == generation else { return }
                turnPhases.append(.init(kind: .tools, startMs: toolStartMs, durationMs: SpeechSession.ms(since: toolStart)))
                let spokenParts: [JSON] = said.isEmpty ? [] : [["text": said]]
                history.append(["role": "model", "parts": spokenParts + calls.map { ["functionCall": $0] }])
                var replies: [JSON] = []
                var stepFailedTool: String?
                for call in calls {
                    let id = call["id"] as? String ?? "", name = call["name"] as? String ?? ""
                    let response = result.responses.first { $0["id"] as? String == id }?["response"] as? JSON ?? ["error": "no result"]
                    if response["status"] as? String == "error" || response["error"] != nil { stepFailedTool = name }
                    replies.append(["functionResponse": ["id": id, "name": name, "response": response]])
                }
                history.append(["role": "user", "parts": replies])
                if let failed = stepFailedTool {
                    consecutiveToolErrors = (failed == lastFailedTool) ? consecutiveToolErrors + 1 : 1
                    lastFailedTool = failed
                    if consecutiveToolErrors >= 2 {
                        Log.write("speech: breaking repeated error loop on tool \(failed)")

                        break
                    }
                } else {
                    lastFailedTool = ""
                    consecutiveToolErrors = 0
                }
                if let screenshot = result.screenshot {

                    let visStart = Date()
                    let visStartMs = SpeechSession.ms(since: speechEndedAt)
                    let width = Int(Config.visionMaxWidth(for: text))
                    let seen = (try? await describe(screen: screenshot, about: text)) ?? ""
                    guard gen == generation else { return }
                    let visMs = SpeechSession.ms(since: visStart)
                    turnPhases.append(.init(kind: .vision, startMs: visStartMs, durationMs: visMs))
                    Log.write("speech: screen described at \(width)px in \(visMs) ms")
                    let ui = Computer.shared.uiSummary()
                    var content = seen.isEmpty ? "(the screen could not be read)" : "Screen: \(seen)"
                    if !ui.isEmpty { content += "\n\n\(ui)" }
                    history.append(["role": "user", "parts": [["text": content]]])
                }
            }

            finish(gen)
        } catch is CancellationError {
        } catch {
            guard gen == generation else { return }
            Log.write("speech: turn failed: \(error.localizedDescription)")
            busy = false
            onEvent(.closed(error.localizedDescription))
        }
    }

    private func respond(gen: Int) async throws -> (String, [JSON]) {
        let (sentences, feed) = AsyncStream<String>.makeStream()
        let speaker = Task { [weak self] in
            for await sentence in sentences {
                guard let self, gen == self.generation else { return }
                await self.speak(sentence, gen: gen)
            }
        }
        var chunker = SpeechChunker()
        var text = ""
        var calls: [JSON] = []
        var firstToken = true
        let started = Date()
        let reqStartMs = SpeechSession.ms(since: speechEndedAt)
        let lead: [JSON] = context.map { [["role": "user", "parts": [["text": $0]]]] } ?? []
        var body: JSON = ["systemInstruction": ["parts": [["text": system]]], "contents": lead + history,
                          "generationConfig": ["maxOutputTokens": 400]]
        if !tools.isEmpty { body["tools"] = [["functionDeclarations": tools]] }
        do {
            let reply = try await Vertex.stream(model: Config.workerModel, body: body, snapshot: route) { piece in
                guard gen == self.generation else { return }
                if firstToken {
                    firstToken = false
                    self.turnPhases.append(.init(kind: .llm, startMs: reqStartMs, durationMs: Self.ms(since: started)))
                }
                text += piece
                for sentence in chunker.push(piece) {
                    if self.firstSentenceAt == nil { self.firstSentenceAt = Date() }
                    feed.yield(sentence)
                }
            }
            calls = (reply["parts"] as? [JSON] ?? []).compactMap { $0["functionCall"] as? JSON }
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
        let ttsStartMs = SpeechSession.ms(since: speechEndedAt)
        do {
            let pcm = try await SpeechTTS.shared.speak(clean)
            guard gen == generation else { return }
            if !firstAudioLogged {
                firstAudioLogged = true
                let totalMs = SpeechSession.ms(since: speechEndedAt)
                Log.write("speech: first audio \(totalMs) ms after you stopped speaking")
                turnPhases.append(.init(kind: .tts, startMs: min(ttsStartMs, totalMs), durationMs: SpeechSession.ms(since: ttsStart)))
                if !turnRecorded {
                    turnRecorded = true
                    LatencyTracker.shared.record(.init(mode: "speech", model: Provider.resolveModel(Config.workerModel, snapshot: route), totalMs: totalMs, phases: turnPhases))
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
            Log.write("speech: speech failed: \(error.localizedDescription)")
        }
    }

    private func describe(screen: Data, about request: String) async throws -> String {
        let image = Self.resizeJPEG(screen, maxWidth: Config.visionMaxWidth(for: request))
        let body: JSON = ["contents": [["role": "user", "parts": [
            ["text": "Briefly describe the Mac screenshot, focusing on what matters for: \(request)"],
            ["inlineData": ["mimeType": "image/jpeg", "data": image.base64EncodedString()]],
        ]]], "generationConfig": ["maxOutputTokens": 110]]
        let reply = try await Provider.generate(snapshot: route, model: Config.workerModel, body: body, timeout: 60)
        return Vertex.text(of: Vertex.content(of: reply))
    }

    private static func resizeJPEG(_ jpeg: Data, maxWidth: Double) -> Data {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Double,
              width > maxWidth else { return jpeg }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxWidth),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let out = NSBitmapImageRep(cgImage: thumb).representation(using: .jpeg, properties: [.compressionFactor: 0.65]) else {
            return jpeg
        }
        return out
    }

    private func trimHistory() {
        if history.count > 40 { history.removeFirst(history.count - 40) }
        while let first = history.first, (first["role"] as? String) != "user" { history.removeFirst() }
        turnBase = max(0, history.count - 1)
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
