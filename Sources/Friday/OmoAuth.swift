import Foundation

enum OmoAuth {
    static var folder: URL { MCPRegistration.userHome.appendingPathComponent(".omo/agent") }
    private static let chatGPTProvider = "chatgpt-subscription"
    private static var file: URL { folder.appendingPathComponent("auth.json").resolvingSymlinksInPath() }

    static func entry(_ provider: String) -> JSON? {
        decodeJSON((try? Data(contentsOf: file)) ?? Data())?[provider] as? JSON
    }

    static var googleKey: String? {
        guard let entry = entry("google"), entry["type"] as? String == "api_key",
              let key = (entry["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.hasPrefix("$"), !key.hasPrefix("!") else { return nil }
        return key
    }

    struct ChatGPT: Sendable {
        let access: String
        let refresh: String
        let accountID: String
        let expires: Double

        init?(_ entry: JSON?) {
            guard let entry, entry["type"] as? String == "oauth",
                  let access = entry["access"] as? String, !access.isEmpty,
                  let refresh = entry["refresh"] as? String, !refresh.isEmpty,
                  let accountID = entry["accountId"] as? String, !accountID.isEmpty,
                  let expires = entry["expires"] as? Double else { return nil }
            self.access = access
            self.refresh = refresh
            self.accountID = accountID
            self.expires = expires
        }

        func needsRenewal(now: Date = Date()) -> Bool {
            let segment = access.split(separator: ".").dropFirst().first.map(String.init) ?? ""
            var base64 = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            let exp = Data(base64Encoded: base64).flatMap(decodeJSON)?["exp"] as? Double
            return min(expires / 1000, exp ?? .infinity) <= now.timeIntervalSince1970 + 60
        }
    }

    static var chatGPT: ChatGPT? { ChatGPT(entry(chatGPTProvider)) }

    static var claudeConfig: URL? { claudeConfig(entry("anthropic-subscription"), folder: folder) }

    static func claudeConfig(_ entry: JSON?, folder: URL) -> URL? {
        guard let entry, entry["type"] as? String == "oauth", let accounts = entry["accounts"] as? [JSON] else { return nil }
        for account in accounts where account["signInRequired"] == nil {
            guard let id = account["dirId"] as? String, !id.isEmpty, id != ".", id != "..", !id.contains("/"),
                  !id.contains("\0") else { continue }
            return folder.appendingPathComponent("anthropic-subscription-claude", isDirectory: true)
                .appendingPathComponent(id, isDirectory: true)
        }
        return nil
    }

    static func chatGPTCredentials() async throws -> ChatGPT {
        let missing = FridayError("Sign in to ChatGPT in omo first.")
        guard let current = chatGPT else { throw missing }
        guard current.needsRenewal() else { return current }
        let file = self.file
        let lock = file.path + ".lock"
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        let fm = FileManager.default
        while true {
            try Task.checkCancellation()
            if mkdir(lock, 0o700) == 0 { break }
            guard errno == EEXIST else { throw FridayError("Could not lock omo's sign-ins.") }
            if let modified = (try? fm.attributesOfItem(atPath: lock))?[.modificationDate] as? Date,
               Date().timeIntervalSince(modified) > 10, rmdir(lock) == 0 { continue }
            guard clock.now < deadline else { throw FridayError("omo's sign-ins are busy. Try again.") }
            try await Task.sleep(for: .milliseconds(100))
        }
        let owner = (try? fm.attributesOfItem(atPath: lock))?[.systemFileNumber] as? UInt64
        func ownsLock() -> Bool {
            owner != nil && owner == (try? fm.attributesOfItem(atPath: lock))?[.systemFileNumber] as? UInt64
        }
        defer { if ownsLock() { _ = rmdir(lock) } }
        guard let latest = ChatGPT(decodeJSON(try Data(contentsOf: file))?[chatGPTProvider] as? JSON) else { throw missing }
        guard latest.needsRenewal() else { return latest }

        var request = URLRequest(url: Config.omoChatGPTTokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = encodeJSON([
            "grant_type": "refresh_token", "refresh_token": latest.refresh,
            "client_id": "app_EMoamEEZ73f0CkXaXp7hrann",
        ])
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200, let reply = decodeJSON(data),
              let access = reply["access_token"] as? String, !access.isEmpty,
              let lifetime = reply["expires_in"] as? Double, lifetime > 0 else {
            throw FridayError("Could not renew ChatGPT sign-in. Check your sign-in in omo.", status: status)
        }
        guard ownsLock() else { throw FridayError("Lost the lock on omo's sign-ins.") }
        return try writeChatGPT(file: file, access: access, refresh: reply["refresh_token"] as? String ?? latest.refresh,
                                expires: (Date().timeIntervalSince1970 + lifetime) * 1000)
    }

    static func writeChatGPT(file: URL, access: String, refresh: String, expires: Double) throws -> ChatGPT {
        let data = try Data(contentsOf: file)
        guard var entry = decodeJSON(data)?[chatGPTProvider] as? JSON,
              var source = String(data: data, encoding: .utf8) else {
            throw FridayError("Could not read ChatGPT sign-in in omo.")
        }
        entry["access"] = access
        entry["refresh"] = refresh
        entry["expires"] = expires
        let tokens = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*"|[{}\[\]:,]"#)
        var depth = 0
        var previous = ""
        var target = false
        var start: String.Index?
        for token in tokens.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(token.range, in: source) else { continue }
            switch source[range] {
            case ":" where depth == 1: target = previous == "\"\(chatGPTProvider)\""
            case "{", "[":
                if depth == 1, target { start = range.lowerBound; target = false }
                depth += 1
            case "}", "]":
                depth -= 1
                if depth == 1, let start, let updated = ChatGPT(entry) {
                    source.replaceSubrange(start..<range.upperBound, with: String(decoding: encodeJSON(entry), as: UTF8.self))
                    let output = Data(source.utf8)
                    let fm = FileManager.default
                    let scratch = file.deletingLastPathComponent().appendingPathComponent(".auth-\(UUID())")
                    defer { try? fm.removeItem(at: scratch) }
                    guard fm.createFile(atPath: scratch.path, contents: output, attributes: [.posixPermissions: 0o600]),
                          rename(scratch.path, file.path) == 0 else {
                        throw FridayError("Could not save renewed ChatGPT sign-in in omo.")
                    }
                    return updated
                }
            case "," where depth == 1: target = false
            default: break
            }
            previous = String(source[range])
        }
        throw FridayError("Could not update ChatGPT sign-in in omo.")
    }
}
