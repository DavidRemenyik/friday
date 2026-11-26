import AppKit
import AVFoundation
import ScreenCaptureKit
import Speech

@MainActor
final class ExtensiveAudio: NSObject, SCStreamOutput, SCStreamDelegate {
    private final class Source {
        let name: String
        var enabled = false
        var pcm = Data()
        var started = 0.0
        var ended = 0.0
        var job: Task<String?, Never>?

        init(_ name: String) { self.name = name }

        func discard() {
            pcm = Data()
            job?.cancel()
            job = nil
        }
    }

    private let mic = Source("mic")
    private let system = Source("system")
    private var stream: SCStream?
    private var streamChange: Task<Bool, Never>?
    private var systemConverter: AVAudioConverter?
    private nonisolated static let pcmFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private static let chunkBytes = 30 * 16000 * 2

    func configure(microphone: Bool, system enabled: Bool) {
        guard #available(macOS 26, *) else { return }
        mic.enabled = microphone
        if !microphone { mic.discard() }
        guard system.enabled != enabled else { return }
        system.enabled = enabled
        if !enabled { system.discard() }
        let previous = streamChange
        streamChange = Task {
            _ = await previous?.value
            do {
                if enabled {
                    guard system.enabled, Screen.hasPermission else { return false }
                    try await startStream()
                    return stream != nil
                }
                guard let stream else { return true }
                self.stream = nil
                systemConverter = nil
                try await stream.stopCapture()
                return true
            } catch {
                Log.write("extensive audio: system capture: \(error)")
                return false
            }
        }
    }

    private var allowed: Bool {
        guard !Capture.shared.paused, let session = CGSessionCopyCurrentDictionary() as? JSON,
              session[kCGSessionOnConsoleKey as String] as? Bool == true else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    func checkPrivacy() {
        guard mic.enabled || system.enabled else { return }
        guard allowed else {
            mic.discard()
            system.discard()
            return
        }
        let now = Date().timeIntervalSince1970
        for source in [mic, system] where !source.pcm.isEmpty && now - source.started >= 30 {
            flush(source)
        }
    }

    func feedMicrophone(_ pcm: Data) {
        guard mic.enabled else { return }
        guard allowed else { mic.discard(); return }
        feed(pcm, from: mic)
    }

    private func feed(_ pcm: Data, from source: Source) {
        guard pcm.count >= 2 else { return }
        let now = Date().timeIntervalSince1970
        let bytes = min(pcm.count, Self.chunkBytes) & ~1
        if source.pcm.count + bytes > Self.chunkBytes { flush(source) }
        if source.pcm.isEmpty { source.started = now - Double(bytes) / 32000 }
        source.pcm.append(pcm.prefix(bytes))
        source.ended = now
        if source.pcm.count == Self.chunkBytes { flush(source) }
    }

    @discardableResult
    private func flush(_ source: Source, locale: Locale = .current) -> Task<String?, Never>? {
        guard #available(macOS 26, *), source.enabled, !source.pcm.isEmpty else { return nil }
        guard allowed else { source.discard(); return nil }
        let pcm = source.pcm
        source.pcm = Data()
        guard source.job == nil else { return nil }
        let started = source.started, ended = source.ended
        let job = Task { () -> String? in
            defer { if !Task.isCancelled { source.job = nil } }
            do {
                let (transcript, usedLocale) = try await Self.transcribe(pcm, locale: locale) {
                    source.enabled && self.allowed
                }
                guard !Task.isCancelled, source.enabled, allowed else { return nil }
                let text = Capture.maskSecrets(transcript.replacingOccurrences(of: "\0", with: ""))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    ActivityStore.shared.write("""
                        INSERT INTO audio_transcripts(started_at,ended_at,source,text) VALUES(?,?,?,?)
                        """, [started, ended, source.name, text])
                }
                return usedLocale
            } catch is CancellationError {
                return nil
            } catch {
                Log.write("extensive audio: \(source.name) transcription: \(error.localizedDescription)")
                return nil
            }
        }
        source.job = job
        return job
    }

