import AppKit
import FridayChat
import SwiftUI

struct DropBubbleItem: Identifiable, Equatable {
    let id: String
    let fromUser: Bool
    let text: String
    let isNudge: Bool
}

private struct BubbleStackContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct DropComposerBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let faceInputs: FaceInputs
    let reduceMotion: Bool
    let onSend: (String) -> Void
    let onClose: () -> Void
    let onOpenChatWindow: () -> Void
    let onNewChat: () -> Void
    let onPromptStepBack: () -> Void
    let onPromptStepNext: () -> Void
    let onPromptSubmit: () -> Void

    @FocusState private var inputFocused: Bool
    @State private var hoveredTool: String?

    private var activePrompt: IslandPromptItem? {
        guard model.composeShowsPrompt else { return nil }
        return model.activePrompt(in: state)
    }

    private var hasQuestions: Bool {
        guard let prompt = activePrompt else { return false }
        return prompt.isQuestion && !prompt.questions.isEmpty
    }

    private var isNoteStep: Bool {
        guard let prompt = activePrompt, hasQuestions else { return false }
        return model.promptStepIndex >= prompt.questions.count
    }

    private var isFinalStep: Bool {
        !hasQuestions || isNoteStep
    }

    private var activeQuestion: PromptQuestion? {
        guard let prompt = activePrompt, hasQuestions,
              model.promptStepIndex >= 0, model.promptStepIndex < prompt.questions.count else { return nil }
        return prompt.questions[model.promptStepIndex]
    }

    private var activeQuestionAnswered: Bool {
        guard let q = activeQuestion else { return false }
        return model.isQuestionAnswered(q.id)
    }

    private var promptAccent: Color {
        guard let prompt = activePrompt else { return IslandTheme.Colors.accentSystem }
        return PromptVisualTokens.accent(for: prompt, isDark: true)
    }

    private var inputBinding: Binding<String> {
        guard let prompt = activePrompt else { return $model.composeDraft }
        if isNoteStep {
            return $model.promptNoteDraft
        }
        if let question = activeQuestion {
            return Binding(
                get: { model.promptAnswers[question.id]?.text ?? "" },
                set: { newValue in
                    var current = model.promptAnswers[question.id] ?? PromptAnswer()
                    current.text = newValue
                    model.promptAnswers[question.id] = current
                }
            )
        }
        _ = prompt
        return $model.composeDraft
    }

    private var currentText: String {
        inputBinding.wrappedValue
    }

    private var placeholderText: String {
        if let prompt = activePrompt {
            if model.promptReplyMode == .askFriday && prompt.allowsAskFridayToggle {
                return "Ask Friday about this…"
            }
            if isNoteStep {
                return "Add an optional note…"
            }
            if hasQuestions {
                return "Or type a custom answer…"
            }
            return "Reply to \(prompt.agent)…"
        }
        if state.projectPickerOpen { return "Search…" }
        return state.chatReplying ? "Friday is replying…" : "Ask \(state.dropChatKind?.title ?? "Friday")"
    }

    private var canSendChat: Bool {
        !model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmitPrompt: Bool {
        guard let prompt = activePrompt else { return false }
        return model.canSubmitPrompt(prompt)
    }

    private var showsChatActionButtons: Bool {
        activePrompt == nil && (state.projectPickerOpen || !canSendChat) && !state.chatReplying
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 6) {
                Group {
                    if let prompt = activePrompt, prompt.isAgentPrompt {
                        AgentFaceView(
                            look: AgentEyeLook.derive(from: prompt.agentKey),
                            inputs: faceInputs,
                            isLight: false,
                            reduceMotion: reduceMotion,
                            gaze: IslandPointerGaze.vector
                        )
                    } else {
                        FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: IslandPointerGaze.vector)
                    }
                }
                .frame(width: 28, height: 28)
                .padding(.bottom, 4)

                ZStack(alignment: .leading) {
                    if currentText.isEmpty {
                        Text(placeholderText)
                            .font(IslandTheme.Typography.composerInput)
                            .foregroundStyle(IslandTheme.Colors.composerPlaceholder)
                            .lineLimit(1)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }

                    TextField("", text: inputBinding, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(IslandTheme.Typography.composerInput)
                        .lineSpacing(5)
                        .lineLimit(1...5)
                        .foregroundStyle(Color.white)
                        .tint(activePrompt == nil ? IslandTheme.Colors.accentSystem : promptAccent)
                        .focused($inputFocused)
                        .padding(.vertical, 7)
                        .onKeyPress(.return) {
                            guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                            handleReturnKey()
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            if state.projectPickerOpen {
                                closeProjectPicker()
                            } else {
                                onClose()
                            }
                            return .handled
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if showsChatActionButtons {
                    HStack(spacing: 4) {
                        if state.projectPickerOpen {
                            projectButton
                        } else {
                            if !state.chat.isEmpty {
                                composerIconButton(kind: .newChat, label: "New chat", action: onNewChat)
                            }
                            projectButton
                            chatKindToggle
                            composerIconButton(
                                kind: .expand,
                                label: "Open Friday Agents Chat",
                                action: onOpenChatWindow
                            )
                        }
                    }
                    .padding(.bottom, 4)
                }

                trailingActionControls
                    .padding(.bottom, 4)
            }

            if let prompt = activePrompt, prompt.allowsAskFridayToggle {
                promptModeStrip(for: prompt)
                    .padding(.leading, 34)
                    .padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onAppear {
            state.dropChatKind = nil
            state.projectPickerOpen = false
            state.pendingProjectMessage = nil
            state.refreshProjects()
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

    @ViewBuilder
    private var trailingActionControls: some View {
        if let prompt = activePrompt {
            HStack(spacing: 4) {
                if hasQuestions && model.promptStepIndex > 0 {
                    Button(action: onPromptStepBack) {
                        Circle()
                            .fill(IslandTheme.Colors.surfaceButton)
                            .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                            .overlay(
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                            )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                    .help("Back")
                }

                if !isFinalStep {
                    Button(action: onPromptStepNext) {
                        HStack(spacing: 4) {
                            Text(model.promptStepIndex == prompt.questions.count - 1 ? "Review" : "Next")
                                .font(IslandTheme.Typography.actionButton)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(activeQuestionAnswered ? Color.black : Color.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .frame(height: IslandTheme.Size.composerButton)
                        .background(
                            Capsule(style: .continuous)
                                .fill(activeQuestionAnswered ? promptAccent : IslandTheme.Colors.surfaceButton)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .help("Next")
                } else if model.promptReplyMode == .askFriday && prompt.allowsAskFridayToggle {
                    Button(action: onPromptSubmit) {
                        HStack(spacing: 4) {
                            Text("Ask Friday")
                                .font(IslandTheme.Typography.actionButton)
                            DropIcon(kind: .sendArrow, size: 11, lineWidth: 2.0)
                        }
                        .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
                        .padding(.horizontal, 10)
                        .frame(height: IslandTheme.Size.composerButton)
                        .background(
                            Capsule(style: .continuous)
                                .fill(IslandTheme.Colors.accentSystem)
                        )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.94))
                    .help("Ask Friday")
                } else {
                    Button(action: onPromptSubmit) {
                        Circle()
                            .fill(canSubmitPrompt ? IslandTheme.Colors.accentSystem : IslandTheme.Colors.composerSendIdleFill)
                            .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                            .overlay(
                                DropIcon(kind: .sendArrow, size: 14, lineWidth: 2.0)
                                    .foregroundStyle(canSubmitPrompt ? IslandTheme.Colors.composerSendReadyInk : IslandTheme.Colors.composerActionIcon)
                            )
                    }
                    .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                    .disabled(!canSubmitPrompt)
                    .help("Send")
                }
            }
        } else {
            Button(action: submitChatDraft) {
                Circle()
                    .fill(canSendChat ? IslandTheme.Colors.accentSystem : IslandTheme.Colors.composerSendIdleFill)
                    .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                    .overlay(
                        DropIcon(kind: .sendArrow, size: 14, lineWidth: 2.0)
                            .foregroundStyle(canSendChat ? IslandTheme.Colors.composerSendReadyInk : IslandTheme.Colors.composerActionIcon)
                    )
            }
            .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
            .disabled(!canSendChat)
            .help("Send")
        }
    }

    private func promptModeStrip(for prompt: IslandPromptItem) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                modePill(title: "Direct", mode: .direct)
                modePill(title: "Ask Friday", mode: .askFriday)
            }
            .padding(2)
            .background(
                Capsule(style: .continuous)
                    .fill(IslandTheme.Colors.surfaceRow)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                    )
            )

            Spacer(minLength: 4)

            Text(model.promptReplyMode == .direct ? "Direct to \(prompt.agent)" : "Opens Friday chat")
                .font(IslandTheme.Typography.rowDetail)
                .foregroundStyle(IslandTheme.Colors.textMuted)
                .lineLimit(1)
        }
    }

    private func modePill(title: String, mode: PromptReplyMode) -> some View {
        let selected = model.promptReplyMode == mode
        return Button {
            guard model.promptReplyMode != mode else { return }
            IslandHaptics.play(.optionSelected)
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                model.promptReplyMode = mode
            }
        } label: {
            Text(title)
                .font(IslandTheme.Typography.actionButton)
                .foregroundStyle(selected ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? IslandTheme.Colors.surfaceButton : .clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var projectButton: some View {
        let hovered = hoveredTool == "project"
        let open = state.projectPickerOpen
        return Button {
            IslandHaptics.play(.optionSelected)
            if open {
                closeProjectPicker()
            } else {
                model.composeDraft = ""
                state.refreshProjects()
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                    state.projectPickerOpen = true
                }
            }
            inputFocused = true
        } label: {
            Circle()
                .fill(open ? IslandTheme.Colors.surfaceButton : (hovered ? IslandTheme.Colors.composerActionHoverFill : .clear))
                .frame(width: IslandTheme.Size.composerButton, height: IslandTheme.Size.composerButton)
                .overlay(
                    DropProjectIcon(project: state.dropProject, size: 14)
                        .foregroundStyle(open || hovered ? Color.white : IslandTheme.Colors.composerActionIcon)
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                if inside {
                    hoveredTool = "project"
                } else if hoveredTool == "project" {
                    hoveredTool = nil
                }
            }
        }
        .help(state.dropProject.map { "Project: \($0.title)" } ?? "Pick a project")
    }

    private func closeProjectPicker() {
        model.composeDraft = ""
        state.pendingProjectMessage = nil
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
            state.projectPickerOpen = false
        }
    }

    private func pickFirstProject() {
        let query = model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = state.projectMatches(query).first {
            model.composeDraft = ""
            state.pickProject(first.path)
        } else if !query.isEmpty {
            model.composeDraft = ""
            state.createProject(query)
        }
    }

    private var chatKindToggle: some View {
        HStack(spacing: 1) {
            ForEach(DropChatKind.allCases, id: \.self) { kind in
                let selected = state.dropChatKind == kind
                Button {
                    IslandHaptics.play(.optionSelected)
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                        state.dropChatKind = selected ? nil : kind
                    }
                } label: {
                    Text(kind.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(selected ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(selected ? IslandTheme.Colors.surfaceButton : .clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .frame(height: IslandTheme.Size.composerButton)
        .background(
            Capsule(style: .continuous)
                .fill(IslandTheme.Colors.surfaceRow)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                )
        )
        .fixedSize()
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

    private func handleReturnKey() {
        if activePrompt != nil {
            if !isFinalStep {
                onPromptStepNext()
            } else if canSubmitPrompt {
                onPromptSubmit()
            }
            return
        }
        submitChatDraft()
    }

    private func submitChatDraft() {
        if state.projectPickerOpen {
            pickFirstProject()
            return
        }
        let trimmed = model.composeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.composeDraft = ""
        onSend(trimmed)
    }
}

struct DropProjectIcon: View {
    let project: DropProject?
    let size: CGFloat

    private static let images = NSCache<NSString, NSImage>()

    private static let tints: [String: Color] = [
        "gray": Color(red: 0.612, green: 0.639, blue: 0.686), "red": Color(red: 0.973, green: 0.443, blue: 0.443),
        "orange": Color(red: 0.984, green: 0.573, blue: 0.235), "amber": Color(red: 0.984, green: 0.749, blue: 0.141),
        "yellow": Color(red: 0.980, green: 0.800, blue: 0.082), "lime": Color(red: 0.639, green: 0.902, blue: 0.208),
        "green": Color(red: 0.290, green: 0.871, blue: 0.502), "emerald": Color(red: 0.204, green: 0.827, blue: 0.600),
        "teal": Color(red: 0.176, green: 0.831, blue: 0.749), "cyan": Color(red: 0.133, green: 0.827, blue: 0.933),
        "sky": Color(red: 0.220, green: 0.741, blue: 0.973), "blue": Color(red: 0.376, green: 0.647, blue: 0.980),
        "indigo": Color(red: 0.506, green: 0.549, blue: 0.973), "violet": Color(red: 0.655, green: 0.545, blue: 0.980),
        "purple": Color(red: 0.753, green: 0.518, blue: 0.988), "fuchsia": Color(red: 0.910, green: 0.475, blue: 0.976),
        "pink": Color(red: 0.957, green: 0.447, blue: 0.714), "rose": Color(red: 0.984, green: 0.443, blue: 0.522),
    ]

    private static func image(_ path: String) -> NSImage? {
        if let cached = images.object(forKey: path as NSString) { return cached }
        guard let loaded = NSImage(contentsOfFile: path) else { return nil }
        images.setObject(loaded, forKey: path as NSString)
        return loaded
    }

    var body: some View {
        if let path = project?.iconPath, let image = Self.image(path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else if let emoji = project?.emoji {
            Text(emoji)
                .font(.system(size: size * 0.82))
                .frame(width: size, height: size)
        } else if let letters = project?.letters {
            let tint = Self.tints[project?.color ?? ""] ?? Color.white
            Text(letters)
                .font(.system(size: size * 0.5, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(tint.opacity(0.14)))
        } else {
            Image(systemName: "folder")
                .font(.system(size: size * 0.78, weight: .medium))
                .frame(width: size, height: size)
        }
    }
}

struct DropProjectPicker: View {
    @ObservedObject var state: AppState
    let query: String
    let columnWidth: CGFloat
    let maxHeight: CGFloat
    let glassStyle: GlassStyle
    let glassClarity: Double
    let onMeasuredHeight: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered: String?
    @State private var contentHeight: CGFloat = 0

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? IslandTheme.Colors.bubbleGlassDarkText : IslandTheme.Colors.bubbleGlassLightText }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let matches = state.projectMatches(query)
        let canCreate = !trimmedQuery.isEmpty && !matches.contains { $0.title.caseInsensitiveCompare(trimmedQuery) == .orderedSame }
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.bubble, style: .continuous)
        ScrollView(.vertical) {
            VStack(spacing: 2) {
                ForEach(Array(matches.enumerated()), id: \.element.id) { index, project in
                    row(id: project.id, highlighted: index == 0, action: { state.pickProject(project.path) }) {
                        DropProjectIcon(project: project, size: 18)
                            .foregroundStyle(ink.opacity(0.8))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(ink)
                                .lineLimit(1)
                            Text((project.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 10.5))
                                .foregroundStyle(ink.opacity(0.55))
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer(minLength: 0)
                        if project.path == state.dropProjectPath {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(IslandTheme.Colors.accentSystem)
                        }
                    }
                }
                if canCreate {
                    row(id: "new", highlighted: matches.isEmpty, action: { state.createProject(trimmedQuery) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.8))
                            .frame(width: 18, height: 18)
                        Text("New project \u{201C}\(trimmedQuery)\u{201D}")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                } else if matches.isEmpty {
                    Text("Type a name to start a new project")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ink.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                }
            }
            .padding(5)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: BubbleStackContentHeightKey.self, value: geo.size.height)
                }
            )
        }
        .scrollIndicators(.never)
        .onPreferenceChange(BubbleStackContentHeightKey.self) { height in
            contentHeight = height
            onMeasuredHeight(min(height, maxHeight))
        }
        .frame(width: columnWidth, height: min(max(contentHeight, 40), maxHeight))
        .background(
            DropGlassFill(
                shape: shape,
                style: GlassSettings.effectiveStyle(glassStyle, reduceTransparency: reduceTransparency),
                clarity: glassClarity,
                isDark: isDark
            )
        )
        .clipShape(shape)
    }

    private func row<Content: View>(id: String, highlighted: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        let lit = hovered == id || (hovered == nil && highlighted)
        return Button(action: action) {
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(lit ? ink.opacity(0.10) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hovered = id
            } else if hovered == id {
                hovered = nil
            }
        }
    }
}

struct DropBubbleStackView: View {
    let items: [DropBubbleItem]
    let prompt: IslandPromptItem?
    let promptCount: Int
    let promptIndex: Int
    @ObservedObject var model: IslandModel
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
    let onSelectPromptIndex: (Int) -> Void
    let onDismissPrompt: (String) -> Void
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
                            onFocus: onPromptFocus
                        )
                        .id("prompt-\(prompt.id)")
                    } else {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            let staggerIndex = stackUp ? items.count - 1 - index + pendingOffset : index
                            DropGlassBubbleRow(
                                item: item,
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

private struct DropPromptBubbleRow: View {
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
        .onTapGesture {
            onFocus()
        }
        .offset(y: yOffset)
        .scaleEffect(scale, anchor: .bottomLeading)
        .opacity(opacity)
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.16)
                : (exiting ? IslandTheme.Motion.bubbleExitCurve : IslandTheme.Motion.bubbleMoveSpring),
            value: visible
        )
        .animation(
            reduceMotion ? .easeOut(duration: 0.16) : IslandTheme.Motion.bubbleExitCurve,
            value: exiting
        )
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
                hoveredControl = inside ? "dismiss" : (hoveredControl == "dismiss" ? nil : hoveredControl)
            }
            .help("Dismiss")
        }
    }

    private func miniHeaderButton(id: String, systemName: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredControl == id && !disabled
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(disabled ? palette.textMuted.opacity(0.45) : (hovered ? primaryText : palette.textSecondary))
                .frame(width: 18, height: 18)
                .background(Circle().fill(hovered ? palette.surfaceButton : .clear))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { inside in
            hoveredControl = inside ? id : (hoveredControl == id ? nil : hoveredControl)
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
                        Button {
                            onFocus()
                            if model.promptStepIndex != idx {
                                IslandHaptics.play(.optionSelected)
                                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                                    model.selectPromptStep(idx)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if answered {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(accent)
                                } else {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(isSelected ? accent : palette.textMuted)
                                }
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

                    let noteSelected = isNoteStep
                    let hasNote = !model.promptNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        onFocus()
                        if model.promptStepIndex != item.questions.count {
                            IslandHaptics.play(.optionSelected)
                            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                                model.selectPromptStep(item.questions.count)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: hasNote ? "checkmark" : "note.text")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(noteSelected || hasNote ? accent : palette.textMuted)
                            Text("Note")
                                .font(IslandTheme.Typography.actionButton)
                                .foregroundStyle(noteSelected ? primaryText : palette.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(noteSelected ? accent.opacity(isDark ? 0.22 : 0.16) : palette.surfaceRow)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            noteSelected ? accent.opacity(0.65) : palette.rimSubtle,
                                            lineWidth: noteSelected ? 1.0 : 0.75
                                        )
                                )
                        )
                    }
                    .buttonStyle(.plain)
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
                    .fill(
                        selected
                            ? accent.opacity(isDark ? 0.18 : 0.13)
                            : ((hovered || keyFocused) ? palette.surfaceRowHover : palette.surfaceRow)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                keyFocused
                                    ? accent.opacity(0.85)
                                    : (selected ? accent.opacity(0.55) : palette.rimSubtle),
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
                if line.hasPrefix("- ") || line.hasPrefix("• ") {
                    let content = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    HStack(alignment: .top, spacing: 6) {
                        Circle()
                            .fill(accent.opacity(0.85))
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 6)
                        markdownLine(content)
                            .font(IslandTheme.Typography.bubbleText)
                            .lineSpacing(3)
                            .foregroundStyle(primaryText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    markdownLine(line)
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

    private func markdownLine(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: text, options: options) {
            return Text(attributed)
        }
        return Text(text)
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

    var body: some View {
        let trimmedAction: String = actionText.trimmingCharacters(in: .whitespacesAndNewlines)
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
        .opacity(visible && !exiting ? 1 : 0)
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
