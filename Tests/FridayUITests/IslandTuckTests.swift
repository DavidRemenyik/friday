import CoreGraphics
import SwiftUI
import XCTest
@testable import FridayUI

final class IslandTuckTests: XCTestCase {
    func testTuckInAnticipatesAndSettlesCrisply() {
        var physics = IslandTuckPhysics()
        physics.setTarget(hidden: true)

        let dt: CGFloat = 1.0 / 120.0
        var minValue: CGFloat = 0
        var settledAt: CGFloat?

        for step in 1...120 {
            let done = physics.step(dt: dt)
            minValue = min(minValue, physics.value)
            if done {
                settledAt = CGFloat(step) * dt
                break
            }
        }

        XCTAssertLessThan(minValue, -0.04, "tuck-in should breathe outward before pulling in")
        XCTAssertNotNil(settledAt, "tuck-in should settle cleanly")
        XCTAssertLessThan(settledAt ?? 99, 0.45)
        XCTAssertEqual(physics.value, 1.0, accuracy: 0.0001)
        XCTAssertEqual(physics.velocity, 0.0, accuracy: 0.0001)
    }

    func testPopOutOvershootsAndSettlesToRest() {
        var physics = IslandTuckPhysics(value: 1.0, velocity: 0, hiding: true)
        physics.setTarget(hidden: false)

        let dt: CGFloat = 1.0 / 120.0
        var minValue: CGFloat = 1.0
        var settledAt: CGFloat?

        for step in 1...180 {
            let done = physics.step(dt: dt)
            minValue = min(minValue, physics.value)
            if done {
                settledAt = CGFloat(step) * dt
                break
            }
        }

        XCTAssertLessThan(minValue, -0.10, "pop-out should overshoot past rest")
        XCTAssertGreaterThanOrEqual(minValue, -0.32, "pop-out overshoot should stay bounded")
        XCTAssertNotNil(settledAt, "pop-out should settle cleanly")
        XCTAssertLessThan(settledAt ?? 99, 0.85)
        XCTAssertEqual(physics.value, 0.0, accuracy: 0.0001)
        XCTAssertEqual(physics.velocity, 0.0, accuracy: 0.0001)
    }

    func testMidFlightReversalPreservesContinuousPosition() {
        var physics = IslandTuckPhysics()
        physics.setTarget(hidden: true)

        let dt: CGFloat = 1.0 / 120.0
        for _ in 0..<24 {
            _ = physics.step(dt: dt)
        }
        let midValue = physics.value
        let midVelocity = physics.velocity
        XCTAssertGreaterThan(midValue, 0.15)
        XCTAssertLessThan(midValue, 0.85)

        physics.setTarget(hidden: false)
        XCTAssertEqual(physics.value, midValue, accuracy: 0.0001)
        XCTAssertEqual(physics.velocity, midVelocity, accuracy: 0.0001)

        var settled = false
        for _ in 0..<180 {
            if physics.step(dt: dt) {
                settled = true
                break
            }
        }
        XCTAssertTrue(settled)
        XCTAssertEqual(physics.value, 0.0, accuracy: 0.0001)
    }

    func testPulseDipsIntoEdgeAndSpringsBackVisible() {
        var physics = IslandTuckPhysics()
        physics.startPulse()

        let dt: CGFloat = 1.0 / 120.0
        var maxDip: CGFloat = 0
        var minOvershoot: CGFloat = 1
        var sawReturnPhase = false
        var settledAt: CGFloat?

        for step in 1...180 {
            let done = physics.step(dt: dt)
            maxDip = max(maxDip, physics.value)
            if !physics.hiding { sawReturnPhase = true }
            if sawReturnPhase { minOvershoot = min(minOvershoot, physics.value) }
            if done {
                settledAt = CGFloat(step) * dt
                break
            }
        }

        XCTAssertGreaterThanOrEqual(maxDip, 0.80, "pulse should tuck cleanly into edge/notch")
        XCTAssertTrue(sawReturnPhase, "pulse should automatically flip to spring pop-out")
        XCTAssertLessThan(minOvershoot, -0.08, "pulse pop-out should overshoot elastically")
        XCTAssertNotNil(settledAt, "pulse should settle cleanly back to visible rest")
        XCTAssertLessThan(settledAt ?? 99, 1.0)
        XCTAssertFalse(physics.hiding)
        XCTAssertEqual(physics.value, 0.0, accuracy: 0.0001)
    }

