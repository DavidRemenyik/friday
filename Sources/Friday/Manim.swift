import AppKit
import AVFoundation
import Foundation
import FridayUI

enum ManimRuntimeStatus: Equatable, Sendable {
    case ready(version: String)
    case notInstalled
    case missingTool(String)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

enum ManimRenderError: LocalizedError, Equatable, Sendable {
    case timedOut(seconds: Int)
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .timedOut(let seconds): return "ManimGL render timed out after \(seconds) seconds."
        case .cancelled: return "Animation cancelled."
        case .failed(let detail): return detail
        }
    }
}

struct ManimSceneSpec: Sendable {
    var title: String
    var narration: [String]
    var code: String
    var sceneName: String = "FridayScene"
}

struct ManimRenderRequest: Sendable {
    var code: String
    var sceneName: String
    var quality: String
}

struct ManimRenderResult: Sendable {
    var videoURL: URL
    var duration: Double
}

protocol ManimRenderBackend: Sendable {
    var id: String { get }
    func checkStatus() async -> ManimRuntimeStatus
    func render(_ request: ManimRenderRequest, outputURL: URL) async throws -> ManimRenderResult
    func cancelActive()
}

extension ManimRenderBackend {
    func cancelActive() {}
}

final class ManimProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var active: Process?
    private var cancelled = false

    func begin(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return false }
        active = process
        return true
    }

    func finish(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasCancelled = cancelled
        if active === process { active = nil }
        return wasCancelled
    }

    func reset() {
        lock.lock()
        cancelled = false
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let proc = active
        active = nil
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

struct LocalManimBackend: ManimRenderBackend {
    let id = "local-uv-gl"
    let runtimeDirectory: URL
    let scriptURL: URL?
    let renderTimeout: Double
    private let controller = ManimProcessController()

    init(
        runtimeDirectory: URL = LocalManimBackend.defaultRuntime,
        scriptURL: URL? = LocalManimBackend.defaultScript,
        renderTimeout: Double = 35
    ) {
        self.runtimeDirectory = runtimeDirectory
        self.scriptURL = scriptURL
        self.renderTimeout = renderTimeout
    }

    static var defaultRuntime: URL {
        if let override = ProcessInfo.processInfo.environment["FRIDAY_MANIM_RUNTIME"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".friday-manim")
    }

    static var defaultScript: URL? {
        if let override = ProcessInfo.processInfo.environment["FRIDAY_MANIM_SCRIPT"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if let bundled = Bundle.main.url(forResource: "manim-render", withExtension: "sh") {
            return bundled
        }
        let repoFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/manim-render.sh")
        return FileManager.default.fileExists(atPath: repoFallback.path) ? repoFallback : nil
    }

    func cancelActive() {
        controller.cancel()
    }

    func checkStatus() async -> ManimRuntimeStatus {
        guard let scriptURL else { return .missingTool("manim-render.sh") }
        let res = await Self.runScript(scriptURL, arguments: ["check"], runtime: runtimeDirectory, timeout: 15, controller: nil)
        if res.exitCode == 0, let line = res.stdout.split(separator: "\n").last(where: { $0.hasPrefix("ready:") }) {
            return .ready(version: String(line.dropFirst("ready:".count)))
        }
        let combined = res.stderr + "\n" + res.stdout
        if combined.contains("Missing required tools:") {
            return .missingTool(combined.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return .notInstalled
    }

    func install() async throws -> String {
        guard let scriptURL else { throw FridayError("Manim helper script is missing from the Friday bundle.") }
        let res = await Self.runScript(scriptURL, arguments: ["setup"], runtime: runtimeDirectory, timeout: 300, controller: nil)
        guard res.exitCode == 0 else {
            let detail = Self.cleanError(res.stderr.isEmpty ? res.stdout : res.stderr)
            throw FridayError("ManimGL install failed: \(detail)")
        }
        if let line = res.stdout.split(separator: "\n").last(where: { $0.hasPrefix("ready:") }) {
            return String(line.dropFirst("ready:".count))
        }
        return "gl"
    }

    func render(_ request: ManimRenderRequest, outputURL: URL) async throws -> ManimRenderResult {
        guard let scriptURL else { throw ManimRenderError.failed("Manim helper script is missing from the Friday bundle.") }
        controller.reset()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let sceneFile = scratch.appendingPathComponent("scene.py")
        try Data(request.code.utf8).write(to: sceneFile)

        let res = await Self.runScript(
            scriptURL,
            arguments: ["render", sceneFile.path, request.sceneName, outputURL.path, request.quality],
            runtime: runtimeDirectory,
            timeout: renderTimeout,
            controller: controller
        )
        if res.cancelled {
            throw ManimRenderError.cancelled
        }
        if res.timedOut {
            throw ManimRenderError.timedOut(seconds: Int(renderTimeout.rounded()))
        }
        guard res.exitCode == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            let detail = Self.cleanError(res.stderr + "\n" + res.stdout)
            throw ManimRenderError.failed(detail.isEmpty ? "ManimGL render failed (exit \(res.exitCode))." : detail)
        }

        let marker = res.stdout.split(separator: "\n").last { $0.hasPrefix("rendered:") }.map(String.init) ?? ""
        let parts = marker.split(separator: ":", maxSplits: 2)
        let duration = parts.count >= 2 ? (Double(parts[1]) ?? 0) : 0
        return ManimRenderResult(videoURL: outputURL, duration: duration)
    }

    private struct ScriptOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
        let cancelled: Bool
    }

    private static func runScript(
        _ script: URL,
        arguments: [String],
        runtime: URL,
        timeout: Double,
        controller: ManimProcessController?
    ) async -> ScriptOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [script.path] + arguments
                var env = ProcessInfo.processInfo.environment
                env["FRIDAY_MANIM_RUNTIME"] = runtime.path
                env["TMPDIR"] = FileManager.default.temporaryDirectory.path
                process.environment = env

                if let controller, !controller.begin(process) {
                    continuation.resume(returning: ScriptOutput(exitCode: -1, stdout: "", stderr: "", timedOut: false, cancelled: true))
                    return
                }

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                var outData = Data()
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                do {
                    try process.run()
                } catch {
                    _ = controller?.finish(process)
                    continuation.resume(returning: ScriptOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false, cancelled: false))
                    return
                }

                let timeoutFlag = NSLock()
                var didTimeout = false
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    timeoutFlag.lock()
                    didTimeout = true
                    timeoutFlag.unlock()
                    if process.isRunning { process.terminate() }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()
                group.wait()

                let wasCancelled = controller?.finish(process) ?? false
                timeoutFlag.lock()
                let timedOut = didTimeout && !wasCancelled
                timeoutFlag.unlock()

                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                let statusTag = wasCancelled ? "cancelled" : timedOut ? "timeout(\(Int(timeout))s)" : "exit \(process.terminationStatus)"
                let logText = "[\(Date())] manim-render.sh \(arguments.joined(separator: " ")) -> \(statusTag)\n\(stderr.suffix(1500))\n"
                if let handle = try? FileHandle(forWritingTo: Manim.logFile) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: Data(logText.utf8))
                    try? handle.close()
                } else {
                    try? Data(logText.utf8).write(to: Manim.logFile)
                }
                continuation.resume(returning: ScriptOutput(
                    exitCode: process.terminationStatus,
                    stdout: stdout,
                    stderr: stderr,
                    timedOut: timedOut,
                    cancelled: wasCancelled
                ))
            }
        }
    }

    static func cleanError(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
        let lines = stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter {
                !$0.isEmpty
                    && !$0.contains("%|")
                    && !$0.contains("it/s]")
                    && !$0.hasPrefix("Animation ")
                    && !$0.contains("pkg_resources is deprecated")
            }
        return lines.suffix(18).joined(separator: "\n")
    }
}

