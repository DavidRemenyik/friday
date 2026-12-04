import Foundation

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
