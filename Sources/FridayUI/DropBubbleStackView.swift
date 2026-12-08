import AppKit
import FridayChat
import SwiftUI

struct BubbleStackContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct DropBubbleStackView: View {
    let items: [DropBubbleItem]
    let prompt: IslandPromptItem?
    let promptCount: Int
    let promptIndex: Int
    @ObservedObject var model: IslandModel
    let isReplying: Bool
    let streaming: Bool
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
    let onSelectPromptIndex: (Int) -> Void
    let onDismissPrompt: (String) -> Void
    let onDismissAllPrompts: () -> Void
    let onLeavePromptUnread: (() -> Void)?
    let onPromptFocus: () -> Void
    let onMeasuredHeight: (CGFloat) -> Void

    @State private var measuredContentHeight: CGFloat = 0

    private var overflows: Bool {
        measuredContentHeight > maxHeight + 1
    }

    var body: some View {
        ScrollViewReader { proxy in
            let bubbleWidth = prompt != nil ? columnWidth : columnWidth * 0.88
            let pendingOffset = isReplying ? 1 : 0
            let scroll = ScrollView(.vertical) {
                VStack(spacing: IslandTheme.Spacing.bubbleGap) {
                    if let prompt {
                        DropPromptBubbleRow(
                            item: prompt,
                            totalCount: promptCount,
                            currentIndex: promptIndex,
                            model: model,
                            maxBubbleWidth: bubbleWidth,
                            stackUp: stackUp,
                            visible: visible,
                            exiting: exiting,
                            glassStyle: glassStyle,
                            glassClarity: glassClarity,
                            reduceMotion: reduceMotion,
                            onSelectIndex: onSelectPromptIndex,
                            onDismiss: { onDismissPrompt(prompt.id) },
                            onDismissAll: onDismissAllPrompts,
                            onLeaveUnread: prompt.kind == .agentFinished ? onLeavePromptUnread : nil,
                            onFocus: onPromptFocus
                        )
                        .id("prompt-\(prompt.id)")
                    } else {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            let staggerIndex = stackUp ? items.count - 1 - index + pendingOffset : index
                            DropGlassBubbleRow(
                                item: item,
                                streaming: streaming && index == items.count - 1,
                                maxBubbleWidth: bubbleWidth,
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
                                maxWidth: bubbleWidth,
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
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: BubbleStackContentHeightKey.self, value: ceil(geo.size.height))
                    }
                )
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(overflows ? .visible : .hidden)
            .scrollClipDisabled(!overflows)
            .background(Color.clear)

            Group {
                if #available(macOS 26, *) {
                    scroll.scrollEdgeEffectHidden(true, for: .all)
                } else {
                    scroll
                }
            }
            .frame(width: columnWidth + 36)
            .frame(height: measuredContentHeight > 1 ? min(measuredContentHeight, maxHeight) : nil)
            .frame(maxHeight: maxHeight)
            .onPreferenceChange(BubbleStackContentHeightKey.self) { height in
                if height > 1 && abs(measuredContentHeight - height) > 0.5 {
                    measuredContentHeight = height
                    onMeasuredHeight(height)
                }
            }
            .onChange(of: items.count) { _, _ in
                if prompt == nil { scrollToLatest(proxy) }
            }
            .onChange(of: items.last?.text) { _, _ in
                if prompt == nil { scrollToLatest(proxy) }
            }
            .onChange(of: isReplying) { _, _ in
                if prompt == nil { scrollToLatest(proxy) }
            }
            .onChange(of: model.promptHighlightedOption) { _, newIdx in
                guard model.promptKeyboardNavigating, let prompt,
                      model.promptStepIndex >= 0, model.promptStepIndex < prompt.questions.count else { return }
                let q = prompt.questions[model.promptStepIndex]
                guard newIdx >= 0, newIdx < q.options.count else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("opt-\(q.id)-\(newIdx)", anchor: .center)
                }
            }
            .onChange(of: prompt?.id) { _, _ in
                measuredContentHeight = 0
            }
            .onChange(of: model.promptStepIndex) { _, _ in
                measuredContentHeight = 0
            }
            .onAppear {
                if prompt == nil { scrollToLatest(proxy) }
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

func inlineMarkdownText(_ text: String) -> Text {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    if let attributed = try? AttributedString(markdown: text, options: options) {
        return Text(attributed)
    }
    return Text(text)
}

private struct DropGlassBubbleRow: View {
    let item: DropBubbleItem
    let streaming: Bool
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
    @State private var hovered = false
    @State private var copied = false

    private var isDark: Bool { colorScheme == .dark }
    private var isReply: Bool { !item.fromUser && !item.isNudge }
    private var showsCopy: Bool { (hovered || copied) && !streaming }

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
        inlineMarkdownText(item.text)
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
        visible && !exiting ? 1 : 0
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

            VStack(alignment: item.fromUser ? .trailing : .leading, spacing: 6) {
                if !item.images.isEmpty || !item.files.isEmpty {
                    bubbleAttachments
                }

                if !item.text.isEmpty || item.isNudge {
                    bubbleTextContainer
                }
            }
            .frame(maxWidth: maxBubbleWidth, alignment: item.fromUser ? .trailing : .leading)

            if isReply && !item.text.isEmpty {
                Button {
                    copyToClipboard(item.text)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(foregroundColor.opacity(copied ? 0.95 : 0.72))
                        .frame(width: 24, height: 24)
                        .background(DropGlassFill(shape: Circle(), style: effectiveGlass, clarity: glassClarity, isDark: isDark))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(copied ? "Copied" : "Copy")
                .opacity(showsCopy ? 1 : 0)
                .allowsHitTesting(showsCopy)
                .animation(.easeOut(duration: 0.14), value: showsCopy)
            }

            if !item.fromUser { Spacer(minLength: 0) }
        }
        .onHover { hovered = $0 }
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: item.fromUser ? .bottomTrailing : .bottomLeading)
        .opacity(opacity)
        .animation(bubbleAnimation, value: visible)
        .animation(bubbleAnimation, value: exiting)
    }

    @ViewBuilder
    private var bubbleTextContainer: some View {
        let base = HStack(alignment: .top, spacing: 6) {
            Group {
                if isReply {
                    MarkdownView(item.text, streaming: streaming, compact: true)
                } else {
                    renderedText
                        .lineSpacing(3)
                        .foregroundStyle(foregroundColor)
                        .textSelection(.enabled)
                }
            }
            .font(IslandTheme.Typography.bubbleText)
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
        .contentShape(shape)

        if item.isNudge, let onTapNudge {
            base.onTapGesture(perform: onTapNudge)
        } else {
            base
        }
    }

    private var bubbleAttachments: some View {
        VStack(alignment: item.fromUser ? .trailing : .leading, spacing: 5) {
            if !item.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(item.images.enumerated()), id: \.offset) { _, base64 in
                        if let data = Data(base64Encoded: base64), let nsImage = NSImage(data: data) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: min(maxBubbleWidth, 180), maxHeight: 140)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isDark ? 0.22 : 0.35), lineWidth: 0.75)
                                )
                        }
                    }
                }
            }
            ForEach(item.files) { file in
                let pillShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                HStack(spacing: 6) {
                    Image(systemName: file.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDark ? IslandTheme.Colors.accentSystem : IslandPalette.light.accentSystem)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText)
                            .lineLimit(1)
                        Text(DropClipboard.formattedFileSize(file.size))
                            .font(.system(size: 9.5))
                            .foregroundStyle((isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText).opacity(0.65))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(DropGlassFill(shape: pillShape, style: effectiveGlass, clarity: glassClarity, isDark: isDark))
            }
        }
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

    private var yOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        let sign: CGFloat = stackUp ? 1 : -1
        if exiting { return 12 * sign }
        return visible ? 0 : 14 * sign
    }

    private var scale: CGFloat {
        guard !reduceMotion else { return 1 }
        if exiting { return 0.94 }
        return visible ? 1 : 0.96
    }

    private var exitAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.16) }
        return IslandTheme.Motion.bubbleExitCurve
            .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleExitStagger)
    }

    private var visibleAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.16) }
        if exiting { return exitAnimation }
        return IslandTheme.Motion.bubbleMoveSpring
            .delay(Double(min(staggerIndex, 8)) * IslandTheme.Motion.bubbleEnterStagger)
    }

    var body: some View {
        let trimmedAction: String = actionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.pendingPill, style: .continuous)
        let fg = isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText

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
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: .bottomLeading)
        .opacity(visible && !exiting ? 1 : 0)
        .animation(visibleAnimation, value: visible)
        .animation(exitAnimation, value: exiting)
    }
}

struct DropGlassFill<S: InsettableShape>: View {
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
                    let pulse = dotPulse(phase: phase)
                    Circle()
                        .fill(color.opacity(0.35 + 0.60 * pulse))
                        .frame(width: 5, height: 5)
                        .offset(y: reduceMotion ? 0 : -2.5 * pulse)
                }
            }
        }
    }

    private func dotPulse(phase: Double) -> Double {
        if reduceMotion { return 0.7 }
        return phase < 0.6 ? sin(phase / 0.6 * .pi) : 0
    }
}
