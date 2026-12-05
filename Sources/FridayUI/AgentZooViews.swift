import AppKit
import FridayChat
import SwiftUI

struct AgentZooPillView: View {
    @ObservedObject var model: AgentZooModel
    let panelFrameProvider: () -> CGRect
    let onHoverZoo: (Bool) -> Void
    let onPointer: (CGFloat?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var edge: DropEdge {
        AgentZooLayout.normalizedEdge(model.placement.edge)
    }

    private var shape: DockedDropShape {
        DockedDropShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    private var contour: DockedDropContourShape {
        DockedDropContourShape(edge: edge, earRadius: AgentZooLayout.earRadius, outerCornerRadius: AgentZooLayout.cornerRadius)
    }

    var body: some View {
        GeometryReader { geo in
            let slots = AgentZooLayout.slotLayout(
                count: model.jobs.count,
                edge: edge,
                expanded: model.isExpanded,
                dragging: model.isLifted,
                in: geo.size,
                pointer: model.pointer
            )
            let crowded = AgentZooLayout.magnification(count: model.jobs.count) > 0
            let slotSize = model.isExpanded ? AgentZooLayout.expandedSlot(count: model.jobs.count) : AgentZooLayout.compactSlotSize
            let faceScale = slotSize / AgentZooLayout.expandedSlotSize

            ZStack {
                if model.isLifted {
                    Capsule(style: .continuous)
                        .fill(IslandTheme.Colors.surface)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.0)
                        )
                } else {
                    shape.fill(IslandTheme.Colors.surface)
                    contour.stroke(
                        model.isExpanded ? IslandTheme.Colors.rimNeutral : IslandTheme.Colors.rimSubtle,
                        lineWidth: 0.85
                    )
                }

                ForEach(Array(model.jobs.enumerated()), id: \.element.id) { idx, job in
                    if idx < slots.count {
                        let look = AgentEyeLook.derive(from: job.agentKey)
                        let isSelected = model.selectedAgentID == job.id
                        let isHovered = model.hoveredAgentID == job.id
                        let center = slots[idx].center

                        let fillOpacity: Double = if isSelected { 0.24 } else if isHovered { 0.16 } else { 0.06 }
                        let strokeOpacity: Double = if isSelected { 0.45 } else if isHovered { 0.35 } else { 0.2 }
                        let slotZ: Double = if isSelected { 40 } else if isHovered { 35 } else { Double(slots[idx].scale * 20) }

                        ZStack {
                            if model.isExpanded {
                                Circle()
                                    .fill(look.color.opacity(fillOpacity))
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                look.color.opacity(strokeOpacity),
                                                lineWidth: isSelected ? 1.25 : 0.85
                                            )
                                    )
                                    .overlay {
                                        if let pct = job.clampedProgress {
                                            Circle()
                                                .inset(by: 0.9)
                                                .trim(from: 0, to: max(0.06, CGFloat(pct)))
                                                .stroke(
                                                    look.color.opacity(isSelected ? 0.98 : 0.88),
                                                    style: StrokeStyle(lineWidth: isSelected ? 2.0 : 1.75, lineCap: .round)
                                                )
                                                .rotationEffect(.degrees(-90))
                                                .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.3, bounce: 0.1), value: pct)
                                        }
                                    }
                                    .frame(width: slotSize - 2, height: slotSize - 2)
                            }

                            AgentFaceView(
                                look: look,
                                inputs: FaceInputs(phase: .acting, awake: true, startAwake: true),
                                isLight: false,
                                reduceMotion: reduceMotion,
                                gaze: { local in
                                    IslandPointerGaze.vector(for: local, in: panelFrameProvider())
                                }
                            )
                            .frame(width: model.isExpanded ? 26 * faceScale : 22, height: model.isExpanded ? 20 * faceScale : 17)
                        }
                        .frame(width: slotSize, height: slotSize)
                        .scaleEffect(slots[idx].scale * (isHovered && !crowded ? 1.08 : 1.0))
                        .position(center)
                        .zIndex(slotZ)
                    }
                }
            }
            .clipShape(model.isLifted ? AnyShape(Capsule(style: .continuous)) : AnyShape(shape))
            .animation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring, value: model.isExpanded)
            .animation(reduceMotion ? .easeOut(duration: 0.14) : IslandTheme.Motion.hoverSpring, value: model.jobs.map(\.id))
        }
        .contentShape(Rectangle())
        .onHover { inside in
            onHoverZoo(inside)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): onPointer(AgentZooLayout.isVertical(edge) && !model.isLifted ? point.y : point.x)
            case .ended: onPointer(nil)
            }
        }
    }
}

