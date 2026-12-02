import AppKit
import SwiftUI

private final class FridayPassiveDesktopPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class FridayLiveDesktopDirector: ObservableObject {
    public static let shared = FridayLiveDesktopDirector()

    @Published public var activePose: FridayVideoCornerPose = .heroCenter
    @Published public var firedCueIDs: Set<String> = []
    @Published public var lastCueDebugLabel: String?
    @Published public var notchPrefillText: String?
    @Published public var notchStatusLine: String?
    @Published public var isShowingNotchDock = false
    @Published public var pointerVisible = false
    @Published public var pointerNormalizedPoint = CGPoint(x: 0.56, y: 0.42)
    @Published public var pointerTargetLabel = ""
    @Published public var pointerCallout = ""
    @Published public var liveJobs: [FridayLiveAgentJob] = []
    @Published public var lastOpenedURL: String?
    @Published public var allowLiveBrowserOpens = true
    @Published public var cursorScreenPoint: CGPoint = CGPoint(x: 420, y: 260)

    public var onGlidePointer: ((CGPoint) -> Void)?
    public var onResolveScreenTarget: (() -> CGPoint?)?
    public var onDrawInk: ((String, String, CGPoint) -> Void)?
    public var onWriterType: ((String, String) -> Void)?
    public var onTodayAction: ((String) -> Void)?
    public var cueExecutor: ((FridayVideoDemoCue, FridayOnboardingState) -> Void)?
    public var activeCues: [FridayVideoDemoCue] = FridayIntroVideoSchedule.cues

    private var notchPanel: NSPanel?
    private var cursorPanel: NSPanel?
    private var edgeStackPanel: NSPanel?
    private var stepTasks: [Task<Void, Never>] = []
    private var activeAccent: Color = FridayCursorColorChoice.blue.color
    private var activeAccentHex: String = FridayCursorColorChoice.blue.hex
    private var openedInk = false
    private var openedIsland = false
    private var openedToday = false

    public func configure(accent: FridayCursorColorChoice) {
        activeAccent = accent.color
        activeAccentHex = accent.hex
    }

    public func reset(tearDownPanels: Bool = true) {
        for task in stepTasks { task.cancel() }
        stepTasks.removeAll()
        activePose = .heroCenter
        firedCueIDs.removeAll()
        lastCueDebugLabel = nil
        notchPrefillText = nil
        notchStatusLine = nil
        isShowingNotchDock = false
        pointerVisible = false
        pointerTargetLabel = ""
        pointerCallout = ""
        liveJobs = []
        lastOpenedURL = nil
        if tearDownPanels {
            teardownFloatingPanels()
        }
    }

    public func teardownFloatingPanels() {
        for task in stepTasks { task.cancel() }
        stepTasks.removeAll()
        notchPanel?.close()
        notchPanel = nil
        cursorPanel?.close()
        cursorPanel = nil
        edgeStackPanel?.close()
        edgeStackPanel = nil
        if openedInk {
            openedInk = false
            InkOverlay.shared.dismiss()
        }
        if openedIsland {
            openedIsland = false
            IslandController.shared.setForcedCompose(false)
        }
        if openedToday {
            openedToday = false
            TodayPanelController.shared.hide()
        }
    }

