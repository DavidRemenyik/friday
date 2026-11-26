import SwiftUI

struct IslandRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var screenModel: IslandScreenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shakeProgress: CGFloat = 1

    private var trimmedCaption: String {
        state.caption.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsCaption: Bool {
        !trimmedCaption.isEmpty && state.phase != .idle && state.phase != .error
    }

    private var metrics: IslandMetrics {
        IslandMetrics.resolve(
            phase: state.phase,
            hasCaption: showsCaption,
            geometry: screenModel.geometry
        )
    }

    private var layoutAnimation: Animation {
        if reduceMotion {
            return IslandTheme.Motion.reducedMotion
        }
        return state.phase == .idle ? IslandTheme.Motion.collapseSpring : IslandTheme.Motion.expandSpring
    }

    private var accentColor: Color {
        IslandTheme.Colors.accent(for: state.phase)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            islandBody
                .padding(.top, screenModel.geometry.hasNotch ? 0 : IslandTheme.Spacing.pillTopInset)
                .modifier(
                    IslandShakeEffect(
                        amplitude: reduceMotion ? 0 : 7.5,
                        shakes: 3,
                        progress: shakeProgress
                    )
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: state.phase) { _, newPhase in
            if newPhase == .error && !reduceMotion {
                triggerErrorShake()
            }
        }
        .onChange(of: state.errorText) { _, _ in
            if state.phase == .error && !reduceMotion {
                triggerErrorShake()
            }
        }
    }

    private func triggerErrorShake() {
        shakeProgress = 0
        withAnimation(.easeOut(duration: 0.46)) {
            shakeProgress = 1
        }
    }

    private var islandBody: some View {
        let totalWidth = screenModel.geometry.hasNotch
            ? metrics.width + metrics.topRadius * 2
            : metrics.width

        return ZStack(alignment: .top) {
            backgroundSurface
            if metrics.isVisible {
                foregroundContent
                    .frame(width: metrics.width, height: metrics.height, alignment: .top)
                    .transition(.opacity)
            }
        }
        .frame(width: totalWidth, height: metrics.height, alignment: .top)
        .opacity(metrics.isVisible ? 1 : 0)
        .scaleEffect(
            x: metrics.isVisible || screenModel.geometry.hasNotch ? 1 : 0.88,
            y: metrics.isVisible || screenModel.geometry.hasNotch ? 1 : 0.82,
            anchor: .top
        )
        .shadow(
            color: metrics.isVisible ? IslandTheme.Colors.dropShadow : .clear,
            radius: metrics.isVisible ? 16 : 0,
            x: 0,
            y: metrics.isVisible ? 8 : 0
        )
        .animation(layoutAnimation, value: metrics)
        .animation(IslandTheme.Motion.contentFade, value: state.phase)
        .animation(IslandTheme.Motion.contentFade, value: showsCaption)
    }

    @ViewBuilder
    private var backgroundSurface: some View {
        if screenModel.geometry.hasNotch {
            let shape = NotchShape(
                topCornerRadius: metrics.topRadius,
                bottomCornerRadius: metrics.bottomRadius
            )
            let contour = NotchContourShape(
                topCornerRadius: metrics.topRadius,
                bottomCornerRadius: metrics.bottomRadius
            )
            ZStack {
                shape.fill(IslandTheme.Colors.surface)

                shape
                    .fill(
                        RadialGradient(
                            colors: [
                                accentColor.opacity(state.phase == .error ? 0.14 : 0.08),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.5, y: 1.0),
                            startRadius: 4,
                            endRadius: metrics.width * 0.52
                        )
                    )

                contour
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: IslandTheme.Colors.rimSubtle, location: 0),
                                .init(color: IslandTheme.Colors.rimNeutral, location: 0.35),
                                .init(color: accentColor.opacity(state.phase == .error ? 0.52 : 0.30), location: 0.5),
                                .init(color: IslandTheme.Colors.rimNeutral, location: 0.65),
                                .init(color: IslandTheme.Colors.rimSubtle, location: 1)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 0.75
                    )
            }
            .clipShape(shape)
        } else {
            let shape = RoundedRectangle(cornerRadius: metrics.bottomRadius, style: .continuous)
            ZStack {
                shape.fill(IslandTheme.Colors.surface)

                shape
                    .fill(
                        RadialGradient(
                            colors: [
                                accentColor.opacity(state.phase == .error ? 0.14 : 0.08),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.5, y: 1.0),
                            startRadius: 4,
                            endRadius: metrics.width * 0.52
                        )
                    )

                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                IslandTheme.Colors.rimNeutral,
                                accentColor.opacity(state.phase == .error ? 0.52 : 0.28)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            }
        }
    }

    private var foregroundContent: some View {
        VStack(spacing: 0) {
            headerRow
                .frame(height: metrics.headerHeight)

            bodyRow
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var headerRow: some View {
        let hasNotch = screenModel.geometry.hasNotch
        let notchW = hasNotch ? screenModel.geometry.notchWidth : 0
        let wingW = hasNotch ? max(24, (metrics.width - notchW) * 0.5) : nil

        return HStack(spacing: 0) {
            leadingWing
                .padding(.leading, IslandTheme.Spacing.md)
                .frame(width: wingW, alignment: .leading)

            if hasNotch {
                Color.clear
                    .frame(width: notchW)
            } else {
                Spacer(minLength: IslandTheme.Spacing.sm)
            }

            trailingWing
                .padding(.trailing, IslandTheme.Spacing.md)
                .frame(width: wingW, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var leadingWing: some View {
        switch state.phase {
        case .idle:
            EmptyView()
        case .connecting:
            ReactiveBeaconDot(color: IslandTheme.Colors.accentConnect, energy: 0.25, reduceMotion: reduceMotion)
        case .listening:
            HStack(spacing: IslandTheme.Spacing.xs) {
                Image(systemName: state.micClosed ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(IslandTheme.Colors.accentSystem)
                    .shadow(color: IslandTheme.Colors.accentSystem.opacity(0.6), radius: 4)
                Circle()
                    .fill(IslandTheme.Colors.accentSystemLight.opacity(0.5 + Double(state.micLevel) * 0.5))
                    .frame(width: 4.5, height: 4.5)
            }
        case .thinking:
            ReactiveBeaconDot(color: IslandTheme.Colors.accentThinking, energy: 0.35, reduceMotion: reduceMotion)
        case .speaking:
            ReactiveBeaconDot(
                color: IslandTheme.Colors.accentVoice,
                energy: 0.25 + Double(state.outLevel) * 0.75,
                reduceMotion: reduceMotion
            )
        case .acting:
            ReactiveBeaconDot(color: IslandTheme.Colors.accentSystem, energy: 0.45, reduceMotion: reduceMotion)
        case .error:
            ReactiveBeaconDot(color: IslandTheme.Colors.accentError, energy: 0.55, reduceMotion: reduceMotion)
        }
    }

    @ViewBuilder
    private var trailingWing: some View {
        switch state.phase {
        case .idle:
            EmptyView()
        case .connecting:
            ConnectingWingDots(reduceMotion: reduceMotion)
                .frame(width: 28, height: 16)
        case .listening:
            wingStatusText(state.micClosed ? "Hold to talk" : "Listening", color: IslandTheme.Colors.accentSystemLight.opacity(0.86))
        case .thinking:
            wingStatusText("Thinking", color: IslandTheme.Colors.textSecondary)
        case .speaking:
            wingStatusText("Speaking", color: IslandTheme.Colors.accentVoiceLight.opacity(0.90))
        case .acting:
            wingStatusText("Working", color: IslandTheme.Colors.accentSystemLight.opacity(0.86))
        case .error:
            wingStatusText("Error", color: IslandTheme.Colors.accentErrorLight.opacity(0.92))
        }
    }

    private func wingStatusText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(IslandTheme.Typography.wingLabel)
            .foregroundStyle(color)
            .lineLimit(1)
    }

    @ViewBuilder
    private var bodyRow: some View {
        switch state.phase {
        case .idle:
            EmptyView()

        case .connecting:
            VStack(spacing: IslandTheme.Spacing.xs) {
                ConnectingShimmerBar(reduceMotion: reduceMotion)
                    .frame(height: 8)
                if showsCaption {
                    captionView
                }
            }
            .padding(.top, 2)
            .padding(.bottom, IslandTheme.Spacing.xs)

        case .listening:
            VStack(spacing: IslandTheme.Spacing.xs) {
                ListeningWaveformCanvas(level: state.micLevel, reduceMotion: reduceMotion)
                    .frame(height: 34)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                if showsCaption {
                    captionView
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.bottom, IslandTheme.Spacing.xs)

        case .thinking:
            VStack(spacing: IslandTheme.Spacing.xs) {
                ThinkingAuroraCanvas(reduceMotion: reduceMotion)
                    .frame(height: 34)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                if showsCaption {
                    captionView
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.bottom, IslandTheme.Spacing.xs)

        case .speaking:
            VStack(spacing: IslandTheme.Spacing.xs) {
                SpeakingWaveCanvas(level: state.outLevel, reduceMotion: reduceMotion)
                    .frame(height: 34)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                if showsCaption {
                    Text(trimmedCaption)
                        .font(IslandTheme.Typography.caption)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, IslandTheme.Spacing.lg)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.bottom, IslandTheme.Spacing.sm)

        case .acting:
            VStack(spacing: IslandTheme.Spacing.xs) {
                HStack(spacing: IslandTheme.Spacing.sm) {
                    ActingOrbitalSpinner(reduceMotion: reduceMotion)

                    Text(state.actionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "Running action…"
                         : state.actionText)
                        .font(IslandTheme.Typography.actionTitle)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: IslandTheme.Spacing.xs)

                    if state.runningTasks > 0 {
                        taskCountBadge(count: state.runningTasks)
                    }
                }
                .padding(.horizontal, IslandTheme.Spacing.lg)
                .frame(height: 28)

                if showsCaption {
                    captionView
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.bottom, IslandTheme.Spacing.xs)

        case .error:
            HStack(spacing: IslandTheme.Spacing.sm) {
                Circle()
                    .fill(IslandTheme.Colors.accentError.opacity(0.22))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(IslandTheme.Colors.accentErrorLight)
                    )

                Text(state.errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "Something went wrong"
                     : state.errorText)
                    .font(IslandTheme.Typography.errorTitle)
                    .foregroundStyle(IslandTheme.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, IslandTheme.Spacing.lg)
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.bottom, IslandTheme.Spacing.xs)
        }
    }

    private var captionView: some View {
        Text(trimmedCaption)
            .font(IslandTheme.Typography.caption)
            .foregroundStyle(IslandTheme.Colors.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, IslandTheme.Spacing.lg)
    }

    private func taskCountBadge(count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(IslandTheme.Colors.accentSystemLight)
            Text("\(count)")
                .font(IslandTheme.Typography.badge)
                .foregroundStyle(IslandTheme.Colors.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(IslandTheme.Colors.surfaceBadge)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(IslandTheme.Colors.surfaceBadgeStroke, lineWidth: 0.75)
                )
        )
    }
}
