import Combine
import CryptoKit
import Darwin
import Foundation

@MainActor
private final class MCPPeer {
    private struct Pending {
        let continuation: CheckedContinuation<JSON, Error>
        let timer: Task<Void, Never>
    }

    private let process = Process()
    private let output = Pipe()
    private let input: FileHandle
    private var processGroup: pid_t?
    private var pending: [Int: Pending] = [:]
    private var nextID = 0
    private var buffer = Data()
    private var closed = false
    private var modern = false
    var onClose: ((String) -> Void)?
    var onToolsChanged: (() -> Void)?

    init(_ server: Connections.Server) throws {
        var fds = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw FridayError("Cannot open MCP input") }
        input = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
        let readEnd = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
        defer { try? readEnd.close() }
        var one: Int32 = 1
        guard setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0,
              fcntl(fds[0], F_SETFD, FD_CLOEXEC) != -1,
              fcntl(fds[1], F_SETFD, FD_CLOEXEC) != -1,
              fcntl(fds[0], F_SETFL, O_NONBLOCK) != -1 else { throw FridayError("Cannot configure MCP input") }
        var environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "PATH", "SHELL", "TMPDIR", "LANG", "FRIDAY_HOME", "FRIDAY_REGISTER_HOME"].contains($0.key) || $0.key.hasPrefix("LC_") }
        environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        environment.merge(server.env) { _, configured in configured }
        process.environment = environment
        process.currentDirectoryURL = MCPRegistration.userHome
        let command = (server.command as NSString).expandingTildeInPath
        if command.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = server.args
        } else {
            guard !command.hasPrefix("-"), !command.contains("="), !command.isEmpty else {
                throw FridayError("Invalid stdio command")
            }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + server.args
        }
        process.standardInput = readEnd
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.stop("Server exited") }
        }
        try process.run()
        let pid = process.processIdentifier
        if getpgid(pid) == pid { processGroup = pid }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { self?.receive(data) }
        }
    }

    func stop(_ reason: String = "Disconnected") {
        guard !closed else { return }
        closed = true
        output.fileHandleForReading.readabilityHandler = nil
        try? input.close()
        if let group = processGroup { kill(-group, SIGKILL) }
        else if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        try? output.fileHandleForReading.close()
        let requests = pending
        pending.removeAll()
        for request in requests.values {
            request.timer.cancel()
            request.continuation.resume(throwing: FridayError(reason))
        }
        onClose?(reason)
    }

    func initialize() async throws {
        let discovery = try await request("server/discover", ["_meta": metadata], timeout: 5, probe: true)
        if let result = discovery["result"] as? JSON {
            guard (result["supportedVersions"] as? [String])?.contains(MCPWire.current) == true else {
                throw FridayError("Server does not support MCP \(MCPWire.current)")
            }
            modern = true
        } else if (discovery["error"] as? JSON)?["code"] as? Int == -32022 {
            throw FridayError("Server does not support MCP \(MCPWire.current)")
        } else {
            let result = try await call("initialize", ["protocolVersion": MCPWire.legacy[0], "capabilities": JSON(), "clientInfo": MCPWire.identity], timeout: 15)
            guard let version = result["protocolVersion"] as? String, MCPWire.legacy.contains(version) else {
                throw FridayError("Server returned an unsupported MCP version")
            }
            try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        }
    }

    func list() async throws -> [JSON] {
        var tools: [JSON] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            let result = try await call("tools/list", cursor.map { ["cursor": $0] } ?? [:], timeout: 15)
            guard let page = result["tools"] as? [JSON] else { throw FridayError("Invalid tools/list result") }
            tools += page
            cursor = result["nextCursor"] as? String
            if let cursor, !seen.insert(cursor).inserted || seen.count >= 32 {
                throw FridayError("Too many or repeated tools/list cursors")
            }
        } while cursor != nil
        return tools
    }

    func call(_ method: String, _ params: JSON, timeout: UInt64 = 60) async throws -> JSON {
        let reply = try await request(method, params, timeout: timeout)
        guard let result = reply["result"] as? JSON else { throw FridayError("Expected a result object for \(method)") }
        return result
    }

    private var metadata: JSON {
        [MCPWire.prefix + "protocolVersion": MCPWire.current,
         MCPWire.prefix + "clientInfo": MCPWire.identity,
         MCPWire.prefix + "clientCapabilities": JSON()]
    }

    private func request(_ method: String, _ parameters: JSON, timeout: UInt64, probe: Bool = false) async throws -> JSON {
        guard !closed else { throw FridayError("Server disconnected") }
        nextID += 1
        let id = nextID
        var params = parameters
        if modern { params["_meta"] = metadata }
        let reply: JSON = try await withCheckedThrowingContinuation { continuation in
            let timer = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: timeout * 1_000_000_000) } catch { return }
                if probe { self?.pending.removeValue(forKey: id)?.continuation.resume(returning: [:]) }
                else { self?.stop("\(method) timed out") }
            }
            pending[id] = Pending(continuation: continuation, timer: timer)
            do { try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params]) }
            catch { stop(error.localizedDescription) }
        }
        if !probe, let error = reply["error"] as? JSON {
            throw FridayError(error["message"] as? String ?? "MCP request failed")
        }
        return reply
    }

    private func send(_ message: JSON) throws {
        try input.write(contentsOf: MCPWire.frame(message))
    }

    private func receive(_ data: Data) {
        guard !closed else { return }
        guard !data.isEmpty else { stop("Server closed stdout"); return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: end)
            buffer.removeSubrange(...end)
            guard let message = decodeJSON(Data(line)), message["jsonrpc"] as? String == "2.0" else {
                stop("Invalid JSON-RPC on server stdout")
                return
            }
            if let method = message["method"] as? String {
                if !modern, let id = message["id"] {
                    var reply: JSON = ["jsonrpc": "2.0", "id": id]
                    if method == "ping" { reply["result"] = JSON() }
                    else { reply["error"] = ["code": -32601, "message": "Client method not supported"] as JSON }
                    do { try send(reply) } catch { stop(error.localizedDescription); return }
                } else if method == "notifications/tools/list_changed" { onToolsChanged?() }
            } else if let id = message["id"] as? Int, let request = pending.removeValue(forKey: id) {
                request.timer.cancel()
                request.continuation.resume(returning: message)
            }
        }
        if buffer.count > 16 * 1024 * 1024 { stop("MCP message exceeds 16 MiB") }
    }
}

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

    func ensureSkillServer(_ server: Server) throws {
        guard let owner = server.skillID, !owner.isEmpty,
              !server.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !server.command.isEmpty, !Self.isFriday(server) else {
            throw FridayError("Invalid skill MCP server")
        }
        if discovered[server.name] != nil { return }
        if let existing = savedServers().first(where: { $0.name == server.name }), existing.skillID == nil { return }
        try edit(server.name, server)
    }

    func removeSkillServer(named name: String, skillID: String) throws {
        guard let existing = savedServers().first(where: { $0.name == name }),
              existing.skillID == skillID else { return }
        try edit(name, nil)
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
        for server in try JSONDecoder().decode([Server].self, from: data) where !Self.isFriday(server) {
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
            for tool in tools {
                guard let raw = tool["name"] as? String, !raw.isEmpty, seen.insert(raw).inserted else { continue }
                let id = ToolID(server: name, tool: raw)
                let base = "mcp__\(Self.sanitize(name))__\(Self.sanitize(raw))"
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

    private static func schema(_ input: JSON) -> JSON {
        let declared = (input["type"] as? String)?.uppercased()
        let type: String
        if let declared, ["OBJECT", "ARRAY", "STRING", "NUMBER", "INTEGER", "BOOLEAN"].contains(declared) { type = declared }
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

@MainActor
enum MCPSelftest {
    static func run(_ args: [String]) async -> Int32 {
        do {
            let environment = ProcessInfo.processInfo.environment
            guard environment["FRIDAY_HOME"]?.isEmpty == false,
                  environment["FRIDAY_REGISTER_HOME"]?.isEmpty == false,
                  MCPRegistration.userHome.resolvingSymlinksInPath().standardizedFileURL.path
                    != FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path else {
                throw FridayError("Use scratch FRIDAY_HOME and FRIDAY_REGISTER_HOME for MCP selftests")
            }
            switch args.first {
            case "register": try MCPRegistration.registerAll()
            case "unregister": try MCPRegistration.unregisterAll()
            case "everything":
                guard args.count >= 2 else { throw FridayError("Usage: --selftest mcp everything <command> [args...]") }
                try await exercise(
                    Connections.Server(name: "everything", command: args[1], args: Array(args.dropFirst(2)),
                                       env: environment.filter { $0.key.lowercased().hasPrefix("npm_config_") }),
                    tool: "mcp__everything__echo", parameters: ["message": "Friday MCP echo"], expected: "Friday MCP echo"
                )
            case nil:
                guard let binary = Bundle.main.executablePath else { throw FridayError("Friday executable path is unavailable") }
                try await exercise(
                    Connections.Server(name: "loopback", command: "/usr/bin/env", args: [binary, "--mcp"]),
                    tool: "mcp__loopback__friday_core_memory", parameters: [:],
                    expected: "Friday MCP selftest fixture", seed: true
                )
            default: throw FridayError("Unknown MCP selftest action")
            }
            print("SELFTEST PASS mcp")
            return 0
        } catch {
            print("SELFTEST FAIL mcp: \(error.localizedDescription)")
            return 1
        }
    }

    private static func exercise(_ server: Connections.Server, tool: String, parameters: JSON, expected: String, seed: Bool = false) async throws {
        if seed { Memory.shared.core = expected }
        let connections = Connections()
        defer { connections.shutdown() }
        try connections.add(server)
        connections.start()
        for _ in 0..<450 {
            if connections.statuses[server.name]?.phase == .ready { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let status = connections.statuses[server.name], status.phase == .ready else {
            throw FridayError(connections.statuses[server.name]?.reason ?? "\(server.name) did not become ready")
        }
        print("ready: \(server.name), tools=\(status.toolCount)")
        print(String(decoding: encodeJSON(connections.declarations()), as: UTF8.self))
        guard await connections.run("not_ours", [:]) == nil,
              let result = await connections.run(tool, parameters),
              result["isError"] as? Bool != true,
              String(decoding: encodeJSON(result), as: UTF8.self).contains(expected) else {
            throw FridayError("Missing expected \(tool) call result")
        }
        print(String(decoding: encodeJSON(result), as: UTF8.self))
    }
}