    public func resolvedScreenBounds() -> CGRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let topMaxY = NSScreen.screens.first?.frame.maxY ?? visible.maxY
        return CGRect(x: visible.minX, y: topMaxY - visible.maxY, width: visible.width, height: visible.height)
    }

    public func clampedCursorPoint(_ proposed: CGPoint) -> CGPoint {
        let bounds = resolvedScreenBounds()
        let film = FridayIntroVideoSchedule.floatingFilmSize
        let offset = FridayIntroVideoSchedule.filmCursorOffset
        let margin: CGFloat = 16
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - film.width - offset.x - margin)
        let minY = bounds.minY + margin
        let maxY = max(minY, bounds.maxY - film.height - offset.y - margin)
        return CGPoint(
            x: min(max(proposed.x, minX), maxX),
            y: min(max(proposed.y, minY), maxY)
        )
    }

    public func cursorPoint(for pose: FridayVideoCornerPose) -> CGPoint {
        let bounds = resolvedScreenBounds()
        let normalized: CGPoint
        switch pose {
        case .heroCenter: normalized = CGPoint(x: 0.38, y: 0.36)
        case .bottomRight: normalized = CGPoint(x: 0.68, y: 0.64)
        case .bottomLeft: normalized = CGPoint(x: 0.14, y: 0.64)
        case .topLeft: normalized = CGPoint(x: 0.14, y: 0.18)
        case .topRight: normalized = CGPoint(x: 0.68, y: 0.18)
        }
        return clampedCursorPoint(CGPoint(
            x: bounds.minX + bounds.width * normalized.x,
            y: bounds.minY + bounds.height * normalized.y
        ))
    }

    public func syncToPlaybackTime(
        _ seconds: Double,
        state: FridayOnboardingState,
        liveDesktopPanels: Bool,
        replayingPastCues: Bool = false
    ) {
        configure(accent: state.pickedCursorColor)
        let schedule = liveDesktopPanels ? FridayIntroVideoSchedule.resolvedCues(variant: state.variant) : activeCues
        let targetPose = FridayIntroVideoSchedule.pose(forTime: seconds, in: schedule)
        if activePose != targetPose {
            activePose = targetPose
            cursorScreenPoint = cursorPoint(for: targetPose)
        }
        for cue in schedule where seconds >= cue.triggerTimeSeconds {
            if !firedCueIDs.contains(cue.id) {
                fire(cue: cue, state: state, liveDesktopPanels: liveDesktopPanels, silentBrowser: replayingPastCues || state.cleanCaptureMode)
            }
        }
    }

    public func scrubAndDemonstrate(
        toSeconds seconds: Double,
        state: FridayOnboardingState,
        liveDesktopPanels: Bool
    ) {
        reset(tearDownPanels: !liveDesktopPanels)
        configure(accent: state.pickedCursorColor)
        let schedule = liveDesktopPanels ? FridayIntroVideoSchedule.resolvedCues(variant: state.variant) : activeCues
        activePose = FridayIntroVideoSchedule.pose(forTime: seconds, in: schedule)
        cursorScreenPoint = cursorPoint(for: activePose)
        let reached = schedule.filter { $0.triggerTimeSeconds <= seconds }
        for (idx, cue) in reached.enumerated() {
            let isLatest = idx == reached.count - 1
            fire(
                cue: cue,
                state: state,
                liveDesktopPanels: liveDesktopPanels,
                silentBrowser: !isLatest || state.cleanCaptureMode
            )
        }
        if liveDesktopPanels && !state.cleanCaptureMode {
            let filmOrigin = FridayIntroVideoSchedule.filmOrigin(forCursor: cursorScreenPoint)
            print(String(format: "ONBOARDING_FILM t=%.1f cursor=(%.1f,%.1f) film=(%.1f,%.1f) size=316x180",
                         seconds, cursorScreenPoint.x, cursorScreenPoint.y, filmOrigin.x, filmOrigin.y))
            fflush(stdout)
        }
    }

    public func fire(
        cue: FridayVideoDemoCue,
        state: FridayOnboardingState,
        liveDesktopPanels: Bool,
        silentBrowser: Bool
    ) {
        guard !firedCueIDs.contains(cue.id) else { return }
        firedCueIDs.insert(cue.id)
        activePose = cue.destinationCorner
        lastCueDebugLabel = cue.debugLabel
        state.videoCueBanner = cue.debugLabel

        let nextCursor: CGPoint
        if case .typeTextAndPointAtSomethingInteresting = cue.action,
           liveDesktopPanels,
           let target = onResolveScreenTarget?() {
            nextCursor = clampedCursorPoint(target)
        } else {
            nextCursor = cursorPoint(for: cue.destinationCorner)
        }
        cursorScreenPoint = nextCursor
        if let cueExecutor {
            cueExecutor(cue, state)
            return
        }
        if liveDesktopPanels && !state.cleanCaptureMode {
            onGlidePointer?(nextCursor)
            CursorHalo.show(at: nextCursor)
        }

        switch cue.action {
        case .showSkipHint:
            state.showVideoSkipHint = true

        case .typeTextAndPointAtSomethingInteresting(let prompt, let targetLabel, let callout):
            state.onPlaySound?("friday-text-open.wav")
            notchPrefillText = prompt
            notchStatusLine = "Looking at your screen…"
            isShowingNotchDock = false
            pointerVisible = true
            pointerNormalizedPoint = cue.triggerTimeSeconds < 50 ? CGPoint(x: 0.50, y: 0.44) : CGPoint(x: 0.44, y: 0.48)
            pointerTargetLabel = targetLabel
            pointerCallout = callout
            if liveDesktopPanels && !state.cleanCaptureMode {
                CursorHalo.press(at: nextCursor)
                if let screen = NSScreen.main ?? NSScreen.screens.first,
                   InkOverlay.shared.begin(on: screen, ink: state.pickedCursorColor.hex) {
                    openedInk = true
                    let screenBounds = resolvedScreenBounds()
                    let scale = 1280.0 / max(1, screenBounds.width)
                    let ix = max(40, min(1240, (nextCursor.x - screenBounds.minX) * scale))
                    let iy = max(40, min(720, (nextCursor.y - screenBounds.minY) * scale))
                    InkOverlay.shared.feed("ring(\(Int(ix)), \(Int(iy)), 120, 56, \"\(targetLabel.replacingOccurrences(of: "\"", with: ""))\");", done: true)
                    InkOverlay.shared.finish()
                }
            }

        case .openURLInDefaultBrowser(let urlString, let label):
            state.onPlaySound?("whoosh-1.wav")
            pointerVisible = false
            notchPrefillText = nil
            notchStatusLine = "Opened \(label)"
            lastOpenedURL = urlString
            if liveDesktopPanels && !state.cleanCaptureMode {
                cursorPanel?.orderOut(nil)
                if allowLiveBrowserOpens && !silentBrowser, let url = URL(string: urlString) {
                    NSWorkspace.shared.open(url)
                }
            }

        case .launchAgent(let slug, let name, let role, let jobTitle, let prompt, let commentary, let planSteps, let charIdx, let buildsWelcomeSite):
            state.onPlaySound?("agent-launch.wav")
            pointerVisible = false
            notchPrefillText = prompt
            notchStatusLine = "\(name) started: \(jobTitle)"
            let accentColor = charIdx == 0 ? EyeColor.sky.color : EyeColor.mint.color
            let artifact: URL? = buildsWelcomeSite
                ? FridayWelcomeSiteBuilder.buildWelcomePage(firstName: state.signedInFirstName, accentHex: activeAccentHex)
                : FridayWelcomeSiteBuilder.buildCompetitorReport()
            let initialCompleted = state.cleanCaptureMode ? max(2, planSteps.count - 1) : 1
            let job = FridayLiveAgentJob(
                id: slug,
                agentName: name,
                agentRole: role,
                jobTitle: jobTitle,
                commentary: commentary,
                planSteps: planSteps,
                completedStepCount: initialCompleted,
                characterIndex: charIdx,
                accent: accentColor,
                artifactURL: artifact
            )
            if let existing = liveJobs.firstIndex(where: { $0.id == slug }) {
                liveJobs[existing] = job
            } else {
                liveJobs.append(job)
            }
            NotificationCenter.default.post(
                name: .fridayAgentLaunch,
                object: nil,
                userInfo: [
                    "id": slug,
                    "name": name,
                    "prompt": prompt,
                    "steps": planSteps,
                ]
            )
            if liveDesktopPanels && !state.cleanCaptureMode {
                cursorPanel?.orderOut(nil)
                scheduleJobProgress(slug: slug, openWhenDone: buildsWelcomeSite && allowLiveBrowserOpens && !silentBrowser, state: state)
            }

        case .showNotchDock:
            state.onPlaySound?("home-reveal.wav")
            pointerVisible = false
            notchPrefillText = nil
            notchStatusLine = "Your agents live up here in the notch."
            isShowingNotchDock = true
            for idx in liveJobs.indices {
                liveJobs[idx].completedStepCount = liveJobs[idx].planSteps.count
            }
            if liveDesktopPanels && !state.cleanCaptureMode {
                cursorPanel?.orderOut(nil)
                edgeStackPanel?.orderOut(nil)
                openedIsland = true
                IslandController.shared.setForcedCompose(true)
            }

        case .draw(let program, let label):
            state.onPlaySound?("friday-text-open.wav")
            notchPrefillText = nil
            notchStatusLine = "Drawing: \(label)"
            pointerVisible = true
            pointerTargetLabel = label
            pointerCallout = label
            if liveDesktopPanels && !state.cleanCaptureMode {
                if let onDrawInk {
                    onDrawInk(program, label, nextCursor)
                } else if let screen = NSScreen.main ?? NSScreen.screens.first,
                          InkOverlay.shared.begin(on: screen, ink: state.pickedCursorColor.hex) {
                    openedInk = true
                    let screenBounds = resolvedScreenBounds()
                    let scale = 1280.0 / max(1, screenBounds.width)
                    let ix = max(40, min(1240, (nextCursor.x - screenBounds.minX) * scale))
                    let iy = max(40, min(720, (nextCursor.y - screenBounds.minY) * scale))
                    let safeLabel = label.replacingOccurrences(of: "\"", with: "")
                    let js: String
                    if program.contains("(") {
                        js = program
                    } else if program.lowercased() == "underline" {
                        js = "underline(\(Int(ix)), \(Int(iy)), 180); label(\(Int(ix)), \(Int(iy)) + 26, \"\(safeLabel)\");"
                    } else if program.lowercased() == "highlight" {
                        js = "highlight(\(Int(ix)), \(Int(iy)), 220, 36); label(\(Int(ix)), \(Int(iy)) + 44, \"\(safeLabel)\");"
                    } else {
                        js = "ring(\(Int(ix)), \(Int(iy)), 130, 58, \"\(safeLabel)\");"
                    }
                    InkOverlay.shared.feed(js, done: true)
                    InkOverlay.shared.finish()
                }
            }

        case .writer(let text, let targetLabel):
            state.onPlaySound?("friday-text-open.wav")
            pointerVisible = false
            notchPrefillText = text
            notchStatusLine = "Writing in \(targetLabel)"
            state.dictationText = text
            if liveDesktopPanels && !state.cleanCaptureMode {
                onWriterType?(text, targetLabel)
            }

        case .today(let action):
            state.onPlaySound?("home-reveal.wav")
            pointerVisible = false
            notchPrefillText = nil
            let normalized = action.lowercased()
            notchStatusLine = (normalized == "close" || normalized == "hide") ? "Closed Today" : "Opened Today"
            if liveDesktopPanels && !state.cleanCaptureMode {
                if let onTodayAction {
                    onTodayAction(normalized)
                } else if normalized == "close" || normalized == "hide" {
                    openedToday = false
                    TodayPanelController.shared.hide()
                } else if normalized == "toggle" {
                    TodayPanelController.shared.toggle(state: AppState.shared)
                    openedToday = TodayPanelController.shared.isVisible
                } else {
                    openedToday = true
                    TodayPanelController.shared.show(state: AppState.shared)
                }
            }
        }
    }

    private func scheduleJobProgress(slug: String, openWhenDone: Bool, state: FridayOnboardingState) {
        let task = Task { @MainActor [weak self] in
            for stepTick in 2...4 {
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled, let self else { return }
                guard let idx = self.liveJobs.firstIndex(where: { $0.id == slug }) else { return }
                self.liveJobs[idx].completedStepCount = min(stepTick, self.liveJobs[idx].planSteps.count)
                if self.liveJobs[idx].isDone {
                    state.onPlaySound?("agent-done.wav")
                    if openWhenDone, let url = self.liveJobs[idx].artifactURL {
                        NSWorkspace.shared.open(url)
                    }
                    return
                }
            }
        }
        stepTasks.append(task)
    }

    private func ensureNotchPanel(state: FridayOnboardingState) {
        if let existing = notchPanel {
            existing.orderFrontRegardless()
            return
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let size = NSSize(width: 440, height: 156)
        let frame = NSRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 6, width: size.width, height: size.height)
        let panel = FridayPassiveDesktopPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: FridayLiveNotchBannerView(director: self, state: state))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.orderFrontRegardless()
        notchPanel = panel
    }

    private func ensureCursorPanel(state: FridayOnboardingState) {
        if let existing = cursorPanel {
            existing.orderFrontRegardless()
            return
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let panel = FridayPassiveDesktopPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: FridayLiveDesktopCursorView(director: self, state: state))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.orderFrontRegardless()
        cursorPanel = panel
    }

    private func ensureEdgeStackPanel(state: FridayOnboardingState) {
        if let existing = edgeStackPanel {
            existing.orderFrontRegardless()
            return
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let area = screen.visibleFrame
        let size = NSSize(width: 316, height: 420)
        let frame = NSRect(x: area.maxX - size.width - 18, y: area.maxY - size.height - 86, width: size.width, height: size.height)
        let panel = FridayPassiveDesktopPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: FridayLiveEdgeStackView(director: self, state: state))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.orderFrontRegardless()
        edgeStackPanel = panel
    }
}

