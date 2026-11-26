import SwiftUI

private struct HeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension DropAction {
    var title: String {
        switch self {
        case .talk: return "Talk"
        case .chat: return "Chat"
        case .dashboard: return "Dashboard"
        case .today: return "Today"
        }
    }

    var symbol: String {
        switch self {
        case .talk: return "mic.fill"
        case .chat: return "bubble.left.fill"
        case .dashboard: return "square.grid.2x2.fill"
        case .today: return "checklist"
        }
    }

    func accent(in palette: IslandPalette) -> Color {
        switch self {
        case .talk: return palette.accentSystem
        case .chat: return palette.accentVoice
        case .dashboard: return palette.accentThinking
        case .today: return palette.accentSuccess
        }
    }
}

struct IslandRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let onLayoutNeeded: () -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var shakeProgress: CGFloat = 1

    private var layout: IslandSurfaceLayout {
        IslandSurfaceLayout.resolve(state: state, model: model)
    }

    private var effectiveGlassStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var isGlassActive: Bool {
        GlassSettings.isGlassActive(effectiveGlassStyle, reduceTransparency: reduceTransparency)
    }

    private var notchHeight: CGFloat {
        max(model.screen.notchHeight, 32)
    }

    private var isNotchExtended: Bool {
        layout.isHardwareNotch && layout.contentHeight > notchHeight + 1
    }

    private var palette: IslandPalette {
        if layout.isHardwareNotch && !isNotchExtended {
            return .dark
        }
        return IslandPalette.resolve(colorScheme: colorScheme, glassActive: isGlassActive)
    }

    private var hasNudge: Bool {
        !state.nudge.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var trimmedError: String {
        state.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedAction: String {
        state.actionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNudge: String {
        state.nudge.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var faceInputs: FaceInputs {
        FaceInputs(
            phase: state.phase,
            micClosed: state.micClosed,
            micLevel: state.micLevel,
            outLevel: state.outLevel,
            dragging: model.isDragging
        )
    }

    private func face(_ facePalette: IslandPalette) -> some View {
        FridayFace(inputs: faceInputs, palette: facePalette, reduceMotion: reduceMotion)
    }

    private var hasTrailingStatus: Bool {
        state.phase != .idle || hasNudge
    }

    private var showsLiveDot: Bool {
        switch state.phase {
        case .idle, .error: return false
        case .listening: return !state.micClosed
        case .connecting, .thinking, .speaking, .acting: return true
        }
    }

    private func liveDot(_ dotPalette: IslandPalette, size: CGFloat = 7) -> some View {
        LiveDot(
            color: dotPalette.accent(for: state.phase, micClosed: state.micClosed),
            level: state.phase == .speaking ? state.outLevel : state.micLevel,
            reduceMotion: reduceMotion,
            size: size
        )
    }

    private var accentColor: Color {
        if model.isDragging && model.isHoveringNotchTarget {
            return palette.accentSystem
        }
        if state.phase != .idle {
            return palette.accent(for: state.phase, micClosed: state.micClosed)
        }
        if hasNudge {
            return palette.accentNudge
        }
        return .clear
    }

    var body: some View {
        ZStack(alignment: .top) {
            surfaceBackground

            contentLayer
                .frame(width: layout.contentWidth, height: layout.contentHeight, alignment: .top)
        }
        .frame(width: layout.totalWidth, height: layout.contentHeight, alignment: .top)
        .modifier(
            IslandShakeEffect(
                amplitude: reduceMotion ? 0 : 6.0,
                shakes: 3,
                progress: shakeProgress
            )
        )
        .animation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.hoverSpring, value: model.isHovered)
        .animation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.expandSpring, value: state.phase)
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
        withAnimation(.easeOut(duration: 0.42)) {
            shakeProgress = 1
        }
    }

    @ViewBuilder
    private var surfaceBackground: some View {
        if layout.isHardwareNotch && isNotchExtended && isGlassActive {
            let extensionH = max(0, layout.contentHeight - notchHeight)
            let capShape = NotchShape(topCornerRadius: layout.topCornerRadius, bottomCornerRadius: 0)
            let lowerShape = UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: layout.bottomCornerRadius,
                bottomTrailingRadius: layout.bottomCornerRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            VStack(spacing: 0) {
                capShape
                    .fill(IslandTheme.Colors.surface)
                    .frame(width: layout.totalWidth, height: notchHeight)

                FridayGlassSurface(
                    shape: lowerShape,
                    style: effectiveGlassStyle,
                    clarity: glassClarity,
                    fallbackFill: IslandTheme.Colors.surface,
                    fallbackBorder: IslandTheme.Colors.rimNeutral,
                    interactive: model.isHovered || state.showsOnboarding,
                    accentGlow: accentColor,
                    accentGlowStrength: state.phase == .error ? 0.16 : 0.10,
                    showsSpecularBorder: false
                )
                .frame(width: layout.contentWidth, height: extensionH)
            }
        } else if layout.isHardwareNotch {
            let shape = NotchShape(
                topCornerRadius: layout.topCornerRadius,
                bottomCornerRadius: layout.bottomCornerRadius
            )
            let contour = NotchContourShape(
                topCornerRadius: layout.topCornerRadius,
                bottomCornerRadius: layout.bottomCornerRadius
            )
            ZStack {
                shape.fill(IslandTheme.Colors.surface)

                if accentColor != .clear {
                    shape.fill(
                        RadialGradient(
                            colors: [accentColor.opacity(state.phase == .error ? 0.16 : 0.10), Color.clear],
                            center: UnitPoint(x: 0.5, y: 1.0),
                            startRadius: 2,
                            endRadius: layout.contentWidth * 0.5
                        )
                    )
                }

                contour.stroke(
                    LinearGradient(
                        stops: [
                            .init(color: IslandTheme.Colors.rimSubtle, location: 0),
                            .init(color: IslandTheme.Colors.rimNeutral, location: 0.35),
                            .init(color: accentColor == .clear ? IslandTheme.Colors.rimNeutral : accentColor.opacity(0.45), location: 0.5),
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
            let shape = RoundedRectangle(cornerRadius: layout.bottomCornerRadius, style: .continuous)
            ZStack {
                FridayGlassSurface(
                    shape: shape,
                    style: effectiveGlassStyle,
                    clarity: glassClarity,
                    fallbackFill: IslandTheme.Colors.surface,
                    fallbackBorder: model.isHoveringNotchTarget ? IslandTheme.Colors.accentSystem : IslandTheme.Colors.rimNeutral,
                    fallbackBorderWidth: model.isHoveringNotchTarget ? 1.4 : 0.8,
                    interactive: model.isHovered || state.showsOnboarding,
                    accentGlow: accentColor,
                    accentGlowStrength: state.phase == .error ? 0.22 : 0.12
                )

                if model.isHoveringNotchTarget && isGlassActive {
                    shape.strokeBorder(palette.accentSystem, lineWidth: 1.5)
                }
            }
        }
    }

    @ViewBuilder
    private var contentLayer: some View {
        if model.isDragging {
            draggingDropContent
        } else if state.showsOnboarding {
            onboardingContent
        } else if model.isHovered {
            hoverActionContent
        } else if layout.isHardwareNotch {
            hardwareNotchCompactContent
        } else if layout.isFakeNotch {
            fakeNotchCompactContent
        } else {
            floatingDropCompactContent
        }
    }

    private var draggingDropContent: some View {
        face(palette)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hoverActionContent: some View {
        VStack(spacing: 0) {
            if layout.isHardwareNotch {
                Color.clear.frame(height: notchHeight)
            }

            hoverActionRow
                .padding(.top, layout.isHardwareNotch ? 5 : 7)
                .padding(.horizontal, IslandTheme.Spacing.sm)

            Text(hoverLabelText)
                .font(IslandTheme.Typography.microLabel)
                .foregroundStyle(hoverLabelColor)
                .lineLimit(1)
                .frame(height: 15)
                .padding(.top, 2)

            if layout.showsExtraHoverInfo {
                hoverExtraStrip
                    .padding(.top, 3)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.bottom, 5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var hoverActionRow: some View {
        if #available(macOS 26, *), isGlassActive {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(DropAction.allCases, id: \.self) { action in
                        hoverActionButton(for: action)
                    }
                }
            }
        } else {
            HStack(spacing: 6) {
                ForEach(DropAction.allCases, id: \.self) { action in
                    hoverActionButton(for: action)
                }
            }
        }
    }

    private var hoverLabelText: String {
        if let hovered = model.hoveredAction {
            return hovered.title
        }
        switch state.phase {
        case .idle:
            return "Friday"
        case .connecting:
            return "Connecting"
        case .listening:
            return state.micClosed ? "Muted" : "Listening"
        case .thinking:
            return "Thinking"
        case .speaking:
            return "Speaking"
        case .acting:
            return "Working"
        case .error:
            return "Error"
        }
    }

    private var hoverLabelColor: Color {
        if let hovered = model.hoveredAction {
            return hovered.accent(in: palette).opacity(0.96)
        }
        return palette.textSecondary
    }

    private func hoverActionButton(for action: DropAction) -> some View {
        let isFocused = model.hoveredAction == action
        let showNudgeBadge = action == .chat && hasNudge
        let actionAccent = action.accent(in: palette)
        return Button {
            state.perform(action)
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(isFocused ? palette.surfaceRowHover : palette.surfaceRow)
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                isFocused ? actionAccent.opacity(0.60) : palette.rimSubtle,
                                lineWidth: 0.75
                            )
                    )
                    .frame(width: 36, height: 32)
                    .overlay(
                        Image(systemName: action.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isFocused ? actionAccent : palette.textPrimary)
                    )

                if showNudgeBadge {
                    Circle()
                        .fill(palette.accentNudge)
                        .frame(width: 6.5, height: 6.5)
                        .offset(x: -3, y: 3)
                }
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(isFocused ? 1.05 : 1.0)
        .animation(IslandTheme.Motion.contentFade, value: isFocused)
        .onHover { inside in
            if inside {
                model.hoveredAction = action
            } else if model.hoveredAction == action {
                model.hoveredAction = nil
            }
        }
    }

    @ViewBuilder
    private var hoverExtraStrip: some View {
        if state.phase == .error && !trimmedError.isEmpty {
            HStack(spacing: 5) {
                Circle()
                    .fill(palette.accentError)
                    .frame(width: 6, height: 6)
                Text(trimmedError)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.accentErrorLight)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else if hasNudge {
            Button {
                state.perform(.chat)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.accentNudge)
                        .frame(width: 6, height: 6)
                    Text(trimmedNudge)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.plain)
        } else if state.phase == .acting && !trimmedAction.isEmpty {
            HStack(spacing: 5) {
                ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 11, palette: palette)
                Text(trimmedAction)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var hardwareNotchCompactContent: some View {
        let notchW = model.screen.notchWidth
        let notchH = notchHeight
        let wingW = max(0, (layout.contentWidth - notchW) * 0.5)

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                if wingW > 4 {
                    face(.dark)
                        .frame(width: wingW, height: notchH, alignment: .center)
                }

                Color.clear.frame(width: min(notchW, layout.contentWidth))

                if wingW > 4 {
                    Color.clear
                        .frame(width: wingW, height: notchH)
                        .overlay { trailingWing(palette: .dark) }
                }
            }
            .frame(height: notchH)

            if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.accentError)
                        .frame(width: 6, height: 6)
                    Text(trimmedError)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.accentErrorLight)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, IslandTheme.Spacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private func trailingWing(palette wingPalette: IslandPalette) -> some View {
        switch state.phase {
        case .idle:
            if hasNudge {
                NudgeDotView(reduceMotion: reduceMotion, palette: wingPalette)
            }
        case .listening:
            if state.micClosed {
                Text("Muted")
                    .font(IslandTheme.Typography.wingLabel)
                    .foregroundStyle(wingPalette.accentMuted)
                    .lineLimit(1)
            } else {
                liveDot(wingPalette)
            }
        case .connecting, .thinking, .speaking:
            liveDot(wingPalette)
        case .acting:
            if state.runningTasks > 0 {
                compactTaskBadge(count: state.runningTasks, palette: wingPalette)
            } else {
                ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 12, palette: wingPalette)
            }
        case .error:
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(wingPalette.accentErrorLight)
        }
    }

    private var fakeNotchCompactContent: some View {
        HStack(spacing: IslandTheme.Spacing.sm) {
            face(palette)
                .frame(width: 34, height: IslandTheme.Size.fakeNotchHeight - 4)
            if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                Text(trimmedError)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.accentErrorLight)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if hasTrailingStatus {
                Spacer(minLength: 4)
                trailingWing(palette: palette)
            }
        }
        .padding(.horizontal, hasTrailingStatus ? IslandTheme.Spacing.md : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var floatingDropCompactContent: some View {
        let d = IslandTheme.Size.dropDiameter
        return HStack(spacing: 2) {
            face(palette)
                .frame(width: d, height: d)
                .overlay(alignment: .bottom) {
                    if showsLiveDot {
                        liveDot(palette, size: 4.5)
                            .offset(y: 3)
                    }
                }
            if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                Text(trimmedError)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.accentErrorLight)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 10)
            } else if state.phase == .listening && state.micClosed {
                Text("Muted")
                    .font(IslandTheme.Typography.wingLabel)
                    .foregroundStyle(palette.accentMuted)
                    .lineLimit(1)
                    .padding(.trailing, 10)
            } else if state.phase == .acting && state.runningTasks > 0 {
                compactTaskBadge(count: state.runningTasks, palette: palette)
                    .padding(.trailing, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            if state.phase == .idle && hasNudge {
                NudgeDotView(reduceMotion: reduceMotion, size: 7.5, palette: palette)
                    .padding(.top, 3)
                    .padding(.trailing, 3)
            }
        }
    }

    private func compactTaskBadge(count: Int, palette badgePalette: IslandPalette) -> some View {
        Text("\(count)")
            .font(IslandTheme.Typography.badge)
            .foregroundStyle(badgePalette.accentSystemLight)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(badgePalette.surfaceBadge)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(badgePalette.surfaceBadgeStroke, lineWidth: 0.6)
                    )
            )
    }

    private var onboardingContent: some View {
        let doneCount = state.onboarding.filter(\.done).count
        let total = state.onboarding.count
        let hint = state.onboardingHint.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm) {
            if layout.isHardwareNotch {
                Color.clear.frame(height: notchHeight)
            }

            HStack {
                HStack(spacing: 6) {
                    face(palette)
                        .frame(width: 24, height: 20)
                    Text("Set up Friday")
                        .font(IslandTheme.Typography.panelTitle)
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer()

                Text("\(doneCount)/\(total)")
                    .font(IslandTheme.Typography.badge)
                    .foregroundStyle(doneCount == total ? palette.accentSuccess : palette.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(doneCount == total ? palette.accentSuccess.opacity(0.18) : palette.surfaceBadge)
                    )
            }
            .padding(.horizontal, IslandTheme.Spacing.md)
            .padding(.top, layout.isHardwareNotch ? 6 : IslandTheme.Spacing.md)

            VStack(spacing: 6) {
                ForEach(state.onboarding) { item in
                    onboardingRow(item)
                }
            }
            .padding(.horizontal, IslandTheme.Spacing.md)

            if !hint.isEmpty {
                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 1)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.top, 2)

                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.accentSystemLight)
                    Text(hint)
                        .font(IslandTheme.Typography.hint)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, IslandTheme.Spacing.md)
                .padding(.bottom, IslandTheme.Spacing.md)
            } else {
                Spacer().frame(height: IslandTheme.Spacing.sm)
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: HeightPreferenceKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(HeightPreferenceKey.self) { height in
            if height > 20 && abs(model.measuredOnboardingHeight - height) > 1 {
                model.measuredOnboardingHeight = ceil(height)
                onLayoutNeeded()
            }
        }
    }

    private func onboardingRow(_ item: OnboardingItem) -> some View {
        HStack(alignment: .center, spacing: IslandTheme.Spacing.sm) {
            ZStack {
                if item.done {
                    Circle()
                        .fill(palette.accentSuccess)
                        .frame(width: 18, height: 18)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.isLight ? Color.white : Color.black)
                } else {
                    Circle()
                        .strokeBorder(palette.rimNeutral, lineWidth: 1.5)
                        .frame(width: 18, height: 18)
                }
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(IslandTheme.Typography.rowTitle)
                    .foregroundStyle(item.done ? palette.textSecondary : palette.textPrimary)
                    .lineLimit(1)

                if !item.detail.isEmpty {
                    Text(item.detail)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.id == "memory" && !item.done {
                HStack(spacing: 5) {
                    Button {
                        state.onboardingAction("memory-skip")
                    } label: {
                        Text("Skip")
                            .font(IslandTheme.Typography.actionButton)
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.surfaceButton)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        state.onboardingAction("memory")
                    } label: {
                        Text(item.actionTitle?.isEmpty == false ? item.actionTitle! : "Yes")
                            .font(IslandTheme.Typography.actionButton)
                            .foregroundStyle(palette.primaryButtonText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.textPrimary)
                            )
                    }
                    .buttonStyle(.plain)
                }
            } else if let actionTitle = item.actionTitle, !actionTitle.isEmpty {
                Button {
                    state.onboardingAction(item.id)
                } label: {
                    Text(actionTitle)
                        .font(IslandTheme.Typography.actionButton)
                        .foregroundStyle(item.done ? palette.textSecondary : palette.primaryButtonText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(item.done ? palette.surfaceButton : palette.textPrimary)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                .fill(item.done ? palette.surfaceRowDone : palette.surfaceRow)
                .overlay(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                        .strokeBorder(
                            item.done ? palette.accentSuccess.opacity(0.24) : palette.rimSubtle,
                            lineWidth: 0.75
                        )
                )
        )
    }
}
