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

private struct PromptBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PromptTopChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PromptBottomChromeHeightKey: PreferenceKey {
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
    let keyEvent: PromptKeyEvent?
    let onSelectIndex: (Int) -> Void
    let onCollapse: () -> Void
    let onDismiss: () -> Void
    let onFocusInput: () -> Void
    let onSubmit: (PromptSubmission) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var activeStepIndex: Int = 0
    @State private var answersByQuestion: [String: PromptAnswer] = [:]
    @State private var overallNoteText: String = ""
    @State private var finishedReplyText: String = ""
    @State private var replyMode: PromptReplyMode = .direct
    @State private var hoveredOptionID: String? = nil
    @State private var hoveredControl: String? = nil
    @State private var highlightedOptionIndex: Int = 0
    @State private var keyboardNavigating: Bool = false
    @State private var measuredScrollBodyHeight: CGFloat = 0
    @State private var measuredTopChromeHeight: CGFloat = 84
    @State private var measuredBottomChromeHeight: CGFloat = 92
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

    private var hasQuestions: Bool {
        item.isQuestion && !item.questions.isEmpty
    }

    private var totalSteps: Int {
        hasQuestions ? item.questions.count + 1 : 1
    }

    private var isNoteStep: Bool {
        hasQuestions && activeStepIndex >= item.questions.count
    }

    private var isFinalStep: Bool {
        !hasQuestions || isNoteStep
    }

    private var activeQuestion: PromptQuestion? {
        guard hasQuestions, activeStepIndex >= 0, activeStepIndex < item.questions.count else { return nil }
        return item.questions[activeStepIndex]
    }

    private var activeQuestionAnswered: Bool {
        guard let q = activeQuestion else { return false }
        return isQuestionAnswered(q.id)
    }

    private var activeAnswerTextBinding: Binding<String> {
        if isNoteStep {
            return $overallNoteText
        }
        if let question = activeQuestion {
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
        if isNoteStep { return overallNoteText }
        if let question = activeQuestion {
            return answersByQuestion[question.id]?.text ?? ""
        }
        return finishedReplyText
    }

    private var inputPlaceholder: String {
        if replyMode == .askFriday && item.allowsAskFridayToggle {
            return "Ask Friday about this…"
        }
        if isNoteStep {
            return "Add an optional note…"
        }
        if hasQuestions {
            return "Or type a custom answer…"
        }
        return "Reply to \(item.agent)…"
    }

    private var canSubmit: Bool {
        if replyMode == .askFriday && item.allowsAskFridayToggle {
            return true
        }
        if hasQuestions {
            let hasAnswer = item.questions.contains { isQuestionAnswered($0.id) }
            let hasNote = !overallNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasAnswer || hasNote
        }
        return !finishedReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var availableMiddleHeight: CGFloat {
        let chrome = measuredTopChromeHeight + measuredBottomChromeHeight + 2
        return max(120, maxHeight - chrome)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                headerBar
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.top, 10)
                    .padding(.bottom, IslandTheme.Spacing.sm)

                Rectangle()
                    .fill(PromptVisualTokens.divider(isDark: isDark))
                    .frame(height: 0.75)

                if hasQuestions {
                    stepTabsBar
                        .padding(.horizontal, IslandTheme.Spacing.md)
                        .padding(.top, IslandTheme.Spacing.sm)
                        .padding(.bottom, 6)
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: PromptTopChromeHeightKey.self, value: ceil(geo.size.height))
                }
            )
            .onPreferenceChange(PromptTopChromeHeightKey.self) { h in
                if h > 20 && abs(measuredTopChromeHeight - h) > 1 {
                    measuredTopChromeHeight = h
                }
            }

