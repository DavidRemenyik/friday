import Foundation

typealias JSON = [String: Any]

struct FridayError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func encodeJSON(_ value: Any) -> Data {
    (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8)
}

func decodeJSON(_ data: Data) -> JSON? {
    (try? JSONSerialization.jsonObject(with: data)) as? JSON
}

enum Config {
    enum Mode { case account, developer, local }

    static var localEnabled: Bool {
        if let forced = ProcessInfo.processInfo.environment["FRIDAY_LOCAL"] { return forced != "0" }
        return UserDefaults.standard.object(forKey: "localMode") as? Bool ?? false
    }

    @MainActor static var hasLocalModelsConfigured: Bool {
        if localEnabled { return true }
        if LocalServer.shared.textUp || LocalServer.shared.visionUp { return true }
        let env = ProcessInfo.processInfo.environment
        if env["FRIDAY_LOCAL"] != nil || env["FRIDAY_LOCAL_URL"] != nil || env["FRIDAY_LOCAL_MODEL"] != nil { return true }
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "localModel") != nil
            || defaults.string(forKey: "localURL") != nil
            || defaults.string(forKey: "localVisionModel") != nil
            || defaults.string(forKey: "localVisionURL") != nil {
            return true
        }
        return !LocalServer.downloadedModels().isEmpty
    }

    static var localURL: URL {
        let text = ProcessInfo.processInfo.environment["FRIDAY_LOCAL_URL"]
            ?? UserDefaults.standard.string(forKey: "localURL") ?? "http://127.0.0.1:8080/v1"
        return URL(string: text) ?? URL(string: "http://127.0.0.1:8080/v1")!
    }

    static var localVisionURL: URL {
        let text = ProcessInfo.processInfo.environment["FRIDAY_LOCAL_VISION_URL"]
            ?? UserDefaults.standard.string(forKey: "localVisionURL") ?? "http://127.0.0.1:8081/v1"
        return URL(string: text) ?? URL(string: "http://127.0.0.1:8081/v1")!
    }

    static var localModel: String {
        ProcessInfo.processInfo.environment["FRIDAY_LOCAL_MODEL"]
            ?? UserDefaults.standard.string(forKey: "localModel") ?? "mlx-community/Qwen3.5-9B-4bit"
    }

    static var localVisionModel: String {
        ProcessInfo.processInfo.environment["FRIDAY_LOCAL_VISION_MODEL"]
            ?? UserDefaults.standard.string(forKey: "localVisionModel") ?? "mlx-community/Qwen3.5-2B-4bit"
    }

    static var localVisionResolution: String {
        ProcessInfo.processInfo.environment["FRIDAY_LOCAL_VISION_RESOLUTION"]
            ?? UserDefaults.standard.string(forKey: "localVisionResolution") ?? "auto"
    }

    static func visionMaxWidth(for request: String) -> Double {
        if let fixed = Double(localVisionResolution), fixed >= 320, fixed <= 2560 {
            return fixed
        }
        let lower = request.lowercased()
        let detailKeywords = [
            "read", "error", "code", "text", "line", "click", "button",
            "small", "tiny", "number", "table", "email", "message",
            "diff", "log", "terminal", "url", "link", "type", "spell",
        ]
        return detailKeywords.contains { lower.contains($0) } ? 1024 : 768
    }

    static var localVoice: String {
        ProcessInfo.processInfo.environment["FRIDAY_LOCAL_VOICE"]
            ?? UserDefaults.standard.string(forKey: "localVoice") ?? "af_heart"
    }

    static var localThinking: Bool {
        ProcessInfo.processInfo.environment["FRIDAY_LOCAL_THINK"] == "1"
    }

    static var gatewayURL: URL? {
        guard let value = UserDefaults.standard.string(forKey: "gatewayURL")
                ?? Bundle.main.object(forInfoDictionaryKey: "FridayGatewayURL") as? String,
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
        if localEnabled { return .local }
        if gatewayURL != nil, Account.shared.isSignedIn { return .account }
        if !project.isEmpty { return .developer }
        if ProcessInfo.processInfo.environment["FRIDAY_LOCAL"] == "0"
            || UserDefaults.standard.object(forKey: "localMode") as? Bool == false { return nil }
        return .local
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
