import Foundation

@MainActor
public final class ContextTools: ChatTools {
    private let context: ContextClient
    private var cached: [[String: Any]] = []
    static let cloudHandoff = false

    public init(context: ContextClient) {
        self.context = context
    }

    public func declarations() async -> [[String: Any]] {
        if !cached.isEmpty { return cached }
        cached = ((try? await context.tools()) ?? []).map { tool in
            var result: [String: Any] = ["name": tool["name"] ?? "", "description": tool["description"] ?? ""]
            let schema = tool["inputSchema"] as? [String: Any]
            let fields = schema?["properties"] as? [String: [String: Any]] ?? [:]
            if !fields.isEmpty {
                result["parameters"] = [
                    "type": "OBJECT",
                    "properties": fields.mapValues { ["type": "STRING", "description": $0["description"] ?? ""] },
                    "required": schema?["required"] ?? [String](),
                ]
            }
            return result
        }
        if !cached.isEmpty {
            cached.append([
                "name": "friday_mac_task",
                "description": "Hand Friday on the user's Mac something to do there: open, find, type or run something. The Mac asks the user to approve it unless they allowed automatic runs, and the result shows up as a chat. Use it only when the user wants something done on the Mac.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": ["text": ["type": "STRING", "description": "What the Mac should do, as one complete instruction"]],
                    "required": ["text"],
                ],
            ])
            cached.append([
                "name": "friday_agent_reply",
                "description": "Send the user's answer or follow-up instruction back to a waiting coding agent session on the Mac.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "event_id": ["type": "STRING", "description": "The agent event id to reply to"],
                        "text": ["type": "STRING", "description": "Free-text answer or follow-up instruction"],
                        "answers_json": ["type": "STRING", "description": "Optional JSON object mapping question id to {selected: string[], text: string}"],
                    ],
                    "required": ["event_id"],
                ],
            ])
            if ContextTools.cloudHandoff {
            cached.append([
                "name": "hand_off_task_cloud",
                "description": "Run a long task in a cloud sandbox instead of on the Mac, so it keeps going when the Mac is off. Give the goal and, for a code task, the git repo URL. Use only when the user asks to run it in the cloud.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "goal": ["type": "STRING", "description": "The whole task in the user's words, with every detail and constraint"],
                        "repo": ["type": "STRING", "description": "Git repo URL for a code task; omit for a non-code errand"],
                        "branch": ["type": "STRING", "description": "Optional git branch"],
                    ],
                    "required": ["goal"],
                ],
            ])
            cached.append([
                "name": "cloud_task_reply",
                "description": "Send a follow-up instruction or an answer to a running cloud hand-off session. Use the session id from hand_off_task_cloud.",
                "parameters": [
                    "type": "OBJECT",
                    "properties": [
                        "session_id": ["type": "STRING", "description": "The cloud session id"],
                        "text": ["type": "STRING", "description": "A follow-up instruction, or the free-text answer to a question"],
                        "request_id": ["type": "STRING", "description": "The pending request id, when answering a question"],
                        "answers_json": ["type": "STRING", "description": "Optional JSON object mapping question id to the answer"],
                    ],
                    "required": ["session_id"],
                ],
            ])
            }
        }
        return cached
    }

    public func label(_ name: String, _ arguments: [String: Any]) -> String {
        switch name {
        case "friday_core_memory": "Checking memory"
        case "friday_recall":
            (arguments["scope"] as? String) == "activity" ? "Looking at what you did on the Mac" : "Searching memory"
        case "friday_remember": "Saving to memory"
        case "friday_today": "Reading Today"
        case "friday_snapshots": "Looking at what you did on the Mac"
        case "friday_chronicle": "Reading your days"
        case "friday_mac_task": "Sending to your Mac"
        case "friday_agent_reply": "Replying to agent on your Mac"
        case "hand_off_task_cloud": "Running it in the cloud"
        case "cloud_task_reply": "Steering the cloud task"
        default: "Working"
        }
    }

    public func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        do {
            switch name {
            case "friday_mac_task":
                try await context.task(arguments["text"] as? String ?? "")
                return ["status": "ok", "message": "Sent to the Mac. It runs once the user approves it there, unless they allowed automatic runs."]
            case "friday_agent_reply":
                let eventID = (arguments["event_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !eventID.isEmpty else { return ["status": "error", "message": "Missing event_id"] }
                let text = arguments["text"] as? String ?? ""
                var answers: [String: ChatQuestionAnswer] = [:]
                if let raw = arguments["answers_json"] as? String, !raw.isEmpty, let data = raw.data(using: .utf8) {
                    answers = (try? JSONDecoder().decode([String: ChatQuestionAnswer].self, from: data)) ?? [:]
                }
                try await context.replyToEvent(eventID, mode: "ask_friday", answers: answers, text: text)
                return ["status": "ok", "message": "Sent your reply to the agent session on your Mac."]
            case "hand_off_task_cloud":
                let reply = try await context.cloudStart(goal: arguments["goal"] as? String ?? "", repo: arguments["repo"] as? String, branch: arguments["branch"] as? String)
                return cloudResult(reply, sessionID: reply["sessionId"] ?? "", fallback: "Running in the cloud.")
            case "cloud_task_reply":
                let sessionID = (arguments["session_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sessionID.isEmpty else { return ["status": "error", "message": "Missing session_id"] }
                let reply = try await context.cloudReply(sessionId: sessionID, text: arguments["text"] as? String, requestId: arguments["request_id"] as? String, answersJson: arguments["answers_json"] as? String)
                return cloudResult(reply, sessionID: sessionID, fallback: "Working in the cloud.")
            default:
                return try await context.tool(name, arguments.mapValues { "\($0)" })
            }
        } catch {
            return ["status": "error", "message": error.localizedDescription]
        }
    }

    private func cloudResult(_ reply: [String: Any], sessionID: Any, fallback: String) -> [String: Any] {
        if let error = reply["error"] as? String { return ["status": "error", "message": error] }
        let turn = reply["turn"] as? [String: Any] ?? [:]
        let question = (turn["pendingRequests"] as? [[String: Any]])?.first?["summary"] as? String
        let text = (turn["reply"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? question ?? fallback
        return ["status": "ok", "message": text, "session_id": sessionID]
    }
}
