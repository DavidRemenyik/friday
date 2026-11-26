import AppKit
import CryptoKit
import Darwin
import Vision

@MainActor
final class Extensive {
    static let shared = Extensive()

    private struct Settings: Codable {
        var enabled = false
        var retentionDays = 14
        var transcribeMicrophone: Bool?
        var transcribeSystemAudio: Bool?
    }

    private let settingsFile = Config.home.appendingPathComponent("extensive.json")
    private let frames = Config.home.appendingPathComponent("frames", isDirectory: true)
    private var settings: Settings
    private var observer: NSObjectProtocol?
    private var monitor: Any?
    private var timers: [Timer] = []
    private var pending: [String: Task<Void, Never>] = [:]
    private var keyCount = 0
    private var clipboardCount = 0
    private var foregroundVersion = 0
    private var capturing = false
    private var lastCapture = -Double.infinity
    private var previousHash: SHA256.Digest?
    private lazy var schemaReady = Self.createTables()
    private var store: ActivityStore { .shared }
    private let audio = ExtensiveAudio()

    private init() {
        settings = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: settingsFile))) ?? Settings()
    }

    var enabled: Bool {
        get { settings.enabled }
        set {
            settings.enabled = newValue
            saveSettings()
            if newValue { start() } else { stop() }
        }
    }

    var transcribeMicrophone: Bool {
        get { settings.transcribeMicrophone ?? false }
        set {
            settings.transcribeMicrophone = newValue
            saveSettings()
            updateAudio()
        }
    }

    var transcribeSystemAudio: Bool {
        get { settings.transcribeSystemAudio ?? false }
        set {
            settings.transcribeSystemAudio = newValue
            saveSettings()
            updateAudio()
        }
    }

    private func saveSettings() {
        do { try JSONEncoder().encode(settings).write(to: settingsFile, options: .atomic) }
        catch { Log.write("Could not persist extensive capture settings") }
    }

    private func updateAudio() {
        audio.configure(microphone: observer != nil && transcribeMicrophone,
                        system: observer != nil && transcribeSystemAudio)
    }

    func feedMicrophone(_ pcm: Data) {
        audio.feedMicrophone(pcm)
    }

    func start() {
        guard enabled, observer == nil, schemaReady else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observer = workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resetForeground()
                self.trigger("app_switch")
            }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown
        ]) { [weak self] event in
            MainActor.assumeIsolated {
                switch event.type {
                case .keyDown: self?.debounce("typing", seconds: 2)
                case .scrollWheel: self?.debounce("scroll", seconds: 1.5)
                default: self?.debounce("click", seconds: 1.5)
                }
            }
        }
        clipboardCount = NSPasteboard.general.changeCount
        timers = [
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.audio.checkPrivacy()
                    self?.pollClipboard()
                }
            },
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.trigger("idle") }
            },
            Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.prune() }
            }
        ]
        prune()
        updateAudio()
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        updateAudio()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        resetForeground()
        previousHash = nil
    }

    private func resetForeground() {
        foregroundVersion += 1
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        keyCount = 0
        if observer != nil { clipboardCount = NSPasteboard.general.changeCount }
    }

    private func debounce(_ kind: String, seconds: Double) {
        guard observer != nil else { return }
        if kind == "typing" { keyCount += 1 }
        pending[kind]?.cancel()
        pending[kind] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending[kind] = nil
            let detail = kind == "typing" ? String(self.keyCount) : ""
            if kind == "typing" { self.keyCount = 0 }
            self.trigger(kind, detail: detail)
        }
    }

    private func pollClipboard() {
        let count = NSPasteboard.general.changeCount
        guard count != clipboardCount else { return }
        clipboardCount = count
        trigger("clipboard", pasteboardVersion: count)
    }

    private func trigger(_ kind: String, detail: String = "", pasteboardVersion: Int? = nil) {
        let version = foregroundVersion
        Task {
            guard version == foregroundVersion else { return }
            await capture(kind, detail: detail, pasteboardVersion: pasteboardVersion)
        }
    }

    @discardableResult
    private func capture(_ kind: String, detail: String = "", pasteboardVersion: Int? = nil) async -> String {
        guard enabled, observer != nil else { return "not running" }
        let version = foregroundVersion
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let at = Date().timeIntervalSince1970
        let reading = await Task.detached(priority: .utility) { Capture.front() }.value
        guard let reading, version == foregroundVersion,
              pid == NSWorkspace.shared.frontmostApplication?.processIdentifier, !Capture.shared.paused else {
            return "no eligible foreground reading"
        }

        switch kind {
        case "clipboard":
            let pasteboard = NSPasteboard.general
            guard let pasteboardVersion, pasteboardVersion == pasteboard.changeCount,
                  let types = pasteboard.types,
                  !types.contains(.init("org.nspasteboard.ConcealedType")),
                  !types.contains(.init("org.nspasteboard.TransientType")),
                  let text = pasteboard.string(forType: .string), pasteboardVersion == pasteboard.changeCount else {
                return "clipboard skipped"
            }
            store.write("INSERT INTO ui_events VALUES(?,?,?,?)", [at, kind, reading.app, Self.masked(text, limit: 2000)])
        case "app_switch", "click", "scroll", "typing":
            store.write("INSERT INTO ui_events VALUES(?,?,?,?)", [at, kind, reading.app, detail])
        default: break
        }

        guard !capturing, ProcessInfo.processInfo.systemUptime - lastCapture >= 2 else { return "frame throttled" }
        capturing = true
        defer {
            capturing = false
            lastCapture = ProcessInfo.processInfo.systemUptime
        }
        do {
            let jpeg = try await Screen.capture(maxWidth: 1280)
            let date = Date()
            let hash = SHA256.hash(data: jpeg)
            guard version == foregroundVersion, hash != previousHash else { return "foreground changed or duplicate frame" }
            let (text, source) = await Self.frameText(reading, jpeg)
            let current = await Task.detached(priority: .utility) { Capture.front() }.value
            guard let current, version == foregroundVersion, !Capture.shared.paused,
                  pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  current.title == reading.title, current.url == reading.url,
                  current.focusRole == reading.focusRole, current.focusName == reading.focusName else {
                return "foreground changed"
            }
            guard try save(kind, reading, jpeg, text, source, date) else { return "could not store frame" }
            previousHash = hash
            return "captured"
        } catch {
            return error.localizedDescription
        }
    }

    private static func frameText(_ reading: Capture.Reading, _ jpeg: Data) async -> (String, String) {
        guard reading.content.count < 40 else { return (reading.content, "accessibility") }
        return (await Task.detached(priority: .utility) { ocr(jpeg) }.value, "ocr")
    }

    private func save(_ kind: String, _ reading: Capture.Reading, _ jpeg: Data, _ text: String, _ source: String,
                      _ date: Date) throws -> Bool {
        let time = date.timeIntervalSince1970
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let directory = frames.appendingPathComponent(formatter.string(from: date), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("\(Int64(time * 1000)).jpg")
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: jpeg)
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        guard store.write("""
            INSERT INTO frames(captured_at,trigger,app,window_title,url,text,text_source,path)
            VALUES(?,?,?,?,?,?,?,?)
            """, [time, kind, reading.app, reading.title, reading.url,
                  Self.masked(text, limit: 12000), source, file.path]) else {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        return true
    }

    private nonisolated static func ocr(_ jpeg: Data) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        guard (try? VNImageRequestHandler(data: jpeg, options: [:]).perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func masked(_ text: String, limit: Int) -> String {
        String(Capture.maskSecrets(text.replacingOccurrences(of: "\0", with: "")).prefix(limit))
    }

    private static func createTables() -> Bool {
        let store = ActivityStore.shared
        return store.transaction {
            [
                """
                CREATE TABLE IF NOT EXISTS frames(frame_id INTEGER PRIMARY KEY, captured_at REAL, trigger TEXT,
                    app TEXT, window_title TEXT, url TEXT, text TEXT, text_source TEXT, path TEXT)
                """,
                """
                CREATE VIRTUAL TABLE IF NOT EXISTS frames_fts USING fts5(text, app, window_title,
                    content='frames', content_rowid='frame_id')
                """,
                """
                CREATE TRIGGER IF NOT EXISTS frames_insert AFTER INSERT ON frames BEGIN
                    INSERT INTO frames_fts(rowid,text,app,window_title)
                    VALUES(new.frame_id,new.text,new.app,new.window_title);
                END
                """,
                """
                CREATE TRIGGER IF NOT EXISTS frames_delete AFTER DELETE ON frames BEGIN
                    INSERT INTO frames_fts(frames_fts,rowid,text,app,window_title)
                    VALUES('delete',old.frame_id,old.text,old.app,old.window_title);
                END
                """,
                "CREATE TABLE IF NOT EXISTS ui_events(at REAL, kind TEXT, app TEXT, detail TEXT)",
                "CREATE INDEX IF NOT EXISTS frames_at ON frames(captured_at)",
                "CREATE INDEX IF NOT EXISTS ui_events_at ON ui_events(at)"
            ].allSatisfy { store.write($0) } && ExtensiveAudio.createTables(in: store)
        }
    }

    private func prune() {
        let cutoff = Date().timeIntervalSince1970 - Double(max(1, settings.retentionDays)) * 86400
        for row in store.rows("SELECT frame_id,path FROM frames WHERE captured_at<?", [cutoff]) {
            guard let id = row["frame_id"] as? Int, let path = row["path"] as? String,
                  path.hasPrefix(frames.path + "/") else { continue }
            if unlink(path) == 0 || errno == ENOENT {
                store.write("DELETE FROM frames WHERE frame_id=?", [id])
            }
        }
        store.write("DELETE FROM ui_events WHERE at<?", [cutoff])
        store.write("DELETE FROM audio_transcripts WHERE ended_at<?", [cutoff])
    }

    nonisolated static let toolDeclarations: [JSON] = [
        ["name": "search_screen", "description": "Search opt-in screen history by on-screen text, app, or window title.",
         "parameters": ["type": "OBJECT", "properties": ["query": ["type": "STRING"], "days": ["type": "INTEGER"]],
                        "required": ["query"]]],
        ["name": "screen_events", "description": "Read recent opt-in screen events, including app switches and clipboard copies.",
         "parameters": ["type": "OBJECT", "properties": ["minutes": ["type": "INTEGER"]], "required": [String]()]],
        ExtensiveAudio.toolDeclaration
    ]

    static func runTool(_ name: String, _ arguments: JSON) async -> JSON? {
        guard name == "search_screen" || name == "screen_events" || name == "search_audio" else { return nil }
        guard shared.enabled else { return ["error": "Extensive capture is off. Turn it on in Dashboard > Privacy."] }
        guard shared.schemaReady else { return ["error": "Could not open extensive capture storage."] }
        let now = Date().timeIntervalSince1970
        if name == "screen_events" {
            let minutes = max(1, arguments["minutes"] as? Int ?? 30)
            return ["events": shared.store.rows("""
                SELECT at,kind,app,detail FROM ui_events WHERE at>=? ORDER BY at DESC,rowid DESC LIMIT 100
                """, [now - Double(minutes) * 60])]
        }
        let query = arguments["query"] as? String ?? ""
        let tokens = query.split { !$0.isLetter && !$0.isNumber }.prefix(16)
        guard !tokens.isEmpty else { return ["error": "Enter a word or phrase to search."] }
        let match = tokens.map { "\"\($0.prefix(60))\"" }.joined(separator: " AND ")
        let days = max(1, arguments["days"] as? Int ?? shared.settings.retentionDays)
        if name == "search_audio" {
            return ["transcripts": ExtensiveAudio.search(match, since: now - Double(days) * 86400)]
        }
        return ["frames": shared.store.rows("""
            SELECT f.frame_id AS id,f.captured_at AS time,f.app,f.window_title AS title,f.trigger,f.text_source,
                snippet(frames_fts,-1,'','',' ... ',27) AS excerpt,f.path
            FROM frames_fts JOIN frames f ON f.frame_id=frames_fts.rowid
            WHERE frames_fts MATCH ? AND f.captured_at>=? ORDER BY rank,f.captured_at DESC LIMIT 20
            """, [match, now - Double(days) * 86400])]
    }

    static func selftest() async -> Bool {
        guard ProcessInfo.processInfo.environment["FRIDAY_HOME"]?.isEmpty == false else {
            print("Extensive selftest needs a scratch FRIDAY_HOME")
            return false
        }
        let mode = shared
        let files = FileManager.default
        func frameCount() -> Int? {
            mode.store.rows("SELECT count(*) AS count FROM frames").first?["count"] as? Int
        }
        let schema = mode.schemaReady
        let initialCount = frameCount()
        let exists = files.fileExists(atPath: mode.frames.path)
        let fresh = schema && !mode.enabled && initialCount == 0 && !exists
        print("fresh: schema=\(schema) enabled=\(mode.enabled) frames=\(initialCount ?? -1) directory=\(exists)")

        let size = NSSize(width: 720, height: 140)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        ("FRIDAY OCR 4711" as NSString).draw(at: NSPoint(x: 22, y: 30), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 66), .foregroundColor: NSColor.black
        ])
        image.unlockFocus()
        let jpeg = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
            .representation(using: .jpeg, properties: [:])
        let text = jpeg.map(ocr) ?? ""
        print("OCR: \(text.debugDescription)")
        guard fresh else { return false }

        print("permissions: accessibility=\(Computer.isTrusted) screen_recording=\(Screen.hasPermission)")
        mode.enabled = true
        let result = await mode.capture("selftest")
        let rows = mode.store.rows("SELECT path,text_source FROM frames WHERE trigger='selftest'")
        let path = rows.first?["path"] as? String ?? ""
        let source = rows.first?["text_source"] as? String ?? ""
        let jpegExists = files.fileExists(atPath: path)
        let attrs = try? files.attributesOfItem(atPath: path)
        let permissions = (attrs?[.posixPermissions] as? NSNumber)?.intValue
        print("capture: result=\(result) rows=\(rows.count) jpeg=\(jpegExists) text_source=\(source.debugDescription) mode=\(permissions.map { String($0, radix: 8) } ?? "none")")

        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        var ignored = false
        if let front {
            let previous = Capture.shared.ignoreList
            defer { Capture.shared.ignoreList = previous }
            Capture.shared.ignoreList = [front]
            let before = frameCount()
            let blocked = await mode.capture("selftest")
            let after = frameCount()
            ignored = before != nil && before == after && blocked == "no eligible foreground reading"
            print("ignore: app=\(front) result=\(blocked) frames_before=\(before ?? -1) frames_after=\(after ?? -1)")
        } else { print("ignore: no frontmost app") }

        let audioPassed = await mode.audio.selftest(mode)
        var textless = false
        if let jpeg {
            let blank = Capture.Reading(app: "Fixture", title: "Window without text", url: "", domain: "", content: "",
                                        focusRole: "", focusName: "")
            let (seen, from) = await frameText(blank, jpeg)
            let stored = (try? mode.save("selftest-ocr", blank, jpeg, seen, from, Date())) == true
            let row = mode.store.rows("SELECT text,text_source FROM frames WHERE trigger='selftest-ocr'").first
            textless = stored && row?["text_source"] as? String == "ocr" && (row?["text"] as? String ?? "").contains("4711")
            print("textless window: stored=\(stored) text_source=\(row?["text_source"] ?? "") text=\((row?["text"] as? String ?? "").debugDescription)")
        }

        mode.enabled = false
        let stopped = mode.observer == nil && mode.monitor == nil && mode.timers.isEmpty && mode.pending.isEmpty
        print("disabled: enabled=\(mode.enabled) observer=\(mode.observer != nil) monitor=\(mode.monitor != nil) timers=\(mode.timers.count) pending=\(mode.pending.count)")
        return text.contains("4711") && rows.count == 1 && jpegExists && !source.isEmpty
            && permissions == 0o600 && ignored && textless && audioPassed && !mode.enabled && stopped
    }
}
