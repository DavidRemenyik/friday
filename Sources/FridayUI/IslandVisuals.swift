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

struct ConnectingShimmerBar: View {
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0.5 : timeline.date.timeIntervalSinceReferenceDate
                let sweep = reduceMotion ? 0.5 : (sin(t * 2.1) * 0.5 + 0.5)
                let midY = size.height * 0.5
                let inset: CGFloat = 20
                let trackW = max(1, size.width - inset * 2)

                let baseTrack = Path(
                    roundedRect: CGRect(x: inset, y: midY - 1, width: trackW, height: 2),
                    cornerRadius: 1
                )
                context.fill(baseTrack, with: .color(IslandTheme.Colors.accentConnect.opacity(0.14)))

                let glowWidth = trackW * 0.36
                let x = inset + sweep * max(1, trackW - glowWidth)
                let rect = CGRect(x: x, y: midY - 1.25, width: glowWidth, height: 2.5)

                let gradient = Gradient(stops: [
                    .init(color: IslandTheme.Colors.accentConnect.opacity(0), location: 0),
                    .init(color: IslandTheme.Colors.accentConnect.opacity(0.75), location: 0.42),
                    .init(color: Color.white.opacity(0.95), location: 0.5),
                    .init(color: IslandTheme.Colors.accentConnect.opacity(0.75), location: 0.58),
                    .init(color: IslandTheme.Colors.accentConnect.opacity(0), location: 1)
                ])
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1.25),
                    with: .linearGradient(
                        gradient,
                        startPoint: CGPoint(x: rect.minX, y: midY),
                        endPoint: CGPoint(x: rect.maxX, y: midY)
                    )
                )
            }
        }
    }
}

struct ConnectingWingDots: View {
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let count = 3
                let spacing: CGFloat = 6.5
                let dotRadius: CGFloat = 2.0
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
                    context.fill(circle, with: .color(IslandTheme.Colors.accentConnect.opacity(pulse)))
                }
            }
        }
    }
}

struct ListeningWaveformCanvas: View {
    let level: Float
    let reduceMotion: Bool
    @State private var smoother = LevelSmoother()

    var body: some View {
        TimelineView(.animation(paused: false)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let smoothed = smoother.step(target: level, at: t)
                let barCount = 25
                let horizontalInset: CGFloat = 10
                let usableW = max(1, size.width - horizontalInset * 2)
                let slot = usableW / CGFloat(barCount)
                let barW = min(3.4, max(2.2, slot * 0.44))
                let midY = size.height * 0.5
                let maxBarH = max(8, size.height - 4)
                let minBarH: CGFloat = 3.5

                for i in 0..<barCount {
                    let norm = (Double(i) / Double(barCount - 1)) * 2.0 - 1.0
                    let bell = exp(-norm * norm * 2.05)
                    let bandVariance: Double
                    if reduceMotion {
                        bandVariance = 0.45 + 0.55 * abs(sin(Double(i) * 0.85 + 0.4))
                    } else {
                        let w1 = sin(t * 8.4 + Double(i) * 1.15) * 0.5 + 0.5
                        let w2 = sin(t * 5.1 - Double(i) * 0.73 + 1.1) * 0.5 + 0.5
                        let w3 = sin(t * 13.2 + Double(i) * 1.85) * 0.5 + 0.5
                        let raw = w1 * 0.46 + w2 * 0.32 + w3 * 0.22
                        bandVariance = 0.16 + 0.84 * pow(raw, 1.45)
                    }

                    let idleBreath = reduceMotion ? 0.08 : (0.08 + 0.07 * (sin(t * 2.6 + Double(i) * 0.45) * 0.5 + 0.5))
                    let activeGain = pow(smoothed, 0.78) * 1.12
                    let energy = min(1.0, idleBreath + activeGain * bandVariance)
                    let height = minBarH + (maxBarH - minBarH) * CGFloat(bell * energy)
                    let x = horizontalInset + CGFloat(i) * slot + (slot - barW) * 0.5
                    let rect = CGRect(x: x, y: midY - height * 0.5, width: barW, height: height)

                    let intensity = min(1.0, 0.36 + 0.64 * bell * (0.40 + 0.60 * energy))
                    let barGradient = Gradient(colors: [
                        IslandTheme.Colors.accentSystemLight.opacity(intensity),
                        IslandTheme.Colors.accentSystem.opacity(intensity * 0.94),
                        IslandTheme.Colors.accentSystemLight.opacity(intensity)
                    ])
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barW * 0.5),
                        with: .linearGradient(
                            barGradient,
                            startPoint: CGPoint(x: rect.midX, y: rect.minY),
                            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
                        )
                    )
                }
            }
        }
    }
}

