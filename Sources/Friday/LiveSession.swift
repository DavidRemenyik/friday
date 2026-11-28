import Foundation

@MainActor
final class LiveSession {
    enum Event {
        case ready(resumed: Bool)
        case audio(Data)
        case inputText(String)
        case outputText(String)
        case userStoppedSpeaking
        case interrupted
        case turnComplete
        case toolCalls([JSON])
        case toolCallsCancelled([String])
        case reconnecting
        case closed(String)
    }

    var onEvent: (Event) -> Void = { _ in }
    var holdsTurns: @MainActor () -> Bool = { false }
    private(set) var reconnects = 0
    private(set) var isReady = false

    private let instruction: String
    private let declarations: [JSON]
    private var socket: URLSessionWebSocketTask?
    private var handle: String?
    private var wanted = false
    private var epoch = 0
    private var failures = 0
    private var accountMode = false
    private static let traces = ProcessInfo.processInfo.environment["FRIDAY_TRACE"] != nil

    init(instruction: String, declarations: [JSON]) {
        self.instruction = instruction
        self.declarations = declarations
    }

    func open() {
        accountMode = Config.mode == .account
        wanted = true
        connect()
    }

    func close() {
        wanted = false
        epoch += 1
        isReady = false
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        if accountMode { handle = nil }
    }

    func dropConnection() {
        socket?.cancel(with: .abnormalClosure, reason: nil)
    }

    func sendAudio(_ pcm: Data) {
        guard isReady else { return }
        send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": pcm.base64EncodedString()]]])
    }

    func endAudioStream() {
        guard isReady else { return }
        send(["realtimeInput": ["audioStreamEnd": true]])
    }

    func sendFrame(_ jpeg: Data) {
        guard isReady else { return }
        send(["realtimeInput": ["video": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]])
    }

    func sendText(_ text: String) {
        guard isReady else { return }
        if accountMode {
            send(["realtimeInput": ["text": text]])
            return
        }
        send(["clientContent": ["turns": [["role": "user", "parts": [["text": text]]]], "turnComplete": true]])
    }

    func sendToolResponses(_ responses: [JSON], screenshot: Data? = nil) {
        guard isReady else { return }
        guard let screenshot, !responses.isEmpty else {
            send(["toolResponse": ["functionResponses": responses]])
            return
        }
        let image: JSON = ["inlineData": ["mimeType": "image/jpeg", "data": screenshot.base64EncodedString()]]
        if accountMode {
            var attached = responses
            attached[attached.count - 1]["parts"] = [image]
            send(["toolResponse": ["functionResponses": attached]])
            return
        }
        send(["toolResponse": ["functionResponses": responses.map { $0.merging(["scheduling": "SILENT"]) { $1 } }]])
        send(["clientContent": ["turns": [["role": "user", "parts": [image, ["text": LiveSession.screenshotCaption]]]], "turnComplete": true]])
    }

    static let screenshotCaption = "[screenshot] The screen after your action. Check it before your next step and take coordinates only from it."

