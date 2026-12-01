import AppKit
import AVFoundation
import AVKit
import SwiftUI

public struct FridayPaywallVideoView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var isMuted = false
    @State private var progress: Double = 0
    @State private var videoEnded = false
    @State private var posterFrame: NSImage?
    @State private var appearScale: CGFloat = 0.985

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var videoURL: URL? {
        FridayAssetLoader.shared.resourceURL(named: "paywall-intro-v2.mp4")
    }

    private var effectiveMuted: Bool {
        state.cleanCaptureMode || isMuted
    }

    public var body: some View {
        ZStack {
            Color.black

            if let url = videoURL {
                GeometryReader { geo in
                    ZStack {
                        if let poster = posterFrame {
                            Image(nsImage: poster)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else {
                            fallbackAtmosphere
                        }

                        if !state.cleanCaptureMode {
                            FridayPaywallAVPlayerRepresentable(
                                url: url,
                                isMuted: effectiveMuted,
                                onProgress: { fraction in
                                    progress = fraction
                                },
                                onEnded: {
                                    videoEnded = true
                                    if !state.cleanCaptureMode {
                                        state.stage = .paywallPlans
                                    }
                                }
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                }
            } else {
                fallbackStage
            }

            VStack(spacing: 0) {
                topOverlay
                Spacer(minLength: 0)
                bottomOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.62), radius: 26, y: 12)
        .scaleEffect(appearScale)
        .onAppear {
            if let url = videoURL, posterFrame == nil {
                posterFrame = extractPosterFrame(from: url)
            }
            if state.cleanCaptureMode {
                appearScale = 1
                if progress == 0 {
                    progress = 0.28
                }
            } else {
                withAnimation(.spring(duration: 0.38, bounce: 0.14)) {
                    appearScale = 1
                }
            }
        }
    }

    private var topOverlay: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                FridayBrandMark(color: accent, size: 20, blinking: !state.cleanCaptureMode, glowing: true)
                Text("Friday")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.60))
                    .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            )

            Spacer(minLength: 0)

            if videoURL != nil {
                Button {
                    isMuted.toggle()
                } label: {
                    Image(systemName: effectiveMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(Color.black.opacity(0.60))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        )
                }
                .buttonStyle(.plain)
                .disabled(state.cleanCaptureMode)
                .accessibilityLabel(effectiveMuted ? "Unmute video" : "Mute video")
            }

            Button {
                state.onPlaySound?("whoosh-1.wav")
                state.stage = .paywallPlans
            } label: {
                HStack(spacing: 5) {
                    Text("Skip")
                        .font(.system(size: 13, weight: .semibold))
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(Color.white.opacity(0.90))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.62))
                        .overlay(
                            Capsule()
                                .fill(Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 999, style: .circular)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
    }

    private var bottomOverlay: some View {
        VStack(spacing: 14) {
            if videoURL != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(8, geo.size.width * CGFloat(min(1, max(0, progress)))))
                            .animation(.linear(duration: 0.12), value: progress)
                    }
                }
                .frame(height: 3.5)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(videoEnded ? "Ready to pick your plan?" : "Unlock the full Friday experience")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("More voice, screen drawings, helper agents, and unlimited dictation.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.62))
                }

                Spacer(minLength: 12)

                Button {
                    state.onPlaySound?("whoosh-1.wav")
                    state.stage = .paywallPlans
                } label: {
                    Text("Skip")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9.5)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.58))
                                .overlay(
                                    Capsule()
                                        .fill(Color.white.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 999, style: .circular)
                                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)

                Button {
                    state.onPlaySound?("gel-pop-1.wav")
                    state.stage = .paywallPlans
                } label: {
                    HStack(spacing: 6) {
                        Text("See plans")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                }
                .buttonStyle(FridayGelButtonStyle(fill: .white, foreground: .black))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 38)
        .padding(.bottom, 20)
        .background(
            LinearGradient(
                colors: [
                    Color.clear,
                    Color.black.opacity(0.76),
                    Color.black.opacity(0.94),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var fallbackAtmosphere: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.025, green: 0.028, blue: 0.036),
                    Color(red: 0.060, green: 0.068, blue: 0.094),
                    Color.black,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    accent.opacity(0.24),
                    FridayPaperPalette.warmHighlight.opacity(0.06),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.5, y: 0.40),
                startRadius: 20,
                endRadius: 380
            )
        }
    }

    private var fallbackStage: some View {
        ZStack {
            fallbackAtmosphere

            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.14))
                        .frame(width: 96, height: 96)
                        .overlay(
                            Circle()
                                .strokeBorder(accent.opacity(0.32), lineWidth: 1.2)
                        )
                    FridayBrandMark(color: accent, size: 48, blinking: !state.cleanCaptureMode, glowing: true)
                }

                VStack(spacing: 9) {
                    FridayTapedTag(text: "FRIDAY PRO", fill: FridayPaperPalette.warmHighlight)

                    Text("A sharper companion for everything on your Mac.")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)

                    Text("Talk over any window, sketch live explanations right on your screen, and send background agents off to research, write, and ship.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.64))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }

                HStack(spacing: 12) {
                    fallbackHighlightCard(icon: "waveform", title: "Voice + Screen", detail: "Instant answers over any app")
                    fallbackHighlightCard(icon: "scribble.variable", title: "Live Drawings", detail: "Diagrams & 3D sketches on screen")
                    fallbackHighlightCard(icon: "sparkles", title: "Helper Agents", detail: "Research, write, and build in parallel")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 58)
        }
    }

    private func fallbackHighlightCard(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white)
            Text(detail)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 192, height: 74, alignment: .topLeading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func extractPosterFrame(from url: URL) -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1440, height: 900)
        for seconds in [2.5, 1.0, 0.0] {
            let target = CMTime(seconds: seconds, preferredTimescale: 600)
            if let cgImage = try? generator.copyCGImage(at: target, actualTime: nil) {
                return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
        }
        return nil
    }
}

