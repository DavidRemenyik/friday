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

    private static func listenWithParakeet(for phrase: String, to audio: AsyncStream<Data>, heard: @escaping @MainActor () -> Void) async throws {
        _ = try await Parakeet.shared.prepare()
        Log.write("wake: listening for \"\(phrase)\" (Parakeet)")
        let span = 16000 * 3, hop = 8000
        var window: [Float] = [], fresh = 0
        for await pcm in audio {
            let samples = Parakeet.samples(pcm)
            window += samples
            fresh += samples.count
            if window.count > span { window.removeFirst(window.count - span) }
            guard fresh >= hop else { continue }
            fresh = 0
            let energy = window.reduce(0) { $0 + $1 * $1 } / Float(window.count)
            guard energy > 0.000004 else { continue }
            let text = try await Parakeet.shared.transcribe(window)
            if matches(text, phrase: phrase) {
                window = []
                await heard()
            }
        }
    }

    @available(macOS 26, *)
    private static func listen(for phrase: String, to audio: AsyncStream<Data>, heard: @escaping @MainActor () -> Void) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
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