    private func setup() -> JSON {
        let resumption: JSON = handle.map { ["handle": $0] } ?? [:]
        var setup: JSON = [
            "model": accountMode ? "models/\(Config.liveModel)"
                : "projects/\(Config.project)/locations/\(Config.liveLocation)/publishers/google/models/\(Config.liveModel)",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": Config.voice]]],
            ],
            "systemInstruction": ["parts": [["text": instruction]]],
            "tools": [["functionDeclarations": declarations]],
            "inputAudioTranscription": JSON(),
            "outputAudioTranscription": JSON(),
            "contextWindowCompression": ["slidingWindow": JSON()],
            "sessionResumption": resumption,
        ]
        if holdsTurns() { setup["realtimeInputConfig"] = ["automaticActivityDetection": ["silenceDurationMs": 20000]] }
        return setup
    }

    private func connect() {
        epoch += 1
        let mine = epoch
        isReady = false
        Task { [weak self] in
            guard let self else { return }
            var opened: URLSessionWebSocketTask?
            let accountMode = self.accountMode
            do {
                let request: URLRequest
                if accountMode {
                    request = try await Account.shared.liveRequest()
                } else {
                    let token = try await GoogleAuth.shared.token()
                    guard mine == self.epoch, self.wanted else { return }
                    let address = "wss://\(Config.liveLocation)-aiplatform.googleapis.com/ws/google.cloud.aiplatform.v1.LlmBidiService/BidiGenerateContent"
                    var vertex = URLRequest(url: URL(string: address)!)
                    vertex.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    vertex.setValue(Config.project, forHTTPHeaderField: "x-goog-user-project")
                    request = vertex
                }
                guard mine == self.epoch, self.wanted else { return }
                let socket = URLSession.shared.webSocketTask(with: request)
                socket.maximumMessageSize = 32 * 1024 * 1024
                opened = socket
                self.socket = socket
                socket.resume()
                self.send(["setup": self.setup()])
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
                if accountMode, let opened {
                    let status = (opened.response as? HTTPURLResponse)?.statusCode ?? 0
                    guard opened.closeCode == .policyViolation || (400..<500).contains(status) else {
                        self.lost("Friday Cloud Live connection closed (\(opened.closeCode.rawValue))")
                        return
                    }
                    let reason = opened.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    self.wanted = false
                    self.onEvent(.closed(!reason.isEmpty ? reason : status == 429 ? Account.usageSpent
                        : "Friday Cloud refused the Live connection (\(status))."))
                } else {
                    let reason = opened?.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    self.lost(reason.isEmpty ? error.localizedDescription : reason)
                }
            }
        }
    }

    private func lost(_ reason: String) {
        isReady = false
        failures += 1
        Log.write("live: connection lost (\(failures)): \(reason)")
        if failures > 5 {
            wanted = false
            onEvent(.closed(reason))
            return
        }
        if failures >= 2 { handle = nil }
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
        guard let message = decodeJSON(data) else { return }
        if LiveSession.traces {
            let content = (message["serverContent"] as? JSON)?.keys.sorted().joined(separator: ",") ?? ""
            Log.write("live trace: \(message.keys.sorted().joined(separator: ",")) [\(content)]")
        }
        if message["setupComplete"] != nil {
            isReady = true
            failures = 0
            Log.write("live: ready (resumed: \(handle != nil))")
            onEvent(.ready(resumed: handle != nil))
        }
        if let update = message["sessionResumptionUpdate"] as? JSON,
           (update["resumable"] as? Bool) == true, let fresh = update["newHandle"] as? String, !fresh.isEmpty {
            handle = fresh
        }
        if message["goAway"] != nil {
            Log.write("live: server asked to reconnect")
            reconnects += 1
            socket?.cancel(with: .normalClosure, reason: nil)
            connect()
            return
        }
        if let activity = message["voiceActivity"] as? JSON, (activity["type"] as? String) == "ACTIVITY_END" {
            onEvent(.userStoppedSpeaking)
        }
        if let call = message["toolCall"] as? JSON, let calls = call["functionCalls"] as? [JSON] {
            onEvent(.toolCalls(calls))
        }
        if let cancellation = message["toolCallCancellation"] as? JSON, let ids = cancellation["ids"] as? [String] {
            onEvent(.toolCallsCancelled(ids))
        }
        guard let content = message["serverContent"] as? JSON else { return }
        if (content["interrupted"] as? Bool) == true { onEvent(.interrupted) }
        if let heard = (content["inputTranscription"] as? JSON)?["text"] as? String { onEvent(.inputText(heard)) }
        if let said = (content["outputTranscription"] as? JSON)?["text"] as? String { onEvent(.outputText(said)) }
        for part in ((content["modelTurn"] as? JSON)?["parts"] as? [JSON]) ?? [] {
            if let encoded = (part["inlineData"] as? JSON)?["data"] as? String, let audio = Data(base64Encoded: encoded) {
                onEvent(.audio(audio))
            }
        }
        if (content["turnComplete"] as? Bool) == true { onEvent(.turnComplete) }
    }

    private func send(_ message: JSON) {
        guard let socket, let text = String(data: encodeJSON(message), encoding: .utf8) else { return }
        if LiveSession.traces {
            let inner = (message.values.first as? JSON)?.keys.sorted().joined(separator: ",") ?? ""
            Log.write("live trace: send \(message.keys.first ?? "") [\(inner)] \(text.count) chars")
        }
        let isAccount = accountMode
        socket.send(.string(text)) { failure in
            if let failure {
                Log.write(isAccount ? "live: Gemini send failed" : "live: send failed: \(failure.localizedDescription)")
            }
        }
    }
}
