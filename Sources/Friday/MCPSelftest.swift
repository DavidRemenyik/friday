import Foundation

@MainActor
enum MCPSelftest {
    static func run(_ args: [String]) async -> Int32 {
        do {
            guard Env.home != nil, Env.registerHome != nil,
                  MCPRegistration.userHome.resolvingSymlinksInPath().standardizedFileURL.path
                    != FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path else {
                throw FridayError("Use scratch FRIDAY_HOME and FRIDAY_REGISTER_HOME for MCP selftests")
            }
            switch args.first {
            case "register": try MCPRegistration.registerAll()
            case "unregister": try MCPRegistration.unregisterAll()
            case "cloud-coding-registration": try codingRegistration()
            case "everything":
                guard args.count >= 2 else { throw FridayError("Usage: --selftest mcp everything <command> [args...]") }
                try await exercise(
                    Connections.Server(name: "everything", command: args[1], args: Array(args.dropFirst(2)),
                                       env: ProcessInfo.processInfo.environment.filter { $0.key.lowercased().hasPrefix("npm_config_") }),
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

    private static func codingRegistration() throws {
        let files = FileManager.default
        let home = MCPRegistration.userHome
        let agent = home.appendingPathComponent(".omo/agent")
        try files.createDirectory(at: agent, withIntermediateDirectories: true)
        try files.createDirectory(at: Account.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: Account.file)

        let models = agent.appendingPathComponent("models.json")
        let auth = agent.appendingPathComponent("auth.json")
        let unrelated: JSON = ["type": "api_key", "key": "fixture-unrelated"]
        try encodeJSON(["providers": [
            "ollama": ["api": "openai-completions", "baseUrl": "http://localhost:11434/v1"],
            "friday-cloud": ["apiKey": ["$file": "fixture-old-reference"]],
        ]]).write(to: models)
        try encodeJSON(["ollama": unrelated, "friday-cloud": ["type": "api_key", "key": "fixture-old-key"]]).write(to: auth)

        try MCPRegistration.registerAll()
        try MCPRegistration.registerAll()
        let secret = try String(contentsOf: CloudCoding.keyFile, encoding: .utf8)
        let providers = decodeJSON(try Data(contentsOf: models))?["providers"] as? JSON ?? [:]
        let entry = providers[CloudCoding.provider] as? JSON ?? [:]
        let credentials = decodeJSON(try Data(contentsOf: auth)) ?? [:]
        let key = credentials[CloudCoding.provider] as? JSON ?? [:]
        let ledger = try String(contentsOf: Config.home.appendingPathComponent("mcp-registration.json"), encoding: .utf8)
        let records = (decodeJSON(Data(ledger.utf8))?[home.path] as? JSON) ?? [:]
        let modelRecord = records[CloudCoding.provider] as? JSON ?? [:]
        let authRecord = records["\(CloudCoding.provider)-auth"] as? JSON ?? [:]
        guard entry["apiKey"] == nil, entry["models"] != nil, providers["ollama"] != nil,
              key["type"] as? String == "api_key", key["key"] as? String == secret,
              credentials["ollama"] != nil,
              (try files.attributesOfItem(atPath: auth.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              modelRecord["original"] is NSNull, authRecord["original"] is NSNull,
              !ledger.contains(secret), !ledger.contains("fixture-old-key") else {
            throw FridayError("Friday Cloud registration exposed a key or lost a provider")
        }

        try MCPRegistration.unregisterAll()
        let afterModels = decodeJSON(try Data(contentsOf: models))?["providers"] as? JSON ?? [:]
        let afterAuth = decodeJSON(try Data(contentsOf: auth)) ?? [:]
        guard afterModels[CloudCoding.provider] == nil, afterModels["ollama"] != nil,
              afterAuth[CloudCoding.provider] == nil, afterAuth["ollama"] != nil else {
            throw FridayError("Friday Cloud unregistration changed unrelated providers")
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
