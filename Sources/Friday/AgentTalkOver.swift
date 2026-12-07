import Foundation

@MainActor
extension Agent {
    var speakingAloud: Bool { audio.isPlaying || (replying && !cutOff) }

    func forgetSpokenAloud() {
        spokenAloud = ""
        talkOver = TalkOverListener()
        pausedForTalkOverAt = nil
        spokenFrom = (audio.scheduledFrames, audio.playedFrames)
    }

    // While she speaks the microphone stays on the Mac, so her echo never reaches Live. Every 0.5 s that
    // is not silence, Parakeet reads the last 3 s; only words that are not hers count, and only when two
    // checks in a row agree (leftover echo is misheard in single bursts); pauses between words do not count as a check. A voice talking over her comes
    // through the canceller at about 0.2, so the check must not wait for speech-loud audio.

    struct TalkOverListener {
        private(set) var held = Data()
        private var hop = Data()
        private(set) var lastTalkedOver = false

        mutating func add(_ pcm: Data) -> [Float]? {
            held.append(pcm)
            if held.count > 16000 * 2 * 4 { held.removeFirst(held.count - 16000 * 2 * 4) }
            hop.append(pcm)
            guard hop.count >= 16000 else { return nil }
            defer { hop = Data() }
            guard AudioIO.level(of: hop) > AudioIO.voiceLevel else { return nil }
            return Parakeet.samples(held.suffix(16000 * 2 * 3))
        }

        mutating func confirm(_ heard: String, spoken: String) -> Bool {
            let now = Agent.talksOver(heard, spoken: spoken)
            defer { lastTalkedOver = now }
            return now && lastTalkedOver
        }
    }

    func holdWhileSpeaking(_ pcm: Data) {
        guard let window = talkOver.add(pcm), !checkingTalkOver else { return }
        checkingTalkOver = true
        let spoken = spokenAloud
        Task { [weak self] in
            var heard = ""
            do { heard = try await Parakeet.shared.transcribe(window) } catch {
                Log.write("agent: talk-over check failed: \(error.localizedDescription)")
            }
            guard let self else { return }
            self.checkingTalkOver = false
            guard self.speakingAloud else { return }
            let confirmed = self.talkOver.confirm(heard, spoken: spoken)
            Log.write("agent: while Friday spoke, Parakeet heard \"\(heard)\" (not hers: \(self.talkOver.lastTalkedOver), stops her: \(confirmed))")
            if confirmed {
                self.talkedOver(heard: heard)
            } else if self.talkOver.lastTalkedOver {
                self.pauseForTalkOver()
            } else {
                self.resumeAfterTalkOver()
            }
        }
    }

    // One check that hears you pauses her; the next check stops her or lets her go on, and so does 1.5 s without one.

    func pauseForTalkOver() {
        guard !audio.paused else { return }
        let at = Date()
        pausedForTalkOverAt = at
        audio.pause()
        Log.write("agent: she pauses until the next check")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.pausedForTalkOverAt == at else { return }
            self.resumeAfterTalkOver()
        }
    }

    func resumeAfterTalkOver() {
        guard pausedForTalkOverAt != nil else { return }
        pausedForTalkOverAt = nil
        audio.resume()
        Log.write("agent: she goes on")
    }

    func talkedOver(heard: String) {
        Log.write("agent: you talked over Friday; she stops (heard \"\(heard)\")")
        logWhileSpeaking("you talked over her")
        let streaming = replying
        Log.write("agent: at the cut, her reply was \(streaming ? "still arriving" : "all received"), \(audio.isPlaying ? "still playing" : "not playing")")
        talkedOverAt = (Date(), false)
        let held = talkOver.held
        let spoken = spokenAloud
        let heardOfHers = Agent.heardPart(of: spoken, played: audio.playedFrames - spokenFrom.played, of: audio.scheduledFrames - spokenFrom.scheduled)
        handle(.interrupted)
        if toolWork != nil {
            Log.write("agent: talking over her cancels the running tool calls")
            cancelTools()
        }
        cutOff = streaming
        forgetSpokenAloud()
        if !spoken.isEmpty {
            Log.write("agent: you heard her up to \"\(heardOfHers.suffix(80))\"")
            session?.sendContext(Prompts.talkedOver(heard: heardOfHers))
        }
        for start in stride(from: held.startIndex, to: held.endIndex, by: 3200) {
            stream(held.subdata(in: start..<min(start + 3200, held.endIndex)), level: 0)
        }
    }

    func logWhileSpeaking(_ ending: String) {
        Log.write("audio: while Friday spoke (\(ending)): microphone loudest \(String(format: "%.2f", whileSpeaking.raw)) raw, \(String(format: "%.2f", whileSpeaking.cleaned)) after echo cancelling, \(whileSpeaking.speech) chunks loud enough for speech")
        whileSpeaking = WhileSpeaking()
    }

    nonisolated static func heardPart(of spoken: String, played: Int, of scheduled: Int) -> String {
        guard scheduled > 0 else { return "" }
        let words = spoken.split(whereSeparator: \.isWhitespace)
        return words.prefix(words.count * min(played, scheduled) / scheduled).joined(separator: " ")
    }

    nonisolated static func talksOver(_ heard: String, spoken: String) -> Bool {
        let words = { (text: String) in text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let hers = Set(words(spoken))
        guard words(heard).filter({ !hers.contains($0) }).count >= 2 else { return false }
        return soundsLike(heard, spoken: String(spoken.suffix(1000))) < 0.55
    }

    // Share of the heard letters that match the closest stretch of what she said: echo she said
    // but Parakeet misheard ("microphone" as "money up button") still lines up letter by letter.

    nonisolated static func soundsLike(_ heard: String, spoken: String) -> Double {
        let letters = { (text: String) in Array(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let a = letters(heard), b = letters(spoken)
        guard !a.isEmpty else { return 1 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            var current = [Int](repeating: i, count: b.count + 1)
            for j in stride(from: 1, through: b.count, by: 1) {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return 1 - Double(previous.min() ?? a.count) / Double(a.count)
    }
}
