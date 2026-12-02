import AppKit
import AVFoundation
import SwiftUI

public struct FridayWelcomeTourView: View {
    @ObservedObject private var state: FridayOnboardingState
    @StateObject private var micMonitor = FridayTourMicMonitor()

    @State private var eventMonitor: Any?
    @State private var lastCtrlDownTime: Date?
    @State private var ctrlOnlyCandidate = false
    @State private var wasComboHeld = false

    @State private var voiceHelloDraft = ""
    @State private var selectedRevealAgentID: String?
    @State private var revealHintBanner: String?
    @State private var showRevealHelpPreview = false

    @State private var driveTask: Task<Void, Never>?
    @State private var driveStartedAt: Date?
    @State private var lastDriveHoverPoint: CGPoint?

    @State private var emailTask: Task<Void, Never>?
    @State private var dictationTask: Task<Void, Never>?
    @State private var micSimTask: Task<Void, Never>?
    @State private var drawAnimTask: Task<Void, Never>?
    @State private var textModeReplying = false
    @State private var heartPhase: Double = 0
    @State private var interviewSpeaking = false
    @State private var spatialPlayerTime: Double = 0
    @State private var lastSpatialPlayerTime: Double = 0
    @State private var spatialClockStart = Date()
    @State private var userLassoActive = false
    @State private var isDraggingLasso = false
    @State private var userLassoClockLoop: Int?
    @FocusState private var dictationFocused: Bool

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var currentStep: FridayTutorialStep {
        if case .tutorial(let step) = state.stage {
            return step
        }
        return .micCheck
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var accentForeground: Color {
        state.pickedCursorColor == .yellow ? Color.black : Color.white
    }

    private var isStepCompleted: Bool {
        state.completedTutorialSteps.contains(currentStep)
    }

    private var isWideStep: Bool {
        currentStep == .fridayReveal || currentStep == .fridayDrive || currentStep == .emailDraft || currentStep == .drawToAsk
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 14) {
                    topChromeBar

                    if let notice = state.outOfTurnNotice {
                        outOfTurnBanner(notice)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    stepBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(currentStep)
                        .transition(.opacity)

                    footerBar
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if state.showSkipWinBack {
                    Color.black.opacity(0.36)
                        .onTapGesture {
                            withAnimation(.spring(duration: 0.24, bounce: 0.18)) {
                                state.showSkipWinBack = false
                            }
                        }

                    FridaySkipWinBackView(state: state)
                        .padding(.top, 50)
                        .padding(.trailing, 14)
                        .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                }
            }
        }
        .frame(width: isWideStep ? 642 : 500, height: isWideStep ? 580 : 510)
        .foregroundStyle(Color.white)
        .animation(.spring(duration: 0.26, bounce: 0.14), value: currentStep)
        .animation(.spring(duration: 0.22, bounce: 0.2), value: state.showSkipWinBack)
        .animation(.easeOut(duration: 0.18), value: state.outOfTurnNotice)
        .onAppear {
            installEventMonitor()
            prepareForCurrentStep()
        }
        .onDisappear {
            removeEventMonitor()
            cancelAllStepTasks()
            micMonitor.stop()
            if currentStep == .fridayInterview {
                state.onStopLiveVoice?()
            }
        }
        .onChange(of: currentStep) { oldStep, _ in
            if oldStep == .fridayInterview {
                state.onStopLiveVoice?()
            }
            cancelAllStepTasks()
            micMonitor.stop()
            prepareForCurrentStep()
        }
    }

    private var topChromeBar: some View {
        ZStack {
            HStack(spacing: 0) {
                Button {
                    state.backTutorial()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.55))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(currentStep == .micCheck ? 0 : 1)
                .disabled(currentStep == .micCheck)

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    Button {
                        state.tourMusicMuted.toggle()
                        state.onToggleTourMusic?(!state.tourMusicMuted)
                    } label: {
                        Image(systemName: state.tourMusicMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(state.tourMusicMuted ? "Turn tour music on" : "Turn tour music off")
                    .accessibilityLabel(state.tourMusicMuted ? "Turn tour music on" : "Turn tour music off")

                    Button {
                        playSound("gel-pop-1.wav")
                        state.showSkipWinBack = true
                    } label: {
                        Text("Skip demo")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            progressDots
        }
        .frame(height: 22)
    }

    private var progressDots: some View {
        HStack(spacing: 5) {
            ForEach(FridayTutorialStep.allCases) { step in
                let isActive = step == currentStep
                let isReached = step.index <= state.furthestTutorialStepIndex || state.completedTutorialSteps.contains(step)
                Button {
                    if isReached {
                        state.enterTutorial(step)
                    }
                } label: {
                    Capsule()
                        .fill(
                            isActive
                                ? accent
                                : (isReached ? Color.white.opacity(0.55) : Color.white.opacity(0.18))
                        )
                        .frame(width: isActive ? 18 : 5, height: 5)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isReached)
                .help("\(step.index + 1). \(step.shortLabel)")
                .accessibilityLabel(isReached ? "Go to step \(step.index + 1)" : "Step \(step.index + 1), not reached yet")
            }
        }
    }

    private func outOfTurnBanner(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
            Text(notice)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                state.outOfTurnNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accent.opacity(0.35), lineWidth: 0.8)
                )
        )
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if currentStep == .textMode {
                    FridayTutorialKeyCap(symbol: "⌃", name: "Ctrl ×2", isPressed: state.isControlPressed, accent: accent)
                } else {
                    FridayTutorialKeyCap(symbol: "⌥", name: "Right Option", isPressed: state.isOptionPressed, accent: accent)
                }
                Text(footerHint)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
                    .padding(.leading, 2)
            }

            Spacer(minLength: 6)

