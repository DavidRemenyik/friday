import AppKit
import AVFoundation
import Combine
import FridayUI

@MainActor
extension Agent {
    struct MicStats {
        var runningSince: Date?
        var chunks = 0
        var silent = 0
        var loudest: Float = 0
    }

    struct WhileSpeaking {
        var raw: Float = 0
        var cleaned: Float = 0
        var speech = 0
    }

    func checkIdle() {
        guard let idleTimeout, session != nil, state.phase == .listening, toolWork == nil, !audio.isPlaying, !key.keyHeld,
              Date().timeIntervalSince(lastActivityAt) > idleTimeout else { return }
        end(because: "nobody talked for \(Int(idleTimeout)) s")
    }

    func countMicrophone(_ level: Float) {
        guard mic.runningSince != nil else { return }
        mic.chunks += 1
        mic.loudest = max(mic.loudest, level)
        if audio.isPlaying {
            whileSpeaking.cleaned = max(whileSpeaking.cleaned, level)
            if level > AudioIO.speechLevel { whileSpeaking.speech += 1 }
        }
        if level == 0 { mic.silent += 1 }
    }
}