@MainActor
final class Manim: ObservableObject {
    static let shared = Manim()
    nonisolated static let logFile = Config.home.appendingPathComponent("manim.log")

    @Published private(set) var status: ManimRuntimeStatus = .notInstalled
    @Published private(set) var installing = false
    @Published private(set) var lastError: String?

    var backend: any ManimRenderBackend = LocalManimBackend() {
        didSet { status = .notInstalled }
    }
    private let overlay = ManimOverlay.shared
    private let voice = AVSpeechSynthesizer()
    private var volume: Float = 1
    private var requestEpoch = 0

    private init() {
        overlay.log = { Log.write($0) }
        overlay.dismissed = { [weak self] in
            self?.voice.stopSpeaking(at: .immediate)
        }
        Task { await refreshStatus() }
    }

    var isReady: Bool { status.isReady }

    var statusLabel: String {
        switch status {
        case .ready(let version):
            let clean = version.hasPrefix("gl-") ? "ManimGL \(version.dropFirst(3)) (GPU)" : "Manim \(version)"
            return "Ready (\(clean) + Typst)"
        case .notInstalled: return installing ? "Installing ManimGL…" : "Not installed"
        case .missingTool(let msg): return msg
        }
    }

    func refreshStatus() async {
        status = await backend.checkStatus()
    }

