import AppKit
import Combine
import SwiftUI

private final class FridayFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
public final class FridayOnboardingCoordinator {
    public static let shared = FridayOnboardingCoordinator()

    public let state = FridayOnboardingState()
    private var window: NSWindow?
    private var stageWatch: AnyCancellable?
    private var winBackWatch: AnyCancellable?
    private var videoPoseWatch: AnyCancellable?
    private var closeObserver: NSObjectProtocol?
    private var hostingView: NSHostingView<FridayOnboardingRootView>?

    public init() {
        state.languages = FridayAssetLoader.shared.loadLanguages()
        state.onPlaySound = { name in
            if !FridayOnboardingCoordinator.shared.state.cleanCaptureMode {
                FridayAssetLoader.shared.playSound(name)
            }
        }
        state.onToggleTourMusic = { playing in
            if FridayOnboardingCoordinator.shared.state.cleanCaptureMode {
                FridayAssetLoader.shared.setTourMusicPlaying(false)
            } else {
                FridayAssetLoader.shared.setTourMusicPlaying(playing)
            }
        }
        state.onPreviewVoice = { voice in
            if !FridayOnboardingCoordinator.shared.state.cleanCaptureMode {
                FridayAssetLoader.shared.playSound(voice.previewFile, volume: 0.85)
            }
        }
    }

    public func show(initialStep: FridayJumpStep? = nil, clean: Bool = false) {
        state.cleanCaptureMode = clean
        state.showStepJumper = !clean
        if let step = initialStep {
            state.jump(to: step)
        }
        if window == nil {
            let size = preferredSize(for: state.stage, showJumper: state.showStepJumper)
            let created = FridayFloatingPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.title = "Friday"
            created.isFloatingPanel = true
            created.level = .floating
            created.isOpaque = false
            created.hasShadow = false
            created.backgroundColor = .clear
            created.isMovableByWindowBackground = true
            created.acceptsMouseMovedEvents = true
            created.isReleasedWhenClosed = false
            created.appearance = NSAppearance(named: .darkAqua)
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let root = FridayOnboardingRootView(state: state)
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            created.contentView = host
            hostingView = host
            window = created
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: created,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.cleanupResources()
                }
            }
            positionWindow(created, for: state.stage, showJumper: state.showStepJumper, animate: false)
        }
        stageWatch = state.$stage.receive(on: DispatchQueue.main).sink { [weak self] stage in
            guard let self, let win = self.window else { return }
            if stage != .introVideo {
                FridayLiveDesktopDirector.shared.reset(tearDownPanels: true)
            }
            self.positionWindow(win, for: stage, showJumper: self.state.showStepJumper, animate: !self.state.cleanCaptureMode)
        }
        winBackWatch = state.$showSkipWinBack.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, let win = self.window else { return }
            self.positionWindow(win, for: self.state.stage, showJumper: self.state.showStepJumper, animate: false)
        }
        videoPoseWatch = FridayLiveDesktopDirector.shared.$activePose.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, let win = self.window, self.state.stage == .introVideo, !self.state.cleanCaptureMode else { return }
            self.positionWindow(win, for: .introVideo, showJumper: self.state.showStepJumper, animate: true)
        }
        if !clean {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        } else {
            window?.orderFrontRegardless()
        }
    }

    public func close() {
        let win = window
        cleanupResources()
        win?.close()
    }

    private func cleanupResources() {
        FridayAssetLoader.shared.stopAllAudio()
        FridayLiveDesktopDirector.shared.reset(tearDownPanels: true)
        stageWatch?.cancel()
        stageWatch = nil
        winBackWatch?.cancel()
        winBackWatch = nil
        videoPoseWatch?.cancel()
        videoPoseWatch = nil
        if let observer = closeObserver {
            NotificationCenter.default.removeObserver(observer)
            closeObserver = nil
        }
        window?.contentView = nil
        window = nil
        hostingView = nil
    }

    public func captureCurrentWindow(to url: URL) async -> Bool {
        guard let win = window else { return false }
        win.displayIfNeeded()
        win.contentView?.layoutSubtreeIfNeeded()
        let windowID = String(win.windowNumber)
        let captured = await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", windowID, url.path]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
                      size > 1000 else { return false }
                return true
            } catch {
                return false
            }
        }.value
        if captured { return true }
        guard let view = win.contentView else { return false }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func captureAllMatrix(into directory: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        show(initialStep: .whatIsFriday, clean: true)
        var allOK = true
        for step in FridayJumpStep.screenshotMatrix {
            state.jump(to: step)
            if let win = window {
                positionWindow(win, for: state.stage, showJumper: false, animate: false)
            }
            let delayMs: UInt64 = (step == .introVideo || step == .drawToAsk) ? 650 : 320
            try? await Task.sleep(for: .milliseconds(delayMs))
            let target = directory.appendingPathComponent("\(step.rawValue).png")
            let ok = await captureCurrentWindow(to: target)
            print("FRIDAY_SHOT \(ok ? "PASS" : "FAIL") \(step.rawValue) \(target.path)")
            fflush(stdout)
            if !ok { allOK = false }
        }
        return allOK
    }

    private func preferredSize(for stage: FridayOnboardingStage, showJumper: Bool) -> NSSize {
        let apron: CGFloat = 56
        let extraH: CGFloat = showJumper ? 52 : 0
        switch stage {
        case .preSignIn(let step):
            let h: CGFloat
            switch step {
            case .whatIsFriday, .openFriday: h = 390
            case .whereFridayLives, .fridayGetsLost: h = 440
            case .whereHeardAbout, .hatched, .readyToStart: h = 500
            case .pickLanguage, .pickVoiceLanguage, .skillSelection: h = 560
            }
            return NSSize(width: 440 + apron, height: h + apron + extraH)
        case .notchPermissions:
            return NSSize(width: 480 + apron, height: 530 + apron + extraH)
        case .introVideo:
            if state.cleanCaptureMode {
                return NSSize(width: 980 + apron, height: 590 + apron)
            }
            let pose = FridayLiveDesktopDirector.shared.activePose
            let videoSize = pose.videoSize
            return NSSize(width: max(350, videoSize.width) + apron, height: videoSize.height + 132 + apron + extraH)
        case .paywallVideo:
            return NSSize(width: 980 + apron, height: 590 + apron + extraH)
        case .tourInvite:
            return NSSize(width: 420 + apron, height: 310 + apron + extraH)
        case .tutorial(let step):
            let isWide = step == .fridayReveal || step == .fridayDrive || step == .emailDraft || step == .drawToAsk
            let w: CGFloat = isWide ? 642 : 500
            let h: CGFloat = isWide ? 580 : 510
            return NSSize(width: w + apron, height: h + apron + extraH)
        case .paywallPlans:
            return NSSize(width: 880 + apron, height: 690 + apron + extraH)
        case .completed:
            return NSSize(width: 460 + apron, height: 420 + apron + extraH)
        }
    }

    private func positionWindow(_ win: NSWindow, for stage: FridayOnboardingStage, showJumper: Bool, animate: Bool) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let size = preferredSize(for: stage, showJumper: showJumper)
        let frame: NSRect
        switch stage {
        case .introVideo where !state.cleanCaptureMode:
            let pose = FridayLiveDesktopDirector.shared.activePose
            let origin = pose.panelOrigin(in: area, panelSize: size, edgeInset: 12)
            frame = NSRect(origin: origin, size: size)
        case .notchPermissions, .tourInvite:
            let originY = max(area.minY + 24, area.maxY - size.height + 16)
            frame = NSRect(x: area.midX - size.width / 2, y: originY, width: size.width, height: size.height)
        default:
            let originY = area.midY - size.height / 2
            frame = NSRect(x: area.midX - size.width / 2, y: originY, width: size.width, height: size.height)
        }
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.34
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                win.animator().setFrame(frame, display: true)
            }
        } else {
            win.setFrame(frame, display: true, animate: false)
        }
        win.backgroundColor = .clear
        win.appearance = NSAppearance(named: .darkAqua)
    }
}

