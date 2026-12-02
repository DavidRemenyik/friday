import Foundation
import FridayUI

@MainActor
final class IssueReporter {
    static let shared = IssueReporter()
    nonisolated static let name = "report_issue"

    nonisolated static var declaration: JSON {
        [
            "name": name,
            "description": "Open a GitHub issue on Friday's repository when the user reports a bug, crash, or complaint about Friday. Shows a confirmation card first, then files the issue via the local gh CLI with Friday version, macOS version, and recent log lines attached.",
            "parameters": [
                "type": "OBJECT",
                "properties": [
                    "title": ["type": "STRING", "description": "Short, clear issue title summarizing the problem"],
                    "description": ["type": "STRING", "description": "What went wrong, what the user expected, and any context from the conversation"],
                    "labels": ["type": "STRING", "description": "Optional comma-separated GitHub labels, for example bug or enhancement"],
                ],
                "required": ["title", "description"],
            ],
        ]
    }

    var repo: String = IssueReporter.parseRepo(Config.repoURL)
    var logFile: URL = Config.home.appendingPathComponent("friday.log")
    var consent: @MainActor (String, String, String) async -> Bool = IssueReporter.consent(through: .shared)
    var runGH: @Sendable ([String]) async -> ProcessResult = { await IssueReporter.defaultRunGH($0) }

