import XCTest
@testable import FridayUI

@MainActor
final class MiniChatTests: XCTestCase {
    func testAdaptiveColumnWidthScalesWithOutputLength() {
        let shortFin = IslandPromptItem(
            id: "s1",
            kind: .agentFinished,
            agent: "omo",
            preview: "Build 266 uploaded.",
            summary: "Build 266 uploaded to TestFlight."
        )
        let multiFin = IslandPromptItem(
            id: "s2",
            kind: .agentFinished,
            agent: "omo",
            preview: "Multiple updates",
            summary: "- Mac app fixed and relaunched with accurate idle detection.\n- Gateway push routes are live on Cloud Run.\n- iOS build 266 is uploaded to TestFlight with Push enabled.\n- Zero context bloat verified."
        )
        let compactQ = IslandPromptItem(
            id: "q1",
            kind: .agentQuestion,
            agent: "omo",
            preview: "Pick mode?",
            summary: "",
            questions: [
                PromptQuestion(id: "q1", header: "Mode", question: "Pick mode?", options: [PromptOption(label: "Fast"), PromptOption(label: "Safe")])
            ]
        )
        let longQ = IslandPromptItem(
            id: "q2",
            kind: .agentQuestion,
            agent: "omo",
            preview: "Long question",
            summary: "Detailed context",
            questions: [
                PromptQuestion(
                    id: "sync",
                    header: "Conflict Policy",
                    question: "How should we handle conflicting offline edits across Mac and iPhone when both devices reconnect after working independently for several hours?",
                    options: [
                        PromptOption(label: "Merge by UUID", description: "Preserves every turn chronologically and deduplicates cleanly across both devices."),
                        PromptOption(label: "Fork branch", description: "Creates a sibling thread for offline edits."),
                        PromptOption(label: "Last writer wins", description: "Saves backup snapshot first."),
                        PromptOption(label: "Ask each time", description: "Prompts user per conflict.")
                    ]
                )
            ]
        )

        let shortW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: shortFin, isHardwareNotch: false, notchWidth: 0, screenVisibleWidth: 1440)
        let multiW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: multiFin, isHardwareNotch: false, notchWidth: 0, screenVisibleWidth: 1440)
        let compactQW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: compactQ, isHardwareNotch: false, notchWidth: 0, screenVisibleWidth: 1440)
        let longQW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: longQ, isHardwareNotch: false, notchWidth: 0, screenVisibleWidth: 1440)

        XCTAssertLessThan(shortW, multiW)
        XCTAssertLessThan(compactQW, longQW)
        XCTAssertEqual(shortW, 316)
        XCTAssertEqual(multiW, 436)
        XCTAssertEqual(compactQW, 376)
        XCTAssertEqual(longQW, 456)

        let notchW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: shortFin, isHardwareNotch: true, notchWidth: 260, screenVisibleWidth: 1512)
        XCTAssertGreaterThanOrEqual(notchW, 260 + 84)

        let narrowW = MiniChatSizing.columnWidth(chat: [], nudge: "", prompt: longQ, isHardwareNotch: false, notchWidth: 0, screenVisibleWidth: 380)
        XCTAssertLessThanOrEqual(narrowW, 380 - 48)
    }

    func testAdaptiveHeightAvoidsDeadSpaceAndCapsAtScreenBudget() {
        let maxH = MiniChatSizing.maxStackHeight(isVerticalEdge: false, dropHeight: 88, screenVisibleHeight: 900)
        XCTAssertEqual(maxH, 580)
        XCTAssertEqual(MiniChatSizing.reservedStackHeight(measuredHeight: 0, maxStackHeight: maxH, hasContent: false), 0)
        XCTAssertEqual(MiniChatSizing.reservedStackHeight(measuredHeight: 92, maxStackHeight: maxH, hasContent: true), 92)
        XCTAssertEqual(MiniChatSizing.reservedStackHeight(measuredHeight: 900, maxStackHeight: maxH, hasContent: true), maxH)
    }

    func testHapticsPatternsAndOptionStepDeduplication() {
        var fired: [IslandHaptics.Kind] = []
        let original = IslandHaptics.performer
        defer { IslandHaptics.performer = original }
        IslandHaptics.performer = { fired.append($0) }

        XCTAssertEqual(IslandHaptics.Kind.notificationArrived.pattern, .generic)
        XCTAssertEqual(IslandHaptics.Kind.optionStepped.pattern, .alignment)
        XCTAssertEqual(IslandHaptics.Kind.optionSelected.pattern, .levelChange)

        IslandHaptics.play(.notificationArrived)
        var currentKey: String? = nil
        IslandHaptics.stepOption(currentKey: &currentKey, nextKey: "q1::A")
        IslandHaptics.stepOption(currentKey: &currentKey, nextKey: "q1::A")
        IslandHaptics.stepOption(currentKey: &currentKey, nextKey: "q1::B")
        IslandHaptics.stepOption(currentKey: &currentKey, nextKey: "q1::B")
        IslandHaptics.stepOption(currentKey: &currentKey, nextKey: "q1::A")
        IslandHaptics.play(.optionSelected)

        XCTAssertEqual(fired, [.notificationArrived, .optionStepped, .optionStepped, .optionSelected])
    }

    func testIslandModelPromptSubmissionAndModes() {
        let model = IslandModel(placement: DropPlacement(edge: .top), screen: .fallback)
        let q1 = PromptQuestion(
            id: "mode",
            header: "Mode",
            question: "Pick one?",
            options: [PromptOption(label: "Fast"), PromptOption(label: "Safe")],
            multiSelect: false
        )
        let q2 = PromptQuestion(
            id: "extras",
            header: "Extras",
            question: "Pick any?",
            options: [PromptOption(label: "Logs"), PromptOption(label: "Haptics")],
            multiSelect: true
        )
        let item = IslandPromptItem(
            id: "req-99",
            kind: .agentQuestion,
            agent: "omo",
            preview: "Pick one?",
            summary: "",
            questions: [q1, q2]
        )

        XCTAssertFalse(model.canSubmitPrompt(item))
        model.promptReplyMode = .askFriday
        XCTAssertTrue(model.canSubmitPrompt(item))

        model.promptReplyMode = .direct
        model.toggleOption("Fast", in: q1)
        model.toggleOption("Safe", in: q1)
        XCTAssertEqual(model.promptAnswers["mode"]?.selected, ["Safe"])

        model.toggleOption("Logs", in: q2)
        model.toggleOption("Haptics", in: q2)
        XCTAssertEqual(model.promptAnswers["extras"]?.selected, ["Logs", "Haptics"])
        model.promptNoteDraft = "  ship it  "

        let submission = model.buildPromptSubmission(for: item)
        XCTAssertEqual(submission.itemID, "req-99")
        XCTAssertEqual(submission.mode, .direct)
        XCTAssertEqual(submission.answers["mode"]?.selected, ["Safe"])
        XCTAssertEqual(submission.answers["extras"]?.selected, ["Logs", "Haptics"])
        XCTAssertEqual(submission.text, "ship it")
    }
}
