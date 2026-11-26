import Foundation

enum Tools {
    static func declarations(live: Bool) -> [JSON] {
        var list = shared + [Guide.declaration] + Chronicle.toolDeclarations + Personal.toolDeclarations
            + Extensive.toolDeclarations + Proactive.toolDeclarations + Connections.shared.declarations()
        if live { list += liveOnly }
        guard live else { return list }
        return list.map { declaration in
            var copy = declaration
            copy["behavior"] = (declaration["name"] as? String) == "delegate_task" ? "NON_BLOCKING" : "BLOCKING"
            return copy
        }
    }

    static let changesScreen: Set<String> = [
        "open_app", "open_url", "press_element", "set_text", "click", "type_text", "press_keys", "scroll", "switch_tab", "show_screen", "look_at_screen",
    ]

    static func describe(_ name: String, _ arguments: JSON) -> String {
        let text = { (key: String) in String(((arguments[key] as? String) ?? "").prefix(40)) }
        switch name {
        case "open_app": return "Opening \(text("name"))"
        case "open_url": return "Opening \(text("url"))"
        case "read_ui": return "Reading the window"
        case "press_element": return "Pressing a control"
        case "set_text", "type_text": return "Typing"
        case "click": return "Clicking"
        case "press_keys": return "Pressing \(text("keys"))"
        case "scroll": return "Scrolling"
        case "list_open": return "Checking what is open"
        case "switch_tab": return "Switching tab"
        case "show_screen": return "Looking at another screen"
        case "look_at_screen": return "Looking at the screen"
        case "ignore_audio": return "Ignoring background sound"
        case "run_shell": return "Running a command"
        case "remember", "update_core_memory": return "Saving to memory"
        case "recall": return "Checking memory"
        case "delegate_task": return "Starting a background task"
        case "task_status": return "Checking tasks"
        case "cancel_tasks": return "Stopping tasks"
        case Guide.name: return "Checking Friday's guide"
        case "recall_activity", "activity_summary", "recent_activity", "read_snapshots": return "Looking back at your day"
        case "time_report": return "Adding up your time"
        case "add_time_rule": return "Saving a time rule"
        case "pause_capture": return "Pausing memory"
        case "wiki_search", "wiki_page": return "Checking what I know"
        case "about_me", "update_about_me": return "Checking your profile"
        case "search_screen", "screen_events": return "Checking your screen history"
        case "search_audio": return "Checking what was said"
        case "set_reminder": return "Setting a reminder"
        case "list_reminders", "nudge_history": return "Checking reminders"
        case "cancel_reminder": return "Cancelling a reminder"
        case "set_briefs": return "Updating your briefs"
        default: return name
        }
    }

