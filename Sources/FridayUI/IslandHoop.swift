import AppKit
import SwiftUI

@MainActor
final class HoopModel: ObservableObject {
    @Published var geometry: HoopGeometry
    @Published var visible: Bool = false
    @Published var streak: Int = 0
    @Published var bestStreak: Int = 0
    @Published var swishTick: Int = 0
    @Published var missTick: Int = 0
    @Published var lastScoredAt: TimeInterval = -.infinity

    init(geometry: HoopGeometry) {
        self.geometry = geometry
    }
}

private final class HoopPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class HoopOverlay {
    private var panel: HoopPanel?
    private var model: HoopModel?
    private var dismissTimer: Timer?
    private var orderOutTimer: Timer?

    var isActive: Bool {
        model?.visible == true
    }

    var geometry: HoopGeometry? {
        guard let model, model.visible else { return nil }
        return model.geometry
    }

    var streak: Int {
        model?.streak ?? 0
    }

    @discardableResult
    func show(on screen: ScreenMetrics, edge: DropEdge) -> HoopGeometry {
        dismissTimer?.invalidate()
        dismissTimer = nil
        orderOutTimer?.invalidate()
        orderOutTimer = nil

        let geom = HoopGeometry.make(on: screen, edge: edge)

        if let panel, let model, model.geometry.screenID == geom.screenID {
            model.geometry = geom
            panel.setFrame(geom.panelFrame, display: true)
            panel.orderFrontRegardless()
            if !model.visible {
                withAnimation(hoopSpring) {
                    model.visible = true
                }
            }
            return geom
        }

        if let oldPanel = panel {
            oldPanel.orderOut(nil)
            self.panel = nil
        }

        let model = HoopModel(geometry: geom)
        self.model = model

        let targetNSScreen = NSScreen.screens.first { ScreenMetrics.identifier(for: $0) == screen.screenID }
        let localRect: CGRect
        if let targetNSScreen {
            localRect = CGRect(
                x: geom.panelFrame.minX - targetNSScreen.frame.minX,
                y: geom.panelFrame.minY - targetNSScreen.frame.minY,
                width: geom.panelFrame.width,
                height: geom.panelFrame.height
            )
        } else {
            localRect = geom.panelFrame
        }
        let panel = HoopPanel(
            contentRect: localRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
            screen: targetNSScreen
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let hosting = NSHostingView(rootView: IslandHoopView(model: model))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        panel.setFrame(geom.panelFrame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel

        Task { @MainActor [weak model] in
            guard let model else { return }
            withAnimation(self.hoopSpring) {
                model.visible = true
            }
        }
        return geom
    }

    func recordScore() {
        guard let model, model.visible else { return }
        dismissTimer?.invalidate()
        dismissTimer = nil
        model.streak += 1
        model.bestStreak = max(model.bestStreak, model.streak)
        model.lastScoredAt = Date().timeIntervalSinceReferenceDate
        model.swishTick += 1
    }

    func recordMiss() {
        guard let model, model.visible else { return }
        if model.streak > 0 {
            model.streak = 0
            model.missTick += 1
        }
    }

    func touchInteraction() {
        dismissTimer?.invalidate()
        dismissTimer = nil
    }

    func scheduleAutoDismiss(after delay: TimeInterval = 3.0) {
        guard isActive else { return }
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hide(animated: true)
            }
        }
    }

    func hide(animated: Bool = true) {
        dismissTimer?.invalidate()
        dismissTimer = nil
        orderOutTimer?.invalidate()
        orderOutTimer = nil
        guard let model, let panel else { return }
        model.streak = 0
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.spring(duration: 0.32, bounce: 0)) {
                model.visible = false
            }
            orderOutTimer = Timer.scheduledTimer(withTimeInterval: 0.36, repeats: false) { [weak self, weak panel] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.model?.visible == false else { return }
                    panel?.orderOut(nil)
                }
            }
        } else {
            model.visible = false
            panel.orderOut(nil)
        }
    }

    private var hoopSpring: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? IslandTheme.Motion.reducedMotion
            : .spring(duration: 0.42, bounce: 0.22)
    }
}

private struct IslandHoopView: View {
    @ObservedObject var model: HoopModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badgePop: CGFloat = 1
    @State private var missShake: CGFloat = 1
    @State private var showPlusOne = false

    private var isRight: Bool { model.geometry.edge == .right }

