import Foundation

enum OmoChatGPT {
    static func requestBody(model: String, gemini: JSON) -> JSON {
        let translated = Provider.openAIRequestBody(model: model, gemini: gemini, stream: true)
        var input: [JSON] = []
        var instructions = Prompts.subscriptionInstructions
        var pending: [String: [String]] = [:]
        for message in translated["messages"] as? [JSON] ?? [] {
            switch message["role"] as? String {
            case "system":
                instructions = message["content"] as? String ?? instructions
            case "tool":
                guard let id = message["tool_call_id"] as? String else { continue }
                let name = pending.keys.first { pending[$0]?.contains(id) == true } ?? String(id.dropFirst(5))
                let matched = pending[name]?.first(where: { $0 == id }) ?? pending[name]?.first ?? id
                pending[name]?.removeAll { $0 == matched }
                input.append(["type": "function_call_output", "call_id": matched, "output": message["content"] ?? "{}"])
            case "assistant", "user":
                let assistant = message["role"] as? String == "assistant"
                let textType = assistant ? "output_text" : "input_text"
                var content: [JSON] = []
                if let text = message["content"] as? String, !text.isEmpty {
                    content.append(["type": textType, "text": text])
                }
                for part in message["content"] as? [JSON] ?? [] {
                    if let text = part["text"] as? String { content.append(["type": textType, "text": text]) }
                    if let url = (part["image_url"] as? JSON)?["url"] as? String {
                        content.append(["type": "input_image", "image_url": url, "detail": "auto"])
                    }
                }
                if !content.isEmpty {
                    input.append(["type": "message", "role": assistant ? "assistant" : "user", "content": content])
                }
                for call in message["tool_calls"] as? [JSON] ?? [] {
                    guard let id = call["id"] as? String, let fn = call["function"] as? JSON,
                          let name = fn["name"] as? String else { continue }
                    pending[name, default: []].append(id)
                    input.append(["type": "function_call", "call_id": id, "name": name, "arguments": fn["arguments"] ?? "{}"])
                }
            default: break
            }
        }
        let tools = (translated["tools"] as? [JSON] ?? []).compactMap { tool -> JSON? in
            guard var function = tool["function"] as? JSON else { return nil }
            function["type"] = "function"
            function["strict"] = false
            return function
        }
        var body: JSON = ["model": model, "instructions": instructions, "input": input, "tools": tools,
                          "tool_choice": "auto", "store": false, "stream": true]
        if let format = translated["response_format"] { body["text"] = ["format": format] }
        return body
    }

    struct Events {
        private(set) var completed = false

        mutating func parse(_ line: String) throws -> JSON? {
            guard line.hasPrefix("data:"),
                  let event = decodeJSON(Data(line.dropFirst(5).utf8)) else { return nil }
            let response = event["response"] as? JSON
            switch event["type"] as? String {
            case "response.output_text.delta":
                guard let text = event["delta"] as? String, !text.isEmpty else { return nil }
                return Self.reply([["text": text]])
            case "response.output_item.done":
                guard let item = event["item"] as? JSON, item["type"] as? String == "function_call",
                      let name = item["name"] as? String, let id = item["call_id"] as? String else { return nil }
                let args = decodeJSON(Data((item["arguments"] as? String ?? "{}").utf8)) ?? [:]
                return Self.reply([["functionCall": ["id": id, "name": name, "args": args]]])
            case "response.completed":
                completed = true
                guard let usage = response?["usage"] as? JSON else { return nil }
                return ["usageMetadata": ["promptTokenCount": usage["input_tokens"] ?? 0,
                                          "candidatesTokenCount": usage["output_tokens"] ?? 0,
                                          "totalTokenCount": usage["total_tokens"] ?? 0]]
            case "response.failed", "response.incomplete", "error":
                let error = (response?["error"] as? JSON) ?? (event["error"] as? JSON) ?? event
                let message = error["message"] as? String
                    ?? (response?["incomplete_details"] as? JSON)?["reason"] as? String
                    ?? "ChatGPT stream failed"
                throw FridayError(message, status: error["status"] as? Int ?? event["status"] as? Int)
            default: return nil
            }
        }

        static func reply(_ parts: [JSON]) -> JSON {
            ["candidates": [["content": ["role": "model", "parts": parts]]]]
        }
    }

