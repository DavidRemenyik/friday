import AppKit
import FridayUI

enum MenuGlyph {
    case face(AgentPhase)
    case talk(live: Bool)
    case wake, stop, chat, dashboard
    case microphone(Bool), screen(Bool), accessibility(Bool)
    case voice, login, memory, replay, signIn, signOut, quit

    var tint: NSColor {
        switch self {
        case .face(let phase):
            switch phase {
            case .idle: return NSColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1)
            case .connecting: return NSColor(red: 0.45, green: 0.70, blue: 0.95, alpha: 1)
            case .listening, .acting: return NSColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1)
            case .thinking: return NSColor(red: 0.51, green: 0.55, blue: 0.98, alpha: 1)
            case .speaking: return NSColor(red: 0.98, green: 0.70, blue: 0.19, alpha: 1)
            case .error: return NSColor(red: 0.96, green: 0.28, blue: 0.36, alpha: 1)
            }
        case .talk(let live): return live ? NSColor(red: 0.98, green: 0.66, blue: 0.19, alpha: 1) : NSColor(red: 0.22, green: 0.66, blue: 0.97, alpha: 1)
        case .wake: return NSColor(red: 0.51, green: 0.50, blue: 0.98, alpha: 1)
        case .stop: return NSColor(red: 0.96, green: 0.30, blue: 0.36, alpha: 1)
        case .chat: return NSColor(red: 0.16, green: 0.76, blue: 0.68, alpha: 1)
        case .dashboard: return NSColor(red: 0.66, green: 0.42, blue: 0.98, alpha: 1)
        case .microphone(let ok), .screen(let ok), .accessibility(let ok):
            return ok ? NSColor(red: 0.22, green: 0.78, blue: 0.45, alpha: 1) : NSColor(red: 0.96, green: 0.36, blue: 0.30, alpha: 1)
        case .voice: return NSColor(red: 1.0, green: 0.52, blue: 0.22, alpha: 1)
        case .login: return NSColor(red: 0.30, green: 0.72, blue: 0.40, alpha: 1)
        case .memory: return NSColor(red: 0.98, green: 0.58, blue: 0.16, alpha: 1)
        case .replay: return NSColor(red: 0.95, green: 0.42, blue: 0.68, alpha: 1)
        case .signIn, .signOut: return NSColor(red: 0.38, green: 0.58, blue: 0.86, alpha: 1)
        case .quit: return NSColor(red: 0.34, green: 0.36, blue: 0.46, alpha: 1)
        }
    }

    var isLive: Bool {
        switch self {
        case .face, .talk(live: true): return true
        default: return false
        }
    }

    func paths(time t: Double) -> (stroke: CGPath, fill: CGPath) {
        let s = CGMutablePath(), f = CGMutablePath()
        func line(_ points: CGPoint...) {
            s.move(to: points[0])
            points.dropFirst().forEach { s.addLine(to: $0) }
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func rad(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

        switch self {
        case .face:
            let cycle = t.truncatingRemainder(dividingBy: 3.4)
            let blink = cycle > 3.22 ? max(0.12, abs(cycle - 3.31) / 0.09) : 1
            let look = CGFloat(sin(t * 0.9)) * 0.6
            let h = 6.4 * blink
            for x in [5.4, 10.0] {
                f.addRoundedRect(in: CGRect(x: x + look, y: 9.2 - h / 2, width: 2.6, height: h),
                                 cornerWidth: 1.3, cornerHeight: min(1.3, h / 2))
            }
        case .talk(let live):
            let base: [CGFloat] = [3, 6.5, 9.5, 6.5, 3]
            for (i, height) in base.enumerated() {
                let x = 4.6 + CGFloat(i) * 2.2
                let wave = live ? 0.45 + 0.55 * abs(CGFloat(sin(t * 5.2 + Double(i) * 0.9))) : 1
                let h = max(1.6, height * wave)
                line(p(x, 9 - h / 2), p(x, 9 + h / 2))
            }
        case .wake:
            f.addEllipse(in: CGRect(x: 7.6, y: 5.2, width: 2.8, height: 2.8))
            s.addArc(center: p(9, 6.6), radius: 3.8, startAngle: rad(35), endAngle: rad(145), clockwise: false)
            s.move(to: p(9 + 6.4 * cos(rad(35)), 6.6 + 6.4 * sin(rad(35))))
            s.addArc(center: p(9, 6.6), radius: 6.4, startAngle: rad(35), endAngle: rad(145), clockwise: false)
        case .stop:
            let o = CGMutablePath()
            for i in 0..<8 {
                let a = rad(22.5 + CGFloat(i) * 45)
                let point = p(9 + 5.6 * cos(a), 9 + 5.6 * sin(a))
                i == 0 ? o.move(to: point) : o.addLine(to: point)
            }
            o.closeSubpath()
            s.addPath(o)
            f.addRoundedRect(in: CGRect(x: 7.2, y: 7.2, width: 3.6, height: 3.6), cornerWidth: 0.8, cornerHeight: 0.8)
        case .chat:
            s.move(to: p(14.2, 9.1))
            s.addCurve(to: p(9.0, 14.3), control1: p(14.2, 12.0), control2: p(11.9, 14.3))
            s.addCurve(to: p(3.8, 9.1), control1: p(6.1, 14.3), control2: p(3.8, 12.0))
            s.addCurve(to: p(4.5, 6.4), control1: p(3.8, 8.1), control2: p(4.0, 7.2))
            s.addLine(to: p(3.7, 3.8))
            s.addLine(to: p(6.4, 4.6))
            s.addCurve(to: p(9.0, 3.9), control1: p(7.2, 4.15), control2: p(8.1, 3.9))
            s.addCurve(to: p(14.2, 9.1), control1: p(11.9, 3.9), control2: p(14.2, 6.2))
            s.closeSubpath()
        case .dashboard:
            for (x, y) in [(3.8, 3.8), (10.0, 3.8), (3.8, 10.0), (10.0, 10.0)] {
                s.addRoundedRect(in: CGRect(x: x, y: y, width: 4.2, height: 4.2), cornerWidth: 1.1, cornerHeight: 1.1)
            }
        case .microphone:
            s.addRoundedRect(in: CGRect(x: 7, y: 7.6, width: 4, height: 7), cornerWidth: 2, cornerHeight: 2)
            s.move(to: p(4.8, 10))
            s.addArc(center: p(9, 10), radius: 4.2, startAngle: .pi, endAngle: 0, clockwise: false)
            line(p(9, 5.8), p(9, 3.6))
            line(p(6.8, 3.6), p(11.2, 3.6))
        case .screen:
            s.addRoundedRect(in: CGRect(x: 3.4, y: 6.2, width: 11.2, height: 7.8), cornerWidth: 1.6, cornerHeight: 1.6)
            line(p(9, 6.2), p(9, 4))
            line(p(6.6, 3.8), p(11.4, 3.8))
            f.addEllipse(in: CGRect(x: 11.4, y: 11.2, width: 1.6, height: 1.6))
        case .accessibility:
            f.addEllipse(in: CGRect(x: 7.6, y: 12.2, width: 2.8, height: 2.8))
            line(p(4.4, 10.6), p(13.6, 10.6))
            line(p(9, 10.6), p(9, 7.2))
            line(p(6.4, 3.6), p(9, 7.2), p(11.6, 3.6))
        case .voice:
            s.move(to: p(3.8, 7.4))
            [p(6, 7.4), p(8.6, 5), p(8.6, 13), p(6, 10.6), p(3.8, 10.6)].forEach { s.addLine(to: $0) }
            s.closeSubpath()
            s.move(to: p(9 + 3 * cos(rad(-40)), 9 + 3 * sin(rad(-40))))
            s.addArc(center: p(9, 9), radius: 3, startAngle: rad(-40), endAngle: rad(40), clockwise: false)
            s.move(to: p(9 + 5.4 * cos(rad(-45)), 9 + 5.4 * sin(rad(-45))))
            s.addArc(center: p(9, 9), radius: 5.4, startAngle: rad(-45), endAngle: rad(45), clockwise: false)
        case .login:
            s.move(to: p(9 + 5 * cos(rad(120)), 8.4 + 5 * sin(rad(120))))
            s.addArc(center: p(9, 8.4), radius: 5, startAngle: rad(120), endAngle: rad(60), clockwise: false)
            line(p(9, 8.6), p(9, 14.6))
        case .memory:
            s.move(to: p(3.6, 4.6))
            [p(14.4, 4.6), p(14.4, 11.4), p(9.2, 11.4), p(8, 13.2), p(3.6, 13.2)].forEach { s.addLine(to: $0) }
            s.closeSubpath()
            f.addEllipse(in: CGRect(x: 8.1, y: 7.1, width: 1.8, height: 1.8))
        case .replay:
            s.move(to: p(9 + 5 * cos(rad(80)), 9 + 5 * sin(rad(80))))
            s.addArc(center: p(9, 9), radius: 5, startAngle: rad(80), endAngle: rad(380), clockwise: false)
            line(p(5.9, 15.0), p(9.9, 14.0), p(8.0, 10.6))
        case .signIn:
            line(p(10.4, 3.8), p(14.2, 3.8), p(14.2, 14.2), p(10.4, 14.2))
            line(p(3.6, 9), p(11, 9))
            line(p(8.2, 11.8), p(11, 9), p(8.2, 6.2))
        case .signOut:
            line(p(7.6, 3.8), p(3.8, 3.8), p(3.8, 14.2), p(7.6, 14.2))
            line(p(7, 9), p(14.4, 9))
            line(p(11.6, 11.8), p(14.4, 9), p(11.6, 6.2))
        case .quit:
            let moon = CGPath(ellipseIn: CGRect(x: 3.4, y: 3.4, width: 11.2, height: 11.2), transform: nil)
            f.addPath(moon.subtracting(CGPath(ellipseIn: CGRect(x: 6.6, y: 6.2, width: 9.4, height: 9.4), transform: nil)))
        }
        return (s, f)
    }
}

@MainActor
final class MenuAnimator {
    private var entries: [(item: NSMenuItem, glyph: MenuGlyph, order: Int)] = []
    private var timer: Timer?
    private var opened = Date()

    func reset() {
        entries.removeAll()
        stop()
    }

    func attach(_ glyph: MenuGlyph, to item: NSMenuItem) {
        entries.append((item, glyph, entries.count))
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        item.image = Self.render(glyph, intro: 1, time: 0)
    }

    func start() {
        opened = Date()
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        tick(intro: !calm)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(intro: !calm) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick(intro: Bool) {
        let elapsed = Date().timeIntervalSince(opened)
        let introDone = !intro || elapsed > 0.5 + Double(entries.count) * 0.03
        for entry in entries {
            let progress = intro ? (elapsed - Double(entry.order) * 0.03) / 0.5 : 1
            guard progress < 1.05 || entry.glyph.isLive else { continue }
            entry.item.image = Self.render(entry.glyph, intro: min(1, max(0, progress)), time: elapsed)
        }
        if introDone && !entries.contains(where: { $0.glyph.isLive }) { stop() }
    }

    static func render(_ glyph: MenuGlyph, intro: Double, time: Double) -> NSImage {
        let pop = intro <= 0 ? 0 : 1 + 2.4 * pow(intro - 1, 3) + 1.4 * pow(intro - 1, 2)
        let draw = min(1, max(0, (intro - 0.25) / 0.75))
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.saveGState()
            cg.setAlpha(CGFloat(min(1, intro * 2.2)))
            cg.translateBy(x: 9, y: 9)
            cg.scaleBy(x: CGFloat(pop), y: CGFloat(pop))
            cg.translateBy(x: -9, y: -9)

            let tile = CGPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: 17, height: 17), cornerWidth: 5, cornerHeight: 5, transform: nil)
            let tint = glyph.tint
            let breathe = glyph.isLive ? 0.06 * sin(time * 2.4) : 0
            let top = tint.blended(withFraction: 0.28 + breathe, of: .white) ?? tint
            let bottom = tint.blended(withFraction: 0.18, of: .black) ?? tint
            cg.saveGState()
            cg.addPath(tile)
            cg.clip()
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 9, y: 18), end: CGPoint(x: 9, y: 0), options: [])
            }
            if let shine = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                      locations: [0, 1]) {
                cg.drawRadialGradient(shine, startCenter: CGPoint(x: 5, y: 16), startRadius: 0, endCenter: CGPoint(x: 5, y: 16), endRadius: 11, options: [])
            }
            cg.restoreGState()
            cg.addPath(tile)
            cg.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
            cg.setLineWidth(0.6)
            cg.strokePath()

            let (stroke, fill) = glyph.paths(time: time)
            cg.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 1, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            cg.setStrokeColor(NSColor.white.cgColor)
            cg.setFillColor(NSColor.white.withAlphaComponent(CGFloat(draw)).cgColor)
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            if draw < 1 {
                let length = longestSubpath(stroke)
                cg.setLineDash(phase: 0, lengths: [max(0.01, length * CGFloat(draw)), length + 1])
            }
            if draw > 0 {
                cg.addPath(stroke)
                cg.strokePath()
            }
            cg.addPath(fill)
            cg.fillPath(using: .evenOdd)
            cg.restoreGState()
            return true
        }
        return image
    }

    private static func longestSubpath(_ path: CGPath) -> CGFloat {
        var longest: CGFloat = 0, current: CGFloat = 0
        var last = CGPoint.zero, start = CGPoint.zero
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                longest = max(longest, current)
                current = 0
                last = e.points[0]
                start = last
            case .addLineToPoint:
                current += distance(last, e.points[0])
                last = e.points[0]
            case .addQuadCurveToPoint:
                current += (distance(last, e.points[0]) + distance(e.points[0], e.points[1]) + distance(last, e.points[1])) / 2
                last = e.points[1]
            case .addCurveToPoint:
                let polygon = distance(last, e.points[0]) + distance(e.points[0], e.points[1]) + distance(e.points[1], e.points[2])
                current += (polygon + distance(last, e.points[2])) / 2
                last = e.points[2]
            case .closeSubpath:
                current += distance(last, start)
                last = start
            @unknown default:
                break
            }
        }
        return max(longest, current)
    }
}
