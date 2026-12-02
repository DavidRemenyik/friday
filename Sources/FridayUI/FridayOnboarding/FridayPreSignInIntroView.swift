import AppKit
import SwiftUI

public struct FridayPreSignInIntroView: View {
    @ObservedObject public var state: FridayOnboardingState

    @State private var previousStepIndex = 0
    @State private var movingForward = true

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var currentStep: FridayPreSignInStep {
        if case .preSignIn(let step) = state.stage {
            return step
        }
        return .whatIsFriday
    }

    private var accentColor: Color {
        state.pickedCursorColor.color
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22, accentGlow: accentColor) {
            OnboardingIntroLayout(
                showBack: currentStep != .whatIsFriday,
                onBack: {
                    withAnimation(.spring(duration: 0.3, bounce: 0.12)) {
                        state.backPreSignIn()
                    }
                }
            ) {
                ZStack {
                    stepContent(for: currentStep)
                        .id(currentStep)
                        .transition(stepTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 440)
        .frame(maxHeight: .infinity)
        .onAppear {
            state.languages = FridayAssetLoader.shared.loadLanguages()
            previousStepIndex = currentStep.index
        }
        .onChange(of: currentStep) { _, newStep in
            movingForward = newStep.index >= previousStepIndex
            previousStepIndex = newStep.index
        }
        .sheet(isPresented: $state.showGoogleWarningHelper) {
            HelperImagePreviewSheet(
                title: "Google Unverified App Notice",
                subtitle: "If Google shows a verification warning during early access, choose Advanced and continue to Friday.",
                imageName: "onboarding-google-unverified-warning",
                fallbackSymbol: "exclamationmark.shield.fill",
                accent: accentColor
            )
        }
        .sheet(isPresented: $state.showKeychainHelper) {
            HelperImagePreviewSheet(
                title: "macOS Keychain Access",
                subtitle: "Choose Always Allow so macOS remembers your Friday session across restarts.",
                imageName: "onboarding-keychain-allow-prompt",
                fallbackSymbol: "key.fill",
                accent: accentColor
            )
        }
    }

    private var stepTransition: AnyTransition {
        let insertionEdge: Edge = movingForward ? .trailing : .leading
        let removalEdge: Edge = movingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private func stepContent(for step: FridayPreSignInStep) -> some View {
        switch step {
        case .whatIsFriday:
            WhatIsFridayStepView(state: state, onContinue: advanceWithSpring)
        case .whereFridayLives:
            WhereFridayLivesStepView(state: state, onContinue: advanceWithSpring)
        case .fridayGetsLost:
            FridayGetsLostStepView(state: state, onChooseDock: { addToDock in
                state.addedToDock = addToDock
                advanceWithSpring()
            })
        case .whereHeardAbout:
            WhereHeardAboutStepView(state: state, onContinue: advanceWithSpring)
        case .pickLanguage:
            PickLanguageStepView(state: state, onContinue: advanceWithSpring)
        case .pickVoiceLanguage:
            PickVoiceLanguageStepView(state: state, onContinue: advanceWithSpring)
        case .openFriday:
            OpenFridayColorStepView(state: state, onContinue: advanceWithSpring)
        case .hatched:
            HatchedAndVoiceStepView(state: state, onContinue: advanceWithSpring)
        case .skillSelection:
            SkillSelectionStepView(state: state, onContinue: advanceWithSpring)
        case .readyToStart:
            ReadyToStartStepView(state: state)
        }
    }

    private func advanceWithSpring() {
        withAnimation(.spring(duration: 0.32, bounce: 0.14)) {
            state.advancePreSignIn()
        }
    }
}

private struct OnboardingIntroLayout<Content: View>: View {
    let showBack: Bool
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if showBack {
                HStack {
                    Button(action: onBack) {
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
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 8)
            }

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct IntroHeaderBlock: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.62))
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WhatIsFridayStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    @State private var floating = false
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)

            FridayBrandMark(color: EyeColor.mint.color, size: 62, blinking: !state.cleanCaptureMode, glowing: true)
                .offset(y: floating && !state.cleanCaptureMode ? -4 : 0)
                .scaleEffect(appeared ? 1.0 : 0.9)
                .opacity(appeared ? 1.0 : 0)
                .padding(.bottom, 22)

            VStack(spacing: 8) {
                Text("Welcome to Friday.")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text("A tiny AI buddy that lives on your Mac.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Sees your screen, talks back, runs your apps.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 24)

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
        .onAppear {
            if state.cleanCaptureMode {
                appeared = true
            } else {
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                    appeared = true
                }
                withAnimation(.easeInOut(duration: 2.3).repeatForever(autoreverses: true)) {
                    floating = true
                }
            }
        }
    }
}

private struct WhereFridayLivesStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "I live in your notch now.",
                subtitle: "Try it out! Hover your Mac's notch up top and you'll see me in my new home."
            )

            Spacer(minLength: 14)

            IntroNotchHoverDemo(state: state)

            Spacer(minLength: 16)

            Button("Give me a home", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
    }
}

