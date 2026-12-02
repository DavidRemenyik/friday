import Combine
import Foundation
import FridayUI

@MainActor
final class Skills: ObservableObject {
    nonisolated static let shared = Skills()

    enum Availability: String, Equatable, Sendable {
        case ready
        case needsSetup
        case unavailable
    }

    enum Kind {
        case builtIn(snippet: String, chatOnly: Bool, check: () -> Availability, setupNote: String?)
        case mcp(server: Connections.Server, endpoint: String, docsURL: String, setupNote: String)
        case unavailable
    }

    struct Entry {
        let id: String
        let kind: Kind
    }

    @Published private(set) var enabledIDs: [String] = Skills.readSaved()

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var chatBlock = ""
        private var voiceBlock = ""
        func get(chat: Bool) -> String { lock.lock(); defer { lock.unlock() }; return chat ? chatBlock : voiceBlock }
        func set(chat: String, voice: String) { lock.lock(); defer { lock.unlock() }; chatBlock = chat; voiceBlock = voice }
    }

    private nonisolated let snapshot = Snapshot()
    private nonisolated static var file: URL { Config.home.appendingPathComponent("skills.json") }

    nonisolated static let catalog: [String: Entry] = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    private nonisolated static let entries: [Entry] = [
        Entry(id: "google-workspace", kind: .unavailable),
        Entry(
            id: "apple-notes",
            kind: .builtIn(
                snippet: "Use run_shell with osascript targeting \"Notes\" to list, search, read, create, or update Apple Notes.",
                chatOnly: true,
                check: { .ready },
                setupNote: nil
            )
        ),
        Entry(
            id: "apple-reminders",
            kind: .builtIn(
                snippet: "Use run_shell with osascript targeting \"Reminders\" to list reminder lists and reminders, add items, or mark them completed.",
                chatOnly: true,
                check: { .ready },
                setupNote: nil
            )
        ),
        Entry(
            id: "notion",
            kind: .mcp(
                server: Connections.Server(
                    name: "notion",
                    command: "npx",
                    args: ["-y", "mcp-remote", "https://mcp.notion.com/mcp"],
                    skillID: "notion"
                ),
                endpoint: "https://mcp.notion.com/mcp",
                docsURL: "https://developers.notion.com/guides/mcp/get-started-with-mcp",
                setupNote: "Requires Node.js (npx) and Notion sign-in when the MCP server connects."
            )
        ),
        Entry(
            id: "obsidian",
            kind: .builtIn(
                snippet: "Use run_shell to locate Obsidian vaults from ~/Library/Application Support/obsidian/obsidian.json and read, search, or edit Markdown files directly, or open_url with obsidian:// links.",
                chatOnly: true,
                check: {
                    let config = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Application Support/obsidian/obsidian.json").path
                    return appInstalled("Obsidian.app") || FileManager.default.fileExists(atPath: config) ? .ready : .needsSetup
                },
                setupNote: "Install Obsidian and open a vault."
            )
        ),
        Entry(
            id: "airtable",
            kind: .mcp(
                server: Connections.Server(
                    name: "airtable",
                    command: "npx",
                    args: ["-y", "mcp-remote", "https://mcp.airtable.com/mcp"],
                    skillID: "airtable"
                ),
                endpoint: "https://mcp.airtable.com/mcp",
                docsURL: "https://airtable.com/developers/agents/mcp/getting-started",
                setupNote: "Requires Node.js (npx) and Airtable sign-in when the MCP server connects."
            )
        ),
        Entry(id: "ocr-and-documents", kind: .unavailable),
        Entry(id: "powerpoint", kind: .unavailable),
        Entry(
            id: "claude-code",
            kind: .builtIn(
                snippet: "Use run_shell with the claude CLI (e.g. claude -p) for coding tasks, or agent_* tools when a live session is connected.",
                chatOnly: true,
                check: { findExecutable("claude") != nil ? .ready : .needsSetup },
                setupNote: "Install the claude CLI and sign in."
            )
        ),
        Entry(
            id: "codex",
            kind: .builtIn(
                snippet: "Use run_shell with the codex CLI (e.g. codex exec) to delegate coding tasks.",
                chatOnly: true,
                check: { findExecutable("codex") != nil ? .ready : .needsSetup },
                setupNote: "Install the codex CLI and sign in."
            )
        ),
        Entry(
            id: "linear",
            kind: .mcp(
                server: Connections.Server(
                    name: "linear",
                    command: "npx",
                    args: ["-y", "mcp-remote", "https://mcp.linear.app/mcp"],
                    skillID: "linear"
                ),
                endpoint: "https://mcp.linear.app/mcp",
                docsURL: "https://linear.app/docs/mcp.md",
                setupNote: "Requires Node.js (npx) and Linear sign-in when the MCP server connects."
            )
        ),
        Entry(
            id: "github-pr-workflow",
            kind: .builtIn(
                snippet: "Use run_shell with git and gh pr (create, status, checks, merge, view) for branches, commits, pull requests, and CI.",
                chatOnly: true,
                check: { findExecutable("gh") != nil ? .ready : .needsSetup },
                setupNote: "Install GitHub CLI (gh) and run gh auth login."
            )
        ),
        Entry(
            id: "github-code-review",
            kind: .builtIn(
                snippet: "Use run_shell with gh pr diff, gh pr view, gh pr review, and git diff to inspect diffs and post PR reviews (confirm before submitting public comments).",
                chatOnly: true,
                check: { findExecutable("gh") != nil ? .ready : .needsSetup },
                setupNote: "Install GitHub CLI (gh) and run gh auth login."
            )
        ),
        Entry(
            id: "github-issues",
            kind: .builtIn(
                snippet: "Use run_shell with gh issue (list, view, create, edit, comment) to triage and manage GitHub issues.",
                chatOnly: true,
                check: { findExecutable("gh") != nil ? .ready : .needsSetup },
                setupNote: "Install GitHub CLI (gh) and run gh auth login."
            )
        ),
        Entry(
            id: "github-repo-management",
            kind: .builtIn(
                snippet: "Use run_shell with gh repo, gh release, and git to clone, fork, inspect remotes, and manage repositories.",
                chatOnly: true,
                check: { findExecutable("gh") != nil ? .ready : .needsSetup },
                setupNote: "Install GitHub CLI (gh) and run gh auth login."
            )
        ),
        Entry(
            id: "github-auth",
            kind: .builtIn(
                snippet: "Use run_shell with gh auth status, gh auth switch, and ssh -T git@github.com to check or troubleshoot GitHub authentication.",
                chatOnly: true,
                check: { findExecutable("gh") != nil ? .ready : .needsSetup },
                setupNote: "Install GitHub CLI (gh) and run gh auth login."
            )
        ),
        Entry(id: "claude-design", kind: .unavailable),
        Entry(
            id: "excalidraw",
            kind: .mcp(
                server: Connections.Server(
                    name: "excalidraw",
                    command: "npx",
                    args: ["-y", "mcp-remote", "https://api.excalidraw.com/api/v1/mcp"],
                    skillID: "excalidraw"
                ),
                endpoint: "https://api.excalidraw.com/api/v1/mcp",
                docsURL: "https://plus.excalidraw.com/docs/mcp",
                setupNote: "Requires Node.js (npx) and Excalidraw+ sign-in when the MCP server connects."
            )
        ),
        Entry(
            id: "blender",
            kind: .builtIn(
                snippet: "Use run_shell with blender --background --python to generate or edit 3D scenes, meshes, and renders.",
                chatOnly: true,
                check: {
                    findExecutable("blender", extraPaths: [
                        "/Applications/Blender.app/Contents/MacOS",
                        NSHomeDirectory() + "/Applications/Blender.app/Contents/MacOS",
                    ]) != nil ? .ready : .needsSetup
                },
                setupNote: "Install Blender and ensure the blender binary is available."
            )
        ),
        Entry(
            id: "imessage",
            kind: .builtIn(
                snippet: "Use run_shell with osascript targeting \"Messages\" to inspect recent chats or prepare a message; never send without explicit user confirmation.",
                chatOnly: true,
                check: { .ready },
                setupNote: nil
            )
        ),
        Entry(id: "findmy", kind: .unavailable),
        Entry(
            id: "maps",
            kind: .builtIn(
                snippet: "Use open_url with maps://?q=... or maps://?saddr=...&daddr=... to look up places and directions in Apple Maps.",
                chatOnly: true,
                check: { .ready },
                setupNote: nil
            )
        ),
        Entry(
            id: "spotify",
            kind: .builtIn(
                snippet: "Use run_shell with osascript targeting \"Spotify\" to inspect the current track, play/pause, skip tracks, or play a Spotify URI.",
                chatOnly: true,
                check: { appInstalled("Spotify.app") ? .ready : .needsSetup },
                setupNote: "Install Spotify on this Mac."
            )
        ),
        Entry(id: "youtube-content", kind: .unavailable),
        Entry(id: "polymarket", kind: .unavailable),
    ]

    private nonisolated init() {
        let saved = Self.readSaved()
        snapshot.set(chat: Self.renderInstruction(saved, chat: true), voice: Self.renderInstruction(saved, chat: false))
    }

    func reload() {
        let saved = Self.readSaved()
        enabledIDs = saved
        updateSnapshot(saved)
    }

    var unavailableIDs: Set<String> {
        Set(FridayOnboardingCatalog.skills.map(\.id).filter { availability($0) == .unavailable })
    }

    func availability(_ id: String) -> Availability {
        guard let entry = Self.catalog[id] else { return .unavailable }
        switch entry.kind {
        case .builtIn(_, _, let check, _):
            return check()
        case .mcp(let server, _, _, _):
            return Connections.shared.statuses[server.name]?.phase == .ready ? .ready : .needsSetup
        case .unavailable:
            return .unavailable
        }
    }

    func setupNote(_ id: String) -> String? {
        guard let entry = Self.catalog[id] else { return nil }
        switch entry.kind {
        case .builtIn(_, _, _, let note): return note
        case .mcp(_, _, _, let note): return note
        case .unavailable: return nil
        }
    }

    func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        var next = enabledIDs.filter { $0 != id }
        if enabled { next.append(id) }
        setEnabled(next)
    }

    func setEnabled(_ ids: [String]) {
        let normalized = Self.normalize(ids)
        enabledIDs = normalized
        updateSnapshot(normalized)
        save(normalized)
        syncMCP(enabled: Set(normalized))
    }

    nonisolated func instructionBlock(chat: Bool) -> String {
        snapshot.get(chat: chat)
    }

    private func updateSnapshot(_ ids: [String]) {
        snapshot.set(chat: Self.renderInstruction(ids, chat: true), voice: Self.renderInstruction(ids, chat: false))
    }

    private nonisolated static func readSaved() -> [String] {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return normalize(saved)
    }

    private nonisolated static func renderInstruction(_ ids: [String], chat: Bool) -> String {
        let labels = Dictionary(uniqueKeysWithValues: FridayOnboardingCatalog.skills.map { ($0.id, $0.displayName) })
        var lines: [String] = []
        for id in ids {
            guard let entry = catalog[id],
                  case .builtIn(let snippet, let chatOnly, _, _) = entry.kind else { continue }
            if chatOnly && !chat { continue }
            lines.append("- \(labels[id] ?? id): \(snippet)")
        }
        guard !lines.isEmpty else { return "" }
        return "Enabled skills:\n" + lines.joined(separator: "\n")
    }

    private nonisolated static func normalize(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in ids {
            guard let entry = catalog[id] else { continue }
            if case .unavailable = entry.kind { continue }
            if seen.insert(id).inserted { result.append(id) }
        }
        return result
    }

    private func save(_ ids: [String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        do {
            try FileManager.default.createDirectory(at: Config.home, withIntermediateDirectories: true)
            try encoder.encode(ids).write(to: Self.file, options: .atomic)
        } catch {
            Log.write("skills: could not persist skills.json: \(error.localizedDescription)")
        }
    }

    private func syncMCP(enabled: Set<String>) {
        for entry in Self.entries {
            guard case .mcp(let server, _, _, _) = entry.kind else { continue }
            do {
                if enabled.contains(entry.id) {
                    try Connections.shared.ensureSkillServer(server)
                } else {
                    try Connections.shared.removeSkillServer(named: server.name, skillID: entry.id)
                }
            } catch {
                Log.write("skills: could not sync MCP server \(server.name): \(error.localizedDescription)")
            }
        }
    }

    nonisolated static func findExecutable(_ name: String, extraPaths: [String] = []) -> String? {
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init)
        let defaults = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            NSHomeDirectory() + "/.local/bin",
        ]
        var seen = Set<String>()
        for dir in envPaths + defaults + extraPaths where !dir.isEmpty && seen.insert(dir).inserted {
            for candidate in [name, name.capitalized] {
                let path = URL(fileURLWithPath: dir).appendingPathComponent(candidate).path
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    nonisolated static func appInstalled(_ appName: String) -> Bool {
        let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        return roots.contains { FileManager.default.fileExists(atPath: "\($0)/\(appName)") }
    }

    static func selftest() async -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard env["FRIDAY_HOME"]?.isEmpty == false else {
            print("skills: set a scratch FRIDAY_HOME")
            return false
        }

        let catalogIDs = Set(FridayOnboardingCatalog.skills.map(\.id))
        let classifiedIDs = Set(catalog.keys)
        guard catalogIDs == classifiedIDs else {
            print("skills: catalog mismatch missing=\(catalogIDs.subtracting(classifiedIDs)) extra=\(classifiedIDs.subtracting(catalogIDs))")
            return false
        }

        let expectedUnavailable: Set<String> = [
            "google-workspace", "ocr-and-documents", "powerpoint",
            "claude-design", "findmy", "youtube-content", "polymarket",
        ]
        guard shared.unavailableIDs == expectedUnavailable else {
            print("skills: unavailable mismatch got=\(shared.unavailableIDs)")
            return false
        }

        do {
            try Connections.shared.add(Connections.Server(name: "user-custom", command: "/bin/echo", args: ["hi"]))
            try Connections.shared.add(Connections.Server(name: "notion", command: "/bin/echo", args: ["user-notion"]))
        } catch {
            print("skills: failed to seed user connections: \(error.localizedDescription)")
            return false
        }

        shared.setEnabled(["apple-reminders", "linear", "notion", "google-workspace", "apple-reminders"])
        let persisted = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: file))) ?? []
        guard persisted == ["apple-reminders", "linear", "notion"], shared.enabledIDs == persisted else {
            print("skills: persistence mismatch persisted=\(persisted) enabled=\(shared.enabledIDs)")
            return false
        }

        shared.reload()
        guard shared.enabledIDs == ["apple-reminders", "linear", "notion"] else {
            print("skills: reload mismatch enabled=\(shared.enabledIDs)")
            return false
        }

        let chatInstruction = Persona.instruction(chat: true)
        let voiceInstruction = Persona.instruction(chat: false)
        let remindersToken = "targeting \"Reminders\""
        guard chatInstruction.contains(remindersToken), !voiceInstruction.contains(remindersToken) else {
            print("skills: chat/voice instruction split failed (chat=\(chatInstruction.contains(remindersToken)), voice=\(voiceInstruction.contains(remindersToken)))")
            return false
        }

        let afterEnable = Connections.shared.savedServers()
        let linearAdded = afterEnable.first { $0.name == "linear" }?.skillID == "linear"
        let userNotionKept = afterEnable.first { $0.name == "notion" }?.skillID == nil
            && afterEnable.first { $0.name == "notion" }?.command == "/bin/echo"
        guard linearAdded && userNotionKept else {
            print("skills: MCP enable sync failed linearAdded=\(linearAdded) userNotionKept=\(userNotionKept)")
            return false
        }

        shared.setEnabled(["apple-reminders"])
        let afterDisable = Connections.shared.savedServers()
        let linearRemoved = !afterDisable.contains { $0.name == "linear" }
        let userCustomKept = afterDisable.contains { $0.name == "user-custom" && $0.skillID == nil }
        let userNotionStillKept = afterDisable.contains { $0.name == "notion" && $0.skillID == nil && $0.command == "/bin/echo" }
        guard linearRemoved && userCustomKept && userNotionStillKept else {
            print("skills: MCP disable sync failed linearRemoved=\(linearRemoved) userCustomKept=\(userCustomKept) userNotionStillKept=\(userNotionStillKept)")
            return false
        }

        guard Config.ready else {
            print("skills: no signed-in provider in scratch FRIDAY_HOME for end-to-end chat proof")
            return false
        }

        Chat.shared.newChat()
        Chat.shared.send("Using Apple Reminders, list the names of my reminder lists in one short line.")
        for await replying in Chat.shared.engine.$replying.values where !replying { break }
        let reply = Chat.shared.engine.chat.messages.last { $0.role == .friday }
        let answer = reply?.text ?? ""
        let actions = reply?.actions ?? []
        print("skills chat proof: actions=\(actions) answer=\(answer)")
        if let failure = Chat.shared.engine.failure {
            print("skills chat failure: \(failure)")
            return false
        }
        return !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && actions.contains("Running a command")
    }
}
