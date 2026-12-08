import SwiftUI

struct DropPromptBubbleRow: View {
    let item: IslandPromptItem
    let totalCount: Int
    let currentIndex: Int
    @ObservedObject var model: IslandModel
    let maxBubbleWidth: CGFloat
    let stackUp: Bool
    let visible: Bool
    let exiting: Bool
    let glassStyle: GlassStyle
    let glassClarity: Double
    let reduceMotion: Bool
    let onSelectIndex: (Int) -> Void
    let onDismiss: () -> Void
    let onDismissAll: () -> Void
    let onLeaveUnread: (() -> Void)?
    let onFocus: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hoveredOptionID: String?
    @State private var hoveredControl: String?

    private var isDark: Bool { colorScheme == .dark }
    private var palette: IslandPalette { isDark ? .dark : .light }
    private var effectiveGlass: GlassStyle {
        GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency)
    }
    private var accent: Color {
        PromptVisualTokens.accent(for: item, isDark: isDark)
    }
    private var primaryText: Color {
        isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText
    }
    private var hasQuestions: Bool {
        item.isQuestion && !item.questions.isEmpty
    }
    private var totalSteps: Int {
        hasQuestions ? item.questions.count + 1 : 1
    }
    private var isNoteStep: Bool {
        hasQuestions && model.promptStepIndex >= item.questions.count
    }
    private var activeQuestion: PromptQuestion? {
        guard hasQuestions, model.promptStepIndex >= 0, model.promptStepIndex < item.questions.count else { return nil }
        return item.questions[model.promptStepIndex]
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: IslandTheme.Radius.bubble,
            bottomLeadingRadius: IslandTheme.Radius.bubbleTail,
            bottomTrailingRadius: IslandTheme.Radius.bubble,
            topTrailingRadius: IslandTheme.Radius.bubble,
            style: .continuous
        )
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar

            if hasQuestions {
                stepTabsBar
            }

            if isNoteStep {
                noteReviewBody
            } else if let question = activeQuestion {
                questionBody(question)
            } else {
                finishedBody
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 11)
        .padding(.horizontal, 13)
        .frame(maxWidth: maxBubbleWidth, alignment: .leading)
        .background(
            DropGlassFill(
                shape: shape,
                style: effectiveGlass,
                clarity: glassClarity,
                isDark: isDark
            )
            .overlay(
                shape.strokeBorder(accent.opacity(isDark ? 0.28 : 0.22), lineWidth: 0.75)
            )
        )
        .contentShape(shape)
        .simultaneousGesture(
            TapGesture().onEnded {
                onFocus()
            }
        )
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: .bottomLeading)
        .opacity(opacity)
        .animation(visibleAnimation, value: visible)
        .animation(
            reduceMotion ? .easeOut(duration: 0.16) : IslandTheme.Motion.bubbleExitCurve,
            value: exiting
        )
    }

    private var visibleAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.16) }
        return exiting ? IslandTheme.Motion.bubbleExitCurve : IslandTheme.Motion.bubbleMoveSpring
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 7, height: 7)

            Text(item.sourceLabel)
                .font(IslandTheme.Typography.actionButton)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if totalCount > 1 {
                HStack(spacing: 2) {
                    miniHeaderButton(id: "prev", systemName: "chevron.left", disabled: currentIndex <= 0) {
                        onSelectIndex(max(0, currentIndex - 1))
                    }
                    Text("\(currentIndex + 1)/\(totalCount)")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 2)
                    miniHeaderButton(id: "next", systemName: "chevron.right", disabled: currentIndex >= totalCount - 1) {
                        onSelectIndex(min(totalCount - 1, currentIndex + 1))
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 1.5)
                .background(Capsule(style: .continuous).fill(palette.surfaceRow))

                Button(action: onDismissAll) {
                    Text("Cancel all")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(hoveredControl == "dismissAll" ? primaryText : palette.textSecondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(hoveredControl == "dismissAll" ? palette.surfaceButton : palette.surfaceRow)
                        )
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        hoveredControl = "dismissAll"
                    } else if hoveredControl == "dismissAll" {
                        hoveredControl = nil
                    }
                }
                .help("Cancel all")
            }

            if let onLeaveUnread {
                miniHeaderButton(id: "unread", systemName: "envelope.badge", disabled: false, action: onLeaveUnread)
                    .help("Leave as unread")
            }

            Button(action: onDismiss) {
                DropIcon(kind: .close, size: 9.5, lineWidth: 1.6)
                    .foregroundStyle(hoveredControl == "dismiss" ? primaryText : palette.textMuted)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle().fill(hoveredControl == "dismiss" ? palette.surfaceButton : .clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside {
                    hoveredControl = "dismiss"
                } else if hoveredControl == "dismiss" {
                    hoveredControl = nil
                }
            }
            .help("Dismiss")
        }
    }

    private func miniHeaderButton(id: String, systemName: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredControl == id && !disabled
        let ink: Color = if disabled {
            palette.textMuted.opacity(0.45)
        } else if hovered {
            primaryText
        } else {
            palette.textSecondary
        }
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 18, height: 18)
                .background(Circle().fill(hovered ? palette.surfaceButton : .clear))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { inside in
            if inside {
                hoveredControl = id
            } else if hoveredControl == id {
                hoveredControl = nil
            }
        }
    }

    private var stepTabsBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(item.questions.enumerated()), id: \.element.id) { idx, question in
                        let isSelected = idx == model.promptStepIndex
                        let answered = model.isQuestionAnswered(question.id)
                        let title = question.header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Q\(idx + 1)"
                            : question.header
                        stepTabButton(step: idx, title: title, isSelected: isSelected) {
                            if answered {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(accent)
                            } else {
                                Text("\(idx + 1)")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(isSelected ? accent : palette.textMuted)
                            }
                        }
                    }

                    let hasNote = !model.promptNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    stepTabButton(step: item.questions.count, title: "Note", isSelected: isNoteStep) {
                        Image(systemName: hasNote ? "checkmark" : "note.text")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(isNoteStep || hasNote ? accent : palette.textMuted)
                    }
                }
            }

            Text("\(min(model.promptStepIndex + 1, totalSteps))/\(totalSteps)")
                .font(IslandTheme.Typography.badge)
                .foregroundStyle(accent)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(accent.opacity(isDark ? 0.16 : 0.12)))
                .fixedSize()
        }
    }

    private func stepTabButton<Icon: View>(
        step: Int,
        title: String,
        isSelected: Bool,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        Button {
            onFocus()
            if model.promptStepIndex != step {
                IslandHaptics.play(.optionSelected)
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                    model.selectPromptStep(step)
                }
            }
        } label: {
            HStack(spacing: 4) {
                icon()
                Text(title)
                    .font(IslandTheme.Typography.actionButton)
                    .foregroundStyle(isSelected ? primaryText : palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? accent.opacity(isDark ? 0.22 : 0.16) : palette.surfaceRow)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? accent.opacity(0.65) : palette.rimSubtle,
                                lineWidth: isSelected ? 1.0 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func questionBody(_ question: PromptQuestion) -> some View {
        let trimmedSummary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuestion = question.question.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(question.question)
                    .font(IslandTheme.Typography.panelTitle)
                    .foregroundStyle(primaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if question.multiSelect {
                    Text("Select one or more")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(palette.textMuted)
                } else if !trimmedSummary.isEmpty && trimmedSummary != trimmedQuestion {
                    Text(trimmedSummary)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(palette.textSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }

            if !question.options.isEmpty {
                VStack(spacing: 5) {
                    ForEach(Array(question.options.enumerated()), id: \.element.id) { optIdx, option in
                        optionRow(option: option, index: optIdx, question: question)
                            .id("opt-\(question.id)-\(optIdx)")
                    }
                }
            }
        }
    }

    private func optionRow(option: PromptOption, index: Int, question: PromptQuestion) -> some View {
        let selected = model.isOptionSelected(option.label, in: question.id)
        let optKey = "\(question.id)::\(option.id)"
        let hovered = hoveredOptionID == optKey
        let keyFocused = model.promptKeyboardNavigating && model.promptHighlightedOption == index
        let fillColor: Color = if selected {
            accent.opacity(isDark ? 0.18 : 0.13)
        } else if hovered || keyFocused {
            palette.surfaceRowHover
        } else {
            palette.surfaceRow
        }
        let borderColor: Color = if keyFocused {
            accent.opacity(0.85)
        } else if selected {
            accent.opacity(0.55)
        } else {
            palette.rimSubtle
        }

        return Button {
            onFocus()
            model.promptKeyboardNavigating = false
            model.promptHighlightedOption = index
            model.promptLastHapticKey = optKey
            model.toggleOption(option.label, in: question)
            IslandHaptics.play(.optionSelected)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                optionIndicator(selected: selected, multiSelect: question.multiSelect)
                    .padding(.top, 1.5)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(IslandTheme.Typography.rowTitle)
                        .foregroundStyle(primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    if !option.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(option.description)
                            .font(IslandTheme.Typography.rowDetail)
                            .foregroundStyle(palette.textMuted)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(fillColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                borderColor,
                                lineWidth: (keyFocused || selected) ? 1.15 : 0.75
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredOptionID = optKey
                model.promptKeyboardNavigating = false
                model.promptHighlightedOption = index
                IslandHaptics.stepOption(currentKey: &model.promptLastHapticKey, nextKey: optKey)
            } else if hoveredOptionID == optKey {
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
                            .strokeBorder(selected ? accent : palette.rimNeutral, lineWidth: 1.25)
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
                            .strokeBorder(selected ? accent : palette.rimNeutral, lineWidth: 1.25)
                    )
                if selected {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)
                }
            }
        }
    }

    private var noteReviewBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Review & optional note")
                .font(IslandTheme.Typography.panelTitle)
                .foregroundStyle(primaryText)

            VStack(spacing: 5) {
                ForEach(Array(item.questions.enumerated()), id: \.element.id) { idx, question in
                    let answered = model.isQuestionAnswered(question.id)
                    let summary = model.formattedAnswerSummary(for: question)
                    Button {
                        onFocus()
                        IslandHaptics.play(.optionSelected)
                        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                            model.selectPromptStep(idx)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: answered ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(answered ? accent : palette.textMuted)
                                .padding(.top, 1.5)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(question.header.isEmpty ? question.question : question.header)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)

                                Text(summary)
                                    .font(IslandTheme.Typography.rowTitle)
                                    .foregroundStyle(answered ? primaryText : palette.textMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("Edit")
                                .font(IslandTheme.Typography.badge)
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                                .fill(palette.surfaceRow)
                                .overlay(
                                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                                        .strokeBorder(palette.rimSubtle, lineWidth: 0.75)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var finishedBody: some View {
        let bodyText = item.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.preview
            : item.summary
        let lines = bodyText
            .replacingOccurrences(of: "\r", with: "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }

        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let isBullet = line.hasPrefix("- ") || line.hasPrefix("• ")
                let content = isBullet ? String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) : line
                HStack(alignment: .top, spacing: 6) {
                    if isBullet {
                        Circle()
                            .fill(accent.opacity(0.85))
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 6)
                    }
                    inlineMarkdownText(content)
                        .font(IslandTheme.Typography.bubbleText)
                        .lineSpacing(3)
                        .foregroundStyle(primaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