private struct FridayPaywallAVPlayerRepresentable: NSViewRepresentable {
    let url: URL
    let isMuted: Bool
    let onProgress: @MainActor (Double) -> Void
    let onEnded: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onProgress: onProgress, onEnded: onEnded)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let playerView = AVPlayerView()
        playerView.controlsStyle = .none
        playerView.videoGravity = .resizeAspectFill
        playerView.showsFullScreenToggleButton = false
        playerView.updatesNowPlayingInfoCenter = false
        playerView.wantsLayer = true
        playerView.layer?.backgroundColor = NSColor.clear.cgColor
        context.coordinator.configure(playerView: playerView, url: url, isMuted: isMuted)
        return playerView
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        context.coordinator.update(playerView: nsView, url: url, isMuted: isMuted)
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) {
        coordinator.teardown(playerView: nsView)
    }

    @MainActor
    final class Coordinator {
        private var player: AVPlayer?
        private var currentURL: URL?
        private var timeObserver: Any?
        private var endObserver: NSObjectProtocol?
        private let onProgress: @MainActor (Double) -> Void
        private let onEnded: @MainActor () -> Void

        init(onProgress: @escaping @MainActor (Double) -> Void, onEnded: @escaping @MainActor () -> Void) {
            self.onProgress = onProgress
            self.onEnded = onEnded
        }

        func configure(playerView: AVPlayerView, url: URL, isMuted: Bool) {
            teardown(playerView: playerView)
            currentURL = url
            let item = AVPlayerItem(url: url)
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = isMuted
            avPlayer.actionAtItemEnd = .pause
            playerView.player = avPlayer
            player = avPlayer

            let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
            timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak avPlayer] time in
                guard let self, let avPlayer, let duration = avPlayer.currentItem?.duration else { return }
                let totalSeconds = CMTimeGetSeconds(duration)
                let currentSeconds = CMTimeGetSeconds(time)
                if totalSeconds.isFinite, totalSeconds > 0, currentSeconds.isFinite {
                    let fraction = min(1, max(0, currentSeconds / totalSeconds))
                    Task { @MainActor in
                        self.onProgress(fraction)
                    }
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.onProgress(1)
                    self.onEnded()
                }
            }

            avPlayer.play()
        }

        func update(playerView: AVPlayerView, url: URL, isMuted: Bool) {
            if currentURL != url {
                configure(playerView: playerView, url: url, isMuted: isMuted)
            } else {
                player?.isMuted = isMuted
            }
        }

        func teardown(playerView: AVPlayerView) {
            if let observer = timeObserver, let avPlayer = player {
                avPlayer.removeTimeObserver(observer)
            }
            timeObserver = nil
            if let endObs = endObserver {
                NotificationCenter.default.removeObserver(endObs)
            }
            endObserver = nil
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            playerView.player = nil
            currentURL = nil
        }
    }
}