private struct IntroNotchHoverDemo: View {
    @ObservedObject var state: FridayOnboardingState

    @State private var isHoveringNotch = false
    @State private var isPinnedOpen = false
    @State private var autoExpanded = false
    @State private var cursorAtNotch = false

    private var isExpanded: Bool {
        state.cleanCaptureMode || isHoveringNotch || isPinnedOpen || autoExpanded
    }

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.11, green: 0.12, blue: 0.16),
                            Color(red: 0.055, green: 0.060, blue: 0.082)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Finder")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("File")
                                .font(.system(size: 9.5, weight: .regular))
                            Spacer()
                            Image(systemName: "wifi")
                                .font(.system(size: 9, weight: .semibold))
                            Text("9:41")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.5))
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(Color.black.opacity(0.32))

                        Spacer()

                        HStack(spacing: 10) {
                            mockWindowCard(width: 118, lines: 3)
                            mockWindowCard(width: 152, lines: 4)
                        }
                        .padding(.bottom, 16)
                        .opacity(isExpanded ? 0.45 : 0.72)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )

            notchPill
                .padding(.top, 6)
                .onHover { hovering in
                    withAnimation(.spring(duration: 0.34, bounce: 0.22)) {
                        isHoveringNotch = hovering
                    }
                    if hovering && !state.hoveredNotchDemo {
                        state.hoveredNotchDemo = true
                        state.onPlaySound?("gel-pop-1.wav")
                    }
                }
                .onTapGesture {
                    withAnimation(.spring(duration: 0.34, bounce: 0.22)) {
                        isPinnedOpen.toggle()
                    }
                    if !state.hoveredNotchDemo {
                        state.hoveredNotchDemo = true
                    }
                    state.onPlaySound?("gel-pop-1.wav")
                }

            Image(systemName: "cursorarrow")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.white)
                .shadow(color: Color.black.opacity(0.75), radius: 5, y: 2)
                .offset(
                    x: (state.cleanCaptureMode || cursorAtNotch) ? 58 : 114,
                    y: (state.cleanCaptureMode || cursorAtNotch) ? 46 : 124
                )
                .allowsHitTesting(false)
        }
        .frame(height: 186)
        .task {
            guard !state.cleanCaptureMode else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 0.9)) {
                    cursorAtNotch = true
                }
                try? await Task.sleep(for: .milliseconds(780))
                if Task.isCancelled { break }
                withAnimation(.spring(duration: 0.34, bounce: 0.22)) {
                    autoExpanded = true
                }
                try? await Task.sleep(for: .milliseconds(1600))
                if Task.isCancelled { break }
                withAnimation(.easeInOut(duration: 0.7)) {
                    autoExpanded = false
                    cursorAtNotch = false
                }
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
    }

    private var notchPill: some View {
        ZStack {
            RoundedRectangle(cornerRadius: isExpanded ? 22 : 12, style: .continuous)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: isExpanded ? 22 : 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.115), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.6), radius: isExpanded ? 14 : 6, y: isExpanded ? 6 : 2)

            if isExpanded {
                HStack(spacing: 8) {
                    FridayBrandMark(color: state.pickedCursorColor.color, size: 17, blinking: true, glowing: true)
                    Text("Friday")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.88))
                    Spacer(minLength: 0)
                    Circle()
                        .fill(FridayPaperPalette.successGreen)
                        .frame(width: 6, height: 6)
                }
                .padding(.horizontal, 12)
                .frame(width: 160, height: 30)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white, Color.white.opacity(0.92)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(state.pickedCursorColor.color.opacity(0.32), lineWidth: 1)
                        )
                )
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 5, height: 5)
                    FridayBrandMark(color: .white.opacity(0.75), size: 12, blinking: false, glowing: false)
                }
                .transition(.opacity)
            }
        }
        .frame(width: isExpanded ? 176 : 108, height: isExpanded ? 58 : 24)
        .contentShape(Rectangle())
    }

    private func mockWindowCard(width: CGFloat, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Circle().fill(Color.white.opacity(0.22)).frame(width: 5, height: 5)
                Circle().fill(Color.white.opacity(0.16)).frame(width: 5, height: 5)
                Circle().fill(Color.white.opacity(0.12)).frame(width: 5, height: 5)
                Spacer()
            }
            ForEach(0..<lines, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(idx == 0 ? 0.14 : 0.08))
                    .frame(width: width * (idx == lines - 1 ? 0.5 : 0.78), height: 5)
            }
        }
        .padding(8)
        .frame(width: width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
                )
        )
    }
}