    static func parseRepo(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else { return "kristianvast/friday" }
        var parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return "kristianvast/friday" }
        if parts[1].hasSuffix(".git") { parts[1] = String(parts[1].dropLast(4)) }
        return "\(parts[0])/\(parts[1])"
    }

    static func consent(through bridge: AgentBridge) -> @MainActor (String, String, String) async -> Bool {
        { repo, title, description in
            let preview = description.replacingOccurrences(of: "\n", with: " ")
            let clipped = preview.count > 120 ? String(preview.prefix(117)) + "…" : preview
            let answer = await bridge.askQuestion(questions: [PromptQuestion(
                id: "file",
                header: "GitHub Issue",
                question: "Open this GitHub issue on \(repo)?\n\(title)",
                options: [
                    PromptOption(label: "Open issue", description: clipped),
                    PromptOption(label: "Cancel"),
                ]
            )])
            let picked = ((answer["answers"] as? JSON)?["file"] as? JSON)?["selected"] as? [String]
            return picked == ["Open issue"]
        }
    }

    nonisolated static func defaultRunGH(_ args: [String]) async -> ProcessResult {
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        if let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return await Updater.runProcess(path, args, timeout: 30)
        }
        return await Updater.runProcess("/usr/bin/env", ["gh"] + args, timeout: 30)
    }

    func report(title: String, description: String, labels: String = "") async -> JSON {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return ["error": "Provide a short title for the issue."] }
        guard !description.isEmpty else { return ["error": "Describe what went wrong before opening an issue."] }

        guard await consent(repo, title, description) else {
            return ["created": false, "message": "Cancelled: did not open a GitHub issue."]
        }

        let body = buildBody(description: description)
        let parsedLabels = labels
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let baseArgs = ["issue", "create", "--repo", repo, "--title", title, "--body", body]
        var args = baseArgs
        for label in parsedLabels { args += ["--label", label] }

        var result = await runGH(args)
        if !result.succeeded, !parsedLabels.isEmpty,
           (result.stderr + result.stdout).localizedCaseInsensitiveContains("not found") {
            result = await runGH(baseArgs)
        }

        guard result.succeeded else {
            let output = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            Log.write("issue: gh failed (\(result.status)): \(output)")
            if result.status == 127 || output.localizedCaseInsensitiveContains("no such file") {
                return ["error": "GitHub CLI (gh) is not installed. Install it with brew install gh and run gh auth login."]
            }
            let lower = output.lowercased()
            if lower.contains("auth login") || lower.contains("not logged") || lower.contains("authentication") || lower.contains("401") || lower.contains("token") {
                return ["error": "GitHub CLI is not signed in. Run gh auth login in Terminal, then try again."]
            }
            return ["error": output.isEmpty ? "Could not create the GitHub issue." : String(output.prefix(400))]
        }

        let url = result.stdout
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty }) ?? ""
        Log.write("issue: opened \(url)")
        return [
            "created": true,
            "repo": repo,
            "title": title,
            "url": url,
            "message": url.isEmpty ? "Opened the GitHub issue on \(repo)." : "Opened GitHub issue: \(url)",
        ]
    }

    func buildBody(description: String) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let shortVersion = (info["CFBundleShortVersionString"] as? String) ?? "dev"
        let build = (info["CFBundleVersion"] as? String) ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString

        var sections = [
            description,
            """
            ### Environment
            - **Friday:** \(shortVersion) (\(build))
            - **macOS:** \(osVersion)
            """,
        ]

        let tail = readLogTail()
        if !tail.isEmpty {
            sections.append("""
            <details>
            <summary>Recent friday.log</summary>

            ```
            \(tail)
            ```
            </details>
            """)
        }

        return sections.joined(separator: "\n\n")
    }

    private func readLogTail(maxLines: Int = 40, maxChars: Int = 4000) -> String {
        guard let data = try? Data(contentsOf: logFile), !data.isEmpty else { return "" }
        let slice = data.count > 32_768 ? data.suffix(32_768) : data
        let text = String(decoding: slice, as: UTF8.self)
        let lines = text.split(whereSeparator: \.isNewline).suffix(maxLines)
        var joined = lines.joined(separator: "\n")
        if joined.count > maxChars {
            joined = String(joined.suffix(maxChars))
        }
        return joined.replacingOccurrences(
            of: #"Bearer\s+[A-Za-z0-9._~+/=-]+"#,
            with: "Bearer [REDACTED]",
            options: .regularExpression
        )
    }

    static func selftest() async -> Bool {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("friday-issue-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let logURL = scratch.appendingPathComponent("friday.log")
        try? "12:00:00.000 startup ok\n12:00:01.000 Authorization: Bearer secret.jwt.token\n12:00:02.000 crash: sample error\n".write(to: logURL, atomically: true, encoding: .utf8)

        let reporter = IssueReporter()
        reporter.repo = parseRepo("https://github.com/kristianvast/friday.git")
        reporter.logFile = logURL

        let emptyRes = await reporter.report(title: " ", description: "desc")
        guard emptyRes["error"] != nil else { print("issue: empty title not rejected"); return false }

        final class Box: @unchecked Sendable {
            var calls: [[String]] = []
            var responses: [ProcessResult] = []
        }
        let box = Box()
        reporter.runGH = { args in
            box.calls.append(args)
            return box.responses.isEmpty ? ProcessResult(status: 0, stdout: "https://github.com/kristianvast/friday/issues/99\n", stderr: "") : box.responses.removeFirst()
        }

        reporter.consent = { _, _, _ in false }
        let declined = await reporter.report(title: "Mic glitch", description: "Audio cut out")
        guard declined["created"] as? Bool == false, box.calls.isEmpty else {
            print("issue: decline should skip gh"); return false
        }

        reporter.consent = { _, _, _ in true }
        let created = await reporter.report(title: "Mic glitch", description: "Audio cut out on wake", labels: "bug")
        guard created["created"] as? Bool == true,
              created["url"] as? String == "https://github.com/kristianvast/friday/issues/99",
              let firstCall = box.calls.first,
              let bodyIdx = firstCall.firstIndex(of: "--body"), bodyIdx + 1 < firstCall.count else {
            print("issue: create failed: \(created)"); return false
        }
        let body = firstCall[bodyIdx + 1]
        guard body.contains("Audio cut out on wake"),
              body.contains("macOS:"),
              body.contains("crash: sample error"),
              !body.contains("secret.jwt.token"),
              body.contains("Bearer [REDACTED]") else {
            print("issue: body diagnostics mismatch"); return false
        }

        box.calls.removeAll()
        box.responses = [
            ProcessResult(status: 1, stdout: "", stderr: "could not add label: 'nonexistent' not found"),
            ProcessResult(status: 0, stdout: "https://github.com/kristianvast/friday/issues/100\n", stderr: ""),
        ]
        let retried = await reporter.report(title: "Retry test", description: "Bad label", labels: "nonexistent")
        guard retried["created"] as? Bool == true,
              box.calls.count == 2,
              !box.calls[1].contains("--label") else {
            print("issue: label retry failed"); return false
        }

        box.calls.removeAll()
        box.responses = [ProcessResult(status: 1, stdout: "", stderr: "To get started with GitHub CLI, please run: gh auth login")]
        let authErr = await reporter.report(title: "Auth test", description: "Not logged in")
        guard let errMsg = authErr["error"] as? String, errMsg.contains("gh auth login") else {
            print("issue: auth error mismatch: \(authErr)"); return false
        }

        print("issue: validation, decline, diagnostics+redaction, label retry, and auth error passed")
        return true
    }
}