public struct FridayPaywallPlansView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var hoveredPlan: FridayPaywallPlanKey?
    @Namespace private var intervalNamespace

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 18) {
            ScrollView(.vertical, showsIndicators: state.paywallComparingPlans || state.paywallConfirmation != nil) {
                VStack(spacing: 14) {
                    headerSection

                    if let confirmation = state.paywallConfirmation {
                        confirmationBanner(confirmation)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    plansGrid
                        .padding(.top, 8)

                    compareToggleSection

                    if state.paywallComparingPlans {
                        comparePlansTable
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }

                    PaywallRotatingQuote(
                        testimonials: FridayOnboardingCatalog.testimonials,
                        accent: accent,
                        autoRotate: !state.cleanCaptureMode
                    )

                    footerRow
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 880, height: 690)
        .foregroundStyle(Color.white)
        .animation(.spring(duration: 0.32, bounce: 0.16), value: state.paywallConfirmation)
        .animation(.spring(duration: 0.32, bounce: 0.16), value: state.paywallComparingPlans)
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            FridayBrandMark(
                color: accent,
                size: 32,
                blinking: !state.cleanCaptureMode,
                glowing: true
            )

            VStack(alignment: .leading, spacing: 2) {
                Text("Upgrade Friday")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.white)

                Text("More voice, agents and dictation every month.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
            }

            Spacer(minLength: 12)

            PaywallIntervalSwitch(
                interval: $state.paywallInterval,
                namespace: intervalNamespace,
                onSelect: { _ in
                    state.onPlaySound?("button-appear-1.wav")
                }
            )
        }
    }

    private func confirmationBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(FridayPaperPalette.successGreen.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FridayPaperPalette.successGreen)
            }

            VStack(alignment: .leading, spacing: 2) {
                if let key = state.selectedPlanKey,
                   let plan = FridayOnboardingCatalog.paywallPlans.first(where: { $0.key == key }) {
                    HStack(spacing: 6) {
                        Text("Friday \(plan.name) selected")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                        if plan.key != .free {
                            Text("· \(state.paywallInterval.title)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.68))
                        }
                    }
                }
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.72, green: 0.98, blue: 0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            Button {
                state.onPlaySound?("tada-1.wav")
                state.stage = .completed
            } label: {
                HStack(spacing: 6) {
                    Text("Finish onboarding")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10.5, weight: .bold))
                }
            }
            .buttonStyle(FridayGelButtonStyle(fill: FridayPaperPalette.successGreen, foreground: Color(red: 0.04, green: 0.09, blue: 0.06), compact: true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.05, green: 0.16, blue: 0.10).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [FridayPaperPalette.successGreen.opacity(0.14), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(FridayPaperPalette.successGreen.opacity(0.45), lineWidth: 1.2)
                )
        )
        .shadow(color: FridayPaperPalette.successGreen.opacity(0.16), radius: 12, y: 4)
    }

    private var plansGrid: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(FridayOnboardingCatalog.paywallPlans) { plan in
                planCard(for: plan)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func planCard(for plan: FridayPaywallPlan) -> some View {
        let isPro = plan.key == .pro
        let isSelected = state.selectedPlanKey == plan.key
        let isHovered = hoveredPlan == plan.key
        let displayedPrice = state.paywallInterval == .year ? plan.yearlyPrice : plan.monthlyPrice

        let cardFill: Color = isPro
            ? Color(red: 0.12, green: 0.15, blue: 0.22).opacity(0.92)
            : Color.white.opacity(isHovered ? 0.075 : 0.055)

        let borderColor: Color = isSelected
            ? FridayPaperPalette.successGreen
            : (isPro ? accent : Color.white.opacity(isHovered ? 0.22 : 0.12))

        let borderWidth: CGFloat = (isPro || isSelected) ? 2 : 1

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 6) {
                Text(plan.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.white)

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FridayPaperPalette.successGreen)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(displayedPrice)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.28, bounce: 0.18), value: state.paywallInterval)

                if isPro {
                    FridayPenUnderline(color: accent)
                        .frame(width: 96, height: 7)
                } else {
                    Color.clear
                        .frame(height: 7)
                }

                Group {
                    if state.paywallInterval == .year, let note = plan.yearlyNote {
                        Text(note)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isPro ? accent : Color.white.opacity(0.48))
                    } else {
                        Text(plan.key == .free ? "Always free" : "Billed monthly")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.44))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.86)
                .frame(height: 14, alignment: .leading)
            }

            Text(plan.subtitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.62))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 30, alignment: .topLeading)

            Rectangle()
                .fill(Color.white.opacity(0.09))
                .frame(height: 1)

            Text(plan.featuresHeading)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))

            VStack(alignment: .leading, spacing: 6.5) {
                ForEach(plan.features, id: \.self) { feature in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(isPro ? accent : Color.white.opacity(0.48))
                            .padding(.top, 3)

                        Text(feature)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.82))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: 8)

            planButton(for: plan, isPro: isPro, isSelected: isSelected)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 392, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                if isPro {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(accent.opacity(0.10))
                        .padding(-4)
                }

                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(cardFill)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
        .shadow(
            color: isPro ? accent.opacity(0.24) : Color.black.opacity(isHovered ? 0.28 : 0.16),
            radius: isPro ? 14 : 8,
            y: isPro ? 10 : 4
        )
        .overlay(alignment: .topTrailing) {
            if let badge = plan.badge {
                FridayTapedTag(text: badge, fill: FridayPaperPalette.warmHighlight)
                    .offset(x: -10, y: -11)
            }
        }
        .scaleEffect(!state.cleanCaptureMode && isHovered ? 1.008 : 1.0)
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .onHover { hovering in
            guard !state.cleanCaptureMode else { return }
            hoveredPlan = hovering ? plan.key : (hoveredPlan == plan.key ? nil : hoveredPlan)
        }
    }

    @ViewBuilder
    private func planButton(for plan: FridayPaywallPlan, isPro: Bool, isSelected: Bool) -> some View {
        let label = HStack(spacing: 5) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
            }
            Text(plan.ctaLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.84)
        }
        .frame(maxWidth: .infinity)

        if plan.key == .free {
            Button {
                state.choosePlan(plan.key)
            } label: {
                label
            }
            .buttonStyle(PaywallCapsuleButtonStyle(variant: .darkGlass, accent: accent))
        } else if isPro {
            Button {
                state.choosePlan(plan.key)
            } label: {
                label
            }
            .buttonStyle(PaywallCapsuleButtonStyle(variant: .accent, accent: accent))
        } else {
            Button {
                state.choosePlan(plan.key)
            } label: {
                label
            }
            .buttonStyle(PaywallCapsuleButtonStyle(variant: .brightWhite, accent: accent))
        }
    }

    private var compareToggleSection: some View {
        Button {
            state.onPlaySound?("button-appear-1.wav")
            withAnimation(.spring(duration: 0.3, bounce: 0.14)) {
                state.paywallComparingPlans.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Text("Compare plans")
                    .font(.system(size: 12.5, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(state.paywallComparingPlans ? 180 : 0))
            }
            .foregroundStyle(Color.white.opacity(0.72))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.055))
                    .overlay(RoundedRectangle(cornerRadius: 999, style: .circular).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }

    private struct CompareRow: Identifiable {
        let id: String
        let feature: String
        let free: String
        let mini: String
        let pro: String
        let max: String
    }

    private var compareRows: [CompareRow] {
        [
            CompareRow(id: "voice", feature: "Voice & Screen", free: "Daily resets", mini: "Monthly allowance", pro: "2.5x Mini", max: "5x Pro"),
            CompareRow(id: "draw", feature: "On-Screen Drawings & 3D", free: "Starter", mini: "On demand + replay", pro: "Whenever you ask", max: "Highest limit"),
            CompareRow(id: "agents", feature: "Background Agents", free: "—", mini: "Quick research & writing", pro: "Research, write & build", max: "Priority & long runs"),
            CompareRow(id: "mcp", feature: "Custom MCP Connectors", free: "—", mini: "—", pro: "Included", max: "Included"),
            CompareRow(id: "dictation", feature: "Dictation", free: "Daily allowance", mini: "Unlimited", pro: "Unlimited", max: "Unlimited"),
        ]
    }

    private var comparePlansTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Capability")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .frame(width: 204, alignment: .leading)
                compareHeaderCell("Free", highlighted: false)
                compareHeaderCell("Mini", highlighted: false)
                compareHeaderCell("Pro", highlighted: true)
                compareHeaderCell("Max", highlighted: false)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.04))

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            ForEach(Array(compareRows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 0) {
                    Text(row.feature)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(width: 204, alignment: .leading)
                    compareValueCell(row.free, highlighted: false)
                    compareValueCell(row.mini, highlighted: false)
                    compareValueCell(row.pro, highlighted: true)
                    compareValueCell(row.max, highlighted: false)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)

                if index < compareRows.count - 1 {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 1)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func compareHeaderCell(_ title: String, highlighted: Bool) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(highlighted ? accent : Color.white.opacity(0.88))
            .frame(maxWidth: .infinity)
    }

    private func compareValueCell(_ value: String, highlighted: Bool) -> some View {
        let isDash = value == "—"
        return Text(value)
            .font(.system(size: 11.5, weight: highlighted && !isDash ? .semibold : .medium))
            .foregroundStyle(
                isDash
                    ? Color.white.opacity(0.32)
                    : (highlighted ? Color.white : Color.white.opacity(0.68))
            )
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(highlighted ? accent.opacity(0.12) : Color.clear)
            )
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            Text("Free resets daily, paid plans monthly.")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))

            Spacer(minLength: 12)

            Button {
                state.choosePlan(.free)
            } label: {
                Text("Continue on Free")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.64))
                    .underline()
            }
            .buttonStyle(.plain)

            Text("·")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.32))

            Button {
                state.replayFromBeginning()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Replay the welcome tour")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color.white.opacity(0.64))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }
}

