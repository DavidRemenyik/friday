import AppKit

public enum CursorHalo {
    public static func show(at point: CGPoint) {
        DispatchQueue.main.async { MainActor.assumeIsolated { HaloOverlay.shared.move(to: point) } }
    }

    public static func press(at point: CGPoint) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                HaloOverlay.shared.move(to: point)
                HaloOverlay.shared.pulse()
            }
        }
    }
}

@MainActor
private final class HaloOverlay {
    static let shared = HaloOverlay()

    private let size: CGFloat = 72
    private let accent = NSColor(red: 0.96, green: 0.56, blue: 0.10, alpha: 1)
    private let panel: NSPanel
    private let ring = CAShapeLayer()
    private var hideToken = 0

    private var circle: CGPath {
        CGPath(ellipseIn: CGRect(x: size / 2 - 13, y: size / 2 - 13, width: 26, height: 26), transform: nil)
    }

    init() {
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        let view = NSView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        ring.frame = view.bounds
        ring.path = circle
        ring.fillColor = accent.withAlphaComponent(0.18).cgColor
        ring.strokeColor = accent.cgColor
        ring.lineWidth = 2.5
        ring.shadowColor = accent.cgColor
        ring.shadowOpacity = 0.9
        ring.shadowRadius = 6
        ring.shadowOffset = .zero
        view.layer?.addSublayer(ring)
        panel.contentView = view
    }

    func move(to point: CGPoint) {
        let height = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrameOrigin(CGPoint(x: point.x - size / 2, y: height - point.y - size / 2))
        panel.alphaValue = 1
        if !panel.isVisible { panel.orderFrontRegardless() }
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hideToken == token else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.3
                    self.panel.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated { if self.hideToken == token { self.panel.orderOut(nil) } }
                })
            }
        }
    }

    func pulse() {
        guard let layer = panel.contentView?.layer else { return }
        let ripple = CAShapeLayer()
        ripple.frame = layer.bounds
        ripple.path = circle
        ripple.fillColor = NSColor.clear.cgColor
        ripple.strokeColor = accent.cgColor
        ripple.lineWidth = 2
        ripple.opacity = 0
        layer.addSublayer(ripple)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 2.3
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ripple.removeFromSuperlayer() }
        ripple.add(group, forKey: "ripple")
        CATransaction.commit()
        let squeeze = CAKeyframeAnimation(keyPath: "transform.scale")
        squeeze.values = [1, 0.72, 1]
        squeeze.duration = 0.22
        ring.add(squeeze, forKey: "squeeze")
    }
}
