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
    private var generation = 0
    private var running = false
    private var configured = false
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
        if listenOnly || !echoCancelling {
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
        try prepare()
        do {
            try engine.start()
        } catch {
            Log.write("audio: start failed (\(error.localizedDescription)); setting up again")
            rebuild()
            try prepare()
            try engine.start()
        }
        running = true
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
        if formatsChanged { rebuild() }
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
        let captureFormat = input.outputFormat(forBus: 0)
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        Log.write("audio: voice processing \(voiceProcessing), microphone \(captureFormat.sampleRate) Hz x\(captureFormat.channelCount), output \(outputFormat.sampleRate) Hz x\(outputFormat.channelCount)")
        guard captureFormat.sampleRate > 0, captureFormat.channelCount > 0 else {
            throw FridayError("No usable microphone found")
        }
        guard let converter = AVAudioConverter(from: captureFormat, to: sendFormat) else {
            throw FridayError("Could not set up microphone conversion")
        }
        if captureFormat.channelCount > 1 { converter.channelMap = [0] }
        let ratio = sendFormat.sampleRate / captureFormat.sampleRate

        if !listenOnly {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
        }
        if !listenOnly, outputFormat.sampleRate > 0, outputFormat.channelCount > 0 {
            let plainOutput = AVAudioFormat(standardFormatWithSampleRate: outputFormat.sampleRate, channels: outputFormat.channelCount)
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: plainOutput)
        }

        input.installTap(onBus: 0, bufferSize: 2048, format: captureFormat) { [weak self] buffer, _ in
            guard let self else { return }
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
    }
}
