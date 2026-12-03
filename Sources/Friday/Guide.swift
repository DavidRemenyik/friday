import Foundation

enum Guide {
    static let name = "friday_guide"
    static let declaration: JSON = [
        "name": name,
        "description": "Read Friday's own manual before answering how to use or troubleshoot Friday. Omit topic to see the available sections.",
        "parameters": [
            "type": "OBJECT",
            "properties": ["topic": ["type": "STRING", "description": "A manual section: talk, write, setup, drop, chat, desktop, today, memory, activity, reminders, connections, account, or settings."]],
        ],
    ]

    private static let sections: [String: String] = [
        "talk": """
            Hold the right ⌥ Option key to talk: Friday hears you only while the key is down and answers when you let go. \
            Hold again for the next question; tap to end the conversation. She keeps the half second before the press, so start speaking as you press. \
            A hold always talks, also in a text field. A tap never opens a conversation: in a text field it writes (see the write section). \
            Option shortcuts like ⌥2 for @ still type normally and never wake her. Without Accessibility the key is off, \
            and the drop shows a message with a link to the setting. \
            Hold right ⌥ and press Esc to stop the conversation and whatever she is doing. \
            Or just say "Hey Friday": she listens for her wake phrase on the Mac itself and opens a conversation when she hears it. \
            Change the phrase or turn it off in Dashboard > Voice & Keys > Wake Word, or from the menu. A conversation closes by itself after 30 seconds of quiet, \
            or after a few turns of only background noise. You can also use Talk on the drop.
            """,
        "write": """
            Put the cursor in any text field and tap the right ⌥ Option key: Friday writes there. In an empty field she \
            drafts a reply to the conversation or page around it, in your tone. With a draft she fixes it; if the draft \
            stops mid-sentence she continues it. With text selected she rewrites only the selection. If the field holds \
            an instruction ("invite the team to lunch on Friday, casual") she replaces it with the result, and a line \
            starting with /f is a question to her whose answer replaces that line. Small eyes sit by the cursor while she \
            works; click them or press Esc to cancel. Nothing in the field changes until the result is ready. \
            Hold right ⌥ in a field and ask her to write something: she types it there in your words and tone, without sending. \
            Tap twice quickly to open the edit bar over the field: type what to change and press Return, or hold the \
            right ⌥ key and say it. The bar stays open for more rounds; Esc or a click outside closes it. \
            Friday never reads or writes password fields. If the field moved or changed while she worked, the result is \
            left on the clipboard instead. Writing uses the text of the front window and your recent activity as context.
            """,
        "setup": """
            Follow the island checklist. Allow Microphone, Screen Recording, and Accessibility, then sign in for free \
            or use an existing Google Cloud project. You can say Yes or Skip when asked to seed memory from your \
            Mac account, git config, and local GitHub CLI account. Then a lesson window walks through the right ⌥ key one step at a time: tap to reply, double tap for the edit bar, \
            hold in the edit bar to dictate, hold to talk, “Hey Friday” to talk freely, tap to stop, and Appearance in the dashboard. \
            Only the current step's gesture works until it is done. \
            If a permission was denied, reopen it from the checklist or System Settings → Privacy & Security.
            """,
        "desktop": """
            Ask Friday what is on your screen, to open or switch apps and tabs, or to click and type for you. She works from what she sees on the screen. \
            Friday sees the screen with the pointer by default; ask to see another display by number. \
            When she clicks, the pointer glides there with a ring and her face riding along, in her eye colour, and pulses on the click; she works one step at a time \
            and looks at the screen after each step before the next. \
            Friday asks before sending messages, spending money, deleting things, changing account/security settings, \
            or doing something irreversible. \
            For a job with several steps, she offers to take over on a small card. After your yes she drives the mouse and keyboard \
            while you watch, and your own input is held: press Esc or start talking to stop her, and if you move the mouse she waits \
            until it rests. \
            Ask her to show you where something is or how something works and she draws on the screen: rings, arrows, labels, notes \
            and clean 3D holograms and diagrams, each tied to a spoken line. For math equations, graphs, algorithms, and 3Blue1Brown-style \
            animated explainers, ask her to animate it and she renders a transparent Manim animation directly over your desktop \
            (install the optional Manim runtime once in Dashboard > Local Models). Every drawing and animation is saved as a lesson; ask her to replay one.
            """,
        "today": """
            Open Today from the drop for a small widget with your top three open to-dos; expand it to see the rest and \
            drag it anywhere. Items come from conversations and chats with Friday and from what you add yourself. \
            Click an item to tick it off and click again within a few seconds to undo; use the pencil to rename it, or \
            add one on the last line. Friday does not carry out the items automatically; a dot indicates a new nudge.
            """,
        "drop": """
            Friday lives in a small black drop. Drag it to any screen edge or corner and it latches there; drag it into \
            the notch to dock it. It stays visible when Friday is idle, except during a full-screen video, where it fades out until you point at it \
            (Appearance, Hide during full-screen video). It moves to whichever screen your pointer is on. \
            Rest the pointer on it, or click her eyes, and four icons fade in: Talk, Chat, Dashboard and Today. Chat \
            opens the drop into a line to type on; your messages and her replies appear as glass bubbles beside it, \
            and Esc or a click elsewhere closes it. While Friday works, the drop only shows a small animation. \
            A dot means Friday has something for you; click her message to read it.
            """,
        "chat": """
            There are two places to chat, sharing one conversation. Click Friday's eyes to type right in the drop, \
            or open the chat window: the arrows button in the drop's line opens it full screen, and Chat Window in \
            the menu (⌘O) or the dashboard's Chat page opens it as a normal window. The window keeps every earlier \
            chat in a list on the left, with search. Type and press Enter; Friday can use the same tools and memory \
            as by voice. Messages sent while she replies wait their turn. The plus button starts a new chat, and in \
            the drop a new chat starts on its own after 30 idle minutes. With cloud context on, chats also appear \
            in Friday on your iPhone, and a task sent from the iPhone shows up in the chat window with Run and \
            Dismiss; Account, Cloud context has a switch to run those without asking.
            """,
        "memory": """
            Friday keeps a local Git-backed Markdown memory under memory/ (core.md for standing notes and your profile, \
            plus notes/, people/, sessions/, and ARCHIVE.md). Ask Friday to remember a fact, preference, procedure, or \
            person, or to recall what she knows. Relevant memories surface automatically on each turn, and a periodic \
            shrink pass deduplicates and archives stale notes. Edit core.md, browse notes, or view git history in \
            Dashboard > Memory.
            """,
        "activity": """
            Friday quietly keeps a local log of what you have on screen (app, window title, and visible window text) \
            plus concise daily summaries in activity.sqlite. Ask "what was I just doing", "what was I doing yesterday", \
            or "where did I see X", or browse Dashboard > Timeline. Password managers, private windows, sign-in pages, \
            and banking or payment sites are never captured, and secrets are masked. Pause capture or manage ignored \
            apps and websites in Dashboard > Privacy, or say "pause memory for an hour".
            """,
        "reminders": """
            Ask Friday to set one-off or repeating reminders, or scheduled prompts that check your day when due. You \
            can also turn on a morning brief and evening wrap with custom times, and allow short nudges (up to four a \
            day). Manage reminders, briefs, nudges, and recent delivered messages in Dashboard > Reminders.
            """,
        "connections": """
            Friday registers herself as an MCP server in Claude Code, Codex, VS Code, Claude Desktop, and Cursor, so \
            those apps can read core.md, search Markdown notes and screen activity, open verbatim snapshots, read daily \
            summaries, or read Today. She also uses external MCP servers: the Connections page in the Dashboard lists \
            the ones found in your Claude configs plus any you add, and their tools work by voice and in chat. \
            Open interactive coding agents (such as omo native in any terminal or OmO desktop) can also connect over \
            Friday's local Agent Bridge socket: finished turns and questions appear as a dot and preview bubble by \
            Friday's eyes (hover or click to answer directly or ask Friday), and route to your iPhone when your Mac is \
            idle, locked, or unanswered for 45 seconds. Configure idle and fallback timings in Dashboard > Connections. \
            Big, long-running jobs can be handed off: Friday asks first, then starts the job as a thread in Friday \
            Desktop on omo or another agent set up there (she opens Friday Complex when it is closed; its folder is set \
            in Dashboard > Connections). Each job gets a second Friday on another screen edge that watches the thread \
            and shows every question and every result in simple words in the same mini chat: hover it to answer or \
            to say what to do next. Closing a card closes that task; the thread stays in Friday Complex. \
            Google Calendar: Friday books, finds, changes and deletes events on your Google Workspace calendars through \
            the Calendar API, reading each one back and waiting for your yes before saving, moving, changing guests or \
            deleting. Each Workspace needs an Internal OAuth app with a Desktop client (scope calendar.events); save it \
            with `Friday --set-google-client <client file> <domain>`, then click Connect under Friday in other apps. \
            Without a connected calendar she opens the filled-in Google Calendar form in Chrome and you click Save.
            """,
        "account": """
            Sign in for free with Google or an email link from the checklist, the menu or the Account page. Free use \
            has a daily limit. \
            Cloud context on the Account page, off by default, keeps an encrypted copy of memory, Today and the last \
            week of activity for agents off this Mac. Create an agent token there (read, or read and write), and turning \
            it off deletes the copy.
            """,
        "settings": """
            Open the Dashboard from the drop, the menu or ⌘, in chat. Pages: Home (status and Today), Memory, \
            Timeline, Reminders, Voice & keys, Appearance, Connections, Privacy & permissions \
            (memory capture pause, ignore list, Launch at Login), Account, and Help \
            (this manual, what's new, Replay onboarding, Quit). Replay shows the welcome splash again and \
            repeats the lesson window; granted permissions stay hidden. Friday always starts quietly, at login or when opened, without opening the microphone. \
            If something in Friday breaks or misbehaves, tell her and she can open a GitHub issue for you after you confirm (uses the local gh CLI).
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
