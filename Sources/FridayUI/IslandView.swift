import FridayChat
import SwiftUI

private struct HeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ComposerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = IslandTheme.Size.composerMinHeight
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PromptHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension DropAction {
    var tooltipTitle: String {
        switch self {
        case .talk: return "Talk"
        case .chat: return "Chat"
        case .dashboard: return "Dashboard"
        case .today: return "Today"
        }
    }
}

private struct LocalElapsedTimer: View {
    let since: Date
    var compact: Bool = true

    var body: some View {
        TimelineView(.periodic(from: since, by: 1.0)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(since)))
            let text = String(format: "%d:%02d", elapsed / 60, elapsed % 60)
            Text(text)
                .font(compact ? .system(size: 10, weight: .semibold, design: .rounded).monospacedDigit() : IslandTheme.Typography.rowDetail.monospacedDigit())
                .foregroundStyle(IslandTheme.Colors.accentNudge)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct IslandRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let onLayoutNeeded: () -> Void
    let onFaceClick: () -> Void
    let onNudgeClick: () -> Void
    let onHoverActionChanged: (DropAction?) -> Void
    let onCloseCompose: () -> Void
    let onPromptPreviewHover: (Bool) -> Void
    let onPromptExpand: () -> Void
    let onPromptPin: () -> Void
    let onPromptCollapse: () -> Void
    let onPromptSelectIndex: (Int) -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var shakeProgress: CGFloat = 1

    private var layout: IslandSurfaceLayout {
        IslandSurfaceLayout.resolve(state: state, model: model)
    }