private struct FridayGetsLostStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onChooseDock: (Bool) -> Void

    private let crowdedSymbols: [String] = [
        "icloud",
        "speaker.wave.2.fill",
        "bolt.fill",
        "wifi",
        "battery.75percent",
        "magnifyingglass",
        "switch.2"
    ]

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Sometimes Friday gets lost",
                subtitle: "If you have too many things in the menubar, you won't see Friday. You can add it to your Dock if your menubar is too crowded."
            )

            Spacer(minLength: 14)

            VStack(spacing: 12) {
                menubarMock(crowded: true)
                dockPreviewCard
            }

            Spacer(minLength: 16)

            VStack(spacing: 8) {
                Button {
                    onChooseDock(true)
                } label: {
                    Text("Add it to your Dock")
                        .frame(width: 224)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                Button {
                    onChooseDock(false)
                } label: {
                    Text("All good, keep menubar")
                        .frame(width: 224)
                }
                .buttonStyle(FridaySecondaryButtonStyle())
            }
        }
    }

    private func menubarMock(crowded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Crowded menubar")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text("Hidden behind notch")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            HStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Finder")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.75))

                Spacer(minLength: 8)

                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            state.pickedCursorColor.color.opacity(crowded ? 0.65 : 0.9),
                            style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])
                        )
                        .frame(width: 20, height: 18)

                    FridayBrandMark(
                        color: .white.opacity(crowded ? 0.34 : 0.95),
                        size: 11,
                        blinking: false,
                        glowing: false
                    )
                }
                .padding(.trailing, 7)

                HStack(spacing: 9) {
                    ForEach(crowdedSymbols, id: \.self) { symbol in
                        Image(systemName: symbol)
                            .font(.system(size: symbol == "battery.75percent" ? 13 : 11.5, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
            )
        }
    }

    private var dockPreviewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("macOS Dock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text("Always visible")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(FridayPaperPalette.successGreen)
            }

            HStack(spacing: 10) {
                dockTile(symbol: "face.smiling", tint: Color(red: 0.22, green: 0.56, blue: 0.98))
                dockTile(symbol: "safari.fill", tint: Color(red: 0.18, green: 0.66, blue: 0.98))
                dockTile(symbol: "message.fill", tint: Color(red: 0.22, green: 0.80, blue: 0.42))
                dockTile(symbol: "note.text", tint: Color(red: 0.96, green: 0.74, blue: 0.20))

                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 28)

                VStack(spacing: 3) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.black.opacity(0.92))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(state.pickedCursorColor.color.opacity(0.85), lineWidth: 1.4)
                            )
                            .shadow(color: state.pickedCursorColor.color.opacity(0.38), radius: 8, y: 2)

                        FridayBrandMark(color: .white, size: 20, blinking: false, glowing: true)
                    }
                    .frame(width: 38, height: 38)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 3.5, height: 3.5)
                }

                dockTile(symbol: "terminal.fill", tint: Color.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                    )
            )
        }
    }

    private func dockTile(symbol: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            Color.clear
                .frame(width: 3.5, height: 3.5)
        }
    }
}