    @available(macOS 26, *)
    private static func transcribe(_ pcm: Data, locale preferred: Locale, allowed: () -> Bool) async throws -> (String, String) {
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: preferred)
        if locale == nil {
            locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        }
        guard let locale else { throw FridayError("No supported on-device speech locale") }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await installation.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: pcmFormat),
              let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(pcm.count / 2)),
              let samples = buffer.int16ChannelData?[0] else { throw FridayError("No usable speech audio format") }
        buffer.frameLength = buffer.frameCapacity
        _ = pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples, count: pcm.count))
        var converter: AVAudioConverter?
        guard let converted = convert(buffer, to: format, using: &converter) else {
            throw FridayError("Could not convert speech audio")
        }
        try Task.checkCancellation()
        guard allowed() else { throw CancellationError() }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (input, sink) = AsyncStream<AnalyzerInput>.makeStream()
        sink.yield(AnalyzerInput(buffer: converted))
        sink.finish()
        return try await withTaskCancellationHandler {
            async let text: String = finalText(from: transcriber)
            do {
                try await analyzer.start(inputSequence: input)
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                return (try await text, locale.identifier)
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    @available(macOS 26, *)
    private nonisolated static func finalText(from transcriber: SpeechTranscriber) async throws -> String {
        var segments: [String] = []
        for try await result in transcriber.results where result.isFinal {
            segments.append(String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return segments.joined(separator: " ")
    }

    private func startStream() async throws {
        guard stream == nil else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard system.enabled else { return }
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw FridayError("No display for system audio capture")
        }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 1)
        config.showsCursor = false
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.channelCount = 1
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        try capture.addStreamOutput(self, type: .audio, sampleHandlerQueue: .main)
        try await capture.startCapture()
        stream = capture
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        MainActor.assumeIsolated {
            guard self.stream === stream, system.enabled else { return }
            guard allowed else { system.discard(); systemConverter = nil; return }
            guard sample.isValid, sample.numSamples > 0, let description = sample.formatDescription else { return }
            let format = AVAudioFormat(cmAudioFormatDescription: description)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
            else { return }
            buffer.frameLength = buffer.frameCapacity
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples),
                                                               into: buffer.mutableAudioBufferList) == noErr else { return }
            if let pcm = Self.pcm(buffer, using: &systemConverter) { feed(pcm, from: system) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stream = nil
            systemConverter = nil
            system.discard()
            Log.write("extensive audio: system capture stopped: \(error.localizedDescription)")
        }
    }

    private nonisolated static func pcm(_ buffer: AVAudioPCMBuffer, using converter: inout AVAudioConverter?) -> Data? {
        guard let converted = convert(buffer, to: pcmFormat, using: &converter),
              let samples = converted.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(converted.frameLength) * 2)
    }

    private nonisolated static func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat,
                                            using converter: inout AVAudioConverter?) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format || converter?.outputFormat != format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        let status = converter.convert(to: output, error: nil) { _, status in
            status.pointee = supplied ? .noDataNow : .haveData
            if supplied { return nil }
            supplied = true
            return buffer
        }
        return status != .error && output.frameLength > 0 ? output : nil
    }

    static func createTables(in store: ActivityStore) -> Bool {
        [
            """
            CREATE TABLE IF NOT EXISTS audio_transcripts(id INTEGER PRIMARY KEY,
                started_at REAL, ended_at REAL, source TEXT CHECK(source IN ('mic','system')), text TEXT)
            """,
            """
            CREATE VIRTUAL TABLE IF NOT EXISTS audio_transcripts_fts USING fts5(text,
                content='audio_transcripts', content_rowid='id')
            """,
            """
            CREATE TRIGGER IF NOT EXISTS audio_transcripts_insert AFTER INSERT ON audio_transcripts BEGIN
                INSERT INTO audio_transcripts_fts(rowid,text) VALUES(new.id,new.text);
            END
            """,
            """
            CREATE TRIGGER IF NOT EXISTS audio_transcripts_delete AFTER DELETE ON audio_transcripts BEGIN
                INSERT INTO audio_transcripts_fts(audio_transcripts_fts,rowid,text) VALUES('delete',old.id,old.text);
            END
            """,
            "CREATE INDEX IF NOT EXISTS audio_transcripts_at ON audio_transcripts(ended_at)"
        ].allSatisfy { store.write($0) }
    }

    nonisolated static let toolDeclaration: JSON = [
        "name": "search_audio", "description": "Search opt-in microphone and system audio transcripts.",
        "parameters": ["type": "OBJECT", "properties": ["query": ["type": "STRING"], "days": ["type": "INTEGER"]],
                       "required": ["query"]]
    ]

    static func search(_ match: String, since: Double) -> [JSON] {
        ActivityStore.shared.rows("""
            SELECT a.started_at AS time,a.source,snippet(audio_transcripts_fts,0,'','',' ... ',27) AS excerpt
            FROM audio_transcripts_fts JOIN audio_transcripts a ON a.id=audio_transcripts_fts.rowid
            WHERE audio_transcripts_fts MATCH ? AND a.ended_at>=? ORDER BY rank,a.started_at DESC LIMIT 20
            """, [match, since])
    }

    func selftest(_ mode: Extensive) async -> Bool {
        let defaultsOff = !mode.transcribeMicrophone && !mode.transcribeSystemAudio
        print("audio defaults: mic=\(mode.transcribeMicrophone) system=\(mode.transcribeSystemAudio)")
        defer {
            mode.transcribeMicrophone = false
            mode.transcribeSystemAudio = false
        }
        var micPassed = false
        do {
            let pcm = try await withDeadline(seconds: 20) { try await Self.syntheticSpeech() }
            mode.feedMicrophone(pcm)
            let offJob = flush(mic)
            let offRows = ActivityStore.shared.rows("SELECT id FROM audio_transcripts").count
            print("audio mic off: bytes=\(pcm.count) rows=\(offRows) submitted=\(offJob != nil)")
            mode.transcribeMicrophone = true
            mode.feedMicrophone(pcm)
            guard let job = flush(mic, locale: Locale(identifier: "en-US")) else {
                throw FridayError("No microphone chunk to transcribe")
            }
            let locale = try await withDeadline(seconds: 90) { await job.value }
            let rows = ActivityStore.shared.rows("SELECT source,text FROM audio_transcripts")
            let text = rows.first?["text"] as? String ?? ""
            let result = await Extensive.runTool("search_audio", ["query": "lighthouse"])
            let hits = result?["transcripts"] as? [JSON] ?? []
            let source = rows.first?["source"] as? String ?? ""
            print("audio mic on: locale=\(locale ?? "none") rows=\(rows.count) source=\(source) text=\(text.debugDescription) search_hits=\(hits.count)")
            micPassed = offJob == nil && offRows == 0 && rows.count == 1 && source == "mic"
                && text.lowercased().contains("lighthouse") && hits.count == 1
                && hits.first?["source"] as? String == "mic"
        } catch {
            print("audio mic failed: \(error.localizedDescription)")
        }
        mode.transcribeMicrophone = false

        guard Screen.hasPermission else {
            print("audio system: skipped (Screen Recording not granted)")
            return defaultsOff && micPassed
        }
        do {
            mode.transcribeSystemAudio = true
            guard let start = streamChange else { throw FridayError("No system stream start requested") }
            let started = try await withDeadline(seconds: 15) { await start.value }
            let created = started && stream != nil
            mode.transcribeSystemAudio = false
            guard let stop = streamChange else { throw FridayError("No system stream stop requested") }
            let stopped = try await withDeadline(seconds: 15) { await stop.value }
            let tornDown = stopped && stream == nil
            print("audio system: created=\(created) torn_down=\(tornDown)")
            return defaultsOff && micPassed && created && tornDown
        } catch {
            print("audio system failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func syntheticSpeech() async throws -> Data {
        let (buffers, sink) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        let synth = AVSpeechSynthesizer()
        defer { synth.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: "The old lighthouse stands by the harbor. We walked to the lighthouse this morning.")
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                sink.finish()
                return
            }
            sink.yield(pcm)
        }
        let padding = Data(repeating: 0, count: 8000)
        var result = padding
        var converter: AVAudioConverter?
        for await buffer in buffers {
            if let pcm = pcm(buffer, using: &converter) { result.append(pcm) }
        }
        guard result.count > padding.count else { throw FridayError("Speech synthesis produced no PCM") }
        result.append(padding)
        return result
    }
}