public struct FridayOnboardingRootView: View {
    @ObservedObject public var state: FridayOnboardingState

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var isTutorialStage: Bool {
        if case .tutorial = state.stage { return true }
        return false
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack {
                stageContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.showSkipWinBack && !isTutorialStage {
                    Color.black.opacity(0.45)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture { state.showSkipWinBack = false }
                    FridaySkipWinBackView(state: state)
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
                if state.homeTourActive {
                    VStack {
                        FridayHomeTourNotchView(state: state)
                            .padding(.top, 8)
                        Spacer()
                    }
                    .background(Color.black.opacity(0.45).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.14), value: state.showSkipWinBack)
            .animation(.spring(duration: 0.32, bounce: 0.12), value: state.homeTourActive)

            if state.showStepJumper && !state.cleanCaptureMode {
                stepJumperBar
            }
        }
        .padding(28)
        .background(Color.clear)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var stageContent: some View {
        switch state.stage {
        case .preSignIn:
            FridayPreSignInIntroView(state: state)
        case .notchPermissions:
            FridayNotchPermissionsView(state: state)
        case .introVideo:
            FridayIntroVideoView(state: state)
        case .tourInvite:
            FridayTourInviteView(state: state)
        case .tutorial:
            FridayWelcomeTourView(state: state)
        case .paywallVideo:
            FridayPaywallVideoView(state: state)
        case .paywallPlans:
            FridayPaywallPlansView(state: state)
        case .completed:
            FridayCompletedView(state: state)
        }
    }

    private var stepJumperBar: some View {
        HStack(spacing: 8) {
            FridayBrandMark(color: state.pickedCursorColor.color, size: 15, blinking: false, glowing: false)
                .padding(.leading, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(FridayJumpStep.allCases) { step in
                        let selected = state.currentJumpStep == step
                        Button {
                            state.jump(to: step)
                        } label: {
                            Text(step.label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(selected ? state.pickedCursorColor.color : Color.white.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Button {
                state.replayFromBeginning()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(6)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Replay from A1")
            Button {
                FridayOnboardingCoordinator.shared.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(6)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Close")
            .padding(.trailing, 6)
        }
        .frame(height: 36)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.88))
                .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        )
        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
    }
}