struct ThinkingAuroraCanvas: View {
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0.4 : timeline.date.timeIntervalSinceReferenceDate
                let cx = size.width * 0.5
                let cy = size.height * 0.5
                let rx = min(size.width * 0.31, 78)
                let ry = min(size.height * 0.24, 7.2)

                var infinityPath = Path()
                let samples = 84
                for s in 0...samples {
                    let u = (Double(s) / Double(samples)) * .pi * 2.0
                    let px = cx + CGFloat(sin(u)) * rx
                    let py = cy + CGFloat(sin(u * 2.0)) * ry
                    if s == 0 {
                        infinityPath.move(to: CGPoint(x: px, y: py))
                    } else {
                        infinityPath.addLine(to: CGPoint(x: px, y: py))
                    }
                }
                context.stroke(
                    infinityPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            IslandTheme.Colors.accentSystem.opacity(0.16),
                            IslandTheme.Colors.accentThinking.opacity(0.30),
                            IslandTheme.Colors.accentSystem.opacity(0.16)
                        ]),
                        startPoint: CGPoint(x: cx - rx, y: cy),
                        endPoint: CGPoint(x: cx + rx, y: cy)
                    ),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )

                let orbSpecs: [(offset: Double, color: Color, headRadius: CGFloat)] = [
                    (0.0, IslandTheme.Colors.accentSystemLight, 3.8),
                    (.pi * 2.0 / 3.0, IslandTheme.Colors.accentThinking, 3.6),
                    (.pi * 4.0 / 3.0, IslandTheme.Colors.accentSystem, 3.4)
                ]

                let tailSegments = reduceMotion ? 0 : 22
                let tailArcLength = 1.05

                for spec in orbSpecs {
                    let headAngle = reduceMotion ? spec.offset : (t * 1.55 + spec.offset)

                    if tailSegments > 0 {
                        for seg in 0..<tailSegments {
                            let f0 = Double(seg) / Double(tailSegments)
                            let f1 = Double(seg + 1) / Double(tailSegments)
                            let a0 = headAngle - tailArcLength * (1.0 - f0)
                            let a1 = headAngle - tailArcLength * (1.0 - f1)
                            let p0 = CGPoint(x: cx + CGFloat(sin(a0)) * rx, y: cy + CGFloat(sin(a0 * 2.0)) * ry)
                            let p1 = CGPoint(x: cx + CGFloat(sin(a1)) * rx, y: cy + CGFloat(sin(a1 * 2.0)) * ry)

                            var piece = Path()
                            piece.move(to: p0)
                            piece.addLine(to: p1)

                            let taper = pow(f1, 1.7)
                            context.stroke(
                                piece,
                                with: .color(spec.color.opacity(0.62 * taper)),
                                style: StrokeStyle(lineWidth: max(0.8, spec.headRadius * 1.45 * CGFloat(taper)), lineCap: .butt, lineJoin: .round)
                            )
                        }
                    }

                    let hx = cx + CGFloat(sin(headAngle)) * rx
                    let hy = cy + CGFloat(sin(headAngle * 2.0)) * ry
                    let bloomR = min(spec.headRadius * 2.5, size.height * 0.42 - abs(hy - cy))
                    if bloomR > 1 {
                        context.fill(
                            Path(ellipseIn: CGRect(x: hx - bloomR, y: hy - bloomR, width: bloomR * 2, height: bloomR * 2)),
                            with: .radialGradient(
                                Gradient(colors: [spec.color.opacity(0.50), spec.color.opacity(0)]),
                                center: CGPoint(x: hx, y: hy),
                                startRadius: 0.5,
                                endRadius: bloomR
                            )
                        )
                    }

                    let r = spec.headRadius
                    context.fill(
                        Path(ellipseIn: CGRect(x: hx - r, y: hy - r, width: r * 2, height: r * 2)),
                        with: .color(Color.white.opacity(0.92))
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(x: hx - r, y: hy - r, width: r * 2, height: r * 2)),
                        with: .color(spec.color.opacity(0.65))
                    )
                }
            }
        }
    }
}

struct SpeakingWaveCanvas: View {
    let level: Float
    let reduceMotion: Bool
    @State private var smoother = LevelSmoother()