    static func run(_ name: String, _ arguments: JSON) async -> JSON {
        let text = { (key: String) in (arguments[key] as? String) ?? "" }
        let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
        let flag = { (key: String) in (arguments[key] as? Bool) ?? false }
        let computer = Computer.shared
        if let result = await Chronicle.runTool(name, arguments) { return result }
        if let result = await Personal.runTool(name, arguments) { return result }
        if let result = await Extensive.runTool(name, arguments) { return result }
        if let result = await Proactive.runTool(name, arguments) { return result }
        if let result = await Connections.shared.run(name, arguments) { return result }
        switch name {
        case "open_app": return await input { computer.openApp(text("name")) }
        case "open_url": return await input { computer.openURL(text("url")) }
        case "read_ui":
            let app = text("app")
            let find = text("find")
            return await offMain { computer.readUI(app: app.isEmpty ? nil : app, find: find.isEmpty ? nil : find) }
        case "press_element": return await input { computer.pressElement(text("ref")) }
        case "set_text": return await input { computer.setText(text("ref"), text: text("text")) }
        case "click": return await input { computer.click(x: number("x"), y: number("y"), right: flag("right"), double: flag("double")) }
        case "type_text": return await input { computer.typeText(text("text"), app: text("app")) }
        case "press_keys": return await input { computer.pressKeys(text("keys"), app: text("app")) }
        case "scroll":
            return await input { computer.scroll(x: number("x"), y: number("y"), pages: number("pages"), to: text("to"), horizontal: flag("horizontal")) }
        case "list_open": return await offMain { computer.listOpen() }
        case "switch_tab": return await input { computer.switchTab(text("id")) }
        case "show_screen": return Screen.show(Int(number("screen")))
        case "run_shell": return await offMain { computer.shell(text("command")) }
        case "remember":
            let kind = text("kind")
            let added = Memory.shared.add(kind: kind.isEmpty ? "fact" : kind, text: text("text"))
            return ["ok": true, "stored": added]
        case "recall":
            return ["memories": Memory.shared.search(text("query")).map { "[\($0.kind)] \($0.text)" }]
        case "update_core_memory":
            Memory.shared.core = text("content")
            return ["ok": true]
        case Guide.name: return Guide.run(arguments)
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
        let result = await offMain(work)
        try? await Task.sleep(nanoseconds: 350_000_000)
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

    private static let keyboardTarget = "App that must receive the keys. It is brought to the front first, and nothing is typed if that fails. Pass it whenever you know the target app."

    private static let shared: [JSON] = [
        declaration("open_app", "Open or bring forward a Mac app by name.", ["name": string("App name, for example Safari")], required: ["name"]),
        declaration("open_url", "Open a URL in the default browser.", ["url": string("Full URL including https://")], required: ["url"]),
        declaration("read_ui", "List the controls and text of an app's front window with references like e12. A web page in Chrome may come back with little or no text; use the screen image when it does. Use before press_element or set_text. Long lists are shortened; pass find to search everything.",
                    ["app": string("App name; leave empty for the frontmost app"),
                     "find": string("Only list items whose label or text contains this, for example 'message' or a tab title")]),
        declaration("press_element", "Press a control by its reference from the latest read_ui.", ["ref": string("Reference such as e12")], required: ["ref"]),
        declaration("set_text", "Replace the text of a text field by its reference from the latest read_ui.",
                    ["ref": string("Reference such as e12"), "text": string("New text")], required: ["ref", "text"]),
        declaration("click", "Click a point on the screen. Coordinates are 0-1000 relative to the latest screen image: x from the left edge, y from the top edge.",
                    ["x": coordinate("0-1000 from left"), "y": coordinate("0-1000 from top"), "right": boolean("Right click"), "double": boolean("Double click")],
                    required: ["x", "y"]),
        declaration("type_text", "Type text with the keyboard. A newline presses Return. The result names the app that received it.",
                    ["text": string("Text to type"), "app": string(keyboardTarget)], required: ["text"]),
        declaration("press_keys", "Press one key or shortcut, for example cmd+n, cmd+shift+p, return, escape, down. The result names the app that received it.",
                    ["keys": string("Key combination"), "app": string(keyboardTarget)], required: ["keys"]),
        declaration("scroll", "Scroll with the mouse wheel over a point: the pointer moves there and only the list, page or pane under that point scrolls, so aim at the thing to scroll (for \"here\", aim at the pointer in the image). A narrow strip such as an icon sidebar may be only 2-4% of the screen wide: aim at its middle. The result names what was under the point; if that is not what you meant, aim again. Pass pages for a distance or to for an end.",
                    ["x": coordinate("0-1000 from left of the latest screen image"), "y": coordinate("0-1000 from top of the latest screen image"),
                     "pages": coordinate("Screenfuls: 1 is about one screen, 0.3 a little, 3 a lot. Positive goes down (or right), negative up (or left)"),
                     "to": string("top or bottom to go all the way to an end (left or right when horizontal)"),
                     "horizontal": boolean("Scroll sideways instead")],
                    required: ["x", "y"]),
        declaration("list_open", "List the screens, every running app with its window titles and which screen each window is on, and every Google Chrome tab with its id, title and address."),
        declaration("switch_tab", "Bring a Google Chrome tab to the front by its id from list_open.", ["id": string("Tab id from list_open")], required: ["id"]),
        declaration("show_screen", "Choose which screen your screen images show. By default they follow the screen the pointer is on; this switches back when the pointer moves to another screen.",
                    ["screen": coordinate("Screen number from list_open, or 0 to follow the pointer again")], required: ["screen"]),
        declaration("run_shell", "Run a zsh command on the Mac and return its output. Use for files, system info and scripting.",
                    ["command": string("Command line")], required: ["command"]),
        declaration("recall", "Search long-term memory for facts, preferences and saved procedures.", ["query": string("What to look for")], required: ["query"]),
        declaration("remember", "Save something lasting to long-term memory.",
                    ["text": string("One self-contained sentence"), "kind": string("fact, preference or procedure")], required: ["text"]),
    ]

    private static let liveOnly: [JSON] = [
        declaration("update_core_memory", "Rewrite your core memory, the short notes about the user that are always in your instructions. Pass the complete new content.",
                    ["content": string("Full new core memory, short bullet lines")], required: ["content"]),
        declaration("delegate_task", "Hand a longer, multi-step computer task to a background worker that can see and control the Mac. Returns immediately; you get a message starting with [task when it finishes.",
                    ["goal": string("Complete, self-contained description of the task and what result to report")], required: ["goal"]),
        declaration("task_status", "List background tasks and their state."),
        declaration("cancel_tasks", "Stop all running background tasks."),
        declaration("end_conversation", "Close the conversation when the user says goodbye or asks you to stop listening."),
        declaration("look_at_screen", "Get a fresh image of the screen. One arrives on its own when the user starts speaking and after your actions; call this when you need to look again."),
        declaration("ignore_audio", "Call instead of replying when what you heard was not meant for you: background noise, music, a TV, or people talking to each other. Say nothing."),
    ]
}
