import Foundation

enum Guide {
    static let name = "friday_guide"
    static let declaration: JSON = [
        "name": name,
        "description": "Read Friday's own manual before answering how to use or troubleshoot Friday. Omit topic to see the available sections.",
        "parameters": [
            "type": "OBJECT",
            "properties": ["topic": ["type": "STRING", "description": "A manual section: talk, setup, desktop, tasks, today, memory, or settings."]],
        ],
    ]

    private static let sections: [String: String] = [
        "talk": """
            Hold ⌃⌥Space (Control–Option–Space), speak, and release to get a reply. In a hold-to-talk conversation, \
            hold again to speak and tap to end it. Tap from idle to open an ongoing conversation with the microphone on. \
            Use ⌃⌥Esc to stop the conversation and all running background tasks.
            """,
        "setup": """
            Follow the island checklist. Allow Microphone, Screen Recording, and Accessibility, then sign in for free \
            or use an existing Google Cloud project. You can say Yes or Skip when asked to seed memory from your \
            Mac account, git config, and local GitHub CLI account. To finish the lesson, hold ⌃⌥Space and ask a real question. \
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
            Open Today from the island to see to-dos pulled from conversation and, when enabled, recent unread messages \
            in Apple Mail while Mail is running. Mail automation requires permission; excerpts are sent to the configured \
            AI service for extraction. Tick or untick an item to change its completion state. Friday does not carry out \
            the items automatically; a dot indicates a new nudge.
            """,
        "memory": """
            Ask Friday to remember a preference or to recall what it knows. Use Open Memory Folder in the menu \
            to find core.md and memory.sqlite. Core notes are used as conversation context. Skipping the onboarding \
            identity seed does not disable ordinary conversation memory.
            """,
        "settings": """
            Use the menu bar to change the voice, turn Launch at Login on or off, open the memory folder, or replay \
            onboarding. Replay does not overwrite the earlier identity consent choice. Login launch starts quietly \
            without opening the microphone.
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
            && talk["topic"] as? String == "talk" && (talk["guide"] as? String)?.contains("⌃⌥Space") == true
            && index.allSatisfy { run(["topic": $0])["guide"] as? String != nil }
    }
}
