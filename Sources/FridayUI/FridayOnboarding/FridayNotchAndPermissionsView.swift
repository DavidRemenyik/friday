import AppKit
import SwiftUI

private struct FridayNotchCardShell<Content: View>: View {
    let fill: Color
    let cornerRadius: CGFloat
    @ViewBuilder let content: () -> Content
    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity

    init(
        fill: Color = FridayPaperPalette.panelFill,
        cornerRadius: CGFloat = 22,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.fill = fill
        self.cornerRadius = cornerRadius
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let style = GlassStyle(rawValue: glassStyleRaw) ?? GlassSettings.defaultStyle
        content()
            .background(
                FridayGlassSurface(
                    shape: shape,
                    style: style,
                    clarity: glassClarity,
                    fallbackFill: fill,
                    fallbackBorder: Color.white.opacity(0.14),
                    fallbackBorderWidth: 1,
                    accentGlow: EyeColor.current.color,
                    accentGlowStrength: 0.10,
                    showsSpecularBorder: true
                )
            )
            .clipShape(shape)
            .shadow(color: Color.black.opacity(0.55), radius: 22, y: 10)
    }
}

public struct FridayNotchPermissionsView: View {
    @ObservedObject public var state: FridayOnboardingState

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color { state.pickedCursorColor.color }