    var body: some View {
        let g = model.geometry
        let pf = g.panelFrame
        let bbTopY = pf.maxY - g.backboardRect.maxY
        let bbMinX = g.backboardRect.minX - pf.minX
        let rimY = pf.maxY - g.rimY
        let rimLeftX = g.rimMinX - pf.minX
        let rimRightX = g.rimMaxX - pf.minX
        let rimCenterX = (rimLeftX + rimRightX) * 0.5

        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let swishAge = now - model.lastScoredAt
                let swishActive = swishAge >= 0 && swishAge < 0.85

                Canvas { context, _ in
                    drawNet(
                        context: &context,
                        rimLeftX: rimLeftX,
                        rimRightX: rimRightX,
                        rimY: rimY,
                        swishAge: swishActive ? swishAge : nil
                    )
                    drawBackboard(
                        context: &context,
                        rect: CGRect(x: bbMinX, y: bbTopY, width: g.backboardRect.width, height: g.backboardRect.height),
                        flash: swishActive ? max(0, 1 - swishAge / 0.45) : 0
                    )
                    drawRim(
                        context: &context,
                        rimLeftX: rimLeftX,
                        rimRightX: rimRightX,
                        rimY: rimY,
                        backboardFaceX: g.backboardFaceX - pf.minX
                    )
                }
            }

            streakBadge
                .scaleEffect(badgePop)
                .modifier(IslandShakeEffect(amplitude: reduceMotion ? 0 : 4.5, shakes: 2.5, progress: missShake))
                .position(
                    x: min(max(rimCenterX, 34), pf.width - 34),
                    y: max(22, bbTopY - 22)
                )

