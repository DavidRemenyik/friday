import AppKit
import FridayChat
import SwiftUI

enum AgentHomeFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case waiting = "Waiting"
    case running = "Running"
    case finished = "Done"

    var id: String { rawValue }
}

private struct AgentHomeContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct AgentHomeView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: IslandModel
    let layout: IslandSurfaceLayout
    let faceInputs: FaceInputs
    let reduceMotion: Bool
    let onClose: () -> Void
    let onQuickAction: (DropAction) -> Void
    let onOpenAgentPrompt: (String) -> Void
    let onOpenFridayPrompt: (String) -> Void
    let onDismissPrompt: (String) -> Void
    let onMeasuredHeight: (CGFloat) -> Void

    @State private var hoveredRowID: String?
    @State private var hoveredAction: DropAction?
    @State private var hoveredClose = false
    @State private var measuredBodyHeight: CGFloat = 0

    private var palette: IslandPalette { .dark }
    private var notchH: CGFloat { max(model.screen.notchHeight, 32) }
    private var sidePad: CGFloat { layout.isVerticalEdge ? 0 : layout.earRadius }
    private var topPad: CGFloat { layout.isVerticalEdge ? layout.earRadius : 0 }
    private var bottomPad: CGFloat { layout.isVerticalEdge ? layout.earRadius : 0 }

    private var waitingItems: [IslandPromptItem] { state.waitingAgentPrompts }
    private var runningItems: [RunningAgentJob] { state.activeRunningAgents }
    private var finishedItems: [IslandPromptItem] { state.finishedAgentPrompts }
    private var fridayPrompt: IslandPromptItem? { state.fridayPrompts.first }
    private var hasAnyAgents: Bool { state.hasAnyAgents }

    private var showWaiting: Bool {
        !waitingItems.isEmpty && (model.agentHomeFilter == .all || model.agentHomeFilter == .waiting)
    }

    private var showRunning: Bool {
        !runningItems.isEmpty && (model.agentHomeFilter == .all || model.agentHomeFilter == .running)
    }

    private var showFinished: Bool {
        !finishedItems.isEmpty && (model.agentHomeFilter == .all || model.agentHomeFilter == .finished)
    }

    private var chromeHeight: CGFloat {
        var h: CGFloat = 0
        if !layout.isHardwareNotch { h += 39 }
        if hasAnyAgents { h += 34 }
        return h
    }

    private var maxScrollHeight: CGFloat {
        max(100, layout.agentHomeMaxBodyHeight - chromeHeight)
    }

    private var overflows: Bool {
        measuredBodyHeight > maxScrollHeight + 1
    }

    var body: some View {
        let shown = model.agentHomeContentShown
        VStack(spacing: 0) {
            if topPad > 0 {
                Color.clear.frame(height: topPad)
            }

            if layout.isHardwareNotch {
                notchTopHeader
            } else {
                standardTopHeader
            }

            Rectangle()
                .fill(IslandTheme.Colors.divider)
                .frame(height: 1)
                .padding(.horizontal, sidePad + IslandTheme.Spacing.md)

            VStack(spacing: 0) {
                if hasAnyAgents {
                    filterStrip
                        .padding(.horizontal, sidePad + IslandTheme.Spacing.md)
                        .padding(.top, IslandTheme.Spacing.sm)
                        .padding(.bottom, IslandTheme.Spacing.xs)
                }

                bodyScrollArea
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
        .onChange(of: state.runningAgents) { _, _ in
            reconcileFilter()
        }
        .onChange(of: state.prompts) { _, _ in
            reconcileFilter()
        }
        .onChange(of: state.localAgentPrompts) { _, _ in
            reconcileFilter()
        }
    }

    private var notchTopHeader: some View {
        let notchW = model.screen.notchWidth
        let bodyW = layout.dropWidth - layout.earRadius * 2
        let wingW = max(0, (bodyW - notchW) * 0.5)

        return HStack(spacing: 0) {
            Button(action: onClose) {
                HStack(spacing: 6) {
                    FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: IslandPointerGaze.vector)
                        .frame(width: 30, height: notchH - 6)
                    Text("Home")
                        .font(IslandTheme.Typography.wingLabel)
                        .foregroundStyle(IslandTheme.Colors.textSecondary)
                        .lineLimit(1)
                }
                .frame(width: wingW, height: notchH, alignment: .center)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Home")

            Color.clear.frame(width: notchW)

            HStack(spacing: 2) {
                ForEach(DropAction.allCases, id: \.self) { action in
                    quickActionButton(for: action)
                }
            }
            .frame(width: wingW, height: notchH, alignment: .center)
        }
        .padding(.horizontal, layout.earRadius)
        .frame(height: notchH)
    }

    private var standardTopHeader: some View {
        HStack(spacing: IslandTheme.Spacing.sm) {
            Button(action: onClose) {
                HStack(spacing: 6) {
                    FridayFace(inputs: faceInputs, isLight: false, reduceMotion: reduceMotion, gaze: IslandPointerGaze.vector)
                        .frame(width: 28, height: 24)
                    Text("Home")
                        .font(IslandTheme.Typography.panelTitle)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Home")

            Spacer(minLength: IslandTheme.Spacing.xs)

            HStack(spacing: 2) {
                ForEach(DropAction.allCases, id: \.self) { action in
                    quickActionButton(for: action)
                }
                closeCircleButton
                    .padding(.leading, 2)
            }
        }
        .padding(.horizontal, sidePad + IslandTheme.Spacing.md)
        .frame(height: 38)
    }

    private func quickActionButton(for action: DropAction) -> some View {
        let isFocused = hoveredAction == action
        let label: String = {
            switch action {
            case .talk: return "Talk"
            case .chat: return "Chat"
            case .dashboard: return "Dashboard"
            case .today: return "Today"
            }
        }()

        return Button {
            IslandHaptics.play(.optionSelected)
            onQuickAction(action)
        } label: {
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
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredAction = action
            } else if hoveredAction == action {
                hoveredAction = nil
            }
        }
        .help(label)
    }

    private var closeCircleButton: some View {
        Button(action: onClose) {
            Circle()
                .fill(hoveredClose ? IslandTheme.Colors.surfaceButtonHover : IslandTheme.Colors.surfaceRow)
                .frame(width: 22, height: 22)
                .overlay(
                    DropIcon(kind: .close, size: 10, lineWidth: 1.75)
                        .foregroundStyle(hoveredClose ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textSecondary)
                )
        }
        .buttonStyle(.plain)
        .onHover { hoveredClose = $0 }
        .help("Close (Esc)")
    }

    private var filterStrip: some View {
        let totalCount = waitingItems.count + runningItems.count + finishedItems.count
        return HStack(spacing: IslandTheme.Spacing.xs) {
            HStack(spacing: 2) {
                filterPill(.all, count: totalCount, dotColor: nil)
                if !waitingItems.isEmpty {
                    filterPill(.waiting, count: waitingItems.count, dotColor: IslandTheme.Colors.accentNudge)
                }
                if !runningItems.isEmpty {
                    filterPill(.running, count: runningItems.count, dotColor: IslandTheme.Colors.accentSystem)
                }
                if !finishedItems.isEmpty {
                    filterPill(.finished, count: finishedItems.count, dotColor: IslandTheme.Colors.accentSuccess)
                }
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

            Spacer(minLength: IslandTheme.Spacing.xs)

            if layout.isHardwareNotch {
                closeCircleButton
            }
        }
    }

    private func filterPill(_ filter: AgentHomeFilter, count: Int, dotColor: Color?) -> some View {
        let selected = model.agentHomeFilter == filter
        return Button {
            guard model.agentHomeFilter != filter else { return }
            IslandHaptics.play(.optionSelected)
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring) {
                model.agentHomeFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 5.5, height: 5.5)
                }
                Text(filter.rawValue)
                    .font(IslandTheme.Typography.actionButton)
                    .foregroundStyle(selected ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                Text("\(count)")
                    .font(IslandTheme.Typography.badge)
                    .foregroundStyle(selected ? IslandTheme.Colors.textSecondary : IslandTheme.Colors.textMuted)
            }
            .padding(.horizontal, IslandTheme.Spacing.sm)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(selected ? IslandTheme.Colors.surfaceButton : .clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var bodyScrollArea: some View {
        let scroll = ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: IslandTheme.Spacing.sm + 2) {
                if let prompt = fridayPrompt {
                    fridayQuestionBanner(prompt)
                }

                if hasAnyAgents {
                    if showWaiting {
                        sectionBlock(title: "Waiting on you", count: waitingItems.count, dot: IslandTheme.Colors.accentNudge) {
                            ForEach(waitingItems) { item in
                                waitingRow(item)
                            }
                        }
                    }

                    if showRunning {
                        sectionBlock(title: "Running", count: runningItems.count, dot: IslandTheme.Colors.accentSystem) {
                            ForEach(runningItems) { job in
                                runningRow(job)
                            }
                        }
                    }

                    if showFinished {
                        sectionBlock(title: "Finished", count: finishedItems.count, dot: IslandTheme.Colors.accentSuccess) {
                            ForEach(finishedItems) { item in
                                finishedRow(item)
                            }
                        }
                    }
                } else {
                    emptyStateView
                }
            }
            .padding(.horizontal, sidePad + IslandTheme.Spacing.md)
            .padding(.top, hasAnyAgents ? IslandTheme.Spacing.xs : IslandTheme.Spacing.md)
            .padding(.bottom, IslandTheme.Spacing.md)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: AgentHomeContentHeightKey.self, value: ceil(geo.size.height))
                }
            )
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(overflows ? .visible : .hidden)
        .background(Color.clear)

        return Group {
            if #available(macOS 26, *) {
                scroll.scrollEdgeEffectHidden(true, for: .all)
            } else {
                scroll
            }
        }
        .frame(height: measuredBodyHeight > 1 ? min(measuredBodyHeight, maxScrollHeight) : nil)
        .frame(maxHeight: maxScrollHeight)
        .mask {
            if overflows {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Rectangle()
            }
        }
        .onPreferenceChange(AgentHomeContentHeightKey.self) { height in
            guard height > 1 else { return }
            if abs(measuredBodyHeight - height) > 0.5 {
                measuredBodyHeight = height
                onMeasuredHeight(chromeHeight + height)
            }
        }
    }

    private func fridayQuestionBanner(_ item: IslandPromptItem) -> some View {
        let hovered = hoveredRowID == "friday-\(item.id)"
        return Button {
            IslandHaptics.play(.optionSelected)
            onOpenFridayPrompt(item.id)
        } label: {
            HStack(spacing: IslandTheme.Spacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                        .fill(IslandTheme.Colors.accentSuccess.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                                .strokeBorder(IslandTheme.Colors.accentSuccess.opacity(0.36), lineWidth: 0.75)
                        )
                        .frame(width: 36, height: 28)

                    FridayFace(inputs: FaceInputs(phase: .listening, awake: true, startAwake: true), isLight: false, reduceMotion: reduceMotion)
                        .frame(width: 26, height: 20)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Friday is asking")
                        .font(IslandTheme.Typography.rowTitle)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                    Text(item.preview)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(IslandTheme.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("Reply")
                    .font(IslandTheme.Typography.badge)
                    .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
                    .padding(.horizontal, IslandTheme.Spacing.sm)
                    .padding(.vertical, 3.5)
                    .background(Capsule(style: .continuous).fill(IslandTheme.Colors.accentSuccess))
            }
            .padding(.horizontal, IslandTheme.Spacing.sm + 2)
            .padding(.vertical, IslandTheme.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(hovered ? IslandTheme.Colors.surfaceRowHover : IslandTheme.Colors.surfaceRow)
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(IslandTheme.Colors.accentSuccess.opacity(hovered ? 0.55 : 0.30), lineWidth: 0.75)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredRowID = inside ? "friday-\(item.id)" : (hoveredRowID == "friday-\(item.id)" ? nil : hoveredRowID)
        }
    }

    private func sectionBlock<Content: View>(
        title: String,
        count: Int,
        dot: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: IslandTheme.Spacing.xs + 2) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dot)
                    .frame(width: 5.5, height: 5.5)
                Text(title.uppercased())
                    .font(IslandTheme.Typography.badge)
                    .foregroundStyle(IslandTheme.Colors.textMuted)
                    .tracking(0.5)
                Text("\(count)")
                    .font(IslandTheme.Typography.badge)
                    .foregroundStyle(IslandTheme.Colors.textMuted.opacity(0.8))
            }
            .padding(.horizontal, 2)

            VStack(spacing: IslandTheme.Spacing.xs + 2) {
                content()
            }
        }
    }

    private func waitingRow(_ item: IslandPromptItem) -> some View {
        let look = AgentEyeLook.derive(from: item.agentKey)
        let rowKey = "wait-\(item.id)"
        let hovered = hoveredRowID == rowKey

        return Button {
            IslandHaptics.play(.optionSelected)
            onOpenAgentPrompt(item.id)
        } label: {
            HStack(alignment: .center, spacing: IslandTheme.Spacing.sm + 2) {
                agentEyeWell(look: look, phase: .listening, badge: .question)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.sourceLabel)
                        .font(IslandTheme.Typography.rowTitle)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(item.preview)
                        .font(IslandTheme.Typography.rowDetail)
                        .foregroundStyle(IslandTheme.Colors.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Text("Reply")
                        .font(IslandTheme.Typography.badge)
                        .foregroundStyle(IslandTheme.Colors.accentNudge)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(IslandTheme.Colors.accentNudge.opacity(hovered ? 0.24 : 0.16))
                        )

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(hovered ? IslandTheme.Colors.textPrimary : IslandTheme.Colors.textMuted)
                }
            }
            .padding(.horizontal, IslandTheme.Spacing.sm + 2)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                    .fill(hovered ? IslandTheme.Colors.surfaceRowHover : IslandTheme.Colors.surfaceRow)
                    .overlay(
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                            .strokeBorder(
                                IslandTheme.Colors.accentNudge.opacity(hovered ? 0.56 : 0.28),
                                lineWidth: 0.75
                            )
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.985))
        .onHover { inside in
            hoveredRowID = inside ? rowKey : (hoveredRowID == rowKey ? nil : hoveredRowID)
        }
    }

    private func runningRow(_ job: RunningAgentJob) -> some View {
        let look = AgentEyeLook.derive(from: job.agentKey)
        let rowKey = "run-\(job.id)"
        let hovered = hoveredRowID == rowKey
        let stepBadge: String? = job.totalSteps > 1 ? "\(min(job.stepIndex + 1, job.totalSteps))/\(job.totalSteps)" : nil

        return HStack(alignment: .center, spacing: IslandTheme.Spacing.sm + 2) {
            agentEyeWell(look: look, phase: .acting, badge: .running)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: IslandTheme.Spacing.xs + 2) {
                    Text(job.name)
                        .font(IslandTheme.Typography.rowTitle)
                        .foregroundStyle(IslandTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let stepBadge {
                        Text(stepBadge)
                            .font(IslandTheme.Typography.badge)
                            .foregroundStyle(look.color.opacity(0.92))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule(style: .continuous).fill(look.color.opacity(0.14)))
                    }
                }

                Text(job.step)
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(IslandTheme.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                GeometryReader { geo in
                    let pct = job.clampedProgress ?? 0.35
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(IslandTheme.Colors.rimSubtle)
                        Capsule(style: .continuous)
                            .fill(look.color.opacity(0.88))
                            .frame(width: max(12, geo.size.width * CGFloat(pct)))
                    }
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 13, palette: palette)
        }
        .padding(.horizontal, IslandTheme.Spacing.sm + 2)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                .fill(hovered ? IslandTheme.Colors.surfaceRowHover : IslandTheme.Colors.surfaceRow)
                .overlay(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                        .strokeBorder(look.color.opacity(hovered ? 0.42 : 0.22), lineWidth: 0.75)
                )
        )
        .onHover { inside in
            hoveredRowID = inside ? rowKey : (hoveredRowID == rowKey ? nil : hoveredRowID)
        }
    }

    private func finishedRow(_ item: IslandPromptItem) -> some View {
        let look = AgentEyeLook.derive(from: item.agentKey)
        let rowKey = "fin-\(item.id)"
        let hovered = hoveredRowID == rowKey
        let resultLine = item.preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            : item.preview

        return HStack(alignment: .center, spacing: IslandTheme.Spacing.sm + 2) {
            Button {
                IslandHaptics.play(.optionSelected)
                onOpenAgentPrompt(item.id)
            } label: {
                HStack(alignment: .center, spacing: IslandTheme.Spacing.sm + 2) {
                    agentEyeWell(look: look, phase: .idle, badge: .finished)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.sourceLabel)
                            .font(IslandTheme.Typography.rowTitle)
                            .foregroundStyle(IslandTheme.Colors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(resultLine)
                            .font(IslandTheme.Typography.rowDetail)
                            .foregroundStyle(IslandTheme.Colors.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hovered {
                Button {
                    IslandHaptics.play(.optionSelected)
                    onDismissPrompt(item.id)
                } label: {
                    Circle()
                        .fill(IslandTheme.Colors.surfaceButton)
                        .frame(width: 20, height: 20)
                        .overlay(
                            DropIcon(kind: .close, size: 9, lineWidth: 1.75)
                                .foregroundStyle(IslandTheme.Colors.textPrimary)
                        )
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(IslandTheme.Colors.textMuted)
            }
        }
        .padding(.horizontal, IslandTheme.Spacing.sm + 2)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                .fill(hovered ? IslandTheme.Colors.surfaceRowHover : IslandTheme.Colors.surfaceRowDone)
                .overlay(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.row, style: .continuous)
                        .strokeBorder(hovered ? IslandTheme.Colors.rimNeutral : IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                )
        )
        .onHover { inside in
            hoveredRowID = inside ? rowKey : (hoveredRowID == rowKey ? nil : hoveredRowID)
        }
    }

    private enum EyeBadge {
        case running
        case question
        case finished
    }

    private func agentEyeWell(look: AgentEyeLook, phase: FacePhase, badge: EyeBadge) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                .fill(IslandTheme.Colors.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                        .fill(look.color.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.button, style: .continuous)
                        .strokeBorder(look.color.opacity(0.38), lineWidth: 0.75)
                )
                .frame(width: 36, height: 28)

            AgentFaceView(
                look: look,
                inputs: FaceInputs(phase: phase, awake: true, startAwake: true),
                isLight: false,
                reduceMotion: reduceMotion
            )
            .frame(width: 26, height: 20)

            eyeStatusBadge(badge)
                .frame(width: 36, height: 28, alignment: .bottomTrailing)
                .offset(x: 2, y: 2)
        }
        .frame(width: 38, height: 30)
    }

    @ViewBuilder
    private func eyeStatusBadge(_ badge: EyeBadge) -> some View {
        switch badge {
        case .running:
            Circle()
                .fill(IslandTheme.Colors.accentSystem)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(IslandTheme.Colors.surface, lineWidth: 1.3))
        case .question:
            ZStack {
                Circle()
                    .fill(IslandTheme.Colors.accentNudge)
                    .frame(width: 11.5, height: 11.5)
                    .overlay(Circle().strokeBorder(IslandTheme.Colors.surface, lineWidth: 1.3))
                Text("?")
                    .font(.system(size: 7.5, weight: .black, design: .rounded))
                    .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
            }
        case .finished:
            ZStack {
                Circle()
                    .fill(IslandTheme.Colors.accentSuccess)
                    .frame(width: 11.5, height: 11.5)
                    .overlay(Circle().strokeBorder(IslandTheme.Colors.surface, lineWidth: 1.3))
                Image(systemName: "checkmark")
                    .font(.system(size: 6.5, weight: .black))
                    .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: IslandTheme.Spacing.sm + 2) {
            ZStack {
                Circle()
                    .fill(IslandTheme.Colors.surfaceRow)
                    .overlay(Circle().strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75))
                    .frame(width: 38, height: 38)
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(IslandTheme.Colors.textSecondary)
            }

            VStack(spacing: 4) {
                Text("No active agents")
                    .font(IslandTheme.Typography.panelTitle)
                    .foregroundStyle(IslandTheme.Colors.textPrimary)

                Text("Running jobs, questions waiting on you, and finished results will appear here.")
                    .font(IslandTheme.Typography.rowDetail)
                    .foregroundStyle(IslandTheme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 280)
            }

            HStack(spacing: IslandTheme.Spacing.sm) {
                Button {
                    IslandHaptics.play(.optionSelected)
                    onQuickAction(.chat)
                } label: {
                    HStack(spacing: 5) {
                        DropIcon(kind: .chat, size: 12, lineWidth: 1.7)
                        Text("Ask Friday")
                            .font(IslandTheme.Typography.actionButton)
                    }
                    .foregroundStyle(IslandTheme.Colors.composerSendReadyInk)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.vertical, 6)
                    .background(Capsule(style: .continuous).fill(IslandTheme.Colors.textPrimary))
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.96))

                Button {
                    IslandHaptics.play(.optionSelected)
                    onQuickAction(.talk)
                } label: {
                    HStack(spacing: 5) {
                        DropIcon(kind: .talk, size: 12, lineWidth: 1.7)
                        Text("Talk")
                            .font(IslandTheme.Typography.actionButton)
                    }
                    .foregroundStyle(IslandTheme.Colors.textPrimary)
                    .padding(.horizontal, IslandTheme.Spacing.md)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(IslandTheme.Colors.surfaceButton)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(IslandTheme.Colors.rimSubtle, lineWidth: 0.75)
                            )
                    )
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.96))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, IslandTheme.Spacing.sm)
    }

    private func reconcileFilter() {
        switch model.agentHomeFilter {
        case .all:
            break
        case .waiting where waitingItems.isEmpty:
            model.agentHomeFilter = .all
        case .running where runningItems.isEmpty:
            model.agentHomeFilter = .all
        case .finished where finishedItems.isEmpty:
            model.agentHomeFilter = .all
        default:
            break
        }
    }
}
