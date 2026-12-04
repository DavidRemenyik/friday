import AppKit
import FridayChat
import SwiftUI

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
    private static let panelSide: CGFloat = 60

    private let panel: NSPanel
    private let model: AgentFlightModel
    private var timer: Timer?

    init(look: AgentEyeLook) {
        let model = AgentFlightModel()
        self.model = model
        self.panel = makeAgentOverlayPanel(
            frame: CGRect(x: 0, y: 0, width: Self.panelSide, height: Self.panelSide),
            levelOffset: 4,
            ignoresMouseEvents: true
        ) { _ in
            AgentFlightOrbView(look: look, model: model)
        }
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
                    self.cancel()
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
            self?.cancel()
            completion()
        })
    }

    private func position(at center: CGPoint) {
        panel.setFrameOrigin(CGPoint(
            x: round(center.x - Self.panelSide * 0.5),
            y: round(center.y - Self.panelSide * 0.5)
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
