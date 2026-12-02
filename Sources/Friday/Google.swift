import Foundation

enum Vertex {
    static func generate(model: String, body: JSON, timeout: Double = 120) async throws -> JSON {
        let snapshot = await Provider.shared.snapshot()
        return try await Provider.generate(snapshot: snapshot, model: model, body: body, timeout: timeout)
    }

    static func stream(model: String, body: JSON, timeout: Double = 120, onText: @MainActor (String) -> Void) async throws -> JSON {
        var parts: [JSON] = []
        for try await data in chunks(model: model, body: body, timeout: timeout) {
            guard let chunk = decodeJSON(data) else { continue }
            try check(chunk, model)
            let new = content(of: chunk)?["parts"] as? [JSON] ?? []
            parts += new
            let piece = text(of: ["parts": new])
            if !piece.isEmpty { await onText(piece) }
        }
        return ["role": "model", "parts": parts]
    }

    static func chunks(model: String, body: JSON, timeout: Double = 120) -> AsyncThrowingStream<Data, Error> {
        let request = encodeJSON(["model": model, "body": body, "stream": true])
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let snapshot = await Provider.shared.snapshot()
                    if snapshot.backend == .cloud && !snapshot.isLocal {
                        let bytes = try await Account.shared.stream("generate", body: request, timeout: timeout)
                        for try await line in bytes.lines where line.hasPrefix("data:") {
                            continuation.yield(Data(line.dropFirst(5).utf8))
                        }
                    } else {
                        let body = (decodeJSON(request)?["body"] as? JSON) ?? [:]
                        for try await data in Provider.streamEvents(snapshot: snapshot, model: model, body: body, timeout: timeout) {
                            continuation.yield(data)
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

    private static func check(_ reply: JSON, _ model: String) throws {
        if let failure = reply["error"] as? JSON {
            throw FridayError("\(model): \(failure["message"] as? String ?? "unknown error")")
        }
    }

    static func content(of reply: JSON) -> JSON? {
        (reply["candidates"] as? [JSON])?.first?["content"] as? JSON
    }

    static func text(of content: JSON?) -> String {
        let parts = (content?["parts"] as? [JSON]) ?? []
        return parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
    }

    static func extractJSON(_ raw: String) -> JSON? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = decodeJSON(Data(trimmed.utf8)) { return parsed }
        var cleaned = trimmed
        if cleaned.hasPrefix("```") {
            if let nl = cleaned.firstIndex(of: "\n") { cleaned = String(cleaned[cleaned.index(after: nl)...]) }
            if let fence = cleaned.range(of: "```", options: .backwards) { cleaned = String(cleaned[..<fence.lowerBound]) }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = decodeJSON(Data(cleaned.utf8)) { return parsed }
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end {
            return decodeJSON(Data(cleaned[start...end].utf8))
        }
        return nil
    }

    static func structured(model: String, instruction: String, prompt: String, images: [Data] = [], timeout: Double = 120) async throws -> JSON {
        let parts: [JSON] = [["text": prompt]] + images.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]] }
        let reply = try await generate(model: model, body: [
            "systemInstruction": ["parts": [["text": instruction]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["responseMimeType": "application/json"],
        ], timeout: timeout)
        let raw = text(of: content(of: reply))
        guard let parsed = extractJSON(raw) else {
            throw FridayError("Model \(model) did not return JSON: \(raw.prefix(200))")
        }
        return parsed
    }
}
