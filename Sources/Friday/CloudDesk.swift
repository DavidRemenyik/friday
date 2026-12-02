import Foundation

struct CloudDesk: Sendable {
    static let turnLimit: Double = 6 * 3600

    @MainActor func turn(_ arguments: [String], folder: String) async -> Desk.Turn {
        do {
            let response = try await post(requestBody(arguments, folder: folder))
            if let changed = response["changedTarGz"] as? String, !changed.isEmpty {
                try? await Self.untar(base64: changed, into: folder)
            }
            var inner = (response["turn"] as? JSON) ?? [:]
            if let session = response["sessionId"] as? String { inner["threadId"] = session }
            let data = (try? JSONSerialization.data(withJSONObject: inner)) ?? Data("{}".utf8)
            return Desk.Turn(ProcessResult(status: 0, stdout: String(data: data, encoding: .utf8) ?? "{}", stderr: ""))
        } catch {
            return Desk.Turn(ProcessResult(status: 1, stdout: "", stderr: error.localizedDescription))
        }
    }

    private func requestBody(_ arguments: [String], folder: String) async throws -> JSON {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        switch arguments.first {
        case "start":
            var body: JSON = ["action": "start", "goal": arguments.count > 2 ? arguments[2] : "", "folderTarGz": try await Self.tar(folder: folder)]
            if let agent = value("--provider") { body["agent"] = agent }
            return body
        case "send":
            return ["action": "send", "sessionId": arguments[1], "message": arguments.count > 2 ? arguments[2] : ""]
        case "answer":
            var body: JSON = ["action": "answer", "sessionId": arguments[1], "requestId": value("--request") ?? ""]
            if let decision = value("--decision") {
                body["decision"] = decision
                if let feedback = value("--feedback") { body["feedback"] = feedback }
            } else if let answers = value("--answers"), let data = answers.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data) {
                body["answers"] = parsed
            }
            return body
        default:
            throw FridayError("Unsupported cloud action")
        }
    }

    private func post(_ body: JSON) async throws -> JSON {
        guard let gateway = Config.gatewayURL else { throw FridayError("Friday gateway is not configured.") }
        var request = URLRequest(url: gateway.appendingPathComponent("v1/cloud"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try await Account.shared.idToken())", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = CloudDesk.turnLimit
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = ((try? JSONSerialization.jsonObject(with: data)) as? JSON) ?? [:]
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw FridayError((json["error"] as? String) ?? "Cloud hand-off failed (\(http.statusCode)).")
        }
        return json
    }

    static func tar(folder: String) async throws -> String {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("friday-up-\(UUID().uuidString).tgz")
        defer { try? FileManager.default.removeItem(at: out) }
        let result = await Updater.runProcess("/usr/bin/tar", ["czf", out.path, "-C", folder, "."], timeout: 300)
        guard result.succeeded else { throw FridayError("Could not package the project folder.") }
        return try Data(contentsOf: out).base64EncodedString()
    }

    static func untar(base64: String, into folder: String) async throws {
        guard let data = Data(base64Encoded: base64) else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("friday-down-\(UUID().uuidString).tgz")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        _ = await Updater.runProcess("/usr/bin/tar", ["xzf", file.path, "-C", folder], timeout: 300)
    }
}