public struct FridayLiveNotchBannerView: View {
    @ObservedObject public var director: FridayLiveDesktopDirector
    @ObservedObject public var state: FridayOnboardingState

    public init(director: FridayLiveDesktopDirector, state: FridayOnboardingState) {
        self.director = director
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FridayBrandMark(color: state.pickedCursorColor.color, size: 18, blinking: false, glowing: true)
                Text(director.isShowingNotchDock ? "Friday Home" : "Friday")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if let status = director.notchStatusLine {
                    Text(status)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)
                }
            }

            if let prefill = director.notchPrefillText {
                HStack(spacing: 8) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.pickedCursorColor.color)
                    Text(prefill)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(state.pickedCursorColor.color.opacity(0.38), lineWidth: 1)
                        )
                )
            }

            if director.isShowingNotchDock {
                HStack(spacing: 8) {
                    ForEach(director.liveJobs.isEmpty ? defaultDockChips : director.liveJobs) { job in
                        HStack(spacing: 6) {
                            FridayCharacterAvatar(index: job.characterIndex, accent: job.accent, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(job.agentName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(job.isDone ? "Ready" : "Working…")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(FridayPaperPalette.successGreen)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.07))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                )
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.5), radius: 16, y: 8)
        .padding(8)
    }

    private var defaultDockChips: [FridayLiveAgentJob] {
        [
            FridayLiveAgentJob(
                id: "research-buddy",
                agentName: "Research Buddy",
                agentRole: "Researcher",
                jobTitle: "SpaceX Competitor Report",
                commentary: "",
                planSteps: ["Done"],
                completedStepCount: 1,
                characterIndex: 0,
                accent: Color(red: 0.145, green: 0.388, blue: 0.922),
                artifactURL: nil
            ),
            FridayLiveAgentJob(
                id: "shippy",
                agentName: "Shippy",
                agentRole: "Web builder",
                jobTitle: "Your Welcome Website",
                commentary: "",
                planSteps: ["Done"],
                completedStepCount: 1,
                characterIndex: 1,
                accent: Color(red: 0.937, green: 0.267, blue: 0.267),
                artifactURL: nil
            ),
        ]
    }
}

