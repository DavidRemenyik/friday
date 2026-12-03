import Foundation

@MainActor
final class RealtimeSession: VoiceSession {
    var onEvent: (LiveSession.Event) -> Void = { _ in }
    var holdsTurns: @MainActor () -> Bool = { false }
    private(set) var reconnects = 0
    private(set) var isReady = false
    let wantsAutomaticFrames = true
    let supportsDeferredToolReply = false

    static let defaultModel = "gpt-realtime-2.1-mini"
    static let defaultVoice = "marin"

    private let instruction: String
    private let declarations: [JSON]
    private var socket: URLSessionWebSocketTask?
    private var wanted = false
    private var epoch = 0
    private var failures = 0
    private var held = false
    private var responding = false
    private var playbackEnds = Date.distantPast
    private var lastSample: Int16 = 0
    private var phase = 0.0

    init(instruction: String, declarations: [JSON]) {
        self.instruction = instruction
        self.declarations = declarations
    }

    func open() {
        wanted = true
        connect()
    }

    func close() {
        wanted = false
        epoch += 1
        isReady = false
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
    }

    func dropConnection() {
        socket?.cancel(with: .abnormalClosure, reason: nil)
    }

    func sendAudio(_ pcm: Data) {
        guard isReady, !pcm.isEmpty else { return }
        send(["type": "input_audio_buffer.append", "audio": upsample(pcm).base64EncodedString()])
    }

    func endAudioStream() {
        guard isReady, held else { return }
        send(["type": "input_audio_buffer.commit"])
        respond()
    }

    func sendFrame(_ jpeg: Data) {
        guard isReady, !jpeg.isEmpty else { return }
        addUserItem([image(jpeg)])
    }

    func sendImage(_ jpeg: Data, note: String) {
        guard isReady, !jpeg.isEmpty else { return }
        var content = [image(jpeg)]
        if !note.isEmpty { content.append(["type": "input_text", "text": note]) }
        addUserItem(content)
    }

    func sendText(_ text: String) {
        guard isReady, !text.isEmpty else { return }
        addUserItem([["type": "input_text", "text": text]])
        respond()
    }

    func sendContext(_ text: String) {
        guard isReady, !text.isEmpty else { return }
        addUserItem([["type": "input_text", "text": text]])
    }

    func sendToolResponses(_ responses: [JSON], screenshot: Data?) {
        guard isReady, !responses.isEmpty else { return }
        for response in responses {
            let output = String(data: encodeJSON((response["response"] as? JSON) ?? [:]), encoding: .utf8) ?? "{}"
            send(["type": "conversation.item.create",
                  "item": ["type": "function_call_output", "call_id": (response["id"] as? String) ?? "", "output": output]])
        }
        if let screenshot, !screenshot.isEmpty {
            addUserItem([image(screenshot), ["type": "input_text", "text": LiveSession.screenshotCaption]])
        }
        let silent = responses.allSatisfy { ($0["scheduling"] as? String) == "SILENT" }
        if !silent || screenshot != nil { respond() }
    }

    private func image(_ jpeg: Data) -> JSON {
        ["type": "input_image", "image_url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"]
    }

    private func addUserItem(_ content: [JSON]) {
        send(["type": "conversation.item.create", "item": ["type": "message", "role": "user", "content": content]])
    }

    private func respond() {
        if responding { send(["type": "response.cancel"]) }
        send(["type": "response.create"])
    }

