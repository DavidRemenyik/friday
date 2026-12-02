import AppKit
import FridayUI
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
    private static let note = "\n\nYour reply is read aloud by a separate voice: write your reply as a small program, one say(\"...\"); statement per spoken sentence, each on its own line, and nothing else. For example: say(\"Sure, opening it now.\"); Keep each sentence short and plain, with no markdown or lists. To show, point at, sketch or explain something visually, call draw and say nothing yourself: the drawing explains itself aloud."
    private static let thinkHarder: JSON = [
        "name": "think_harder",
        "description": "Hand this turn to a stronger, slower model. Use it when the answer needs careful reasoning, a long or precise explanation, exact reading of dense text on the screen, or a plan with several steps. Say one short line first, such as \"Let me think about that.\", then call it. Answer everyday questions and do simple actions yourself.",
    ]
    private static let click: JSON = [
        "name": "click",
        "description": "Click one thing on the screen. Describe it in words so it cannot be confused with anything else: its label or icon, and where it is. A pointing model finds it and the pointer glides there. The result names what was under the point; a new screenshot follows.",
        "parameters": ["type": "OBJECT", "properties": [
            "target": ["type": "STRING", "description": "What to click, for example \"the blue Save button at the bottom right of the dialog\""],
            "right": ["type": "BOOLEAN", "description": "Right click"],
            "double": ["type": "BOOLEAN", "description": "Double click: opens a file or app icon"],
        ] as JSON, "required": ["target"]] as JSON,
    ]
    private static let handed = "\n\nThis turn was handed to you as the stronger model. Answer it now yourself; think_harder is not available to you."
    private static let driving = "\n\nYou are driving their screen now. Before each group of actions write one short say() line telling them what you are doing; the first one also asks them to keep their hands off the mouse. Then call the computer actions. When you are done or stopped, call finish."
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
    private var drawnLines = 0
    private var sentences = 0

    init(instruction: String, declarations: [JSON], sees: Bool = true) {
        self.instruction = instruction + CascadeSession.note
        self.declarations = declarations.map { ($0["name"] as? String) == "click" ? CascadeSession.click : $0.filter { $0.key != "behavior" } }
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
                let saidBefore = sentences
                let reply = try await respond(gen: gen, model: model)
                guard gen == generation else { return }
                let calls = ((reply["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }
                let silent = calls.isEmpty && sentences == saidBefore
                if model != Config.workerModel, silent || calls.contains(where: { ($0["name"] as? String) == "think_harder" }) {
                    escalations += 1
                    Log.write("cascade: thinking harder on \(Config.workerModel)")
                    model = Config.workerModel
                    continue
                }
                contents.append(reply)
                guard !calls.isEmpty else { break }
                if calls.contains(where: { ($0["name"] as? String) == "click" }) {
                    var answers: [JSON] = []
                    for call in calls {
                        let arguments = (call["args"] as? JSON) ?? [:]
                        let clicks = (call["name"] as? String) == "click" && answers.isEmpty
                        let result: JSON = clicks
                            ? await TakeOver.shared.point((arguments["target"] as? String) ?? "", right: (arguments["right"] as? Bool) ?? false, double: (arguments["double"] as? Bool) ?? false)
                            : ["status": "error", "message": "Not run: one screen action at a time."]
                        guard gen == generation else { return }
                        var answer: JSON = ["name": call["name"] ?? "", "response": result]
                        if let given = call["id"] { answer["id"] = given }
                        answers.append(["functionResponse": answer])
                    }
                    contents.append(["role": "user", "parts": answers])
                    if sees, let shot = try? await Screen.capture(maxWidth: 1280, quality: 0.6) {
                        guard gen == generation else { return }
                        forgetPictures()
                        contents.append(["role": "user", "parts": [CascadeSession.image(shot), ["text": LiveSession.screenshotCaption]]])
                    }
                    continue
                }
                if calls.contains(where: { ($0["name"] as? String) == "start_takeover" }) {
                    if try await drive(calls, gen: gen) { model = Config.workerModel }
                    guard gen == generation else { return }
                    continue
                }
                if let wanted = calls.first(where: { ($0["name"] as? String) == "draw" }) {
                    let lines = await draw(((wanted["args"] as? JSON)?["request"] as? String) ?? "", gen: gen)
                    guard gen == generation else { return }
                    contents.append(["role": "user", "parts": calls.map { call -> JSON in
                        let drew = (call["name"] as? String) == "draw"
                        var answer: JSON = ["name": call["name"] ?? "", "response": [
                            "status": drew && !lines.isEmpty ? "ok" : "error",
                            "message": !drew ? "Not run: the drawing took this turn." : lines.isEmpty ? "The drawing failed." : "The drawing is on screen and its explanation was spoken.",
                        ] as JSON]
                        if let given = call["id"] { answer["id"] = given }
                        return ["functionResponse": answer]
                    }])
                    if lines.isEmpty { continue }
                    contents.append(["role": "model", "parts": [["text": lines.map { "say(\(CascadeSession.quoted($0)));" }.joined(separator: "\n")]]])
                    break
                }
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

    private func drive(_ calls: [JSON], gen: Int) async throws -> Bool {
        let answer = { (call: JSON, status: String, message: String) -> JSON in
            var response: JSON = ["name": call["name"] ?? "", "response": ["status": status, "message": message] as JSON]
            if let given = call["id"] { response["id"] = given }
            return ["functionResponse": response]
        }
        let agreed = TakeOver.shared.consent(spokenYes: true)
        let begun = agreed.goal == nil ? (shot: Data?.none, error: agreed.error) : await TakeOver.shared.begin(agreed.goal ?? "")
        guard let goal = agreed.goal, let shot = begun.shot else {
            contents.append(["role": "user", "parts": calls.map { answer($0, "error", ($0["name"] as? String) == "start_takeover" ? begun.error : "Not run.") }])
            return false
        }
        contents.append(["role": "user", "parts": calls.map {
            ($0["name"] as? String) == "start_takeover" ? answer($0, "ok", "You are driving their screen now, toward: \(goal)") : answer($0, "error", "Not run: driving started.")
        } + [CascadeSession.image(shot)]])
        var ending = "", summary = "", reached = false
        do {
            steps: for _ in 0..<TakeOver.maxSteps {
                if let overdue = TakeOver.shared.overdue { ending = overdue; break }
                let reply = try await respond(gen: gen, model: Config.workerModel, driving: true)
                guard gen == generation else { throw CancellationError() }
                if let overdue = TakeOver.shared.overdue { ending = overdue; break }
                let asked = ((reply["parts"] as? [JSON]) ?? []).compactMap { $0["functionCall"] as? JSON }
                guard !asked.isEmpty else {
                    summary = Vertex.text(of: reply)
                    reached = true
                    break
                }
                contents.append(reply)
                var results: [JSON] = []
                for call in asked {
                    if !ending.isEmpty || !summary.isEmpty {
                        results.append(answer(call, "error", "Not run: driving ended."))
                    } else if (call["name"] as? String) == "finish" {
                        let arguments = (call["args"] as? JSON) ?? [:]
                        summary = (arguments["summary"] as? String) ?? "Done."
                        reached = (arguments["reached"] as? Bool) ?? false
                        results.append(answer(call, "ok", "Driving ended."))
                    } else {
                        let done = await TakeOver.shared.step(call)
                        guard gen == generation else { throw CancellationError() }
                        if let stop = done.ending {
                            ending = stop
                            results.append(answer(call, "error", "Not done: \(stop)."))
                        } else if let part = done.part {
                            results.append(part)
                        }
                    }
                }
                contents.append(["role": "user", "parts": results])
                TakeOver.forgetOldPictures(&contents)
                if !ending.isEmpty || !summary.isEmpty { break steps }
            }
        } catch {
            _ = TakeOver.shared.end(TakeOver.shared.overdue ?? "you started talking", summary: "", reached: false)
            throw error
        }
        let result = TakeOver.shared.end(ending, summary: summary, reached: reached)
        let note = [(result["note"] as? String) ?? "", summary.isEmpty ? "" : "What happened: \(summary)"].filter { !$0.isEmpty }.joined(separator: " ")
        contents.append(["role": "user", "parts": [["text": "[App] \(note)"]]])
        return true
    }

    private func respond(gen: Int, model: String, driving: Bool = false) async throws -> JSON {
        let (lines, feed) = AsyncStream<Line>.makeStream()
        let speaker = speak(lines, gen: gen)
        var body: JSON = [
            "systemInstruction": ["parts": [["text": instruction + (driving ? "\n\n" + TakeOver.instruction + CascadeSession.driving : model == Config.brainModel ? "" : CascadeSession.handed)]]],
            "contents": contents,
            "generationConfig": ["thinkingConfig": ["thinkingLevel": "LOW"]],
        ]
        let tools = model == Config.workerModel ? declarations : declarations + [CascadeSession.thinkHarder]
        if !tools.isEmpty { body["tools"] = [["functionDeclarations": tools]] }
        if driving { body["tools"] = TakeOver.tools }
        var program = SpokenProgram()
        let spokenBefore = sentences
        let asked = Date(), askedMs = CascadeSession.ms(since: speechEndedAt)
        let say = { [weak self] (sentence: String) in
            guard let self else { return }
            let clean = SpeechChunker.speakable(sentence)
            guard !clean.isEmpty else { return }
            self.sentences += 1
            if self.firstSentenceAt == nil {
                self.firstSentenceAt = Date()
                self.phases.append(.init(kind: .llm, startMs: askedMs, durationMs: CascadeSession.ms(since: asked)))
            }
            feed.yield(Line(text: sentence, audio: CascadeSession.voice(clean), index: nil))
        }
        do {
            let reply = try await Vertex.stream(model: model, body: body) { piece in
                guard gen == self.generation else { return }
                program.push(piece).forEach(say)
            }
            if gen == generation { program.flush().forEach(say) }
            let parts = (reply["parts"] as? [JSON]) ?? []
            if sentences == spokenBefore, !parts.contains(where: { $0["functionCall"] != nil }) {
                Log.write("cascade: \(model) gave nothing to say: \(Vertex.text(of: reply).prefix(300))")
            }
            feed.finish()
            await speaker.value
            return reply
        } catch {
            feed.finish()
            speaker.cancel()
            throw error
        }
    }

    private struct Line {
        let text: String
        let audio: AsyncStream<Data>
        let index: Int?
    }

    private func speak(_ lines: AsyncStream<Line>, gen: Int) -> Task<Void, Never> {
        Task { [weak self] in
            for await line in lines {
                var started = false
                for await chunk in line.audio {
                    guard let self, gen == self.generation, !Task.isCancelled else { return }
                    if !started { self.begin(line) }
                    started = true
                    self.onEvent(.audio(chunk))
                }
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                if !started { self.begin(line) }
                if let index = line.index { self.onEvent(.cue { Lessons.shared.lineEnd(index) }) }
            }
        }
    }

    private func begin(_ line: Line) {
        heardFirstAudio()
        if let index = line.index { onEvent(.cue { Lessons.shared.lineStart(index) }) }
        onEvent(.outputText(line.text + " "))
    }

    private func draw(_ request: String, gen: Int, shot: Data? = nil) async -> [String] {
        let (lines, feed) = AsyncStream<Line>.makeStream()
        let speaker = speak(lines, gen: gen)
        drawnLines = 0
        firstSentenceAt = firstSentenceAt ?? Date()
        let result = await Lessons.shared.draw(request: request, speak: false, shot: shot, paced: true) { [weak self] new in
            guard let self else { return }
            for line in new {
                feed.yield(Line(text: line, audio: CascadeSession.voice(SpeechChunker.speakable(line)), index: self.drawnLines))
                self.drawnLines += 1
            }
        }
        feed.finish()
        await speaker.value
        if let failure = result["error"] { Log.write("cascade: drawing failed: \(failure)") }
        return (result["lines"] as? [String]) ?? []
    }

    private static func quoted(_ text: String) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)) ?? Data("\"\"".utf8), encoding: .utf8) ?? "\"\""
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

struct SpokenProgram {
    private var text = ""
    private var said = 0
    private var plain: Bool?
    private var chunker = SpeechChunker()
    private static let line = try! NSRegularExpression(pattern: #"say\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|`([^`]*)`)\s*\)"#)

    mutating func push(_ piece: String) -> [String] {
        text += piece
        switch plain {
        case true?: return chunker.push(piece)
        case false?: return lines()
        case nil:
            let head = text.drop { $0.isWhitespace }
            if head.hasPrefix("say(") || head.hasPrefix("```") {
                plain = false
                return lines()
            }
            guard head.count >= 4 else { return [] }
            plain = true
            return chunker.push(text)
        }
    }

    mutating func flush() -> [String] {
        if plain == false { return lines() }
        let early = plain == nil ? chunker.push(text) : []
        return early + (chunker.flush().map { [$0] } ?? [])
    }

    private mutating func lines() -> [String] {
        let whole = text as NSString
        let matches = SpokenProgram.line.matches(in: text, range: NSRange(location: 0, length: whole.length))
        defer { said = max(said, matches.count) }
        return matches.dropFirst(said).map { match in
            if match.range(at: 1).location != NSNotFound {
                let raw = whole.substring(with: match.range(at: 1))
                let decoded = try? JSONSerialization.jsonObject(with: Data("\"\(raw)\"".utf8), options: .fragmentsAllowed) as? String
                return decoded ?? raw
            }
            if match.range(at: 2).location != NSNotFound { return whole.substring(with: match.range(at: 2)).replacingOccurrences(of: "\\'", with: "'") }
            return whole.substring(with: match.range(at: 3))
        }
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

        var script = SpokenProgram(), scripted: [String] = []
        for piece in ["```js\nsay(\"Hel", "lo, \\\"there\\\".\");\nring(10, 20, 30, 40, \"Sa", "ve\");\nsay('Second ", "line.');\nlessonTitle(\"Two lines\");\n```"] { scripted += script.push(piece) }
        scripted += script.flush()
        var talk = SpokenProgram(), talked: [String] = []
        for piece in ["Hi the", "re. How are", " you?"] { talked += talk.push(piece) }
        talked += talk.flush()
        print("cascade, scripted program: \(scripted) | plain text: \(talked)")
        guard scripted == ["Hello, \"there\".", "Second line."], talked == ["Hi there.", "How are you?"] else { return false }

        InkOverlay.shared.invisible = true
        defer { InkOverlay.shared.invisible = false }
        let artist = CascadeSession(instruction: "", declarations: [], sees: false)
        var spoken: [String] = [], cues = 0, sound = 0
        artist.onEvent = { event in
            switch event {
            case .outputText(let text): spoken.append(text.trimmingCharacters(in: .whitespaces))
            case .cue(let work):
                cues += 1
                work()
            case .audio(let chunk): sound += chunk.count
            default: break
            }
        }
        let paper = NSImage(size: NSSize(width: 1280, height: 800), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSColor.darkGray.setFill()
            NSRect(x: 560, y: 360, width: 160, height: 80).fill()
            return true
        }
        let shot = paper.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) }
        let drawn = await artist.draw("Draw a ring around the grey box in the middle and say what it is in two short lines.", gen: artist.generation, shot: shot)
        print("cascade, drawing: lines=\(drawn) | spoken=\(spoken) | cues=\(cues) | audio=\(sound) bytes")
        guard !drawn.isEmpty, spoken == drawn, cues == drawn.count * 2, sound > 24000 else { return false }

        let wide = TakeOver.standardSize(width: 1920, height: 1080), book = TakeOver.standardSize(width: 1728, height: 1117), old = TakeOver.standardSize(width: 1600, height: 1200)
        let fit = shot.flatMap { NSBitmapImageRep(data: TakeOver.fitted($0)) }
        let spot = shot == nil ? nil : await TakeOver.aim("the grey box", on: shot ?? Data())
        print("cascade, pointing: sizes \(Int(wide.width))x\(Int(wide.height)), \(Int(book.width))x\(Int(book.height)), \(Int(old.width))x\(Int(old.height)) | fitted \(fit?.pixelsWide ?? 0)x\(fit?.pixelsHigh ?? 0) | aimed at \(spot.map { "\(Int($0.x)),\(Int($0.y))" } ?? "nothing")")
        guard wide == CGSize(width: 1366, height: 768), book == CGSize(width: 1280, height: 800), old == CGSize(width: 1024, height: 768),
              fit?.pixelsWide == 1280, fit?.pixelsHigh == 800, let spot, abs(spot.x - 500) < 70, abs(spot.y - 500) < 70 else { return false }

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

    static func driveSelftest() async -> Bool {
        guard Provider.shared.canUseComputerUse else {
            print("cascade-drive: needs a signed-in home or GEMINI_API_KEY")
            return false
        }
        let practice = PracticeDesk()
        TakeOver.shared.desk = TakeOver.Desk(capture: { width, _ in practice.capture(maxWidth: width) }, act: { name, arguments in practice.act(name, arguments) }, settle: {}, real: false)
        defer { TakeOver.shared.desk = TakeOver.Desk() }
        _ = TakeOver.shared.offer("A window called Practice desk is on the screen. Follow its instruction, one step at a time, until it shows a secret phrase, then press Done. Its buttons move after every step.")
        TakeOver.shared.answered(true)
        let starter = Tools.declarations(live: true).filter { ($0["name"] as? String) == "start_takeover" }
        let session = CascadeSession(instruction: "You are Friday, a voice assistant. The user has just agreed that you do the job on their screen: call start_takeover now.", declarations: starter, sees: false)
        var said = "", sound = 0, failure = ""
        let (done, signal) = AsyncStream<Void>.makeStream()
        session.onEvent = { event in
            switch event {
            case .outputText(let text): said += text
            case .audio(let chunk): sound += chunk.count
            case .cue(let work): work()
            case .turnComplete: signal.yield()
            case .closed(let reason):
                failure = reason
                signal.yield()
            default: break
            }
        }
        session.open()
        let began = Date()
        session.sendText("Yes, go ahead.")
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 280_000_000_000)
            signal.yield()
        }
        for await _ in done { break }
        watchdog.cancel()
        session.close()
        print("cascade-drive: \(practice.passed) of 6 steps, wrong presses \(practice.wrong), \(TakeOver.shared.actions) actions, \(Int(Date().timeIntervalSince(began))) s, still driving \(TakeOver.shared.driving) | said=\(said) | audio=\(sound) bytes | failure=\(failure)")
        return failure.isEmpty && practice.finished && practice.wrong <= 1 && !TakeOver.shared.driving && !said.isEmpty && sound > 24000
    }
}
