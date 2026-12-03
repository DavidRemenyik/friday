import Foundation

enum Tools {
    static func declarations(live: Bool) -> [JSON] {
        let agentTools = live ? AgentBridge.toolDeclarations : AgentBridge.chatToolDeclarations
        let handoff = Desk.omoInstalled ? [Subagents.listProjectsDeclaration, Subagents.declaration] : []
        let list = shared + [Guide.declaration] + handoff + [IssueReporter.declaration] + (Config.cloudHandoffEnabled ? [Subagents.cloudDeclaration] : []) + Proactive.toolDeclarations + calendar + agentTools + Connections.shared.declarations() + Plugins.shared.declarations()
        guard live else { return list + chatOnly }
        return (list + liveOnly).map { $0.merging(["behavior": ["draw", "animate", "use_computer"].contains(($0["name"] as? String) ?? "") ? "NON_BLOCKING" : "BLOCKING"]) { $1 } }
    }

    private static let calendar = [CalendarEvent.declaration, CalendarEvent.dayDeclaration] + GoogleCalendar.toolDeclarations

    static let showsScreen: Set<String> = ["look_at_screen", "show_screen", "calendar_event", "calendar_day"]

    static func describe(_ name: String, _ arguments: JSON) -> String {
        let text = { (key: String) in String(((arguments[key] as? String) ?? "").prefix(40)) }
        switch name {
        case "open_app": return "Opening \(text("name"))"
        case "open_url": return "Opening \(text("url"))"
        case "calendar_event": return "Booking an event"
        case "calendar_day": return "Opening a calendar day"
        case "calendar_find": return "Checking your calendar"
        case "calendar_change": return "Changing an event"
        case "calendar_delete": return "Deleting an event"
        case "calendar_connect": return "Connecting Google Calendar"
        case "type_text": return "Typing"
        case "press_keys": return "Pressing \(text("keys"))"
        case "list_open": return "Checking what is open"
        case "list_tabs": return "Checking your tabs"
        case "switch_tab": return "Switching tab"
        case "show_screen": return "Looking at another screen"
        case "look_at_screen": return "Looking at the screen"
        case "ignore_audio": return "Ignoring background sound"
        case "run_shell": return "Running a command"
        case "draw": return "Drawing on your screen"
        case "animate": return "Animating on your screen"
        case "take_over": return "Asking to take over"
        case "use_computer": return "Working on your screen"
        case "web_search": return "Searching the web"
        case "list_files": return "Looking through \(text("path"))"
        case "read_file": return "Reading \((text("path") as NSString).lastPathComponent)"
        case "search_files": return "Searching for \(text("query"))"
        case "read_field": return "Reading the field"
        case "write_text": return "Writing"
        case "replay_lesson": return "Replaying a lesson"
        case "remember": return "Saving to memory"
        case "recall": return "Checking memory"
        case "read_snapshots": return "Reading saved screen text"
        case "pause_capture": return "Updating capture"
        case Guide.name: return "Checking Friday's guide"
        case "set_reminder": return "Setting a reminder"
        case "list_reminders", "nudge_history": return "Checking reminders"
        case "cancel_reminder": return "Cancelling a reminder"
        case "set_briefs": return "Updating your briefs"
        case "ask_question": return "Asking you a question"
        case "agent_list_sessions": return "Checking open coding agents"
        case "agent_read_context": return "Reading agent context"
        case "agent_send_prompt": return "Prompting your agent"
        case "agent_answer_question": return "Answering your agent"
        case "hand_off_task": return "Handing it off"
        case "list_projects": return "Checking your projects"
        case "hand_off_task_cloud": return "Handing it to the cloud"
        case IssueReporter.name: return "Opening a GitHub issue"
        default: return name
        }
    }

    static func run(_ name: String, _ arguments: JSON) async -> JSON {
        finished(await dispatch(name, arguments))
    }

    static let resultLimit = 20_000

    static func finished(_ raw: JSON) -> JSON {
        var result = raw
        result["status"] = raw["error"] == nil ? "ok" : "error"
        if let message = raw["error"] ?? raw["note"] { result["message"] = message }
        for key in ["ok", "error", "note"] { result[key] = nil }
        let data = encodeJSON(result)
        guard data.count > resultLimit, let text = String(data: data, encoding: .utf8) else { return result }
        return ["status": "ok", "result_start": String(text.prefix(resultLimit)),
                "message": "Cut to the first \(resultLimit) of \(text.count) characters. Ask the tool for something narrower if you need more."]
    }

