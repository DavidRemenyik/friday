import AppKit
import AVFoundation
import FridayUI
import Speech
import SwiftUI

@MainActor final class WriterOverlay: NSObject {
    private final class EditPanel: NSPanel { override var canBecomeKey: Bool { true } }
    private static let idleHint = "This draft · Hold right ⌥ to dictate"
    private var editor: NSPanel?, indicator: NSPanel?
    private var submit: ((String, Bool) -> Void)?, close: (() -> Void)?, stop: (() -> Void)?
    private let input = NSTextField()
    private let hint = NSTextField(labelWithString: "")
    private var monitors: [Any] = []
    private var recorder: AVAudioRecorder?
    private var speech: Task<Void, Never>?
    var editing: Bool { editor != nil }

    private func panel(_ size: CGSize, at anchor: CGRect, key: Bool) -> NSPanel {
        let frame = NSScreen.screens.first { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? .zero
        let x = min(max(anchor.minX, frame.minX + 4), frame.maxX - size.width - 4)
        let y = anchor.maxY + 5 + size.height < frame.maxY ? anchor.maxY + 5 : max(frame.minY, anchor.minY - size.height - 5)
        let type: NSPanel.Type = key ? EditPanel.self : NSPanel.self
        let panel = type.init(contentRect: CGRect(origin: CGPoint(x: x, y: y), size: size),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false; panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    func edit(at rect: CGRect, submit: @escaping (String, Bool) -> Void, close: @escaping () -> Void) {
        dismissEditor()
        let panel = panel(CGSize(width: 310, height: 62), at: rect, key: true)
        let bounds = CGRect(origin: .zero, size: panel.frame.size)
        let body = NSView(frame: bounds)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.cornerRadius = 16; glass.contentView = body; panel.contentView = glass
        } else {
            let blur = NSVisualEffectView(frame: bounds)
            blur.material = .popover; blur.state = .active; blur.wantsLayer = true
            blur.layer?.cornerRadius = 16; blur.layer?.masksToBounds = true
            blur.addSubview(body); panel.contentView = blur
        }
        input.frame = CGRect(x: 14, y: 29, width: 282, height: 23)
        input.placeholderString = "Tell Friday what to change…"; input.setAccessibilityLabel("Edit instruction")
        input.isBordered = false; input.drawsBackground = false
        input.font = .systemFont(ofSize: 15); input.focusRingType = .none
        input.target = self; input.action = #selector(applyTyped)
        (input.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        hint.frame = CGRect(x: 14, y: 9, width: 282, height: 16)
        hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        hint.stringValue = Self.idleHint
        body.addSubview(input); body.addSubview(hint)
        editor = panel; self.submit = submit; self.close = close
        watch(); resumeEditor()
    }

    private func resumeEditor() {
        guard let editor else { return }
        input.stringValue = ""
        editor.alphaValue = 0; editor.makeKeyAndOrderFront(nil); editor.makeFirstResponder(input)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.24; editor.animator().alphaValue = 1 }
    }

    @objc private func applyTyped() { apply(dictated: false) }

    func submitForTest(_ text: String, dictated: Bool = false) {
        input.stringValue = text
        apply(dictated: dictated)
    }

    private func apply(dictated: Bool) {
        let text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, recorder == nil, speech == nil, let editor, editor.isVisible else { return }
        let submit = self.submit
        editor.orderOut(nil)
        DispatchQueue.main.async { submit?(text, dictated) }
    }

    func dismissEditor() {
        dictateCancel()
        editor?.orderOut(nil); editor = nil; submit = nil; close = nil
        unwatchIfIdle()
    }

    func thinking(at rect: CGRect, cancel: @escaping () -> Void) {
        show("", at: rect, cancel: cancel)
    }
    func status(_ text: String, at rect: CGRect) {
        show(text, at: rect, cancel: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak indicator] in
            if self?.indicator === indicator { self?.hideIndicator() }
        }
    }
    private func show(_ text: String, at rect: CGRect, cancel: (() -> Void)?) {
        hideIndicator()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium); label.sizeToFit()
        let panel = panel(CGSize(width: text.isEmpty ? 34 : 42 + label.frame.width, height: 32), at: rect, key: false)
        let bounds = CGRect(origin: .zero, size: panel.frame.size)
        let body = NSVisualEffectView(frame: bounds)
        body.material = .popover; body.state = .active; body.wantsLayer = true
        body.layer?.cornerRadius = 15; body.layer?.masksToBounds = true
        let avatar = EyeAvatar(rawValue: UserDefaults.standard.string(forKey: FaceSettings.avatarKey) ?? "") ?? .classic
        let color = EyeColor(rawValue: UserDefaults.standard.string(forKey: FaceSettings.colorKey) ?? "") ?? .white
        let face = NSHostingView(rootView: FridayFacePreview(avatar: avatar, color: color))
        face.frame = CGRect(x: 2, y: 2, width: 30, height: 28); body.addSubview(face)
        if !text.isEmpty { label.setFrameOrigin(CGPoint(x: 34, y: 8)); body.addSubview(label) }
        if cancel != nil {
            let button = NSButton(title: "", target: self, action: #selector(cancelThinking))
            button.frame = bounds; button.isTransparent = true; button.toolTip = "Cancel writing"
            button.setAccessibilityLabel("Cancel writing"); body.addSubview(button)
        }
        panel.contentView = body; panel.ignoresMouseEvents = cancel == nil
        indicator = panel; stop = cancel; if cancel != nil { watch() }
        panel.alphaValue = 0; panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
    }
    @objc private func cancelThinking() { stop?() }
    func hideIndicator() {
        indicator?.orderOut(nil); indicator = nil; stop = nil; unwatchIfIdle()
    }

    private func watch() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        func handle(_ e: NSEvent, local: Bool) -> Bool {
            if e.type == .keyDown {
                guard e.keyCode == 53 else { return false }
                (stop ?? close)?(); return true
            }
            if let editor, !local || (e.window !== editor && e.window !== indicator) { close?() }
            return false
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ = handle($0, local: false) }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handle($0, local: true) ? nil : $0 }) { monitors.append(l) }
    }
    private func unwatchIfIdle() {
        if editor == nil && stop == nil { monitors.forEach(NSEvent.removeMonitor); monitors = [] }
    }

    func dictateDown() {
        guard editor?.isKeyWindow == true, recorder == nil, speech == nil else {
            Log.write("writer: dictate ignored (key=\(editor?.isKeyWindow == true) recording=\(recorder != nil) transcribing=\(speech != nil))")
            return
        }
        if Config.speechEngine == .apple, #unavailable(macOS 26) {
            hint.stringValue = "Apple dictation needs macOS 26. Type an instruction."; return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            hint.stringValue = "Allow Microphone access or type an instruction."; return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("friday-\(UUID()).wav")
        do {
            let mic = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
            ])
            guard mic.record(forDuration: 60) else { throw FridayError("Microphone unavailable.") }
            recorder = mic; hint.stringValue = "Listening · Release right ⌥ to apply"
            Log.write("writer: dictate recording")
        } catch {
            try? FileManager.default.removeItem(at: url)
            Log.write("writer: dictate record failed: \(error.localizedDescription)")
            hint.stringValue = "Couldn’t record. Type an instruction."
        }
    }
    func dictateCancel() {
        if let recorder { recorder.stop(); recorder.deleteRecording() }
        recorder = nil; speech?.cancel(); speech = nil
        hint.stringValue = Self.idleHint
    }
    func dictateUp() {
        guard let mic = recorder else { return }
        mic.stop(); recorder = nil
        let url = mic.url
        hint.stringValue = "Transcribing on this Mac…"
        speech = Task {
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let result = try await Self.transcribe(url).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard !result.isEmpty else { throw FridayError("No words heard. Try again.") }
                Log.write("writer: dictate transcribed \(result.count) chars")
                input.stringValue = [input.stringValue, result].filter { !$0.isEmpty }.joined(separator: " ")
                speech = nil; hint.stringValue = Self.idleHint; apply(dictated: true)
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? FridayError)?.message ?? "Couldn’t transcribe. Type an instruction."
                Log.write("writer: dictate failed: \(message)")
                speech = nil; hint.stringValue = message
            }
        }
    }

    static func transcribe(_ url: URL) async throws -> String {
        if Config.speechEngine == .parakeet { return try await Parakeet.shared.transcribe(url) }
        guard #available(macOS 26, *) else { throw FridayError("Apple dictation needs macOS 26.") }
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else {
            throw FridayError("No local speech model for this language.")
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await install.downloadAndInstall() }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [module])
        return try await withTaskCancellationHandler {
            try await analyzer.start(inputAudioFile: AVAudioFile(forReading: url), finishAfterFile: true)
            var segments: [String] = []
            for try await item in module.results where item.isFinal { segments.append(String(item.text.characters)) }
            return segments.joined(separator: " ")
        } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
    }
}
