import FridayChat
import SwiftUI

struct VoiceScreen: View {
    @ObservedObject var engine: ChatEngine
    @StateObject private var voice: VoiceSession
    @State private var closed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(account: ChatAccount, engine: ChatEngine) {
        self.engine = engine
        _voice = StateObject(wrappedValue: VoiceSession(account: account))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(label)
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.top, 24)
                .accessibilityAddTraits(.updatesFrequently)
            Spacer()
            VoiceOrb(level: Double(voice.phase == .speaking ? voice.outputLevel : voice.inputLevel), still: reduceMotion,
                     dimmed: voice.phase == .connecting || voice.muted)
                .frame(width: 280, height: 280)
                .animation(.easeOut(duration: 0.18), value: voice.phase == .speaking ? voice.outputLevel : voice.inputLevel)
                .accessibilityHidden(true)
            Spacer()
            Text(caption)
                .font(.title3)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .top)
                .padding(.horizontal, 32)
            HStack(spacing: 72) {
                Button { voice.muted.toggle() } label: {
                    Image(systemName: voice.muted ? "mic.slash.fill" : "mic.fill")
                        .font(.title2)
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(voice.muted ? Color.primary.opacity(0.85) : Color.primary.opacity(0.1)))
                        .foregroundStyle(voice.muted ? Color(.systemBackground) : Color.primary)
                }
                .disabled(isEnded)
                .accessibilityLabel(voice.muted ? "Unmute" : "Mute")
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.title2.bold())
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(.red))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("End")
            }
            .padding(.vertical, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task { await voice.start() }
        .task {
            guard let seconds = Settings.debug("voiceSeconds").flatMap(Double.init),
                  (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            close()
        }
        .onChange(of: voice.phase) {
            if voice.phase == .ended(nil) { close() }
        }
    }

    private var isEnded: Bool {
        if case .ended = voice.phase { return true }
        return false
    }

    private var label: String {
        switch voice.phase {
        case .connecting: "Connecting"
        case .listening: voice.muted ? "Muted" : "Listening"
        case .speaking: "Speaking"
        case .ended: "Ended"
        }
    }

    private var caption: String {
        if case .ended(let reason?) = voice.phase { return reason }
        return voice.line
    }

    private func close() {
        guard !closed else { return }
        closed = true
        voice.end()
        let messages = voice.messages
        let title = voice.title
        Task { await engine.record(messages, title: title) }
        dismiss()
    }
}

struct VoiceOrb: View, Animatable {
    var level: Double
    let still: Bool
    let dimmed: Bool

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        TimelineView(.animation(paused: still)) { timeline in
            Canvas { context, size in
                draw(&context, size, time: still ? 0 : timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .opacity(dimmed ? 0.45 : 1)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let base = min(size.width, size.height) * 0.3 * (still ? 1 : 1 + level * 0.25)
        let reach = min(size.width, size.height) / 2
        context.fill(Path(ellipseIn: CGRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)),
                     with: .radialGradient(Gradient(colors: [.accentColor.opacity(0.2 + level * 0.45), .accentColor.opacity(0)]),
                                           center: center, startRadius: base * 0.8, endRadius: reach))
        let wobble = still ? 0 : 0.025 + level * 0.1
        var blob = Path()
        let steps = 96
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let radius = base * (1 + wobble * sin(3 * angle + time * 1.3) + wobble * 0.6 * sin(5 * angle - time * 2.1))
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if step == 0 { blob.move(to: point) } else { blob.addLine(to: point) }
        }
        blob.closeSubpath()
        context.fill(blob, with: .radialGradient(
            Gradient(colors: [.accentColor.opacity(0.55 + level * 0.45), .accentColor]),
            center: CGPoint(x: center.x - base * 0.3, y: center.y - base * 0.35), startRadius: 0, endRadius: base * 1.4))
    }
}
