import AppKit
import FridayUI

@MainActor
final class Lasso {
    static let shared = Lasso()
    var invisible = false

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var monitors: [Any] = []
    private var path: [CGPoint] = []
    private var trail: (window: NSPanel, line: CAShapeLayer)?
    private var edge: CAShapeLayer?
    private var recent: (path: [CGPoint], frame: CGRect, displayID: CGDirectDisplayID, at: Date)?
    private static let recentTTL: TimeInterval = 15

    func begin() {
        _ = end()
        clear()
        recent = nil
        guard let point = CGEvent(source: nil)?.location else { return }
        open(at: point)
        if !startTap() { startMonitors() }
    }

    private func startTap() -> Bool {
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let lasso = Unmanaged<Lasso>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated {
                    if let tap = lasso.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                }
                return Unmanaged.passUnretained(event)
            }
            let location = event.location
            MainActor.assumeIsolated { lasso.add(location) }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        tapSource = source
        return true
    }

    private func startMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let record: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let point = CGEvent(source: nil)?.location else { return }
                self?.add(point)
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: record) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { record($0); return $0 }) { monitors.append(local) }
    }

    private func stopMonitoring() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    func open(at point: CGPoint) {
        guard let screen = Self.screen(at: point) else { return }
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        let eye = EyeColor.current.rgb, ink = CGColor(red: eye.red, green: eye.green, blue: eye.blue, alpha: 1)
        let line = CAShapeLayer(), edge = CAShapeLayer()
        for (layer, colour, width) in [(edge, CGColor(red: 0.03, green: 0.05, blue: 0.12, alpha: 0.4), 8.0), (line, ink, 4.5)] {
            layer.strokeColor = colour
            layer.fillColor = nil
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.actions = ["path": NSNull()]
        }
        line.shadowColor = ink
        line.shadowOpacity = 0.65
        line.shadowRadius = 12
        line.shadowOffset = .zero
        let content = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        content.wantsLayer = true
        panel.contentView = content
        content.layer?.addSublayer(edge)
        content.layer?.addSublayer(line)
        self.edge = edge
        panel.alphaValue = invisible ? 0 : 1
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        trail = (panel, line)
        path = [point]
    }

    func add(_ point: CGPoint) {
        guard trail != nil, path.last.map({ hypot($0.x - point.x, $0.y - point.y) >= 2 }) ?? true else { return }
        path.append(point)
        stroke()
    }

    func end() -> [CGPoint]? {
        stopMonitoring()
        let drawn = path
        path = []
        guard Self.hasStroke(drawn), let window = trail?.window else {
            clear()
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.trail?.window === window else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; window.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if self.trail?.window === window { self.clear() } }
            }
        }
        return drawn
    }

    func remember(path: [CGPoint], frame: CGRect, displayID: CGDirectDisplayID) {
        recent = (path, frame, displayID, Date())
    }

    func clearRecent() {
        recent = nil
    }

    func markIfRecent(_ image: CGImage, displayID: CGDirectDisplayID, quality: Double) -> Data? {
        guard let recent, recent.displayID == displayID, Date().timeIntervalSince(recent.at) <= Self.recentTTL else { return nil }
        return Self.mark(image, path: recent.path, frame: recent.frame, quality: quality)
    }

    func clear() {
        stopMonitoring()
        trail?.window.close()
        trail = nil
        edge = nil
    }

    private func stroke() {
        guard let trail, path.count > 1 else { return }
        let frame = trail.window.frame, top = NSScreen.screens.first?.frame.height ?? frame.height
        let points = path.map { CGPoint(x: $0.x - frame.minX, y: top - $0.y - frame.minY) }
        let line = Self.smoothPath(points)
        trail.line.path = line
        edge?.path = line
    }

    private static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let line = CGMutablePath()
        guard let first = points.first else { return line }
        line.move(to: first)
        if points.count == 2 {
            line.addLine(to: points[1])
            return line
        }
        for (from, to) in zip(points.dropFirst(), points.dropFirst(2)) {
            line.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
        }
        if let last = points.last { line.addLine(to: last) }
        return line
    }

    static func screen(at point: CGPoint) -> NSScreen? {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id && count > 0 }
            ?? NSScreen.screens.first
    }

    static func hasStroke(_ path: [CGPoint]) -> Bool {
        guard path.count >= 4 else { return false }
        let length = zip(path, path.dropFirst()).reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        return length >= 40
    }

    static func mark(_ jpeg: Data, path: [CGPoint], frame: CGRect, quality: Double = 0.8) -> Data? {
        guard let image = NSBitmapImageRep(data: jpeg)?.cgImage else { return nil }
        return mark(image, path: path, frame: frame, quality: quality)
    }

    static func mark(_ image: CGImage, path: [CGPoint], frame: CGRect, quality: Double = 0.8) -> Data? {
        guard path.count > 1, frame.width > 0, frame.height > 0,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let width = Double(image.width), height = Double(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let points = path.map { CGPoint(x: ($0.x - frame.minX) / frame.width * width, y: height - ($0.y - frame.minY) / frame.height * height) }
        let strokePath = smoothPath(points)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(strokePath)
        context.setStrokeColor(red: 0.03, green: 0.05, blue: 0.12, alpha: 0.85)
        context.setLineWidth(max(10, width / 140))
        context.strokePath()
        context.addPath(strokePath)
        context.setStrokeColor(red: 0.15, green: 0.65, blue: 1.0, alpha: 1)
        context.setLineWidth(max(5, width / 230))
        context.strokePath()
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: quality]) }
    }

    private func picture() -> NSBitmapImageRep? {
        guard let trail, let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(trail.window.frame.width), pixelsHigh: Int(trail.window.frame.height),
                                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                        bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: picture)?.cgContext else { return nil }
        trail.line.render(in: context)
        return picture
    }

    static func selftest(shot: String? = nil) -> Bool {
        let loop = (0...40).map { step -> CGPoint in
            let angle = Double(step) / 40 * 2 * .pi
            return CGPoint(x: 600 + 150 * cos(angle), y: 400 + 100 * sin(angle))
        }
        let line = (0...20).map { CGPoint(x: 200 + Double($0) * 10, y: 300) }
        let jitter = (0...4).map { CGPoint(x: 500 + Double($0) * 2, y: 500 + Double($0 % 2) * 2) }
        let openArc = (0...20).map { step -> CGPoint in
            let angle = Double(step) / 20 * .pi
            return CGPoint(x: 600 + 150 * cos(angle), y: 400 + 100 * sin(angle))
        }
        let blank = NSImage(size: NSSize(width: 1280, height: 800), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        guard let tiff = blank.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]),
              let marked = mark(jpeg, path: openArc, frame: CGRect(x: 0, y: 0, width: 1280, height: 800)),
              let result = NSBitmapImageRep(data: marked) else { return false }
        let scale = Double(result.pixelsWide) / 1280
        let onArc = result.colorAt(x: Int(600 * scale), y: Int(500 * scale))
        let chordMid = result.colorAt(x: Int(600 * scale), y: Int(400 * scale))
        let blue = (onArc?.blueComponent ?? 0) > 0.8 && (onArc?.redComponent ?? 1) < 0.5
        let openNotClosed = (chordMid?.redComponent ?? 0) > 0.9 && (chordMid?.greenComponent ?? 0) > 0.9 && (chordMid?.blueComponent ?? 0) > 0.9

        var screens: [String] = []
        var placed = true, live = true, kept = true, openOverlay = true, dropped = true
        for display in Screen.displays() {
            let origin = display.frame.origin
            let global = { (points: [CGPoint]) in points.map { CGPoint(x: origin.x + $0.x, y: origin.y + $0.y) } }
            shared.clear()
            shared.open(at: global(openArc)[0])
            global(openArc).dropFirst().forEach(shared.add)
            let top = NSScreen.screens.first?.frame.height ?? 0
            let expected = CGRect(x: display.frame.minX, y: top - display.frame.maxY, width: display.frame.width, height: display.frame.height)
            let onScreen = shared.trail?.window.frame == expected && shared.trail?.window.isVisible == true
                && shared.trail?.window.ignoresMouseEvents == true && shared.trail?.window.hidesOnDeactivate == false
            let drawing = shared.picture()
            let drawn = (drawing?.colorAt(x: 600, y: 500)?.alphaComponent ?? 0) > 0.8 && (drawing?.colorAt(x: 600, y: 400)?.alphaComponent ?? 1) < 0.1
            if let shot, display.number == 1, let png = drawing?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: shot)) }
            let stays = shared.end() != nil && shared.trail?.window.frame == expected && shared.trail?.window.isVisible == true
            let afterEnd = shared.picture()
            let stillOpen = (afterEnd?.colorAt(x: 600, y: 400)?.alphaComponent ?? 1) < 0.1
            shared.clear()
            shared.open(at: global(jitter)[0])
            global(jitter).dropFirst().forEach(shared.add)
            let gone = shared.end() == nil && shared.trail == nil
            placed = placed && onScreen; live = live && drawn; kept = kept && stays; openOverlay = openOverlay && stillOpen; dropped = dropped && gone
            screens.append("\(display.summary): window on it \(onScreen), trail drawn \(drawn), open arc stays after release \(stays), no closing line \(stillOpen), tiny jitter removed \(gone)")
        }
        shared.begin()
        let listening = shared.tap != nil || !shared.monitors.isEmpty
        let tapActive = shared.tap != nil
        _ = shared.end()
        let cleaned = shared.tap == nil && shared.monitors.isEmpty
        shared.clear()
        print("lasso: loop \(hasStroke(loop)) line \(hasStroke(line)) open arc \(hasStroke(openArc)) jitter \(hasStroke(jitter)); stroke blue \(blue), no auto-close line \(openNotClosed); listening \(listening) (tap \(tapActive)), cleaned \(cleaned)")
        screens.forEach { print("lasso: \($0)") }
        return hasStroke(loop) && hasStroke(line) && hasStroke(openArc) && !hasStroke(jitter)
            && blue && openNotClosed && !screens.isEmpty && placed && live && kept && openOverlay && dropped && listening && cleaned
    }
}
