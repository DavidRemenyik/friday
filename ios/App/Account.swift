import AuthenticationServices
import FridayChat
import Security
import SwiftUI

enum Settings {
    static func url(_ name: String, plist: String) -> URL {
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: name), let url = URL(string: value) { return url }
        #endif
        return URL(string: Bundle.main.object(forInfoDictionaryKey: plist) as? String ?? "")!
    }

    static func debug(_ name: String) -> String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: name)
        #else
        return nil
        #endif
    }

    static var testToken: String? { debug("idToken") }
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
    private var cached: (token: String, expires: Date)?
    private var refreshing: Task<Reply, Error>?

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

@MainActor
final class Session: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var signedIn = Settings.testToken != nil || Keychain.refreshToken != nil
    @Published private(set) var email = UserDefaults.standard.string(forKey: "email")
    @Published private(set) var waitlisted = false
    @Published var failure: String?
    @Published var asked = Settings.debug("ask")

    let tokens = Tokens()
    private var pendingState: String?
    private var web: ASWebAuthenticationSession?

    func signIn() {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess,
              var address = URLComponents(url: tokens.gatewayURL.appendingPathComponent("signin"), resolvingAgainstBaseURL: false) else { return }
        let state = bytes.map { String(format: "%02x", $0) }.joined()
        address.queryItems = [URLQueryItem(name: "state", value: state)]
        pendingState = state
        let web = ASWebAuthenticationSession(url: address.url!, callback: .customScheme("friday")) { [weak self] url, _ in
            Task { @MainActor in
                if let url { self?.handle(url) }
            }
        }
        web.presentationContextProvider = self
        web.start()
        self.web = web
    }

    func handle(_ url: URL) {
        guard url.scheme == "friday", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        if url.host == "ask" {
            asked = value("text")
            return
        }
        guard url.host == "auth" else { return }
        guard let pendingState, value("state") == pendingState, let token = value("refresh_token"), !token.isEmpty else {
            failure = "That sign-in did not start on this iPhone. Try again."
            return
        }
        self.pendingState = nil
        Keychain.refreshToken = token
        email = value("email")
        UserDefaults.standard.set(email, forKey: "email")
        failure = nil
        signedIn = true
        Task {
            await tokens.reset()
            await checkAccess()
        }
    }

    func signOut() {
        Keychain.refreshToken = nil
        UserDefaults.standard.removeObject(forKey: "email")
        email = nil
        signedIn = false
        waitlisted = false
        Task { await tokens.reset() }
    }

    func checkAccess() async {
        guard signedIn else { return }
        do {
            var request = URLRequest(url: tokens.gatewayURL.appendingPathComponent("v1/access"))
            request.httpMethod = "POST"
            request.setValue("Bearer \(try await tokens.idToken())", forHTTPHeaderField: "Authorization")
            let (data, _) = try await URLSession.shared.data(for: request)
            let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            waitlisted = reply?["access"] as? String == "waitlist"
        } catch {
            failure = error.localizedDescription
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}
