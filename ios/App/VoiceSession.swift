import AVFoundation
import FridayChat
import SwiftUI

final class VoiceAudio: @unchecked Sendable {
    var onMicrophone: @Sendable (Data, Float) -> Void = { _, _ in }
    var onOutputLevel: @Sendable (Float) -> Void = { _ in }
    var onPlaybackFinished: () -> Void = {}
    var onFailure: (String) -> Void = { _ in }
    private(set) var cancelsEcho = false
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let sendFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var queued = 0
    private var generation = 0
    private var running = false
    private var watch: NSObjectProtocol?

    var isPlaying: Bool { queued > 0 }

    func start() throws {
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            cancelsEcho = true
        } catch {
            NSLog("voice: echo cancelling unavailable: \(error.localizedDescription)")
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.restart()
        }
        try run()
    }

    private func restart() {
        guard running else { return }
        NSLog("voice: audio configuration changed, restarting")
        halt()
        do { try run() } catch { onFailure(error.localizedDescription) }
    }

    private func halt() {
        running = false
        generation += 1
        queued = 0
        player.stop()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        player.removeTap(onBus: 0)
    }

    private func run() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, AVAudioConverter(from: format, to: sendFormat) != nil else {
            throw ChatError("Friday can't use the microphone right now.")
        }
        let sendFormat = sendFormat
        var converter: AVAudioConverter?
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            guard let self, buffer.format.sampleRate > 0 else { return }
            if converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: sendFormat)
                if buffer.format.channelCount > 1 { converter?.channelMap = [0] }
            }
            guard let converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * sendFormat.sampleRate / buffer.format.sampleRate) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: sendFormat, frameCapacity: capacity) else { return }
            var supplied = false
            converter.convert(to: converted, error: nil) { _, status in
                if supplied {
                    status.pointee = .noDataNow
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            let count = Int(converted.frameLength)
            guard count > 0, let samples = converted.int16ChannelData?[0] else { return }
            let pcm = Data(bytes: samples, count: count * 2)
            var energy: Float = 0
            for index in 0..<count {
                let value = Float(samples[index]) / 32768
                energy += value * value
            }
            self.onMicrophone(pcm, min(1, (energy / Float(count)).squareRoot() * 6))
        }
        player.installTap(onBus: 0, bufferSize: 1024, format: playbackFormat) { [weak self] buffer, _ in
            guard let self, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let count = Int(buffer.frameLength)
            var energy: Float = 0
            for index in 0..<count { energy += samples[index] * samples[index] }
            self.onOutputLevel(min(1, (energy / Float(count)).squareRoot() * 5))
        }
        engine.prepare()
        try engine.start()
        player.play()
        running = true
    }

    func play(_ pcm: Data) {
        let count = pcm.count / 2
        guard running, count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(count)),
              let target = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            for index in 0..<count { target[index] = Float(Int16(littleEndian: source[index])) / 32768 }
        }
        queued += 1
        let scheduledIn = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, scheduledIn == self.generation else { return }
                self.queued -= 1
                if self.queued == 0 { self.onPlaybackFinished() }
            }
        }
        if !player.isPlaying { player.play() }
    }

    func flush() {
        generation += 1
        queued = 0
        player.stop()
        if running { player.play() }
    }

    func stop() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        guard running else { return }
        halt()
        if cancelsEcho {
            do { try engine.inputNode.setVoiceProcessingEnabled(false) } catch {
                NSLog("voice: could not turn echo cancelling off: \(error.localizedDescription)")
            }
        }
    }
}

@MainActor
final class VoiceSession: ObservableObject {
    enum Phase: Equatable {
        case connecting, listening, speaking
        case ended(String?)
    }

    @Published private(set) var phase = Phase.connecting
    @Published private(set) var line = ""
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0
    @Published var muted = false
    private(set) var messages: [ChatMessage] = []

    private let account: ChatAccount
    private let tools: ContextTools
    private let audio = VoiceAudio()
    private var socket: URLSessionWebSocketTask?
    private var ready = false
    private var heard = ""
    private var said = ""
    private var observers: [NSObjectProtocol] = []

    init(account: ChatAccount) {
        self.account = account
        tools = ContextTools(context: ContextClient(account: account))
    }

    var title: String {
        messages.first { $0.role == .user }.map { String($0.text.prefix(60)) } ?? "Voice chat"
    }

