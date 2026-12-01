import AppKit
import XCTest
@testable import FridayUI

@MainActor
final class InkOverlayTests: XCTestCase {
    private var overlay: InkOverlay!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        overlay = InkOverlay()
        overlay.dismissFadeDuration = 0
    }

    override func tearDown() {
        overlay?.clear()
        overlay = nil
        super.tearDown()
    }

    func testShouldDismissOnUserClicksAndActiveScrolls() {
        XCTAssertTrue(InkOverlay.shouldDismiss(type: .leftMouseDown, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertTrue(InkOverlay.shouldDismiss(type: .rightMouseDown, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertTrue(InkOverlay.shouldDismiss(type: .otherMouseDown, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertTrue(InkOverlay.shouldDismiss(type: .scrollWheel, ownProcess: false, momentum: false, deltaX: 0, deltaY: -4))
        XCTAssertTrue(InkOverlay.shouldDismiss(type: .scrollWheel, ownProcess: false, momentum: false, deltaX: 3, deltaY: 0))
    }

    func testShouldIgnoreMomentumZeroDeltaOwnProcessAndOtherEvents() {
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .scrollWheel, ownProcess: false, momentum: true, deltaX: 0, deltaY: -12))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .scrollWheel, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .leftMouseDown, ownProcess: true, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .rightMouseDown, ownProcess: true, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .scrollWheel, ownProcess: true, momentum: false, deltaX: 0, deltaY: -8))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .mouseMoved, ownProcess: false, momentum: false, deltaX: 5, deltaY: 5))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .leftMouseUp, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
        XCTAssertFalse(InkOverlay.shouldDismiss(type: .keyDown, ownProcess: false, momentum: false, deltaX: 0, deltaY: 0))
    }

    private func mouseEvent(_ type: CGEventType, pid: Int64) throws -> NSEvent {
        let button: CGMouseButton = type == .rightMouseDown ? .right : .left
        let cg = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 100, y: 100), mouseButton: button))
        cg.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testOverlayDismissesOnClickAndScrollAndIgnoresOwnProcess() throws {
        guard InkEngine.available, let screen = NSScreen.screens.first else {
            throw XCTSkip("InkEngine or display unavailable")
        }

        var dismissCount = 0
        overlay.dismissed = { dismissCount += 1 }

        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.isMonitoringInput)

        overlay.handleInput(try mouseEvent(.leftMouseDown, pid: Int64(getpid())))
        XCTAssertEqual(dismissCount, 0)
        XCTAssertTrue(overlay.isActive)

        overlay.handleInput(try mouseEvent(.leftMouseDown, pid: 0))
        XCTAssertEqual(dismissCount, 1)
        XCTAssertFalse(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)

        XCTAssertTrue(overlay.begin(on: screen))
        overlay.handleInput(try mouseEvent(.mouseMoved, pid: 0))
        XCTAssertTrue(overlay.isActive)
        XCTAssertEqual(dismissCount, 1)

        overlay.handleInput(try mouseEvent(.rightMouseDown, pid: 0))
        XCTAssertEqual(dismissCount, 2)
        XCTAssertFalse(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)

        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.isMonitoringInput)

        let ownScrollCG = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -10, wheel2: 0, wheel3: 0))
        ownScrollCG.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
        let ownScroll = try XCTUnwrap(NSEvent(cgEvent: ownScrollCG))
        overlay.handleInput(ownScroll)

        XCTAssertEqual(dismissCount, 2)
        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.isMonitoringInput)

        let userScrollCG = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -10, wheel2: 0, wheel3: 0))
        userScrollCG.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        let userScroll = try XCTUnwrap(NSEvent(cgEvent: userScrollCG))
        overlay.handleInput(userScroll)

        XCTAssertEqual(dismissCount, 3)
        XCTAssertFalse(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)
    }

    func testInvisibleAndDisabledOverlaysDoNotMonitorInputAndClearDoesNotFireDismissed() throws {
        guard InkEngine.available, let screen = NSScreen.screens.first else {
            throw XCTSkip("InkEngine or display unavailable")
        }

        var dismissCount = 0
        overlay.dismissed = { dismissCount += 1 }

        overlay.invisible = true
        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)
        overlay.clear()
        XCTAssertFalse(overlay.isActive)
        XCTAssertEqual(dismissCount, 0)

        overlay.invisible = false
        overlay.dismissOnInput = false
        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)
        overlay.clear()
        XCTAssertFalse(overlay.isActive)
        XCTAssertEqual(dismissCount, 0)
    }

    func testFadeOutHidesPanelAndReopeningCancelsStaleClear() throws {
        guard InkEngine.available, let screen = NSScreen.screens.first else {
            throw XCTSkip("InkEngine or display unavailable")
        }

        overlay.dismissFadeDuration = 0.05
        let firstFade = expectation(description: "first fade completed")
        overlay.fadeCompleted = { firstFade.fulfill() }

        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isPanelVisible)
        overlay.dismiss()
        wait(for: [firstFade], timeout: 2)
        XCTAssertFalse(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)
        XCTAssertFalse(overlay.isPanelVisible)

        let staleFade = expectation(description: "stale fade completed")
        overlay.fadeCompleted = { staleFade.fulfill() }

        XCTAssertTrue(overlay.begin(on: screen))
        overlay.dismiss()
        XCTAssertFalse(overlay.isActive)
        XCTAssertFalse(overlay.isMonitoringInput)

        XCTAssertTrue(overlay.begin(on: screen))
        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.isMonitoringInput)
        XCTAssertTrue(overlay.isPanelVisible)

        wait(for: [staleFade], timeout: 2)

        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.isMonitoringInput)
        XCTAssertTrue(overlay.isPanelVisible)
    }

    func testManimOverlayDismissesOnClickAndScrollAndCancelsStaleFade() throws {
        guard let screen = NSScreen.screens.first else {
            throw XCTSkip("Display unavailable")
        }
        let dummy = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-overlay-test-\(UUID().uuidString).mov")
        FileManager.default.createFile(atPath: dummy.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: dummy) }

        let manim = ManimOverlay()
        manim.dismissFadeDuration = 0
        defer { manim.clear() }

        var dismissCount = 0
        manim.dismissed = { dismissCount += 1 }

        XCTAssertTrue(manim.play(url: dummy, on: screen, holdAfterFinish: -1))
        XCTAssertTrue(manim.isShowing)
        XCTAssertTrue(manim.isMonitoringInput)

        manim.handleInput(try mouseEvent(.leftMouseDown, pid: Int64(getpid())))
        XCTAssertEqual(dismissCount, 0)
        XCTAssertTrue(manim.isShowing)

        manim.handleInput(try mouseEvent(.leftMouseDown, pid: 0))
        XCTAssertEqual(dismissCount, 1)
        XCTAssertFalse(manim.isShowing)
        XCTAssertFalse(manim.isMonitoringInput)

        XCTAssertTrue(manim.play(url: dummy, on: screen, holdAfterFinish: -1))
        let userScrollCG = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -10, wheel2: 0, wheel3: 0))
        userScrollCG.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        manim.handleInput(try XCTUnwrap(NSEvent(cgEvent: userScrollCG)))
        XCTAssertEqual(dismissCount, 2)
        XCTAssertFalse(manim.isShowing)

        manim.invisible = true
        XCTAssertTrue(manim.play(url: dummy, on: screen, holdAfterFinish: -1))
        XCTAssertFalse(manim.isMonitoringInput)
        manim.clear()
        XCTAssertEqual(dismissCount, 2)

        manim.invisible = false
        manim.dismissFadeDuration = 0.05
        let staleFade = expectation(description: "manim stale fade completed")
        manim.fadeCompleted = { staleFade.fulfill() }

        XCTAssertTrue(manim.play(url: dummy, on: screen, holdAfterFinish: -1))
        manim.dismiss()
        XCTAssertFalse(manim.isShowing)
        XCTAssertTrue(manim.play(url: dummy, on: screen, holdAfterFinish: -1))
        wait(for: [staleFade], timeout: 2)
        XCTAssertTrue(manim.isShowing)
        XCTAssertTrue(manim.isMonitoringInput)
        XCTAssertTrue(manim.isPanelVisible)
    }
}
