import AppKit
import FridayChat
import SwiftUI

@MainActor
private final class AgentPodModel: ObservableObject {
    @Published var slot: AgentWallSlot
    @Published var isSelected: Bool
    @Published var isHovered: Bool = false

    init(slot: AgentWallSlot, isSelected: Bool) {
        self.slot = slot
        self.isSelected = isSelected
    }
}

@MainActor
final class AgentPodWindow {
    private let panel: NSPanel
    private let model: AgentPodModel

    var frame: CGRect { panel.frame }

    init(
        slot: AgentWallSlot,
        isSelected: Bool,
        onClick: @escaping () -> Void,
        onHoverChanged: @escaping (Bool) -> Void
    ) {
        let model = AgentPodModel(slot: slot, isSelected: isSelected)
        self.model = model

        let panel = NSPanel(
            contentRect: slot.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        FridayWindows.include(panel)
        self.panel = panel

        let rootView = AgentDockedPodView(
            model: model,
            panelFrameProvider: { [weak panel] in panel?.frame ?? .zero },
            onClick: onClick,
            onHoverChanged: onHoverChanged
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func update(slot: AgentWallSlot, isSelected: Bool, animated: Bool) {
        model.slot = slot
        model.isSelected = isSelected
        guard panel.frame != slot.frame else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(slot.frame, display: true)
            }
        } else {
            panel.setFrame(slot.frame, display: true)
        }
    }

    func contains(screenPoint: CGPoint) -> Bool {
        panel.isVisible && panel.frame.contains(screenPoint)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}

private struct AgentDockedPodView: View {
    @ObservedObject var model: AgentPodModel
    let panelFrameProvider: () -> CGRect
    let onClick: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var look: AgentEyeLook { model.slot.look }
    private var item: IslandPromptItem { model.slot.item }

    private var shape: DockedDropShape {
        DockedDropShape(
            edge: .top,
            earRadius: AgentWallLayout.podEarRadius,
            outerCornerRadius: AgentWallLayout.podCornerRadius
        )
    }

    private var contour: DockedDropContourShape {
        DockedDropContourShape(
            edge: .top,
            earRadius: AgentWallLayout.podEarRadius,
            outerCornerRadius: AgentWallLayout.podCornerRadius
        )
    }

    private var badgeColor: Color {
        item.isQuestion ? IslandTheme.Colors.accentNudge : IslandTheme.Colors.accentSuccess
    }

    var body: some View {
        ZStack {
            shape.fill(IslandTheme.Colors.surface)

            shape.fill(
                RadialGradient(
                    colors: [
                        look.color.opacity(model.isSelected ? 0.24 : (model.isHovered ? 0.18 : 0.11)),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 2,
                    endRadius: 26
                )
            )

            contour.stroke(
                look.color.opacity(model.isSelected ? 0.85 : (model.isHovered ? 0.62 : 0.34)),
                lineWidth: model.isSelected ? 1.15 : 0.85
            )

            AgentFaceView(
                look: look,
                inputs: FaceInputs(phase: .idle, awake: true, startAwake: true),
                isLight: false,
                reduceMotion: reduceMotion,
                gaze: { local in
                    IslandPointerGaze.vector(for: local, in: panelFrameProvider())
                }
            )
            .frame(width: 28, height: 22)
            .scaleEffect(model.isHovered ? 1.08 : 1.0)
            .animation(.spring(duration: 0.25, bounce: 0.2), value: model.isHovered)
            .padding(.horizontal, AgentWallLayout.podEarRadius)

            statusBadge
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, AgentWallLayout.podEarRadius + 1.5)
                .padding(.bottom, 2.5)
        }
        .clipShape(shape)
        .contentShape(Rectangle())
        .onHover { inside in
            guard model.isHovered != inside else { return }
            model.isHovered = inside
            if inside {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            onHoverChanged(inside)
        }
        .onTapGesture {
            IslandHaptics.play(.optionSelected)
            onClick()
        }
    }

    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(badgeColor)
                .frame(width: 10.5, height: 10.5)
                .overlay(
                    Circle()
                        .strokeBorder(Color.black.opacity(0.92), lineWidth: 1.2)
                )

            if item.isQuestion {
                Text("?")
                    .font(.system(size: 7.2, weight: .black, design: .rounded))
                    .foregroundStyle(Color.black)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 6.2, weight: .black))
                    .foregroundStyle(Color.black)
            }
        }
        .allowsHitTesting(false)
    }
}

@MainActor
private final class AgentTooltipModel: ObservableObject {
    @Published var text: String = ""
}

@MainActor
final class AgentTooltipWindow {
    private let panel: NSPanel
    private let model = AgentTooltipModel()

    init() {
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 220, height: 26),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        FridayWindows.include(panel)
        self.panel = panel