    func testRenderRestIsIdentity() {
        let homeSize = CGSize(width: 36, height: 66)
        for edge in DropEdge.allCases {
            let render = IslandTuckRender.compute(
                tuck: 0,
                edge: edge,
                isHardwareNotch: edge == .notch,
                homeSize: edge == .notch ? CGSize(width: 273, height: 32) : homeSize,
                notchWidth: 185,
                earRadius: 10
            )
            XCTAssertEqual(render.dropSize, edge == .notch ? CGSize(width: 273, height: 32) : homeSize)
            XCTAssertEqual(render.earRadius, 10)
            XCTAssertEqual(render.offset, .zero)
            XCTAssertEqual(render.scaleX, 1)
            XCTAssertEqual(render.scaleY, 1)
            XCTAssertEqual(render.contentOpacity, 1)
        }
    }

    func testHardwareNotchCollapsesIntoPhysicalNotchAndOvershootsSymmetrically() {
        let home = CGRect(x: 600, y: 868, width: 273, height: 32)
        let anim = IslandTuckRender.animFrame(home: home, edge: .notch, isHardwareNotch: true)
        XCTAssertEqual(anim.midX, home.midX, accuracy: 0.01)
        XCTAssertEqual(anim.maxY, home.maxY, accuracy: 0.01)
        XCTAssertGreaterThan(anim.width, home.width)

        let tucked = IslandTuckRender.compute(
            tuck: 1.0,
            edge: .notch,
            isHardwareNotch: true,
            homeSize: home.size,
            notchWidth: 185,
            earRadius: 10
        )
        XCTAssertEqual(tucked.dropSize.width, 185, accuracy: 0.01)
        XCTAssertEqual(tucked.earRadius, 0, accuracy: 0.01)
        XCTAssertEqual(tucked.contentOpacity, 0, accuracy: 0.01)

        let overshoot = IslandTuckRender.compute(
            tuck: -0.16,
            edge: .notch,
            isHardwareNotch: true,
            homeSize: home.size,
            notchWidth: 185,
            earRadius: 10
        )
        XCTAssertGreaterThan(overshoot.dropSize.width, home.width)
        XCTAssertLessThanOrEqual(overshoot.dropSize.width, anim.width)
        XCTAssertEqual(overshoot.contentOpacity, 1)
    }

    func testEdgeAnimFramesStayFlushToBezel() {
        let leftHome = CGRect(x: 0, y: 400, width: 36, height: 66)
        let leftAnim = IslandTuckRender.animFrame(home: leftHome, edge: .left, isHardwareNotch: false)
        XCTAssertEqual(leftAnim.minX, leftHome.minX)
        XCTAssertGreaterThan(leftAnim.width, leftHome.width)

        let rightHome = CGRect(x: 1404, y: 400, width: 36, height: 66)
        let rightAnim = IslandTuckRender.animFrame(home: rightHome, edge: .right, isHardwareNotch: false)
        XCTAssertEqual(rightAnim.maxX, rightHome.maxX)
        XCTAssertGreaterThan(rightAnim.width, rightHome.width)

        let topHome = CGRect(x: 700, y: 864, width: 66, height: 36)
        let topAnim = IslandTuckRender.animFrame(home: topHome, edge: .top, isHardwareNotch: false)
        XCTAssertEqual(topAnim.maxY, topHome.maxY)
        XCTAssertGreaterThan(topAnim.height, topHome.height)

        let bottomHome = CGRect(x: 700, y: 60, width: 66, height: 36)
        let bottomAnim = IslandTuckRender.animFrame(home: bottomHome, edge: .bottom, isHardwareNotch: false)
        XCTAssertEqual(bottomAnim.minY, bottomHome.minY)
        XCTAssertGreaterThan(bottomAnim.height, bottomHome.height)
    }

    func testEdgeOvershootStretchesOutwardAndTuckSlidesIntoWall() {
        let homeSize = CGSize(width: 36, height: 66)
        let anim = IslandTuckRender.animFrame(home: CGRect(origin: .zero, size: homeSize), edge: .right, isHardwareNotch: false)

        let overshoot = IslandTuckRender.compute(
            tuck: -0.16,
            edge: .right,
            isHardwareNotch: false,
            homeSize: homeSize,
            earRadius: 10
        )
        XCTAssertGreaterThan(overshoot.dropSize.width, homeSize.width)
        XCTAssertLessThanOrEqual(overshoot.dropSize.width, anim.width)
        XCTAssertEqual(overshoot.offset, .zero)
        XCTAssertLessThan(overshoot.scaleY, 1.0)

        let tucked = IslandTuckRender.compute(
            tuck: 1.0,
            edge: .right,
            isHardwareNotch: false,
            homeSize: homeSize,
            earRadius: 10
        )
        XCTAssertGreaterThan(tucked.offset.width, homeSize.width)
        XCTAssertLessThan(tucked.scaleY, 1.0)
        XCTAssertEqual(tucked.contentOpacity, 0, accuracy: 0.01)
    }

