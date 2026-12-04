import Combine
import CryptoKit
import Foundation

@MainActor
final class Connections: ObservableObject {
    nonisolated static let shared = Connections()

    struct Server: Codable, Equatable {
        var name: String
        var command: String
        var args: [String] = []
        var env: [String: String] = [:]
        var enabled = true
        var skillID: String? = nil
    }

    enum Phase: String { case connecting, ready, failed, disabled }

    struct Status {
        var phase: Phase
        var reason: String? = nil
        var toolCount = 0
    }

    @Published private(set) var servers: [Server] = []
    @Published private(set) var statuses: [String: Status] = [:]

    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [JSON] = []
        func get() -> [JSON] { lock.lock(); defer { lock.unlock() }; return values }
        func set(_ values: [JSON]) { lock.lock(); defer { lock.unlock() }; self.values = values }
    }

    private struct Route {
        let server: String
        let tool: String
        let declaration: JSON
    }

    private nonisolated let snapshot = Snapshot()
    private var routes: [String: Route] = [:]
    private struct ToolID: Hashable { let server: String; let tool: String }
    private var names: [ToolID: String] = [:]
    private var usedNames: Set<String> = []
    private var local: [String: Server] = [:]
    private var discovered: [String: Server] = [:]
    private var unsupported: Set<String> = []
    private var peers: [String: MCPPeer] = [:]
    private var retries: [String: Task<Void, Never>] = [:]
    private var failures: [String: Int] = [:]
    private var started = false
    private static var file: URL { Config.home.appendingPathComponent("connections.json") }

    nonisolated init() {}

    func start() {
        guard !started else { return }
        do { try load() } catch { Log.write("mcp: \(error.localizedDescription)") }
        started = true
        reload()
    }

    func shutdown() {
        started = false
        for name in Set(peers.keys).union(retries.keys) { disconnect(name) }
        failures.removeAll()
        statuses.removeAll()
    }

    func add(_ server: Server) throws {
        guard !server.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !server.command.isEmpty, !Self.isFriday(server) else { throw FridayError("Invalid or recursive MCP server") }
        try edit(server.name, server)
    }

    func remove(_ name: String) throws { try edit(name, nil) }

    func setEnabled(_ name: String, _ enabled: Bool) throws {
        guard var server = local[name] ?? discovered[name] else { throw FridayError("Unknown MCP server \(name)") }
        server.enabled = enabled
        try edit(name, server)
    }

    func savedServers() -> [Server] {
        guard let data = try? Data(contentsOf: Self.file),
              let saved = try? JSONDecoder().decode([Server].self, from: data) else { return [] }
        return saved
    }

    nonisolated func declarations() -> [JSON] { snapshot.get() }

    func run(_ name: String, _ arguments: JSON) async -> JSON? {
        guard let route = routes[name], let peer = peers[route.server] else { return nil }
        do { return try await peer.call("tools/call", ["name": route.tool, "arguments": arguments]) }
        catch { return ["error": error.localizedDescription] }
    }

    private func load() throws {
        local.removeAll()
        discovered.removeAll()
        unsupported.removeAll()
        let home = MCPRegistration.userHome
        for path in ["Library/Application Support/Claude/claude_desktop_config.json", ".claude.json"] {
            guard let data = try? Data(contentsOf: home.appendingPathComponent(path)),
                  let entries = decodeJSON(data)?["mcpServers"] as? [String: JSON] else { continue }
            for (name, entry) in entries {
                let server = Server(name: name, command: entry["command"] as? String ?? "",
                                    args: entry["args"] as? [String] ?? [], env: entry["env"] as? [String: String] ?? [:],
                                    enabled: !(entry["disabled"] as? Bool ?? false) && (entry["enabled"] as? Bool ?? true))
                guard !Self.isFriday(server), !Self.isGoldfish(server) else { continue }
                if entry["url"] != nil || ["http", "sse", "streamable-http"].contains(entry["type"] as? String ?? "") {
                    unsupported.insert(name)
                } else { unsupported.remove(name) }
                discovered[name] = server
            }
        }
        guard FileManager.default.fileExists(atPath: Self.file.path) else { return }
        let data = try Data(contentsOf: Self.file)
        for server in try JSONDecoder().decode([Server].self, from: data) where !Self.isFriday(server) && server.skillID == nil {
            local[server.name] = server
        }
    }

    private func edit(_ name: String, _ value: Server?) throws {
        let data: Data?
        do { data = try Data(contentsOf: Self.file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { data = nil }
        let saved = try data.map { try JSONDecoder().decode([Server].self, from: $0) } ?? []
        var updated = saved.filter { $0.name != name }
        if let value { updated.append(value) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(updated.sorted { $0.name < $1.name }).write(to: Self.file, options: .atomic)
        local[name] = value
        if started {
            disconnect(name)
            failures[name] = nil
            reload()
        }
    }

    private func reload() {
        servers = discovered.merging(local) { _, user in user }.values.sorted { $0.name < $1.name }
        let names = Set(servers.map(\.name))
        statuses = statuses.filter { names.contains($0.key) }
        for server in servers {
            if !server.enabled {
                statuses[server.name] = Status(phase: .disabled)
                signInFailed.remove(server.name)
            } else if signInFailed.contains(server.name) { continue }
            else if unsupported.contains(server.name) && (local[server.name]?.command ?? "").isEmpty {
                statuses[server.name] = Status(phase: .failed, reason: "Only stdio is supported")
            } else if peers[server.name] == nil && retries[server.name] == nil { connect(server) }
        }
    }

    private func connect(_ server: Server) {
        let name = server.name
        statuses[name] = Status(phase: .connecting)
        do {
            let peer = try MCPPeer(server)
            peers[name] = peer
            peer.onClose = { [weak self, weak peer] reason in
                guard let self, let peer, self.peers[name] === peer else { return }
                self.disconnect(name)
                self.retry(server, reason)
            }
            peer.onToolsChanged = { [weak self, weak peer] in
                guard let self, let peer, self.statuses[name]?.phase == .ready else { return }
                Task { await self.refresh(name, peer) }
            }
            Task {
                do {
                    try await peer.initialize()
                    await refresh(name, peer)
                } catch { peer.stop(error.localizedDescription) }
            }
        } catch { retry(server, error.localizedDescription) }
    }

    private func refresh(_ name: String, _ peer: MCPPeer) async {
        do {
            let tools = try await peer.list()
            guard peers[name] === peer else { return }
            routes = routes.filter { $0.value.server != name }
            var count = 0
            var seen = Set<String>()
            let safeServer = Self.sanitize(name)
            for tool in tools {
                guard let raw = tool["name"] as? String, !raw.isEmpty, seen.insert(raw).inserted else { continue }
                let id = ToolID(server: name, tool: raw)
                let base = "mcp__\(safeServer)__\(Self.sanitize(raw))"
                var key = names[id] ?? base
                if names[id] == nil {
                    var collision = 0
                    while key.count > 64 || usedNames.contains(key) {
                        let hash = SHA256.hash(data: Data("\(name)\u{0}\(raw)\u{0}\(collision)".utf8)).prefix(8)
                            .map { String(format: "%02x", $0) }.joined()
                        key = String(base.prefix(47)) + "_" + hash
                        collision += 1
                    }
                    names[id] = key
                    usedNames.insert(key)
                }
                var declaration: JSON = ["name": key, "description": tool["description"] as? String ?? "\(raw) from \(name)"]
                var schema = Self.schema(tool["inputSchema"] as? JSON ?? [:])
                schema["type"] = "OBJECT"
                if (schema["properties"] as? JSON)?.isEmpty == false { declaration["parameters"] = schema }
                routes[key] = Route(server: name, tool: raw, declaration: declaration)
                count += 1
            }
            publish()
            failures[name] = nil
            statuses[name] = Status(phase: .ready, toolCount: count)
        } catch { peer.stop(error.localizedDescription) }
    }

    private var signInFailed: Set<String> = []

    private func retry(_ server: Server, _ reason: String) {
        let name = server.name
        statuses[name] = Status(phase: .failed, reason: reason)
        guard started else { return }
        if server.args.contains("mcp-remote") {
            signInFailed.insert(name)
            Log.write("connections: \(name) stopped after a failed browser sign-in; turn it off and on to try again")
            return
        }
        let count = min((failures[name] ?? 0) + 1, 6)
        failures[name] = count
        retries[name] = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(1 << (count - 1)) * 1_000_000_000) } catch { return }
            self?.retries[name] = nil
            self?.connect(server)
        }
    }

    private func disconnect(_ name: String) {
        retries.removeValue(forKey: name)?.cancel()
        let peer = peers.removeValue(forKey: name)
        peer?.onClose = nil
        peer?.stop()
        routes = routes.filter { $0.value.server != name }
        publish()
    }

    private func publish() {
        snapshot.set(routes.keys.sorted().compactMap { routes[$0]?.declaration })
    }

    private static func isGoldfish(_ server: Server) -> Bool {
        server.name.lowercased() == "goldfish" || URL(fileURLWithPath: server.command).lastPathComponent == "goldfish-mcp"
    }

    private static func isFriday(_ server: Server) -> Bool {
        server.name.lowercased() == "friday" || (
            URL(fileURLWithPath: server.command).lastPathComponent.lowercased() == "friday" &&
            server.args.contains("--mcp")
        )
    }

    private static func sanitize(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar in
            let n = scalar.value
            return (48...57).contains(n) || (65...90).contains(n) || (97...122).contains(n) ? Character(scalar) : "_"
        })
    }

    private nonisolated static let schemaTypes: Set<String> = ["OBJECT", "ARRAY", "STRING", "NUMBER", "INTEGER", "BOOLEAN"]

    nonisolated static func schema(_ input: JSON) -> JSON {
        let declared = (input["type"] as? String)?.uppercased()
        let type: String
        if let declared, Self.schemaTypes.contains(declared) { type = declared }
        else if input["properties"] is JSON { type = "OBJECT" }
        else if input["items"] is JSON { type = "ARRAY" }
        else { type = "STRING" }
        var output: JSON = ["type": type]
        if let text = input["description"] as? String { output["description"] = text }
        switch type {
        case "STRING":
            if let values = input["enum"] as? [String], !values.isEmpty { output["enum"] = values }
        case "OBJECT":
            guard let props = input["properties"] as? JSON else { break }
            output["properties"] = props.compactMapValues { ($0 as? JSON).map(schema) }
            let valid = (input["required"] as? [String] ?? []).filter { props[$0] is JSON }
            if !valid.isEmpty { output["required"] = valid }
        case "ARRAY":
            output["items"] = schema(input["items"] as? JSON ?? [:])
        default: break
        }
        return output
    }
}
