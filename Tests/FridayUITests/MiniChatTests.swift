import AppKit
import FridayChat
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

    func testDeterministicAgentEyeLookDerivation() {
        let a1 = AgentEyeLook.derive(from: "sess-auth-review", avoiding: .white)
        let a2 = AgentEyeLook.derive(from: "sess-auth-review", avoiding: .white)
        XCTAssertEqual(a1, a2)

        let ids = ["sess-auth-review", "sess-search-idx", "sess-ui-polish", "sess-ci-watch"]
        let looks = ids.map { AgentEyeLook.derive(from: $0, avoiding: .white) }
        XCTAssertEqual(Set(looks.map(\.swatch)).count, 4)
        XCTAssertGreaterThanOrEqual(Set(looks.map(\.avatar)).count, 3)
        for look in looks {
            XCTAssertGreaterThanOrEqual(look.blinkInterval, 2.2)
            XCTAssertLessThanOrEqual(look.blinkInterval, 5.0)
            XCTAssertGreaterThanOrEqual(look.blinkPhase, 0.0)
            XCTAssertLessThanOrEqual(look.blinkPhase, 1.0)
        }

        for fridayColor in EyeColor.allCases where fridayColor != .white {
            for sampleID in (0..<32).map({ "agent-\($0)" }) {
                let look = AgentEyeLook.derive(from: sampleID, avoiding: fridayColor)
                XCTAssertNotEqual(look.swatch.resemblesFridayColor, fridayColor)
            }
        }
    }

    func testAgentHomeStateCategorizationAndDeduplication() {
        let state = AppState()
        XCTAssertFalse(state.hasAnyAgents)

        let runningA = RunningAgentJob(id: "sess-run", name: "Build", step: "Compiling", stepIndex: 0, totalSteps: 2, progress: 0.4)
        let runningB = RunningAgentJob(id: "sess-q", name: "Review", step: "Checking", stepIndex: 1, totalSteps: 2, progress: 0.8)
        let waiting = IslandPromptItem(id: "p1", kind: .agentQuestion, agent: "omo", sessionID: "sess-q", preview: "Retry on 503?", summary: "")
        let finished = IslandPromptItem(id: "p2", kind: .agentFinished, agent: "omo", sessionID: "sess-fin", preview: "All tests green.", summary: "All tests green.")

        state.runningAgents = [runningA, runningB]
        state.prompts = [waiting, finished]

        XCTAssertTrue(state.hasAnyAgents)
        XCTAssertEqual(state.activeRunningAgents.map(\.id), ["sess-run"])
        XCTAssertEqual(state.waitingAgentPrompts.map(\.id), ["p1"])
        XCTAssertEqual(state.finishedAgentPrompts.map(\.id), ["p2"])
    }

    func testAgentHomeSurfaceLayoutNotchAndEdges() {
        let state = AppState()
        let notchScreen = ScreenMetrics(
            screenID: "notch-1",
            hasNotch: true,
            notchWidth: 196,
            notchHeight: 34,
            screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1083),
            notchCenterX: 864
        )
        let notchModel = IslandModel(placement: DropPlacement(edge: .notch, fraction: 0.5, screenID: "notch-1"), screen: notchScreen)
        notchModel.canvasMode = .agentHome
        notchModel.isAgentHome = true
        notchModel.measuredAgentHomeHeight = 280

        let notchLayout = IslandSurfaceLayout.resolve(state: state, model: notchModel)
        XCTAssertTrue(notchLayout.isHardwareNotch)
        XCTAssertGreaterThanOrEqual(notchLayout.dropWidth - notchLayout.earRadius * 2, notchScreen.notchWidth + IslandTheme.Size.hoverWingWidth * 2)
        XCTAssertEqual(notchLayout.dropHeight, 34 + 280)
        XCTAssertGreaterThan(notchLayout.panelSize.width, notchLayout.dropWidth)

        for edge in [DropEdge.top, .bottom, .left, .right] {
            let model = IslandModel(placement: DropPlacement(edge: edge, fraction: 0.5), screen: .fallback)
            model.canvasMode = .agentHome
            model.isAgentHome = true
            model.measuredAgentHomeHeight = 260
            let layout = IslandSurfaceLayout.resolve(state: state, model: model)
            XCTAssertGreaterThanOrEqual(layout.dropWidth, IslandTheme.Size.agentHomeMinWidth)
            XCTAssertGreaterThanOrEqual(layout.dropHeight, 260)
            XCTAssertGreaterThanOrEqual(layout.panelSize.width, layout.dropWidth)
            XCTAssertGreaterThanOrEqual(layout.panelSize.height, layout.dropHeight)
        }
    }

    func testHandleDismissAllPromptsCancelsAllQueuedPrompts() {
        let state = AppState()
        let q = PromptQuestion(
            id: "file",
            header: "GitHub Issue",
            question: "Open this GitHub issue?",
            options: [PromptOption(label: "Open issue"), PromptOption(label: "Cancel")]
        )
        let first = IslandPromptItem(id: "issue-1", kind: .fridayQuestion, agent: "Friday", preview: "First", summary: "", questions: [q])
        let second = IslandPromptItem(id: "issue-2", kind: .fridayQuestion, agent: "Friday", preview: "Second", summary: "", questions: [q])
        let local = IslandPromptItem(id: "local-1", kind: .agentFinished, agent: "omo", preview: "Done", summary: "Done")

        state.prompts = [first, second]
        state.localAgentPrompts = [local]

        var dismissed: [String] = []
        state.dismissPrompt = { id in
            dismissed.append(id)
            state.prompts.removeAll { $0.id == id }
        }

        state.handleDismissAllPrompts()

        XCTAssertEqual(dismissed, ["issue-1", "issue-2"])
        XCTAssertTrue(state.prompts.isEmpty)
        XCTAssertTrue(state.localAgentPrompts.isEmpty)
    }

    func testDropEditCommandMatching() {
        XCTAssertEqual(DropEditCommand.match(key: "c", modifiers: .command), .copy)
        XCTAssertEqual(DropEditCommand.match(key: "C", modifiers: [.command, .capsLock]), .copy)
        XCTAssertEqual(DropEditCommand.match(key: "v", modifiers: .command), .paste)
        XCTAssertEqual(DropEditCommand.match(key: "x", modifiers: .command), .cut)
        XCTAssertEqual(DropEditCommand.match(key: "a", modifiers: .command), .selectAll)
        XCTAssertEqual(DropEditCommand.match(key: "z", modifiers: .command), .undo)
        XCTAssertEqual(DropEditCommand.match(key: "Z", modifiers: [.command, .shift]), .redo)
        XCTAssertNil(DropEditCommand.match(key: "c", modifiers: []))
        XCTAssertNil(DropEditCommand.match(key: "v", modifiers: [.command, .option]))
        XCTAssertNil(DropEditCommand.match(key: "q", modifiers: .command))
    }

    func testDropClipboardPrefersFilesThenImageOnlyWhenNoPlainText() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("friday.test.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        let pngData = try makeTestPNGData()

        // 1. Plain text only -> nil (falls through to standard text paste)
        pasteboard.clearContents()
        pasteboard.setString("hello friday", forType: .string)
        XCTAssertNil(DropClipboard.readAttachments(from: pasteboard))

        // 2. Plain text + TIFF (e.g. copied table cell / rich text preview) -> nil (keeps text paste)
        pasteboard.clearContents()
        pasteboard.setString("cell value", forType: .string)
        pasteboard.setData(pngData, forType: .tiff)
        XCTAssertNil(DropClipboard.readAttachments(from: pasteboard))

        // 3. Raw PNG image with no plain text -> converted JPEG attachment
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        let rawPayload = try XCTUnwrap(DropClipboard.readAttachments(from: pasteboard))
        XCTAssertEqual(rawPayload.images.count, 1)
        XCTAssertTrue(rawPayload.files.isEmpty)
        XCTAssertEqual(Array(rawPayload.images[0].prefix(2)), [0xFF, 0xD8])

        // 4. Finder-style file URLs (plus filename string & icon tiff) -> attaches image + file, skips directory
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-clip-\(UUID().uuidString)", isDirectory: true)
        let subDir = tempDir.appendingPathComponent("folder", isDirectory: true)
        let imgURL = tempDir.appendingPathComponent("shot.png")
        let txtURL = tempDir.appendingPathComponent("notes.txt")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try pngData.write(to: imgURL)
        try Data("sample content".utf8).write(to: txtURL)

        pasteboard.clearContents()
        pasteboard.writeObjects([imgURL as NSURL, txtURL as NSURL, subDir as NSURL])
        pasteboard.setString("shot.png", forType: .string)
        pasteboard.setData(pngData, forType: .tiff)

        let filePayload = try XCTUnwrap(DropClipboard.readAttachments(from: pasteboard))
        XCTAssertEqual(filePayload.images.count, 1)
        XCTAssertEqual(filePayload.files.count, 1)
        XCTAssertEqual(filePayload.files[0].name, "notes.txt")
        XCTAssertEqual(filePayload.files[0].mime, "text/plain")
        XCTAssertEqual(Data(base64Encoded: filePayload.files[0].data), Data("sample content".utf8))
    }

    func testDropPanelPerformKeyEquivalentHandlesEditActionsAndInterceptsPaste() throws {
        let panel = DropPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        textView.allowsUndo = true
        textView.string = "Hello Friday"
        panel.contentView = textView
        panel.allowsKeyFocus = true
        XCTAssertTrue(panel.makeFirstResponder(textView))

        let savedItems: [NSPasteboardItem] = (NSPasteboard.general.pasteboardItems ?? []).map { original in
            let copy = NSPasteboardItem()
            for type in original.types {
                if let data = original.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
        defer {
            NSPasteboard.general.clearContents()
            if !savedItems.isEmpty { NSPasteboard.general.writeObjects(savedItems) }
        }

        // Select All + Copy
        XCTAssertTrue(panel.performKeyEquivalent(with: try makeCommandKeyEvent("a")))
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 12))
        XCTAssertTrue(panel.performKeyEquivalent(with: try makeCommandKeyEvent("c")))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Hello Friday")

        // Cut
        XCTAssertTrue(panel.performKeyEquivalent(with: try makeCommandKeyEvent("x")))
        XCTAssertEqual(textView.string, "")

        // Intercepted paste (e.g. image/file attachment) does not insert text
        var intercepted = 0
        panel.onPaste = {
            intercepted += 1
            return true
        }
        XCTAssertTrue(panel.performKeyEquivalent(with: try makeCommandKeyEvent("v")))
        XCTAssertEqual(intercepted, 1)
        XCTAssertEqual(textView.string, "")

        // Non-intercepted paste falls through to text paste
        panel.onPaste = { false }
        XCTAssertTrue(panel.performKeyEquivalent(with: try makeCommandKeyEvent("v")))
        XCTAssertEqual(textView.string, "Hello Friday")
    }

    func testAppStateSendFromDropPreservesAttachmentsAcrossProjectPicker() {
        let state = AppState()
        state.dropChatKind = .casual
        state.dropProjectPath = nil

        var received: [(String, [Data], [ChatFile])] = []
        state.sendChatMessage = { text, images, files in
            received.append((text, images, files))
        }

        let img = Data([0xFF, 0xD8, 0xFF])
        let file = ChatFile(name: "spec.md", mime: "text/markdown", data: Data("hi".utf8))
        state.sendFromDrop("Check these", images: [img], files: [file])

        XCTAssertTrue(state.projectPickerOpen)
        XCTAssertTrue(received.isEmpty)

        state.pickProject("/tmp/demo-project")
        XCTAssertFalse(state.projectPickerOpen)
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received[0].0, "Check these")
        XCTAssertEqual(received[0].1, [img])
        XCTAssertEqual(received[0].2, [file])
    }

    private func makeTestPNGData() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 4,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func makeCommandKeyEvent(_ key: String, extra: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: extra.union(.command),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: key,
            charactersIgnoringModifiers: key,
            isARepeat: false,
            keyCode: 0
        ))
    }
}
