import Foundation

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
    enum Mode { case account, developer }

    static var gatewayURL: URL? {
        serviceURL("gatewayURL", plist: "FridayGatewayURL")
    }

    static var contextURL: URL? {
        serviceURL("contextURL", plist: "FridayContextURL", fallback: "https://context.friday.vastveit.dev")
    }

    #if DEBUG
    static let contextTestOverrides = true
    #else
    static let contextTestOverrides = false
    #endif

    static var contextAttestationJWKS: URL? {
        guard contextTestOverrides else { return nil }
        return UserDefaults.standard.string(forKey: "contextAttestationJWKS").flatMap(URL.init(string:))
    }

    static var contextDigests: Set<String> {
        let override = contextTestOverrides ? UserDefaults.standard.object(forKey: "contextDigests") : nil
        let value = override ?? Bundle.main.object(forInfoDictionaryKey: "FridayContextDigests")
        if let list = value as? [String] { return Set(list) }
        return Set((value as? String ?? "").split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init))
    }

    private static func serviceURL(_ key: String, plist: String, fallback: String? = nil) -> URL? {
        guard let value = UserDefaults.standard.string(forKey: key)
                ?? Bundle.main.object(forInfoDictionaryKey: plist) as? String ?? fallback,
              let parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        return parts.url
    }

    static var firebaseAPIKey: String? {
        let key = UserDefaults.standard.string(forKey: "firebaseAPIKey")
            ?? Bundle.main.object(forInfoDictionaryKey: "FirebaseAPIKey") as? String
        return key.flatMap { $0.isEmpty ? nil : $0 }
    }

    @MainActor static var mode: Mode? {
        if gatewayURL != nil, Account.shared.isSignedIn { return .account }
        return project.isEmpty ? nil : .developer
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

    static let gcloudDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/gcloud")

    static let project: String = {
        if let saved = UserDefaults.standard.string(forKey: "project"), !saved.isEmpty { return saved }
        let configFile = gcloudDirectory.appendingPathComponent("configurations/config_default")
        if let text = try? String(contentsOf: configFile, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2, pair[0] == "project" { return pair[1] }
            }
        }
        return ""
    }()

    static var voice: String {
        get { UserDefaults.standard.string(forKey: "voice") ?? "Aoede" }
        set { UserDefaults.standard.set(newValue, forKey: "voice") }
    }

    static let wakeChanged = Notification.Name("FridayWakeChanged")
    static let defaultWakePhrase = "Hey Friday"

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

    static var wakePhrase: String {
        get { UserDefaults.standard.string(forKey: "wakePhrase") ?? defaultWakePhrase }
        set {
            let phrase = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(phrase.isEmpty ? defaultWakePhrase : phrase, forKey: "wakePhrase")
            NotificationCenter.default.post(name: wakeChanged, object: nil)
        }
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

    static let liveLocation = "us-central1"
    static let liveModel = "gemini-3.8-live"
    static let workerModel = "gemini-4-hydrogen"
    static let memoryModel = "gemini-3.5-flash-lite"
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
