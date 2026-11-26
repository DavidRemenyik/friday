import AppKit
import SwiftUI

struct DropBubbleItem: Identifiable, Equatable {
    let id: String
    let fromUser: Bool
    let text: String
    let isNudge: Bool
}

struct DropComposerBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let faceInputs: FaceInputs
    let reduceMotion: Bool
    let onSend: (String) -> Void
    let onClose: () -> Void
    let onOpenWindow: () -> Void
    let onOpenDashboard: () -> Void
    let onNewChat: () -> Void

    @FocusState private var inputFocused: Bool
    @State private var hoveredTool: String?

    private var canSend: Bool {
        !model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsActionButtons: Bool {
        !canSend && !state.chatReplying
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            FridayFace(inputs: faceInputs, palette: .dark, reduceMotion: reduceMotion)
                .frame(width: 28, height: 28)
                .padding(.bottom, 4)

            ZStack(alignment: .leading) {
                if model.composeDraft.isEmpty {
                    Text(state.chatReplying ? "Friday is replying…" : "Ask Friday")
                        .font(IslandTheme.Typography.composerInput)
                        .foregroundStyle(IslandTheme.Colors.composerPlaceholder)
                        .lineLimit(1)
                        .padding(.vertical, 7)
                        .allowsHitTesting(false)
                }

                TextField("", text: $model.composeDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(IslandTheme.Typography.composerInput)
                    .lineSpacing(5)
                    .lineLimit(1...5)
                    .foregroundStyle(Color.white)
                    .tint(IslandTheme.Colors.accentSystem)
                    .focused($inputFocused)
                    .padding(.vertical, 7)
                    .onKeyPress(.return) {
                        if NSEvent.modifierFlags.contains(.shift) {
                            return .ignored
                        }
                        submitDraft()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        onClose()
                        return .handled
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsActionButtons {
                HStack(spacing: 2) {
                    if !state.chat.isEmpty {
                        composerIconButton(kind: .newChat, label: "New chat", action: onNewChat)
                    }
                    composerIconButton(kind: .dashboard, label: "Dashboard", action: onOpenDashboard)
                    composerIconButton(kind: .openWindow, label: "Open in a window", action: onOpenWindow)
                }
                .padding(.bottom, 4)
            }

            Button(action: submitDraft) {
                Circle()
                    .fill(canSend ? IslandTheme.Colors.accentSystem : IslandTheme.Colors.composerSendIdleFill)
                    .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                    .overlay(
                        DropIcon(kind: .sendArrow, size: 14, lineWidth: 2.0)
                            .foregroundStyle(canSend ? IslandTheme.Colors.composerSendReadyInk : IslandTheme.Colors.composerActionIcon)
                    )
            }
            .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
            .disabled(!canSend)
            .padding(.bottom, 4)
            .help("Send")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onAppear {
            if model.shouldFocusComposeInput {
                DispatchQueue.main.async {
                    inputFocused = true
                }
            }
        }
        .onChange(of: model.composeFocusTick) { _, _ in
            if model.shouldFocusComposeInput {
                inputFocused = true
            }
        }
    }

    private func composerIconButton(kind: DropIconKind, label: String, action: @escaping () -> Void) -> some View {
        let hovered = hoveredTool == label
        return Button(action: action) {
            Circle()
                .fill(hovered ? IslandTheme.Colors.composerActionHoverFill : .clear)
                .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                .overlay(
                    DropIcon(kind: kind, size: 13, lineWidth: 1.65)
                        .foregroundStyle(hovered ? Color.white : IslandTheme.Colors.composerActionIcon)
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                if inside {
                    hoveredTool = label
                } else if hoveredTool == label {
                    hoveredTool = nil
                }
            }
        }
        .help(label)
    }

    private func submitDraft() {
        let trimmed = model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.composeDraft = ""
        onSend(trimmed)
    }
}

struct DropBubbleStackView: View {
    let items: [DropBubbleItem]
    let isReplying: Bool
    let actionText: String
    let stackUp: Bool
    let visible: Bool
    let exiting: Bool
    let columnWidth: CGFloat
    let maxHeight: CGFloat
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onTapNudge: (() -> Void)?
    let onDismissNudge: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollViewReader { proxy in
            let scroll = ScrollView(.vertical) {
                VStack(spacing: IslandTheme.Spacing.bubbleGap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let pendingOffset = (stackUp && isReplying) ? 1 : 0
                        let staggerIndex = stackUp ? (max(0, items.count - 1 - index) + pendingOffset) : index
                        DropGlassBubbleRow(
                            item: item,
                            maxBubbleWidth: columnWidth * 0.86,
                            stackUp: stackUp,
                            staggerIndex: staggerIndex,
                            visible: visible,
                            exiting: exiting,
                            glassStyle: glassStyle,
                            glassClarity: glassClarity,
                            reduceMotion: reduceMotion,
                            onTapNudge: onTapNudge,
                            onDismissNudge: onDismissNudge
                        )
                        .id(item.id)
                    }

                    if isReplying {
                        DropPendingReplyPill(
                            actionText: actionText,
                            maxWidth: columnWidth * 0.86,
                            stackUp: stackUp,
                            staggerIndex: stackUp ? 0 : items.count,
                            visible: visible,
                            exiting: exiting,
                            glassStyle: glassStyle,
                            glassClarity: glassClarity,
                            reduceMotion: reduceMotion
                        )
                        .id("drop-pending-reply")
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 18)
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .scrollClipDisabled(true)
            .background(Color.clear)

            Group {
                if #available(macOS 26, *) {
                    scroll.scrollEdgeEffectHidden(true, for: .all)
                } else {
                    scroll
                }
            }
            .frame(width: columnWidth + 36)
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: items.count) { _, _ in
                scrollToLatest(proxy)
            }
            .onChange(of: isReplying) { _, _ in
                scrollToLatest(proxy)
            }
            .onAppear {
                scrollToLatest(proxy)
            }
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if isReplying {
            proxy.scrollTo("drop-pending-reply", anchor: .bottom)
        } else if let last = items.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

private struct DropGlassBubbleRow: View {
    let item: DropBubbleItem
    let maxBubbleWidth: CGFloat
    let stackUp: Bool
    let staggerIndex: Int
    let visible: Bool
    let exiting: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onTapNudge: (() -> Void)?
    let onDismissNudge: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isDark: Bool { colorScheme == .dark }

    private var effectiveGlass: GlassStyle {
        GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: IslandTheme.Radius.bubble,
            bottomLeadingRadius: item.fromUser ? IslandTheme.Radius.bubble : IslandTheme.Radius.bubbleTail,
            bottomTrailingRadius: item.fromUser ? IslandTheme.Radius.bubbleTail : IslandTheme.Radius.bubble,
            topTrailingRadius: IslandTheme.Radius.bubble,
            style: .continuous
        )
    }

    private var renderedText: Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: item.text, options: options) {
            return Text(attributed)
        }
        return Text(item.text)
    }

    private var yOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        let sign: CGFloat = stackUp ? 1 : -1
        if exiting { return 14 * sign }
        return visible ? 0 : 18 * sign
    }

    private var scale: CGFloat {
        guard !reduceMotion else { return 1 }
        if exiting { return 0.94 }
        return visible ? 1.0 : 0.96
    }

    private var opacity: Double {
        if exiting { return 0 }
        return visible ? 1 : 0
    }

    private var bubbleAnimation: Animation {
        if reduceMotion {
            return .easeOut(duration: 0.16)
        }
        if exiting {
            return IslandTheme.Motion.bubbleExitCurve
                .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleExitStagger)
        }
        return IslandTheme.Motion.bubbleMoveSpring
            .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleEnterStagger)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: IslandTheme.Spacing.bubbleGap) {
            if item.fromUser { Spacer(minLength: 0) }

            HStack(alignment: .top, spacing: 6) {
                renderedText
                    .font(IslandTheme.Typography.bubbleText)
                    .lineSpacing(3)
                    .foregroundStyle(foregroundColor)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if item.isNudge, let onDismissNudge {
                    Button(action: onDismissNudge) {
                        DropIcon(kind: .close, size: 10, lineWidth: 1.6)
                            .foregroundStyle(foregroundColor.opacity(0.60))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 9)
            .padding(.horizontal, 13)
            .background(bubbleBackground)
            .frame(maxWidth: maxBubbleWidth, alignment: item.fromUser ? .trailing : .leading)
            .contentShape(shape)
            .onTapGesture {
                if item.isNudge {
                    onTapNudge?()
                }
            }

            if !item.fromUser { Spacer(minLength: 0) }
        }
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: item.fromUser ? .bottomTrailing : .bottomLeading)
        .opacity(opacity)
        .animation(bubbleAnimation, value: visible)
        .animation(bubbleAnimation, value: exiting)
    }

    private var foregroundColor: Color {
        if item.fromUser {
            return isDark ? IslandTheme.Colors.bubbleUserDarkInk : Color.white
        }
        return isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if item.fromUser {
            let fill = isDark
                ? IslandTheme.Colors.accentSystem.opacity(0.92)
                : IslandPalette.light.accentSystem.opacity(0.94)
            shape
                .fill(fill)
                .overlay(
                    shape.strokeBorder(Color.white.opacity(isDark ? 0.35 : 0.28), lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(isDark ? 0.30 : 0.16), radius: 7, x: 0, y: 3)
        } else {
            DropGlassFill(
                shape: shape,
                style: effectiveGlass,
                clarity: glassClarity,
                isDark: isDark
            )
        }
    }
}