    func start() async {
        guard phase == .connecting, socket == nil else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            return finish("Friday needs the microphone. Turn it on in Settings, then try again.")
        }
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audioSession.setActive(true)
            watch(audioSession)
            audio.onMicrophone = { [weak self] pcm, level in
                DispatchQueue.main.async { self?.microphone(pcm, level) }
            }
            audio.onOutputLevel = { [weak self] level in
                DispatchQueue.main.async { self?.outputLevel = max(level, (self?.outputLevel ?? 0) * 0.7) }
            }
            audio.onPlaybackFinished = { [weak self] in self?.update() }
            audio.onFailure = { [weak self] reason in self?.finish(reason) }
            try audio.start()
            guard phase == .connecting else { return }
            let declarations = await tools.declarations()
            guard phase == .connecting else { return }
            try await connect(declarations)
        } catch {
            finish(error.localizedDescription)
        }
    }

    func end() {
        guard !isEnded else { return }
        finish(nil)
    }

    private var isEnded: Bool {
        if case .ended = phase { return true }
        return false
    }

    private func finish(_ reason: String?) {
        commit()
        phase = .ended(reason)
        ready = false
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        audio.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        inputLevel = 0
        outputLevel = 0
        do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } catch {
            NSLog("voice: could not release the audio session: \(error.localizedDescription)")
        }
    }

    private func watch(_ audioSession: AVAudioSession) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: audioSession, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.end() } }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: audioSession, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated { if reason == .oldDeviceUnavailable || reason == .newDeviceAvailable { self?.end() } }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: audioSession, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        })
    }

    private func connect(_ declarations: [[String: Any]]) async throws {
        var address = URLComponents(url: account.gatewayURL.appendingPathComponent("v1/live"), resolvingAgainstBaseURL: false)!
        address.scheme = address.scheme == "http" ? "ws" : "wss"
        var request = URLRequest(url: address.url!)
        request.setValue("Bearer \(try await account.idToken())", forHTTPHeaderField: "Authorization")
        guard phase == .connecting else { return }
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.maximumMessageSize = 32 * 1024 * 1024
        self.socket = socket
        socket.resume()
        let selectedVoice = UserDefaults.standard.string(forKey: "voice") ?? "Aoede"
        var tools: [[String: Any]] = [["googleSearch": [String: Any]()]]
        if !declarations.isEmpty {
            let nonBlocking = declarations.map { $0.merging(["behavior": "NON_BLOCKING"]) { $1 } }
            tools.append(["functionDeclarations": nonBlocking])
        }
        let setup: [String: Any] = [
            "model": "models/gemini-4-live",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": selectedVoice]]],
                "thinkingConfig": ["thinkingLevel": "HIGH"],
            ],
            "systemInstruction": ["parts": [["text": Self.instruction()]]],
            "tools": tools,
            "inputAudioTranscription": [String: Any](),
            "outputAudioTranscription": [String: Any](),
        ]
        send(["setup": setup])
        do {
            while true {
                let message = try await socket.receive()
                guard self.socket === socket else { return }
                switch message {
                case .data(let data): receive(data)
                case .string(let text): receive(Data(text.utf8))
                @unknown default: break
                }
            }
        } catch {
            guard self.socket === socket else { return }
            let reason = socket.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let status = (socket.response as? HTTPURLResponse)?.statusCode ?? 0
            finish(!reason.isEmpty ? reason
                : status == 429 ? "You've used today's Friday Cloud allowance."
                : status == 403 ? "Friday Cloud isn't open for your account yet."
                : "The conversation was cut off.")
        }
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if message["setupComplete"] != nil { ready = true }
        if let calls = (message["toolCall"] as? [String: Any])?["functionCalls"] as? [[String: Any]] {
            Task { await answer(calls) }
        }
        if let content = message["serverContent"] as? [String: Any] {
            if content["interrupted"] as? Bool == true {
                audio.flush()
                commit()
            }
            if let text = (content["inputTranscription"] as? [String: Any])?["text"] as? String {
                if !said.isEmpty { commit() }
                heard += text
                line = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let text = (content["outputTranscription"] as? [String: Any])?["text"] as? String {
                said += text
                line = said.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let meta = content["groundingMetadata"] as? [String: Any],
               let queries = meta["webSearchQueries"] as? [String], !queries.isEmpty {
                NSLog("voice: searched \(queries.joined(separator: ", "))")
            }
            for part in (content["modelTurn"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [] {
                if let encoded = (part["inlineData"] as? [String: Any])?["data"] as? String, let pcm = Data(base64Encoded: encoded) {
                    audio.play(pcm)
                }
            }
            let status = content["interactionStatus"] as? String
            if (content["turnComplete"] as? Bool == true && status != "IN_PROGRESS") || status == "IDLE" { commit() }
        }
        update()
    }

    private func answer(_ calls: [[String: Any]]) async {
        var responses: [[String: Any]] = []
        for call in calls {
            let name = call["name"] as? String ?? ""
            var response: [String: Any] = ["name": name, "response": await tools.run(name, call["args"] as? [String: Any] ?? [:])]
            if let id = call["id"] { response["id"] = id }
            responses.append(response)
        }
        guard ready else { return }
        send(["toolResponse": ["functionResponses": responses]])
    }

    private func microphone(_ pcm: Data, _ level: Float) {
        guard !isEnded else { return }
        inputLevel = muted ? 0 : max(level, inputLevel * 0.7)
        guard ready, !muted else { return }
        send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": pcm.base64EncodedString()]]])
    }

    private func update() {
        guard !isEnded else { return }
        phase = !ready ? .connecting : audio.isPlaying ? .speaking : .listening
        if phase != .speaking { outputLevel = 0 }
    }

    private func commit() {
        let user = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let friday = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty { messages.append(ChatMessage(role: .user, text: user)) }
        if !friday.isEmpty { messages.append(ChatMessage(role: .friday, text: friday)) }
        heard = ""
        said = ""
    }

    private func send(_ message: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: message), let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { failure in
            if let failure { NSLog("voice: send failed: \(failure.localizedDescription)") }
        }
    }

    private static func instruction() -> String {
        let date = Date().formatted(date: .complete, time: .shortened)
        return """
            You are Friday, the user's assistant, talking with them by voice on their iPhone. You share one memory with Friday on their Mac: \
            use your tools to read what they saved, their Today list, what they did on the Mac and their days, \
            and to save new notes. Look things up before you say you do not know something about them. \
            When the user asks you to do something on their Mac, call friday_mac_task with one complete instruction so Friday on their Mac handles it.
            Speak in the language the user speaks. Keep answers short and natural to hear: no markdown, no lists read out.
            It is \(date).
            """
    }
}