    static func selftest() -> Bool {
        let body = requestBody(model: Config.omoChatGPTModel, gemini: [
            "systemInstruction": ["parts": [["text": "Be brief."]]],
            "contents": [
                ["role": "user", "parts": [["text": "Check the weather."], ["inlineData": ["mimeType": "image/png", "data": "AA=="]]]],
                ["role": "model", "parts": [["text": "Checking."], ["functionCall": ["name": "weather", "args": ["city": "Oslo"]]]]],
                ["role": "user", "parts": [["functionResponse": ["name": "weather", "response": ["temp": 1]]]]],
            ],
            "tools": [["functionDeclarations": [["name": "weather", "description": "Check weather", "parameters": ["type": "OBJECT"]]]]],
        ])
        guard body["instructions"] as? String == "Be brief.", body["stream"] as? Bool == true,
              body["store"] as? Bool == false, body["tool_choice"] as? String == "auto",
              let input = body["input"] as? [JSON], input.map({ $0["type"] as? String }) == ["message", "message", "function_call", "function_call_output"],
              (input[0]["content"] as? [JSON])?.last?["type"] as? String == "input_image",
              (input[1]["content"] as? [JSON])?.first?["type"] as? String == "output_text",
              input[2]["call_id"] as? String == "call_1_weather", input[3]["call_id"] as? String == "call_1_weather",
              let tools = body["tools"] as? [JSON], let tool = tools.first, tools.count == 1,
              tool["type"] as? String == "function", tool["strict"] as? Bool == false, tool["name"] as? String == "weather",
              (tool["parameters"] as? JSON)?["type"] as? String == "object" else { return false }
        let transcript = #"""
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"All "}
            data: {"type":"response.output_text.delta","delta":"set."}
            data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"call_2_weather","name":"weather","arguments":"{\"city\":\"Oslo\"}"}}
            data: {"type":"response.completed","response":{"usage":{"input_tokens":10,"output_tokens":5,"total_tokens":15}}}
            """#
        let now = Date(timeIntervalSince1970: 1000)
        func jwt(_ exp: Int) -> String {
            "header.\(encodeJSON(["exp": exp]).base64EncodedString().replacingOccurrences(of: "=", with: "")).signature"
        }
        let root = (Env.registerHome.map { URL(fileURLWithPath: $0) } ?? Config.home)
            .appendingPathComponent("omo-auth-selftest-\(UUID())")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        do {
            var events = Events()
            let chunks = try transcript.split(separator: "\n").compactMap { try events.parse(String($0)) }
            let parts = chunks.flatMap { Vertex.content(of: $0)?["parts"] as? [JSON] ?? [] }
            guard events.completed, parts.count == 3, Vertex.text(of: ["parts": parts]) == "All set.",
                  let call = parts[2]["functionCall"] as? JSON, call["id"] as? String == "call_2_weather",
                  call["name"] as? String == "weather", (call["args"] as? JSON)?["city"] as? String == "Oslo",
                  (chunks.last?["usageMetadata"] as? JSON)?["totalTokenCount"] as? Int == 15 else { return false }
            do {
                _ = try events.parse(#"data: {"type":"response.failed","response":{"error":{"message":"Unavailable","status":503}}}"#)
                return false
            } catch let error as FridayError {
                guard error.status == 503, error.message == "Unavailable" else { return false }
            }
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appendingPathComponent("auth.json")
            let prefix = #"{ "google" : { "nested" : [ {"chatgpt-subscription":{"x":"}\""}}, true ] }, "chatgpt-subscription" : "#
            let suffix = #", "other" : { "opaque": "unchanged" } }"# + "\n"
            let entry: JSON = ["type": "oauth", "access": jwt(970), "refresh": "old-refresh", "accountId": "fixture", "expires": 2_000_000.0, "extra": true]
            guard OmoAuth.ChatGPT(entry)?.needsRenewal(now: now) == true else { return false }
            try Data((prefix + String(decoding: encodeJSON(entry), as: UTF8.self) + suffix).utf8).write(to: file)
            let fresh = try OmoAuth.writeChatGPT(file: file, access: jwt(1100), refresh: "new-refresh", expires: 3_000_000)
            let saved = decodeJSON(try Data(contentsOf: file))
            let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            let nested = ((saved?["google"] as? JSON)?["nested"] as? [Any])?.first as? JSON
            return !fresh.needsRenewal(now: now) && fresh.needsRenewal(now: now.addingTimeInterval(41)) &&
                fresh.refresh == "new-refresh" && fresh.expires == 3_000_000 && fresh.accountID == "fixture" &&
                mode == 0o600 && (saved?["other"] as? JSON)?["opaque"] as? String == "unchanged" &&
                (nested?["chatgpt-subscription"] as? JSON)?["x"] as? String == "}\"" &&
                (saved?["chatgpt-subscription"] as? JSON)?["extra"] as? Bool == true
        } catch {
            print("provider selftest: ChatGPT fixture error: \(error.localizedDescription)")
            return false
        }
    }
}
