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
}

struct LocalManimBackend: ManimRenderBackend {
    let id = "local-uv"
    let runtimeDirectory: URL
    let scriptURL: URL?

    init(
        runtimeDirectory: URL = LocalManimBackend.defaultRuntime,
        scriptURL: URL? = LocalManimBackend.defaultScript
    ) {
        self.runtimeDirectory = runtimeDirectory
        self.scriptURL = scriptURL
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

    func checkStatus() async -> ManimRuntimeStatus {
        guard let scriptURL else { return .missingTool("manim-render.sh") }
        let res = await Self.runScript(scriptURL, arguments: ["check"], runtime: runtimeDirectory, timeout: 15)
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
        let res = await Self.runScript(scriptURL, arguments: ["setup"], runtime: runtimeDirectory, timeout: 300)
        guard res.exitCode == 0 else {
            let detail = Self.cleanError(res.stderr.isEmpty ? res.stdout : res.stderr)
            throw FridayError("Manim install failed: \(detail)")
        }
        if let line = res.stdout.split(separator: "\n").last(where: { $0.hasPrefix("ready:") }) {
            return String(line.dropFirst("ready:".count))
        }
        return "installed"
    }

    func render(_ request: ManimRenderRequest, outputURL: URL) async throws -> ManimRenderResult {
        guard let scriptURL else { throw FridayError("Manim helper script is missing from the Friday bundle.") }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let sceneFile = scratch.appendingPathComponent("scene.py")
        try Data(request.code.utf8).write(to: sceneFile)

        let res = await Self.runScript(
            scriptURL,
            arguments: ["render", sceneFile.path, request.sceneName, outputURL.path, request.quality],
            runtime: runtimeDirectory,
            timeout: 90
        )
        guard res.exitCode == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            let detail = Self.cleanError(res.stderr + "\n" + res.stdout)
            throw FridayError(detail.isEmpty ? "Manim render failed (exit \(res.exitCode))." : detail)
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
    }

    private static func runScript(_ script: URL, arguments: [String], runtime: URL, timeout: Double) async -> ScriptOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = [script.path] + arguments
                var env = ProcessInfo.processInfo.environment
                env["FRIDAY_MANIM_RUNTIME"] = runtime.path
                process.environment = env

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
                    continuation.resume(returning: ScriptOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    if process.isRunning { process.terminate() }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()
                group.wait()

                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                let logText = "[\(Date())] manim-render.sh \(arguments.joined(separator: " ")) -> exit \(process.terminationStatus)\n\(stderr.suffix(1500))\n"
                if let handle = try? FileHandle(forWritingTo: Manim.logFile) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: Data(logText.utf8))
                    try? handle.close()
                } else {
                    try? Data(logText.utf8).write(to: Manim.logFile)
                }
                continuation.resume(returning: ScriptOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr))
            }
        }
    }

    static func cleanError(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
        let lines = stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("%|") && !$0.hasPrefix("Animation ") }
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

    var backend: any ManimRenderBackend = LocalManimBackend()
    private let overlay = ManimOverlay.shared
    private let voice = AVSpeechSynthesizer()
    private var volume: Float = 1

    private init() {
        overlay.log = { Log.write($0) }
        Task { await refreshStatus() }
    }

    var isReady: Bool { status.isReady }

    var statusLabel: String {
        switch status {
        case .ready(let version): return "Ready (Manim \(version) + Typst)"
        case .notInstalled: return installing ? "Installing Manim…" : "Not installed"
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
        Log.write("manim: installing runtime into \(local.runtimeDirectory.path)")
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

    func animate(
        request: String,
        speak: Bool,
        quality: String = "m",
        generator: ((String, String?) async throws -> ManimSceneSpec)? = nil
    ) async -> JSON {
        let currentStatus = await backend.checkStatus()
        status = currentStatus
        switch currentStatus {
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

        let tempMov = FileManager.default.temporaryDirectory.appendingPathComponent("friday-manim-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: tempMov) }

        var rendered: ManimRenderResult
        do {
            rendered = try await backend.render(
                ManimRenderRequest(code: spec.code, sceneName: spec.sceneName, quality: quality),
                outputURL: tempMov
            )
        } catch let firstError {
            Log.write("manim: first render failed, retrying once: \(firstError.localizedDescription.prefix(300))")
            let feedback = "Your previous Manim script failed to render.\n\nPrevious code:\n```python\n\(spec.code)\n```\n\nError:\n\(firstError.localizedDescription)"
            do {
                spec = try await makeScene(request, feedback)
                rendered = try await backend.render(
                    ManimRenderRequest(code: spec.code, sceneName: spec.sceneName, quality: quality),
                    outputURL: tempMov
                )
            } catch {
                Log.write("manim: retry failed: \(error.localizedDescription.prefix(300))")
                return ["error": "Manim couldn't render this animation: \(error.localizedDescription)"]
            }
        }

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
            model: "manim:\(Config.workerModel)"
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
        var prompt = "Create a clear, memorable Manim Community v0.22 animation explaining:\n\(request)"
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
            throw FridayError("Generated Manim script did not define FridayScene.")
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
        You write clean, self-contained Manim Community v0.22 Python animations that play transparently over the user's macOS desktop while Friday narrates.
        Reply with valid JSON only, with keys:
        - "title": short 3 to 5 word title
        - "narration": array of 2 to 4 short spoken sentences (each under 16 words, in the user's language) explaining what the animation shows
        - "code": complete Python source defining `class FridayScene(Scene):` (or `class FridayScene(ThreeDScene):` when 3D is clearly better)

        Strict Manim v0.22 rules:
        1. Start with `from manim import *` (add `import numpy as np` if needed). Never import os, sys, subprocess, or load external files.
        2. NEVER use `Tex`, `MathTex`, or LaTeX — LaTeX is NOT installed. For ALL math formulas use `MathTypst(r"...", font_size=52, color=WHITE)` (Typst math syntax, e.g. `a^2 + b^2 = c^2`, `e^(i pi) + 1 = 0`, `sum_(n=1)^oo 1/n^2 = pi^2/6`, `integral_0^1 x^2 dif x = 1/3`, `frac(a, b)` -> `(a)/(b)` in Typst). For plain words/labels use `Text("...", font_size=36, color=WHITE)`.
        3. The video renders with `-t` (transparent alpha background) directly over the desktop. NEVER set `self.camera.background_color` and NEVER draw a full-screen opaque background rectangle.
        4. Make visuals luminous and high-contrast (3Blue1Brown style): use WHITE, TEAL_B, BLUE_B, YELLOW, GOLD, GREEN_B, RED_B, PURPLE_B; thick strokes (`stroke_width=5`); large crisp text (`font_size=34` to `64`).
        5. Keep everything neatly inside the safe central area (x in [-5.5, 5.5], y in [-3.1, 3.1]) with generous spacing (`buff=0.45+`, `VGroup(...).arrange(...)`, `next_to(...)`) so text and shapes never overlap or clip.
        6. Target 6 to 11 seconds total duration with smooth, purposeful transitions (`Create`, `Write`, `Transform`, `ReplacementTransform`, `FadeIn`, `Indicate`, `MoveAlongPath`, `Axes.plot`) and end with `self.wait(1.0)`.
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
        let missingOK = (missingResult["error"] as? String)?.localizedCaseInsensitiveContains("not installed") == true
            || (missingResult["error"] as? String)?.localizedCaseInsensitiveContains("isn't installed") == true
        print("manim selftest: missing-runtime error handled=\(missingOK) (\(missingResult["error"] ?? "none"))")
        guard missingOK else { return false }

        manim.backend = originalBackend
        await manim.refreshStatus()
        guard manim.isReady else {
            print("manim selftest: local Manim runtime not ready (\(manim.statusLabel))")
            return false
        }

        let fixedCode = """
        from manim import *

        class FridayScene(Scene):
            def construct(self):
                title = Text("Euler's Identity", font_size=48, color=TEAL_B).to_edge(UP, buff=0.6)
                circle = Circle(radius=1.8, color=BLUE_B, stroke_width=6)
                dot = Dot(circle.point_at_angle(0), color=YELLOW, radius=0.11)
                eq = MathTypst(r"e^(i pi) + 1 = 0", font_size=72, color=WHITE).next_to(circle, DOWN, buff=0.55)
                self.play(FadeIn(title), Create(circle), FadeIn(dot), run_time=0.7)
                self.play(MoveAlongPath(dot, Arc(radius=1.8, angle=PI, color=TEAL_B)), Write(eq), run_time=1.1)
                self.wait(0.4)
        """

        var retryAttempts = 0
        let retryResult = await manim.animate(request: "Euler's identity", speak: false, quality: "l") { _, previousError in
            retryAttempts += 1
            if retryAttempts == 1 {
                return ManimSceneSpec(
                    title: "Broken Attempt",
                    narration: ["Broken first pass."],
                    code: "from manim import *\nclass FridayScene(Scene):\n    def construct(self):\n        self.add(UndefinedManimWidget())\n"
                )
            }
            guard let previousError, previousError.contains("UndefinedManimWidget") else {
                throw FridayError("Expected stderr with UndefinedManimWidget on retry")
            }
            return ManimSceneSpec(
                title: "Euler's Identity",
                narration: ["Start at one on the unit circle.", "Rotate by pi radians to land at minus one."],
                code: fixedCode
            )
        }

        let retryOK = (retryResult["ok"] as? Bool) == true && retryAttempts == 2
        let videoPath = retryResult["video"] as? String ?? ""
        print("manim selftest: retry recovered=\(retryOK) attempts=\(retryAttempts) video=\(videoPath)")
        guard retryOK, !videoPath.isEmpty else { return false }

        let shot = Config.home.appendingPathComponent("friday-manim-selftest.png")
        let captured = await withCheckedContinuation { continuation in
            manim.overlay.snapshot(at: 1.9, to: shot) { continuation.resume(returning: $0) }
        }
        let alphaStats = captured ? inspectAlpha(shot) : (cornerAlpha: 255, transparentPct: 0, nonZeroPct: 0)
        print("manim selftest: snapshot=\(shot.path) captured=\(captured) cornerAlpha=\(alphaStats.cornerAlpha) transparentPct=\(String(format: "%.1f", alphaStats.transparentPct))% drawnPct=\(String(format: "%.1f", alphaStats.nonZeroPct))%")
        guard captured, alphaStats.cornerAlpha == 0, alphaStats.transparentPct > 25, alphaStats.nonZeroPct > 0.3 else {
            return false
        }

        let replayResult = await Lessons.shared.replay("Euler")
        let replayOK = (replayResult["ok"] as? Bool) == true
        print("manim selftest: replay via Lessons.replay=\(replayOK)")
        guard replayOK else { return false }

        manim.clear()
        let clearedOK = !manim.overlay.isShowing
        print("manim selftest: overlay cleared=\(clearedOK)")
        guard clearedOK else { return false }

        if Provider.shared.isReady {
            let liveResult = await manim.animate(
                request: "Animate the Pythagorean theorem a^2 + b^2 = c^2 on a right triangle",
                speak: false,
                quality: "l"
            )
            let liveOK = (liveResult["ok"] as? Bool) == true
            print("manim selftest: live LLM generate+render=\(liveOK) title=\(liveResult["title"] ?? "none") err=\(liveResult["error"] ?? "none")")
            if liveOK, let liveVideo = liveResult["video"] as? String {
                let liveShot = Config.home.appendingPathComponent("friday-manim-live.png")
                _ = await ManimOverlay.captureFrame(
                    from: URL(fileURLWithPath: liveVideo),
                    at: 3.5,
                    canvasSize: CGSize(width: 1280, height: 720),
                    brightBackdrop: true,
                    to: liveShot
                )
                print("manim selftest: live snapshot=\(liveShot.path)")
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
