import AppKit
import SwiftUI

enum PromptVisualTokens {
    static func accent(for item: IslandPromptItem, isDark: Bool) -> Color {
        switch item.kind {
        case .agentQuestion:
            return isDark ? IslandTheme.Colors.accentNudge : IslandPalette.light.accentNudge
        case .agentFinished, .fridayQuestion:
            return isDark ? IslandTheme.Colors.accentSuccess : IslandPalette.light.accentSuccess
        }
    }

    static func dotColor(for item: IslandPromptItem, palette: IslandPalette = .dark) -> Color {
        switch item.kind {
        case .agentQuestion:
            return palette.accentNudge
        case .agentFinished, .fridayQuestion:
            return palette.accentSuccess
        }
    }

    static func primaryText(isDark: Bool) -> Color {
        isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText
    }

    static func secondaryText(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.textSecondary : IslandPalette.light.textSecondary
    }

    static func mutedText(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.textMuted : IslandPalette.light.textMuted
    }

    static func surfaceRow(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.surfaceRow : IslandPalette.light.surfaceRow
    }

    static func surfaceRowHover(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.surfaceRowHover : IslandPalette.light.surfaceRowHover
    }

    static func surfaceButton(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.surfaceButton : IslandPalette.light.surfaceButton
    }

    static func surfaceInput(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.surfaceInput : IslandPalette.light.surfaceInput
    }

    static func rimSubtle(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.rimSubtle : IslandPalette.light.rimSubtle
    }

    static func rimNeutral(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.rimNeutral : IslandPalette.light.rimNeutral
    }

    static func divider(isDark: Bool) -> Color {
        isDark ? IslandPalette.dark.divider : IslandPalette.light.divider
    }

    static func sendReadyFill(isDark: Bool) -> Color {
        isDark ? IslandTheme.Colors.accentSystem : IslandPalette.light.accentSystem
    }

    static func sendReadyInk(isDark: Bool) -> Color {
        isDark ? IslandTheme.Colors.composerSendReadyInk : Color.white
    }
}

struct IslandPromptPreviewBubble: View {
    let item: IslandPromptItem
    let totalCount: Int
    let currentIndex: Int
    let columnWidth: CGFloat
    let stackUp: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onHoverChanged: (Bool) -> Void
    let onExpand: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isHovered = false
    @State private var dismissHovered = false

    private var isDark: Bool { colorScheme == .dark }

    private var effectiveGlass: GlassStyle {
        GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency)
    }

    private var accent: Color {
        PromptVisualTokens.accent(for: item, isDark: isDark)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous)
    }

    private var previewWidth: CGFloat {
        min(columnWidth, max(240, columnWidth * 0.88))
    }

    var body: some View {
        HStack(alignment: .top, spacing: IslandTheme.Spacing.sm) {
            VStack(alignment: .leading, spacing: IslandTheme.Spacing.xs) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)

                    Text(item.sourceLabel)
                        .font(IslandTheme.Typography.actionButton)
                        .foregroundStyle(PromptVisualTokens.secondaryText(isDark: isDark))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if totalCount > 1 {
                        Text("\(currentIndex + 1)/\(totalCount)")
                            .font(IslandTheme.Typography.badge)
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(accent.opacity(isDark ? 0.18 : 0.14))
                            )
                    }

                    Spacer(minLength: 0)
                }

                Text(item.preview)
                    .font(IslandTheme.Typography.bubbleText)
                    .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                    .lineSpacing(2)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onDismiss) {
                DropIcon(kind: .close, size: 10, lineWidth: 1.6)
                    .foregroundStyle(
                        dismissHovered
                            ? PromptVisualTokens.primaryText(isDark: isDark)
                            : PromptVisualTokens.mutedText(isDark: isDark)
                    )
                    .frame(width: 20, height: 20)
                    .background(
                        Circle()
                            .fill(dismissHovered ? PromptVisualTokens.surfaceButton(isDark: isDark) : .clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { inside in
                dismissHovered = inside
            }
            .help("Dismiss")
        }
        .padding(.top, 9)
        .padding(.bottom, 10)
        .padding(.leading, 13)
        .padding(.trailing, 9)
        .frame(width: previewWidth, alignment: .leading)
        .background(
            DropGlassFill(
                shape: shape,
                style: effectiveGlass,
                clarity: glassClarity,
                isDark: isDark
            )
            .overlay(
                shape.strokeBorder(
                    isHovered ? accent.opacity(isDark ? 0.45 : 0.40) : .clear,
                    lineWidth: 0.75
                )
            )
        )
        .contentShape(shape)
        .onTapGesture {
            onExpand()
        }
        .onHover { inside in
            isHovered = inside
            onHoverChanged(inside)
        }
        .scaleEffect(reduceMotion ? 1 : (isHovered ? 1.01 : 1.0))
        .animation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring, value: isHovered)
    }
}