    public var body: some View {
        VStack(spacing: 12) {
            FridayNotchCardShell(fill: .black, cornerRadius: 22) {
                Group {
                    switch state.notchCardPhase {
                    case .signedOut:
                        signedOutBlock
                    case .permissionIntro:
                        permissionIntroBlock
                    case .permissionActive:
                        permissionActiveCardBlock
                    case .readyForVideo:
                        readyForVideoBlock
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .animation(.spring(duration: 0.32, bounce: 0.16), value: state.notchCardPhase)
                .animation(.spring(duration: 0.30, bounce: 0.14), value: state.activePermissionStep)
            }
            .frame(maxWidth: 480)

            if state.showPermissionGuide && state.notchCardPhase == .permissionActive {
                PermissionGuideStripView(state: state)
                    .frame(maxWidth: 480)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var signedOutBlock: some View {
        VStack(spacing: 14) {
            FridayBrandMark(color: accent, size: 40, blinking: !state.cleanCaptureMode, glowing: true)

            VStack(spacing: 5) {
                Text("Meet Friday")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)

                Text("Sign in to get started")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.64))
            }

            Button {
                state.completeLocalSignIn()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Sign in")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private var permissionIntroBlock: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                FridayBrandMark(color: accent, size: 32, blinking: !state.cleanCaptureMode, glowing: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Need permissions to get started.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("Three quick Mac permissions so I can hear you, see your screen, and stay attached.")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                ForEach(FridayPermissionStepKind.allCases) { step in
                    HStack(spacing: 6) {
                        Image(systemName: symbolName(for: step))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(step.shortName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.84))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                            )
                    )
                }
            }

            Button {
                state.advancePermissionFlow(simulateGrant: true)
            } label: {
                HStack(spacing: 7) {
                    Text("Continue")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
    }

    private var permissionActiveCardBlock: some View {
        let current = state.activePermissionStep
        let stepNumber = (FridayPermissionStepKind.allCases.firstIndex(of: current) ?? 0) + 1

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 9) {
                FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)

                Text("Step \(stepNumber) of 3")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.62))

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    ForEach(FridayPermissionStepKind.allCases) { kind in
                        permissionChip(for: kind)
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(accent)
                        .frame(width: max(20, geo.size.width * CGFloat(stepNumber) / 3.0))
                }
            }
            .frame(height: 3)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: symbolName(for: current))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(accent.opacity(0.16))
                        )
                    Text(current.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                }

                Text(current.explanation)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.74))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 7) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(FridayPaperPalette.successGreen)
                    Text(current.privacyLine)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )
                )

                if current == .screenRecording {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(FridayPaperPalette.warmHighlight)
                            Text("Click Quit & Reopen to finish Screen Recording.")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(FridayPaperPalette.warmHighlight)
                        }
                        Text("Normal macOS handoff after the toggle flips on. Friday reopens automatically and continues.")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.64))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(FridayPaperPalette.warmHighlight.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(FridayPaperPalette.warmHighlight.opacity(0.24), lineWidth: 1)
                            )
                    )
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
            )

            HStack(spacing: 9) {
                Button {
                    state.advancePermissionFlow(simulateGrant: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(current.actionTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))

                Button {
                    openSystemSettings(for: current)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11))
                        Text("System Settings")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7.5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var readyForVideoBlock: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(FridayPaperPalette.successGreen)

            Text("All permissions are ready.")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white)

            Button {
                state.advancePermissionFlow(simulateGrant: true)
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
        }
        .padding(.vertical, 4)
    }

    private func permissionChip(for kind: FridayPermissionStepKind) -> some View {
        let granted = state.grantedPermissions.contains(kind)
        let isActive = state.activePermissionStep == kind && !granted

        return HStack(spacing: 4) {
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(FridayPaperPalette.successGreen)
            } else {
                Circle()
                    .fill(isActive ? accent : Color.white.opacity(0.24))
                    .frame(width: 5.5, height: 5.5)
            }
            Text(kind.shortName)
                .font(.system(size: 11, weight: isActive || granted ? .semibold : .medium))
                .foregroundStyle(granted ? Color.white : (isActive ? Color.white : Color.white.opacity(0.46)))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(
                    granted
                        ? FridayPaperPalette.successGreen.opacity(0.18)
                        : (isActive ? accent.opacity(0.22) : Color.white.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .circular)
                        .strokeBorder(
                            granted
                                ? FridayPaperPalette.successGreen.opacity(0.45)
                                : (isActive ? accent.opacity(0.55) : Color.white.opacity(0.08)),
                            lineWidth: 1
                        )
                )
        )
    }

    private func symbolName(for kind: FridayPermissionStepKind) -> String {
        switch kind {
        case .microphone: return "mic.fill"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .accessibility: return "figure.arms.open"
        }
    }

    private func openSystemSettings(for kind: FridayPermissionStepKind) {
        let urlString: String
        switch kind {
        case .microphone:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .accessibility:
            urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct PermissionGuideStripView: View {
    @ObservedObject var state: FridayOnboardingState
    @State private var arrowPulse = false
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false

    private var accent: Color { state.pickedCursorColor.color }
    private var step: FridayPermissionStepKind { state.activePermissionStep }
    private var isDragStep: Bool { step != .microphone }

    private var instructionText: String {
        if step == .microphone {
            return "I’m Friday — turn my toggle on above."
        }
        return "I’m Friday — drag me into the list above."
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent.opacity(arrowPulse ? 0.28 : 0.16))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                    )
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
                    .offset(y: arrowPulse ? -2.5 : 1.5)
            }
            .shadow(color: accent.opacity(arrowPulse ? 0.42 : 0.16), radius: arrowPulse ? 8 : 3)

            Text(instructionText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            draggableBrandPill
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 16, y: 8)
        .onAppear {
            if !state.cleanCaptureMode {
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    arrowPulse = true
                }
            }
        }
    }

    private var draggableBrandPill: some View {
        HStack(spacing: 7) {
            FridayBrandMark(color: accent, size: 20, blinking: !state.cleanCaptureMode, glowing: true)
            Text("Friday")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 999, style: .circular)
                        .strokeBorder(isDragging ? accent : accent.opacity(0.48), lineWidth: isDragging ? 1.5 : 1)
                )
        )
        .shadow(color: accent.opacity(isDragging ? 0.52 : 0.28), radius: isDragging ? 12 : 6, y: 2)
        .scaleEffect(isDragging ? 1.05 : 1.0)
        .offset(dragOffset)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard isDragStep else { return }
                    isDragging = true
                    dragOffset = CGSize(
                        width: max(-36, min(36, value.translation.width * 0.45)),
                        height: max(-72, min(18, value.translation.height))
                    )
                }
                .onEnded { value in
                    guard isDragStep else { return }
                    let dropped = value.translation.height < -24
                    withAnimation(.spring(duration: 0.24, bounce: 0.22)) {
                        dragOffset = .zero
                        isDragging = false
                    }
                    if dropped {
                        completeGrant()
                    }
                }
        )
        .onTapGesture {
            completeGrant()
        }
    }

    private func completeGrant() {
        if isDragStep {
            state.guideDragCompleted = true
        }
        state.advancePermissionFlow(simulateGrant: true)
    }
}