        let hosting = NSHostingView(rootView: AgentTooltipView(model: model))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
    }

    func show(text: String, below podFrame: CGRect, in screenFrame: CGRect) {
        model.text = text
        let estWidth = min(340, max(96, CGFloat(text.count) * 6.8 + 24))
        let height: CGFloat = 26
        let rawX = podFrame.midX - estWidth * 0.5
        let clampedX = min(max(rawX, screenFrame.minX + 8), screenFrame.maxX - estWidth - 8)
        let y = round(podFrame.minY - height - 5)
        panel.setFrame(CGRect(x: round(clampedX), y: y, width: ceil(estWidth), height: height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

private struct AgentTooltipView: View {
    @ObservedObject var model: AgentTooltipModel

    var body: some View {
        DropTooltipBadge(text: model.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

@MainActor
func edgeGlide(along path: [CGPoint], step: @escaping (CGPoint, CGPoint) -> Void, done: @escaping () -> Void) -> Timer? {
    guard path.count > 1 else {
        done()
        return nil
    }
    let lengths = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
    let total = max(1, lengths.reduce(0, +))
    let duration = min(1.2, max(0.6, Double(total) / 2200))
    let began = ProcessInfo.processInfo.systemUptime
    return Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { t in
        MainActor.assumeIsolated {
            let p = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
            var left = (1 - cos(.pi * p)) / 2 * total
            var i = 0
            while i < lengths.count - 1 && left > lengths[i] {
                left -= lengths[i]
                i += 1
            }
            let a = path[i], b = path[i + 1]
            let len = max(1, lengths[i])
            let u = lengths[i] > 0 ? min(1, left / lengths[i]) : 1
            step(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u), CGPoint(x: (b.x - a.x) / len, y: (a.y - b.y) / len))
            guard p >= 1 else { return }
            t.invalidate()
            done()
        }
    }
}

@MainActor
private final class AgentFlightModel: ObservableObject {
    @Published var travel: CGPoint = .zero
    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
}

@MainActor
final class AgentFlightWindow {
    private let panel: NSPanel
    private let model = AgentFlightModel()
    private var timer: Timer?
    private let panelSide: CGFloat = 60

    init(look: AgentEyeLook) {
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: panelSide, height: panelSide),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        FridayWindows.include(panel)
        self.panel = panel

        let hosting = NSHostingView(rootView: AgentFlightOrbView(look: look, model: model))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
    }

    func fly(
        from p0: CGPoint,
        control1 p1: CGPoint,
        control2 p2: CGPoint,
        to p3: CGPoint,
        duration: TimeInterval,
        fadeOutTail: Bool,
        scaleInHead: Bool,
        completion: @escaping () -> Void
    ) {
        let total = max(0.15, duration)
        let began = ProcessInfo.processInfo.systemUptime
        position(at: p0)
        model.scale = scaleInHead ? 0.55 : 1.0
        model.opacity = 1.0
        panel.orderFrontRegardless()

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else {
                    t.invalidate()
                    return
                }
                let raw = min(1.0, (ProcessInfo.processInfo.systemUptime - began) / total)
                let u = CGFloat(raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2)
                let pt = Self.bezier(p0, p1, p2, p3, t: u)
                let tan = Self.bezierTangent(p0, p1, p2, p3, t: u)
                let len = max(1, hypot(tan.x, tan.y))
                self.model.travel = CGPoint(x: tan.x / len, y: -tan.y / len)

                if scaleInHead && raw < 0.18 {
                    self.model.scale = CGFloat(0.55 + 0.45 * (raw / 0.18))
                } else if fadeOutTail && raw > 0.80 {
                    let tail = (raw - 0.80) / 0.20
                    self.model.scale = CGFloat(max(0.65, 1.0 - 0.35 * tail))
                    self.model.opacity = max(0, 1.0 - tail)
                } else {
                    self.model.scale = 1.0
                    self.model.opacity = 1.0
                }

                self.position(at: pt)

                if raw >= 1.0 {
                    t.invalidate()
                    self.timer = nil
                    self.panel.orderOut(nil)
                    self.panel.close()
                    completion()
                }
            }
        }
    }

    var currentCenter: CGPoint {
        CGPoint(x: panel.frame.midX, y: panel.frame.midY)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        panel.close()
    }

    func glide(along path: [CGPoint], completion: @escaping () -> Void) {
        position(at: path.first ?? .zero)
        model.scale = 1.0
        model.opacity = 1.0
        panel.orderFrontRegardless()
        timer = edgeGlide(along: path, step: { [weak self] point, heading in
            self?.model.travel = heading
            self?.position(at: point)
        }, done: { [weak self] in
            self?.timer = nil
            self?.panel.orderOut(nil)
            self?.panel.close()
            completion()
        })
    }

    private func position(at center: CGPoint) {
        panel.setFrameOrigin(CGPoint(
            x: round(center.x - panelSide * 0.5),
            y: round(center.y - panelSide * 0.5)
        ))
    }

    private static func bezier(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        let mt2 = mt * mt
        let t2 = t * t
        let a = mt2 * mt
        let b = 3 * mt2 * t
        let c = 3 * mt * t2
        let d = t2 * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }

    private static func bezierTangent(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        let a = 3 * mt * mt
        let b = 6 * mt * t
        let c = 3 * t * t
        return CGPoint(
            x: a * (p1.x - p0.x) + b * (p2.x - p1.x) + c * (p3.x - p2.x),
            y: a * (p1.y - p0.y) + b * (p2.y - p1.y) + c * (p3.y - p2.y)
        )
    }
}

private struct AgentFlightOrbView: View {
    let look: AgentEyeLook
    @ObservedObject var model: AgentFlightModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(IslandTheme.Colors.surface)
                .overlay(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [look.color.opacity(0.24), Color.clear],
                                center: .center,
                                startRadius: 2,
                                endRadius: 20
                            )
                        )
                )
                .overlay(
                    Circle()
                        .strokeBorder(look.color.opacity(0.75), lineWidth: 1.2)
                )
                .frame(width: 40, height: 40)
                .shadow(color: look.color.opacity(0.32), radius: 6, x: 0, y: 2)

            AgentFaceView(
                look: look,
                inputs: FaceInputs(phase: .acting, travel: model.travel, awake: true, startAwake: true),
                isLight: false,
                reduceMotion: reduceMotion
            )
            .frame(width: 30, height: 24)
        }
        .scaleEffect(model.scale)
        .opacity(model.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