            scrollableMiddleContent

            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(PromptVisualTokens.divider(isDark: isDark))
                    .frame(height: 0.75)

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
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: PromptBottomChromeHeightKey.self, value: ceil(geo.size.height))
                }
            )
            .onPreferenceChange(PromptBottomChromeHeightKey.self) { h in
                if h > 20 && abs(measuredBottomChromeHeight - h) > 1 {
                    measuredBottomChromeHeight = h
                }
            }
        }
        .frame(width: columnWidth, alignment: .leading)
        .frame(maxHeight: maxHeight)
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
        .onChange(of: activeStepIndex) { _, _ in
            measuredScrollBodyHeight = 0
            highlightedOptionIndex = 0
            keyboardNavigating = false
        }
        .onChange(of: keyEvent) { _, event in
            if let event {
                handleKeyEvent(event)
            }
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

    private var stepTabsBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(item.questions.enumerated()), id: \.element.id) { idx, question in
                        questionTabPill(question: question, index: idx)
                    }
                    noteTabPill
                }
            }

            Text("\(min(activeStepIndex + 1, totalSteps)) of \(totalSteps)")
                .font(IslandTheme.Typography.badge.monospacedDigit())
                .foregroundStyle(accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(accent.opacity(isDark ? 0.16 : 0.12))
                )
                .fixedSize()
        }
    }

    private func questionTabPill(question: PromptQuestion, index: Int) -> some View {
        let isSelected = index == activeStepIndex
        let answered = isQuestionAnswered(question.id)
        let title = question.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Q\(index + 1)"
            : question.header

        return Button {
            onFocusInput()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                activeStepIndex = index
            }
        } label: {
            HStack(spacing: 4) {
                if answered {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accent)
                } else {
                    Text("\(index + 1)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSelected ? accent : PromptVisualTokens.mutedText(isDark: isDark))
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
                                isSelected ? accent.opacity(0.65) : PromptVisualTokens.rimSubtle(isDark: isDark),
                                lineWidth: isSelected ? 1.0 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var noteTabPill: some View {
        let isSelected = isNoteStep
        let hasNote = !overallNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            onFocusInput()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                activeStepIndex = item.questions.count
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: hasNote ? "checkmark" : "note.text")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(isSelected || hasNote ? accent : PromptVisualTokens.mutedText(isDark: isDark))
                Text("Note")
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
                                isSelected ? accent.opacity(0.65) : PromptVisualTokens.rimSubtle(isDark: isDark),
                                lineWidth: isSelected ? 1.0 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var scrollableMiddleContent: some View {
        let overflows = measuredScrollBodyHeight > availableMiddleHeight + 1
        let targetHeight: CGFloat? = measuredScrollBodyHeight > 0
            ? min(measuredScrollBodyHeight, availableMiddleHeight)
            : nil

        return ScrollViewReader { proxy in
            let scroll = ScrollView(.vertical) {
                middleBody
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: PromptBodyHeightKey.self, value: ceil(geo.size.height))
                        }
                    )
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(overflows ? .visible : .hidden)

            Group {
                if #available(macOS 26, *) {
                    scroll.scrollEdgeEffectHidden(true, for: .all)
                } else {
                    scroll
                }
            }
            .frame(height: targetHeight)
            .frame(maxHeight: availableMiddleHeight)
            .onPreferenceChange(PromptBodyHeightKey.self) { height in
                if height > 0 && abs(measuredScrollBodyHeight - height) > 0.5 {
                    measuredScrollBodyHeight = height
                }
            }
            .onChange(of: highlightedOptionIndex) { _, newIdx in
                guard keyboardNavigating, let q = activeQuestion, newIdx >= 0, newIdx < q.options.count else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("opt-\(q.id)-\(newIdx)", anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private var middleBody: some View {
        if isNoteStep {
            noteReviewBody
        } else if let question = activeQuestion {
            questionBody(question)
        } else {
            finishedBody
        }
    }

    private func questionBody(_ question: PromptQuestion) -> some View {
        let trimmedSummary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuestion = question.question.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm) {
            VStack(alignment: .leading, spacing: IslandTheme.Spacing.xs) {
                Text(question.question)
                    .font(IslandTheme.Typography.panelTitle)
                    .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if question.multiSelect {
                    Text("Select one or more")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(PromptVisualTokens.mutedText(isDark: isDark))
                } else if !trimmedSummary.isEmpty && trimmedSummary != trimmedQuestion {
                    Text(trimmedSummary)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(PromptVisualTokens.secondaryText(isDark: isDark))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }

            if !question.options.isEmpty {
                VStack(spacing: 6) {
                    ForEach(Array(question.options.enumerated()), id: \.element.id) { optIdx, option in
                        optionButton(option: option, index: optIdx, question: question)
                            .id("opt-\(question.id)-\(optIdx)")
                    }
                }
            }
        }
        .padding(.horizontal, IslandTheme.Spacing.md)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var noteReviewBody: some View {
        VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm) {
            Text("Review & optional note")
                .font(IslandTheme.Typography.panelTitle)
                .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))

            VStack(spacing: 6) {
                ForEach(Array(item.questions.enumerated()), id: \.element.id) { idx, question in
                    let answerText = formattedAnswerSummary(for: question)
                    let answered = isQuestionAnswered(question.id)
                    Button {
                        onFocusInput()
                        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                            activeStepIndex = idx
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: answered ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(answered ? accent : PromptVisualTokens.mutedText(isDark: isDark))
                                .padding(.top, 1.5)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(question.header.isEmpty ? question.question : question.header)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(PromptVisualTokens.secondaryText(isDark: isDark))
                                    .lineLimit(1)

                                Text(answerText)
                                    .font(IslandTheme.Typography.rowTitle)
                                    .foregroundStyle(
                                        answered
                                            ? PromptVisualTokens.primaryText(isDark: isDark)
                                            : PromptVisualTokens.mutedText(isDark: isDark)
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("Edit")
                                .font(IslandTheme.Typography.badge)
                                .foregroundStyle(PromptVisualTokens.mutedText(isDark: isDark))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                                .fill(PromptVisualTokens.surfaceRow(isDark: isDark))
                                .overlay(
                                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                                        .strokeBorder(PromptVisualTokens.rimSubtle(isDark: isDark), lineWidth: 0.75)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, IslandTheme.Spacing.md)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var finishedBody: some View {
        let bodyText = item.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.preview
            : item.summary

        return Text(bodyText)
            .font(IslandTheme.Typography.bubbleText)
            .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, IslandTheme.Spacing.md)
            .padding(.top, 10)
            .padding(.bottom, 10)
    }

    private func optionButton(option: PromptOption, index: Int, question: PromptQuestion) -> some View {
        let selected = isOptionSelected(option.label, in: question.id)
        let hovered = hoveredOptionID == "\(question.id)::\(option.id)"
        let keyFocused = keyboardNavigating && highlightedOptionIndex == index

        return Button {
            onFocusInput()
            keyboardNavigating = false
            highlightedOptionIndex = index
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
                            : ((hovered || keyFocused) ? PromptVisualTokens.surfaceRowHover(isDark: isDark) : PromptVisualTokens.surfaceRow(isDark: isDark))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                keyFocused
                                    ? accent.opacity(0.85)
                                    : (selected ? accent.opacity(0.52) : PromptVisualTokens.rimSubtle(isDark: isDark)),
                                lineWidth: (keyFocused || selected) ? 1.15 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            let key = "\(question.id)::\(option.id)"
            if inside {
                hoveredOptionID = key
                keyboardNavigating = false
                highlightedOptionIndex = index
            } else if hoveredOptionID == key {
                hoveredOptionID = nil
            }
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
                    .lineLimit(1...3)
                    .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                    .tint(PromptVisualTokens.sendReadyFill(isDark: isDark))
                    .focused($inputFocused)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .onKeyPress(.return) {
                        guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                        if !isFinalStep {
                            goToNextStep()
                        } else {
                            submitIfPossible()
                        }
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

            if hasQuestions && activeStepIndex > 0 {
                Button(action: goToPreviousStep) {
                    Circle()
                        .fill(PromptVisualTokens.surfaceButton(isDark: isDark))
                        .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                        .overlay(
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(PromptVisualTokens.primaryText(isDark: isDark))
                        )
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                .help("Back")
            }

            if !isFinalStep {
                Button(action: goToNextStep) {
                    HStack(spacing: 4) {
                        Text(activeStepIndex == item.questions.count - 1 ? "Review" : "Next")
                            .font(IslandTheme.Typography.actionButton)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(
                        activeQuestionAnswered
                            ? (isDark ? Color.black : Color.white)
                            : PromptVisualTokens.primaryText(isDark: isDark)
                    )
                    .padding(.horizontal, 11)
                    .frame(height: IslandTheme.Size.composerButton)
                    .background(
                        Capsule(style: .continuous)
                            .fill(activeQuestionAnswered ? accent : PromptVisualTokens.surfaceButton(isDark: isDark))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        activeQuestionAnswered ? accent : PromptVisualTokens.rimNeutral(isDark: isDark),
                                        lineWidth: 0.75
                                    )
                            )
                    )
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                .help("Next")
            } else {
                Button(action: submitIfPossible) {
                    HStack(spacing: 5) {
                        Text(replyMode == .askFriday && item.allowsAskFridayToggle ? "Ask Friday" : "Send")
                            .font(IslandTheme.Typography.actionButton)
                        DropIcon(kind: .sendArrow, size: 11, lineWidth: 2.0)
                    }
                    .foregroundStyle(
                        canSubmit
                            ? PromptVisualTokens.sendReadyInk(isDark: isDark)
                            : PromptVisualTokens.mutedText(isDark: isDark)
                    )
                    .padding(.horizontal, 12)
                    .frame(height: IslandTheme.Size.composerButton)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                canSubmit
                                    ? PromptVisualTokens.sendReadyFill(isDark: isDark)
                                    : PromptVisualTokens.surfaceButton(isDark: isDark)
                            )
                    )
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                .disabled(!canSubmit)
                .help("Send")
            }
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

    private func formattedAnswerSummary(for question: PromptQuestion) -> String {
        guard let ans = answersByQuestion[question.id] else { return "Unanswered" }
        var parts = ans.selected
        let note = ans.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { parts.append(note) }
        return parts.isEmpty ? "Unanswered" : parts.joined(separator: ", ")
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
            answersByQuestion[question.id] = current
        } else {
            current.selected = [label]
            answersByQuestion[question.id] = current
            goToNextStep()
        }
    }

    private func goToNextStep() {
        guard hasQuestions, activeStepIndex < item.questions.count else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
            activeStepIndex += 1
        }
    }

    private func goToPreviousStep() {
        guard hasQuestions, activeStepIndex > 0 else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
            activeStepIndex -= 1
        }
    }

    private func handleKeyEvent(_ event: PromptKeyEvent) {
        if isNoteStep {
            switch event.action {
            case .left:
                goToPreviousStep()
            case .confirm:
                submitIfPossible()
            default:
                break
            }
            return
        }
        guard let question = activeQuestion else {
            if event.action == .confirm {
                submitIfPossible()
            }
            return
        }
        let optionCount = question.options.count
        switch event.action {
        case .up:
            guard optionCount > 0 else { return }
            if keyboardNavigating {
                highlightedOptionIndex = (highlightedOptionIndex - 1 + optionCount) % optionCount
            } else {
                highlightedOptionIndex = optionCount - 1
                keyboardNavigating = true
            }
        case .down:
            guard optionCount > 0 else { return }
            if keyboardNavigating {
                highlightedOptionIndex = (highlightedOptionIndex + 1) % optionCount
            } else {
                highlightedOptionIndex = 0
                keyboardNavigating = true
            }
        case .left:
            goToPreviousStep()
        case .right:
            goToNextStep()
        case .toggle:
            guard optionCount > 0 else { return }
            let idx = min(max(0, highlightedOptionIndex), optionCount - 1)
            keyboardNavigating = true
            toggleOption(question.options[idx].label, in: question)
        case .confirm:
            if keyboardNavigating && optionCount > 0 {
                let idx = min(max(0, highlightedOptionIndex), optionCount - 1)
                toggleOption(question.options[idx].label, in: question)
            } else {
                goToNextStep()
            }
        }
    }

    private func submitIfPossible() {
        guard canSubmit else { return }
        let submission: PromptSubmission
        if hasQuestions {
            var cleaned: [String: PromptAnswer] = [:]
            for question in item.questions {
                if let ans = answersByQuestion[question.id] {
                    let trimmed = ans.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ans.selected.isEmpty || !trimmed.isEmpty {
                        cleaned[question.id] = PromptAnswer(selected: ans.selected, text: trimmed)
                    }
                }
            }
            let note = overallNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackText = item.questions.count == 1 ? (cleaned[item.questions[0].id]?.text ?? "") : ""
            submission = PromptSubmission(
                itemID: item.id,
                mode: item.allowsAskFridayToggle ? replyMode : .direct,
                answers: cleaned,
                text: note.isEmpty ? fallbackText : note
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
        activeStepIndex = 0
        answersByQuestion = [:]
        overallNoteText = ""
        finishedReplyText = ""
        replyMode = .direct
        hoveredOptionID = nil
        highlightedOptionIndex = 0
        keyboardNavigating = false
        measuredScrollBodyHeight = 0
    }
}