public struct FridayLiveDesktopCursorView: View {
    @ObservedObject public var director: FridayLiveDesktopDirector
    @ObservedObject public var state: FridayOnboardingState

    public init(director: FridayLiveDesktopDirector, state: FridayOnboardingState) {
        self.director = director
        self.state = state
    }

    public var body: some View {
        GeometryReader { geo in
            if director.pointerVisible {
                let pt = CGPoint(
                    x: geo.size.width * director.pointerNormalizedPoint.x,
                    y: geo.size.height * director.pointerNormalizedPoint.y
                )
                ZStack(alignment: .topLeading) {
                    Circle()
                        .strokeBorder(state.pickedCursorColor.color.opacity(0.75), lineWidth: 2)
                        .background(Circle().fill(state.pickedCursorColor.color.opacity(0.14)))
                        .frame(width: 44, height: 44)
                        .position(pt)

                    HStack(alignment: .top, spacing: 8) {
                        FridayBrandMark(color: state.pickedCursorColor.color, size: 28, blinking: false, asCursor: true, glowing: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(director.pointerTargetLabel)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(state.pickedCursorColor.color)
                            Text(director.pointerCallout)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: 240, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.92))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(state.pickedCursorColor.color.opacity(0.45), lineWidth: 1)
                                )
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
                    }
                    .position(x: min(geo.size.width - 150, pt.x + 128), y: min(geo.size.height - 60, pt.y + 30))
                }
                .animation(.interactiveSpring(response: 0.34, dampingFraction: 0.88, blendDuration: 0.08), value: director.pointerNormalizedPoint)
            }
        }
        .background(Color.clear)
    }
}