    private static func dispatch(_ name: String, _ arguments: JSON) async -> JSON {
        let text = { (key: String) in (arguments[key] as? String) ?? "" }
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let computer = Computer.shared
        if let result = await Proactive.runTool(name, arguments) { return result }
        if let result = await GoogleCalendar.runTool(name, arguments) { return result }
        if let result = await AgentBridge.runTool(name, arguments) { return result }
        if let result = await Connections.shared.run(name, arguments) { return result }
        if let result = await Plugins.shared.run(name, arguments) { return result }
        switch name {
        case "web_search":
            do { return try await Provider.webSearch(text("query"), snapshot: await MainActor.run { Provider.shared.snapshot() }) }
            catch { return ["error": (error as? FridayError)?.message ?? error.localizedDescription] }
        case "list_files": return await offMain { Files.list(text("path")) }
        case "read_file": return await offMain { Files.read(text("path"), from: Int(number("from_line"))) }
        case "search_files": return await offMain { Files.search(text("path"), for: text("query")) }
        case "read_field": return await Writer.shared.readField()
        case "write_text": return await Writer.shared.write(text("text"), whole: arguments["replace_all"] as? Bool ?? false)
        case "open_app": return await input { computer.openApp(text("name")) }
        case "open_url": return await input { computer.openURL(text("url")) }
        case "calendar_event": return await GoogleCalendar.shared.book(arguments)
        case "calendar_day": return await CalendarEvent.openDay(arguments)
        case "type_text": return await input { computer.typeText(text("text")) }
        case "press_keys": return await input { computer.pressKeys(text("keys")) }
        case "list_open": return await offMain { computer.listOpen() }
        case "list_tabs": return await offMain { ["chrome_tabs": computer.chromeTabs()] }
        case "switch_tab": return await input { computer.switchTab(text("id")) }
        case "show_screen": return Screen.show(Int(number("screen")))
        case "run_shell": return await offMain { computer.shell(text("command")) }
        case "draw": return await Lessons.shared.draw(request: text("request"), speak: false)
        case "animate": return await Manim.shared.animate(request: text("request"), speak: false)
        case "use_computer": return await TakeOver.shared.startUnattended(text("goal"))
        case "take_over": return await TakeOver.shared.offerAndWait(text("goal"))
        case "hand_off_task": return await Subagents.shared.handOff(goal: text("goal"), folder: text("folder"), agent: text("agent"), casual: text("kind") == "casual", newProject: text("new_project"))
        case "list_projects":
            let projects = await Subagents.shared.projects()
            guard !projects.isEmpty else { return ["projects": [JSON](), "message": "Friday Agent Chat has no projects, or is not installed."] }
            return ["projects": projects.map { ["name": $0.title, "folder": $0.path] }]
        case "hand_off_task_cloud": return await Subagents.shared.handOff(goal: text("goal"), folder: text("folder"), agent: text("agent"), cloud: true)
        case "replay_lesson": return await Lessons.shared.replay(text("name"))
        case "remember":
            let kind = text("kind")
            let title = text("title")
            let added = Memory.shared.add(kind: kind.isEmpty ? "fact" : kind, text: text("text"), title: title.isEmpty ? nil : title)
            return ["ok": true, "stored": added]
        case "recall":
            let scope = text("scope")
            let days = Int(number("days"))
            return Memory.shared.recall(query: text("query"), scope: scope.isEmpty ? "all" : scope, days: days > 0 ? days : 30)
        case "read_snapshots":
            return Chronicle.readSnapshots(ids: text("ids"))
        case "pause_capture":
            let minutes = arguments["minutes"] as? Int
            if arguments["minutes"] != nil, minutes == nil || (minutes ?? 0) < 0 { return ["error": "Use nonnegative whole minutes."] }
            Capture.shared.pause(minutes: minutes)
            return ["paused": Capture.shared.paused]
        case Guide.name: return Guide.run(arguments)
        case IssueReporter.name: return await IssueReporter.shared.report(title: text("title"), description: text("description"), labels: text("labels"))
        default:
            return ["error": "Unknown tool \(name)"]
        }
    }