            if currentStep == .finale {
                Button("You're all set") {
                    state.completedTutorialSteps.insert(.finale)
                    state.homeTourActive = false
                    state.advanceTutorial()
                }
                .buttonStyle(
                    FridayGelButtonStyle(
                        fill: isStepCompleted ? accent : .white,
                        foreground: isStepCompleted ? accentForeground : .black,
                        compact: true
                    )
                )
            } else {
                Button {
                    state.advanceTutorial()
                } label: {
                    HStack(spacing: 5) {
                        Text(isStepCompleted ? "Continue" : "Next")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                }
                .buttonStyle(
                    FridayGelButtonStyle(
                        fill: isStepCompleted ? accent : .white,
                        foreground: isStepCompleted ? accentForeground : .black,
                        compact: true
                    )
                )
            }
        }
    }

    private var footerHint: String {
        switch currentStep {
        case .textMode: return "tap Ctrl twice, quickly"
        case .fridayDrive: return "Esc stops driving"
        case .emailDraft: return "tap in a field to write"
        case .dictation: return "hold in a field to dictate"
        case .drawToAsk: return "hold + drag circle"
        default: return "hold to talk"
        }
    }

    @ViewBuilder
    private var stepBody: some View {
        switch currentStep {
        case .micCheck: micCheckPage
        case .speakerCheck: speakerCheckPage
        case .voiceHello: voiceHelloPage
        case .fridayInterview: fridayInterviewPage
        case .fridayReveal: fridayRevealPage
        case .drawDemo: drawDemoPage
        case .drawToAsk: drawToAskPage
        case .fridayDrive: fridayDrivePage
        case .textMode: textModePage
        case .emailDraft: emailDraftPage
        case .dictation: dictationPage
        case .finale: finalePage
        }
    }

    private func stepHeader(title: String, body: String? = nil) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let body {
                Text(body)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func successPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(FridayPaperPalette.successGreen)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(FridayPaperPalette.successGreen.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .circular)
                        .strokeBorder(FridayPaperPalette.successGreen.opacity(0.32), lineWidth: 0.8)
                )
        )
    }

    private var micCheckPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "First, can I hear you?",
                body: "Say anything out loud. If the bars dance, your mic works. I hear best on built-in or wired mics: Bluetooth ones get flaky."
            )

            FridaySpokenBubble(text: "Testing, testing, 1, 2, 3", accent: accent)

            VStack(spacing: 14) {
                FridayMicLevelMeter(levels: state.micLevelsHistory, accent: accent)
                    .padding(.top, 4)

                Menu {
                    ForEach(state.availableMicNames, id: \.self) { name in
                        Button {
                            state.selectedMicName = name
                        } label: {
                            if name == state.selectedMicName {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(accent)
                        Text(state.selectedMicName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .frame(width: 264)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                        )
                )
                .fixedSize()
                .accessibilityLabel("Select microphone")

                if state.cleanCaptureMode {
                    HStack(spacing: 10) {
                        Button {
                            simulateMicSpeech()
                        } label: {
                            Label("Test mic (simulate speech)", systemImage: "waveform")
                        }
                        .buttonStyle(FridaySecondaryButtonStyle())
                    }
                }

                if state.micConfirmed {
                    successPill("loud and clear ٩(◕‿◕)۶")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var speakerCheckPage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "Your volume is at zero",
                body: "You'd see me talking and hear nothing. One click fixes it before we start."
            )

            Text("Turn your sound on and tap the button below.")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.48))

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill((state.speakerConfirmed ? accent : Color.white).opacity(0.12))
                        .frame(width: 74, height: 74)
                        .overlay(
                            Circle()
                                .strokeBorder((state.speakerConfirmed ? accent : Color.white).opacity(0.24), lineWidth: 1)
                        )
                    Image(systemName: state.speakerConfirmed ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(state.speakerConfirmed ? accent : Color.white)
                        .shadow(color: (state.speakerConfirmed ? accent : Color.white).opacity(0.55), radius: 12)
                }

                HStack(spacing: 4) {
                    ForEach(0..<10, id: \.self) { idx in
                        let threshold = (idx + 1) * 10
                        let lit = state.speakerVolumePercent >= threshold && state.speakerVolumePercent > 0
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(lit ? accent : Color.white.opacity(0.14))
                            .frame(width: 16, height: 8)
                            .animation(.spring(duration: 0.24, bounce: 0.2), value: state.speakerVolumePercent)
                    }
                    Text("\(state.speakerVolumePercent)%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 36, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    Button {
                        setSystemVolumeTo50()
                    } label: {
                        Label("Set volume to 50%", systemImage: "speaker.wave.3.fill")
                    }
                    .buttonStyle(
                        FridayGelButtonStyle(
                            fill: state.speakerConfirmed ? accent : .white,
                            foreground: state.speakerConfirmed ? accentForeground : .black
                        )
                    )

                    if state.speakerVolumePercent > 0 && !state.speakerConfirmed {
                        Button {
                            playSpeakerTestSound()
                        } label: {
                            Label("Play test sound", systemImage: "play.fill")
                        }
                        .buttonStyle(FridaySecondaryButtonStyle())
                    }
                }

                if state.speakerConfirmed {
                    successPill("much better. now you'll actually hear me ヽ(^o^)ノ")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var voiceHelloPage: some View {
        VStack(spacing: 12) {
            stepHeader(
                title: "This is how you talk to me",
                body: "Hold Right Option down, say hi or tell me your name, then let go. I'm listening the whole time you hold it."
            )

            FridaySpokenBubble(text: "My name is \(state.signedInFirstName)", accent: accent)

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(voiceHelloStatusColor)
                        .frame(width: 7, height: 7)
                        .shadow(color: voiceHelloStatusColor.opacity(0.7), radius: 4)
                    Text(voiceHelloBadgeLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(voiceHelloStatusColor.opacity(0.35), lineWidth: 0.9)
                        )
                )

                HStack(spacing: 12) {
                    Text(state.voiceHelloState == "listening" ? "Listening — release to send" : "Hold to Talk (Right ⌥)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(state.voiceHelloState == "listening" ? Color.white : accentForeground)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(state.voiceHelloState == "listening" ? FridayPaperPalette.successGreen : accent)
                        )
                        .shadow(color: (state.voiceHelloState == "listening" ? FridayPaperPalette.successGreen : accent).opacity(0.35), radius: 8, y: 2)
                        .scaleEffect(state.voiceHelloState == "listening" ? 0.96 : 1.0)
                        .animation(.spring(duration: 0.16, bounce: 0.25), value: state.voiceHelloState)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if state.voiceHelloState != "listening" && state.voiceHelloState != "thinking" && state.voiceHelloState != "speaking" {
                                        state.voiceHelloState = "listening"
                                        playSound("gel-pop-1.wav")
                                    }
                                }
                                .onEnded { _ in
                                    if state.voiceHelloState == "listening" {
                                        state.submitVoiceHello("My name is \(state.signedInFirstName)")
                                    }
                                }
                        )

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            state.voiceHelloUseTyping.toggle()
                        }
                    } label: {
                        Text("Not in the mood to talk? Type")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .underline()
                    }
                    .buttonStyle(.plain)
                }

                if state.voiceHelloUseTyping {
                    HStack(spacing: 8) {
                        TextField("Or type here", text: $voiceHelloDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                    )
                            )
                            .onSubmit {
                                sendTypedVoiceHello()
                            }

                        Button("Send") {
                            sendTypedVoiceHello()
                        }
                        .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))
                    }
                }

                if !state.voiceHelloReply.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(state.voiceHelloReply)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            if state.voiceHelloState == "done" {
                                successPill("nice to meet you (◠‿◠)")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(accent.opacity(0.32), lineWidth: 1)
                            )
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )

            Spacer(minLength: 0)
        }
    }

    private var voiceHelloBadgeLabel: String {
        switch state.voiceHelloState {
        case "listening": return "listening…"
        case "thinking": return "thinking…"
        case "speaking": return "speaking…"
        case "done": return "nice to meet you (◠‿◠)"
        default: return "waiting for you…"
        }
    }

    private var voiceHelloStatusColor: Color {
        switch state.voiceHelloState {
        case "listening", "done": return FridayPaperPalette.successGreen
        case "thinking", "speaking": return accent
        default: return Color.white.opacity(0.4)
        }
    }

    private var fridayInterviewPage: some View {
        VStack(spacing: 10) {
            stepHeader(
                title: "I'm curious about you.",
                body: "Four quick questions about you, so I can make this whole thing actually useful for you."
            )

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: interviewStageIcon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Question \(min(state.interviewQuestionIndex + 1, 4)) of 4")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(accent.opacity(0.34), lineWidth: 0.9)
                        )
                )

                Spacer()

                Button("Skip interview") {
                    state.skipInterview()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.48))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.interviewTranscript) { line in
                            HStack(alignment: .top, spacing: 8) {
                                if line.fromFriday {
                                    FridayBrandMark(color: accent, size: 18, blinking: false, glowing: false)
                                        .padding(4)
                                        .background(Circle().fill(accent.opacity(0.16)))
                                    Text(line.text)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.88))
                                        .lineSpacing(1.5)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.07))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                                                )
                                        )
                                        .frame(maxWidth: 330, alignment: .leading)
                                    Spacer(minLength: 12)
                                } else {
                                    Spacer(minLength: 16)
                                    Text(line.text)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(accentForeground)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(accent)
                                        )
                                        .frame(maxWidth: 310, alignment: .trailing)
                                }
                            }
                            .id(line.id)
                        }
                    }
                    .padding(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
                .onChange(of: state.interviewTranscript.count) { _, _ in
                    if let lastID = state.interviewTranscript.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            if state.interviewDone {
                HStack(spacing: 10) {
                    successPill("thanks for the chat (◕‿◕)")
                    Spacer()
                    Button("Meet your agents") {
                        state.buildStarterCastFromInterview()
                        playSound("home-reveal.wav")
                        state.enterTutorial(.fridayReveal)
                    }
                    .buttonStyle(FridayGelButtonStyle(fill: accent, foreground: accentForeground, compact: true))
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            state.interviewUseTyping.toggle()
                        }
                    } label: {
                        Image(systemName: state.interviewUseTyping ? "mic.fill" : "keyboard")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help(state.interviewUseTyping ? "Switch to voice" : "Switch to keyboard")

                    if state.interviewUseTyping {
                        TextField("Type your answer…", text: $state.interviewInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                            .onSubmit {
                                submitInterviewText()
                            }
                    } else {
                        Button {
                            startInterviewVoice()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                Text("Listening — speak or tap to repeat question")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.75))
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    gelSendDisc(
                        symbol: state.interviewUseTyping ? "arrow.up" : "mic.fill",
                        enabled: state.interviewUseTyping
                            ? !state.interviewInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            : true
                    ) {
                        if state.interviewUseTyping {
                            submitInterviewText()
                        } else {
                            startInterviewVoice()
                        }
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 5)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                )
            }
        }
    }

    private var interviewStageIcon: String {
        if interviewSpeaking { return "speaker.wave.2.fill" }
        if state.isOptionPressed { return "mic.fill" }
        return "waveform"
    }

    private func gelSendDisc(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(enabled ? accentForeground : Color.white.opacity(0.35))
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(enabled ? accent : Color.white.opacity(0.12))
                        .overlay(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(enabled ? 0.28 : 0.06), Color.clear],
                                        startPoint: .top,
                                        endPoint: .center
                                    )
                                )
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var fridayRevealPage: some View {
        VStack(spacing: 11) {
            stepHeader(
                title: "Meet your agents.",
                body: "Friday includes Research Buddy and Shippy, which everyone starts with. Each agent has its own memory and does work for you on your Mac. And I made 2 more just for you."
            )

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                ForEach(state.starterAgents) { agent in
                    let isSelected = selectedRevealAgentID == agent.id
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 10) {
                            FridayCharacterAvatar(index: agent.characterIndex, accent: agent.accent, size: 54)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Text(agent.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.white)
                                        .lineLimit(1)
                                    Text(agent.isPersonalized ? "Suggested for you" : "Starter")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(Color.white)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule()
                                                .fill(agent.isPersonalized ? agent.accent.opacity(0.36) : Color.white.opacity(0.14))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                                        .strokeBorder(
                                                            agent.isPersonalized ? agent.accent.opacity(0.72) : Color.white.opacity(0.24),
                                                            lineWidth: 0.8
                                                        )
                                                )
                                        )
                                }
                                Text(agent.role)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }

                        Text(agent.oneLiner)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.74))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 0)

                        Button {
                            selectedRevealAgentID = agent.id
                            revealHintBanner = "you can start these from your notch once we're done here!"
                            state.completedTutorialSteps.insert(.fridayReveal)
                            playSound("badge-pop-1.wav")
                        } label: {
                            HStack(alignment: .top, spacing: 5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(agent.accent)
                                    .padding(.top, 2)
                                Text(agent.suggestedAsk)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.9))
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? agent.accent.opacity(0.2) : Color.white.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(isSelected ? agent.accent : Color.white.opacity(0.12), lineWidth: 0.9)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(isSelected ? agent.accent.opacity(0.6) : Color.white.opacity(0.12), lineWidth: 1)
                            )
                    )
                }
            }

            HStack(spacing: 8) {
                habitBadge(symbol: "pencil.tip", label: "Draw")
                habitBadge(symbol: "keyboard", label: "Text")
                habitBadge(symbol: "text.cursor", label: "Write")

                Spacer(minLength: 4)

                Button {
                    showRevealHelpPreview.toggle()
                    if selectedRevealAgentID == nil {
                        selectedRevealAgentID = state.starterAgents.last?.id
                    }
                    state.completedTutorialSteps.insert(.fridayReveal)
                    playSound("gel-pop-1.wav")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Here's how I'd help you")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.white.opacity(0.9))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                            )
                    )
                }
                .buttonStyle(.plain)
            }

            if let banner = revealHintBanner {
                successPill(banner)
            } else if showRevealHelpPreview,
                      let featured = state.starterAgents.first(where: { $0.id == selectedRevealAgentID }) ?? state.starterAgents.last {
                Text("\(featured.name): “\(featured.greeting)”")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            }
        }
    }

    private func habitBadge(symbol: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accent)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.78))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .circular)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                )
        )
    }

    private var drawDemoPage: some View {
        VStack(spacing: 11) {
            stepHeader(
                title: "Next: draw on your screen",
                body: "I see what you see. Hold Right Option, ask, and watch your screen."
            )

            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    darkScreenCanvas
                    if state.drawDemoRan {
                        drawOverlayCanvas
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.13), lineWidth: 1)
                )

                Button {
                    runDrawDemo(prompt: state.activeDrawPrompt)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Show me")
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: accent, foreground: accentForeground, compact: true))
                .padding(10)
            }

            FridayWrapLayout(spacing: 6) {
                ForEach(FridayOnboardingCatalog.drawDemoPrompts, id: \.self) { prompt in
                    let active = state.activeDrawPrompt == prompt
                    Button {
                        runDrawDemo(prompt: prompt)
                    } label: {
                        Text(prompt)
                            .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? accentForeground : Color.white.opacity(0.78))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule()
                                    .fill(active ? accent : Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 999, style: .circular)
                                            .strokeBorder(active ? accent : Color.white.opacity(0.13), lineWidth: 0.8)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
    }

    private var darkScreenCanvas: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 7.5, height: 7.5)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 7.5, height: 7.5)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 7.5, height: 7.5)
                Spacer()
                Text(state.activeDrawPrompt == "Show me a heart in 3D" ? "3D Stage · Hologram" : "Live Screen")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06))

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14)).frame(width: 78, height: 8)
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)).frame(width: 104, height: 6)
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)).frame(width: 88, height: 6)
                    Spacer()
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 5).fill(accent.opacity(0.24)).frame(width: 42, height: 16)
                        RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.09)).frame(width: 48, height: 16)
                    }
                }
                .padding(10)
                .frame(width: 136, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14)).frame(width: 94, height: 8)
                        Spacer()
                        RoundedRectangle(cornerRadius: 4).fill(accent.opacity(0.28)).frame(width: 40, height: 12)
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach([0.36, 0.58, 0.44, 0.84, 0.66, 0.92], id: \.self) { ratio in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.white.opacity(0.12))
                                .frame(height: 76 * ratio)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
            }
            .padding(10)
            .background(Color(red: 0.055, green: 0.06, blue: 0.075))
        }
    }

    private var drawOverlayCanvas: some View {
        let p = state.drawDemoProgress
        return ZStack {
            if state.activeDrawPrompt == "Show me a heart in 3D" {
                ZStack {
                    Color.black.opacity(0.76 * min(1, p * 1.4))
                    Canvas { ctx, size in
                        let cx = size.width * 0.5
                        let cy = size.height * 0.54
                        let scale = min(size.width, size.height) * 0.023
                        let layers = 9
                        let progressSteps = max(4, Int(Double(64) * p))
                        let yaw = 0.55 + heartPhase

                        for layer in 0..<layers {
                            let u = (Double(layer) / Double(layers - 1)) * 2.0 - 1.0
                            let depthScale = sqrt(max(0.08, 1.0 - u * u * 0.78))
                            let zDepth = u * 7.5
                            var rib = Path()
                            for i in 0...progressSteps {
                                let t = (Double(i) / 64.0) * Double.pi * 2.0
                                let hx = 16.0 * pow(sin(t), 3) * depthScale
                                let hy = -(13.0 * cos(t) - 5.0 * cos(2 * t) - 2.0 * cos(3 * t) - cos(4 * t)) * depthScale
                                let rx = hx * cos(yaw) + zDepth * sin(yaw)
                                let rz = -hx * sin(yaw) + zDepth * cos(yaw)
                                let persp = 1.0 / (1.0 + rz * 0.018)
                                let pt = CGPoint(x: cx + rx * scale * persp, y: cy + hy * scale * persp)
                                if i == 0 { rib.move(to: pt) } else { rib.addLine(to: pt) }
                            }
                            let alpha = 0.3 + 0.65 * (1.0 - abs(u))
                            ctx.stroke(rib, with: .color(accent.opacity(alpha)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        }

                        for meridian in stride(from: 0, to: 64, by: 6) {
                            let t = (Double(meridian) / 64.0) * Double.pi * 2.0
                            var mPath = Path()
                            for layer in 0..<layers {
                                let u = (Double(layer) / Double(layers - 1)) * 2.0 - 1.0
                                let depthScale = sqrt(max(0.08, 1.0 - u * u * 0.78))
                                let zDepth = u * 7.5
                                let hx = 16.0 * pow(sin(t), 3) * depthScale
                                let hy = -(13.0 * cos(t) - 5.0 * cos(2 * t) - 2.0 * cos(3 * t) - cos(4 * t)) * depthScale
                                let rx = hx * cos(yaw) + zDepth * sin(yaw)
                                let rz = -hx * sin(yaw) + zDepth * cos(yaw)
                                let persp = 1.0 / (1.0 + rz * 0.018)
                                let pt = CGPoint(x: cx + rx * scale * persp, y: cy + hy * scale * persp)
                                if layer == 0 { mPath.move(to: pt) } else { mPath.addLine(to: pt) }
                            }
                            ctx.stroke(mPath, with: .color(Color.white.opacity(0.28 * p)), style: StrokeStyle(lineWidth: 0.9))
                        }
                    }

                    VStack {
                        HStack {
                            Text("3D wireframe heart")
                                .font(FridayAssetLoader.shared.handFont(size: 16))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(accent.opacity(0.32)))
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(12)
                    .opacity(p)
                }
            } else {
                Canvas { ctx, size in
                    let ringRect = CGRect(x: size.width * 0.56, y: size.height * 0.28, width: size.width * 0.34, height: size.height * 0.50)
                    let ring = Path(ellipseIn: ringRect).trimmedPath(from: 0, to: min(1, p * 1.25))
                    ctx.stroke(ring, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round))
                    ctx.stroke(ring, with: .color(accent), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))

                    var arrow = Path()
                    arrow.move(to: CGPoint(x: size.width * 0.28, y: size.height * 0.36))
                    arrow.addQuadCurve(
                        to: CGPoint(x: size.width * 0.55, y: size.height * 0.48),
                        control: CGPoint(x: size.width * 0.43, y: size.height * 0.20)
                    )
                    let trimmedArrow = arrow.trimmedPath(from: 0, to: max(0, min(1, (p - 0.2) * 1.4)))
                    ctx.stroke(trimmedArrow, with: .color(accent), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

                    if p > 0.72 {
                        var tip = Path()
                        tip.move(to: CGPoint(x: size.width * 0.522, y: size.height * 0.42))
                        tip.addLine(to: CGPoint(x: size.width * 0.555, y: size.height * 0.485))
                        tip.addLine(to: CGPoint(x: size.width * 0.505, y: size.height * 0.505))
                        ctx.stroke(tip, with: .color(accent), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    }

                    var underline = Path()
                    underline.move(to: CGPoint(x: size.width * 0.08, y: size.height * 0.44))
                    underline.addCurve(
                        to: CGPoint(x: size.width * 0.28, y: size.height * 0.43),
                        control1: CGPoint(x: size.width * 0.14, y: size.height * 0.41),
                        control2: CGPoint(x: size.width * 0.22, y: size.height * 0.46)
                    )
                    ctx.stroke(underline.trimmedPath(from: 0, to: min(1, p * 1.5)), with: .color(accent), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }

                VStack {
                    HStack {
                        Text(drawAnnotationTitle)
                            .font(FridayAssetLoader.shared.handFont(size: 16))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.black.opacity(0.78))
                                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(0.45), lineWidth: 0.8))
                            )
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Text("key spike right here!")
                            .font(FridayAssetLoader.shared.handFont(size: 15))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(accent.opacity(0.28))
                                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(0.6), lineWidth: 0.8))
                            )
                        Spacer()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 24)
                .opacity(max(0, (p - 0.32) / 0.68))
            }
        }
    }

    private var drawAnnotationTitle: String {
        switch state.activeDrawPrompt {
        case "Open the Bitcoin paper and draw on it": return "Section 2: chain of hashes"
        case "Quiz me on the periodic table": return "Noble gases → full outer shell"
        case "Help me think something through": return "Option A vs Option B"
        case "Test me on what's on my screen": return "What drives this jump?"
        case "What's happening in the world today?": return "Top headline recap"
        default: return "start here — look at the trend"
        }
    }

    private var drawToAskPage: some View {
        let spatialURL = state.variant.filmURL(for: .spatial)
        let initialSeek = ProcessInfo.processInfo.environment["FRIDAY_ONBOARDING_SPATIAL_TIME"].flatMap(Double.init)

        return VStack(spacing: 12) {
            stepHeader(
                title: "Circle anything, ask about it",
                body: "Hold Right Option, circle something on your screen with the cursor, and ask about it. Like this:"
            )

            HStack(spacing: 14) {
                ZStack {
                    if let videoURL = spatialURL {
                        FridayLoopingVideoView(
                            url: videoURL,
                            initialSeekSeconds: initialSeek,
                            onTimeUpdate: handleSpatialPlayerTime
                        )
                    } else {
                        spatialFallbackDemo
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )

                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.05))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "chart.bar.doc.horizontal.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(accent)
                            Text("Q4 Growth Report")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.white)
                            Spacer()
                            Text("CIRCLE ME")
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(accentForeground)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(accent))
                        }

                        Text("Conversion jumped 34% after onboarding launch.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.62))

                        HStack(spacing: 8) {
                            darkMetricBox(label: "Active", value: "14.2k")
                            darkMetricBox(label: "Retention", value: "68%")
                            darkMetricBox(label: "NPS", value: "+74")
                        }

                        Spacer(minLength: 0)

                        Text("Drag anywhere here to draw a loop")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.38))
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(14)

                    if spatialURL != nil {
                        drawToAskCanvas(
                            phase: FridaySpatialStrokePhase.phase(at: spatialPlayerTime),
                            showUserLasso: userLassoActive
                        )
                    } else {
                        TimelineView(.animation) { timeline in
                            let elapsed = (initialSeek ?? 0) + max(0, timeline.date.timeIntervalSince(spatialClockStart))
                            let loopIndex = Int(floor(elapsed / FridaySpatialStrokePhase.loopDuration))
                            let showUser = userLassoActive && (isDraggingLasso || userLassoClockLoop == loopIndex)
                            drawToAskCanvas(
                                phase: FridaySpatialStrokePhase.phase(at: elapsed),
                                showUserLasso: showUser
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(state.lassoCompleted ? accent : Color.white.opacity(0.14), lineWidth: state.lassoCompleted ? 1.4 : 1)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if !isDraggingLasso {
                                isDraggingLasso = true
                                userLassoActive = true
                                let elapsed = (initialSeek ?? 0) + max(0, Date().timeIntervalSince(spatialClockStart))
                                userLassoClockLoop = Int(floor(elapsed / FridaySpatialStrokePhase.loopDuration))
                                state.lassoPoints = []
                            }
                            state.lassoPoints.append(value.location)
                        }
                        .onEnded { _ in
                            isDraggingLasso = false
                            if state.lassoPoints.count >= 8 {
                                state.lassoCompleted = true
                                state.lassoAnswer = "exactly. marked and understood (¬‿¬)"
                                state.completedTutorialSteps.insert(.drawToAsk)
                                playSound("ding-2.wav")
                            }
                        }
                )
            }
            .frame(height: 274)

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 32, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                )
                        )
                    Text("Hold Right ⌥ and circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.68))
                }

                Spacer(minLength: 4)

                if state.lassoCompleted {
                    successPill("exactly. marked and understood (¬‿¬)")
                } else {
                    Button("Try sample circle") {
                        runSampleCircle()
                    }
                    .buttonStyle(FridaySecondaryButtonStyle())
                }
            }
        }
    }

    private func drawToAskCanvas(phase: FridaySpatialStrokePhase, showUserLasso: Bool) -> some View {
        Canvas { ctx, size in
            if showUserLasso {
                guard state.lassoPoints.count > 1 else { return }
                let path = smoothLassoPath(state.lassoPoints, close: !isDraggingLasso && state.lassoPoints.count >= 8)
                strokeLassoPath(in: &ctx, path: path, opacity: 1.0)
                return
            }

            let firstArcFraction: CGFloat = 0.78
            let trimEnd: CGFloat
            let opacity: Double
            switch phase {
            case .none:
                return
            case .drawing(let progress):
                let eased = 1.0 - pow(1.0 - max(0, min(1, progress)), 1.6)
                trimEnd = firstArcFraction * CGFloat(eased)
                opacity = 0.85
            case .holding:
                trimEnd = firstArcFraction
                opacity = 0.85
            case .completing(let progress):
                let clamped = max(0, min(1, progress))
                let closeProgress = min(1.0, clamped / 0.45)
                trimEnd = firstArcFraction + (1.0 - firstArcFraction) * CGFloat(closeProgress)
                opacity = 0.85 * pow(1.0 - clamped, 1.25)
            }
            guard trimEnd > 0.01, opacity > 0.01 else { return }
            let demoLoop = spatialDemoLoopPath(in: size).trimmedPath(from: 0, to: trimEnd)
            strokeLassoPath(in: &ctx, path: demoLoop, opacity: opacity)
        }
        .allowsHitTesting(false)
    }

    private func strokeLassoPath(in ctx: inout GraphicsContext, path: Path, opacity: Double) {
        let round = StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
        let glowStyle = StrokeStyle(lineWidth: 10.5, lineCap: .round, lineJoin: .round)
        let edgeStyle = StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round)
        ctx.stroke(path, with: .color(Color(red: 0.03, green: 0.05, blue: 0.12).opacity(0.32 * opacity)), style: edgeStyle)
        ctx.stroke(path, with: .color(accent.opacity(0.28 * opacity)), style: glowStyle)
        ctx.drawLayer { layer in
            layer.addFilter(.shadow(color: accent.opacity(0.65 * opacity), radius: 9))
            layer.stroke(path, with: .color(accent.opacity(0.92 * opacity)), style: round)
        }
    }

    private func smoothLassoPath(_ points: [CGPoint], close: Bool) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for (from, to) in zip(points.dropFirst(), points.dropFirst(2)) {
            path.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        if close {
            path.addLine(to: first)
        }
        return path
    }

    private func spatialDemoLoopPath(in size: CGSize) -> Path {
        let center = CGPoint(x: size.width * 0.50, y: size.height * 0.49)
        let rx = size.width * 0.36
        let ry = size.height * 0.24
        let steps = 40
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let angle = -CGFloat.pi * 0.68 + t * CGFloat.pi * 2.0
            let wobble = sin(angle * 3.0) * 3.0 + cos(angle * 2.0) * 2.0
            pts.append(CGPoint(
                x: center.x + cos(angle) * (rx + wobble),
                y: center.y + sin(angle) * (ry + wobble * 0.7)
            ))
        }
        return smoothLassoPath(pts, close: false)
    }

    private func handleSpatialPlayerTime(_ seconds: Double) {
        if seconds < lastSpatialPlayerTime - 0.5, !isDraggingLasso {
            userLassoActive = false
            state.lassoPoints = []
        }
        lastSpatialPlayerTime = seconds
        spatialPlayerTime = seconds
    }

    private var spatialFallbackDemo: some View {
        ZStack {
            Color(red: 0.05, green: 0.055, blue: 0.075)
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .frame(width: 210, height: 104)
                    .overlay(
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.2)).frame(width: 100, height: 9)
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.1)).frame(width: 150, height: 7)
                            RoundedRectangle(cornerRadius: 4).fill(accent.opacity(0.45)).frame(width: 84, height: 18)
                        }
                        .padding(12),
                        alignment: .leading
                    )
                    .overlay(
                        Ellipse()
                            .stroke(accent, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, dash: [7, 5]))
                            .frame(width: 124, height: 48)
                            .offset(x: -22, y: 20)
                    )
                Text("Circle with cursor while holding Right ⌥")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
            }
        }
    }

    private func darkMetricBox(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    private var fridayDrivePage: some View {
        VStack(spacing: 11) {
            stepHeader(
                title: "I can drive your computer too",
                body: "Ask me to do it and I'll take the mouse while you watch. Move it anytime and it's yours again."
            )

            HStack(spacing: 10) {
                Button {
                    startDriveDemo()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "cursorarrow.click.2")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("Please drive my computer and make a list")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(accent.opacity(0.48), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)

                if isDriveActive {
                    Button("Take mouse back (Esc)") {
                        cancelDriveTask()
                        state.stopDriveDemo(reason: "esc")
                    }
                    .buttonStyle(FridaySecondaryButtonStyle())
                }
            }

            ZStack(alignment: .topLeading) {
                if state.driveStatus == .idle, let videoURL = state.variant.filmURL(for: .drive) {
                    FridayLoopingVideoView(url: videoURL)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.36), radius: 14, y: 6)
                } else {
                VStack(spacing: 0) {
                    ZStack {
                        HStack(spacing: 6) {
                            Circle().fill(Color(red: 1.0, green: 0.373, blue: 0.341)).frame(width: 10, height: 10)
                            Circle().fill(Color(red: 0.996, green: 0.737, blue: 0.180)).frame(width: 10, height: 10)
                            Circle().fill(Color(red: 0.157, green: 0.784, blue: 0.251)).frame(width: 10, height: 10)
                            Spacer()
                            if isDriveActive {
                                Text("driving… Esc stops")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                        Text("Your list")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(white: 0.15))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(white: 0.92))

                    VStack(alignment: .leading, spacing: 8) {
                        if state.driveRows.isEmpty {
                            ForEach([
                                "Show Friday what you're working on",
                                "Ask Friday when you're stuck",
                                "Let Friday do the clicking"
                            ], id: \.self) { placeholder in
                                HStack(spacing: 10) {
                                    Image(systemName: "circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(Color.black.opacity(0.42))
                                    Text(placeholder)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Color(white: 0.16))
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.black.opacity(0.04))
                                )
                            }
                        } else {
                            ForEach(state.driveRows) { row in
                                HStack(spacing: 10) {
                                    Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(row.done ? FridayPaperPalette.successGreen : Color.black.opacity(0.32))
                                    Text(row.text)
                                        .font(.system(size: 14, weight: .medium))
                                        .strikethrough(row.done, color: Color.black.opacity(0.35))
                                        .foregroundStyle(row.done ? Color.black.opacity(0.48) : Color(white: 0.12))
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.black.opacity(0.04))
                                )
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.98))
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isDriveActive ? accent : Color.black.opacity(0.12), lineWidth: isDriveActive ? 1.5 : 1)
                )
                .shadow(color: Color.black.opacity(0.36), radius: 14, y: 6)
                }

                if state.driveStatus != .idle {
                    FridayBrandMark(color: accent, size: 24, blinking: false, asCursor: true, glowing: true)
                        .position(state.driveCursorPos)
                        .animation(.easeInOut(duration: 0.34), value: state.driveCursorPos)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: 530)
            .frame(height: 224)
            .onContinuousHover { phase in
                guard isDriveActive else {
                    lastDriveHoverPoint = nil
                    return
                }
                switch phase {
                case .active(let pt):
                    if let started = driveStartedAt, Date().timeIntervalSince(started) > 0.65 {
                        if let prev = lastDriveHoverPoint {
                            let dist = hypot(pt.x - prev.x, pt.y - prev.y)
                            if dist > 26 {
                                cancelDriveTask()
                                state.stopDriveDemo(reason: "mouse")
                            }
                        }
                        lastDriveHoverPoint = pt
                    }
                case .ended:
                    lastDriveHoverPoint = nil
                }
            }

            if isDriveActive {
                Text("Alright, I'm taking over your mouse now. Just watch me.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
            } else if state.driveStatus == .finished {
                successPill("and i can do that in any app. just ask me to do it for you (•̀ᴗ•́)و")
            } else if !state.driveCaption.isEmpty {
                Text(state.driveCaption)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
            }

            Spacer(minLength: 0)
        }
    }

    private var isDriveActive: Bool {
        switch state.driveStatus {
        case .takingOver, .typing, .ticking: return true
        default: return false
        }
    }

    private var textModePage: some View {
        VStack(spacing: 14) {
            stepHeader(
                title: "Text mode",
                body: "Double-tap Ctrl and you can just type to me anytime instead of talking."
            )

            HStack(spacing: 8) {
                FridayTutorialKeyCap(symbol: "⌃", name: "Ctrl ×2", isPressed: state.isControlPressed, accent: accent)
                Text("tap it twice, quickly")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer(minLength: 4)
                Button("Simulate double-tap Ctrl") {
                    openTextModeNotch()
                }
                .buttonStyle(FridaySecondaryButtonStyle())
            }

            if state.textModeNotchOpen {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        FridayBrandMark(color: accent, size: 20, blinking: !state.cleanCaptureMode, glowing: true)
                        Text("Friday · Notch")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                        Spacer()
                        if textModeReplying {
                            Text("answering in the notch…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accent)
                        }
                    }

                    if !state.textModeReply.isEmpty {
                        Text(state.textModeReply)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineSpacing(1.5)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                            )
                    }

                    HStack(spacing: 8) {
                        TextField("Ask Friday anything…", text: $state.textModeInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                            .onSubmit {
                                sendTextModeMessage()
                            }

                        gelSendDisc(symbol: "arrow.up", enabled: true) {
                            sendTextModeMessage()
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 5)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )
                    )
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.75))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.4))
                    Text("Double-tap ⌃ Control (or click Simulate) to open the notch composer.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .padding(22)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
            }

            if state.textModeCompleted {
                successPill("found it. that box is always a double-tap away ( ˘▽˘)")
            }

            Spacer(minLength: 0)
        }
    }

    private var emailDraftPage: some View {
        VStack(spacing: 12) {
            Text("I read what's on your screen and write the text for you, right at your cursor. Works anywhere.")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white)
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 540)

            gmailWindowCard

            HStack(spacing: 10) {
                Button {
                    runEmailDraft()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("Please write a reply to this email")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(accent.opacity(0.48), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)

                if state.emailDraftCompleted {
                    successPill("drafted from your screen (◠‿◠)")
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var gmailWindowCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(Color(red: 1.0, green: 0.373, blue: 0.341)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 0.996, green: 0.737, blue: 0.180)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 0.157, green: 0.784, blue: 0.251)).frame(width: 10, height: 10)

                FridayAssetIcon(
                    assetName: "gmail-logo",
                    fallbackSymbol: "envelope.fill",
                    tint: Color(red: 0.85, green: 0.24, blue: 0.20),
                    size: 15
                )
                .padding(.leading, 6)

                Text("Gmail")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.16))

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(Color.black.opacity(0.0488))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    fridaySenderAvatar
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Friday")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(white: 0.12))
                        Text("to me")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color(white: 0.48))
                    }
                    Spacer()
                    HStack(spacing: 5) {
                        Text("10:42 AM")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(white: 0.48))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(white: 0.48))
                    }
                }

                Text("Bro you owe me $20.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(white: 0.12))
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrowshape.turn.up.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(white: 0.45))
                        Text("Friday")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color(white: 0.45))
                    }

                    ZStack(alignment: .topLeading) {
                        if state.emailDraftText.isEmpty {
                            Text("i'll type the reply in here myself…")
                                .font(.system(size: 13))
                                .foregroundStyle(Color(white: 0.56))
                        } else {
                            Text(state.emailDraftText + (state.emailDraftRunning ? "▌" : ""))
                                .font(.system(size: 13))
                                .foregroundStyle(Color(white: 0.14))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
                }
                .padding(11)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.985))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(state.emailDraftRunning ? accent : Color.black.opacity(0.11), lineWidth: state.emailDraftRunning ? 1.4 : 1)
                        )
                )
            }
            .padding(14)
            .background(Color.white)
        }
        .frame(maxWidth: 536)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: Color.black.opacity(0.28), radius: 6, y: 2)
    }

    private var fridaySenderAvatar: some View {
        FridayBrandMark(color: accent, size: 32, blinking: false, glowing: false)
    }

    private var dictationPage: some View {
        let claudeTerracotta = Color(red: 0.851, green: 0.467, blue: 0.341)
        let terminalBg = Color(red: 0.118, green: 0.118, blue: 0.118)

        return VStack(spacing: 13) {
            stepHeader(
                title: "Dictate anywhere",
                body: "I type exactly what you say, clean it up, and instantly put it into any box. Works in any program."
            )

            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    HStack(spacing: 6) {
                        Circle().fill(Color(red: 1.0, green: 0.373, blue: 0.341)).frame(width: 9, height: 9)
                        Circle().fill(Color(red: 0.996, green: 0.737, blue: 0.180)).frame(width: 9, height: 9)
                        Circle().fill(Color(red: 0.157, green: 0.784, blue: 0.251)).frame(width: 9, height: 9)
                        Spacer()
                    }
                    Text("~/billion-dollar-app — claude")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.07))

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Text("✻ Claude")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(claudeTerracotta)
                        Text("Welcome to Claude Code!")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.9))
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text(">")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(claudeTerracotta)
                        if state.cleanCaptureMode {
                            if state.dictationText.isEmpty {
                                Text("your words land here…")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.38))
                            } else {
                                Text(state.dictationText + (state.dictationRunning ? "█" : ""))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.95))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            TextField("your words land here…", text: $state.dictationText, axis: .vertical)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .focused($dictationFocused)
                                .onChange(of: state.dictationText) { _, newValue in
                                    if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !state.dictationCompleted {
                                        state.dictationCompleted = true
                                        state.completedTutorialSteps.insert(.dictation)
                                        playSound("tada-1.wav")
                                    }
                                }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(state.dictationRunning ? accent : Color.white.opacity(0.25), lineWidth: state.dictationRunning ? 1.4 : 1)
                            )
                    )
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(terminalBg)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )

            VStack(spacing: 9) {
                if state.cleanCaptureMode {
                    Button("Simulate dictation") {
                        runDictationDemo()
                    }
                    .buttonStyle(FridaySecondaryButtonStyle())
                } else if state.dictationRunning {
                    Text("Listening — release Right Option to dictate…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(accent)
                }

                if state.dictationCompleted {
                    successPill("that works in every text field on your Mac ᕕ( ᐛ )ᕗ")
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var finalePage: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)

            FridayBrandMark(color: accent, size: 56, blinking: !state.cleanCaptureMode, glowing: true)
                .shadow(color: accent.opacity(0.5), radius: 18, x: 0, y: 0)
                .shadow(color: accent.opacity(0.28), radius: 34, x: 0, y: 0)

            stepHeader(
                title: "There's one more thing...",
                body: "Voice, drawing, text mode, agents: you've seen it all. But, hey, can I show you one more thing?"
            )

            if !state.finaleDrawingShown {
                Button {
                    withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
                        state.finaleDrawingShown = true
                        state.homeTourActive = true
                        state.completedTutorialSteps.insert(.finale)
                    }
                    playSound("home-reveal.wav")
                } label: {
                    Label("Show me", systemImage: "sparkles")
                }
                .buttonStyle(FridayGelButtonStyle(fill: accent, foreground: accentForeground))
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(accent)
                        Text("Welcome home, \(state.signedInFirstName)!")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(accent)
                    }

                    FridayPenUnderline(color: accent)
                        .frame(width: 170)

                    Text("All of this lives up in your Mac's notch. Hold Right Option anywhere to talk to me.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(accent.opacity(0.36), lineWidth: 1)
                        )
                )
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
    }

    private func playSound(_ fileName: String) {
        if let callback = state.onPlaySound {
            callback(fileName)
        } else {
            FridayAssetLoader.shared.playSound(fileName)
        }
    }

    private func prepareForCurrentStep() {
        switch currentStep {
        case .micCheck:
            refreshAvailableMicrophones()
            if !state.cleanCaptureMode && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                micMonitor.start { level in
                    var history = state.micLevelsHistory
                    if history.count >= 18 { history.removeFirst() }
                    history.append(level)
                    state.micLevel = level
                    state.micLevelsHistory = history
                    if level > 0.24 && !state.micConfirmed {
                        state.micConfirmed = true
                        state.completedTutorialSteps.insert(.micCheck)
                    }
                }
            }
        case .speakerCheck:
            refreshSystemSpeakerVolume()
        case .fridayInterview:
            if !state.cleanCaptureMode && !state.interviewDone {
                state.interviewUseTyping = false
                startInterviewVoice()
            }
        case .dictation:
            if !state.cleanCaptureMode {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    dictationFocused = true
                }
            }
        case .fridayReveal:
            if state.starterAgents.count < 4 {
                state.buildStarterCastFromInterview()
            }
        case .drawToAsk:
            spatialClockStart = Date()
            let initialSeek = ProcessInfo.processInfo.environment["FRIDAY_ONBOARDING_SPATIAL_TIME"].flatMap(Double.init) ?? 0
            spatialPlayerTime = initialSeek
            lastSpatialPlayerTime = initialSeek
            userLassoActive = false
            isDraggingLasso = false
            userLassoClockLoop = nil
        default:
            break
        }
    }

    private func refreshAvailableMicrophones() {
        guard !state.cleanCaptureMode else { return }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let names = discovery.devices.map(\.localizedName).filter { !$0.isEmpty }
        if !names.isEmpty {
            state.availableMicNames = names
            if !names.contains(state.selectedMicName), let first = names.first {
                state.selectedMicName = first
            }
        }
    }

    private func simulateMicSpeech() {
        micSimTask?.cancel()
        playSound("gel-pop-1.wav")
        micSimTask = Task { @MainActor in
            let pattern: [Float] = [0.22, 0.48, 0.76, 0.61, 0.88, 0.54, 0.92, 0.70, 0.42, 0.65, 0.36, 0.14]
            for val in pattern {
                if Task.isCancelled { return }
                var history = state.micLevelsHistory
                if history.count >= 18 { history.removeFirst() }
                history.append(val)
                state.micLevel = val
                state.micLevelsHistory = history
                try? await Task.sleep(for: .milliseconds(80))
            }
            state.micConfirmed = true
            state.completedTutorialSteps.insert(.micCheck)
            playSound("ding-2.wav")
        }
    }

    private func refreshSystemSpeakerVolume() {
        guard !state.cleanCaptureMode else { return }
        if let output = FridaySystemAudio.readOutputVolume() {
            state.speakerVolumePercent = output.muted ? 0 : output.percent
        }
    }

    private func setSystemVolumeTo50() {
        _ = FridaySystemAudio.setOutputVolume(percent: 50, unmute: true)
        playSpeakerTestSound()
    }

    private func playSpeakerTestSound() {
        let output = FridaySystemAudio.readOutputVolume()
        let effectivePercent = output.map { $0.muted ? 0 : $0.percent } ?? state.speakerVolumePercent
        state.speakerVolumePercent = effectivePercent
        guard effectivePercent > 0 else { return }
        if FridayAssetLoader.shared.resourceURL(named: "ding-1.wav") != nil {
            playSound("ding-1.wav")
        } else {
            NSSound.beep()
        }
        state.speakerConfirmed = true
        state.completedTutorialSteps.insert(.speakerCheck)
    }

    private func sendTypedVoiceHello() {
        let text = voiceHelloDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        state.submitVoiceHello(text.isEmpty ? "My name is \(state.signedInFirstName)" : text)
        voiceHelloDraft = ""
    }

    private func submitInterviewText() {
        let trimmed = state.interviewInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        interviewSpeaking = true
        state.submitInterviewAnswer(trimmed)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            interviewSpeaking = false
        }
    }

    private func startInterviewVoice() {
        guard !state.cleanCaptureMode, !state.interviewDone else { return }
        let idx = min(state.interviewQuestionIndex, FridayOnboardingCatalog.interviewQuestions.count - 1)
        let question = FridayOnboardingCatalog.interviewQuestions[idx]
        state.onStartLiveVoice?("[App] Ask the user this onboarding interview question warmly out loud: \"\(question)\"")
    }

    private func runDrawDemo(prompt: String) {
        drawAnimTask?.cancel()
        state.activeDrawPrompt = prompt
        state.drawDemoRan = true
        state.drawDemoProgress = 0
        playSound("pen-flick-1.wav")
        drawAnimTask = Task { @MainActor in
            let steps = 28
            for i in 1...steps {
                if Task.isCancelled { return }
                state.drawDemoProgress = Double(i) / Double(steps)
                heartPhase += 0.045
                try? await Task.sleep(for: .milliseconds(34))
            }
            state.completedTutorialSteps.insert(.drawDemo)
        }
    }

    private func runSampleCircle() {
        let center = CGPoint(x: 138, y: 122)
        let rx: CGFloat = 86
        let ry: CGFloat = 44
        var pts: [CGPoint] = []
        for i in 0...28 {
            let angle = (CGFloat(i) / 28.0) * .pi * 2.0
            let wobble = sin(angle * 3.0) * 3.5
            pts.append(CGPoint(
                x: center.x + cos(angle) * (rx + wobble),
                y: center.y + sin(angle) * (ry + wobble)
            ))
        }
        state.lassoPoints = pts
        state.lassoCompleted = true
        state.lassoAnswer = "exactly. marked and understood (¬‿¬)"
        userLassoActive = true
        userLassoClockLoop = Int(floor(max(0, Date().timeIntervalSince(spatialClockStart)) / FridaySpatialStrokePhase.loopDuration))
        state.completedTutorialSteps.insert(.drawToAsk)
        playSound("ding-2.wav")
    }

    private func startDriveDemo() {
        cancelDriveTask()
        let targets = [
            "Show Friday what you're working on",
            "Ask Friday when you're stuck",
            "Let Friday do the clicking"
        ]
        state.driveRows = []
        state.driveCaption = "Alright, I'm taking over your mouse now. Just watch me."
        state.driveStatus = .takingOver
        state.driveCursorPos = CGPoint(x: 390, y: 76)
        driveStartedAt = Date()
        lastDriveHoverPoint = nil
        playSound("gel-pop-1.wav")

        driveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            for (idx, line) in targets.enumerated() {
                if Task.isCancelled { return }
                state.driveStatus = .typing(idx)
                state.driveCursorPos = CGPoint(x: 150 + CGFloat(idx * 22), y: CGFloat(74 + idx * 48))
                state.driveRows.append(FridayDriveRow(id: "row-\(idx)", text: "", done: false))
                for char in line {
                    if Task.isCancelled { return }
                    state.driveRows[idx].text.append(char)
                    try? await Task.sleep(for: .milliseconds(20))
                }
                try? await Task.sleep(for: .milliseconds(150))
            }

            for idx in targets.indices {
                if Task.isCancelled { return }
                state.driveStatus = .ticking(idx)
                state.driveCursorPos = CGPoint(x: 34, y: CGFloat(74 + idx * 48))
                try? await Task.sleep(for: .milliseconds(320))
                if Task.isCancelled { return }
                state.driveRows[idx].done = true
                playSound("badge-pop-1.wav")
                try? await Task.sleep(for: .milliseconds(170))
            }

            state.driveStatus = .finished
            state.driveCaption = "That was me on your mouse. Ask me to do it for you, in any app, and I will."
            state.completedTutorialSteps.insert(.fridayDrive)
            playSound("tada-1.wav")
        }
    }

    private func cancelDriveTask() {
        driveTask?.cancel()
        driveTask = nil
    }

    private func openTextModeNotch() {
        withAnimation(.spring(duration: 0.26, bounce: 0.18)) {
            state.triggerTextModeDoubleTap()
        }
    }

    private func sendTextModeMessage() {
        let prompt = state.textModeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = prompt.isEmpty ? "What can you help me with right now?" : prompt
        state.textModeInput = ""
        textModeReplying = true
        playSound("friday-text-send.wav")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            textModeReplying = false
            state.textModeReply = "Got “\(query)” — I can answer right here in your notch, look at your screen, or spin up an agent whenever you need."
            state.textModeCompleted = true
            state.completedTutorialSteps.insert(.textMode)
            playSound("friday-text-receive.wav")
        }
    }

    private func runEmailDraft() {
        emailTask?.cancel()
        state.emailDraftText = ""
        state.emailDraftRunning = true
        state.emailDraftCompleted = false
        playSound("friday-text-send.wav")

        let reply = "Haha nice try — I literally covered tacos and drinks on Friday, so if anything we're even. Check your Venmo history before coming for my $20!"
        emailTask = Task { @MainActor in
            for ch in reply {
                if Task.isCancelled { return }
                state.emailDraftText.append(ch)
                try? await Task.sleep(for: .milliseconds(18))
            }
            state.emailDraftRunning = false
            state.emailDraftCompleted = true
            state.completedTutorialSteps.insert(.emailDraft)
            playSound("ding-2.wav")
        }
    }

    private func runDictationDemo() {
        dictationTask?.cancel()
        state.dictationText = ""
        state.dictationRunning = true
        state.dictationCompleted = false
        playSound("gel-pop-1.wav")

        let words = "Hey Claude, make me a billion-dollar app, make no mistakes".split(separator: " ")
        dictationTask = Task { @MainActor in
            for (idx, word) in words.enumerated() {
                if Task.isCancelled { return }
                if idx > 0 { state.dictationText.append(" ") }
                state.dictationText.append(String(word))
                try? await Task.sleep(for: .milliseconds(90))
            }
            state.dictationRunning = false
            state.dictationCompleted = true
            state.completedTutorialSteps.insert(.dictation)
            playSound("tada-1.wav")
        }
    }

    private func cancelAllStepTasks() {
        driveTask?.cancel()
        driveTask = nil
        emailTask?.cancel()
        emailTask = nil
        dictationTask?.cancel()
        dictationTask = nil
        micSimTask?.cancel()
        micSimTask = nil
        drawAnimTask?.cancel()
        drawAnimTask = nil
    }

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            if event.type == .flagsChanged {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let ctrl = flags.contains(.control)
                let opt = flags.contains(.option)
                let cmd = flags.contains(.command)
                let shift = flags.contains(.shift)

                let prevCtrl = state.isControlPressed
                state.isControlPressed = ctrl
                state.isOptionPressed = opt
                state.isCommandPressed = cmd
                state.isShiftPressed = shift

                let comboNow = (event.keyCode == 61 && opt) || (opt && !ctrl && !cmd && !shift && wasComboHeld)
                if event.keyCode == 61 {
                    if opt && !wasComboHeld && !ctrl && !cmd && !shift {
                        wasComboHeld = true
                        handleComboPressed()
                    } else if !opt && wasComboHeld {
                        wasComboHeld = false
                        handleComboReleased()
                    }
                } else if !comboNow && wasComboHeld {
                    wasComboHeld = false
                }

                if currentStep == .textMode {
                    if ctrl && !prevCtrl && !opt && !cmd && !shift {
                        ctrlOnlyCandidate = true
                    } else if !ctrl && prevCtrl && ctrlOnlyCandidate {
                        ctrlOnlyCandidate = false
                        let now = Date()
                        if let prev = lastCtrlDownTime, now.timeIntervalSince(prev) < 0.45 {
                            lastCtrlDownTime = nil
                            openTextModeNotch()
                        } else {
                            lastCtrlDownTime = now
                        }
                    } else if opt || cmd || shift {
                        ctrlOnlyCandidate = false
                    }
                }
            } else if event.type == .keyDown {
                if event.keyCode == 53 && currentStep == .fridayDrive && isDriveActive {
                    cancelDriveTask()
                    state.stopDriveDemo(reason: "esc")
                    return nil
                }
            }
            return event
        }
    }

    private func handleComboPressed() {
        switch currentStep {
        case .voiceHello:
            if state.voiceHelloState == "waiting" || state.voiceHelloState == "done" {
                state.voiceHelloState = "listening"
                playSound("gel-pop-1.wav")
            }
        default:
            break
        }
    }

    private func handleComboReleased() {
        switch currentStep {
        case .voiceHello:
            if state.voiceHelloState == "listening" {
                state.submitVoiceHello("My name is \(state.signedInFirstName)")
            }
        case .drawDemo:
            runDrawDemo(prompt: state.activeDrawPrompt)
        default:
            break
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}

public struct FridaySkipWinBackView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var hopOffset: CGFloat = 0

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            FridayWinBackTailShape()
                .fill(Color.black)
                .frame(width: 18, height: 9)
                .overlay(
                    FridayWinBackTailEdgeShape()
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .padding(.trailing, 26)
                .offset(y: 1)
                .zIndex(1)

            VStack(spacing: 12) {
                FridayBrandMark(
                    color: accent,
                    size: 30,
                    blinking: !state.cleanCaptureMode,
                    glowing: true
                )
                .offset(y: hopOffset)
                .onAppear {
                    guard !state.cleanCaptureMode else { return }
                    withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                        hopOffset = -4
                    }
                }

                VStack(spacing: 5) {
                    Text("my lord, are you sure?")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)

                    Text("you were destined for this onboarding. born for it. it won't disappoint you.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .lineSpacing(1.5)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 6) {
                    Button {
                        state.showSkipWinBack = false
                    } label: {
                        Text("fine, i'll keep going")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))

                    Button {
                        state.confirmSkipTour()
                    } label: {
                        Text("nah, i'm good")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 1)

                FridayWrapLayout(spacing: 5) {
                    ForEach(FridayOnboardingCatalog.skipPills, id: \.self) { pill in
                        Text(pill)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 999, style: .circular)
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                                    )
                            )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(width: 288)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.55), radius: 17, y: 7)
            )
        }
    }
}

