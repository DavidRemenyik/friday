import SwiftUI

public struct QuestionCardView: View {
    public let questions: [ChatQuestion]
    public let summary: String?
    public let allowsAskFridayToggle: Bool
    public let submitLabel: String
    public let onSubmit: (_ mode: String, _ answers: [String: ChatQuestionAnswer], _ text: String) -> Void
    public let onCancel: (() -> Void)?

    @State private var activeIndex = 0
    @State private var selections: [String: [String]] = [:]
    @State private var freeText: [String: String] = [:]
    @State private var overallNote = ""
    @State private var mode = "direct"

    public init(
        questions: [ChatQuestion],
        summary: String? = nil,
        allowsAskFridayToggle: Bool = false,
        submitLabel: String = "Send",
        onSubmit: @escaping (_ mode: String, _ answers: [String: ChatQuestionAnswer], _ text: String) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.questions = questions
        self.summary = summary
        self.allowsAskFridayToggle = allowsAskFridayToggle
        self.submitLabel = submitLabel
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    private var totalSteps: Int {
        questions.isEmpty ? 1 : questions.count + 1
    }

    private var isNoteStep: Bool {
        !questions.isEmpty && activeIndex >= questions.count
    }

    private var activeQuestion: ChatQuestion? {
        guard !questions.isEmpty, activeIndex >= 0, activeIndex < questions.count else { return nil }
        return questions[activeIndex]
    }

    private var hasAnyAnswer: Bool {
        let answeredQ = questions.contains { q in
            let picked = selections[q.id] ?? []
            let note = (freeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !picked.isEmpty || !note.isEmpty
        }
        let hasOverall = !overallNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return answeredQ || hasOverall
    }

    private var canSubmit: Bool {
        hasAnyAnswer || (allowsAskFridayToggle && mode == "ask_friday")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(ChatTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !questions.isEmpty {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(questions.enumerated()), id: \.element.id) { index, q in
                                let selected = index == activeIndex
                                let answered = isAnswered(q)
                                Button {
                                    ChatHaptics.tap()
                                    activeIndex = index
                                } label: {
                                    HStack(spacing: 5) {
                                        if answered {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(selected ? ChatTheme.onMint : ChatTheme.mint)
                                        } else {
                                            Text("\(index + 1)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle(selected ? ChatTheme.onMint : ChatTheme.inkMuted)
                                        }
                                        Text(q.header.isEmpty ? "Q\(index + 1)" : q.header)
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(selected ? ChatTheme.onMint : ChatTheme.inkPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? ChatTheme.mint : ChatTheme.surfaceSubtle,
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(selected ? ChatTheme.mint : ChatTheme.hairline, lineWidth: 0.85)
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            let noteSelected = isNoteStep
                            Button {
                                ChatHaptics.tap()
                                activeIndex = questions.count
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "note.text")
                                        .font(.caption2.weight(.semibold))
                                    Text("Note")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(noteSelected ? ChatTheme.onMint : ChatTheme.inkPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    noteSelected ? ChatTheme.mint : ChatTheme.surfaceSubtle,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(noteSelected ? ChatTheme.mint : ChatTheme.hairline, lineWidth: 0.85)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("\(min(activeIndex + 1, totalSteps)) of \(totalSteps)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(ChatTheme.mint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ChatTheme.mintSoft, in: Capsule())
                        .fixedSize()
                }
            }

            if isNoteStep {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Review & optional note")
                        .font(.headline)
                        .foregroundStyle(ChatTheme.inkPrimary)

                    VStack(spacing: 8) {
                        ForEach(Array(questions.enumerated()), id: \.element.id) { idx, q in
                            let summaryText = formattedAnswer(for: q)
                            let answered = isAnswered(q)
                            Button {
                                ChatHaptics.tap()
                                activeIndex = idx
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: answered ? "checkmark.circle.fill" : "circle.dashed")
                                        .foregroundStyle(answered ? ChatTheme.mint : ChatTheme.inkMuted)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(q.header.isEmpty ? q.question : q.header)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(ChatTheme.inkSecondary)
                                        Text(summaryText)
                                            .font(.subheadline)
                                            .foregroundStyle(answered ? ChatTheme.inkPrimary : ChatTheme.inkMuted)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(
                                    ChatTheme.surfaceSubtle,
                                    in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                        .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextField("Add an optional note…", text: $overallNote, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.subheadline)
                        .foregroundStyle(ChatTheme.inkPrimary)
                        .tint(ChatTheme.mint)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            ChatTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                        )
                }
            } else if let current = activeQuestion {
                VStack(alignment: .leading, spacing: 10) {
                    Text(current.question)
                        .font(.headline)
                        .foregroundStyle(ChatTheme.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    if current.multiSelect {
                        Text("Select one or more")
                            .font(.caption)
                            .foregroundStyle(ChatTheme.inkSecondary)
                    }

                    if !current.options.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(current.options) { option in
                                optionCard(option, for: current)
                            }
                        }
                    }

                    TextField("Or type a custom answer…", text: textBinding(for: current.id), axis: .vertical)
                        .lineLimit(1...4)
                        .font(.subheadline)
                        .foregroundStyle(ChatTheme.inkPrimary)
                        .tint(ChatTheme.mint)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            ChatTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                        )
                }
            }

            if allowsAskFridayToggle {
                Picker("Reply mode", selection: $mode) {
                    Text("Direct").tag("direct")
                    Text("Ask Friday").tag("ask_friday")
                }
                .pickerStyle(.segmented)
            }

            HStack(spacing: 10) {
                if let onCancel {
                    Button(action: onCancel) {
                        Text("Cancel")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(ChatTheme.inkSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(
                                ChatTheme.surfaceSubtle,
                                in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                    .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if activeIndex > 0 {
                    Button {
                        ChatHaptics.tap()
                        withAnimation(.easeOut(duration: 0.16)) {
                            activeIndex = max(0, activeIndex - 1)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.semibold))
                            Text("Back")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(ChatTheme.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            ChatTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                .strokeBorder(ChatTheme.hairline, lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                }

                if !isNoteStep && !questions.isEmpty {
                    let currentAnswered = activeQuestion.map(isAnswered) ?? false
                    Button {
                        ChatHaptics.tap()
                        withAnimation(.easeOut(duration: 0.16)) {
                            activeIndex = min(questions.count, activeIndex + 1)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(activeIndex == questions.count - 1 ? "Review" : "Next")
                                .font(.subheadline.weight(.semibold))
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(currentAnswered ? ChatTheme.onMint : ChatTheme.inkPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            currentAnswered ? ChatTheme.mint : ChatTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                                .strokeBorder(currentAnswered ? ChatTheme.mint : ChatTheme.hairlineStrong, lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: submit) {
                        Text(allowsAskFridayToggle && mode == "ask_friday" ? "Ask Friday" : submitLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(canSubmit ? ChatTheme.onMint : ChatTheme.inkMuted)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(
                                canSubmit ? ChatTheme.mint : ChatTheme.surfaceSubtle,
                                in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                }
            }
        }
        .padding(14)
        .fridayGlass(
            in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous),
            prominent: true,
            borderColor: ChatTheme.hairlineStrong
        )
    }

    private func optionCard(_ option: ChatQuestionOption, for question: ChatQuestion) -> some View {
        let selected = (selections[question.id] ?? []).contains(option.label)
        return Button {
            ChatHaptics.tap()
            toggle(option.label, for: question)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName(selected: selected, multi: question.multiSelect))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(selected ? ChatTheme.mint : ChatTheme.inkMuted)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ChatTheme.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    if !option.description.isEmpty {
                        Text(option.description)
                            .font(.caption)
                            .foregroundStyle(ChatTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                selected ? ChatTheme.mintSoft : ChatTheme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous)
                    .strokeBorder(selected ? ChatTheme.mint : ChatTheme.hairline, lineWidth: selected ? 1.25 : 0.85)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func iconName(selected: Bool, multi: Bool) -> String {
        if multi {
            return selected ? "checkmark.square.fill" : "square"
        }
        return selected ? "checkmark.circle.fill" : "circle"
    }

    private func toggle(_ label: String, for question: ChatQuestion) {
        var current = selections[question.id] ?? []
        if question.multiSelect {
            if let idx = current.firstIndex(of: label) {
                current.remove(at: idx)
            } else {
                current.append(label)
            }
            selections[question.id] = current
        } else {
            selections[question.id] = [label]
            withAnimation(.easeOut(duration: 0.16)) {
                activeIndex = min(questions.count, activeIndex + 1)
            }
        }
    }

    private func formattedAnswer(for question: ChatQuestion) -> String {
        var parts = selections[question.id] ?? []
        let note = (freeText[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { parts.append(note) }
        return parts.isEmpty ? "Unanswered" : parts.joined(separator: ", ")
    }

    private func isAnswered(_ question: ChatQuestion) -> Bool {
        let picked = selections[question.id] ?? []
        let note = (freeText[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !picked.isEmpty || !note.isEmpty
    }

    private func textBinding(for id: String) -> Binding<String> {
        Binding(
            get: { freeText[id] ?? "" },
            set: { freeText[id] = $0 }
        )
    }

    private func submit() {
        var result: [String: ChatQuestionAnswer] = [:]
        var notes: [String] = []
        for q in questions {
            let picked = selections[q.id] ?? []
            let note = (freeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !picked.isEmpty || !note.isEmpty {
                result[q.id] = ChatQuestionAnswer(selected: picked, text: note)
                if !note.isEmpty { notes.append(note) }
            }
        }
        let finalNote = overallNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedText = !finalNote.isEmpty ? finalNote : notes.joined(separator: "\n")
        onSubmit(allowsAskFridayToggle ? mode : "direct", result, combinedText)
    }
}
