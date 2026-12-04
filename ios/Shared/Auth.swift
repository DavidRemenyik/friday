import FridayChat
import Foundation
import Security

enum Settings {
    static let group = "group.com.kristianvastveit.friday"
    static let shared = UserDefaults(suiteName: group)
    static let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    private static let debugKeys = ["idToken", "gatewayURL", "contextURL"]

    static func url(_ name: String, plist: String) -> URL {
        if let value = debug(name), let url = URL(string: value) { return url }
        return URL(string: Bundle.main.object(forInfoDictionaryKey: plist) as? String ?? "")!
    }

    static func debug(_ name: String) -> String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: name) ?? (debugKeys.contains(name) ? shared?.string(forKey: name) : nil)
        #else
        return nil
        #endif
    }

    static func mirrorDebugOverrides() {
        #if DEBUG
        for key in debugKeys { shared?.set(UserDefaults.standard.string(forKey: key), forKey: key) }
        #endif
    }

    static var testToken: String? { debug("idToken") }

    static let sealed = SealedCloud(services: [
        SealedService(base: url("gatewayURL", plist: "FridayGatewayURL"), digests: SealedService.released("gateway")),
        SealedService(base: url("contextURL", plist: "FridayContextURL"), digests: SealedService.released("context")),
    ])
}

enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.kristianvastveit.friday",
        kSecAttrAccount as String: "refreshToken",
    ]

    static var refreshToken: String? {
        get {
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &item)
            return status == errSecSuccess ? (item as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            SecItemAdd(query.merging([
                kSecValueData as String: Data(newValue.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            ]) { $1 } as CFDictionary, nil)
        }
    }
}

actor Tokens: ChatAccount {
    nonisolated let gatewayURL = Settings.url("gatewayURL", plist: "FridayGatewayURL")
    nonisolated let contextURL = Settings.url("contextURL", plist: "FridayContextURL")
    nonisolated var session: URLSession { Settings.sealed.session }
    private var cached: (token: String, expires: Date)?
    private var refreshing: Task<Reply, Error>?

    static var signedIn: Bool { Settings.testToken != nil || Keychain.refreshToken != nil }

    func reset() {
        cached = nil
        refreshing?.cancel()
        refreshing = nil
    }

    func idToken() async throws -> String {
        if let token = Settings.testToken { return token }
        if let cached, cached.expires > Date().addingTimeInterval(60) { return cached.token }
        if let refreshing { return try await refreshing.value.id_token }
        guard let refreshToken = Keychain.refreshToken else { throw ChatError("Sign in to Friday first") }
        let task = Task { try await Self.exchange(refreshToken) }
        refreshing = task
        defer { refreshing = nil }
        let reply = try await task.value
        if reply.refresh_token != refreshToken { Keychain.refreshToken = reply.refresh_token }
        cached = (reply.id_token, Date().addingTimeInterval(Double(reply.expires_in) ?? 0))
        return reply.id_token
    }

    private struct Reply: Decodable {
        let id_token: String
        let refresh_token: String
        let expires_in: String
    }

    private static func exchange(_ token: String) async throws -> Reply {
        let key = Bundle.main.object(forInfoDictionaryKey: "FirebaseAPIKey") as? String ?? ""
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(key)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token"), URLQueryItem(name: "refresh_token", value: token)]
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ChatError("Your sign-in ended. Sign in again.") }
        return try JSONDecoder().decode(Reply.self, from: data)
    }
}