    func testGazeGlancesIntoEdgeWhenHidingAndOutwardWhenEmerging() {
        let hideRight = IslandTuckRender.gazeVector(edge: .right, isHardwareNotch: false, hiding: true, tuck: 0.2)
        XCTAssertEqual(hideRight?.x, 1)

        let popRight = IslandTuckRender.gazeVector(edge: .right, isHardwareNotch: false, hiding: false, tuck: 0.4)
        XCTAssertLessThan(popRight?.x ?? 0, 0)

        let settledPop = IslandTuckRender.gazeVector(edge: .right, isHardwareNotch: false, hiding: false, tuck: -0.08)
        XCTAssertNil(settledPop)

        let hideNotch = IslandTuckRender.gazeVector(edge: .notch, isHardwareNotch: true, hiding: true, tuck: 0.2)
        XCTAssertEqual(hideNotch?.x, 1)
    }

    @MainActor
    func testAppStatePerScreenFullScreenMatching() {
        let state = AppState()
        XCTAssertFalse(state.isFullScreen(on: "display-1"))

        state.fullScreenScreenIDs = ["display-2"]
        XCTAssertFalse(state.isFullScreen(on: "display-1"))
        XCTAssertTrue(state.isFullScreen(on: "display-2"))

        state.fullScreenVideo = true
        XCTAssertTrue(state.isFullScreen(on: "display-1"))
    }

    func testPointerHoverGuardBlocksScreenSwitchAndPostFlightOpens() {
        var guardState = PointerHoverGuard()
        XCTAssertFalse(guardState.recordScreen("display-1", at: 10.0))
        XCTAssertTrue(guardState.allowsHoverOpen(pointerScreenID: "display-1", headScreenID: "display-1", at: 10.0))
        XCTAssertFalse(guardState.allowsHoverOpen(pointerScreenID: "display-2", headScreenID: "display-1", at: 10.0))

        XCTAssertTrue(guardState.recordScreen("display-2", at: 10.1))
        XCTAssertFalse(guardState.allowsHoverOpen(pointerScreenID: "display-2", headScreenID: "display-2", at: 10.2))
        XCTAssertTrue(guardState.allowsHoverOpen(pointerScreenID: "display-2", headScreenID: "display-2", at: 10.6))

        guardState.noteHeadArrived(at: 20.0)
        XCTAssertFalse(guardState.allowsHoverOpen(pointerScreenID: "display-2", headScreenID: "display-2", at: 20.3))
        XCTAssertTrue(guardState.allowsHoverOpen(pointerScreenID: "display-2", headScreenID: "display-2", at: 20.6))
    }

    func testHoverOpenedCardAutoClosesOnOtherScreenButClickedOrPinnedStaysOpen() {
        XCTAssertTrue(PointerHoverGuard.shouldAutoCloseHoverCard(
            isComposing: true,
            openedByHover: true,
            cardPinned: false,
            forcedCompose: false,
            pointerScreenID: "display-2",
            headScreenID: "display-1"
        ))
        XCTAssertFalse(PointerHoverGuard.shouldAutoCloseHoverCard(
            isComposing: true,
            openedByHover: true,
            cardPinned: false,
            forcedCompose: false,
            pointerScreenID: "display-1",
            headScreenID: "display-1"
        ))
        XCTAssertFalse(PointerHoverGuard.shouldAutoCloseHoverCard(
            isComposing: true,
            openedByHover: false,
            cardPinned: false,
            forcedCompose: false,
            pointerScreenID: "display-2",
            headScreenID: "display-1"
        ))
        XCTAssertFalse(PointerHoverGuard.shouldAutoCloseHoverCard(
            isComposing: true,
            openedByHover: true,
            cardPinned: true,
            forcedCompose: false,
            pointerScreenID: "display-2",
            headScreenID: "display-1"
        ))
    }
}