private struct WhereHeardAboutStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Where'd you hear about us? (optional)",
                subtitle: "We're a tiny team, and knowing where you heard about us helps a ton."
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FridayFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(FridayDiscoveryChannel.allCases) { channel in
                            channelChip(channel)
                        }
                    }

                    if state.pickedDiscoveryChannel == .other {
                        TextField("Where did you find us?", text: $state.otherDiscoveryDetail)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(state.pickedCursorColor.color.opacity(0.55), lineWidth: 1)
                                    )
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.vertical, 14)
            }
            .scrollIndicators(.automatic)

            HStack(spacing: 10) {
                Button("Skip") {
                    state.pickedDiscoveryChannel = nil
                    state.otherDiscoveryDetail = ""
                    onContinue()
                }
                .buttonStyle(FridaySecondaryButtonStyle())

                Button("Continue", action: onContinue)
                    .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
            }
            .padding(.top, 10)
        }
    }

    private func channelChip(_ channel: FridayDiscoveryChannel) -> some View {
        let isSelected = state.pickedDiscoveryChannel == channel
        return Button {
            withAnimation(.spring(duration: 0.22, bounce: 0.18)) {
                state.pickedDiscoveryChannel = isSelected ? nil : channel
            }
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            HStack(spacing: 7) {
                FridayAssetIcon(
                    assetName: channel.assetName,
                    fallbackSymbol: channel.fallbackSymbol,
                    tint: .white,
                    size: 15
                )
                Text(channel.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Color.white)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.22) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.12),
                                lineWidth: isSelected ? 1 : 0.5
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

private struct PickLanguageStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Choose your language",
                subtitle: "You can change this later in Settings."
            )
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(state.languages) { lang in
                        languageRow(lang)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.automatic)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 14)
        }
        .onAppear {
            state.languages = FridayAssetLoader.shared.loadLanguages()
        }
    }

    private func languageRow(_ lang: FridayAppLanguage) -> some View {
        let isSelected = state.pickedAppLanguageCode == lang.code
        return Button {
            withAnimation(.spring(duration: 0.2, bounce: 0.14)) {
                state.pickedAppLanguageCode = lang.code
            }
            UserDefaults.standard.set(lang.code, forKey: "appLanguage")
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            HStack(spacing: 8) {
                Text(lang.native)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                if lang.native != lang.english {
                    Text(lang.english)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }

                if lang.rtl {
                    Text("RTL")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                        )
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color.opacity(0.75) : Color.white.opacity(0.09),
                                lineWidth: isSelected ? 1 : 0.6
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

private struct PickVoiceLanguageStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private var filteredLanguages: [FridayAppLanguage] {
        let query = state.voiceLanguageSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return state.languages }
        return state.languages.filter {
            $0.native.lowercased().contains(query)
                || $0.english.lowercased().contains(query)
                || $0.code.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Choose the language you speak in",
                subtitle: "This is the language you speak in day-to-day."
            )
            .padding(.bottom, 12)

            VStack(spacing: 8) {
                autoOptionCard

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))

                    TextField("Search languages...", text: $state.voiceLanguageSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.white)

                    if !state.voiceLanguageSearch.isEmpty {
                        Button {
                            state.voiceLanguageSearch = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
                        )
                )
            }
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 6) {
                    if filteredLanguages.isEmpty {
                        VStack(spacing: 8) {
                            Text("No matching languages")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.55))
                            Button("Clear search") {
                                state.voiceLanguageSearch = ""
                            }
                            .buttonStyle(FridaySecondaryButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(filteredLanguages) { lang in
                            voiceLanguageRow(lang)
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.automatic)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 12)
        }
    }

    private var autoOptionCard: some View {
        let isSelected = state.pickedVoiceLanguageCode == "auto"
        return Button {
            withAnimation(.spring(duration: 0.2, bounce: 0.14)) {
                state.pickedVoiceLanguageCode = "auto"
            }
            UserDefaults.standard.set("auto", forKey: "voiceLanguage")
            NotificationCenter.default.post(name: Notification.Name("FridayWakeChanged"), object: nil)
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(state.pickedCursorColor.color.opacity(0.2))
                        .frame(width: 30, height: 30)
                    Image(systemName: "waveform.and.mic")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Any language you speak")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("Auto-detects as you switch between languages")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.18) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.14),
                                lineWidth: isSelected ? 1.1 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func voiceLanguageRow(_ lang: FridayAppLanguage) -> some View {
        let isSelected = state.pickedVoiceLanguageCode == lang.code
        return Button {
            withAnimation(.spring(duration: 0.2, bounce: 0.14)) {
                state.pickedVoiceLanguageCode = lang.code
            }
            UserDefaults.standard.set(lang.code, forKey: "voiceLanguage")
            NotificationCenter.default.post(name: Notification.Name("FridayWakeChanged"), object: nil)
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            HStack(spacing: 8) {
                Text(lang.native)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                if lang.native != lang.english {
                    Text(lang.english)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }

                if lang.rtl {
                    Text("RTL")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                        )
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color.opacity(0.75) : Color.white.opacity(0.09),
                                lineWidth: isSelected ? 1 : 0.6
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

private struct OpenFridayColorStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    @State private var bounceScale: CGFloat = 1.0

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "Pick a color",
                subtitle: "Click one to bring me to life. Choose wisely."
            )

            Spacer(minLength: 14)

            FridayBrandMark(color: state.pickedCursorColor.color, size: 64, glowing: true)
                .scaleEffect(bounceScale)

            Spacer(minLength: 16)

            colorPickerRow

            Spacer(minLength: 18)

            Button("Bring me to life", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .white))
        }
    }

    private var colorPickerRow: some View {
        HStack(spacing: 22) {
            ForEach(FridayCursorColorChoice.allCases) { choice in
                let isSelected = state.pickedCursorColor == choice
                Button {
                    withAnimation(.spring(duration: 0.28, bounce: 0.42)) {
                        state.pickedCursorColor = choice
                        UserDefaults.standard.set(choice.eyeColor.rawValue, forKey: FaceSettings.colorKey)
                        bounceScale = 1.12
                    }
                    state.onPlaySound?("gel-pop-1.wav")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                        withAnimation(.spring(duration: 0.32, bounce: 0.35)) {
                            bounceScale = 1.0
                        }
                    }
                } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .strokeBorder(isSelected ? Color.white.opacity(0.9) : Color.clear, lineWidth: 2)
                                .frame(width: 48, height: 48)

                            Circle()
                                .fill(choice.color)
                                .frame(width: 38, height: 38)
                                .overlay(
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.36), Color.clear],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5)
                                )
                                .shadow(color: choice.color.opacity(isSelected ? 0.65 : 0.4), radius: 10, y: 5)
                                .scaleEffect(isSelected ? 1.06 : 1.0)
                        }

                        Text(choice.title)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.55))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct HatchedAndVoiceStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private var voices: [FridayVoiceOption] {
        FridayOnboardingCatalog.voices
    }

    private var selectedIndex: Int {
        voices.firstIndex(where: { $0.id == state.pickedVoiceID }) ?? 0
    }

    private var selectedVoice: FridayVoiceOption {
        voices[selectedIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                FridayBrandMark(
                    color: state.pickedCursorColor.color,
                    size: 46,
                    asCursor: state.hatchCompleted,
                    glowing: true
                )
                .scaleEffect(state.isHatchFlying ? 1.14 : 1.0)
                .rotationEffect(.degrees(state.isHatchFlying ? -10 : 0))
                .animation(.spring(duration: 0.4, bounce: 0.34), value: state.hatchCompleted)
                .animation(.spring(duration: 0.32, bounce: 0.28), value: state.isHatchFlying)

                HStack {
                    Spacer()
                    Button {
                        state.triggerHatchAnimation()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Replay")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 50)
            .padding(.bottom, 8)

            IntroHeaderBlock(
                title: "Each step is a different Friday voice.",
                subtitle: "Drag to discover voices, or use arrow keys to move between voices."
            )
            .padding(.bottom, 12)

            variantSegmentedToggle
                .padding(.bottom, 12)

            if state.voicePickerVariant == .slider {
                sliderVoiceView
            } else {
                checklistVoiceView
            }

            Spacer(minLength: 10)

            Button("Power me up", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .white))
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            stepVoice(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepVoice(by: 1)
            return .handled
        }
    }

    private var variantSegmentedToggle: some View {
        HStack(spacing: 3) {
            ForEach(FridayVoicePickerVariant.allCases) { variant in
                let active = state.voicePickerVariant == variant
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.14)) {
                        state.voicePickerVariant = variant
                    }
                } label: {
                    Text(variant == .slider ? "Slider" : "Checklist")
                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.black : Color.white.opacity(0.68))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(active ? Color.white : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.08))
        )
    }

    private var sliderVoiceView: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                GeometryReader { geo in
                    let inset: CGFloat = 12
                    let usableWidth = max(1, geo.size.width - inset * 2)
                    let count = max(2, voices.count)
                    let stepSpacing = usableWidth / CGFloat(count - 1)
                    let thumbX = inset + CGFloat(selectedIndex) * stepSpacing

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 5)
                            .padding(.horizontal, inset)

                        Capsule()
                            .fill(state.pickedCursorColor.color)
                            .frame(width: max(5, thumbX - inset), height: 5)
                            .padding(.leading, inset)
                            .shadow(color: state.pickedCursorColor.color.opacity(0.55), radius: 6)

                        ForEach(Array(voices.enumerated()), id: \.element.id) { idx, voice in
                            let x = inset + CGFloat(idx) * stepSpacing
                            let isActive = idx == selectedIndex
                            Button {
                                selectVoice(voice)
                            } label: {
                                Circle()
                                    .fill(idx <= selectedIndex ? state.pickedCursorColor.color : Color.white.opacity(0.22))
                                    .frame(width: isActive ? 14 : 9, height: isActive ? 14 : 9)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                idx <= selectedIndex ? Color.white.opacity(0.9) : Color.white.opacity(0.18),
                                                lineWidth: 1.2
                                            )
                                    )
                                    .shadow(
                                        color: idx <= selectedIndex ? state.pickedCursorColor.color.opacity(0.65) : .clear,
                                        radius: isActive ? 7 : 3
                                    )
                            }
                            .buttonStyle(.plain)
                            .position(x: x, y: 18)
                        }

                        Circle()
                            .fill(state.pickedCursorColor.color)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: 2)
                            )
                            .shadow(color: state.pickedCursorColor.color.opacity(0.65), radius: 8)
                            .position(x: thumbX, y: 18)
                            .allowsHitTesting(false)
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let clampedX = min(max(value.location.x - inset, 0), usableWidth)
                                let rawIdx = Int(round(clampedX / stepSpacing))
                                let boundedIdx = min(max(rawIdx, 0), voices.count - 1)
                                if boundedIdx != selectedIndex {
                                    selectVoice(voices[boundedIdx])
                                }
                            }
                    )
                }
                .frame(height: 36)

                HStack(spacing: 0) {
                    ForEach(Array(voices.enumerated()), id: \.element.id) { idx, voice in
                        Button {
                            selectVoice(voice)
                        } label: {
                            Text(String(voice.name.prefix(3)))
                                .font(.system(size: 9.5, weight: idx == selectedIndex ? .semibold : .regular))
                                .foregroundStyle(idx == selectedIndex ? Color.white : Color.white.opacity(0.4))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(selectedVoice.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)

                        Text(selectedVoice.trait)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(state.pickedCursorColor.color.opacity(0.28))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 999, style: .circular)
                                            .strokeBorder(state.pickedCursorColor.color.opacity(0.5), lineWidth: 0.6)
                                    )
                            )
                    }

                    Text(selectedVoice.blurb)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button {
                    state.onPreviewVoice?(selectedVoice)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Preview")
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: state.pickedCursorColor.color, foreground: .white, compact: true))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(state.pickedCursorColor.color.opacity(0.32), lineWidth: 1)
                    )
            )
        }
    }

    private var checklistVoiceView: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(voices) { voice in
                    let isSelected = voice.id == state.pickedVoiceID
                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.24))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(voice.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                Text(voice.trait)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.62))
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule()
                                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.28) : Color.white.opacity(0.08))
                                    )
                            }
                            Text(voice.blurb)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.52))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button {
                            selectVoice(voice)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.75))
                                .frame(width: 24, height: 24)
                                .background(
                                    Circle()
                                        .fill(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.09))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? state.pickedCursorColor.color.opacity(0.75) : Color.white.opacity(0.09),
                                        lineWidth: isSelected ? 1 : 0.6
                                    )
                            )
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectVoice(voice)
                    }
                }
            }
        }
        .frame(height: 170)
        .scrollIndicators(.automatic)
    }

    private func selectVoice(_ voice: FridayVoiceOption) {
        withAnimation(.spring(duration: 0.22, bounce: 0.16)) {
            state.pickedVoiceID = voice.id
        }
        UserDefaults.standard.set(voice.id, forKey: "voice")
        state.onPreviewVoice?(voice)
    }

    private func stepVoice(by delta: Int) {
        let nextIndex = min(max(selectedIndex + delta, 0), voices.count - 1)
        guard nextIndex != selectedIndex else { return }
        selectVoice(voices[nextIndex])
    }
}