public struct FridayTourInviteView: View {
    @ObservedObject public var state: FridayOnboardingState
    @State private var isReady = false

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color { state.pickedCursorColor.color }

    public var body: some View {
        VStack(spacing: 0) {
            FridayNotchCardShell(fill: .black, cornerRadius: 22) {
                VStack(spacing: 14) {
                    HStack(spacing: 13) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent.opacity(0.14))
                                .frame(width: 50, height: 50)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(accent.opacity(0.28), lineWidth: 1)
                                )
                            FridayBrandMark(color: accent, size: 32, blinking: !state.cleanCaptureMode, glowing: true)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Friday is getting ready…")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white)

                            Text("Starting in the background")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.62))
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        if isReady {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(FridayPaperPalette.successGreen)
                            Text("Ready for your 2-minute tour")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.88))
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .tint(accent)
                            Text("Starting services…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.76))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 999, style: .circular)
                                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                            )
                    )

                    VStack(spacing: 8) {
                        Button {
                            state.startWelcomeTour()
                        } label: {
                            HStack(spacing: 7) {
                                Text("Let's start")
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))

                        Button {
                            state.showSkipWinBack = true
                        } label: {
                            Text("Skip demo")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.52))
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .frame(width: 420)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if state.cleanCaptureMode {
                isReady = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
                    withAnimation(.spring(duration: 0.32, bounce: 0.18)) {
                        isReady = true
                    }
                }
            }
        }
    }
}

private enum FridayHomeTourTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case agents = "agents"
    case skills = "Skills"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .agents: return "sparkles"
        case .skills: return "square.grid.2x2.fill"
        }
    }
}

public struct FridayHomeTourNotchView: View {
    @ObservedObject public var state: FridayOnboardingState
    @State private var selectedTab: FridayHomeTourTab = .agents
    @State private var selectedAskPreview: String?

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private static let tourBeats: [String] = [
        "Okay, check this out. So, I live in your Mac's notch. It looks like this.",
        "Friday includes Research Buddy and Shippy, plus the agents I made just for you.",
        "All of this lives up here in your Mac's notch, so hover it any time. Wherever you are on your Mac, just hold Control and Option and talk to me. Good luck!"
    ]

    private var accent: Color { state.pickedCursorColor.color }
    private var beatIndex: Int { max(0, min(Self.tourBeats.count - 1, state.homeTourBeatIndex)) }
    private var isLastBeat: Bool { beatIndex == Self.tourBeats.count - 1 }

    private var enabledSkills: [FridayHermesSkill] {
        let picked = FridayOnboardingCatalog.skills.filter { state.selectedSkillIDs.contains($0.id) }
        return picked.isEmpty ? Array(FridayOnboardingCatalog.skills.prefix(6)) : picked
    }

