import Foundation

enum OmoAuth {
    static var folder: URL { MCPRegistration.userHome.appendingPathComponent(".omo/agent") }

    static func entry(_ provider: String) -> JSON? {
        decodeJSON((try? Data(contentsOf: folder.appendingPathComponent("auth.json"))) ?? Data())?[provider] as? JSON
    }

    static var googleKey: String? {
        guard let entry = entry("google"), entry["type"] as? String == "api_key",
              let key = (entry["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.hasPrefix("$"), !key.hasPrefix("!") else { return nil }
        return key
    }
}