private struct ZooCardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 180
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct AgentZooOutputCardView: View {
    @ObservedObject var model: AgentZooModel
    let onClose: () -> Void
    let onFocusInput: () -> Void
    let onSteer: (String, String) -> Void
    let onMeasuredHeight: (CGFloat) -> Void

    @AppStorage(GlassSettings.styleKey) private var glassStyleRaw = GlassSettings.defaultStyle.rawValue
    @AppStorage(GlassSettings.clarityKey) private var glassClarity = GlassSettings.defaultClarity
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @FocusState private var steerFocused: Bool
    @State private var hoverClose = false

    private var isDark: Bool { colorScheme == .dark }
    private var effectiveGlass: GlassStyle { GlassSettings.resolvedStyle(glassStyleRaw, reduceTransparency: reduceTransparency) }
    private var palette: IslandPalette { IslandPalette.resolve(colorScheme: colorScheme, glassActive: effectiveGlass != .solid) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: IslandTheme.Radius.bubble, style: .continuous) }

    var body: some View {
        if let job = model.selectedJob {
            let look = AgentEyeLook.derive(from: job.agentKey)
            let outputText = job.latestOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayOutput = outputText.isEmpty ? "Working…" : outputText
            let stepBadge: String? = job.totalSteps > 1 ? "\(min(job.stepIndex + 1, job.totalSteps))/\(job.totalSteps)" : nil
            let stepText = job.step.trimmingCharacters(in: .whitespacesAndNewlines)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    AgentFaceView(
                        look: look,
                        inputs: FaceInputs(phase: .acting, awake: true, startAwake: true),
                        isLight: !isDark,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 24, height: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(job.name)
                                .font(IslandTheme.Typography.actionButton)
                                .foregroundStyle(isDark ? Color.white : palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let stepBadge {
                                Text(stepBadge)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(look.color.opacity(0.95))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule(style: .continuous).fill(look.color.opacity(0.16)))
                            }
                        }
                        HStack(spacing: 5) {
                            if !job.agent.isEmpty && job.agent != job.name {
                                Text(job.agent)
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text(Self.elapsedLabel(from: job.startedAt, to: ctx.date))
                                    .font(IslandTheme.Typography.badge)
                                    .foregroundStyle(palette.textMuted)
                                    .monospacedDigit()
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    ActingOrbitalSpinner(reduceMotion: reduceMotion, size: 11, palette: palette)

                    Button(action: onClose) {
                        DropIcon(kind: .close, size: 9.5, lineWidth: 1.6)
                            .foregroundStyle(hoverClose ? (isDark ? Color.white : palette.textPrimary) : palette.textMuted)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(hoverClose ? palette.surfaceButton : .clear))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoverClose = $0 }
                    .help("Close")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(stepText.isEmpty ? "Working…" : stepText)
                            .font(IslandTheme.Typography.badge)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        if let pct = job.clampedProgress {
                            Text("\(Int(round(pct * 100)))%")
                                .font(IslandTheme.Typography.badge)
                                .foregroundStyle(look.color.opacity(0.9))
                                .monospacedDigit()
                        }
                    }
                    GeometryReader { geo in
                        let pct = job.clampedProgress ?? 0.3
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                            Capsule(style: .continuous)
                                .fill(look.color.opacity(job.clampedProgress != nil ? 0.9 : 0.45))
                                .frame(width: max(14, geo.size.width * CGFloat(pct)))
                                .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.3, bounce: 0.1), value: pct)
                        }
                    }
                    .frame(height: 3)
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(displayOutput)
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .foregroundStyle(outputText.isEmpty ? palette.textMuted : (isDark ? Color.white.opacity(0.92) : palette.textPrimary))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Color.clear.frame(height: 1).id("zoo-output-bottom")
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minHeight: 54, maxHeight: job.canSteer ? 185 : 225)
                    .onChange(of: displayOutput) { _, _ in
                        proxy.scrollTo("zoo-output-bottom", anchor: .bottom)
                    }
                    .onAppear {
                        proxy.scrollTo("zoo-output-bottom", anchor: .bottom)
                    }
                }

                if job.canSteer {
                    HStack(spacing: 6) {
                        ZStack(alignment: .leading) {
                            if model.steerDraft.isEmpty {
                                Text("Steer \(job.agent.isEmpty ? "agent" : job.agent)…")
                                    .font(IslandTheme.Typography.rowDetail)
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(1)
                                    .allowsHitTesting(false)
                            }
                            TextField("", text: $model.steerDraft, axis: .vertical)
                                .textFieldStyle(.plain)
                                .font(IslandTheme.Typography.rowDetail)
                                .foregroundStyle(isDark ? Color.white : palette.textPrimary)
                                .lineLimit(1...3)
                                .focused($steerFocused)
                                .onTapGesture {
                                    onFocusInput()
                                    steerFocused = true
                                }
                                .onKeyPress(.return) {
                                    guard !NSEvent.modifierFlags.contains(.shift) else { return .ignored }
                                    onSteer(job.id, model.steerDraft)
                                    return .handled
                                }
                                .onKeyPress(.escape) {
                                    onClose()
                                    return .handled
                                }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(look.color.opacity(steerFocused ? 0.55 : 0.2), lineWidth: 0.75)
                                )
                        )

                        let canSend = !model.steerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Button {
                            onSteer(job.id, model.steerDraft)
                        } label: {
                            Circle()
                                .fill(canSend ? look.color : palette.surfaceButton)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(canSend ? Color.black : palette.textMuted)
                                )
                        }
                        .buttonStyle(PressScaleButtonStyle(pressedScale: 0.92))
                        .disabled(!canSend)
                        .help("Send steer")
                    }
                }
            }
            .padding(.top, 11)
            .padding(.bottom, 12)
            .padding(.horizontal, 13)
            .frame(width: AgentZooLayout.cardWidth, alignment: .leading)
            .background(
                DropGlassFill(shape: shape, style: effectiveGlass, clarity: glassClarity, isDark: isDark)
                    .overlay(shape.strokeBorder(look.color.opacity(isDark ? 0.34 : 0.24), lineWidth: 0.85))
            )
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ZooCardHeightKey.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(ZooCardHeightKey.self) { onMeasuredHeight($0) }
        }
    }

    private static func elapsedLabel(from start: Date, to now: Date) -> String {
        let secs = max(0, Int(now.timeIntervalSince(start)))
        if secs < 60 { return "\(secs)s" }
        let mins = secs / 60
        let rem = secs % 60
        return rem == 0 ? "\(mins)m" : "\(mins)m \(rem)s"
    }
}