    func installRuntime() async {
        guard !installing, let local = backend as? LocalManimBackend else { return }
        installing = true
        lastError = nil
        Log.write("manim: installing GPU runtime into \(local.runtimeDirectory.path)")
        do {
            let version = try await local.install()
            status = .ready(version: version)
            Log.write("manim: runtime ready (\(version))")
        } catch {
            lastError = error.localizedDescription
            status = await local.checkStatus()
            Log.write("manim: install failed: \(error.localizedDescription)")
        }
        installing = false
    }

    func cancelActiveRender() {
        requestEpoch += 1
        backend.cancelActive()
    }

    func animate(
        request: String,
        speak: Bool,
        quality: String = "m",
        generator: ((String, String?) async throws -> ManimSceneSpec)? = nil
    ) async -> JSON {
        cancelActiveRender()
        let epoch = requestEpoch

        if !status.isReady {
            status = await backend.checkStatus()
        }
        guard epoch == requestEpoch else { return ["error": "Animation cancelled."] }
        switch status {
        case .ready:
            break
        case .notInstalled:
            return ["error": "Manim isn't installed yet. Open Friday Dashboard > Local Models and click Install Manim (takes ~10 seconds via uv)."]
        case .missingTool(let msg):
            return ["error": "Manim can't run yet: \(msg)"]
        }

        guard let screen = Lessons.screenInView else { return ["error": "No screen available to show the animation."] }
        let bright = await Self.isBrightBackdrop()
        let makeScene = generator ?? { req, err in try await Self.generateScene(request: req, previousError: err) }

        let began = Date()
        var spec: ManimSceneSpec
        do {
            spec = try await makeScene(request, nil)
        } catch {
            return ["error": "Could not write the Manim animation: \(error.localizedDescription)"]
        }
        guard epoch == requestEpoch, !Task.isCancelled else { return ["error": "Animation cancelled."] }

        let tempMov = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: tempMov) }

        var rendered: ManimRenderResult
        do {
            rendered = try await backend.render(
                ManimRenderRequest(code: spec.code, sceneName: spec.sceneName, quality: quality),
                outputURL: tempMov
            )
        } catch ManimRenderError.cancelled {
            Log.write("manim: render cancelled")
            return ["error": "Animation cancelled."]
        } catch let firstError {
            guard epoch == requestEpoch, !Task.isCancelled else { return ["error": "Animation cancelled."] }
            let feedback: String
            if case ManimRenderError.timedOut(let seconds) = firstError {
                Log.write("manim: first render timed out after \(seconds)s, retrying with simplified scene")
                feedback = """
                    Your previous ManimGL script timed out after \(seconds) seconds while rendering.
                    Simplify the scene significantly: reduce submobject and mesh counts, lower surface resolution, keep total duration to 5-7 seconds, and avoid heavy per-frame Python loops.

                    Previous code:
                    ```python
                    \(spec.code)
                    ```
                    """
            } else {
                Log.write("manim: first render failed, retrying once: \(firstError.localizedDescription.prefix(300))")
                feedback = "Your previous ManimGL script failed to render.\n\nPrevious code:\n```python\n\(spec.code)\n```\n\nError:\n\(firstError.localizedDescription)"
            }
            do {
                spec = try await makeScene(request, feedback)
                guard epoch == requestEpoch, !Task.isCancelled else { return ["error": "Animation cancelled."] }
                rendered = try await backend.render(
                    ManimRenderRequest(code: spec.code, sceneName: spec.sceneName, quality: quality),
                    outputURL: tempMov
                )
            } catch ManimRenderError.cancelled {
                Log.write("manim: retry render cancelled")
                return ["error": "Animation cancelled."]
            } catch {
                Log.write("manim: retry failed: \(error.localizedDescription.prefix(300))")
                return ["error": "Manim couldn't render this animation: \(error.localizedDescription)"]
            }
        }

        guard epoch == requestEpoch, !Task.isCancelled else { return ["error": "Animation cancelled."] }
        guard let savedMov = Self.saveLesson(spec: spec, request: request, tempVideo: rendered.videoURL, screen: screen) else {
            return ["error": "Rendered the animation but couldn't save it."]
        }

        InkOverlay.shared.clear()
        let played = overlay.play(url: savedMov, on: screen, brightBackdrop: bright, holdAfterFinish: 6.0)
        guard played else { return ["error": "Could not open the transparent animation overlay."] }

        Log.write("manim: rendered '\(spec.title)' (\(String(format: "%.1f", rendered.duration))s clip) in \(String(format: "%.1f", Date().timeIntervalSince(began)))s")
        if speak { speakLines(spec.narration) }

        return [
            "ok": true,
            "title": spec.title,
            "lines": spec.narration,
            "duration": rendered.duration,
            "video": savedMov.path,
            "note": "The Manim animation is playing transparently on screen now.",
        ]
    }

    func replay(_ folder: URL, lesson: Lessons.Lesson) async -> JSON {
        let video = folder.appendingPathComponent("animation.mov")
        guard FileManager.default.fileExists(atPath: video.path), let screen = Lessons.screenInView else {
            return ["error": "Could not find the saved Manim animation."]
        }
        let bright = await Self.isBrightBackdrop()
        InkOverlay.shared.clear()
        guard overlay.play(url: video, on: screen, brightBackdrop: bright, holdAfterFinish: 5.0) else {
            return ["error": "Could not play the saved animation."]
        }
        speakLines(lesson.lines)
        return ["ok": true, "lesson": lesson.title, "lines": lesson.lines]
    }

    func clear() {
        cancelActiveRender()
        voice.stopSpeaking(at: .immediate)
        overlay.clear()
    }

    private func speakLines(_ lines: [String]) {
        voice.stopSpeaking(at: .immediate)
        for line in lines where !line.isEmpty {
            let utterance = AVSpeechUtterance(string: line)
            utterance.volume = volume
            voice.speak(utterance)
        }
    }

    private static func saveLesson(spec: ManimSceneSpec, request: String, tempVideo: URL, screen: NSScreen) -> URL? {
        let folder = Config.home.appendingPathComponent("lessons")
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let cleanTitle = spec.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let target = folder.appendingPathComponent("\(stamp.string(from: Date())) \(cleanTitle)")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let lesson = Lessons.Lesson(
            id: UUID().uuidString,
            createdAt: Date(),
            title: spec.title,
            question: request,
            canvasWidth: Int(screen.frame.width),
            canvasHeight: Int(screen.frame.height),
            lines: spec.narration,
            model: "manimgl:\(Config.workerModel)"
        )
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let destMov = target.appendingPathComponent("animation.mov")
            if FileManager.default.fileExists(atPath: destMov.path) {
                try FileManager.default.removeItem(at: destMov)
            }
            try FileManager.default.copyItem(at: tempVideo, to: destMov)
            try encoder.encode(lesson).write(to: target.appendingPathComponent("lesson.json"))
            try Data(spec.code.utf8).write(to: target.appendingPathComponent("scene.py"))
            return destMov
        } catch {
            Log.write("manim: failed saving lesson: \(error.localizedDescription)")
            return nil
        }
    }

    private static func isBrightBackdrop() async -> Bool {
        guard let captured = try? await Screen.captureImage(maxWidth: 320) else { return false }
        let cols = 32, rows = 20
        var pixels = [UInt8](repeating: 0, count: cols * rows)
        pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress,
                width: cols,
                height: rows,
                bitsPerComponent: 8,
                bytesPerRow: cols,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            ctx.draw(captured.image, in: CGRect(x: 0, y: 0, width: cols, height: rows))
        }
        let mean = Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count * 255)
        return mean > 0.48
    }

    static func generateScene(request: String, previousError: String?) async throws -> ManimSceneSpec {
        var prompt = "Create a clear, memorable GPU-rendered ManimGL animation explaining:\n\(request)"
        if let previousError {
            prompt += "\n\nFix this failure and return the full corrected JSON:\n\(previousError)"
        }
        let started = Date()
        let reply = try await Vertex.generate(model: Config.workerModel, body: [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "thinkingConfig": ["thinkingLevel": "LOW"],
            ],
        ], timeout: 90)
        let raw = Vertex.text(of: Vertex.content(of: reply))
        guard let json = Vertex.extractJSON(raw) else {
            throw FridayError("Model \(Config.workerModel) did not return JSON: \(raw.prefix(200))")
        }
        Log.write("manim: generated scene script in \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
        let title = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? String(request.prefix(48))
        let rawCode = (json["code"] as? String) ?? ""
        let code = stripCodeFence(rawCode)
        let narration = (json["narration"] as? [String])?.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
        guard !code.isEmpty, code.contains("FridayScene") else {
            throw FridayError("Generated ManimGL script did not define FridayScene.")
        }
        return ManimSceneSpec(
            title: title.isEmpty ? "Manim animation" : title,
            narration: narration.isEmpty ? ["Here is an animation of \(title)."] : narration,
            code: code,
            sceneName: "FridayScene"
        )
    }

    private static func stripCodeFence(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.hasPrefix("```") == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static let systemPrompt = """
        You write clean, self-contained ManimGL v1.7 (3b1b GPU OpenGL) Python animations that play transparently over the user's macOS desktop while Friday narrates.
        Reply with valid JSON only, with keys:
        - "title": short 3 to 5 word title
        - "narration": array of 2 to 4 short spoken sentences (each under 16 words, in the user's language) explaining what the animation shows
        - "code": complete Python source defining `class FridayScene(Scene):`

        Strict ManimGL v1.7 GPU rules:
        1. Start with `from manimlib import *` (add `import numpy as np` if needed). `MathTypst`, `Typst`, and `Create` (= `ShowCreation`) are pre-imported by Friday's prelude. Never import os, sys, subprocess, or load external files.
        2. NEVER use `Tex`, `MathTex`, or LaTeX — LaTeX is NOT installed. For ALL math formulas use `MathTypst(r"...", font_size=52, color=WHITE)` (Typst math syntax: `a^2 + b^2 = c^2`, `e^(i pi) + 1 = 0`, `bold(F)(bold(r)) = nabla times bold(A)`, `sum_(n=1)^oo 1/n^2 = pi^2/6`, `(a)/(b)` for fractions). For plain text/titles use `Text("...", font_size=38, color=WHITE)`.
        3. Real GPU 3D is supported natively in `Scene`! Use `frame = self.camera.frame`, `frame.set_euler_angles(theta=-35 * DEGREES, phi=65 * DEGREES)`, `frame.animate.increment_theta(60 * DEGREES)`, `Sphere`, `Torus`, `Cube`, `Cylinder`, `Cone`, `SurfaceMesh`, `ParametricSurface`, `ParametricCurve`, `ThreeDAxes`, `Vector`, `GlowDot`. Call `mob.fix_in_frame()` on 2D HUD titles and equations in 3D scenes so they stay flat and legible. Do NOT call Manim-Community-only methods like `set_camera_orientation`, `begin_ambient_camera_rotation`, `add_fixed_in_frame_mobjects`, or `Arrow3D`.
        4. The video renders with `-t` (transparent alpha background) directly over the desktop. Never draw an opaque full-screen background rectangle.
        5. Make visuals luminous and high-contrast (3Blue1Brown style): use WHITE, TEAL_B, BLUE_B, YELLOW, GOLD, GREEN_B, RED_B, PURPLE_B; crisp strokes (`stroke_width=4` to `6`), generous spacing (`buff=0.4+`) inside x in [-5.5, 5.5], y in [-3.1, 3.1] so text and shapes never overlap.
        6. Target 6 to 10 seconds total duration with smooth transitions (`ShowCreation` / `Create`, `Write`, `Transform`, `ReplacementTransform`, `FadeIn`, `Indicate`, `Rotate`) and end with `self.wait(0.8)`.
        """

    static func selftest() async -> Bool {
        let manim = Manim.shared
        let originalBackend = manim.backend
        let originalInvisible = manim.overlay.invisible
        manim.overlay.invisible = true
        manim.volume = 0
        defer {
            manim.backend = originalBackend
            manim.overlay.invisible = originalInvisible
            manim.volume = 1
            manim.clear()
        }

        let emptyRuntime = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-empty-\(UUID().uuidString)")
        manim.backend = LocalManimBackend(runtimeDirectory: emptyRuntime)
        let missingResult = await manim.animate(request: "test missing", speak: false)
        let missingOK = (missingResult["error"] as? String)?.localizedCaseInsensitiveContains("isn't installed") == true
        print("manim selftest: missing-runtime error handled=\(missingOK)")
        guard missingOK else { return false }

        manim.backend = originalBackend
        await manim.refreshStatus()
        guard manim.isReady else {
            print("manim selftest: local ManimGL runtime not ready (\(manim.statusLabel))")
            return false
        }

        let gpu3DCode = """
        from manimlib import *
        import numpy as np

        class FridayScene(Scene):
            def construct(self):
                frame = self.camera.frame
                frame.set_euler_angles(theta=-35 * DEGREES, phi=65 * DEGREES)

                title = Text("GPU 3D Vector Field & Morph", font_size=40, color=TEAL_B).to_edge(UP, buff=0.35)
                title.fix_in_frame()
                eq = MathTypst(r"bold(F)(bold(r)) = nabla times bold(A)", font_size=56, color=GOLD).to_edge(DOWN, buff=0.35)
                eq.fix_in_frame()

                vectors = VGroup()
                colors = [TEAL_B, BLUE_B, PURPLE_B]
                for k in range(10):
                    angle = k * TAU / 10
                    for z in [-0.8, 0.8]:
                        pos = np.array([2.3 * np.cos(angle), 2.3 * np.sin(angle), z])
                        tangent = np.array([-np.sin(angle), np.cos(angle), 0.25 * np.sin(2 * angle)])
                        tangent = tangent / np.linalg.norm(tangent) * 0.75
                        arr = Vector(tangent, color=colors[k % 3])
                        arr.shift(pos - tangent * 0.5)
                        vectors.add(arr)

                surf1 = Sphere(radius=1.15, color=TEAL_B, opacity=0.75)
                surf2 = Torus(r1=1.25, r2=0.42, color=GOLD, opacity=0.82)
                mesh = SurfaceMesh(surf2, resolution=(14, 10))
                mesh.set_stroke(WHITE, 1.5, opacity=0.6)

                self.play(Write(title), FadeIn(eq), run_time=0.6)
                self.play(ShowCreation(vectors), ShowCreation(surf1), run_time=0.8)
                self.play(
                    frame.animate.increment_theta(80 * DEGREES),
                    Rotate(vectors, PI / 2, axis=OUT),
                    Transform(surf1, surf2),
                    run_time=1.4,
                )
                self.play(ShowCreation(mesh), run_time=0.6)
                self.wait(0.3)
        """

        var retryAttempts = 0
        let retryResult = await manim.animate(request: "3D vector field and morph", speak: false, quality: "m") { _, previousError in
            retryAttempts += 1
            if retryAttempts == 1 {
                return ManimSceneSpec(
                    title: "Broken Attempt",
                    narration: ["Broken first pass."],
                    code: "from manimlib import *\nclass FridayScene(Scene):\n    def construct(self):\n        self.add(UndefinedManimWidget())\n"
                )
            }
            guard let previousError, previousError.contains("UndefinedManimWidget") else {
                throw FridayError("Expected stderr with UndefinedManimWidget on retry")
            }
            return ManimSceneSpec(
                title: "GPU 3D Vector Field",
                narration: ["Here is a rotating 3D vector field around a morphing torus."],
                code: gpu3DCode
            )
        }

        let retryOK = (retryResult["ok"] as? Bool) == true && retryAttempts == 2
        let videoPath = retryResult["video"] as? String ?? ""
        print("manim selftest: GPU 3D + retry recovered=\(retryOK) attempts=\(retryAttempts) video=\(videoPath)")
        guard retryOK, !videoPath.isEmpty else { return false }

        let shot = Config.home.appendingPathComponent("friday-manim-gpu3d.png")
        let captured = await withCheckedContinuation { continuation in
            manim.overlay.snapshot(at: 3.1, to: shot) { continuation.resume(returning: $0) }
        }
        let alphaStats = captured ? inspectAlpha(shot) : (cornerAlpha: 255, transparentPct: 0, nonZeroPct: 0)
        print("manim selftest: snapshot=\(shot.path) captured=\(captured) cornerAlpha=\(alphaStats.cornerAlpha) transparentPct=\(String(format: "%.1f", alphaStats.transparentPct))% drawnPct=\(String(format: "%.1f", alphaStats.nonZeroPct))%")
        guard captured, alphaStats.cornerAlpha == 0, alphaStats.transparentPct > 25, alphaStats.nonZeroPct > 0.3 else {
            return false
        }

        let replayResult = await Lessons.shared.replay("GPU 3D")
        let replayOK = (replayResult["ok"] as? Bool) == true
        print("manim selftest: replay via Lessons.replay=\(replayOK)")
        guard replayOK else { return false }

        manim.clear()
        guard !manim.overlay.isShowing else { return false }

        var cancelAttempts = 0
        let cancelStart = Date()
        let renderStarted = AsyncStream<Void>.makeStream()
        let cancelTask = Task {
            await manim.animate(request: "cancel check", speak: false, quality: "m") { _, _ in
                cancelAttempts += 1
                renderStarted.continuation.yield()
                return ManimSceneSpec(
                    title: "Long Wait",
                    narration: ["Wait."],
                    code: "from manimlib import *\nimport time\nclass FridayScene(Scene):\n    def construct(self):\n        time.sleep(20)\n        self.add(Circle())\n"
                )
            }
        }
        for await _ in renderStarted.stream { break }
        try? await Task.sleep(for: .milliseconds(400))
        manim.cancelActiveRender()
        let cancelResult = await cancelTask.value
        let cancelSeconds = Date().timeIntervalSince(cancelStart)
        let cancelOK = (cancelResult["error"] as? String)?.localizedCaseInsensitiveContains("cancelled") == true
            && cancelAttempts == 1 && cancelSeconds < 6.0
        print("manim selftest: cancel aborted=\(cancelOK) attempts=\(cancelAttempts) elapsed=\(String(format: "%.2f", cancelSeconds))s")
        guard cancelOK else { return false }

        if Provider.shared.isReady {
            let liveResult = await manim.animate(
                request: "Animate a rotating 3D vector field with a morphing sphere to torus and curl equation",
                speak: false,
                quality: "m"
            )
            let liveOK = (liveResult["ok"] as? Bool) == true
            print("manim selftest: live LLM GPU 3D=\(liveOK) title=\(liveResult["title"] ?? "none") err=\(liveResult["error"] ?? "none")")
            if liveOK, let liveVideo = liveResult["video"] as? String {
                let liveShot = Config.home.appendingPathComponent("friday-manim-live-gpu.png")
                _ = await ManimOverlay.captureFrame(
                    from: URL(fileURLWithPath: liveVideo),
                    at: 3.5,
                    canvasSize: CGSize(width: 1280, height: 720),
                    brightBackdrop: true,
                    to: liveShot
                )
                print("manim selftest: live GPU snapshot=\(liveShot.path)")
            }
            manim.clear()
            guard liveOK else { return false }
        } else {
            print("manim selftest: provider not signed in, skipped live LLM check")
        }

        return true
    }

    private static func inspectAlpha(_ pngURL: URL) -> (cornerAlpha: UInt8, transparentPct: Double, nonZeroPct: Double) {
        guard let image = NSBitmapImageRep(data: (try? Data(contentsOf: pngURL)) ?? Data())?.cgImage else {
            return (255, 0, 0)
        }
        let w = image.width, h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return (255, 0, 0) }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var transparent = 0, brightInk = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Int(buf[i]), g = Int(buf[i + 1]), b = Int(buf[i + 2]), a = Int(buf[i + 3])
            if a < 10 { transparent += 1 }
            if a > 120 && (r > 80 || g > 80 || b > 80) { brightInk += 1 }
        }
        let total = Double(w * h)
        return (buf[3], Double(transparent) * 100 / total, Double(brightInk) * 100 / total)
    }
}
