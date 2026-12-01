import AppKit
import AVFoundation
import AVKit
import SwiftUI

public struct FridayIntroVideoView: View {
    @ObservedObject public var state: FridayOnboardingState
    @ObservedObject private var director = FridayLiveDesktopDirector.shared

    @StateObject private var controller = FridayIntroVideoController()
    @State private var fallbackPulse = false

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var currentPose: FridayVideoCornerPose {
        director.activePose
    }

    public var body: some View {
        Group {
            if state.cleanCaptureMode {
                cleanCompositeStage
            } else {
                liveFloatingPiPStage
            }
        }
        .onAppear {
            director.configure(accent: state.pickedCursorColor)
            if state.cleanCaptureMode {
                director.scrubAndDemonstrate(
                    toSeconds: state.introVideoTimeSeconds,
                    state: state,
                    liveDesktopPanels: false
                )
            } else {
                director.reset(tearDownPanels: true)
                if state.introVideoTimeSeconds > 0 {
                    director.scrubAndDemonstrate(
                        toSeconds: state.introVideoTimeSeconds,
                        state: state,
                        liveDesktopPanels: true
                    )
                }
            }
            controller.start(state: state, director: director)
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                fallbackPulse = true
            }
        }
        .onDisappear {
            controller.teardown()
            director.reset(tearDownPanels: true)
        }
        .onChange(of: state.introVideoTimeSeconds) { _, newTime in
            if state.cleanCaptureMode {
                director.scrubAndDemonstrate(
                    toSeconds: newTime,
                    state: state,
                    liveDesktopPanels: false
                )
                controller.seek(to: newTime)
            }
        }
    }

    private var liveFloatingPiPStage: some View {
        let videoSize = currentPose.videoSize
        return VStack(spacing: 8) {
            ZStack {
                videoPlayerSurface(cornerRadius: 10)
                    .frame(width: videoSize.width, height: videoSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.39), radius: 12, x: 0, y: 6)

                VStack {
                    HStack {
                        HStack(spacing: 5) {
                            FridayBrandMark(color: accent, size: 14, blinking: false, glowing: false)
                            Text(currentPose.label)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("· \(formatTime(controller.currentSeconds))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.72))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .fill(Color.black.opacity(0.68))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                                )
                        )

                        Spacer()

                        Button {
                            controller.togglePlayPause()
                        } label: {
                            Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.black.opacity(0.68)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            controller.skip(state: state, director: director)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.black.opacity(0.68)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(8)

                    Spacer()

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.18))
                            Rectangle()
                                .fill(accent)
                                .frame(width: max(2, geo.size.width * min(1, max(0, state.videoProgress))))
                        }
                    }
                    .frame(height: 2.5)
                }
                .frame(width: videoSize.width, height: videoSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if state.showVideoSkipHint {
                HStack(spacing: 6) {
                    Text("Press Esc or shake your mouse to skip")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.84))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.82))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                        )
                )
                .shadow(color: Color.black.opacity(0.5), radius: 6, y: 3)
            }

            interactiveCueControlsBar
        }
        .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.98, blendDuration: 0.06), value: currentPose)
    }

    private var interactiveCueControlsBar: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(FridayIntroVideoSchedule.cues) { cue in
                        let fired = director.firedCueIDs.contains(cue.id)
                        Button {
                            controller.jumpToCue(cue, state: state, director: director)
                        } label: {
                            Text(cue.shortTag)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(fired ? Color.white : Color.white.opacity(0.72))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                        .fill(fired ? accent.opacity(0.85) : Color.white.opacity(0.08))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                                .strokeBorder(fired ? accent : Color.white.opacity(0.14), lineWidth: 0.7)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }

            HStack(spacing: 8) {
                Toggle(isOn: $director.allowLiveBrowserOpens) {
                    Text("Live browser")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                .toggleStyle(.checkbox)

                Spacer()

                Button("Skip video") {
                    controller.skip(state: state, director: director)
                }
                .buttonStyle(FridaySecondaryButtonStyle())

                Button("Continue") {
                    controller.complete(state: state, director: director)
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black, compact: true))
            }
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 7)
        .frame(width: max(330, currentPose.videoSize.width))
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.88))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )
        )
        .shadow(color: Color.black.opacity(0.42), radius: 10, y: 4)
    }

    private var cleanCompositeStage: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.055, green: 0.062, blue: 0.086),
                    Color(red: 0.032, green: 0.036, blue: 0.052),
                    Color(red: 0.022, green: 0.024, blue: 0.034),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 11))
                    Text("Finder")
                        .font(.system(size: 11, weight: .semibold))
                    Text("File  Edit  View")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.6))
                    Spacer()
                    if let url = director.lastOpenedURL {
                        HStack(spacing: 5) {
                            Image(systemName: "safari")
                                .font(.system(size: 10))
                                .foregroundStyle(accent)
                            Text(url.replacingOccurrences(of: "https://", with: "").prefix(38))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.82))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 999, style: .circular).fill(Color.white.opacity(0.08)))
                    }
                    Text("\(formatTime(state.introVideoTimeSeconds)) / 1:58")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(Color.black.opacity(0.55))

                Spacer()
            }

            if director.notchPrefillText != nil || director.notchStatusLine != nil || director.isShowingNotchDock {
                VStack {
                    FridayLiveNotchBannerView(director: director, state: state)
                        .frame(maxWidth: 360)
                        .padding(.top, 26)
                    Spacer()
                }
            }

            if !director.liveJobs.isEmpty && !director.isShowingNotchDock {
                HStack {
                    Spacer()
                    FridayLiveEdgeStackView(director: director, state: state)
                        .padding(.top, 94)
                        .padding(.trailing, 10)
                }
            }

            if director.pointerVisible {
                FridayLiveDesktopCursorView(director: director, state: state)
            }

            compositeFloatingVideoOverlay
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.58), radius: 26, x: 0, y: 12)
    }

    private var compositeFloatingVideoOverlay: some View {
        let baseSize = currentPose.videoSize
        let size: CGSize = (currentPose == .topLeft || currentPose == .topRight)
            ? CGSize(width: 280, height: 158)
            : baseSize
        let alignment: Alignment
        switch currentPose {
        case .heroCenter: alignment = .center
        case .bottomRight: alignment = .bottomTrailing
        case .bottomLeft: alignment = .bottomLeading
        case .topLeft: alignment = .topLeading
        case .topRight: alignment = .topTrailing
        }
        return VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                videoPlayerSurface(cornerRadius: 10)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 7)

                HStack(spacing: 5) {
                    FridayBrandMark(color: accent, size: 13, blinking: false, glowing: false)
                    Text("\(currentPose.label) · \(formatTime(state.introVideoTimeSeconds))")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 999, style: .circular).fill(Color.black.opacity(0.72)))
                .padding(8)
            }

            if state.showVideoSkipHint {
                Text("Press Esc or shake your mouse to skip")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black.opacity(0.82))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                            )
                    )
            }
        }
        .padding(.top, currentPose == .topLeft || currentPose == .topRight ? 42 : 20)
        .padding(.bottom, 20)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    @ViewBuilder
    private func videoPlayerSurface(cornerRadius: CGFloat) -> some View {
        ZStack {
            Color.black
            if let poster = controller.posterImage {
                Image(nsImage: poster)
                    .resizable()
                    .scaledToFill()
                    .clipped()
            }
            if let player = controller.player, !state.cleanCaptureMode {
                FridayIntroAVPlayerContainer(player: player)
            } else if controller.posterImage == nil {
                cinemaFallbackStage
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var cinemaFallbackStage: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.06, blue: 0.09),
                    Color(red: 0.02, green: 0.02, blue: 0.03),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(accent.opacity(fallbackPulse ? 0.24 : 0.12))
                .frame(width: 220, height: 220)
                .blur(radius: 48)
            VStack(spacing: 8) {
                FridayBrandMark(color: accent, size: 42, blinking: !state.cleanCaptureMode, glowing: true)
                Text("Welcome to Friday.")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Onboarding Demo Reel")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.58))
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}

@MainActor
private final class FridayIntroVideoController: ObservableObject {
    @Published var player: AVPlayer?
    @Published var posterImage: NSImage?
    @Published var currentSeconds: Double = 0
    @Published var isPlaying = false

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var fallbackTimer: Timer?
    private var lastMouseX: CGFloat?
    private var lastDeltaSign: Int = 0
    private var shakeReversals: Int = 0
    private var shakeWindowStart: Date = .distantPast
    private var hasFinished = false

    func start(state: FridayOnboardingState, director: FridayLiveDesktopDirector) {
        teardown()
        hasFinished = false
        currentSeconds = state.introVideoTimeSeconds
        state.videoProgress = min(1, max(0, state.introVideoTimeSeconds / FridayIntroVideoSchedule.totalDurationSeconds))

        if let url = FridayAssetLoader.shared.resourceURL(named: "onboarding-intro-v2.mp4") {
            let asset = AVURLAsset(url: url)
            posterImage = extractPosterFrame(from: asset, atSeconds: max(2.0, state.introVideoTimeSeconds))

            if !state.cleanCaptureMode {
                let item = AVPlayerItem(asset: asset)
                let avPlayer = AVPlayer(playerItem: item)
                avPlayer.isMuted = false
                avPlayer.actionAtItemEnd = .pause
                if state.introVideoTimeSeconds > 0 {
                    avPlayer.seek(to: CMTime(seconds: state.introVideoTimeSeconds, preferredTimescale: 600))
                }
                player = avPlayer

                let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
                timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak state, weak director] time in
                    Task { @MainActor in
                        guard let self, let state, let director else { return }
                        let secs = CMTimeGetSeconds(time)
                        guard secs.isFinite else { return }
                        self.currentSeconds = secs
                        state.introVideoTimeSeconds = secs
                        state.videoProgress = min(1, max(0, secs / FridayIntroVideoSchedule.totalDurationSeconds))
                        director.syncToPlaybackTime(secs, state: state, liveDesktopPanels: true)
                    }
                }

                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { [weak self, weak state, weak director] _ in
                    Task { @MainActor in
                        guard let self, let state, let director else { return }
                        self.complete(state: state, director: director)
                    }
                }

                avPlayer.play()
                isPlaying = true
            }
        } else if !state.cleanCaptureMode {
            isPlaying = true
            fallbackTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak state, weak director] _ in
                Task { @MainActor in
                    guard let self, let state, let director, self.isPlaying else { return }
                    self.currentSeconds += 0.25
                    state.introVideoTimeSeconds = self.currentSeconds
                    state.videoProgress = min(1, self.currentSeconds / FridayIntroVideoSchedule.totalDurationSeconds)
                    director.syncToPlaybackTime(self.currentSeconds, state: state, liveDesktopPanels: true)
                    if self.currentSeconds >= FridayIntroVideoSchedule.totalDurationSeconds {
                        self.complete(state: state, director: director)
                    }
                }
            }
        }

        if !state.cleanCaptureMode {
            installEventMonitors(state: state, director: director)
        }
    }

    func seek(to seconds: Double) {
        currentSeconds = seconds
        if let url = FridayAssetLoader.shared.resourceURL(named: "onboarding-intro-v2.mp4") {
            posterImage = extractPosterFrame(from: AVURLAsset(url: url), atSeconds: max(2.0, seconds))
        }
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    func jumpToCue(_ cue: FridayVideoDemoCue, state: FridayOnboardingState, director: FridayLiveDesktopDirector) {
        currentSeconds = cue.triggerTimeSeconds
        state.introVideoTimeSeconds = cue.triggerTimeSeconds
        state.videoProgress = min(1, cue.triggerTimeSeconds / FridayIntroVideoSchedule.totalDurationSeconds)
        player?.seek(to: CMTime(seconds: cue.triggerTimeSeconds, preferredTimescale: 600))
        director.scrubAndDemonstrate(toSeconds: cue.triggerTimeSeconds, state: state, liveDesktopPanels: true)
    }

    func togglePlayPause() {
        isPlaying.toggle()
        if isPlaying {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func skip(state: FridayOnboardingState, director: FridayLiveDesktopDirector) {
        guard !hasFinished else { return }
        hasFinished = true
        teardown()
        director.reset(tearDownPanels: true)
        state.finishIntroVideo(skipped: true)
    }

    func complete(state: FridayOnboardingState, director: FridayLiveDesktopDirector) {
        guard !hasFinished else { return }
        hasFinished = true
        teardown()
        director.reset(tearDownPanels: true)
        state.finishIntroVideo(skipped: false)
    }

    func teardown() {
        isPlaying = false
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        if let observer = timeObserver, let avPlayer = player {
            avPlayer.removeTimeObserver(observer)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        mouseMonitor = nil
        player?.pause()
        player = nil
        lastMouseX = nil
        lastDeltaSign = 0
        shakeReversals = 0
    }

    private func extractPosterFrame(from asset: AVAsset, atSeconds seconds: Double) -> NSImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 540)
        let targetTime = CMTime(seconds: seconds, preferredTimescale: 600)
        if let cg = try? generator.copyCGImage(at: targetTime, actualTime: nil) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        if let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return nil
    }

    private func installEventMonitors(state: FridayOnboardingState, director: FridayLiveDesktopDirector) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak state, weak director] event in
            if event.keyCode == 53, let self, let state, let director {
                Task { @MainActor in
                    self.skip(state: state, director: director)
                }
                return nil
            }
            return event
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self, weak state, weak director] event in
            guard let self, let state, let director else { return event }
            let x = event.locationInWindow.x
            let now = Date()
            if let prev = self.lastMouseX {
                let dx = x - prev
                if abs(dx) >= 18 {
                    let sign = dx > 0 ? 1 : -1
                    if now.timeIntervalSince(self.shakeWindowStart) > 0.75 {
                        self.shakeWindowStart = now
                        self.shakeReversals = 0
                        self.lastDeltaSign = sign
                    } else if self.lastDeltaSign != 0 && sign != self.lastDeltaSign {
                        self.shakeReversals += 1
                        self.lastDeltaSign = sign
                        if self.shakeReversals >= 4 {
                            Task { @MainActor in
                                self.skip(state: state, director: director)
                            }
                        }
                    } else if self.lastDeltaSign == 0 {
                        self.lastDeltaSign = sign
                    }
                }
            }
            self.lastMouseX = x
            return event
        }
    }
}

private struct FridayIntroAVPlayerContainer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        view.showsFullScreenToggleButton = false
        view.allowsPictureInPicturePlayback = false
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}
