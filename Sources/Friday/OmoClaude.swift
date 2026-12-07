import Foundation

enum OmoClaude {
    static func command(model: String, body: JSON) -> (arguments: [String], input: String) {
        var instruction = ((body["systemInstruction"] as? JSON)?["parts"] as? [JSON] ?? [])
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
        if instruction.isEmpty { instruction = Prompts.subscriptionInstructions }
        if (body["generationConfig"] as? JSON)?["responseMimeType"] as? String == "application/json" {
            instruction += "\n\n" + Prompts.structuredText
        }
        let messages = body["contents"] as? [JSON] ?? []
        let turns = messages.compactMap { turn -> String? in
            let text = Vertex.text(of: turn)
            guard !text.isEmpty else { return nil }
            return "\(turn["role"] as? String == "model" ? "Assistant" : "User"): \(text)"
        }
        return (["-p", "--output-format", "json", "--model", model, "--system-prompt", instruction,
                 "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--setting-sources", ""],
                turns.joined(separator: "\n"))
    }

    static func reply(_ stdout: String) throws -> JSON {
        guard let json = decodeJSON(Data(stdout.utf8)), json["type"] as? String == "result" else {
            throw FridayError("Claude Code returned an unreadable reply.")
        }
        guard json["is_error"] as? Bool != true else {
            throw FridayError("Claude Code reported a model error. Check your sign-in and model in omo.")
        }
        guard let text = json["result"] as? String, !text.isEmpty else {
            throw FridayError("Claude Code returned an empty reply.")
        }
        return ["candidates": [["content": ["role": "model", "parts": [["text": text]]]]]]
    }

    static func generate(model: String, body: JSON, timeout: Double) async throws -> JSON {
        guard let config = OmoAuth.claudeConfig else { throw FridayError("Sign in to Claude in omo first.") }
        let fm = FileManager.default
        var env = ProcessInfo.processInfo.environment
        let paths = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude").path] +
            (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/claude" }
        guard let executable = paths.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw FridayError("Install the Claude Code CLI to use Claude from omo.")
        }
        for key in ["CLAUDECODE", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR",
                    "CLAUDE_CODE_SIMPLE", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
                    "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"] {
            env.removeValue(forKey: key)
        }
        env["CLAUDE_CONFIG_DIR"] = config.path
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        let call = command(model: model, body: body)
        guard !call.input.isEmpty else { throw FridayError("Claude from omo needs a text prompt.") }
        let result = await Updater.runProcess(executable, call.arguments, cwd: Config.home.path, env: env,
                                              timeout: timeout, input: Data(call.input.utf8))
        if result.status == 124 { throw FridayError("Claude Code timed out.", status: 124) }
        if result.status != 0 { throw FridayError("Claude Code could not answer. Check your sign-in and model in omo.", status: Int(result.status)) }
        return try reply(result.stdout)
    }

    static func selftest() -> Bool {
        let body: JSON = [
            "systemInstruction": ["parts": [["text": "Be brief."], ["text": "Use plain English."]]],
            "contents": [
                ["role": "user", "parts": [["text": "Hello."], ["inlineData": ["mimeType": "image/png", "data": "AA=="]]]],
                ["role": "model", "parts": [["text": "Hidden", "thought": true], ["text": "Hi."]]],
                ["role": "user", "parts": [["text": "Reply with OK."]]],
            ],
            "tools": [["functionDeclarations": [["name": "lookup"]]]],
        ]
        let call = command(model: Config.omoClaudeModel, body: body)
        let folder = URL(fileURLWithPath: "/fixture/omo", isDirectory: true)
        let entry: JSON = ["type": "oauth", "accounts": [["dirId": "expired", "signInRequired": true], ["dirId": "active"]]]
        let unavailable: JSON = ["type": "oauth", "accounts": [["dirId": "expired", "signInRequired": true], ["dirId": "../escape"]]]
        guard OmoAuth.claudeConfig(entry, folder: folder)?.path == "/fixture/omo/anthropic-subscription-claude/active",
              OmoAuth.claudeConfig(unavailable, folder: folder) == nil,
              call.arguments == ["-p", "--output-format", "json", "--model", Config.omoClaudeModel,
                                 "--system-prompt", "Be brief.\nUse plain English.",
                                 "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--setting-sources", ""],
              call.input == "User: Hello.\nAssistant: Hi.\nUser: Reply with OK.",
              let parsed = try? reply(#"{"type":"result","subtype":"success","is_error":false,"result":"OK"}"#),
              (try? reply(#"{"type":"result","is_error":true,"result":"Not logged in"}"#)) == nil else { return false }
        return Vertex.text(of: Vertex.content(of: parsed)) == "OK"
    }
}
