import AppKit
import FridayUI

@MainActor
final class Lasso {
    static let shared = Lasso()

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var monitors: [Any] = []
    private var path: [CGPoint] = []
    private var trail: (window: NSPanel, line: CAShapeLayer)?
    private var edge: CAShapeLayer?

    func begin() {
        _ = end()
        clear()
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
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        trail = (panel, line)
        path = [point]
    }

    func add(_ point: CGPoint) {
        guard trail != nil, path.last.map({ hypot($0.x - point.x, $0.y - point.y) >= 2 }) ?? true else { return }
        path.append(point)
        stroke(closed: false)
    }

    func end() -> [CGPoint]? {
        stopMonitoring()
        let drawn = path
        path = []
        guard Self.isLoop(drawn), let window = trail?.window else {
            clear()
            return nil
        }
        path = drawn
        stroke(closed: true)
        path = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.trail?.window === window else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; window.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if self.trail?.window === window { self.clear() } }
            }
        }
        return drawn
    }

    func clear() {
        stopMonitoring()
        trail?.window.close()
        trail = nil
        edge = nil
    }

    private func stroke(closed: Bool) {
        guard let trail, path.count > 1 else { return }
        let frame = trail.window.frame, top = NSScreen.screens.first?.frame.height ?? frame.height
        let points = path.map { CGPoint(x: $0.x - frame.minX, y: top - $0.y - frame.minY) }
        let line = CGMutablePath()
        line.move(to: points[0])
        for (from, to) in zip(points.dropFirst(), points.dropFirst(2)) {
            line.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
        }
        line.addLine(to: points[points.count - 1])
        if closed { line.closeSubpath() }
        trail.line.path = line
        edge?.path = line
    }

    static func screen(at point: CGPoint) -> NSScreen? {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id && count > 0 }
            ?? NSScreen.screens.first
    }

    static func isLoop(_ path: [CGPoint]) -> Bool {
        guard path.count >= 12, let first = path.first, let last = path.last else { return false }
        let box = bounds(path)
        let length = zip(path, path.dropFirst()).reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        return box.width >= 60 && box.height >= 60 && length >= 2.4 * max(box.width, box.height)
            && hypot(last.x - first.x, last.y - first.y) <= 0.45 * hypot(box.width, box.height)
    }

    static func bounds(_ path: [CGPoint]) -> CGRect {
        let xs = path.map(\.x), ys = path.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    static func mark(_ jpeg: Data, path: [CGPoint], frame: CGRect) -> Data? {
        guard let image = NSBitmapImageRep(data: jpeg)?.cgImage, frame.width > 0, frame.height > 0,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let width = Double(image.width), height = Double(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let points = path.map { CGPoint(x: ($0.x - frame.minX) / frame.width * width, y: height - ($0.y - frame.minY) / frame.height * height) }
        context.setStrokeColor(red: 0.2, green: 0.5, blue: 1, alpha: 1)
        context.setLineWidth(max(4, width / 220))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: points)
        context.closePath()
        context.strokePath()
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }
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
        let line = (0...40).map { CGPoint(x: 200 + Double($0) * 10, y: 300) }
        let wiggle = (0...40).map { CGPoint(x: 500 + Double($0 % 5) * 4, y: 500 + Double($0 % 3) * 4) }
        let open = Array(loop.prefix(22))
        let blank = NSImage(size: NSSize(width: 1280, height: 800), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        guard let tiff = blank.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]),
              let marked = mark(jpeg, path: loop, frame: CGRect(x: 0, y: 0, width: 1280, height: 800)),
              let result = NSBitmapImageRep(data: marked) else { return false }
        let scale = Double(result.pixelsWide) / 1280
        let onLoop = result.colorAt(x: Int(750 * scale), y: Int(400 * scale)), inside = result.colorAt(x: Int(600 * scale), y: Int(400 * scale))
        let blue = (onLoop?.blueComponent ?? 0) > 0.8 && (onLoop?.redComponent ?? 1) < 0.5
        let white = (inside?.redComponent ?? 0) > 0.9

        var screens: [String] = []
        var placed = true, live = true, kept = true, dropped = true
        for display in Screen.displays() {
            let origin = display.frame.origin
            let global = { (points: [CGPoint]) in points.map { CGPoint(x: origin.x + $0.x, y: origin.y + $0.y) } }
            shared.clear()
            shared.open(at: global(loop)[0])
            global(loop).dropFirst().forEach(shared.add)
            let top = NSScreen.screens.first?.frame.height ?? 0
            let expected = CGRect(x: display.frame.minX, y: top - display.frame.maxY, width: display.frame.width, height: display.frame.height)
            let onScreen = shared.trail?.window.frame == expected && shared.trail?.window.isVisible == true
                && shared.trail?.window.ignoresMouseEvents == true && shared.trail?.window.hidesOnDeactivate == false
            let drawing = shared.picture()
            let drawn = (drawing?.colorAt(x: 750, y: 400)?.alphaComponent ?? 0) > 0.8 && (drawing?.colorAt(x: 600, y: 400)?.alphaComponent ?? 1) < 0.1
            if let shot, display.number == 1, let png = drawing?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: shot)) }
            let stays = shared.end() != nil && shared.trail?.window.frame == expected && shared.trail?.window.isVisible == true
            shared.clear()
            shared.open(at: global(line)[0])
            global(line).dropFirst().forEach(shared.add)
            let gone = shared.end() == nil && shared.trail == nil
            placed = placed && onScreen; live = live && drawn; kept = kept && stays; dropped = dropped && gone
            screens.append("\(display.summary): window on it \(onScreen), trail drawn \(drawn), loop stays after release \(stays), plain line removed \(gone)")
        }
        shared.begin()
        let listening = shared.tap != nil || !shared.monitors.isEmpty
        let tapActive = shared.tap != nil
        _ = shared.end()
        let cleaned = shared.tap == nil && shared.monitors.isEmpty
        shared.clear()
        print("lasso: loop \(isLoop(loop)) line \(isLoop(line)) wiggle \(isLoop(wiggle)) open arc \(isLoop(open)); stroke blue \(blue), inside white \(white); listening \(listening) (tap \(tapActive)), cleaned \(cleaned)")
        screens.forEach { print("lasso: \($0)") }
        return isLoop(loop) && !isLoop(line) && !isLoop(wiggle) && !isLoop(open) && blue && white && !screens.isEmpty && placed && live && kept && dropped && listening && cleaned
    }
}
