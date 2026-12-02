import AVFoundation
import Speech

@MainActor
final class WakeWord {
    var onWake: () -> Void = {}
    private var input: AsyncStream<Data>.Continuation?

    var isListening: Bool { input != nil }

    func start(phrase: String) {
        guard input == nil else { return }
        let engine = Config.speechEngine
        if engine == .apple, #unavailable(macOS 26) {
            Log.write("wake: Apple's speech engine needs macOS 26 or later")
            return
        }
        let (audio, input) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(100))
        self.input = input
        Task { [weak self] in
            do {
                let heard: @MainActor () -> Void = { [weak self] in self?.heard(phrase) }
                if engine == .parakeet {
                    try await WakeWord.listenWithParakeet(for: phrase, to: audio, heard: heard)
                } else if #available(macOS 26, *) {
                    try await WakeWord.listen(for: phrase, to: audio, heard: heard)
                }
            } catch is CancellationError {
            } catch {
                Log.write("wake: stopped listening: \(error.localizedDescription)")
            }
        }
    }

    func feed(_ pcm: Data) {
        input?.yield(pcm)
    }

    func stop() {
        input?.finish()
        input = nil
    }

    private func heard(_ phrase: String) {
        guard input != nil else { return }
        Log.write("wake: heard \"\(phrase)\"")
        onWake()
    }

    static func matches(_ text: String, phrase: String) -> Bool {
        let heard = words(text), wanted = words(phrase)
        guard !wanted.isEmpty, heard.count >= wanted.count else { return false }
        return (0...(heard.count - wanted.count)).contains { Array(heard[$0..<($0 + wanted.count)]) == wanted }
    }

    private static func words(_ text: String) -> [Substring] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    struct ParakeetGate {
        static let minSpeechRMS: Float = 0.010
        static let floorMultiplier: Float = 2.2
        static let maxNoiseFloor: Float = 0.018

        private(set) var noiseFloor: Float = 0.004
        private var trailing = 0

        mutating func reset() {
            trailing = 0
        }

        mutating func shouldTranscribe(hopRMS: Float) -> Bool {
            let threshold = max(Self.minSpeechRMS, noiseFloor * Self.floorMultiplier)
            if hopRMS >= threshold {
                trailing = 1
                let sample = min(hopRMS, Self.maxNoiseFloor)
                noiseFloor = min(Self.maxNoiseFloor, noiseFloor * 0.92 + sample * 0.08)
                return true
            }
            let alpha: Float = hopRMS < noiseFloor ? 0.25 : 0.12
            noiseFloor = min(Self.maxNoiseFloor, max(0.001, noiseFloor * (1 - alpha) + hopRMS * alpha))
            if trailing > 0 {
                trailing -= 1
                return true
            }
            return false
        }

        static func rms(_ samples: [Float]) -> Float {
            guard !samples.isEmpty else { return 0 }
            let energy = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
            return energy.squareRoot()
        }
    }

    static func gateSelftest() -> Bool {
        var gate = ParakeetGate()
        let steadyAmbient = (0..<20).filter { _ in gate.shouldTranscribe(hopRMS: 0.005) }.count
        let quietTriggers = gate.shouldTranscribe(hopRMS: 0.020)
        let trailingTriggers = gate.shouldTranscribe(hopRMS: 0.004)
        let silenceStops = !gate.shouldTranscribe(hopRMS: 0.004)
        var loudGate = ParakeetGate()
        var loudRuns = 0
        for _ in 0..<20 {
            if loudGate.shouldTranscribe(hopRMS: 0.015) { loudRuns += 1 }
        }
        let loudAdapts = loudRuns > 0 && loudRuns <= 8 && !loudGate.shouldTranscribe(hopRMS: 0.015)
        let speechAfterLoud = loudGate.shouldTranscribe(hopRMS: 0.060)
        return steadyAmbient == 0 && quietTriggers && trailingTriggers && silenceStops && loudAdapts && speechAfterLoud
    }

    private static func listenWithParakeet(for phrase: String, to audio: AsyncStream<Data>, heard: @escaping @MainActor () -> Void) async throws {
        _ = try await Parakeet.shared.prepare()
        Log.write("wake: listening for \"\(phrase)\" (Parakeet)")
        let span = 16000 * 3, hop = 8000
        var window: [Float] = [], hopSamples: [Float] = []
        var gate = ParakeetGate()
        for await pcm in audio {
            let samples = Parakeet.samples(pcm)
            window += samples
            hopSamples += samples
            if window.count > span { window.removeFirst(window.count - span) }
            guard hopSamples.count >= hop else { continue }
            let hopRMS = ParakeetGate.rms(hopSamples)
            hopSamples.removeAll(keepingCapacity: true)
            guard gate.shouldTranscribe(hopRMS: hopRMS) else { continue }
            let text = try await Parakeet.shared.transcribe(window)
            if matches(text, phrase: phrase) {
                window = []
                gate.reset()
                await heard()
            }
        }
    }

    @available(macOS 26, *)
    private static func listen(for phrase: String, to audio: AsyncStream<Data>, heard: @escaping @MainActor () -> Void) async throws {
        let preferred = Config.voiceLanguage
        var locale: Locale?
        if preferred != "auto" {
            locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: preferred))
        }
        if locale == nil {
            locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        }
        guard let locale else {
            throw FridayError("No English on-device speech model on this Mac")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Log.write("wake: downloading the on-device speech model")
            try await request.downloadAndInstall()
        }
        let source = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: source) else {
            throw FridayError("The speech model accepts no usable audio format")
        }
        let converter = format == source ? nil : AVAudioConverter(from: source, to: format)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings = [.general: [phrase]]
        try await analyzer.setContext(context)
        let (inputs, sink) = AsyncStream<AnalyzerInput>.makeStream()
        Task {
            for await pcm in audio {
                guard let buffer = buffer(pcm, format: source) else { continue }
                if let converter {
                    if let converted = convert(buffer, with: converter) { sink.yield(AnalyzerInput(buffer: converted)) }
                } else {
                    sink.yield(AnalyzerInput(buffer: buffer))
                }
            }
            sink.finish()
            await analyzer.cancelAndFinishNow()
        }
        try await analyzer.start(inputSequence: inputs)
        Log.write("wake: listening for \"\(phrase)\" (\(locale.identifier))")
        for try await result in transcriber.results where matches(String(result.text.characters), phrase: phrase) {
            heard()
        }
    }

    private static func buffer(_ pcm: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let target = buffer.int16ChannelData?[0] else { return nil }
        buffer.frameLength = frames
        pcm.withUnsafeBytes { raw in
            guard let samples = raw.bindMemory(to: Int16.self).baseAddress else { return }
            target.update(from: samples, count: Int(frames))
        }
        return buffer
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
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
        return converted.frameLength > 0 ? converted : nil
    }
}
