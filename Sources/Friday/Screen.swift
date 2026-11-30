import AppKit
import IOKit.pwr_mgt
import ScreenCaptureKit

enum Screen {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static var displayKeptAwake: Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
              let assertions = status?.takeRetainedValue() as? [String: NSNumber] else { return false }
        return (assertions[kIOPMAssertionTypePreventUserIdleDisplaySleep]?.intValue ?? 0) > 0
    }

    static func fullScreenVideo(on screen: NSScreen) -> Bool {
        guard displayKeptAwake, let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON]
        else { return false }
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY
        return windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == front.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return rect.minX <= screen.frame.minX && rect.maxX >= screen.frame.maxX
                && rect.minY <= top + screen.safeAreaInsets.top && rect.maxY >= top + screen.frame.height
        }
    }

    static func capture(maxWidth: Double = 1440, quality: Double = 0.6) async throws -> Data {
        if let file = ProcessInfo.processInfo.environment["FRIDAY_SCREEN"], let picture = try? Data(contentsOf: URL(fileURLWithPath: file)) { return picture }
        guard hasPermission else { throw FridayError("Screen Recording is not granted") }
        return try await queue.next { try await withDeadline(seconds: 6) { try await grab(maxWidth: maxWidth, quality: quality) } }
    }

    static func settle() async {
        guard hasPermission else {
            try? await Task.sleep(nanoseconds: 350_000_000)
            return
        }
        let started = Date()
        var previous: [UInt8]?
        try? await Task.sleep(nanoseconds: 150_000_000)
        while Date().timeIntervalSince(started) < 1.2 {
            guard let pixels = try? await queue.next({ try await withDeadline(seconds: 2) { try await thumbnail() } }) else { return }
            if let previous, changed(previous, pixels) < 0.002 { return }
            previous = pixels
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private static func changed(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return Double(zip(a, b).count { abs(Int($0) - Int($1)) > 24 }) / Double(a.count)
    }

    private static func thumbnail() async throws -> [UInt8] {
        let image = try await shot(maxWidth: 240, cursor: false)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw FridayError("Could not read the screen thumbnail") }
        return pixels
    }

    private static let queue = SerialQueue()
    private static let lock = NSLock()
    private static var pinned: (display: CGDirectDisplayID, pointerDisplay: CGDirectDisplayID)?

    struct Display {
        let id: CGDirectDisplayID
        let number: Int
        let frame: CGRect
        let summary: String
    }

    static func displays() -> [Display] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let sorted = ids.prefix(Int(count)).sorted { CGDisplayBounds($0).minX < CGDisplayBounds($1).minX }
        let mainID = CGMainDisplayID()
        let main = CGDisplayBounds(mainID)
        return sorted.enumerated().map { index, id in
            let frame = CGDisplayBounds(id)
            let dx = frame.midX - main.midX
            let dy = frame.midY - main.midY
            let place: String
            if id == mainID {
                place = "main"
            } else if abs(dx) >= abs(dy) {
                place = dx < 0 ? "left of the main one" : "right of the main one"
            } else {
                place = dy < 0 ? "above the main one" : "below the main one"
            }
            let kind = CGDisplayIsBuiltin(id) != 0 ? "built-in" : "external"
            return Display(id: id, number: index + 1, frame: frame, summary: "screen \(index + 1): \(kind), \(place)")
        }
    }

    static func number(of point: CGPoint) -> Int? {
        displays().first { $0.frame.contains(point) }?.number
    }

    static var shownNumber: Int {
        let id = shownDisplay()
        return displays().first { $0.id == id }?.number ?? 1
    }

    static func show(_ number: Int) -> JSON {
        let list = displays()
        lock.lock()
        defer { lock.unlock() }
        if number == 0 {
            pinned = nil
            Computer.shared.setCaptureFrame(CGDisplayBounds(pointerDisplay()))
            return ["ok": true, "showing": "the screen with the pointer"]
        }
        guard let display = list.first(where: { $0.number == number }) else {
            return ["error": "There is no screen \(number); screens: \(list.map(\.summary).joined(separator: "; "))"]
        }
        pinned = (display.id, pointerDisplay())
        Computer.shared.setCaptureFrame(display.frame)
        return ["ok": true, "showing": display.summary, "note": "The next screen image shows it. It switches back to following the pointer when the pointer moves to another screen."]
    }

    private static func pointerDisplay() -> CGDirectDisplayID {
        let point = CGEvent(source: nil)?.location ?? .zero
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }

    private static func shownDisplay() -> CGDirectDisplayID {
        let pointer = pointerDisplay()
        lock.lock()
        defer { lock.unlock() }
        guard let pin = pinned else { return pointer }
        if pin.pointerDisplay == pointer { return pin.display }
        pinned = nil
        return pointer
    }

    private static func grab(maxWidth: Double, quality: Double) async throws -> Data {
        let image = try await shot(maxWidth: maxWidth, cursor: true)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            throw FridayError("Could not encode the screen capture")
        }
        return jpeg
    }

    private static func shot(maxWidth: Double, cursor: Bool) async throws -> CGImage {
        let shown = shownDisplay()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == shown }) ?? content.displays.first else {
            throw FridayError("No display available for capture")
        }
        let own = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let scale = min(1, maxWidth / Double(display.width))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(Double(display.width) * scale)
        configuration.height = Int(Double(display.height) * scale)
        configuration.showsCursor = cursor
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        if shownDisplay() == display.displayID { Computer.shared.setCaptureFrame(display.frame) }
        return image
    }
}

actor SerialQueue {
    private var tail: Task<Void, Never>?

    func next<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let previous = tail
        let current = Task { () throws -> Value in
            await previous?.value
            return try await work()
        }
        tail = Task { _ = try? await current.value }
        return try await current.value
    }
}

func withDeadline<Value: Sendable>(seconds: Double, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let once = Once()
    return try await withCheckedThrowingContinuation { continuation in
        Task {
            do {
                let value = try await work()
                if once.claim() { continuation.resume(returning: value) }
            } catch {
                if once.claim() { continuation.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if once.claim() { continuation.resume(throwing: FridayError("Timed out after \(Int(seconds)) seconds")) }
        }
    }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
