import SwiftUI

final class LevelSmoother {
    private var current: Double = 0
    private var lastTime: TimeInterval = 0

    func step(target: Float, at time: TimeInterval) -> Double {
        let clamped = Double(max(0, min(1, target)))
        let dt = lastTime == 0 ? (1.0 / 60.0) : min(max(time - lastTime, 0.001), 0.1)
        lastTime = time
        let rate = clamped > current ? 22.0 : 9.5
        let factor = 1.0 - exp(-rate * dt)
        current += (clamped - current) * factor
        return current
    }
}

struct NudgeDotView: View {
    let reduceMotion: Bool
    var size: CGFloat = IslandTheme.Size.nudgeDot
    var palette: IslandPalette = .dark

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let pulse = reduceMotion ? 0.85 : (0.7 + 0.3 * sin(t * 2.8))
            ZStack {
                Circle()
                    .fill(palette.accentNudge.opacity(0.45 * pulse))
                    .frame(width: size + 5, height: size + 5)
                    .blur(radius: 2)
                Circle()
                    .fill(palette.accentNudge)
                    .frame(width: size, height: size)
                    .overlay(
                        Circle()
                            .strokeBorder(palette.nudgeStroke, lineWidth: 1)
                    )
            }
            .frame(width: size + 4, height: size + 4)
        }
    }
}

struct ActingOrbitalSpinner: View {
    let reduceMotion: Bool
    var size: CGFloat = 15
    var palette: IslandPalette = .dark

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, canvasSize in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                let radius = min(canvasSize.width, canvasSize.height) * 0.5 - 2.0

                let track = Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                context.stroke(track, with: .color(palette.spinnerTrack), lineWidth: 1.7)

                let baseAngle = reduceMotion ? -Double.pi * 0.5 : (t * 4.4)
                let sweep = reduceMotion ? Double.pi * 1.15 : (Double.pi * 0.92 + 0.36 * sin(t * 2.4))
                let segments = 18
                for s in 0..<segments {
                    let f0 = Double(s) / Double(segments)
                    let f1 = Double(s + 1) / Double(segments)
                    var seg = Path()
                    seg.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .radians(baseAngle + f0 * sweep),
                        endAngle: .radians(baseAngle + f1 * sweep),
                        clockwise: false
                    )
                    context.stroke(
                        seg,
                        with: .color(palette.accentSystem.opacity(0.15 + 0.85 * f1)),
                        style: StrokeStyle(lineWidth: 1.9, lineCap: .round)
                    )
                }

                let tipAngle = baseAngle + sweep
                let tipX = center.x + CGFloat(cos(tipAngle)) * radius
                let tipY = center.y + CGFloat(sin(tipAngle)) * radius
                let dotR: CGFloat = 1.5
                context.fill(
                    Path(ellipseIn: CGRect(x: tipX - dotR, y: tipY - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(palette.accentSystemLight)
                )
            }
        }
        .frame(width: size, height: size)
    }
}

struct LiveDot: View {
    let color: Color
    let level: Float
    let reduceMotion: Bool
    var size: CGFloat = 7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let pulse = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(t * 3.4)
            let energy = Double(max(0, min(1, level)))
            let halo = size * (1.7 + 0.5 * pulse + 0.9 * energy)
            ZStack {
                Circle()
                    .fill(color.opacity(0.30 + 0.25 * pulse))
                    .frame(width: halo, height: halo)
                    .blur(radius: 2)
                Circle()
                    .fill(color)
                    .frame(width: size, height: size)
            }
            .frame(width: size * 3, height: size * 3)
        }
    }
}