public struct FridayLiveEdgeStackView: View {
    @ObservedObject public var director: FridayLiveDesktopDirector
    @ObservedObject public var state: FridayOnboardingState

    public init(director: FridayLiveDesktopDirector, state: FridayOnboardingState) {
        self.director = director
        self.state = state
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(director.liveJobs) { job in
                jobCard(job)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color.clear)
    }

    private func jobCard(_ job: FridayLiveAgentJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FridayCharacterAvatar(index: job.characterIndex, accent: job.accent, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.jobTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("\(job.agentName) · \(job.agentRole)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.56))
                }
                Spacer()
                Text(job.isDone ? "Ready" : "Running")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(job.isDone ? FridayPaperPalette.successGreen : job.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .fill((job.isDone ? FridayPaperPalette.successGreen : job.accent).opacity(0.16))
                    )
            }

            Text(job.commentary)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.76))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(job.planSteps.enumerated()), id: \.offset) { idx, step in
                    let done = idx < job.completedStepCount
                    HStack(spacing: 6) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11))
                            .foregroundStyle(done ? FridayPaperPalette.successGreen : Color.white.opacity(0.32))
                        Text(step)
                            .font(.system(size: 11, weight: done ? .medium : .regular))
                            .foregroundStyle(done ? Color.white.opacity(0.92) : Color.white.opacity(0.54))
                    }
                }
            }

            if let url = job.artifactURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Open \(url.lastPathComponent)")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 292, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.93))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(job.accent.opacity(0.35), lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
    }
}
