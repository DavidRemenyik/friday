import Darwin
import Foundation

@MainActor
final class MCPPeer {
    private struct Pending {
        let continuation: CheckedContinuation<JSON, Error>
        let timer: Task<Void, Never>
    }

    private static let inheritedEnv: Set<String> = ["HOME", "USER", "LOGNAME", "PATH", "SHELL", "TMPDIR", "LANG", "FRIDAY_HOME", "FRIDAY_REGISTER_HOME"]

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
        var environment = ProcessInfo.processInfo.environment.filter { Self.inheritedEnv.contains($0.key) || $0.key.hasPrefix("LC_") }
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
