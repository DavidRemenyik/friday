import Foundation

enum Vertex {
    static func generate(model: String, body: JSON, timeout: Double = 120) async throws -> JSON {
        let data = try await Account.shared.request("generate", body: encodeJSON(["model": model, "body": body]), timeout: timeout)
        guard let reply = decodeJSON(data) else {
            throw FridayError("Friday gateway returned an unreadable reply")
        }
        return reply
    }

    static func stream(model: String, body: JSON, timeout: Double = 120, onText: @MainActor (String) -> Void) async throws -> JSON {
        let bytes = try await Account.shared.stream("generate", body: encodeJSON(["model": model, "body": body, "stream": true]), timeout: timeout)
        var parts: [JSON] = []
        for try await line in bytes.lines {
            guard line.hasPrefix("data:"), let chunk = decodeJSON(Data(line.dropFirst(5).utf8)) else { continue }
            try check(chunk, model)
            let new = content(of: chunk)?["parts"] as? [JSON] ?? []
            parts += new
            let piece = text(of: ["parts": new])
            if !piece.isEmpty { await onText(piece) }
        }
        return ["role": "model", "parts": parts]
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

    static func structured(model: String, instruction: String, prompt: String, images: [Data] = [], timeout: Double = 120) async throws -> JSON {
        let parts: [JSON] = [["text": prompt]] + images.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]] }
        let reply = try await generate(model: model, body: [
            "systemInstruction": ["parts": [["text": instruction]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["responseMimeType": "application/json"],
        ], timeout: timeout)
        let raw = text(of: content(of: reply))
        guard let parsed = decodeJSON(Data(raw.utf8)) else {
            throw FridayError("Vertex \(model) did not return JSON: \(raw.prefix(200))")
        }
        return parsed
    }
}