    public var body: some View {
        FridayNotchCardShell(fill: Color.black.opacity(0.95), cornerRadius: 22) {
            VStack(spacing: 12) {
                notchDrawerTopBar

                Group {
                    switch selectedTab {
                    case .home:
                        homeTabContent
                    case .agents:
                        agentsGridContent
                    case .skills:
                        skillsTabContent
                    }
                }
                .animation(.spring(duration: 0.26, bounce: 0.14), value: selectedTab)

                tourCaptionBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 8)
        .onAppear {
            if state.starterAgents.count <= 2 {
                state.buildStarterCastFromInterview()
            }
        }
    }

    private var notchDrawerTopBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                FridayBrandMark(color: accent, size: 22, blinking: !state.cleanCaptureMode, glowing: true)
                Text("Friday")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.white)
            }

            Spacer(minLength: 4)

            HStack(spacing: 3) {
                ForEach(FridayHomeTourTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        withAnimation(.spring(duration: 0.24, bounce: 0.16)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.58))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(active ? Color.white.opacity(0.14) : Color.clear)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                        .strokeBorder(active ? Color.white.opacity(0.18) : Color.clear, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    )
            )
        }
    }

    private var homeTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome home, \(state.signedInFirstName)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("Hover the notch anytime or hold ⌃⌥ to talk.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    shortcutKeyBadge("⌃", "Control")
                    shortcutKeyBadge("⌥", "Option")
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    )
            )

            agentsGridContent
        }
    }

    private var agentsGridContent: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(state.starterAgents) { agent in
                    starterAgentCard(agent)
                }
            }

            if let preview = selectedAskPreview {
                HStack(spacing: 7) {
                    Image(systemName: "bubble.left.and.sparkles.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(accent)
                    Text("Queued ask: “\(preview)”")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(accent.opacity(0.32), lineWidth: 1)
                        )
                )
            }
        }
    }

    private func starterAgentCard(_ agent: FridayStarterAgent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 9) {
                FridayCharacterAvatar(index: agent.characterIndex, accent: agent.accent, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(agent.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        if agent.isPersonalized {
                            Text("For you")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(agent.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule()
                                        .fill(agent.accent.opacity(0.18))
                                )
                        }
                    }

                    Text(agent.role)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(agent.accent.opacity(0.92))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            Text(agent.oneLiner)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.68))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                selectedAskPreview = agent.suggestedAsk
                state.onPlaySound?("button-appear-1.wav")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(agent.accent)
                    Text(agent.suggestedAsk)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(agent.accent.opacity(0.30), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            agent.isPersonalized ? agent.accent.opacity(0.28) : Color.white.opacity(0.09),
                            lineWidth: 1
                        )
                )
        )
    }

    private var skillsTabContent: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(enabledSkills.prefix(6)) { skill in
                HStack(spacing: 8) {
                    FridayAssetIcon(
                        assetName: skill.assetName,
                        fallbackSymbol: skill.fallbackSymbol,
                        tint: accent,
                        size: 16
                    )
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(skill.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text(skill.category)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.54))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )
                )
            }
        }
    }

    private var tourCaptionBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(accent)
                    .padding(.top, 2)

                Text(Self.tourBeats[beatIndex])
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    ForEach(0..<Self.tourBeats.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx == beatIndex ? accent : Color.white.opacity(0.22))
                            .frame(width: idx == beatIndex ? 18 : 6, height: 6)
                            .animation(.spring(duration: 0.24, bounce: 0.2), value: beatIndex)
                    }
                    Text("\(beatIndex + 1) / \(Self.tourBeats.count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.54))
                        .padding(.leading, 3)
                }

                Spacer()

                if beatIndex > 0 {
                    Button {
                        withAnimation(.spring(duration: 0.26, bounce: 0.16)) {
                            state.homeTourBeatIndex = max(0, beatIndex - 1)
                            syncTabForBeat(state.homeTourBeatIndex)
                        }
                    } label: {
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.76))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    if isLastBeat {
                        state.homeTourActive = false
                        state.advanceTutorial()
                    } else {
                        state.onPlaySound?("button-appear-1.wav")
                        withAnimation(.spring(duration: 0.28, bounce: 0.16)) {
                            state.homeTourBeatIndex = beatIndex + 1
                            syncTabForBeat(state.homeTourBeatIndex)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(isLastBeat ? "Finish Tour" : "Next Beat")
                        Image(systemName: isLastBeat ? "checkmark" : "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )
        )
    }

    private func shortcutKeyBadge(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 3) {
            Text(symbol)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(Color.white.opacity(0.88))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
        )
    }

    private func syncTabForBeat(_ beat: Int) {
        switch beat {
        case 0: selectedTab = .home
        case 1: selectedTab = .agents
        default: selectedTab = .home
        }
    }
}
