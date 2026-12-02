import AVFoundation

final class AudioIO {
    var onMicrophone: (Data, Float) -> Void = { _, _ in }
    var onOutputLevel: (Float) -> Void = { _ in }
    var onPlaybackFinished: () -> Void = {}
    private(set) var cancelsEcho = false
    var echoCancelling = true
    let listenOnly: Bool

    init(listenOnly: Bool = false) {
        self.listenOnly = listenOnly
    }

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let sendFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var queued = 0
    private var scheduled = 0
    private var played = 0
    private var cues: [(after: Int, work: () -> Void)] = []
    private var generation = 0
    private var running = false
    private var configured = false
    private var echoCancellationFailed = false
    private var configuredFormats = ""
    private var configurationWatch: NSObjectProtocol?
    private(set) var deviceChanges = 0

    static let speechLevel: Float = 0.15

    static func level(of pcm: Data) -> Float {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        let energy = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).reduce(Float(0)) { total, sample in
                let value = Float(Int16(littleEndian: sample)) / 32768
                return total + value * value
            }
        }
        return min(1, (energy / Float(count)).squareRoot() * 6)
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func prepare() throws {
        guard !configured else { return }
        if listenOnly || !echoCancelling || echoCancellationFailed {
            try configure(voiceProcessing: false)
            cancelsEcho = false
        } else {
            do {
                try configure(voiceProcessing: true)
                cancelsEcho = true
            } catch {
            Log.write("audio: echo cancellation unavailable (\(error.localizedDescription)); muting the microphone while Friday speaks instead")
                rebuild()
                try configure(voiceProcessing: false)
                cancelsEcho = false
            }
        }
        configured = true
        configurationWatch = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.deviceChanged() }
    }

    func start() throws {
        guard !running else { return }
        do { try prepare() } catch {
            rebuild()
            throw error
        }
        do {
            try engine.start()
        } catch {
            Log.write("audio: start failed (\(error.localizedDescription)); setting up again without echo cancellation")
            rebuild()
            echoCancellationFailed = true
            try prepare()
            try engine.start()
        }
        running = true
    }

    @MainActor
    func startWhenReady() async throws {
        for attempt in 1... {
            try Task.checkCancellation()
            do {
                try start()
                return
            } catch where attempt < 4 {
                Log.write("audio: microphone not ready (attempt \(attempt)): \(error.localizedDescription)")
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func simulateDeviceChange() {
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }

    private var currentFormats: String {
        let input = engine.inputNode.outputFormat(forBus: 0)
        let output = engine.outputNode.inputFormat(forBus: 0)
        return "\(input.sampleRate)x\(input.channelCount) \(output.sampleRate)x\(output.channelCount)"
    }

    private func deviceChanged() {
        deviceChanges += 1
        let formatsChanged = listenOnly || currentFormats != configuredFormats
        Log.write("audio: audio device changed; \(formatsChanged ? "setting up again" : "same formats, restarting")")
        let wasRunning = running
        running = false
        if formatsChanged {
            rebuild()
            echoCancellationFailed = false
        }
        guard wasRunning else { return }
        do { try start() } catch { Log.write("audio: restart after device change failed: \(error.localizedDescription)") }
    }

    private func rebuild() {
        engine.stop()
        if configured {
            engine.inputNode.removeTap(onBus: 0)
            if engine.inputNode.isVoiceProcessingEnabled {
                do { try engine.inputNode.setVoiceProcessingEnabled(false) } catch {
                    Log.write("audio: could not turn echo cancellation off: \(error.localizedDescription)")
                }
            }
        }
        if let configurationWatch { NotificationCenter.default.removeObserver(configurationWatch) }
        configurationWatch = nil
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        configured = false
    }

    private func configure(voiceProcessing: Bool) throws {
        let input = engine.inputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let hardwareFormat = input.inputFormat(forBus: 0)
        let captureFormat = input.outputFormat(forBus: 0)
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        let microphone = AVCaptureDevice.default(for: .audio)?.localizedName ?? "unknown"
        Log.write("audio: voice processing \(voiceProcessing), microphone \(microphone) \(hardwareFormat.sampleRate) Hz x\(hardwareFormat.channelCount) (tap \(captureFormat.sampleRate) Hz x\(captureFormat.channelCount)), output \(outputFormat.sampleRate) Hz x\(outputFormat.channelCount)")
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0,
              captureFormat.sampleRate > 0, captureFormat.channelCount > 0 else {
            throw FridayError("Friday can't use the microphone \(microphone): it reports no usable audio format. Pick another input in System Settings > Sound.")
        }
        guard AVAudioConverter(from: captureFormat, to: sendFormat) != nil else {
            throw FridayError("Friday can't use the microphone \(microphone) at \(Int(captureFormat.sampleRate)) Hz x\(captureFormat.channelCount). Pick another input in System Settings > Sound.")
        }

        if !listenOnly {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
        }
        if !listenOnly, outputFormat.sampleRate > 0, outputFormat.channelCount > 0 {
            let plainOutput = AVAudioFormat(standardFormatWithSampleRate: outputFormat.sampleRate, channels: outputFormat.channelCount)
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: plainOutput)
        }

        // format nil: tap whatever the microphone delivers. A fixed format that disagrees with the
        // device (a 44.1 kHz USB mic next to 48 kHz speakers) raises an Objective-C exception Swift cannot catch.
        var converter: AVAudioConverter?
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            if converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: self.sendFormat)
                if buffer.format.channelCount > 1 { converter?.channelMap = [0] }
            }
            guard let converter, buffer.format.sampleRate > 0 else { return }
            let ratio = self.sendFormat.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: self.sendFormat, frameCapacity: capacity) else { return }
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
            self.onMicrophone(pcm, AudioIO.level(of: pcm))
        }

        if !listenOnly {
            player.installTap(onBus: 0, bufferSize: 1024, format: playbackFormat) { [weak self] buffer, _ in
                guard let self, let samples = buffer.floatChannelData?[0] else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                var energy: Float = 0
                for index in 0..<count { energy += samples[index] * samples[index] }
                self.onOutputLevel(min(1, (energy / Float(count)).squareRoot() * 5))
            }
        }

        engine.prepare()
        configuredFormats = currentFormats
    }

    func stop() {
        guard running else { return }
        running = false
        flush()
        rebuild()
    }

    var isPlaying: Bool { queued > 0 }

    func play(_ pcm: Data) {
        let count = pcm.count / 2
        guard running, count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(count)),
              let target = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            for index in 0..<count { target[index] = Float(Int16(littleEndian: source[index])) / 32768 }
        }
        queued += 1
        scheduled += 1
        let scheduledIn = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, scheduledIn == self.generation else { return }
                self.queued -= 1
                self.played += 1
                let due = self.cues.filter { $0.after <= self.played }
                self.cues.removeAll { $0.after <= self.played }
                due.forEach { $0.work() }
                if self.queued == 0 { self.onPlaybackFinished() }
            }
        }
        if !player.isPlaying { player.play() }
    }

    func cue(_ work: @escaping () -> Void) {
        guard running, queued > 0 else { return work() }
        cues.append((scheduled, work))
    }

    func flush() {
        generation += 1
        queued = 0
        played = scheduled
        cues = []
        player.stop()
    }
}