private struct PromptBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct IslandPromptCardView: View {
    let item: IslandPromptItem
    let totalCount: Int
    let currentIndex: Int
    let columnWidth: CGFloat
    let maxHeight: CGFloat
    let stackUp: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onSelectIndex: (Int) -> Void
    let onCollapse: () -> Void
    let onDismiss: () -> Void
    let onFocusInput: () -> Void
    let onSubmit: (PromptSubmission) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var activeQuestionIndex: Int = 0
    @State private var answersByQuestion: [String: PromptAnswer] = [:]
    @State private var finishedReplyText: String = ""
    @State private var replyMode: PromptReplyMode = .direct
    @State private var hoveredOptionID: String? = nil
    @State private var hoveredControl: String? = nil
    @State private var measuredScrollBodyHeight: CGFloat = 0
    @FocusState private var inputFocused: Bool

    private var isDark: Bool { colorScheme == .dark }

    private var effectiveGlass: GlassStyle {
        GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency)
    }

    private var accent: Color {
        PromptVisualTokens.accent(for: item, isDark: isDark)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous)
    }

    private var activeQuestion: PromptQuestion? {
        guard !item.questions.isEmpty else { return nil }
        let idx = min(max(0, activeQuestionIndex), item.questions.count - 1)
        return item.questions[idx]
    }

    private var activeAnswerTextBinding: Binding<String> {
        if item.isQuestion, let question = activeQuestion {
            return Binding(
                get: { answersByQuestion[question.id]?.text ?? "" },
                set: { newValue in
                    var current = answersByQuestion[question.id] ?? PromptAnswer()
                    current.text = newValue
                    answersByQuestion[question.id] = current
                }
            )
        }
        return $finishedReplyText
    }

    private var activeInputText: String {
        if item.isQuestion, let question = activeQuestion {
            return answersByQuestion[question.id]?.text ?? ""
        }
        return finishedReplyText
    }

    private var inputPlaceholder: String {
        if item.isQuestion {
            if replyMode == .askFriday && item.allowsAskFridayToggle {
                return "Ask Friday about this…"
            }
            return "Or type an answer…"
        }
        if replyMode == .askFriday && item.allowsAskFridayToggle {
            return "Ask Friday about this…"
        }
        return "Reply to \(item.agent)…"
    }

    private var canSubmit: Bool {
        if item.isQuestion {
            if !item.questions.isEmpty {
                return item.questions.contains { isQuestionAnswered($0.id) }
            }
            return !finishedReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !finishedReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var scrollRegionMaxHeight: CGFloat {
        let chromeEstimate: CGFloat = item.allowsAskFridayToggle ? 156 : 120
        let questionHeaderExtra: CGFloat = item.isQuestion ? (item.questions.count > 1 ? 104 : 72) : 0
        return max(108, maxHeight - chromeEstimate - questionHeaderExtra)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                .padding(.horizontal, IslandTheme.Spacing.md)
                .padding(.top, 10)
                .padding(.bottom, IslandTheme.Spacing.sm)

            Rectangle()
                .fill(PromptVisualTokens.divider(isDark: isDark))
                .frame(height: 0.75)

            if item.isQuestion {
                questionContent
            } else {
                finishedContent
            }

            inputBar
                .padding(.horizontal, IslandTheme.Spacing.md)
                .padding(.top, IslandTheme.Spacing.sm)
                .padding(.bottom, item.allowsAskFridayToggle ? IslandTheme.Spacing.sm : 10)

            if item.allowsAskFridayToggle {
                footerModeBar
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.bottom, 10)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: columnWidth, alignment: .leading)
        .background(
            DropGlassFill(
                shape: cardShape,
                style: effectiveGlass,
                clarity: glassClarity,
                isDark: isDark
            )
            .overlay(
                cardShape.strokeBorder(accent.opacity(isDark ? 0.28 : 0.24), lineWidth: 0.75)
            )
        )
        .contentShape(cardShape)
        .onTapGesture {
            onFocusInput()
        }
        .onChange(of: item.id) { _, _ in
            resetLocalDrafts()
        }
        .onChange(of: activeQuestionIndex) { _, _ in
            measuredScrollBodyHeight = 0
        }
        .onChange(of: inputFocused) { _, focused in
            if focused {
                onFocusInput()
            }
        }
        .onKeyPress(.escape) {
            onCollapse()
            return .handled
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 7.5, height: 7.5)

            Text(item.sourceLabel)
                .font(IslandTheme.Typography.panelTitle)
                .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if totalCount > 1 {
                HStack(spacing: 2) {
                    headerIconButton(
                        id: "prev",
                        systemName: "chevron.left",
                        label: "Previous",
                        disabled: currentIndex <= 0
                    ) {
                        onSelectIndex(max(0, currentIndex - 1))
                    }

                    Text("\(currentIndex + 1)/\(totalCount)")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(PromptVisualTokens.secondaryText(isDark: isDark))
                        .padding(.horizontal, 3)

                    headerIconButton(
                        id: "next",
                        systemName: "chevron.right",
                        label: "Next",
                        disabled: currentIndex >= totalCount - 1
                    ) {
                        onSelectIndex(min(totalCount - 1, currentIndex + 1))
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(PromptVisualTokens.surfaceRow(isDark: isDark))
                )
            }

            headerIconButton(
                id: "collapse",
                systemName: stackUp ? "chevron.down" : "chevron.up",
                label: "Collapse",
                disabled: false
            ) {
                onCollapse()
            }

            Button(action: onDismiss) {
                DropIcon(kind: .close, size: 10, lineWidth: 1.65)
                    .foregroundStyle(
                        hoveredControl == "dismiss"
                            ? PromptVisualTokens.primaryText(isDark: isDark)
                            : PromptVisualTokens.mutedText(isDark: isDark)
                    )
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(hoveredControl == "dismiss" ? PromptVisualTokens.surfaceButton(isDark: isDark) : .clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hoveredControl = inside ? "dismiss" : (hoveredControl == "dismiss" ? nil : hoveredControl)
            }
            .help("Dismiss")
        }
    }

    private func headerIconButton(
        id: String,
        systemName: String,
        label: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredControl == id && !disabled
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(
                    disabled
                        ? PromptVisualTokens.mutedText(isDark: isDark).opacity(0.45)
                        : (hovered ? PromptVisualTokens.primaryText(isDark: isDark) : PromptVisualTokens.secondaryText(isDark: isDark))
                )
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(hovered ? PromptVisualTokens.surfaceButton(isDark: isDark) : .clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { inside in
            hoveredControl = inside ? id : (hoveredControl == id ? nil : hoveredControl)
        }
        .help(label)
    }

    @ViewBuilder
    private var questionContent: some View {
        VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm) {
            if item.questions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(item.questions.enumerated()), id: \.element.id) { idx, question in
                            questionTabPill(question: question, index: idx)
                        }
                    }
                    .padding(.horizontal, IslandTheme.Spacing.md)
                }
                .padding(.top, IslandTheme.Spacing.sm)
            }

            if let question = activeQuestion {
                let trimmedSummary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedQuestion = question.question.trimmingCharacters(in: .whitespacesAndNewlines)

                VStack(alignment: .leading, spacing: IslandTheme.Spacing.xs) {
                    Text(question.question)
                        .font(IslandTheme.Typography.panelTitle)
                        .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    if !trimmedSummary.isEmpty && trimmedSummary != trimmedQuestion {
                        Text(trimmedSummary)
                            .font(IslandTheme.Typography.rowDetail)
                            .foregroundStyle(PromptVisualTokens.secondaryText(isDark: isDark))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, IslandTheme.Spacing.md)
                .padding(.top, item.questions.count > 1 ? 0 : 10)

                if !question.options.isEmpty {
                    boundedScrollRegion {
                        VStack(spacing: 6) {
                            ForEach(question.options) { option in
                                optionButton(option: option, question: question)
                            }
                        }
                        .padding(.horizontal, IslandTheme.Spacing.md)
                        .padding(.vertical, 2)
                    }
                }
            } else {
                finishedContent
            }
        }
    }

    private func questionTabPill(question: PromptQuestion, index: Int) -> some View {
        let isSelected = index == activeQuestionIndex
        let answered = isQuestionAnswered(question.id)
        let title = question.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Q\(index + 1)"
            : question.header

        return Button {
            onFocusInput()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                activeQuestionIndex = index
            }
        } label: {
            HStack(spacing: 4) {
                if answered {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accent)
                }
                Text(title)
                    .font(IslandTheme.Typography.actionButton)
                    .foregroundStyle(
                        isSelected
                            ? PromptVisualTokens.primaryText(isDark: isDark)
                            : PromptVisualTokens.secondaryText(isDark: isDark)
                    )
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? accent.opacity(isDark ? 0.22 : 0.16)
                            : PromptVisualTokens.surfaceRow(isDark: isDark)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? accent.opacity(0.55) : PromptVisualTokens.rimSubtle(isDark: isDark),
                                lineWidth: 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func optionButton(option: PromptOption, question: PromptQuestion) -> some View {
        let selected = isOptionSelected(option.label, in: question.id)
        let hovered = hoveredOptionID == "\(question.id)::\(option.id)"

        return Button {
            onFocusInput()
            toggleOption(option.label, in: question)
        } label: {
            HStack(alignment: .top, spacing: IslandTheme.Spacing.sm) {
                optionIndicator(selected: selected, multiSelect: question.multiSelect)
                    .padding(.top, 1.5)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(IslandTheme.Typography.rowTitle)
                        .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    if !option.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(option.description)
                            .font(IslandTheme.Typography.rowDetail)
                            .foregroundStyle(PromptVisualTokens.mutedText(isDark: isDark))
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(
                        selected
                            ? accent.opacity(isDark ? 0.18 : 0.13)
                            : (hovered ? PromptVisualTokens.surfaceRowHover(isDark: isDark) : PromptVisualTokens.surfaceRow(isDark: isDark))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                selected ? accent.opacity(0.52) : PromptVisualTokens.rimSubtle(isDark: isDark),
                                lineWidth: selected ? 1.0 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            let key = "\(question.id)::\(option.id)"
            hoveredOptionID = inside ? key : (hoveredOptionID == key ? nil : hoveredOptionID)
        }
    }

    @ViewBuilder
    private func optionIndicator(selected: Bool, multiSelect: Bool) -> some View {
        if multiSelect {
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(selected ? accent : .clear)
                    .frame(width: 15, height: 15)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                                selected ? accent : PromptVisualTokens.rimNeutral(isDark: isDark),
                                lineWidth: 1.25
                            )
                    )
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isDark ? Color.black : Color.white)
                }
            }
        } else {
            ZStack {
                Circle()
                    .fill(selected ? accent.opacity(0.20) : .clear)
                    .frame(width: 15, height: 15)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                selected ? accent : PromptVisualTokens.rimNeutral(isDark: isDark),
                                lineWidth: 1.25
                            )
                    )
                if selected {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)
                }
            }
        }
    }

    private var finishedContent: some View {
        let bodyText = item.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.preview
            : item.summary

        return boundedScrollRegion {
            Text(bodyText)
                .font(IslandTheme.Typography.bubbleText)
                .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, IslandTheme.Spacing.md)
                .padding(.top, 10)
                .padding(.bottom, 2)
        }
    }

    @ViewBuilder
    private func boundedScrollRegion<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let overflows = measuredScrollBodyHeight > scrollRegionMaxHeight + 1
        let targetHeight: CGFloat? = measuredScrollBodyHeight > 0
            ? min(measuredScrollBodyHeight, scrollRegionMaxHeight)
            : nil

        let scroll = ScrollView(.vertical) {
            content()
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: PromptBodyHeightKey.self, value: ceil(geo.size.height))
                    }
                )
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .scrollDisabled(!overflows)

        Group {
            if #available(macOS 26, *) {
                scroll.scrollEdgeEffectHidden(true, for: .all)
            } else {
                scroll
            }
        }
        .frame(height: targetHeight)
        .frame(maxHeight: scrollRegionMaxHeight)
        .mask {
            if overflows {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.88),
                        .init(color: .black.opacity(0.25), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Rectangle()
            }
        }
        .onPreferenceChange(PromptBodyHeightKey.self) { height in
            if height > 0 && abs(measuredScrollBodyHeight - height) > 0.5 {
                measuredScrollBodyHeight = height
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ZStack(alignment: .leading) {
                if activeInputText.isEmpty {
                    Text(inputPlaceholder)
                        .font(IslandTheme.Typography.bubbleText)
                        .foregroundStyle(PromptVisualTokens.mutedText(isDark: isDark))
                        .lineLimit(1)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .allowsHitTesting(false)
                }

                TextField("", text: activeAnswerTextBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(IslandTheme.Typography.bubbleText)
                    .lineSpacing(3)
                    .lineLimit(1...4)
                    .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                    .tint(PromptVisualTokens.sendReadyFill(isDark: isDark))
                    .focused($inputFocused)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .onKeyPress(.return) {
                        guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                        submitIfPossible()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        onCollapse()
                        return .handled
                    }
            }
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(PromptVisualTokens.surfaceInput(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                inputFocused ? accent.opacity(0.55) : PromptVisualTokens.rimSubtle(isDark: isDark),
                                lineWidth: inputFocused ? 1.0 : 0.75
                            )
                    )
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: submitIfPossible) {
                Circle()
                    .fill(
                        canSubmit
                            ? PromptVisualTokens.sendReadyFill(isDark: isDark)
                            : PromptVisualTokens.surfaceButton(isDark: isDark)
                    )
                    .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                    .overlay(
                        DropIcon(kind: .sendArrow, size: 13, lineWidth: 2.0)
                            .foregroundStyle(
                                canSubmit
                                    ? PromptVisualTokens.sendReadyInk(isDark: isDark)
                                    : PromptVisualTokens.mutedText(isDark: isDark)
                            )
                    )
            }
            .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
            .disabled(!canSubmit)
            .help("Send")
        }
    }

    private var footerModeBar: some View {
        HStack(spacing: IslandTheme.Spacing.sm) {
            HStack(spacing: 2) {
                modeSegment(title: "Direct", mode: .direct)
                modeSegment(title: "Ask Friday", mode: .askFriday)
            }
            .padding(2)
            .background(
                Capsule(style: .continuous)
                    .fill(PromptVisualTokens.surfaceRow(isDark: isDark))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(PromptVisualTokens.rimSubtle(isDark: isDark), lineWidth: 0.75)
                    )
            )

            Spacer(minLength: 0)

            Text(replyMode == .direct ? "Sends to \(item.agent)" : "Routes through Friday")
                .font(IslandTheme.Typography.rowDetail)
                .foregroundStyle(PromptVisualTokens.mutedText(isDark: isDark))
                .lineLimit(1)
        }
    }

    private func modeSegment(title: String, mode: PromptReplyMode) -> some View {
        let selected = replyMode == mode
        return Button {
            onFocusInput()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                replyMode = mode
            }
        } label: {
            Text(title)
                .font(IslandTheme.Typography.actionButton)
                .foregroundStyle(
                    selected
                        ? PromptVisualTokens.primaryText(isDark: isDark)
                        : PromptVisualTokens.mutedText(isDark: isDark)
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? PromptVisualTokens.surfaceButton(isDark: isDark) : .clear)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    selected ? PromptVisualTokens.rimNeutral(isDark: isDark) : .clear,
                                    lineWidth: 0.75
                                )
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private func isQuestionAnswered(_ questionID: String) -> Bool {
        guard let answer = answersByQuestion[questionID] else { return false }
        return !answer.selected.isEmpty || !answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func isOptionSelected(_ label: String, in questionID: String) -> Bool {
        answersByQuestion[questionID]?.selected.contains(label) == true
    }

    private func toggleOption(_ label: String, in question: PromptQuestion) {
        var current = answersByQuestion[question.id] ?? PromptAnswer()
        if question.multiSelect {
            if let idx = current.selected.firstIndex(of: label) {
                current.selected.remove(at: idx)
            } else {
                current.selected.append(label)
            }
        } else {
            if current.selected == [label] {
                current.selected = []
            } else {
                current.selected = [label]
            }
        }
        answersByQuestion[question.id] = current
    }

    private func submitIfPossible() {
        guard canSubmit else { return }
        let submission: PromptSubmission
        if item.isQuestion && !item.questions.isEmpty {
            var cleaned: [String: PromptAnswer] = [:]
            for question in item.questions {
                if let ans = answersByQuestion[question.id] {
                    let trimmed = ans.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ans.selected.isEmpty || !trimmed.isEmpty {
                        cleaned[question.id] = PromptAnswer(selected: ans.selected, text: trimmed)
                    }
                }
            }
            let activeText = (activeQuestion.flatMap { cleaned[$0.id]?.text } ?? "")
            submission = PromptSubmission(
                itemID: item.id,
                mode: item.allowsAskFridayToggle ? replyMode : .direct,
                answers: cleaned,
                text: activeText
            )
        } else {
            let trimmed = finishedReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
            submission = PromptSubmission(
                itemID: item.id,
                mode: item.allowsAskFridayToggle ? replyMode : .direct,
                answers: [:],
                text: trimmed
            )
        }
        resetLocalDrafts()
        onSubmit(submission)
    }

    private func resetLocalDrafts() {
        activeQuestionIndex = 0
        answersByQuestion = [:]
        finishedReplyText = ""
        replyMode = .direct
        hoveredOptionID = nil
        measuredScrollBodyHeight = 0
    }
}
