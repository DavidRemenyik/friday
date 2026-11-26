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

struct DropCoreMark: View {
    var color: Color = IslandTheme.Colors.textPrimary.opacity(0.84)

    var body: some View {
        HStack(spacing: 2.5) {
            Capsule().fill(color.opacity(0.55)).frame(width: 2.2, height: 6)
            Capsule().fill(color).frame(width: 2.2, height: 11)
            Capsule().fill(color.opacity(0.55)).frame(width: 2.2, height: 6)
        }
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

struct ConnectingWingDots: View {
    let reduceMotion: Bool
    var palette: IslandPalette = .dark

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let count = 3
                let spacing: CGFloat = 5.5
                let dotRadius: CGFloat = 1.8
                let totalW = CGFloat(count - 1) * spacing
                let startX = (size.width - totalW) * 0.5
                let midY = size.height * 0.5

                for i in 0..<count {
                    let phase = t * 3.4 - Double(i) * 0.65
                    let pulse = reduceMotion ? 0.72 : (0.35 + 0.65 * (sin(phase) * 0.5 + 0.5))
                    let scale = reduceMotion ? 1.0 : (0.78 + 0.32 * pulse)
                    let r = dotRadius * scale
                    let cx = startX + CGFloat(i) * spacing
                    let circle = Path(ellipseIn: CGRect(x: cx - r, y: midY - r, width: r * 2, height: r * 2))
                    context.fill(circle, with: .color(palette.accentConnect.opacity(pulse)))
                }
            }
        }
    }
}

struct MiniListeningBars: View {
    let level: Float
    let reduceMotion: Bool
    var palette: IslandPalette = .dark
    @State private var smoother = LevelSmoother()

    var body: some View {
        TimelineView(.animation(paused: false)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let smoothed = smoother.step(target: level, at: t)
                let barCount = 7
                let usableW = max(1, size.width - 2)
                let slot = usableW / CGFloat(barCount)
                let barW = min(2.4, max(1.8, slot * 0.52))
                let midY = size.height * 0.5
                let maxBarH = max(6, size.height - 2)
                let minBarH: CGFloat = 3.0

                for i in 0..<barCount {
                    let norm = (Double(i) / Double(barCount - 1)) * 2.0 - 1.0
                    let bell = exp(-norm * norm * 1.65)
                    let variance: Double
                    if reduceMotion {
                        variance = 0.5 + 0.5 * abs(sin(Double(i) * 0.9 + 0.4))
                    } else {
                        let w1 = sin(t * 8.2 + Double(i) * 1.25) * 0.5 + 0.5
                        let w2 = sin(t * 5.3 - Double(i) * 0.8 + 1.1) * 0.5 + 0.5
                        variance = 0.22 + 0.78 * pow(w1 * 0.6 + w2 * 0.4, 1.25)
                    }
                    let breath = reduceMotion ? 0.12 : (0.12 + 0.08 * (sin(t * 2.8 + Double(i) * 0.55) * 0.5 + 0.5))
                    let energy = min(1.0, breath + pow(smoothed, 0.78) * 1.1 * variance)
                    let h = minBarH + (maxBarH - minBarH) * CGFloat(bell * energy)
                    let x = 1 + CGFloat(i) * slot + (slot - barW) * 0.5
                    let rect = CGRect(x: x, y: midY - h * 0.5, width: barW, height: h)
                    let intensity = min(1.0, 0.45 + 0.55 * bell * (0.45 + 0.55 * energy))
                    let grad = Gradient(colors: [
                        palette.accentSystemLight.opacity(intensity),
                        palette.accentSystem.opacity(intensity),
                        palette.accentSystemLight.opacity(intensity)
                    ])
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barW * 0.5),
                        with: .linearGradient(
                            grad,
                            startPoint: CGPoint(x: rect.midX, y: rect.minY),
                            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                        )
                    )
                }
            }
        }
    }
}

struct MiniThinkingShimmer: View {
    let reduceMotion: Bool
    var palette: IslandPalette = .dark

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0.4 : timeline.date.timeIntervalSinceReferenceDate
                let cx = size.width * 0.5
                let cy = size.height * 0.5
                let rx = max(6, size.width * 0.40)
                let ry = max(3, size.height * 0.30)