    private static func offMain(_ work: @escaping () -> JSON) async -> JSON {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    private static func input(_ work: @escaping () -> JSON) async -> JSON {
        var result = await offMain(work)
        await Screen.settle()
        if result["error"] == nil { result["front"] = await offMain { ["front": Computer.shared.front()] }["front"] }
        return result
    }

    private static func declaration(_ name: String, _ description: String, _ properties: JSON = [:], required: [String] = []) -> JSON {
        var result: JSON = ["name": name, "description": description]
        if !properties.isEmpty {
            result["parameters"] = ["type": "OBJECT", "properties": properties, "required": required]
        }
        return result
    }

    private static func string(_ description: String) -> JSON { ["type": "STRING", "description": description] }
    private static func coordinate(_ description: String) -> JSON { ["type": "NUMBER", "description": description] }
    private static func boolean(_ description: String) -> JSON { ["type": "BOOLEAN", "description": description] }

    private static let shared: [JSON] = [
        declaration("list_open", "List the screens, every running app with its window titles and which screen each window is on."),
        declaration("draw", "Draw on the user's screen, each mark tied to a short spoken line: either a clean 3D hologram (built from boxes, cylinders, cones, spheres, capsules, toruses, tubes, 3D arrows, pipes, gears, springs, polyhedra, extrusions, lathes and organic blobs, with crisp labels and subtle motion) or 2D marks (rings, arrows, frames, name pills, notes) on what is visible. Prefer 3D generously for explanations, concepts, system architectures, flows, mechanisms, objects and scenes; use 2D marks when pointing at specific UI elements on screen. Call it on your own, without being asked, whenever a picture would explain better than words. Never refuse a drawing or 3D request because the subject is abstract, complex or stylized: always call draw and try your best. It looks at the screen itself and starts drawing at once. In voice mode, say a brief 2 to 4 word intro as it starts, then speak each explanation line smoothly as it arrives without calling other tools.",
                    ["request": string("What to show or explain, in the user's words")], required: ["request"]),
        declaration("animate", "Render and play a smooth 3Blue1Brown-style Manim animation transparently over the user's desktop, with crisp math equations (Typst), graphs, vector transforms, algorithms, physics, or step-by-step visual proofs. Use animate when the user asks for a Manim animation or wants a mathematical, algorithmic, graphical, or animated visual explanation; keep draw for instant UI pointing and quick 3D holograms. Renders in a few seconds and plays transparently on screen. In voice mode, stay silent until the explanation arrives, then speak it smoothly in one turn without calling other tools.",
                    ["request": string("What to animate and explain, in the user's words")], required: ["request"]),
        declaration("replay_lesson", "Replay a drawing that was saved earlier, spoken aloud. Leave name empty for the latest.", ["name": string("Part of the lesson's title, or empty")]),
        declaration("recall", "Search Friday's Markdown memory (facts, preferences, procedures, people), daily summaries, and screen activity. Use scope 'all' (default), 'memory', 'activity', 'recent' (pass minutes in query or empty for 30), or 'summary' (pass today, yesterday, this week, last week, or YYYY-MM-DD in query).",
                    ["query": string("What to look for, a period for scope=summary, or minutes for scope=recent"),
                     "scope": string("all, memory, activity, recent, or summary"),
                     "days": ["type": "INTEGER", "description": "Days back for activity search, default 30"]], required: ["query"]),
        declaration("remember", "Save a lasting fact, preference, procedure, or person note to Friday's memory, or pass kind 'core' to add a standing line to core.md.",
                    ["text": string("One self-contained sentence"),
                     "kind": string("fact, preference, procedure, person, or core"),
                     "title": string("Optional short 2-5 word title")], required: ["text"]),
        declaration("read_snapshots", "Read the full verbatim captured text of activity snapshots by comma-separated id. Always call this before quoting exact wording or numbers from a screen search.",
                    ["ids": string("Comma-separated snapshot ids from recall")], required: ["ids"]),
        declaration("list_files", "List a folder's files and subfolders (three levels deep) on the Mac, read-only. Use it to find your way around the user's projects (list_projects gives their folders) and their docs: README, AGENTS.md, docs/.",
                    ["path": string("Folder, absolute or starting with ~, for example ~/projects/friday")], required: ["path"]),
        declaration("read_file", "Read a text file on the Mac, read-only, such as source code, a README or other documentation. Long files come in parts: pass next_line from the result as from_line to read on.",
                    ["path": string("File, absolute or starting with ~"), "from_line": ["type": "INTEGER", "description": "First line to read, default 1"]], required: ["path"]),
        declaration("search_files", "Find files under a folder on the Mac, read-only, case-insensitive. names lists files and folders whose name contains the query (instant, so search by a word from the name first); matches lists file:line: text where a file's text contains it.",
                    ["path": string("Folder to search, absolute or starting with ~"), "query": string("Exact text to find")], required: ["path", "query"]),
        declaration("read_field", "Read the text field where the user's cursor is, in any app: its whole text, what is selected, and the app. Call it before editing text that is already there."),
        declaration("write_text", "Write your own finished text into the text field where the user's cursor is, in any app: it replaces the selected text, or goes in at the cursor when nothing is selected; replace_all swaps the field's whole text. Write the exact final text yourself, never an instruction. The user can undo it with Cmd+Z.",
                    ["text": string("The exact text to put in the field"), "replace_all": boolean("Replace the field's whole text, for rewriting or editing what is there (read it first with read_field)")], required: ["text"]),
        declaration("pause_capture", "Pause passive screen capture for a number of minutes, indefinitely if omitted, or resume with 0.",
                    ["minutes": ["type": "INTEGER", "description": "Minutes to pause, 0 to resume, omit for indefinite"]]),
    ]

    private static let chatOnly: [JSON] = [
        declaration("type_text", "Type text with the keyboard into the focused field. A newline presses Return. The result names the app that received it and, in typed_into, the field and how its text now ends: check it is the field you meant.",
                    ["text": string("Text to type")], required: ["text"]),
        declaration("press_keys", "Press one key or shortcut, for example cmd+n, cmd+shift+p, return, escape, down. The result names the app that received it and, in front, the app and element that have focus afterwards.",
                    ["keys": string("Key combination")], required: ["keys"]),
        declaration("take_over", "Do a job with several steps on the user's screen for them. A card asks the user first; after their yes a driver works the mouse and keyboard and reports back.",
                    ["goal": string("The whole job in the user's words, with every detail they gave")], required: ["goal"]),
        declaration("open_app", "Open or bring forward a Mac app by name.", ["name": string("App name, for example Safari")], required: ["name"]),
        declaration("open_url", "Open a URL in the default browser.", ["url": string("Full URL including https://")], required: ["url"]),
        declaration("list_tabs", "List every Google Chrome tab with its id, title and address."),
        declaration("switch_tab", "Bring a Google Chrome tab to the front by its id from list_tabs.", ["id": string("Tab id from list_tabs")], required: ["id"]),
        declaration("run_shell", "Run a zsh command on the Mac and return its output. Use for files, system info and scripting.",
                    ["command": string("Command line")], required: ["command"]),
    ]

    private static let liveOnly: [JSON] = [
        declaration("use_computer", "Hand any action on the screen to the computer-use driver: clicking, typing, shortcuts, scrolling, opening apps or pages, or a job with several steps. It starts at once, holds the mouse and keyboard while it works, and sends you short progress lines to speak.",
                    ["goal": string("What to do, in the user's words, with every detail they gave")], required: ["goal"]),
        declaration("end_conversation", "Close the conversation when the user says goodbye or asks you to stop listening."),
        declaration("look_at_screen", "Get a fresh screenshot. One arrives on its own after each of your screen actions; call this when you need to look again, for example after waiting for something to load."),
        declaration("click", "Click a point on the latest screenshot. The pointer glides there visibly first. Coordinates are 0-1000: x from the left edge, y from the top edge. Aim at the middle of the control. The result names what was under the point and its app, and in front the app and element that have focus afterwards.",
                    ["x": coordinate("0-1000 from left"), "y": coordinate("0-1000 from top"), "right": boolean("Right click"), "double": boolean("Double click: opens a file or app icon in a Finder window or on the desktop")],
                    required: ["x", "y"]),
        declaration("scroll", "Scroll with the mouse wheel over a point on the latest screenshot: only the list, page or pane under that point scrolls, so aim at the thing to scroll (for \"here\", aim at the pointer). The result names what was under the point. Pass pages for a distance or to for an end.",
                    ["x": coordinate("0-1000 from left"), "y": coordinate("0-1000 from top"),
                     "pages": coordinate("Screenfuls: 1 is about one screen, 0.3 a little, 3 a lot. Positive goes down (or right), negative up (or left)"),
                     "to": string("top or bottom to go all the way to an end (left or right when horizontal)"),
                     "horizontal": boolean("Scroll sideways instead")],
                    required: ["x", "y"]),
        declaration("show_screen", "Choose which screen your screenshots show. By default they follow the screen the pointer is on; this switches back when the pointer moves to another screen.",
                    ["screen": coordinate("Screen number from list_open, or 0 to follow the pointer again")], required: ["screen"]),
        declaration("ignore_audio", "Call instead of replying when what you heard was not meant for you: background noise, music, a TV, or people talking to each other. Say nothing."),
    ]
}
