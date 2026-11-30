import FridayChat
import SwiftUI

struct VoiceScreen: View {
    @ObservedObject var engine: ChatEngine
    @StateObject private var voice: VoiceSession
    @State private var closed = false
    @AppStorage(FaceSettings.colorKey) private var eyeColorRaw = EyeColor.white.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(account: ChatAccount, engine: ChatEngine) {
        self.engine = engine
        _voice = StateObject(wrappedValue: VoiceSession(account: account))
    }

    private var eyeColor: EyeColor { EyeColor(rawValue: eyeColorRaw) ?? .white }

    private var activeLevel: Double {
        Double(voice.phase == .speaking ? voice.outputLevel : voice.inputLevel)
    }

    private var faceInputs: FaceInputs {
        switch voice.phase {
        case .connecting:
            FaceInputs(phase: .thinking, awake: true, startAwake: true)
        case .listening:
            if voice.muted {
                FaceInputs(phase: .idle, micClosed: true, awake: true, startAwake: true)
            } else {
                FaceInputs(phase: .listening, micLevel: voice.inputLevel, awake: true, startAwake: true)
            }
        case .speaking:
            FaceInputs(phase: .speaking, outLevel: voice.outputLevel, awake: true, startAwake: true, speechBounce: true)
        case .ended:
            FaceInputs(phase: .idle, awake: false)
        }
    }

    var body: some View {
        let accent = ChatTheme.mint(colorScheme, color: eyeColor)
        let dimmed = voice.phase == .connecting || voice.muted

        ZStack {
            FridayLivingBackdrop(active: !reduceMotion, subtle: true)

            VStack(spacing: 0) {
                Text(label)
                    .font(ChatTheme.doto(size: 16, weight: 800))
                    .foregroundStyle(dimmed ? ChatTheme.inkSecondary : accent)
                    .padding(.top, 24)
                    .accessibilityAddTraits(.updatesFrequently)
                Spacer()
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    accent.opacity((colorScheme == .dark ? 0.28 : 0.18) + activeLevel * 0.25),
                                    accent.opacity(colorScheme == .dark ? 0.08 : 0.05),
                                    .clear,
                                ],
                                center: .center,
                                startRadius: 24,
                                endRadius: 140 + activeLevel * 28
                            )
                        )
                        .frame(width: 280, height: 280)
                        .animation(.easeOut(duration: 0.16), value: activeLevel)

                    FridayFace(
                        inputs: faceInputs,
                        isLight: false,
                        reduceMotion: reduceMotion,
                        animated: true,
                        inkOverride: Color(red: 0.03, green: 0.04, blue: 0.05)
                    )
                    .frame(width: 176, height: 112)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .background(ChatTheme.eyeHousing, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [eyeColor.darkAccent.opacity(dimmed ? 0.28 : 0.65), ChatTheme.hairline(colorScheme, color: eyeColor)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.4
                        )
                    )
                    .shadow(color: accent.opacity(colorScheme == .dark ? 0.34 : 0.20), radius: 22, y: 6)
                }
                .opacity(dimmed ? 0.65 : 1)
                .accessibilityHidden(true)
                Spacer()
                Text(caption)
                    .font(.title3)
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .top)
                    .padding(.horizontal, 32)
                HStack(spacing: 72) {
                    Button { voice.muted.toggle() } label: {
                        Image(systemName: voice.muted ? "mic.slash.fill" : "mic.fill")
                            .font(.title2)
                            .frame(width: 68, height: 68)
                            .background(Circle().fill(voice.muted ? accent : ChatTheme.surfaceSubtle))
                            .overlay(Circle().strokeBorder(ChatTheme.hairline(colorScheme, color: eyeColor), lineWidth: 1))
                            .foregroundStyle(voice.muted ? ChatTheme.onMint(colorScheme, color: eyeColor) : ChatTheme.inkPrimary)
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
        }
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
