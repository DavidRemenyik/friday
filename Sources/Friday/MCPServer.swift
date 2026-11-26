import CoreFoundation
import Darwin
import Foundation

enum MCPCommandLine {
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--mcp" {
            Task { @MainActor in exit(await MCPServer.run()) }
            dispatchMain()
        }
        if let flag = arguments.firstIndex(of: "--selftest"),
           arguments.dropFirst(flag + 1).first == "mcp" {
            Task { @MainActor in exit(await Selftest.run(Array(arguments.dropFirst(flag + 1)))) }
            dispatchMain()
        }
    }
}

enum MCPWire {
    static let current = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"]
    static let prefix = "io.modelcontextprotocol/"
    static let identity = ["name": "friday", "version": "1.0.0"]

    static func frame(_ object: JSON) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) + Data([10])
    }
}

@MainActor
final class MCPServer {
    private var initialized = false
    private let output: FileHandle

    private init(output: FileHandle) { self.output = output }

    static func run() async -> Int32 {
        let fd = dup(STDOUT_FILENO)
        guard fd >= 0 else { return 1 }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) != -1,
              dup2(STDERR_FILENO, STDOUT_FILENO) != -1 else { return 1 }
        signal(SIGPIPE, SIG_IGN)
        let server = MCPServer(output: output)
        while let line = await nextLine() {
            do {
                if let reply = await server.handle(line) {
                    try output.write(contentsOf: MCPWire.frame(reply))
                }
            } catch {
                Log.write("mcp: stdout closed: \(error.localizedDescription)")
                return 1
            }
        }
        return 0
    }

    private nonisolated static func nextLine() async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: readLine()) }
        }
    }

    private func handle(_ line: String) async -> JSON? {
        func failure(_ id: Any, _ code: Int, _ message: String) -> JSON {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        }
        let null = NSNull()
        guard let raw = try? JSONSerialization.jsonObject(with: Data(line.utf8), options: [.fragmentsAllowed]) else {
            return failure(null, -32700, "Parse error")
        }
        guard let request = raw as? JSON,
              request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else {
            return failure(null, -32600, "Invalid request")
        }
        guard let id = request["id"] else { return nil }
        let number = id as? NSNumber
        guard id is String || (number.map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false) else {
            return failure(null, -32600, "Invalid request ID")
        }
        guard let params = (request["params"] ?? JSON()) as? JSON else {
            return failure(id, -32602, "Expected an object for params")
        }
        let version = (params["_meta"] as? JSON)?[MCPWire.prefix + "protocolVersion"]
        let modern = version != nil || method == "server/discover"
        func success(_ result: JSON) -> JSON {
            var result = result
            if modern {
                result["_meta"] = [MCPWire.prefix + "serverInfo": MCPWire.identity]
                result["resultType"] = "complete"
            }
            return ["jsonrpc": "2.0", "id": id, "result": result]
        }
        let capabilities: JSON = ["tools": JSON()]
        if version != nil && version as? String != MCPWire.current {
            return ["jsonrpc": "2.0", "id": id, "error": [
                "code": -32022, "message": "Unsupported protocol version",
                "data": ["requested": version ?? null, "supported": [MCPWire.current]],
            ] as JSON]
        }
        switch method {
        case "server/discover":
            return success(["supportedVersions": [MCPWire.current], "capabilities": capabilities])
        case "initialize" where !modern:
            guard let offered = params["protocolVersion"] as? String else {
                return failure(id, -32602, "Expected a string protocolVersion")
            }
            initialized = true
            return success(["protocolVersion": MCPWire.legacy.contains(offered) ? offered : MCPWire.legacy[0],
                            "capabilities": capabilities, "serverInfo": MCPWire.identity])
        case "ping" where !modern:
            return success([:])
        case "tools/list", "tools/call":
            guard version != nil || initialized else {
                return failure(id, -32600, "Initialize first or supply the current protocol version in _meta")
            }
            if method == "tools/list" {
                guard params["cursor"] == nil else { return failure(id, -32602, "Invalid cursor") }
                return success(["tools": Self.tools.map(\.schema)])
            }
            guard let name = params["name"] as? String,
                  let tool = Self.tools.first(where: { $0.name == name }) else {
                return failure(id, -32602, "Missing or unknown tool name")
            }
            guard let args = (params["arguments"] ?? JSON()) as? JSON,
                  args.allSatisfy({ key, value in tool.fields[key] != nil && value is String }),
                  tool.required.allSatisfy({ key in
                      (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                  }) else {
                return failure(id, -32602, "Invalid arguments for \(name)")
            }
            do {
                let result = try await call(name, args)
                let text = String(decoding: encodeJSON(result), as: UTF8.self)
                var payload: JSON = ["content": [["type": "text", "text": text]]]
                if modern { payload["structuredContent"] = result }
                return success(payload)
            } catch {
                return success(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            return failure(id, -32601, "Method not found")
        }
    }

    private func call(_ name: String, _ args: JSON) async throws -> JSON {
        switch name {
        case "friday_recall":
            let matches = Memory.shared.search(args["query"] as? String ?? "")
            return ["memories": matches.map { ["id": $0.id, "kind": $0.kind, "text": $0.text] as JSON }]
        case "friday_remember":
            let kind = (args["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ["stored": Memory.shared.add(kind: kind.isEmpty ? "fact" : kind, text: args["text"] as? String ?? "")]
        case "friday_core_memory":
            return ["core": Memory.shared.core]
        case "friday_today":
            let url = Config.home.appendingPathComponent("today.json")
            let data: Data
            do { data = try Data(contentsOf: url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return ["today": [JSON]()] }
            guard let list = try JSONSerialization.jsonObject(with: data) as? [JSON] else {
                throw FridayError("today.json must contain an array of objects")
            }
            return ["today": list]
        case "friday_task":
            let workers = Workers()
            let job = workers.start(goal: args["goal"] as? String ?? "")
            await job.work?.value
            withExtendedLifetime(workers) {}
            guard job.status == "done" else { throw FridayError(job.result.isEmpty ? job.status : job.result) }
            return ["result": job.result]
        case "friday_wiki":
            let page = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? "wiki_search" : "wiki_page"
            guard let result = await Personal.runTool(page, args) else { throw FridayError("Unknown tool \(name)") }
            if let error = result["error"] as? String { throw FridayError(error) }
            return result
        case "friday_about_me":
            return await Personal.runTool("about_me", [:]) ?? [:]
        default:
            guard let tool = Self.activityTools[name] else { throw FridayError("Unknown tool \(name)") }
            var arguments = args
            for key in ["minutes", "days"] {
                if let text = args[key] as? String { arguments[key] = Int(text.trimmingCharacters(in: .whitespaces)) }
            }
            guard let result = await Chronicle.runTool(tool, arguments) else { throw FridayError("Unknown tool \(name)") }
            if let error = result["error"] as? String { throw FridayError(error) }
            return result
        }
    }

    private static let activityTools = [
        "friday_recent_activity": "recent_activity", "friday_search_activity": "recall_activity",
        "friday_snapshots": "read_snapshots", "friday_chronicle": "activity_summary", "friday_time_report": "time_report",
    ]

    private struct Tool {
        let name: String
        let description: String
        var fields: [String: String] = [:]
        var required: [String] = []

        var schema: JSON {
            ["name": name, "description": description,
             "inputSchema": ["type": "object", "properties": fields.mapValues { ["type": "string", "description": $0] },
                             "required": required, "additionalProperties": false] as JSON]
        }
    }

    private static let tools = [
        Tool(name: "friday_core_memory", description: "Read Friday's short core notes about the user."),
        Tool(name: "friday_recall", description: "Search Friday's saved facts, preferences and procedures.",
             fields: ["query": "Terms to look up"], required: ["query"]),
        Tool(name: "friday_remember", description: "Save a durable note to Friday's long-term memory.",
             fields: ["text": "One self-contained note", "kind": "Fact, preference or procedure; defaults to fact"], required: ["text"]),
        Tool(name: "friday_task", description: "Run a task on this Mac through Friday's background worker and wait for the result. The worker can see the screen, control apps, and run shell commands. Use only for a specific task the user has approved.",
             fields: ["goal": "Self-contained approved task and desired result"], required: ["goal"]),
        Tool(name: "friday_today", description: "Read Friday's current Today list, including done items."),
        Tool(name: "friday_recent_activity", description: "What the user was just doing on this Mac: the windows seen in the last minutes, oldest first, with their on-screen text. Start here when they say 'this' or 'that thing'.",
             fields: ["minutes": "How far back to look, default 30"]),
        Tool(name: "friday_search_activity", description: "Full-text search over everything the user has had on screen (apps, documents, pages, chats) and Friday's period summaries. Excerpts are short; open the ids with friday_snapshots before quoting.",
             fields: ["query": "Words that must all appear", "days": "How many days back, default 30"], required: ["query"]),
        Tool(name: "friday_snapshots", description: "Read the full captured text of activity snapshots by id.",
             fields: ["ids": "Comma-separated snapshot ids from a search or recent activity"], required: ["ids"]),
        Tool(name: "friday_chronicle", description: "Read Friday's summaries of what the user did in a period.",
             fields: ["period": "today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD"], required: ["period"]),
        Tool(name: "friday_time_report", description: "Tracked screen time by project or app for a period. This is sampled foreground time, not a timesheet.",
             fields: ["range": "today, yesterday, this week, or last week"], required: ["range"]),
        Tool(name: "friday_wiki", description: "Friday's pages on the people, projects, organisations, tools and topics in the user's life. Pass query to search (empty lists the latest), or name to read one page with its dated facts.",
             fields: ["query": "Words to search for", "name": "Exact page name to open", "type": "person, project, org, tool or topic"]),
        Tool(name: "friday_about_me", description: "Friday's profile of the user: who they are, what they work on and how they like to work."),
    ]
}