private struct PaywallCapsuleButtonStyle: ButtonStyle {
    enum Variant {
        case darkGlass
        case brightWhite
        case accent
    }

    let variant: Variant
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color
        let fg: Color
        let stroke: Color

        switch variant {
        case .darkGlass:
            fill = Color.white.opacity(0.08)
            fg = Color.white.opacity(0.90)
            stroke = Color.white.opacity(0.16)
        case .brightWhite:
            fill = Color.white
            fg = Color.black
            stroke = Color.clear
        case .accent:
            fill = accent
            fg = Color.white
            stroke = Color.white.opacity(0.16)
        }

        return configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                Capsule()
                    .fill(fill)
                    .overlay(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(variant == .darkGlass ? 0.06 : 0.20), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .circular)
                            .strokeBorder(stroke, lineWidth: 1)
                    )
            )
            .shadow(
                color: variant == .accent ? accent.opacity(0.32) : Color.black.opacity(0.24),
                radius: configuration.isPressed ? 2 : 7,
                y: configuration.isPressed ? 1 : 3
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(duration: 0.16, bounce: 0.2), value: configuration.isPressed)
    }
}

private struct PaywallIntervalSwitch: View {
    @Binding var interval: FridayPaywallInterval
    let namespace: Namespace.ID
    let onSelect: (FridayPaywallInterval) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(FridayPaywallInterval.allCases) { option in
                let isActive = interval == option
                Button {
                    withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                        interval = option
                    }
                    onSelect(option)
                } label: {
                    Text(option.title)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.56))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6.5)
                        .background {
                            if isActive {
                                Capsule()
                                    .fill(Color.white.opacity(0.16))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 999, style: .circular)
                                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                                    )
                                    .shadow(color: Color.black.opacity(0.32), radius: 4, y: 1.5)
                                    .matchedGeometryEffect(id: "intervalPill", in: namespace)
                            }
                        }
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
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
        .overlay(alignment: .topTrailing) {
            FridayTapedTag(text: "Save 20%", fill: FridayPaperPalette.warmHighlight)
                .offset(x: 10, y: -12)
        }
        .padding(.trailing, 10)
    }
}