    private var effectiveGlassStyle: GlassStyle {
        GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency)
    }

    private var notchHeight: CGFloat {
        max(model.screen.notchHeight, 32)
    }

    private var palette: IslandPalette {
        .dark
    }

    private var hasNudge: Bool {
        !trimmedNudge.isEmpty
    }

    private var activePromptIndex: Int {
        guard !state.prompts.isEmpty else { return 0 }
        return min(max(0, model.selectedPromptIndex), state.prompts.count - 1)
    }

    private var activePrompt: IslandPromptItem? {
        guard !state.prompts.isEmpty else { return nil }
        return state.prompts[activePromptIndex]
    }

    private var showsPromptOverlay: Bool {
        activePrompt != nil && model.canvasMode == .prompt && !model.isComposing && !model.isHovered && !state.showsOnboarding && !model.isOrb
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
            phase: state.phase.facePhase,
            micClosed: state.micClosed,
            micLevel: state.micLevel,
            outLevel: state.outLevel,
            dragging: model.isDragging,
            travel: model.travel,
            awake: model.isPointerOver || model.isHovered || model.isComposing || model.isPromptExpanded || model.isFlying,
            cheer: state.onboardingCheer || model.throwCheer
        )
    }

    private func face() -> some View {
        FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: IslandPointerGaze.vector)
    }

    private var showsMeter: Bool {
        switch state.phase {
        case .idle, .error: return false
        case .connecting, .listening, .thinking, .speaking, .acting: return true
        }
    }

    private func meter(size: CGFloat = 7) -> some View {
        LevelMeter(
            color: palette.accent(for: state.phase, micClosed: state.micClosed),
            level: state.phase == .speaking ? state.outLevel : state.micLevel,
            muted: state.phase == .listening && state.micClosed,
            reduceMotion: reduceMotion,
            size: size
        )
    }

    private var accentColor: Color {
        if state.phase != .idle {
            return palette.accent(for: state.phase, micClosed: state.micClosed)
        }
        if let prompt = activePrompt {
            return PromptVisualTokens.dotColor(for: prompt, palette: palette)
        }
        if hasNudge {
            return palette.accentNudge
        }
        return .clear
    }

    private var dropEdgeForShape: DropEdge {
        if layout.isHardwareNotch || layout.isFakeNotch { return .notch }
        return model.placement.edge
    }

    private var bubbleItems: [DropBubbleItem] {
        var rows = state.chat.map {
            DropBubbleItem(id: $0.id.uuidString, fromUser: $0.fromUser, text: $0.text, isNudge: false)
        }
        let nudge = trimmedNudge
        if !nudge.isEmpty && !rows.contains(where: { !$0.fromUser && $0.text == nudge }) {
            rows.append(DropBubbleItem(id: "proactive-nudge", fromUser: false, text: nudge, isNudge: true))
        }
        return rows
    }

    private var showsBubbleStack: Bool {
        if model.isComposing || model.bubblesExiting {
            return !bubbleItems.isEmpty || state.chatReplying
        }
        return model.canvasMode == .nudge && hasNudge && !model.isHovered && !state.showsOnboarding && !model.isOrb
    }

    private var activeMorphAnimation: Animation {
        if reduceMotion { return IslandTheme.Motion.reducedMotion }
        if model.isComposing { return IslandTheme.Motion.composeOpenSpring }
        if model.lastTransitionWasClose && !model.isHovered { return IslandTheme.Motion.composeCloseSpring }
        return IslandTheme.Motion.hoverSpring
    }

    private var dropContainerAlignment: Alignment {
        if model.isOrb {
            return .center
        }
        if layout.isHardwareNotch || layout.isFakeNotch || model.placement.edge == .top {
            return .top
        }
        if model.placement.edge == .bottom {
            return .bottom
        }
        let anchorBottom = model.canvasMode == .compose || model.canvasMode == .nudge || model.canvasMode == .prompt
            ? layout.stackUp
            : layout.hoverGrowsUp
        if model.placement.edge == .right {
            return anchorBottom ? .bottomTrailing : .topTrailing
        }
        return anchorBottom ? .bottomLeading : .topLeading
    }

    private var dropEdgePadding: EdgeInsets {
        if layout.isVerticalEdge && (model.canvasMode == .hover || model.canvasMode == .compose || model.canvasMode == .nudge || model.canvasMode == .prompt) {
            let pad: CGFloat = model.canvasMode == .hover ? 12 : (model.canvasMode == .compose ? 6 : 4)
            let anchorBottom = model.canvasMode == .hover ? layout.hoverGrowsUp : layout.stackUp
            return anchorBottom
                ? EdgeInsets(top: 0, leading: 0, bottom: pad, trailing: 0)
                : EdgeInsets(top: pad, leading: 0, bottom: 0, trailing: 0)
        }
        return EdgeInsets()
    }

    private var dropContentAlignment: Alignment {
        if layout.isVerticalEdge && layout.hoverGrowsUp && !model.isComposing && !state.showsOnboarding {
            return .bottom
        }
        return .top
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.isComposing {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onCloseCompose()
                    }
            } else if showsPromptOverlay && model.isPromptExpanded {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onPromptCollapse()
                    }
            }

            if showsBubbleStack {
                bubbleStackOverlay
            } else if showsPromptOverlay, let prompt = activePrompt {
                promptOverlay(for: prompt)
            }

            ZStack(alignment: dropContainerAlignment) {
                dropBodyView
                    .padding(dropEdgePadding)
            }
            .frame(width: layout.panelSize.width, height: layout.panelSize.height, alignment: dropContainerAlignment)
            .animation((model.isOrb || model.travel != nil) ? nil : activeMorphAnimation, value: layout.dropWidth)
            .animation((model.isOrb || model.travel != nil) ? nil : activeMorphAnimation, value: layout.dropHeight)

            if model.isHovered, let tipAction = model.visibleTooltipAction {
                tooltipOverlay(for: tipAction)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: model.visibleTooltipAction)
            }
        }
        .frame(width: layout.panelSize.width, height: layout.panelSize.height, alignment: .topLeading)
        .modifier(
            IslandShakeEffect(
                amplitude: reduceMotion ? 0 : 6.0,
                shakes: 3,
                progress: shakeProgress
            )
        )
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

    private var orbScale: CGSize {
        guard model.isOrb, !reduceMotion else { return CGSize(width: 1, height: 1) }
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        if model.bounceSquash > 0.01 {
            let q = model.bounceSquash
            let nx = abs(model.bounceNormal.dx)
            let ny = abs(model.bounceNormal.dy)
            sx += (ny * 0.14 - nx * 0.18) * q
            sy += (nx * 0.14 - ny * 0.18) * q
        } else if model.isFlying {
            let spd = hypot(model.flightVelocity.dx, model.flightVelocity.dy)
            if spd > 420 {
                let amt = min(0.08, (spd - 420) / 3600)
                let ux = abs(model.flightVelocity.dx) / spd
                let uy = abs(model.flightVelocity.dy) / spd
                sx += (ux - uy) * amt
                sy += (uy - ux) * amt
            }
        }
        return CGSize(width: sx, height: sy)
    }

    private var dropBodyView: some View {
        let clipShape = DockedDropShape(
            edge: dropEdgeForShape,
            earRadius: model.isOrb ? 0 : layout.earRadius,
            outerCornerRadius: layout.outerCornerRadius
        )
        let scale = orbScale
        return ZStack(alignment: dropContentAlignment) {
            surfaceFill

            contentLayer
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: dropContentAlignment)
        }
        .clipShape(clipShape)
        .scaleEffect(x: scale.width, y: scale.height)
        .shadow(
            color: layout.isHardwareNotch ? .clear : Color.black.opacity(model.isOrb ? 0.45 : (model.isComposing ? 0.42 : 0.28)),
            radius: model.isOrb ? 7 : (model.isComposing ? 12 : 6),
            x: 0,
            y: model.isOrb ? 3 : (model.isComposing ? 4 : 2)
        )
        .frame(width: layout.dropWidth, height: layout.dropHeight, alignment: dropContentAlignment)
    }

    @ViewBuilder
    private var surfaceFill: some View {
        if model.isOrb {
            Circle()
                .fill(IslandTheme.Colors.surface)
                .overlay(
                    Circle()
                        .strokeBorder(
                            model.throwCheer
                                ? AnyShapeStyle(palette.accentSuccess)
                                : AnyShapeStyle(LinearGradient(
                                    colors: [Color.white.opacity(0.34), Color.white.opacity(0.12)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )),
                            lineWidth: model.throwCheer ? 1.5 : 1.0
                        )
                )
        } else {
            let shape = DockedDropShape(
                edge: dropEdgeForShape,
                earRadius: layout.earRadius,
                outerCornerRadius: layout.outerCornerRadius
            )
            let contour = DockedDropContourShape(
                edge: dropEdgeForShape,
                earRadius: layout.earRadius,
                outerCornerRadius: layout.outerCornerRadius
            )
            ZStack {
                shape.fill(IslandTheme.Colors.surface)

                if accentColor != .clear && !model.isComposing {
                    shape.fill(
                        RadialGradient(
                            colors: [accentColor.opacity(state.phase == .error ? 0.16 : 0.10), Color.clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: max(layout.dropWidth, layout.dropHeight) * 0.55
                        )
                    )
                }

                if model.isComposing || layout.isHardwareNotch || state.showsOnboarding {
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
                } else {
                    contour.stroke(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                }
            }
        }
    }

    @ViewBuilder
    private var contentLayer: some View {
        if model.isOrb {
            draggingDropContent
        } else if state.showsOnboarding {
            onboardingContent
        } else if model.isComposing {
            composeContent
        } else if model.isHovered {
            hoverContent
        } else if layout.isHardwareNotch {
            hardwareNotchCompactContent
        } else {
            dockedCompactContent
        }
    }

    private var draggingDropContent: some View {
        face()
            .frame(width: 34, height: 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var composeContent: some View {
        let shown = model.composeContentShown
        let topPad: CGFloat = layout.isHardwareNotch ? notchHeight : (layout.isVerticalEdge ? layout.earRadius : 0)
        let bottomPad: CGFloat = layout.isVerticalEdge ? layout.earRadius : 0
        let sidePad: CGFloat = layout.isVerticalEdge ? 0 : layout.earRadius

        return VStack(spacing: 0) {
            if topPad > 0 {
                Color.clear.frame(height: topPad)
            }

            DropComposerBar(
                state: state,
                model: model,
                faceInputs: faceInputs,
                reduceMotion: reduceMotion,
                onSend: { text in
                    state.sendChat(text)
                },
                onClose: onCloseCompose,
                onOpenDashboard: {
                    onCloseCompose()
                    state.perform(.dashboard)
                },
                onOpenChatWindow: {
                    onCloseCompose()
                    state.openChatWindow()
                },
                onNewChat: {
                    state.newChat()
                }
            )
            .padding(.horizontal, sidePad)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ComposerHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(ComposerHeightKey.self) { height in
                let clamped = max(IslandTheme.Size.composerMinHeight, min(140, ceil(height)))
                if abs(model.measuredComposerHeight - clamped) > 1 {
                    model.measuredComposerHeight = clamped
                    onLayoutNeeded()
                }
            }
            .opacity(shown ? 1 : 0)
            .blur(radius: reduceMotion ? 0 : (shown ? 0 : 6))
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .easeOut(duration: shown ? IslandTheme.Motion.contentFadeIn : IslandTheme.Motion.contentExit),
                value: shown
            )
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .easeOut(duration: shown ? IslandTheme.Motion.contentBlurIn : IslandTheme.Motion.contentExit),
                value: shown
            )

            if bottomPad > 0 {
                Color.clear.frame(height: bottomPad)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var bubbleStackOverlay: some View {
        let isNudgeOnly = !model.isComposing && !model.bubblesExiting
        let rows: [DropBubbleItem] = isNudgeOnly
            ? [DropBubbleItem(id: "proactive-nudge", fromUser: false, text: trimmedNudge, isNudge: true)]
            : bubbleItems

        let stackX: CGFloat = {
            let stackVisualW = layout.bubbleColumnWidth + 36
            if layout.isVerticalEdge {
                return model.placement.edge == .right
                    ? (layout.panelSize.width - stackVisualW)
                    : 0
            }
            return (layout.panelSize.width - stackVisualW) * 0.5
        }()

        let stackFrameY: CGFloat = layout.stackUp
            ? 2
            : (layout.dropOriginInPanel.y + layout.dropHeight + IslandTheme.Spacing.bubbleStackOffset - 12)
        let stackHeight: CGFloat = layout.stackUp
            ? max(44, layout.dropOriginInPanel.y - IslandTheme.Spacing.bubbleStackOffset + 12)
            : max(44, layout.panelSize.height - stackFrameY - 2)

        return VStack(spacing: 0) {
            if layout.stackUp { Spacer(minLength: 0) }
            DropBubbleStackView(
                items: rows,
                isReplying: isNudgeOnly ? false : state.chatReplying && !state.chatStreaming,
                actionText: state.chatAction,
                stackUp: layout.stackUp,
                visible: isNudgeOnly ? true : model.bubblesVisible,
                exiting: isNudgeOnly ? false : model.bubblesExiting,
                columnWidth: layout.bubbleColumnWidth,
                maxHeight: min(layout.bubbleMaxHeight + 36, stackHeight),
                glassStyle: effectiveGlassStyle,
                glassClarity: glassClarity,
                reduceMotion: reduceMotion,
                onTapNudge: {
                    if !model.isComposing {
                        onNudgeClick()
                    }
                },
                onDismissNudge: {
                    state.nudge = ""
                }
            )
            if !layout.stackUp { Spacer(minLength: 0) }
        }
        .frame(width: layout.bubbleColumnWidth + 36, height: stackHeight)
        .offset(x: stackX, y: stackFrameY)
    }

    private func promptOverlay(for prompt: IslandPromptItem) -> some View {
        let stackVisualW = layout.bubbleColumnWidth + 36
        let stackX: CGFloat = {
            if layout.isVerticalEdge {
                return model.placement.edge == .right
                    ? (layout.panelSize.width - stackVisualW)
                    : 0
            }
            return (layout.panelSize.width - stackVisualW) * 0.5
        }()

        let stackFrameY: CGFloat = layout.stackUp
            ? 2
            : (layout.dropOriginInPanel.y + layout.dropHeight + IslandTheme.Spacing.bubbleStackOffset - 10)
        let stackHeight: CGFloat = layout.stackUp
            ? max(44, layout.dropOriginInPanel.y - IslandTheme.Spacing.bubbleStackOffset + 10)
            : max(44, layout.panelSize.height - stackFrameY - 2)
        let horizontalAlignment: HorizontalAlignment = layout.isVerticalEdge
            ? (model.placement.edge == .right ? .trailing : .leading)
            : .center

        return VStack(alignment: horizontalAlignment, spacing: 0) {
            if layout.stackUp { Spacer(minLength: 0) }

            Group {
                if model.isPromptExpanded {
                    IslandPromptCardView(
                        item: prompt,
                        totalCount: state.prompts.count,
                        currentIndex: activePromptIndex,
                        columnWidth: layout.bubbleColumnWidth,
                        maxHeight: layout.bubbleMaxHeight,
                        stackUp: layout.stackUp,
                        glassStyle: effectiveGlassStyle,
                        glassClarity: glassClarity,
                        reduceMotion: reduceMotion,
                        onSelectIndex: onPromptSelectIndex,
                        onCollapse: onPromptCollapse,
                        onDismiss: {
                            state.dismissPrompt(prompt.id)
                        },
                        onFocusInput: onPromptPin,
                        onSubmit: { submission in
                            state.submitPrompt(submission)
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96, anchor: layout.stackUp ? .bottom : .top)))
                } else {
                    IslandPromptPreviewBubble(
                        item: prompt,
                        totalCount: state.prompts.count,
                        currentIndex: activePromptIndex,
                        columnWidth: layout.bubbleColumnWidth,
                        stackUp: layout.stackUp,
                        glassStyle: effectiveGlassStyle,
                        glassClarity: glassClarity,
                        reduceMotion: reduceMotion,
                        onHoverChanged: onPromptPreviewHover,
                        onExpand: onPromptExpand,
                        onDismiss: {
                            state.dismissPrompt(prompt.id)
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96, anchor: layout.stackUp ? .bottom : .top)))
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: PromptHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(PromptHeightKey.self) { height in
                let measured = ceil(height)
                if measured > 20 && abs(model.measuredPromptHeight - measured) > 1 {
                    model.measuredPromptHeight = measured
                    onLayoutNeeded()
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 14)
            .padding(.horizontal, 18)

            if !layout.stackUp { Spacer(minLength: 0) }
        }
        .frame(width: stackVisualW, height: stackHeight, alignment: layout.stackUp ? .bottom : .top)
        .offset(x: stackX, y: stackFrameY)
        .animation(reduceMotion ? IslandTheme.Motion.reducedMotion : IslandTheme.Motion.hoverSpring, value: model.isPromptExpanded)
    }

    @ViewBuilder
    private var hoverContent: some View {
        if layout.isHardwareNotch {
            hardwareNotchHoverContent
        } else if layout.isVerticalEdge {
            verticalEdgeHoverContent
        } else {
            horizontalEdgeHoverContent
        }
    }

    private var hardwareNotchHoverContent: some View {
        let notchW = model.screen.notchWidth
        let notchH = notchHeight
        let bodyW = layout.dropWidth - layout.earRadius * 2
        let wingW = max(0, (bodyW - notchW) * 0.5)

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                face()
                    .frame(width: 34, height: notchH - 4)
                    .contentShape(Rectangle())
                    .onTapGesture { onFaceClick() }
                    .frame(width: wingW, height: notchH, alignment: .center)

                Color.clear.frame(width: notchW)

                HStack(spacing: 2) {
                    ForEach(DropAction.allCases, id: \.self) { action in
                        hoverIconButton(for: action)
                    }
                }
                .frame(width: wingW, height: notchH, alignment: .center)
            }
            .padding(.horizontal, layout.earRadius)
            .frame(height: notchH)

            if layout.showsExtraHoverInfo {
                hoverExtraStrip
                    .padding(.horizontal, layout.earRadius + 12)
                    .frame(height: 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var verticalEdgeHoverContent: some View {
        VStack(spacing: 2) {
            if !layout.hoverGrowsUp {
                face()
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .onTapGesture { onFaceClick() }
                    .padding(.bottom, 4)
            }

            if layout.hoverGrowsUp {
                Spacer(minLength: 0)
            }

            ForEach(DropAction.allCases, id: \.self) { action in
                hoverIconButton(for: action)
            }

            if !layout.hoverGrowsUp {
                Spacer(minLength: 0)
            }

            if layout.hoverGrowsUp {
                face()
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .onTapGesture { onFaceClick() }
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, layout.earRadius + 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.hoverGrowsUp ? .bottom : .top)
    }

    private var horizontalEdgeHoverContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                face()
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
                    .onTapGesture { onFaceClick() }
                    .padding(.trailing, 4)

                ForEach(DropAction.allCases, id: \.self) { action in
                    hoverIconButton(for: action)
                }
            }
            .padding(.horizontal, layout.earRadius + 8)
            .frame(height: 36)

            if layout.showsExtraHoverInfo {
                hoverExtraStrip
                    .padding(.horizontal, layout.earRadius + 10)
                    .frame(height: 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func hoverIconButton(for action: DropAction) -> some View {
        let isFocused = model.hoveredAction == action
        let showNudgeBadge = action == .chat && hasNudge
        let iconVisible = model.hoverIconsShown

        return Button {
            onHoverActionChanged(nil)
            state.perform(action)
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                    .fill(isFocused ? IslandTheme.Colors.hoverIconFill : .clear)
                    .frame(width: IslandTheme.Size.hoverButton, height: IslandTheme.Size.hoverButton)
                    .overlay(
                        DropIcon(
                            kind: DropIconKind(action: action),
                            size: IslandTheme.Size.hoverIconGlyph,
                            lineWidth: 1.5
                        )
                        .foregroundStyle(isFocused ? Color.white : IslandTheme.Colors.hoverIcon)
                        .shadow(color: Color.black.opacity(0.55), radius: 1.5, x: 0, y: 0.5)
                    )

                if showNudgeBadge {
                    Circle()
                        .fill(palette.accentNudge)
                        .frame(width: 6, height: 6)
                        .offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(iconVisible ? 1 : 0)
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.14)
                : (iconVisible
                    ? .easeOut(duration: IslandTheme.Motion.hoverIconFadeIn).delay(IslandTheme.Motion.hoverIconFadeInDelay)
                    : .easeOut(duration: IslandTheme.Motion.hoverIconFadeOut)),
            value: iconVisible
        )
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .onHover { inside in
            if inside {
                onHoverActionChanged(action)
            } else if model.hoveredAction == action {
                onHoverActionChanged(nil)
            }
        }
    }

    @ViewBuilder
    private func tooltipOverlay(for action: DropAction) -> some View {
        let idx = CGFloat(DropAction.allCases.firstIndex(of: action) ?? 0)
        let tip = DropTooltipBadge(text: action.tooltipTitle)

        if layout.isVerticalEdge {
            let iconBlockTop = layout.dropOriginInPanel.y + layout.earRadius + 6 + (layout.hoverGrowsUp ? 0 : 34)
            let buttonCenterY = iconBlockTop + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            let isRight = model.placement.edge == .right
            let tipWidth: CGFloat = 104
            HStack {
                if isRight { Spacer(minLength: 0) }
                tip
                if !isRight { Spacer(minLength: 0) }
            }
            .frame(width: tipWidth)
            .position(
                x: isRight ? (layout.dropOriginInPanel.x - 6 - tipWidth * 0.5) : (layout.dropOriginInPanel.x + layout.dropWidth + 6 + tipWidth * 0.5),
                y: min(max(buttonCenterY, 16), layout.panelSize.height - 16)
            )
            .allowsHitTesting(false)
        } else if layout.isHardwareNotch {
            let bodyW = layout.dropWidth - layout.earRadius * 2
            let wingW = max(0, (bodyW - model.screen.notchWidth) * 0.5)
            let iconsTotalW: CGFloat = 4 * IslandTheme.Size.hoverButton + 3 * 2
            let rightWingStart = layout.dropOriginInPanel.x + layout.earRadius + wingW + model.screen.notchWidth
            let iconsStart = rightWingStart + (wingW - iconsTotalW) * 0.5
            let buttonCenterX = iconsStart + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            tip
                .position(
                    x: min(max(buttonCenterX, 54), layout.panelSize.width - 54),
                    y: layout.dropOriginInPanel.y + layout.dropHeight + 16
                )
                .allowsHitTesting(false)
        } else {
            let iconsTotalW: CGFloat = 4 * IslandTheme.Size.hoverButton + 3 * 2
            let rowTotalW: CGFloat = 32 + 4 + 2 + iconsTotalW
            let rowStart = layout.dropOriginInPanel.x + (layout.dropWidth - rowTotalW) * 0.5
            let buttonCenterX = rowStart + 38 + idx * IslandTheme.Size.hoverIconStep + IslandTheme.Size.hoverButton * 0.5
            let isBottom = model.placement.edge == .bottom
            tip
                .position(
                    x: min(max(buttonCenterX, 54), layout.panelSize.width - 54),
                    y: isBottom ? (layout.dropOriginInPanel.y - 16) : (layout.dropOriginInPanel.y + layout.dropHeight + 16)
                )
                .allowsHitTesting(false)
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
                onNudgeClick()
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
        } else if state.isLocalLoading, let since = state.localLoadingSince {
            HStack(spacing: 5) {
                NudgeDotView(reduceMotion: reduceMotion, size: 5.5, palette: palette)
                Text(state.localLoadingStatus.isEmpty ? "Loading local models…" : state.localLoadingStatus)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                LocalElapsedTimer(since: since, compact: false)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var hardwareNotchCompactContent: some View {
        let notchW = model.screen.notchWidth
        let notchH = notchHeight
        let bodyW = layout.dropWidth - layout.earRadius * 2
        let wingW = max(0, (bodyW - notchW) * 0.5)

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                if wingW > 4 {
                    face()
                        .scaleEffect(model.isPointerOver ? 1.08 : 1.0)
                        .animation(.spring(duration: 0.3, bounce: 0.2), value: model.isPointerOver)
                        .frame(width: wingW, height: notchH, alignment: .center)
                }

                Color.clear.frame(width: min(notchW, bodyW))

                if wingW > 4 {
                    Color.clear
                        .frame(width: wingW, height: notchH)
                        .overlay { trailingWing }
                }
            }
            .padding(.horizontal, layout.earRadius)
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
                .padding(.horizontal, layout.earRadius + IslandTheme.Spacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var dockedCompactContent: some View {
        let isVertical = layout.isVerticalEdge
        let padH: CGFloat = isVertical ? 0 : layout.earRadius
        let padV: CGFloat = isVertical ? layout.earRadius : 0

        return Group {
            if isVertical && state.phase == .idle && state.isLocalLoading, let since = state.localLoadingSince {
                VStack(spacing: 3) {
                    face()
                        .frame(width: 28, height: 24)
                        .scaleEffect(model.isPointerOver ? 1.08 : 1.0)
                        .animation(.spring(duration: 0.3, bounce: 0.2), value: model.isPointerOver)
                    LocalElapsedTimer(since: since, compact: true)
                }
            } else {
                HStack(spacing: 6) {
                    face()
                        .frame(width: 32, height: 28)
                        .scaleEffect(model.isPointerOver ? 1.08 : 1.0)
                        .animation(.spring(duration: 0.3, bounce: 0.2), value: model.isPointerOver)
                        .overlay(alignment: .bottom) {
                            if showsMeter {
                                meter(size: 4.5)
                                    .offset(y: 4)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if state.phase == .idle, let prompt = activePrompt {
                                NudgeDotView(
                                    reduceMotion: reduceMotion,
                                    size: 6.5,
                                    palette: palette,
                                    color: PromptVisualTokens.dotColor(for: prompt, palette: palette)
                                )
                                .offset(x: 3, y: -2)
                            }
                        }

                    if state.phase == .error && model.showsBriefError && !trimmedError.isEmpty {
                        Text(trimmedError)
                            .font(IslandTheme.Typography.rowDetail)
                            .foregroundStyle(palette.accentErrorLight)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if state.phase == .idle && state.isLocalLoading, let since = state.localLoadingSince {
                        HStack(spacing: 3) {
                            NudgeDotView(reduceMotion: reduceMotion, size: 4.5, palette: palette)
                            LocalElapsedTimer(since: since, compact: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, padH + (state.phase != .idle ? 6 : 0))
        .padding(.vertical, padV)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var trailingWing: some View {
        switch state.phase {
        case .idle:
            if let prompt = activePrompt {
                NudgeDotView(
                    reduceMotion: reduceMotion,
                    palette: palette,
                    color: PromptVisualTokens.dotColor(for: prompt, palette: palette)
                )
            } else if hasNudge {
                NudgeDotView(reduceMotion: reduceMotion, palette: palette)
            } else if state.isLocalLoading, let since = state.localLoadingSince {
                HStack(spacing: 3) {
                    NudgeDotView(reduceMotion: reduceMotion, size: 4.5, palette: palette)
                    LocalElapsedTimer(since: since, compact: true)
                }
            }
        case .connecting, .listening, .thinking, .speaking:
            meter()
        case .acting:
            ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 12, palette: palette)
        case .error:
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(palette.accentErrorLight)
        }
    }

    private var onboardingContent: some View {
        let sidePad = layout.isVerticalEdge ? 0 : layout.earRadius
        let topPad = layout.isHardwareNotch ? notchHeight : (layout.isVerticalEdge ? layout.earRadius : 0)
        let botPad = layout.isVerticalEdge ? layout.earRadius : 0

        return VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm) {
            if topPad > 0 {
                Color.clear.frame(height: topPad)
            }

            if state.onboardingCheer {
                face()
                    .frame(width: 96, height: 72)
                    .frame(maxWidth: .infinity)
                    .padding(.top, layout.isHardwareNotch ? 6 : IslandTheme.Spacing.md)
            } else {
            HStack {
                HStack(spacing: 6) {
                    face()
                        .frame(width: 24, height: 20)
                    Text("Set up")
                        .font(IslandTheme.Typography.panelTitle)
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer()

                Button("Skip") { state.onboardingAction("skip-onboarding") }
                    .buttonStyle(.plain)
                    .font(IslandTheme.Typography.actionButton)
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, sidePad + IslandTheme.Spacing.md)
            .padding(.top, layout.isHardwareNotch ? 6 : IslandTheme.Spacing.md)

            VStack(spacing: 6) {
                ForEach(state.onboarding) { item in
                    onboardingRow(item)
                        .contentShape(Rectangle())
                        .onTapGesture { state.onboardingAction(item.id) }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.spring(duration: 0.35, bounce: 0.15), value: state.onboarding.map(\.id))
            .padding(.horizontal, sidePad + IslandTheme.Spacing.md)
            }

            Spacer().frame(height: botPad + IslandTheme.Spacing.sm)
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
                        .foregroundStyle(Color.black)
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

            if let actionTitle = item.actionTitle, !actionTitle.isEmpty {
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