private struct FridayWinBackTailShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct FridayWinBackTailEdgeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

private struct FridayWrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 452
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

private struct FridayLoopingVideoView: NSViewRepresentable {
    let url: URL
    var initialSeekSeconds: Double? = nil
    var onTimeUpdate: ((Double) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> PlayerHostView {
        let view = PlayerHostView()
        context.coordinator.onTimeUpdate = onTimeUpdate
        configure(view: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: PlayerHostView, context: Context) {
        context.coordinator.onTimeUpdate = onTimeUpdate
        if context.coordinator.url != url {
            context.coordinator.tearDown()
            configure(view: nsView, coordinator: context.coordinator)
        }
    }

    private func configure(view: PlayerHostView, coordinator: Coordinator) {
        view.setPosterImage(Self.extractPoster(from: url))
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        let looper = AVPlayerLooper(player: player, templateItem: item)
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = NSColor.clear.cgColor
        view.setPlayerLayer(layer)
        coordinator.player = player
        coordinator.looper = looper
        coordinator.url = url
        coordinator.pendingSeekSeconds = initialSeekSeconds
        if let seek = initialSeekSeconds, seek >= 0 {
            coordinator.statusObservation = looper.observe(\.status, options: [.initial, .new]) { [weak coordinator, weak player] looper, _ in
                guard looper.status == .ready, let coordinator, let player, let targetSecs = coordinator.pendingSeekSeconds else { return }
                coordinator.pendingSeekSeconds = nil
                let target = CMTime(seconds: targetSecs, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        if coordinator.onTimeUpdate != nil {
            let interval = CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600)
            coordinator.timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak coordinator] time in
                guard let coordinator, coordinator.pendingSeekSeconds == nil else { return }
                let secs = CMTimeGetSeconds(time)
                if secs.isFinite && secs >= 0 {
                    coordinator.onTimeUpdate?(secs)
                }
            }
        }
        player.play()
    }

    private static func extractPoster(from url: URL) -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let target = CMTime(seconds: 1.0, preferredTimescale: 600)
        if let cg = try? generator.copyCGImage(at: target, actualTime: nil) {
            return cg
        }
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }

    static func dismantleNSView(_ nsView: PlayerHostView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    final class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var timeObserver: Any?
        var statusObservation: NSKeyValueObservation?
        var pendingSeekSeconds: Double?
        var url: URL?
        var onTimeUpdate: ((Double) -> Void)?

        func tearDown() {
            statusObservation?.invalidate()
            statusObservation = nil
            pendingSeekSeconds = nil
            if let observer = timeObserver, let player {
                player.removeTimeObserver(observer)
            }
            timeObserver = nil
            player?.pause()
            player = nil
            looper = nil
        }
    }

    final class PlayerHostView: NSView {
        private let posterLayer = CALayer()
        private var playerLayer: AVPlayerLayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            posterLayer.contentsGravity = .resizeAspectFill
            posterLayer.masksToBounds = true
            layer?.addSublayer(posterLayer)
        }

        required init?(coder: NSCoder) {
            nil
        }

        func setPosterImage(_ cgImage: CGImage?) {
            posterLayer.contents = cgImage
        }

        func setPlayerLayer(_ newLayer: AVPlayerLayer) {
            playerLayer?.removeFromSuperlayer()
            playerLayer = newLayer
            newLayer.frame = bounds
            layer?.addSublayer(newLayer)
        }

        override func layout() {
            super.layout()
            posterLayer.frame = bounds
            playerLayer?.frame = bounds
        }
    }
}

@MainActor
private final class FridayTourMicMonitor: ObservableObject {
    private var engine: AVAudioEngine?
    private var isRunning = false

    func start(onLevel: @escaping @MainActor (Float) -> Void) {
        guard !isRunning else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            for i in 0..<count {
                let sample = channelData[i]
                sum += sample * sample
            }
            let rms = sqrt(sum / Float(count))
            let normalized = min(1.0, max(0.08, rms * 6.5))
            DispatchQueue.main.async {
                onLevel(normalized)
            }
        }

        do {
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.isRunning = true
        } catch {
            input.removeTap(onBus: 0)
        }
    }

    func stop() {
        guard isRunning, let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        self.isRunning = false
    }
}
