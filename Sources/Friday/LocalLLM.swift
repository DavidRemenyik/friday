import AppKit
import Foundation
import ImageIO

enum LocalLLM {
    struct ToolCall {
        let id: String
        let name: String
        let arguments: JSON

        var asGemini: JSON { ["id": id, "name": name, "args": arguments] }
    }

    enum Delta {
        case text(String)
        case calls([ToolCall])
    }

    static func generate(body: JSON, timeout: Double) async throws -> JSON {
        let config = body["generationConfig"] as? JSON
        let wantsJSON = (config?["responseMimeType"] as? String) == "application/json"
        var system = ((body["systemInstruction"] as? JSON)?["parts"] as? [JSON])?
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
        if wantsJSON {
            system = (system ?? "") + "\n\nReply with one valid JSON object only, in exactly the shape described above, even when its lists are empty. Never reply with a bare array. No markdown fences and no commentary."
        }
        let chat = messages(system: system, contents: (body["contents"] as? [JSON]) ?? [])
        let useVision = wantsJSON || containsImage(chat)
        var request = base(messages: chat, tools: tools(in: (body["tools"] as? [JSON]) ?? []), maxTokens: wantsJSON ? 4096 : 2048, vision: useVision)
        request["temperature"] = wantsJSON ? 0.2 : 0.7
        request["stream"] = false
        let data = try await post(request, timeout: timeout, vision: useVision)
        guard let reply = decodeJSON(data) else { throw FridayError("The local model returned an unreadable reply") }
        if let failure = reply["error"] { throw FridayError("Local model: \(describe(failure))") }
        return try gemini(reply, json: wantsJSON)
    }

