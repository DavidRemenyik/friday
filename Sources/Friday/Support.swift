import Foundation
import FridayChat

typealias JSON = [String: Any]

struct FridayError: LocalizedError {
    let message: String
    var status: Int?
    init(_ message: String, status: Int? = nil) {
        self.message = message
        self.status = status
    }
    var errorDescription: String? { message }
}

func encodeJSON(_ value: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8)
}

func decodeJSON(_ data: Data) -> JSON? {
    (try? JSONSerialization.jsonObject(with: data)) as? JSON
}

enum Config {
    static let defaultGatewayURL = "https://gateway.friday.vastveit.dev"
    static let defaultContextURL = "https://context.friday.vastveit.dev"
    static let defaultTestFlightURL = "https://testflight.apple.com/join/wg38agYN"
    static let defaultUpdateURL = "https://friday.vastveit.dev/download/latest.json"
    static let defaultRepoURL = "https://github.com/kristianvast/friday"
    static let defaultTeamID = "CVJWS3US42"
    static let defaultFirebaseAPIKey = "AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54"

    static var gatewayURL: URL? {
        serviceURL("gatewayURL", plist: "FridayGatewayURL", fallback: defaultGatewayURL)
    }

    static var contextURL: URL? {
        serviceURL("contextURL", plist: "FridayContextURL", fallback: defaultContextURL)
    }

    static var testFlightURL: URL? {
        serviceURL("testFlightURL", plist: "FridayTestFlightURL", fallback: defaultTestFlightURL)
    }

    static var updateURL: URL? {
        serviceURL("updateURL", plist: "FridayUpdateURL", fallback: defaultUpdateURL)
    }

    static var repoURL: String {
        (Bundle.main.object(forInfoDictionaryKey: "FridayRepoURL") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? defaultRepoURL
    }

    static var expectedTeamID: String {
        (Bundle.main.object(forInfoDictionaryKey: "FridayTeamID") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? defaultTeamID
    }

    static var customGatewayURL: String {
        get { UserDefaults.standard.string(forKey: "gatewayURL") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "gatewayURL") }
            else { UserDefaults.standard.set(trimmed, forKey: "gatewayURL") }
        }
    }