private struct PaywallRotatingQuote: View {
    let testimonials: [FridayTestimonial]
    let accent: Color
    let autoRotate: Bool

    @State private var index = 0
    @State private var isHovering = false

    private var current: FridayTestimonial {
        testimonials[index % max(1, testimonials.count)]
    }

    var body: some View {
        HStack(spacing: 13) {
            Button {
                step(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.06))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous testimonial")

            portrait(for: current)

            VStack(alignment: .leading, spacing: 3) {
                Text("“\(current.quote)”")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(current.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text(current.handle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                }
            }
            .id(current.id)
            .transition(.opacity.combined(with: .offset(x: 6)))

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                ForEach(Array(testimonials.enumerated()), id: \.element.id) { idx, item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            index = idx
                        }
                    } label: {
                        Capsule()
                            .fill(idx == index ? accent : Color.white.opacity(0.22))
                            .frame(width: idx == index ? 16 : 6, height: 6)
                            .animation(.spring(duration: 0.22, bounce: 0.15), value: index)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show quote from \(item.name)")
                }
            }

            Button {
                step(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.06))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next testimonial")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .task(id: autoRotate) {
            guard autoRotate, testimonials.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5.5))
                if Task.isCancelled { break }
                if !isHovering {
                    await MainActor.run {
                        step(1)
                    }
                }
            }
        }
    }

    private func step(_ delta: Int) {
        guard !testimonials.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            index = (index + delta + testimonials.count) % testimonials.count
        }
    }

    @ViewBuilder
    private func portrait(for quote: FridayTestimonial) -> some View {
        if let nsImage = FridayAssetLoader.shared.image(named: quote.assetName) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: 38, height: 38)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        } else {
            let initials = quote.name
                .split(separator: " ")
                .prefix(2)
                .compactMap { $0.first.map(String.init) }
                .joined()
                .uppercased()

            ZStack {
                Circle()
                    .fill(accent.opacity(0.18))
                Text(initials)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: 38, height: 38)
            .overlay(Circle().strokeBorder(accent.opacity(0.42), lineWidth: 1.2))
        }
    }
}