private struct DropPendingReplyPill: View {
    let actionText: String
    let maxWidth: CGFloat
    let stackUp: Bool
    let staggerIndex: Int
    let visible: Bool
    let exiting: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isDark: Bool { colorScheme == .dark }
    private var effectiveGlass: GlassStyle {
        GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency)
    }
    private var trimmedAction: String {
        actionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.pendingPill, style: .continuous)
        let fg = isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText
        let sign: CGFloat = stackUp ? 1 : -1

        HStack {
            HStack(spacing: 7) {
                DropTypingDots(
                    color: isDark ? IslandTheme.Colors.accentSystem : IslandPalette.light.accentSystem,
                    reduceMotion: reduceMotion
                )
                if !trimmedAction.isEmpty {
                    Text(trimmedAction)
                        .font(IslandTheme.Typography.pendingText)
                        .foregroundStyle(fg.opacity(0.84))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: IslandTheme.Size.pendingHeight)
            .background(
                DropGlassFill(
                    shape: shape,
                    style: effectiveGlass,
                    clarity: glassClarity,
                    isDark: isDark
                )
            )
            .frame(maxWidth: maxWidth, alignment: .leading)

            Spacer(minLength: 0)
        }
        .offset(y: reduceMotion ? 0 : (exiting ? 12 * sign : (visible ? 0 : 14 * sign)))
        .scaleEffect(reduceMotion ? 1 : (exiting ? 0.94 : (visible ? 1 : 0.96)), anchor: .bottomLeading)
        .opacity(exiting ? 0 : (visible ? 1 : 0))
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.16)
                : (exiting
                    ? IslandTheme.Motion.bubbleExitCurve.delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleExitStagger)
                    : IslandTheme.Motion.bubbleMoveSpring.delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleEnterStagger)),
            value: visible
        )
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.16)
                : IslandTheme.Motion.bubbleExitCurve.delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleExitStagger),
            value: exiting
        )
    }
}

