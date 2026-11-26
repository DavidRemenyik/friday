import Foundation

enum Guide {
    static let name = "friday_guide"
    static let declaration: JSON = [
        "name": name,
        "description": "Read Friday's own manual before answering how to use or troubleshoot Friday. Omit topic to see the available sections.",
        "parameters": [
            "type": "OBJECT",
            "properties": ["topic": ["type": "STRING", "description": "A manual section: talk, setup, drop, chat, desktop, tasks, today, memory, activity, wiki, profile, reminders, extensive, connections, account, or settings."]],
        ],
    ]

    private static let sections: [String: String] = [
        "talk": """
            Hold the right ⌥ Option key, speak, and release to get a reply. In a hold-to-talk conversation, \
            hold again to speak and tap to end it. Tap it from idle to open an ongoing conversation with the microphone on. \
            Or just say "Hey Friday": she listens for her wake phrase on the Mac itself and opens a conversation when she hears it. \
            Change the phrase or turn it off in Dashboard > Voice & Keys > Wake Word, or from the menu. A conversation closes by itself after 30 seconds of quiet, \
            or after a few turns of only background noise. \
            Option shortcuts like ⌥2 for @ still type normally. \
            Use ⌃⌥Esc to stop the conversation and all running background tasks.
            """,
        "setup": """
            Follow the island checklist. Allow Microphone, Screen Recording, and Accessibility, then sign in for free \
            or use an existing Google Cloud project. You can say Yes or Skip when asked to seed memory from your \
            Mac account, git config, and local GitHub CLI account. To finish the lesson, hold the right ⌥ key and ask a real question. \
            If a permission was denied, reopen it from the checklist or System Settings → Privacy & Security.
            """,
        "desktop": """
            Ask Friday what is on your screen, to open or switch apps and tabs, or to type and operate controls. \
            Friday sees the screen with the pointer by default; ask to see another display by number. \
            Friday asks before sending messages, spending money, deleting things, changing account/security settings, \
            or doing something irreversible.
            """,
        "tasks": """
            Ask Friday to do longer work in the background while you keep talking. Ask for task status or to cancel tasks. \
            Use ⌃⌥Esc when you want to stop everything. Background tasks are distinct from the to-dos in Today.
            """,
        "today": """
            Open Today from the drop to see to-dos pulled from conversation and, when enabled on the Privacy page, recent \
            unread messages in Apple Mail while Mail is running. Mail automation requires permission; excerpts are sent to \
            the AI service for extraction. Tick an item to finish it, click its text to edit it, or add one on the last line. \
            Friday does not carry out the items automatically; a dot indicates a new nudge.
            """,
        "drop": """
            Friday lives in a small black drop. Drag it to any screen edge or corner and it latches there; drag it into \
            the notch to dock it. It stays visible when Friday is idle and moves to whichever screen your pointer is on. \
            Rest the pointer on it to show Talk, Chat, Dashboard and Today. While Friday works, \
            the drop only shows a small animation: bars when listening, a wave when speaking, a spinner when acting. \
            An orange dot means Friday has something for you; click the drop to read it.
            """,
        "chat": """
            Chat from the drop or the menu opens a small window that stays above other apps. Type and press Enter; \
            Friday can use the same tools and memory as by voice. Messages sent while she replies wait their turn. \
            The plus button starts a new chat, and after 30 idle minutes a new chat starts on its own.
            """,
        "memory": """
            Ask Friday to remember a preference or to recall what it knows. The Memory page in the Dashboard edits \
            core.md (notes always in her context) and searches saved memories. Skipping the onboarding identity seed \
            does not disable ordinary conversation memory.
            """,
        "activity": """
            Friday quietly keeps a local memory of what you do: the app, window title, and whole visible window text \
            every few seconds, plus how long you spend where. Every hour she writes a short summary, rolled up into \
            days, weeks, and months, and notes to-dos and promises. Ask "what was I just doing", "what was I doing \
            yesterday afternoon", "where did I see X", or "how long did I spend in Figma this week", or browse \
            Dashboard > Timeline. Password managers, private windows, sign-in pages, and banking or payment sites are \
            never captured, and secrets are masked. Pause capture or manage ignored apps and websites in Dashboard > \
            Privacy, or say "pause memory for an hour"; everything stays on this Mac in activity.sqlite.
            """,
        "wiki": """
            After a few hours of use, Friday automatically builds a local wiki of the people, projects, organizations, \
            tools, and topics that come up in your work, with a one-line summary and dated facts for each. Ask "what \
            do you know about X" or browse and search pages in Dashboard > Wiki.
            """,
        "profile": """
            About you (profile.md) is a short summary of who you are, what you work on, and how you like to work. \
            Friday refreshes it about weekly from your activity and wiki while keeping your edits. Ask Friday to read \
            or update it, or edit it directly in Dashboard > About you.
            """,
        "reminders": """
            Ask Friday to set one-off or repeating reminders, or scheduled prompts that check your day when due. You \
            can also turn on a morning brief and evening wrap with custom times, and allow short nudges (up to four a \
            day). Manage reminders, briefs, nudges, and recent delivered messages in Dashboard > Reminders.
            """,
        "extensive": """
            Extensive capture is an opt-in screen history mode that is off by default. Turn it on in Dashboard > \
            Privacy to save screenshots and on-screen text (using on-device OCR when a window exposes no text) on app \
            switches, clicks, scrolls, typing pauses, and clipboard copies. Frames stay on this Mac only under frames/ \
            for 14 days, and still respect pause, your ignore list, excluded categories, and secret masking.
            """,
        "connections": """
            Friday registers herself as an MCP server in Claude Code, Codex, VS Code, Claude Desktop, and Cursor, so \
            those apps can search her memory, read Today, hand her a task, or read your recent activity, activity \
            search, snapshots, chronicle summaries, time reports, wiki, and About you profile. She also uses external \
            MCP servers: the Connections page in the Dashboard lists the ones found in your Claude configs plus any \
            you add, and their tools work by voice and in chat.
            """,
        "account": """
            Sign in for free with Google or an email link from the checklist, the menu or the Account page. Free use \
            has a daily limit. Developers can instead use their own Google Cloud project through the gcloud login.
            """,
        "settings": """
            Open the Dashboard from the drop, the menu or ⌘, in chat. Pages: Home (status and Today), Memory, \
            Timeline, Wiki, About you, Reminders, Voice & keys, Appearance, Connections, Privacy & permissions \
            (memory capture pause, ignore list, extensive capture, Mail to-dos, Launch at Login), Account, and Help \
            (this manual, what's new, Replay onboarding, Quit). Replay does not overwrite the earlier identity consent \
            choice. Launch at login starts quietly without opening the microphone.
            """,
    ]

    static func run(_ arguments: JSON) -> JSON {
        let topic = (arguments["topic"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let section = sections[topic] { return ["topic": topic, "guide": section] }
        return ["guide": "Friday’s manual. Choose a topic to read a section.", "topics": sections.keys.sorted()]
    }

    static func selftest() -> Bool {
        let parameters = declaration["parameters"] as? JSON
        let properties = parameters?["properties"] as? JSON
        let index = run([:])["topics"] as? [String] ?? []
        let talk = run(["topic": " TALK "])
        return declaration["name"] as? String == name && properties?["topic"] != nil
            && index.contains("today") && index.contains("setup") && index == run(["topic": "unknown"])["topics"] as? [String]
            && talk["topic"] as? String == "talk" && (talk["guide"] as? String)?.contains("right ⌥") == true
            && index.allSatisfy { run(["topic": $0])["guide"] as? String != nil }
    }
}