public struct FridayCompletedView: View {
    @ObservedObject private var state: FridayOnboardingState
    @State private var selectedSkipPill: String?

    public init(state: FridayOnboardingState) {
        self.state = state
    }

    private var accent: Color {
        state.pickedCursorColor.color
    }

    private var voiceName: String {
        FridayOnboardingCatalog.voices.first(where: { $0.id == state.pickedVoiceID })?.name
            ?? state.pickedVoiceID.capitalized
    }

    private var planSummary: String {
        guard let key = state.selectedPlanKey,
              let plan = FridayOnboardingCatalog.paywallPlans.first(where: { $0.key == key })
        else { return "Free" }
        if key == .free { return plan.name }
        return "\(plan.name) · \(state.paywallInterval.title)"
    }

    private var skillCountSummary: String {
        let count = state.selectedSkillIDs.count
        return count == 1 ? "1 skill" : "\(count) skills"
    }

    public var body: some View {
        FridayDarkPanelSurface(cornerRadius: 22) {
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: state.skippedTour) {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.14))
                                .frame(width: 66, height: 66)
                                .overlay(
                                    Circle()
                                        .strokeBorder(accent.opacity(0.32), lineWidth: 1.2)
                                )
                            FridayBrandMark(
                                color: accent,
                                size: 36,
                                blinking: !state.cleanCaptureMode,
                                glowing: true
                            )
                        }

                        VStack(spacing: 6) {
                            Text("You're all set!")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Color.white)

                            Text(
                                state.skippedTour
                                    ? "skipped? very brave. god speed my friend. here if you need me, just press control + option"
                                    : "that's it! i'm all yours now. hold control + option and im here. learn something new, get feedback on a design, spawn a research agent, whatever!"
                            )
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.64))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            FridayTutorialKeyCap(symbol: "⌃", name: "Ctrl", isPressed: state.isControlPressed, accent: accent)
                            Text("+")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.42))
                            FridayTutorialKeyCap(symbol: "⌥", name: "Option", isPressed: state.isOptionPressed, accent: accent)
                        }

                        if state.skippedTour {
                            VStack(spacing: 8) {
                                Text("Things to try first")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.44))
                                    .textCase(.uppercase)
                                    .tracking(0.6)

                                LazyVGrid(
                                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                                    spacing: 8
                                ) {
                                    ForEach(FridayOnboardingCatalog.skipPills, id: \.self) { pill in
                                        let isChosen = selectedSkipPill == pill
                                        Button {
                                            state.onPlaySound?("gel-pop-1.wav")
                                            withAnimation(.spring(duration: 0.24, bounce: 0.18)) {
                                                selectedSkipPill = pill
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: isChosen ? "checkmark.circle.fill" : "sparkles")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(isChosen ? accent : Color.white.opacity(0.58))
                                                Text(pill)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(Color.white.opacity(0.90))
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(2)
                                                Spacer(minLength: 0)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                                            .background(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .fill(isChosen ? accent.opacity(0.16) : Color.white.opacity(0.055))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                            .strokeBorder(isChosen ? accent : Color.white.opacity(0.12), lineWidth: isChosen ? 1.4 : 1)
                                                    )
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                if let prompt = selectedSkipPill {
                                    FridaySpokenBubble(text: prompt, accent: accent)
                                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                                }
                            }
                        }

                        summaryPillsRow

                        Button {
                            state.replayFromBeginning()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("Replay the welcome tour")
                            }
                        }
                        .buttonStyle(FridaySecondaryButtonStyle())
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 460)
        .frame(maxHeight: .infinity)
        .foregroundStyle(Color.white)
    }

    private var summaryPillsRow: some View {
        HStack(spacing: 6) {
            summaryPill(label: "Color", value: state.pickedCursorColor.title) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)
            }

            summaryPill(label: "Voice", value: voiceName) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            }

            summaryPill(label: "Plan", value: planSummary) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            }

            summaryPill(label: "Skills", value: skillCountSummary) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }

    private func summaryPill<Leading: View>(
        label: String,
        value: String,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        HStack(spacing: 5) {
            leading()
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.42))
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                )
        )
    }
}