    var body: some View {
        TimelineView(.animation(paused: false)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let smoothed = smoother.step(target: level, at: t)
                let midY = size.height * 0.5
                let inset: CGFloat = 12
                let usableW = max(1, size.width - inset * 2)
                let maxAmp = max(5, (size.height - 4) * 0.48)

                let layers: [(freq: Double, speed: Double, phase: Double, ampScale: Double, lineW: CGFloat, opacity: Double, bright: Bool)] = [
                    (2.3, 4.8, 0.0, 0.74, 1.5, 0.36, false),
                    (3.1, -6.2, 1.4, 0.90, 1.9, 0.62, false),
                    (1.9, 5.5, 0.7, 1.00, 2.5, 0.98, true)
                ]

                let samples = 96
                for layer in layers {
                    var wave = Path()
                    for s in 0...samples {
                        let u = Double(s) / Double(samples)
                        let x = inset + CGFloat(u) * usableW
                        let envelope = pow(sin(u * .pi), 1.55)
                        let baseEnergy = 0.22 + pow(smoothed, 0.78) * 0.86
                        let carrier: Double
                        if reduceMotion {
                            carrier = sin(u * .pi * 2.0 * layer.freq + layer.phase)
                        } else {
                            let primary = sin(u * .pi * 2.0 * layer.freq - t * layer.speed + layer.phase)
                            let harmonic = 0.34 * sin(u * .pi * 2.0 * (layer.freq * 1.85) + t * (layer.speed * 0.7))
                            carrier = primary + harmonic
                        }
                        let clamped = max(-1.0, min(1.0, carrier * envelope * baseEnergy * layer.ampScale))
                        let y = midY + CGFloat(clamped) * maxAmp
                        if s == 0 {
                            wave.move(to: CGPoint(x: x, y: y))
                        } else {
                            wave.addLine(to: CGPoint(x: x, y: y))
                        }
                    }

                    let strokeGradient = Gradient(colors: [
                        IslandTheme.Colors.accentVoice.opacity(0.10),
                        (layer.bright ? IslandTheme.Colors.accentVoiceLight : IslandTheme.Colors.accentVoice).opacity(layer.opacity),
                        (layer.bright ? Color.white : IslandTheme.Colors.accentVoiceLight).opacity(layer.opacity),
                        (layer.bright ? IslandTheme.Colors.accentVoiceLight : IslandTheme.Colors.accentVoice).opacity(layer.opacity),
                        IslandTheme.Colors.accentVoice.opacity(0.10)
                    ])
                    context.stroke(
                        wave,
                        with: .linearGradient(
                            strokeGradient,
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

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                let radius = min(size.width, size.height) * 0.5 - 2.5

                let track = Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                context.stroke(track, with: .color(Color.white.opacity(0.14)), lineWidth: 2.0)

                let baseAngle = reduceMotion ? -Double.pi * 0.5 : (t * 4.2)
                let sweep = reduceMotion ? Double.pi * 1.15 : (Double.pi * 0.92 + 0.38 * sin(t * 2.4))
                let segments = 24
                for s in 0..<segments {
                    let f0 = Double(s) / Double(segments)
                    let f1 = Double(s + 1) / Double(segments)
                    let a0 = baseAngle + f0 * sweep
                    let a1 = baseAngle + f1 * sweep
                    var seg = Path()
                    seg.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .radians(a0),
                        endAngle: .radians(a1),
                        clockwise: false
                    )
                    context.stroke(
                        seg,
                        with: .color(IslandTheme.Colors.accentSystem.opacity(0.15 + 0.85 * f1)),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                }

                let tipAngle = baseAngle + sweep
                let tipX = center.x + CGFloat(cos(tipAngle)) * radius
                let tipY = center.y + CGFloat(sin(tipAngle)) * radius
                let dotR: CGFloat = 1.8
                context.fill(
                    Path(ellipseIn: CGRect(x: tipX - dotR, y: tipY - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(IslandTheme.Colors.accentSystemLight)
                )
            }
        }
        .frame(width: 18, height: 18)
    }
}

struct ReactiveBeaconDot: View {
    let color: Color
    let energy: Double
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let breath = reduceMotion ? 0.8 : (0.72 + 0.28 * sin(t * 3.2))
            let haloScale = 1.0 + CGFloat(energy * 0.65)
            ZStack {
                Circle()
                    .fill(color.opacity((0.26 + energy * 0.28) * breath))
                    .frame(width: 14 * haloScale, height: 14 * haloScale)
                    .blur(radius: 2.5)
                Circle()
                    .fill(color)
                    .frame(width: 6.5, height: 6.5)
            }
            .frame(width: 20, height: 20)
        }
    }
}
