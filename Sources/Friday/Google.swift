import Foundation

actor GoogleAuth {
    static let shared = GoogleAuth()
    private var cached: (token: String, expires: Date)?

    func token() async throws -> String {
        if let cached, cached.expires > Date().addingTimeInterval(120) { return cached.token }
        let file = Config.gcloudDirectory.appendingPathComponent("application_default_credentials.json")
        guard let data = try? Data(contentsOf: file), let credentials = decodeJSON(data),
              let clientID = credentials["client_id"] as? String,
              let clientSecret = credentials["client_secret"] as? String,
              let refreshToken = credentials["refresh_token"] as? String
        else {
            throw FridayError("No gcloud user credentials found. Run: gcloud auth application-default login")
        }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "client_secret", value: clientSecret),
            URLQueryItem(name: "refresh_token", value: refreshToken),
        ]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (body, _) = try await URLSession.shared.data(for: request)
        guard let reply = decodeJSON(body), let token = reply["access_token"] as? String else {
            let detail = String(data: body, encoding: .utf8) ?? ""
            throw FridayError("Google sign-in refresh failed: \(detail.prefix(200)). Run: gcloud auth application-default login")
        }
        let lifetime = (reply["expires_in"] as? Double) ?? 3000
        cached = (token, Date().addingTimeInterval(lifetime))
        return token
    }
}

enum Vertex {
    static func generate(model: String, body: JSON, timeout: Double = 120) async throws -> JSON {
        if await Config.mode == .local { return try await LocalLLM.generate(body: body, timeout: timeout) }
        if await Config.mode == .account {
            let data = try await Account.shared.request("generate", body: encodeJSON(["model": model, "body": body]), timeout: timeout)
            guard let reply = decodeJSON(data) else {
                throw FridayError("Friday gateway returned an unreadable reply")
            }
            return reply
        }
        let (data, _) = try await URLSession.shared.data(for: request(model, "generateContent", body, timeout))
        guard let reply = decodeJSON(data) else {
            throw FridayError("Vertex \(model) returned an unreadable reply")
        }
        try check(reply, model)
        return reply
    }

    static func stream(model: String, body: JSON, timeout: Double = 120, onText: @MainActor (String) -> Void) async throws -> JSON {
        let bytes: URLSession.AsyncBytes
        if await Config.mode == .account {
            bytes = try await Account.shared.stream("generate", body: encodeJSON(["model": model, "body": body, "stream": true]), timeout: timeout)
        } else {
            let (reply, response) = try await URLSession.shared.bytes(for: request(model, "streamGenerateContent?alt=sse", body, timeout))
            if (response as? HTTPURLResponse)?.statusCode != 200 {
                var data = Data()
                for try await byte in reply { data.append(byte) }
                try check(decodeJSON(data) ?? [:], model)
                throw FridayError("Vertex \(model) stream failed")
            }
            bytes = reply
        }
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

    private static func request(_ model: String, _ method: String, _ body: JSON, _ timeout: Double) async throws -> URLRequest {
        let token = try await GoogleAuth.shared.token()
        let address = "https://aiplatform.googleapis.com/v1/projects/\(Config.project)/locations/global/publishers/google/models/\(model):\(method)"
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Config.project, forHTTPHeaderField: "x-goog-user-project")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON(body)
        return request
    }

    private static func check(_ reply: JSON, _ model: String) throws {
        if let failure = reply["error"] as? JSON {
            throw FridayError("Vertex \(model): \(failure["message"] as? String ?? "unknown error")")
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