                var loop = Path()
                let samples = 48
                for s in 0...samples {
                    let u = (Double(s) / Double(samples)) * .pi * 2.0
                    let px = cx + CGFloat(sin(u)) * rx
                    let py = cy + CGFloat(sin(u * 2.0)) * ry
                    if s == 0 { loop.move(to: CGPoint(x: px, y: py)) }
                    else { loop.addLine(to: CGPoint(x: px, y: py)) }
                }
                context.stroke(
                    loop,
                    with: .color(palette.accentThinking.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                )

                let orbs: [(offset: Double, color: Color)] = [
                    (0.0, palette.accentSystemLight),
                    (.pi, palette.accentThinking)
                ]
                for orb in orbs {
                    let head = reduceMotion ? orb.offset : (t * 2.1 + orb.offset)
                    if !reduceMotion {
                        for seg in 0..<10 {
                            let f0 = Double(seg) / 10.0
                            let f1 = Double(seg + 1) / 10.0
                            let a0 = head - 0.9 * (1.0 - f0)
                            let a1 = head - 0.9 * (1.0 - f1)
                            var piece = Path()
                            piece.move(to: CGPoint(x: cx + CGFloat(sin(a0)) * rx, y: cy + CGFloat(sin(a0 * 2.0)) * ry))
                            piece.addLine(to: CGPoint(x: cx + CGFloat(sin(a1)) * rx, y: cy + CGFloat(sin(a1 * 2.0)) * ry))
                            context.stroke(
                                piece,
                                with: .color(orb.color.opacity(0.68 * f1 * f1)),
                                style: StrokeStyle(lineWidth: max(0.8, 2.4 * CGFloat(f1)), lineCap: .round)
                            )
                        }
                    }
                    let hx = cx + CGFloat(sin(head)) * rx
                    let hy = cy + CGFloat(sin(head * 2.0)) * ry
                    let r: CGFloat = 2.0
                    context.fill(
                        Path(ellipseIn: CGRect(x: hx - r, y: hy - r, width: r * 2, height: r * 2)),
                        with: .color(palette.textPrimary)
                    )
                }
            }
        }
    }
}

struct MiniSpeakingWave: View {
    let level: Float
    let reduceMotion: Bool
    var palette: IslandPalette = .dark
    @State private var smoother = LevelSmoother()

    var body: some View {
        TimelineView(.animation(paused: false)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let smoothed = smoother.step(target: level, at: t)
                let midY = size.height * 0.5
                let inset: CGFloat = 2
                let usableW = max(1, size.width - inset * 2)
                let maxAmp = max(3, (size.height - 3) * 0.46)

                let layers: [(freq: Double, speed: Double, phase: Double, amp: Double, lineW: CGFloat, opacity: Double, bright: Bool)] = [
                    (1.8, -5.8, 1.1, 0.82, 1.3, 0.55, false),
                    (1.5, 5.2, 0.0, 1.0, 1.9, 0.96, true)
                ]

                let samples = 42
                for layer in layers {
                    var path = Path()
                    for s in 0...samples {
                        let u = Double(s) / Double(samples)
                        let x = inset + CGFloat(u) * usableW
                        let env = pow(sin(u * .pi), 1.35)
                        let energy = 0.25 + pow(smoothed, 0.78) * 0.85
                        let carrier = reduceMotion
                            ? sin(u * .pi * 2.0 * layer.freq + layer.phase)
                            : sin(u * .pi * 2.0 * layer.freq - t * layer.speed + layer.phase)
                        let y = midY + CGFloat(max(-1, min(1, carrier * env * energy * layer.amp))) * maxAmp
                        if s == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    let peak = palette.isLight ? palette.accentVoice : Color.white
                    let grad = Gradient(colors: [
                        palette.accentVoice.opacity(0.18),
                        (layer.bright ? palette.accentVoiceLight : palette.accentVoice).opacity(layer.opacity),
                        (layer.bright ? peak : palette.accentVoiceLight).opacity(layer.opacity),
                        (layer.bright ? palette.accentVoiceLight : palette.accentVoice).opacity(layer.opacity),
                        palette.accentVoice.opacity(0.18)
                    ])
                    context.stroke(
                        path,
                        with: .linearGradient(
                            grad,
                            startPoint: CGPoint(x: inset, y: midY),
                            endPoint: CGPoint(x: size.width - inset, y: midY)
                        ),
                        style: StrokeStyle(lineWidth: layer.lineW, lineCap: .round, lineJoin: .round)
                    )
                }
            }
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

struct ReactiveBeaconDot: View {
    let color: Color
    let energy: Double
    let reduceMotion: Bool
    var dotSize: CGFloat = 6.0
    var frameSize: CGFloat = 16.0

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let breath = reduceMotion ? 0.82 : (0.72 + 0.28 * sin(t * 3.2))
            let halo = min(frameSize, (dotSize + 5) * (1.0 + CGFloat(energy * 0.35)))
            ZStack {
                Circle()
                    .fill(color.opacity((0.28 + energy * 0.30) * breath))
                    .frame(width: halo, height: halo)
                    .blur(radius: 2)
                Circle()
                    .fill(color)
                    .frame(width: dotSize, height: dotSize)
            }
            .frame(width: frameSize, height: frameSize)
        }
    }
}