    private func upsample(_ pcm: Data) -> Data {
        let count = pcm.count / 2
        var out = [Int16]()
        out.reserveCapacity(count * 3 / 2 + 2)
        pcm.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            var previous = Double(lastSample)
            var position = phase
            for index in 0..<count {
                let current = Double(Int16(littleEndian: source[index]))
                while position < 1.0 {
                    out.append(Int16(clamping: Int((previous + (current - previous) * position).rounded())))
                    position += 2.0 / 3.0
                }
                position -= 1.0
                previous = current
            }
            if count > 0 { lastSample = Int16(littleEndian: source[count - 1]) }
            phase = position
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func tools(_ declarations: [JSON]) -> [JSON] {
        declarations.compactMap { declaration in
            guard let name = declaration["name"] as? String else { return nil }
            let schema = declaration["parametersJsonSchema"] ?? declaration["parameters"].map(Provider.normalizeSchema)
            return ["type": "function", "name": name, "description": (declaration["description"] as? String) ?? "",
                    "parameters": schema ?? ["type": "object", "properties": JSON()]]
        }
    }

    static func modelName(_ configured: String) -> String {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("gpt-") ? trimmed : defaultModel
    }

    private func sessionConfig() -> JSON {
        let format: JSON = ["type": "audio/pcm", "rate": 24000]
        let detection: JSON = held
            ? ["type": "server_vad", "silence_duration_ms": 30000, "create_response": true, "interrupt_response": true]
            : ["type": "server_vad", "silence_duration_ms": 600, "create_response": true, "interrupt_response": true]
        return [
            "type": "realtime",
            "model": Self.modelName(Provider.shared.settings.liveModel),
            "instructions": instruction,
            "output_modalities": ["audio"],
            "audio": [
                "input": ["format": format, "transcription": ["model": "gpt-4o-mini-transcribe"], "turn_detection": detection],
                "output": ["format": format, "voice": Self.defaultVoice],
            ],
            "tools": Self.tools(declarations + [Provider.webSearchDeclaration]),
            "tool_choice": "auto",
        ]
    }

    private func connect() {
        epoch += 1
        let mine = epoch
        isReady = false
        responding = false
        held = holdsTurns()
        Task { [weak self] in
            guard let self else { return }
            var opened: URLSessionWebSocketTask?
            do {
                let request = try Provider.shared.realtimeRequest(model: Self.modelName(Provider.shared.settings.liveModel))
                guard mine == self.epoch, self.wanted else { return }
                let socket = URLSession.shared.webSocketTask(with: request)
                socket.maximumMessageSize = 32 * 1024 * 1024
                opened = socket
                self.socket = socket
                socket.resume()
                self.send(["type": "session.update", "session": self.sessionConfig()])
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
                guard mine == self.epoch, self.wanted else { return }
                guard let opened else {
                    self.wanted = false
                    self.onEvent(.closed((error as? FridayError)?.message ?? error.localizedDescription))
                    return
                }
                let status = (opened.response as? HTTPURLResponse)?.statusCode ?? 0
                guard opened.closeCode == .policyViolation || (400..<500).contains(status) else {
                    self.lost("OpenAI Realtime connection closed (\(opened.closeCode.rawValue))")
                    return
                }
                let reason = opened.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                self.wanted = false
                self.onEvent(.closed(!reason.isEmpty ? reason : "OpenAI refused the voice connection (\(status))."))
            }
        }
    }

    private func lost(_ reason: String) {
        isReady = false
        failures += 1
        Log.write("realtime: connection lost (\(failures)): \(reason)")
        if failures > 5 {
            wanted = false
            onEvent(.closed(reason))
            return
        }
        reconnects += 1
        onEvent(.reconnecting)
        let delay = UInt64(failures) * 400_000_000
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.wanted else { return }
            self.connect()
        }
    }

    private func receive(_ data: Data) {
        guard let message = decodeJSON(data), let type = message["type"] as? String else { return }
        switch type {
        case "session.updated":
            guard !isReady else { return }
            isReady = true
            failures = 0
            Log.write("realtime: ready (\(Self.modelName(Provider.shared.settings.liveModel)))")
            onEvent(.ready(resumed: false))
        case "input_audio_buffer.speech_started":
            if responding || Date() < playbackEnds {
                playbackEnds = .distantPast
                onEvent(.interrupted)
            }
        case "input_audio_buffer.speech_stopped":
            onEvent(.userStoppedSpeaking)
        case "conversation.item.input_audio_transcription.completed":
            if let text = message["transcript"] as? String, !text.isEmpty { onEvent(.inputText(text)) }
        case "response.created":
            responding = true
        case "response.output_audio.delta", "response.audio.delta":
            guard let encoded = message["delta"] as? String, let audio = Data(base64Encoded: encoded) else { return }
            let seconds = Double(audio.count) / 48000
            playbackEnds = max(playbackEnds, Date()).addingTimeInterval(seconds)
            onEvent(.audio(audio))
        case "response.output_audio_transcript.delta", "response.audio_transcript.delta":
            if let text = message["delta"] as? String { onEvent(.outputText(text)) }
        case "response.done":
            responding = false
            let response = (message["response"] as? JSON) ?? [:]
            let calls: [JSON] = ((response["output"] as? [JSON]) ?? []).compactMap { item in
                guard (item["type"] as? String) == "function_call", let name = item["name"] as? String else { return nil }
                let arguments = (item["arguments"] as? String).flatMap { decodeJSON(Data($0.utf8)) } ?? [:]
                return ["id": (item["call_id"] as? String) ?? "", "name": name, "args": arguments]
            }
            if !calls.isEmpty {
                onEvent(.toolCalls(calls))
            } else if (response["status"] as? String) != "cancelled" {
                onEvent(.turnComplete)
            }
        case "error":
            let error = (message["error"] as? JSON) ?? [:]
            let text = (error["message"] as? String) ?? "OpenAI Realtime error"
            let code = (error["code"] as? String) ?? ""
            Log.write("realtime: error \(code): \(text)")
            if ["invalid_api_key", "model_not_found", "insufficient_quota"].contains(code) || !isReady {
                wanted = false
                onEvent(.closed(text))
            }
        default:
            break
        }
    }

    private func send(_ message: JSON) {
        guard let socket, let text = String(data: encodeJSON(message), encoding: .utf8) else { return }
        socket.send(.string(text)) { failure in
            if failure != nil { Log.write("realtime: OpenAI send failed") }
        }
    }
}