private struct SkillSelectionStepView: View {
    @ObservedObject var state: FridayOnboardingState
    let onContinue: () -> Void

    private let categories = ["Productivity", "Developer", "Creative", "Communication", "Media"]

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            IntroHeaderBlock(
                title: "What should Friday be good at?",
                subtitle: "We've pre-selected good first choices. Add more if you need custom Friday skills."
            )

            HStack(spacing: 6) {
                Circle()
                    .fill(state.pickedCursorColor.color)
                    .frame(width: 6, height: 6)
                Text("\(state.selectedSkillIDs.subtracting(state.unavailableSkillIDs).count) of \(FridayOnboardingCatalog.skills.count) selected")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                    )
            )
            .padding(.top, 10)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(categories, id: \.self) { category in
                        let items = FridayOnboardingCatalog.skills.filter { $0.category == category }
                        let activeInCategory = items.filter { state.selectedSkillIDs.contains($0.id) && !state.unavailableSkillIDs.contains($0.id) }.count

                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(category.uppercased())
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .tracking(0.7)
                                    .foregroundStyle(Color.white.opacity(0.42))
                                Spacer()
                                Text("\(activeInCategory)/\(items.count)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.42))
                            }

                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(items) { skill in
                                    skillCard(skill)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.automatic)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Button("Continue", action: onContinue)
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
                .padding(.top, 12)
        }
    }

    private func skillCard(_ skill: FridayHermesSkill) -> some View {
        let isUnavailable = state.unavailableSkillIDs.contains(skill.id)
        let isSelected = !isUnavailable && state.selectedSkillIDs.contains(skill.id)
        return Button {
            guard !isUnavailable else { return }
            withAnimation(.spring(duration: 0.2, bounce: 0.16)) {
                if isSelected {
                    state.selectedSkillIDs.remove(skill.id)
                } else {
                    state.selectedSkillIDs.insert(skill.id)
                }
            }
            state.onPlaySound?("gel-pop-1.wav")
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? state.pickedCursorColor.color.opacity(0.22) : Color.white.opacity(0.08))
                            .frame(width: 22, height: 22)
                        FridayAssetIcon(
                            assetName: skill.assetName,
                            fallbackSymbol: skill.fallbackSymbol,
                            tint: .white,
                            size: 13.5
                        )
                    }

                    Text(skill.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    Spacer(minLength: 2)

                    if isUnavailable {
                        Text("not available yet")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .lineLimit(1)
                    } else {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.22))
                    }
                }

                Text(skill.subtitle)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.54))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? state.pickedCursorColor.color.opacity(0.16) : Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? state.pickedCursorColor.color : Color.white.opacity(0.14),
                                lineWidth: isSelected ? 1.1 : 0.7
                            )
                    )
            )
            .opacity(isUnavailable ? 0.48 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isUnavailable)
    }
}