    static func streamEvents(body: JSON, timeout: Double = 120) -> AsyncThrowingStream<Data, Error> {
        let system = ((body["systemInstruction"] as? JSON)?["parts"] as? [JSON])?
            .compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        let chat = messages(system: nil, contents: (body["contents"] as? [JSON]) ?? [])
        let toolDefs = tools(in: (body["tools"] as? [JSON]) ?? [])
        let maxTokens = ((body["generationConfig"] as? JSON)?["maxOutputTokens"] as? Int) ?? 2048
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in stream(system: system, history: chat, tools: toolDefs, maxTokens: maxTokens, timeout: timeout) {
                        switch delta {
                        case .text(let piece):
                            continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": [["text": piece]]]]]]))
                        case .calls(let found):
                            let parts: [JSON] = found.map { ["functionCall": $0.asGemini] }
                            continuation.yield(encodeJSON(["candidates": [["content": ["role": "model", "parts": parts]]]]))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func messages(system: String?, contents: [JSON]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        if let system, !system.isEmpty { out.append(["role": "system", "content": system]) }
        var counter = 0
        var openIDs: [String] = []
        for content in contents {
            let parts = (content["parts"] as? [JSON]) ?? []
            if (content["role"] as? String) == "model" {
                var text = ""
                var calls: [[String: Any]] = []
                for part in parts {
                    if (part["thought"] as? Bool) == true { continue }
                    if let piece = part["text"] as? String { text += piece }
                    if let call = part["functionCall"] as? JSON {
                        let id = nonEmpty(call["id"]) ?? "call_\(counter)"
                        counter += 1
                        calls.append(["id": id, "type": "function",
                                      "function": ["name": call["name"] as? String ?? "", "arguments": string(call["args"] ?? JSON())]])
                    }
                }
                var message: [String: Any] = ["role": "assistant", "content": text]
                if !calls.isEmpty { message["tool_calls"] = calls }
                openIDs = calls.compactMap { $0["id"] as? String }
                out.append(message)
            } else {
                var user: [[String: Any]] = []
                for part in parts {
                    if let reply = part["functionResponse"] as? JSON {
                        let id = nonEmpty(reply["id"]) ?? (openIDs.isEmpty ? "call_\(counter)" : openIDs.removeFirst())
                        out.append(["role": "tool", "tool_call_id": id, "content": string(reply["response"] ?? JSON())])
                        for extra in (reply["parts"] as? [JSON]) ?? [] {
                            if let image = mediaPart(extra) { user.append(image) }
                        }
                    } else if let text = part["text"] as? String {
                        user.append(["type": "text", "text": text])
                    } else if let image = mediaPart(part) {
                        user.append(image)
                    }
                }
                guard !user.isEmpty else { continue }
                let hasMedia = user.contains { ["image_url", "video_url"].contains($0["type"] as? String ?? "") }
                if hasMedia {
                    out.append(["role": "user", "content": user])
                } else {
                    out.append(["role": "user", "content": user.compactMap { $0["text"] as? String }.joined(separator: "\n")])
                }
            }
        }
        return out
    }

    static func tools(in groups: [JSON]) -> [[String: Any]] {
        tools(declarations: groups.flatMap { ($0["functionDeclarations"] as? [JSON]) ?? [] })
    }

    static func tools(declarations: [JSON]) -> [[String: Any]] {
        declarations.compactMap { declaration in
            guard let name = declaration["name"] as? String else { return nil }
            var function: [String: Any] = ["name": name, "description": declaration["description"] as? String ?? ""]
            function["parameters"] = (declaration["parameters"] as? JSON).map { lowercaseTypes($0) }
                ?? ["type": "object", "properties": JSON()]
            return ["type": "function", "function": function]
        }
    }

    private static func lowercaseTypes(_ value: Any) -> Any {
        if let object = value as? JSON {
            var copy = JSON()
            for (key, inner) in object {
                if key == "type", let name = inner as? String { copy[key] = name.lowercased() } else { copy[key] = lowercaseTypes(inner) }
            }
            return copy
        }
        if let list = value as? [Any] { return list.map(lowercaseTypes) }
        return value
    }

    private static func mediaPart(_ part: JSON) -> [String: Any]? {
        guard let inline = part["inlineData"] as? JSON, let data = inline["data"] as? String else { return nil }
        let mime = (inline["mimeType"] as? String) ?? "image/jpeg"
        if mime.hasPrefix("video/") {
            return ["type": "video_url", "video_url": ["url": "data:\(mime);base64,\(data)"]]
        }
        return ["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(data)"]]
    }

    static func containsImage(_ messages: [[String: Any]]) -> Bool {
        messages.contains { message in
            ((message["content"] as? [[String: Any]]) ?? []).contains {
                ["image_url", "video_url"].contains($0["type"] as? String ?? "")
            }
        }
    }

    static func describe(screen jpeg: Data, about request: String) async throws -> String {
        let maxWidth = Config.visionMaxWidth(for: request)
        let scaled = resizeJPEG(jpeg, maxWidth: maxWidth)
        let system = "You describe a Mac screenshot for a voice assistant that cannot see it. Be brief and concrete: the front app, the window or page title, what the person is looking at, and any visible text they are likely to ask about. Under 80 words, plain sentences, no markdown."
        let ask = request.isEmpty ? "Describe the screen." : "The user said: \(request)\nDescribe what is on the screen that matters for that."
        var body = base(messages: [["role": "system", "content": system], imageMessage(scaled, caption: ask)], tools: [], maxTokens: 110, vision: true)
        body["temperature"] = 0.2
        body["stream"] = false
        let data = try await post(body, timeout: 60, vision: true)
        guard let reply = decodeJSON(data), let message = ((reply["choices"] as? [JSON])?.first)?["message"] as? JSON else {
            throw FridayError("The vision model returned an unreadable reply")
        }
        return stripThinking(flatten(message["content"]))
    }

    static func resizeJPEG(_ jpeg: Data, maxWidth: Double) -> Data {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Double,
              width > maxWidth else { return jpeg }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxWidth),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let out = NSBitmapImageRep(cgImage: thumb).representation(using: .jpeg, properties: [.compressionFactor: 0.65]) else {
            return jpeg
        }
        return out
    }

    static func prime(system: String, tools: [[String: Any]], lead: String = "Hi.") async throws {
        var body = base(messages: [["role": "system", "content": system], ["role": "user", "content": lead]], tools: tools, maxTokens: 1, vision: false)
        body["stream"] = false
        let started = Date()
        _ = try await post(body, timeout: 120, vision: false)
        Log.write("local: prompt cache primed in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    }

    static func imageMessage(_ jpeg: Data, caption: String) -> [String: Any] {
        ["role": "user", "content": [
            ["type": "text", "text": caption],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"]],
        ]]
    }

    static func base(messages: [[String: Any]], tools: [[String: Any]], maxTokens: Int, vision: Bool = false) -> [String: Any] {
        var request: [String: Any] = [
            "model": vision ? Config.localVisionModel : Config.localModel,
            "messages": messages,
            "max_tokens": maxTokens,
            "top_p": 0.8,
            "chat_template_kwargs": ["enable_thinking": Config.localThinking],
        ]
        if !tools.isEmpty { request["tools"] = tools }
        return request
    }

    private static func gemini(_ reply: JSON, json: Bool) throws -> JSON {
        guard let message = ((reply["choices"] as? [JSON])?.first)?["message"] as? JSON else {
            throw FridayError("The local model returned no message")
        }
        var text = flatten(message["content"])
        var calls = parseCalls(message["tool_calls"])
        if calls.isEmpty, text.contains("<tool_call") {
            let parsed = parseMarkup(text)
            text = parsed.clean
            calls = parsed.calls
        }
        text = stripThinking(text)
        if json { text = extractJSON(text) }
        var parts: [JSON] = []
        if !text.isEmpty { parts.append(["text": text]) }
        for call in calls { parts.append(["functionCall": call.asGemini]) }
        if parts.isEmpty { parts.append(["text": ""]) }
        return ["candidates": [["content": ["role": "model", "parts": parts]]]]
    }

    private static func flatten(_ content: Any?) -> String {
        if let text = content as? String { return text }
        if let list = content as? [JSON] { return list.compactMap { $0["text"] as? String }.joined() }
        return ""
    }

    static func parseCalls(_ raw: Any?) -> [ToolCall] {
        guard let list = raw as? [JSON] else { return [] }
        return list.enumerated().compactMap { index, entry in
            guard let function = entry["function"] as? JSON, let name = function["name"] as? String else { return nil }
            let arguments: JSON
            if let text = function["arguments"] as? String { arguments = decodeJSON(Data(text.utf8)) ?? [:] }
            else { arguments = (function["arguments"] as? JSON) ?? [:] }
            return ToolCall(id: nonEmpty(entry["id"]) ?? "call_\(index)", name: name, arguments: arguments)
        }
    }

    static func parseMarkup(_ text: String) -> (clean: String, calls: [ToolCall]) {
        var calls: [ToolCall] = []
        let blocks = matches(#"<tool_call>(.*?)(?:</tool_call>|$)"#, in: text)
        for (index, block) in blocks.enumerated() {
            let body = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if let object = decodeJSON(Data(body.utf8)), let name = object["name"] as? String {
                calls.append(ToolCall(id: "call_\(index)", name: name, arguments: (object["arguments"] as? JSON) ?? [:]))
            } else if let name = matches(#"<function=([^>\s]+)>"#, in: body).first {
                var arguments = JSON()
                for pair in pairs(#"<parameter=([^>\s]+)>\s*(.*?)\s*</parameter>"#, in: body) {
                    arguments[pair.0] = (try? JSONSerialization.jsonObject(with: Data(pair.1.utf8), options: [.fragmentsAllowed])) ?? pair.1
                }
                calls.append(ToolCall(id: "call_\(index)", name: name, arguments: arguments))
            }
        }
        let clean = text.range(of: "<tool_call").map { String(text[..<$0.lowerBound]) } ?? text
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        pairs(pattern, in: text).map(\.0)
    }

    private static func pairs(_ pattern: String, in text: String) -> [(String, String)] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).compactMap { match in
            guard match.numberOfRanges > 1, let first = Range(match.range(at: 1), in: text) else { return nil }
            let second = match.numberOfRanges > 2 ? Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? "" : ""
            return (String(text[first]), second)
        }
    }

    static func stripThinking(_ text: String) -> String {
        var result = text
        if let end = result.range(of: "</think>") { result = String(result[end.upperBound...]) }
        else if let start = result.range(of: "<think>") { result = String(result[..<start.lowerBound]) }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSON(_ text: String) -> String {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```") {
            body = body.drop(while: { $0 != "\n" }).dropFirst().description
            if let fence = body.range(of: "```", options: .backwards) { body = String(body[..<fence.lowerBound]) }
        }
        for (open, close) in [("{", "}"), ("[", "]")] {
            if let start = body.firstIndex(of: Character(open)), let end = body.lastIndex(of: Character(close)), start < end {
                return String(body[start...end])
            }
        }
        return body
    }

    static func stream(system: String, history: [[String: Any]], tools: [[String: Any]], maxTokens: Int = 400, timeout: Double = 120) -> AsyncThrowingStream<Delta, Error> {
        let vision = containsImage(history)
        return AsyncThrowingStream<Delta, Error> { continuation in
            let work = Task {
                do {
                    let allMessages = system.isEmpty ? history : [["role": "system", "content": system]] + history
                    var request = base(messages: allMessages, tools: tools, maxTokens: maxTokens, vision: vision)
                    request["stream"] = true
                    request["temperature"] = 0.7
                    var urlRequest = try prepare(request, timeout: timeout, vision: vision)
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, response) = try await session.bytes(for: urlRequest)
                    if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                        var detail = ""
                        for try await line in bytes.lines { detail += line }
                        throw FridayError("Local model server answered \(http.statusCode): \(detail.prefix(300))")
                    }
                    var filter = MarkupFilter()
                    var full = ""
                    var partial: [Int: (id: String, name: String, arguments: String)] = [:]
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let chunk = decodeJSON(Data(payload.utf8)),
                              let delta = ((chunk["choices"] as? [JSON])?.first)?["delta"] as? JSON else { continue }
                        if let text = delta["content"] as? String, !text.isEmpty {
                            full += text
                            let visible = filter.push(text)
                            if !visible.isEmpty { continuation.yield(.text(visible)) }
                        }
                        for entry in (delta["tool_calls"] as? [JSON]) ?? [] {
                            let index = (entry["index"] as? Int) ?? 0
                            var slot = partial[index] ?? ("", "", "")
                            if let id = entry["id"] as? String, !id.isEmpty { slot.id = id }
                            if let function = entry["function"] as? JSON {
                                if let name = function["name"] as? String { slot.name += name }
                                if let piece = function["arguments"] as? String { slot.arguments += piece }
                            }
                            partial[index] = slot
                        }
                    }
                    let tail = filter.finish()
                    if !tail.isEmpty { continuation.yield(.text(tail)) }
                    var calls = partial.keys.sorted().compactMap { index -> ToolCall? in
                        guard let slot = partial[index], !slot.name.isEmpty else { return nil }
                        return ToolCall(id: slot.id.isEmpty ? "call_\(index)" : slot.id, name: slot.name,
                                        arguments: decodeJSON(Data(slot.arguments.utf8)) ?? [:])
                    }
                    if calls.isEmpty, full.contains("<tool_call") { calls = parseMarkup(full).calls }
                    if !calls.isEmpty { continuation.yield(.calls(calls)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: friendly(error))
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    struct MarkupFilter {
        private enum Mode { case plain, thinking, markup }
        private var pending = ""
        private var mode = Mode.plain
        private static let markers = ["<tool_call", "<think>"]

        mutating func push(_ text: String) -> String {
            pending += text
            var out = ""
            while true {
                switch mode {
                case .thinking:
                    guard let end = pending.range(of: "</think>") else { pending = ""; return out }
                    pending = String(pending[end.upperBound...])
                    mode = .plain
                case .markup:
                    pending = ""
                    return out
                default:
                    let hit = Self.markers.compactMap { marker in pending.range(of: marker).map { (marker, $0) } }
                        .min { $0.1.lowerBound < $1.1.lowerBound }
                    if let (marker, range) = hit {
                        out += pending[..<range.lowerBound]
                        pending = String(pending[range.upperBound...])
                        mode = marker == "<think>" ? .thinking : .markup
                        continue
                    }
                    let keep = Self.markers.map { held(pending, marker: $0) }.max() ?? 0
                    out += pending.dropLast(keep)
                    pending = String(pending.suffix(keep))
                    return out
                }
            }
        }

        mutating func finish() -> String {
            defer { pending = "" }
            return mode == .plain ? pending : ""
        }

        private func held(_ text: String, marker: String) -> Int {
            for length in stride(from: min(marker.count - 1, text.count), to: 0, by: -1)
            where text.hasSuffix(String(marker.prefix(length))) { return length }
            return 0
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private static func prepare(_ body: [String: Any], timeout: Double, vision: Bool) throws -> URLRequest {
        var request = URLRequest(url: (vision ? Config.localVisionURL : Config.localURL).appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
        return request
    }

    private static func post(_ body: [String: Any], timeout: Double, vision: Bool) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: prepare(body, timeout: timeout, vision: vision))
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw FridayError("Local model server answered \(http.statusCode): \(String(data: data, encoding: .utf8)?.prefix(300) ?? "")")
            }
            return data
        } catch {
            throw friendly(error)
        }
    }

    private static func friendly(_ error: Error) -> Error {
        if error is FridayError || error is CancellationError { return error }
        if (error as? URLError)?.code == .cancelled { return CancellationError() }
        if let failure = error as? URLError, [.cannotConnectToHost, .networkConnectionLost, .cannotFindHost].contains(failure.code) {
            return FridayError("The local model server is not running. Start it in Friday > Local Models")
        }
        return error
    }

    static func isUp(vision: Bool = false) async -> Bool {
        var request = URLRequest(url: (vision ? Config.localVisionURL : Config.localURL).appendingPathComponent("models"))
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse).map { $0.statusCode < 400 } ?? false
    }

    private static func string(_ value: Any) -> String {
        String(data: encodeJSON(value), encoding: .utf8) ?? "{}"
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func describe(_ failure: Any) -> String {
        ((failure as? JSON)?["message"] as? String) ?? String(describing: failure)
    }
}
