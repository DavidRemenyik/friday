import AuthenticationServices
import FridayChat
import Security
import SwiftUI

@MainActor
final class Session: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var signedIn = Tokens.signedIn
    @Published private(set) var email = UserDefaults.standard.string(forKey: "email")
    @Published private(set) var waitlisted = false
    @Published var failure: String?
    @Published var asked = Settings.debug("ask")
    @Published var wantsVoice = false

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
        guard url.scheme == "friday" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            let matches = items.filter { $0.name == name }
            return matches.count == 1 ? matches[0].value : nil
        }
        if url.host == "ask" {
            asked = value("text") ?? ""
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

    func syncPreferences() async {
        guard signedIn else { return }
        let client = ContextClient(account: tokens)
        let local = FaceSettings.current()
        do {
            if let remote = try await client.preferences() {
                if remote.updated > local.updated {
                    FaceSettings.applyRemote(remote)
                    Settings.shared?.set(remote.color.rawValue, forKey: FaceSettings.colorKey)
                } else if local.updated > remote.updated {
                    let saved = try await client.savePreferences(local)
                    FaceSettings.applyRemote(saved)
                    Settings.shared?.set(saved.color.rawValue, forKey: FaceSettings.colorKey)
                }
            } else if local.updated > 0 {
                let saved = try await client.savePreferences(local)
                FaceSettings.applyRemote(saved)
                Settings.shared?.set(saved.color.rawValue, forKey: FaceSettings.colorKey)
            }
        } catch {
            NSLog("preferences sync failed: \(error.localizedDescription)")
        }
    }

    func pushPreferences() async {
        guard signedIn else { return }
        let local = FaceSettings.current()
        Settings.shared?.set(local.color.rawValue, forKey: FaceSettings.colorKey)
        do {
            let saved = try await ContextClient(account: tokens).savePreferences(local)
            FaceSettings.applyRemote(saved)
            Settings.shared?.set(saved.color.rawValue, forKey: FaceSettings.colorKey)
        } catch {
            NSLog("preferences push failed: \(error.localizedDescription)")
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}