private struct ReadyToStartStepView: View {
    @ObservedObject var state: FridayOnboardingState

    private var selectedVoiceName: String {
        FridayOnboardingCatalog.voices.first(where: { $0.id == state.pickedVoiceID })?.name ?? "Aoede"
    }

    private var selectedLanguageName: String {
        state.languages.first(where: { $0.code == state.pickedAppLanguageCode })?.native ?? "English"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)

            FridayBrandMark(color: state.pickedCursorColor.color, size: 48, asCursor: true, glowing: true)
                .padding(.bottom, 14)

            IntroHeaderBlock(
                title: "Ready to start",
                subtitle: "Next up, sign up to make sure we don't lose your setup."
            )

            summaryPillsGrid
                .padding(.top, 16)

            if let error = state.signInError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.48, blue: 0.48))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.red.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.red.opacity(0.32), lineWidth: 0.8)
                            )
                    )
                    .padding(.top, 10)
            }

            Spacer(minLength: 16)

            VStack(spacing: 9) {
                Button {
                    state.completeLocalSignIn()
                } label: {
                    HStack(spacing: 8) {
                        FridayAssetIcon(
                            assetName: "google-logo",
                            fallbackSymbol: "g.circle.fill",
                            tint: .black,
                            size: 15
                        )
                        Text("Sign in with Google")
                    }
                    .frame(width: 224)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                Button {
                    state.completeLocalSignIn()
                } label: {
                    Text("Start Fridaying")
                        .frame(width: 224)
                }
                .buttonStyle(FridaySecondaryButtonStyle())
            }

            HStack(spacing: 10) {
                helperLink(title: "Google warning guide", symbol: "exclamationmark.shield") {
                    state.showGoogleWarningHelper = true
                }

                helperLink(title: "Keychain prompt guide", symbol: "key") {
                    state.showKeychainHelper = true
                }
            }
            .padding(.top, 14)
        }
    }

    private var summaryPillsGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                summaryPill(label: "Color", value: state.pickedCursorColor.title) {
                    Circle()
                        .fill(state.pickedCursorColor.color)
                        .frame(width: 10, height: 10)
                        .shadow(color: state.pickedCursorColor.color.opacity(0.6), radius: 4)
                }

                summaryPill(label: "Voice", value: selectedVoiceName) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }

            HStack(spacing: 8) {
                summaryPill(label: "Language", value: selectedLanguageName) {
                    Image(systemName: "globe")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }

                summaryPill(label: "Skills", value: "\(state.selectedSkillIDs.count) active") {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                }
            }
        }
    }

    private func summaryPill<Icon: View>(label: String, value: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 8) {
            icon()
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(Color.white.opacity(0.08))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
                )
        )
    }

    private func helperLink(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

private struct HelperImagePreviewSheet: View {
    let title: String
    let subtitle: String
    let imageName: String
    let fallbackSymbol: String
    let accent: Color

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FridayDarkPanelSurface(cornerRadius: 20) {
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.white)
                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(FridaySecondaryButtonStyle())
                }

                if let nsImage = FridayAssetLoader.shared.image(named: imageName) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 420, maxHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                        )
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: fallbackSymbol)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(imageName)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.5))
                        Text("Preview asset appears here when Friday resources are available.")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 190)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
                            )
                    )
                }
            }
            .padding(22)
        }
        .frame(width: 460)
        .padding(8)
        .background(Color.clear)
    }
}

private struct FridayFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 392
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            totalWidth = max(totalWidth, currentX + size.width)
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(width: min(maxWidth, totalWidth), height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