    static var customFirebaseAPIKey: String {
        get { UserDefaults.standard.string(forKey: "firebaseAPIKey") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "firebaseAPIKey") }
            else { UserDefaults.standard.set(trimmed, forKey: "firebaseAPIKey") }
        }
    }

    static var usingCustomGateway: Bool { !customGatewayURL.isEmpty }

    static func validServiceURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        return parts.url
    }

    #if DEBUG
    static let contextTestOverrides = true
    #else
    static let contextTestOverrides = false
    #endif

    static let sealed = SealedCloud(services: sealedServices, jwks: contextTestOverrides
        ? UserDefaults.standard.string(forKey: "attestationJWKS").flatMap(URL.init(string:)) : nil)

    private static var sealedServices: [SealedService] {
        func official(_ plist: String, _ fallback: String) -> URL? {
            ((Bundle.main.object(forInfoDictionaryKey: plist) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallback).flatMap(validServiceURL)
        }
        func digests(_ name: String) -> Set<String> {
            if contextTestOverrides, let list = UserDefaults.standard.stringArray(forKey: "\(name)Digests") { return Set(list) }
            return SealedService.released(name)
        }
        let gateways = [official("FridayGatewayURL", defaultGatewayURL)] + (contextTestOverrides ? [gatewayURL] : [])
        let contexts = [official("FridayContextURL", defaultContextURL)] + (contextTestOverrides ? [contextURL] : [])
        return gateways.compactMap { $0.map { SealedService(base: $0, digests: digests("gateway")) } }
            + contexts.compactMap { $0.map { SealedService(base: $0, digests: digests("context")) } }
    }

    private static func serviceURL(_ key: String, plist: String, fallback: String? = nil) -> URL? {
        let candidate = UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 }
            ?? (Bundle.main.object(forInfoDictionaryKey: plist) as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? fallback
        return candidate.flatMap(validServiceURL)
    }

    static var firebaseAPIKey: String? {
        let key = UserDefaults.standard.string(forKey: "firebaseAPIKey").flatMap { $0.isEmpty ? nil : $0 }
            ?? (Bundle.main.object(forInfoDictionaryKey: "FirebaseAPIKey") as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? defaultFirebaseAPIKey
        return key.isEmpty ? nil : key
    }

    @MainActor static var signedIn: Bool { gatewayURL != nil && Account.shared.isSignedIn }
    @MainActor static var ready: Bool { Provider.shared.isReady }

    static func visionMaxWidth(for request: String) -> Double {
        let lower = request.lowercased()
        let detailKeywords = [
            "read", "error", "code", "text", "line", "click", "button",
            "small", "tiny", "number", "table", "email", "message",
            "diff", "log", "terminal", "url", "link", "type", "spell",
        ]
        return detailKeywords.contains { lower.contains($0) } ? 1024 : 768
    }

    static let home: URL = {
        let base: URL
        if let override = ProcessInfo.processInfo.environment["FRIDAY_HOME"], !override.isEmpty {
            base = URL(fileURLWithPath: override)
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Friday")
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static var voice: String {
        get { UserDefaults.standard.string(forKey: "voice") ?? "Aoede" }
        set { UserDefaults.standard.set(newValue, forKey: "voice") }
    }

    static var appLanguage: String {
        get { UserDefaults.standard.string(forKey: "appLanguage") ?? "en" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed.isEmpty ? "en" : trimmed, forKey: "appLanguage")
        }
    }

    static var voiceLanguage: String {
        get { UserDefaults.standard.string(forKey: "voiceLanguage") ?? "auto" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed.isEmpty ? "auto" : trimmed, forKey: "voiceLanguage")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static var spokenLanguage: String {
        voiceLanguage.lowercased() == "auto" ? appLanguage : voiceLanguage
    }

    static func languageName(for code: String) -> String? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "auto" else { return nil }
        return Locale(identifier: "en").localizedString(forIdentifier: trimmed) ?? trimmed
    }

    static var showInDock: Bool {
        get { UserDefaults.standard.bool(forKey: "showInDock") }
        set { UserDefaults.standard.set(newValue, forKey: "showInDock") }
    }

    static let wakeChanged = Notification.Name("FridayWakeChanged")
    static let defaultWakePhrase = "Hey Friday"

    static var launchAtLogin: Bool {
        get { UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "launchAtLogin") }
    }

    static var githubUsername: String {
        get { UserDefaults.standard.string(forKey: "githubUsername") ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: "githubUsername") }
            else { UserDefaults.standard.set(trimmed, forKey: "githubUsername") }
        }
    }

    static var skippedUpdateBuild: Int {
        get { UserDefaults.standard.integer(forKey: "skippedUpdateBuild") }
        set { UserDefaults.standard.set(newValue, forKey: "skippedUpdateBuild") }
    }

    static var wakeWord: Bool {
        get { UserDefaults.standard.object(forKey: "wakeWord") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "wakeWord")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static var relayAutomatic: Bool {
        get { UserDefaults.standard.bool(forKey: "relayAutomatic") }
        set { UserDefaults.standard.set(newValue, forKey: "relayAutomatic") }
    }

    static var agentsPath: String {
        get { UserDefaults.standard.string(forKey: "deskPath") ?? "~/projects/friday-desktop" }
        set { UserDefaults.standard.set(newValue, forKey: "deskPath") }
    }

    static var agentsHome: String {
        UserDefaults.standard.string(forKey: "deskHome") ?? "~/.friday-agents"
    }

    static var agentBridgeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "agentBridgeEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "agentBridgeEnabled") }
    }

    static var agentIdleThresholdSeconds: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: "agentIdleThresholdSeconds")
            return stored > 0 ? stored : 120
        }
        set { UserDefaults.standard.set(max(15, newValue), forKey: "agentIdleThresholdSeconds") }
    }

    static var phoneFallbackSeconds: TimeInterval {
        get {
            let stored = UserDefaults.standard.double(forKey: "phoneFallbackSeconds")
            return stored > 0 ? stored : 45
        }
        set { UserDefaults.standard.set(max(5, newValue), forKey: "phoneFallbackSeconds") }
    }

    static var wakePhrase: String {
        get { UserDefaults.standard.string(forKey: "wakePhrase") ?? defaultWakePhrase }
        set {
            let phrase = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(phrase.isEmpty ? defaultWakePhrase : phrase, forKey: "wakePhrase")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static let defaultWriterEditRules = """
        - scope selection (text is highlighted, from a tap or the edit bar): replace; text is the rewritten highlight only,
          following the instruction if one is given.
        - scope edit: replace; text is the whole draft changed as the instruction says, or the text the instruction asks
          for when the field is empty.
        - Write the way the user would type it: plain, simple words in their own tone, never more formal, longer or more
          polished than asked.
        """
    static let defaultWriterTapRules = """
        - scope ask: replace; text is the answer to the /f line and replaces that line only.
        - scope reply: replace; text is the user's next reply to the conversation, message or page shown in window or the
          image. When no message is waiting, answer the latest visible one, or write the user's likely next message for
          what is on screen. Leave out any fact you cannot see instead of inventing it.
        - scope draft and the field is a request to you (a message addressed to Friday, or an instruction describing text
          to produce): replace; text is the requested text.
        - scope draft and draft_ends_unfinished is true: insert; text is only the words that finish the sentence the user
          started, beginning with a space if one is needed. Do not repeat, correct or rephrase what is written.
        - scope draft otherwise: replace; text is the same draft with spelling, grammar and clarity fixed. Ambiguous cases
          are drafts.
        - Sound like the user: plain, simple words in their own tone, never more formal or polished than they write.
        """
    static var writerEditRules: String {
        get { UserDefaults.standard.string(forKey: "writerEditRules") ?? defaultWriterEditRules }
        set { storeRules(newValue, default: defaultWriterEditRules, key: "writerEditRules") }
    }
    static var writerTapRules: String {
        get { UserDefaults.standard.string(forKey: "writerTapRules") ?? defaultWriterTapRules }
        set { storeRules(newValue, default: defaultWriterTapRules, key: "writerTapRules") }
    }
    private static func storeRules(_ rules: String, default fallback: String, key: String) {
        let trimmed = rules.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == fallback { UserDefaults.standard.removeObject(forKey: key) }
        else { UserDefaults.standard.set(trimmed, forKey: key) }
    }

    enum SpeechEngine: String, CaseIterable, Identifiable {
        case parakeet, apple
        var id: String { rawValue }
        var label: String { self == .parakeet ? "Parakeet" : "Apple" }
    }

    static var speechEngine: SpeechEngine {
        get { UserDefaults.standard.string(forKey: "speechEngine").flatMap(SpeechEngine.init) ?? .parakeet }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "speechEngine")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
    }

    static let liveModel = "gemini-4-live"
    static let workerModel = "gemini-4-hydrogen"
    static let drawModel = "gemini-3.8-flash"
    static let memoryModel = "gemini-3.5-flash-lite"
    static let subagentModel = "gemini-4-neon"
    static let writerModel = "gemini-3.5-flash-lite"
    static let voices = ["Aoede", "Kore", "Leda", "Puck", "Charon", "Fenrir"]
}

enum Log {
    private static let queue = DispatchQueue(label: "friday.log")
    private static let file: FileHandle? = {
        let url = Config.home.appendingPathComponent("friday.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        return handle
    }()
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ text: String) {
        queue.sync {
            let line = Data("\(formatter.string(from: Date())) \(text)\n".utf8)
            FileHandle.standardError.write(line)
            file?.write(line)
        }
    }
}

enum Addon: String, CaseIterable, Identifiable {
    case agents

    var id: String { rawValue }
    var key: String { "agentBridgeEnabled" }
    var defaultAdded: Bool { true }
    var added: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? defaultAdded }
    var name: String { "Agent Sessions" }
    var summary: String { "Your open coding agents by Friday's eyes: their questions, finishes and follow-ups." }
}