private struct DropGlassFill<S: InsettableShape>: View {
    let shape: S
    let style: GlassStyle
    let clarity: Double
    let isDark: Bool

    var body: some View {
        let rim = isDark ? IslandTheme.Colors.bubbleGlassDarkRim : IslandTheme.Colors.bubbleGlassLightRim

        Group {
            if style == .solid {
                shape
                    .fill(isDark ? IslandTheme.Colors.bubbleGlassDarkSolid : IslandTheme.Colors.bubbleGlassLightSolid)
                    .overlay(shape.strokeBorder(rim, lineWidth: 0.5))
            } else if isDark {
                let clearAdjust = style == .clear ? max(0.55, 0.85 - clarity * 0.25) : 1.0
                let fill = IslandTheme.Colors.bubbleGlassDarkSolid.opacity(0.84 * clearAdjust)

                ZStack {
                    if #available(macOS 26, *) {
                        Color.clear
                            .glassEffect(.clear, in: shape)
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                    shape.fill(fill)
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.38), rim],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            } else {
                let lightOpacity = style == .clear ? max(0.76, 0.90 - clarity * 0.14) : 0.86
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .light)
                    shape.fill(IslandTheme.Colors.bubbleGlassLightSolid.opacity(lightOpacity))
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), rim],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
            }
        }
        .shadow(
            color: Color.black.opacity(isDark ? 0.32 : 0.14),
            radius: isDark ? 7 : 6,
            x: 0,
            y: 4
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.22 : 0.08),
            radius: 1.5,
            x: 0,
            y: 1
        )
    }
}

private struct DropTypingDots: View {
    let color: Color
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = ((t - Double(index) * 0.2).truncatingRemainder(dividingBy: 1.2) + 1.2).truncatingRemainder(dividingBy: 1.2) / 1.2
                    let pulse = reduceMotion ? 0.7 : (phase < 0.6 ? sin(phase / 0.6 * .pi) : 0)
                    Circle()
                        .fill(color.opacity(0.35 + 0.60 * pulse))
                        .frame(width: 5, height: 5)
                        .offset(y: reduceMotion ? 0 : -2.5 * pulse)
                }
            }
        }
    }
}