            if showPlusOne {
                Text("+1")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(IslandTheme.Colors.accentSuccess)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .position(
                        x: rimCenterX,
                        y: max(10, bbTopY - 54)
                    )
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.85)),
                        removal: .opacity.combined(with: .offset(y: -10))
                    ))
            }
        }
        .frame(width: pf.width, height: pf.height)
        .offset(x: model.visible ? 0 : (isRight ? pf.width + 8 : -(pf.width + 8)))
        .opacity(model.visible ? 1 : 0)
        .onChange(of: model.swishTick) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.spring(duration: 0.22, bounce: 0.5)) {
                badgePop = 1.24
                showPlusOne = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                    badgePop = 1.0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                withAnimation(.easeOut(duration: 0.24)) {
                    showPlusOne = false
                }
            }
        }
        .onChange(of: model.missTick) { _, _ in
            guard !reduceMotion else { return }
            missShake = 0
            withAnimation(.easeOut(duration: 0.34)) {
                missShake = 1
            }
        }
    }

    private var streakBadge: some View {
        let active = model.streak > 0
        return HStack(spacing: 4) {
            Image(systemName: active ? "flame.fill" : "basketball.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? IslandTheme.Colors.accentNudge : IslandTheme.Colors.textMuted)
            Text("\(model.streak)")
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(IslandTheme.Colors.textPrimary)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(IslandTheme.Colors.surface)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            active ? IslandTheme.Colors.accentNudge.opacity(0.65) : IslandTheme.Colors.rimNeutral,
                            lineWidth: 0.9
                        )
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
    }

    private func drawBackboard(context: inout GraphicsContext, rect: CGRect, flash: Double) {
        let corner: CGFloat = 5
        let path = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
        context.fill(path, with: .color(IslandTheme.Colors.surface))
        context.stroke(
            path,
            with: .color(flash > 0.01 ? IslandTheme.Colors.accentSuccess.opacity(0.4 + 0.6 * flash) : IslandTheme.Colors.rimNeutral),
            lineWidth: 1.0
        )

        let targetH: CGFloat = 28
        let targetY = rect.maxY - 28 - targetH - 4
        let targetX = isRight ? rect.minX + 2 : rect.maxX - 4.5
        let targetRect = CGRect(x: targetX, y: targetY, width: 2.5, height: targetH)
        let targetColor = flash > 0.01
            ? IslandTheme.Colors.accentSuccess
            : IslandTheme.Colors.accentNudge.opacity(0.85)
        context.fill(Path(roundedRect: targetRect, cornerRadius: 1.25), with: .color(targetColor))
    }

    private func drawRim(
        context: inout GraphicsContext,
        rimLeftX: CGFloat,
        rimRightX: CGFloat,
        rimY: CGFloat,
        backboardFaceX: CGFloat
    ) {
        let mountX = isRight ? rimRightX : rimLeftX
        var bracket = Path()
        bracket.move(to: CGPoint(x: mountX, y: rimY))
        bracket.addLine(to: CGPoint(x: backboardFaceX, y: rimY))
        bracket.move(to: CGPoint(x: mountX + (isRight ? -8 : 8), y: rimY))
        bracket.addLine(to: CGPoint(x: backboardFaceX, y: rimY + 12))
        context.stroke(bracket, with: .color(IslandTheme.Colors.accentNudge.opacity(0.75)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        let barRect = CGRect(x: rimLeftX - 2, y: rimY - 3, width: (rimRightX - rimLeftX) + 4, height: 6)
        let barPath = Path(roundedRect: barRect, cornerRadius: 3, style: .continuous)
        context.fill(barPath, with: .color(IslandTheme.Colors.accentNudge))

        let highlight = CGRect(x: rimLeftX, y: rimY - 2.2, width: rimRightX - rimLeftX, height: 1.4)
        context.fill(Path(roundedRect: highlight, cornerRadius: 0.7), with: .color(Color.white.opacity(0.38)))
    }

    private func drawNet(
        context: inout GraphicsContext,
        rimLeftX: CGFloat,
        rimRightX: CGFloat,
        rimY: CGFloat,
        swishAge: Double?
    ) {
        let topLeft = rimLeftX + 6
        let topRight = rimRightX - 6
        let topW = topRight - topLeft
        let centerX = (topLeft + topRight) * 0.5
        let baseHeight: CGFloat = 56
        let taper: CGFloat = 0.58

        var swayX: CGFloat = 0
        var flare: CGFloat = 0
        var stretchY: CGFloat = 0
        if let age = swishAge {
            let decay = exp(-age * 4.8)
            swayX = CGFloat(sin(age * 20.0) * decay) * (isRight ? 10 : -10)
            flare = CGFloat(sin(min(age * 11.0, .pi)) * decay) * 14
            stretchY = CGFloat(sin(min(age * 9.0, .pi)) * decay) * 9
        }

        let botW = topW * taper + flare
        let botY = rimY + baseHeight + stretchY
        let botLeft = centerX - botW * 0.5 + swayX

        let strands = 5
        var mesh = Path()
        for i in 0...strands {
            let f = CGFloat(i) / CGFloat(strands)
            let tx = topLeft + f * topW
            let bxRight = botLeft + min(1, f + 0.24) * botW
            let bxLeft = botLeft + max(0, f - 0.24) * botW
            let midY = rimY + (botY - rimY) * 0.55

            if i < strands {
                mesh.move(to: CGPoint(x: tx, y: rimY + 2))
                mesh.addQuadCurve(
                    to: CGPoint(x: bxRight, y: botY),
                    control: CGPoint(x: (tx + bxRight) * 0.5 + swayX * 0.35, y: midY)
                )
            }
            if i > 0 {
                mesh.move(to: CGPoint(x: tx, y: rimY + 2))
                mesh.addQuadCurve(
                    to: CGPoint(x: bxLeft, y: botY),
                    control: CGPoint(x: (tx + bxLeft) * 0.5 + swayX * 0.35, y: midY)
                )
            }
        }

        let ringSteps: [CGFloat] = [0.34, 0.68]
        for r in ringSteps {
            let y = rimY + (botY - rimY) * r
            let w = topW + (botW - topW) * r
            let cx = centerX + swayX * r
            mesh.move(to: CGPoint(x: cx - w * 0.5, y: y))
            mesh.addLine(to: CGPoint(x: cx + w * 0.5, y: y))
        }

        for i in 0..<strands {
            let f0 = CGFloat(i) / CGFloat(strands)
            let f1 = CGFloat(i + 1) / CGFloat(strands)
            let x0 = botLeft + f0 * botW
            let x1 = botLeft + f1 * botW
            mesh.move(to: CGPoint(x: x0, y: botY - 4))
            mesh.addQuadCurve(
                to: CGPoint(x: x1, y: botY - 4),
                control: CGPoint(x: (x0 + x1) * 0.5, y: botY + 3)
            )
        }

        context.stroke(
            mesh,
            with: .color(Color.white.opacity(0.62)),
            style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
        )
    }
}
