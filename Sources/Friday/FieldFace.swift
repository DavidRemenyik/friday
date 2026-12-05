import AppKit
import Combine
import FridayChat
import FridayUI
import SwiftUI

@MainActor final class FieldFace {
    static let shared = FieldFace()
    static let enabledKey = "friday.face.besideFields"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    final class Model: ObservableObject {
        @Published var inputs = FaceInputs(phase: .idle, awake: true, startAwake: true)
        var center = CGPoint.zero
        var target: CGPoint?
    }

    private let size = CGSize(width: 38, height: 26)
    private let model = Model()
    private var panel: NSPanel?
    private var state: AppState?
    private var timer: Timer?
    private var keys: Any?
    private var lastKey = Date.distantPast
    private var caret: CGPoint?

    func start(state: AppState) {
        self.state = state
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated { FieldFace.shared.tick() }
        }
        keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return }
            MainActor.assumeIsolated {
                FieldFace.shared.lastKey = Date()
                FieldFace.shared.tick()
            }
        }
    }

    private func tick() {
        let overlay = Writer.shared.overlay
        guard Self.enabled, !overlay.busy else { return hide() }
        if let bar = overlay.editorFrame {
            caret = CGPoint(x: bar.minX + 40, y: bar.midY)
            let recording = overlay.micLevel
            show(beside: bar, inputs: FaceInputs(phase: recording == nil ? .idle : .listening,
                                                 micLevel: recording ?? 0, awake: true, startAwake: true))
            return
        }
        guard let el = Writer.shared.focused(), !el.secure else { return hide() }
        let field = el.frame
        guard field.width > 0, field.height > 0 else { return hide() }
        let anchor = el.anchor
        caret = anchor == field ? nil : CGPoint(x: anchor.maxX, y: anchor.midY)
        show(beside: field, inputs: inputs())
    }

    private func inputs() -> FaceInputs {
        if let state, state.phase != .idle {
            return FaceInputs(phase: state.phase.facePhase, micClosed: state.micClosed,
                              micLevel: state.micLevel, outLevel: state.outLevel, awake: true, startAwake: true)
        }
        let sinceKey = Date().timeIntervalSince(lastKey)
        guard sinceKey < 1.5 else { return FaceInputs(phase: .idle, awake: true, startAwake: true) }
        return FaceInputs(phase: .speaking, outLevel: sinceKey < 0.12 ? 0.7 : 0, awake: true, startAwake: true)
    }

    private func show(beside rect: CGRect, inputs: FaceInputs) {
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.minX, y: rect.midY)) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? .zero
        let line = min(rect.height, 30)
        let origin = CGPoint(x: max(screen.minX + 2, rect.minX - size.width - 6),
                             y: rect.maxY - line / 2 - size.height / 2)
        let panel = self.panel ?? makePanel()
        let typing = Date().timeIntervalSince(lastKey) < 1.5 || Writer.shared.overlay.editorFrame != nil
        model.target = typing ? caret : nil
        model.center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        if model.inputs != inputs { model.inputs = inputs }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible {
            panel.alphaValue = 0; panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
        }
    }

    private func hide() {
        caret = nil
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false; panel.hasShadow = true; panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let body = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        body.material = .popover; body.state = .active; body.wantsLayer = true
        body.layer?.cornerRadius = size.height / 2; body.layer?.masksToBounds = true
        let face = NSHostingView(rootView: FieldFaceView(model: model))
        face.frame = body.bounds.insetBy(dx: 4, dy: 2)
        body.addSubview(face)
        panel.contentView = body
        self.panel = panel
        return panel
    }
}

private struct FieldFaceView: View {
    @ObservedObject var model: FieldFace.Model

    var body: some View {
        FridayFace(inputs: model.inputs, gaze: { _ in look(at: model.target ?? NSEvent.mouseLocation) })
    }

    private func look(at point: CGPoint) -> CGPoint {
        let dx = point.x - model.center.x, dy = model.center.y - point.y
        let distance = max(1, hypot(dx, dy)), reach = min(1, distance / 180)
        return CGPoint(x: dx / distance * reach, y: dy / distance * reach)
    }
}
