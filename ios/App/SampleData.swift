#if DEBUG
import FridayChat
import SwiftUI
import UIKit

enum SampleScreen: String {
    case empty
    case typing
    case emptyDrawer = "empty-drawer"
    case drawer
    case search
    case composerAttachments = "composer-attachments"
    case thinking
    case searching
    case streaming
    case thoughtExpanded = "thought-expanded"
    case sources
    case sourcesSheet = "sources-sheet"
    case mermaid
    case math
    case chart
    case tableCode = "table-code"
    case actionsVersions = "actions-versions"
    case editSheet = "edit-sheet"
    case settings
    case archived
    case darkShowcase = "dark-showcase"

    static var current: SampleScreen? {
        Settings.debug("sampleScreen").flatMap(SampleScreen.init(rawValue:))
    }

    static var enabled: Bool {
        Settings.debug("sampleChat") == "YES" || current != nil
    }
}

enum SampleData {
    private struct StoreEntry: Encodable {
        let summary: ChatSummary
        let base: Double?
        let dirty: Bool
    }

    static func folder() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("friday-sample-chats", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func seed(into folder: URL, screen: SampleScreen?) -> String? {
        guard screen != .emptyDrawer else { return nil }
        let now = Date().timeIntervalSince1970
        let hour: Double = 3600
        let day: Double = 86400

        let chats: [Chat] = [
            makeChat(id: "pinned-1", title: "Friday iOS Architecture", updated: now - 2 * hour, pinned: true, messages: [
                ChatMessage(role: .user, text: "Summarize the SwiftUI architecture for the iPhone app."),
                ChatMessage(role: .friday, text: "The iPhone app shares `FridayChat` with the Mac app and layers a native slide-over drawer, voice mode, and Context viewer on top."),
            ]),
            makeChat(id: "pinned-2", title: "Finnøy Ferry & Packing List", updated: now - 5 * hour, pinned: true, messages: [
                ChatMessage(role: .user, text: "What should I bring for the weekend trip?"),
                ChatMessage(role: .friday, text: "- Rain jacket\n- MacBook charger\n- Ferry card"),
            ]),
            makeShowcaseChat(id: "today-sources", title: "Swift 6.1 & Fjord Ferry Updates", updated: now - 900, screen: screen),
            makeChat(id: "today-2", title: "Q4 Latency & Render Benchmarks", updated: now - 3 * hour, messages: [
                ChatMessage(role: .user, text: "Compare streaming latency between Fast and Thinking modes."),
                ChatMessage(role: .friday, text: "Fast mode begins streaming in under 400ms; Thinking mode reasons for 4–8 seconds before outputting the structured answer."),
            ]),
            makeChat(id: "yesterday-1", title: "Norwegian Ferry Timetable", updated: now - 1.3 * day, messages: [
                ChatMessage(role: .user, text: "When is the morning ferry from Judaberg?"),
                ChatMessage(role: .friday, text: "Departures run at 07:15, 08:30, and 10:00 on weekdays."),
            ]),
            makeChat(id: "week-1", title: "KaTeX & Linear Algebra Notes", updated: now - 3 * day, messages: [
                ChatMessage(role: .user, text: "Show the singular value decomposition formula."),
                ChatMessage(role: .friday, text: "$$A = U \\Sigma V^T$$"),
            ]),
            makeChat(id: "week-2", title: "Voice Mode Echo Cancelling", updated: now - 5 * day, messages: [
                ChatMessage(role: .user, text: "Why does AVAudioEngine stop on route change?"),
                ChatMessage(role: .friday, text: "Enabling voice processing posts `AVAudioEngineConfigurationChange`, so `VoiceAudio` tears down and restarts cleanly."),
            ]),
            makeChat(id: "month-1", title: "Mac Menu Bar Island Design", updated: now - 16 * day, messages: [
                ChatMessage(role: .user, text: "How wide is the notch island when hovering?"),
                ChatMessage(role: .friday, text: "It expands smoothly around the notch with spring physics and never blocks the top bar."),
            ]),
            makeChat(id: "older-1", title: "October Product Roadmap", updated: now - 48 * day, messages: [
                ChatMessage(role: .user, text: "Outline milestones for October."),
                ChatMessage(role: .friday, text: "1. Cloud Context sync\n2. iOS Voice mode\n3. Shared markdown engine"),
            ]),
            makeChat(id: "arch-1", title: "Old Split View Prototype", updated: now - 12 * day, archived: true, messages: [
                ChatMessage(role: .user, text: "Draft notes on the earlier NavigationSplitView."),
                ChatMessage(role: .friday, text: "Replaced by the slide-over drawer so empty history never blocks starting a chat."),
            ]),
            makeChat(id: "arch-2", title: "Early Theme Color Tests", updated: now - 22 * day, archived: true, messages: [
                ChatMessage(role: .user, text: "Compare mint and neutral surfaces."),
                ChatMessage(role: .friday, text: "Neutral user bubbles with mint accent controls keep focus on content."),
            ]),
        ]

        var index: [String: StoreEntry] = [:]
        let encoder = JSONEncoder()
        for chat in chats {
            if let data = try? encoder.encode(chat) {
                try? data.write(to: folder.appendingPathComponent("\(chat.id).json"), options: .atomic)
            }
            let summary = ChatSummary(id: chat.id, title: chat.title, updated: chat.updated, pinned: chat.pinned, archived: chat.archived)
            index[chat.id] = StoreEntry(summary: summary, base: nil, dirty: false)
        }
        if let indexData = try? encoder.encode(index) {
            try? indexData.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        }

        switch screen {
        case .empty, .typing, .emptyDrawer, .drawer, .search, .composerAttachments, .settings, .archived:
            return nil
        default:
            return "today-sources"
        }
    }

    static func sampleAttachments() -> (images: [Data], files: [ChatFile]) {
        let img = renderIllustration(title: "Fjord Sketch", top: UIColor(red: 0.05, green: 0.42, blue: 0.34, alpha: 1),
                                     bottom: UIColor(red: 0.14, green: 0.65, blue: 0.52, alpha: 1), size: CGSize(width: 240, height: 240))
        let pdf = ChatFile(name: "Architecture-Spec-v2.pdf", mime: "application/pdf", data: Data(repeating: 0x25, count: 482_400))
        let txt = ChatFile(name: "benchmark-notes.md", mime: "text/markdown", data: Data("# Notes\nSwiftUI".utf8))
        return ([img.jpegData(compressionQuality: 0.85) ?? Data()], [pdf, txt])
    }

    private static func makeChat(id: String, title: String, updated: Double, pinned: Bool = false, archived: Bool = false,
                                 messages: [ChatMessage]) -> Chat {
        var chat = Chat()
        chat.id = id
        chat.title = title
        chat.updated = updated
        chat.pinned = pinned
        chat.archived = archived
        chat.messages = messages
        return chat
    }

    private static func makeShowcaseChat(id: String, title: String, updated: Double, screen: SampleScreen?) -> Chat {
        var chat = Chat()
        chat.id = id
        chat.title = title
        chat.updated = updated

        switch screen {
        case .thinking:
            let q = ChatMessage(role: .user, text: "Compare Swift 6 actor isolation with structured concurrency for our streaming chat engine.")
            var a = ChatMessage(role: .friday, text: "")
            a.thought = "Analyzing the caller's ChatEngine actor boundaries. First, examine MainActor isolation for @Published state updates and 40ms token coalescing. Second, compare AsyncThrowingStream cancellation semantics when switching chats mid-reply..."
            a.thoughtSeconds = nil
            chat.messages = [q, a]

        case .searching:
            let q = ChatMessage(role: .user, text: "What changed in Swift 6.1 concurrency and iOS 26 Liquid Glass?")
            var a = ChatMessage(role: .friday, text: "")
            a.queries = ["Swift 6.1 concurrency release notes", "iOS 26 SwiftUI glassEffect API"]
            chat.messages = [q, a]

        case .streaming:
            let q = ChatMessage(role: .user, text: "How does Friday's night glass UI keep long threads fast at 120Hz?")
            var a = ChatMessage(role: .friday, text: "Friday separates **live motion** from settled history:\n\n- Only the active reply animates its eyes and writing-edge shimmer.\n- Parsed Markdown blocks stay cached in `NSCache`, so incoming tokens only re-layout the trailing paragraph.\n- Once a turn settles, its avatar freezes into a static canvas while the living backdrop pauses off-screen")
            a.thought = "Explaining the rendering architecture: static settled avatars, cached Markdown blocks, and off-screen paused backdrop."
            a.thoughtSeconds = 3.0
            chat.messages = [q, a]

        case .thoughtExpanded:
            let q = ChatMessage(role: .user, text: "Why does coalescing markdown parsing every 40ms make streaming feel smooth?")
            var a = ChatMessage(role: .friday, text: "Coalescing batches incoming tokens into **25 updates per second**, avoiding full SwiftUI layout passes on every single sub-word chunk.\n\nCombined with an `NSCache` over parsed blocks, unchanged paragraphs stay cached while only the trailing block fades in.")
            a.thought = "1. Token arrival over SSE can spike to 80–120 chunks/sec.\n2. Re-parsing full markdown on each chunk causes O(N²) work and drops frames on 120Hz ProMotion.\n3. Batching at 40ms caps layout work to 25Hz while remaining imperceptible to human reading speed.\n4. Caching parsed blocks and inline AttributedStrings isolates work to the active tail."
            a.thoughtSeconds = 6.2
            chat.messages = [q, a]

        case .sources, .sourcesSheet:
            let q = ChatMessage(role: .user, text: "What's new in Swift 6.1 and modern Scandinavian coastal architecture?")
            var a = ChatMessage(role: .friday, text: "Swift 6.1 refines concurrency ergonomics with `nonisolated` defaults and faster incremental builds across packages.\n\nAlong western Norway's fjords, contemporary timber pavilions pair cross-laminated spruce with low-glare zinc roofs that weather naturally in coastal salt air.")
            a.thought = "Looking up Swift 6.1 release highlights and coastal Norwegian timber architecture references."
            a.thoughtSeconds = 4.0
            a.queries = ["Swift 6.1 release highlights", "Norwegian coastal timber architecture"]
            a.sources = [
                ChatSource(url: "https://swift.org/blog/swift-6.1-released/", title: "Swift 6.1 Released — Concurrency & Package Traits", site: "swift.org",
                           image: dataURI(renderIllustration(title: "", top: UIColor(red: 0.94, green: 0.32, blue: 0.22, alpha: 1),
                                                             bottom: UIColor(red: 0.65, green: 0.14, blue: 0.18, alpha: 1))),
                           snippet: "Swift 6.1 improves productivity with package traits, trailing commas, and smoother concurrency diagnostics."),
                ChatSource(url: "https://archdaily.com/norwegian-fjord-pavilions", title: "Timber Pavilions Along the Western Fjords", site: "archdaily.com",
                           image: dataURI(renderIllustration(title: "", top: UIColor(red: 0.08, green: 0.34, blue: 0.36, alpha: 1),
                                                             bottom: UIColor(red: 0.20, green: 0.56, blue: 0.48, alpha: 1))),
                           snippet: "Cross-laminated spruce structures designed to withstand coastal winds while framing panoramic water views."),
                ChatSource(url: "https://developer.apple.com/documentation/swiftui", title: "SwiftUI Performance & Scroll Geometry", site: "developer.apple.com",
                           image: dataURI(renderIllustration(title: "", top: UIColor(red: 0.11, green: 0.28, blue: 0.58, alpha: 1),
                                                             bottom: UIColor(red: 0.18, green: 0.52, blue: 0.78, alpha: 1))),
                           snippet: "Guidance on keeping lazy stacks responsive with stable identity and off-stack visibility observers."),
            ]
            a.citations = [
                ChatCitation(text: "Swift 6.1 refines concurrency ergonomics", sources: [0, 2]),
                ChatCitation(text: "contemporary timber pavilions pair cross-laminated spruce", sources: [1]),
            ]
            chat.messages = [q, a]

        case .mermaid:
            let q = ChatMessage(role: .user, text: "Draw how a Friday chat turn flows from iPhone to the gateway and back.")
            let a = ChatMessage(role: .friday, text: """
                Here is the end-to-end turn flow with resumable SSE streaming:

                ```mermaid
                sequenceDiagram
                    participant App as iPhone App
                    participant GW as Friday Gateway
                    participant Model as Gemini
                    App->>GW: POST /v1/turns (mode: thinking)
                    GW->>Model: Stream request + Google Search
                    Model-->>GW: Thought + grounded chunks
                    GW-->>App: SSE events (id: 1..N)
                    Note over App,GW: Reattaches with ?after=lastId on drop
                ```

                Each event carries a monotonic id so backgrounding the app never drops a reply.
                """)
            chat.messages = [q, a]

        case .math:
            let q = ChatMessage(role: .user, text: "Write Bayes' theorem and the Gaussian integral in clean notation.")
            let a = ChatMessage(role: .friday, text: """
                **Bayes' theorem** updates the posterior probability \\(P(A \\mid B)\\) from the prior \\(P(A)\\) and likelihood \\(P(B \\mid A)\\):

                $$P(A \\mid B) = \\frac{P(B \\mid A)\\, P(A)}{P(B)}$$

                And the classic **Gaussian integral** evaluates to \\(\\sqrt{\\pi}\\):

                $$\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}$$
                """)
            chat.messages = [q, a]

        case .chart:
            let q = ChatMessage(role: .user, text: "Plot Friday's weekly active sessions across Mac and iPhone.")
            let a = ChatMessage(role: .friday, text: """
                Here is the weekly breakdown across both devices:

                ```chart
                {"type":"bar","title":"Weekly Sessions by Device","x":["Mon","Tue","Wed","Thu","Fri","Sat","Sun"],"series":[{"name":"Mac","values":[18,24,21,29,26,12,14]},{"name":"iPhone","values":[11,15,19,22,25,20,18]}]}
                ```

                iPhone usage climbs steadily through the week and leads on weekends.
                """)
            chat.messages = [q, a]

        case .tableCode:
            let q = ChatMessage(role: .user, text: "Show the chat modes table, a Swift example, a quote, and our release checklist.")
            let a = ChatMessage(role: .friday, text: """
                ### Mode Comparison

                | Mode | Model | Thinking Budget | Best For | First Token |
                |---|---|---|---|---|
                | Fast | gemini-3.8-flash | Low | Quick lookups, short drafts, summaries | ~350 ms |
                | Thinking | gemini-4-hydrogen | High | Deep reasoning, diagrams, multi-step analysis | ~4.2 s |

                ```swift
                struct TurnStream: TurnTransport {
                    let account: ChatAccount
                    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
                        // Resumes automatically with ?after=<lastId>
                        streamFromGateway(model: model, body: body)
                    }
                }
                ```

                > Good typography and calm surfaces let dense technical answers stay readable on a phone screen.

                - [x] Side drawer with grouped history
                - [x] Offline KaTeX math & Mermaid diagrams
                - [ ] Ship TestFlight build 185
                """)
            chat.messages = [q, a]

        case .actionsVersions, .darkShowcase:
            let q = ChatMessage(role: .user, text: "Generate a minimalist Nordic fjord sunset illustration and summarize why calm interfaces work.")
            let art = renderIllustration(title: "Finnøy Dusk", top: UIColor(red: 0.06, green: 0.25, blue: 0.30, alpha: 1),
                                         bottom: UIColor(red: 0.88, green: 0.48, blue: 0.28, alpha: 1), size: CGSize(width: 640, height: 420))
            let b64 = (art.pngData() ?? Data()).base64EncodedString()
            var v0 = ChatMessage(role: .friday, text: "Calm interfaces work by removing decorative noise so hierarchy, typography, and motion carry meaning.", images: [b64])
            v0.thought = "Drafted a concise first take."
            v0.thoughtSeconds = 3.0
            var v1 = ChatMessage(role: .friday, text: "Calm interfaces feel effortless because every element has one clear job: neutral surfaces keep focus on the conversation while a single mint accent guides primary actions.", images: [b64])
            v1.thought = "Refined phrasing to highlight surface hierarchy and accent discipline."
            v1.thoughtSeconds = 4.0
            v1.feedback = 1
            var v2 = ChatMessage(role: .friday, text: "Restraint builds trust — generous spacing, crisp type hierarchy, and predictable gestures let the tool disappear behind the user's thought.", images: [b64])
            v2.thought = "Third variant focused on rhythm and predictability."
            v2.thoughtSeconds = 5.0

            var reply = v1
            reply.versions = [v0, v1, v2]
            reply.version = 1
            reply.sources = [
                ChatSource(url: "https://developer.apple.com/design/human-interface-guidelines", title: "Apple Human Interface Guidelines", site: "developer.apple.com", snippet: "Clarity, deference, and depth guide native iOS experiences."),
            ]
            chat.messages = [q, reply]

        case .editSheet:
            let q = ChatMessage(role: .user, text: "Explain how SwiftUI ScrollViewReader avoids layout loops during streaming.")
            let a = ChatMessage(role: .friday, text: "Place the bottom visibility tracker outside the `LazyVStack` and isolate its state to the jump button so scrolling never invalidates message rows.")
            chat.messages = [q, a]

        default:
            let q = ChatMessage(role: .user, text: "Give me a quick overview of Friday's capabilities.")
            var a = ChatMessage(role: .friday, text: "Friday connects your **Mac context** with rich answers: web search with sources, diagrams, math, charts, and voice mode.")
            a.thought = "Listing key Friday capabilities."
            a.thoughtSeconds = 2.0
            chat.messages = [q, a]
        }

        return chat
    }

    private static func dataURI(_ image: UIImage) -> String {
        let b64 = (image.jpegData(compressionQuality: 0.85) ?? Data()).base64EncodedString()
        return "data:image/jpeg;base64,\(b64)"
    }

    private static func renderIllustration(title: String, top: UIColor, bottom: UIColor, size: CGSize = CGSize(width: 360, height: 240)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let cg = ctx.cgContext
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let back = UIBezierPath()
            back.move(to: CGPoint(x: 0, y: size.height * 0.68))
            back.addLine(to: CGPoint(x: size.width * 0.28, y: size.height * 0.42))
            back.addLine(to: CGPoint(x: size.width * 0.56, y: size.height * 0.60))
            back.addLine(to: CGPoint(x: size.width * 0.84, y: size.height * 0.36))
            back.addLine(to: CGPoint(x: size.width, y: size.height * 0.54))
            back.addLine(to: CGPoint(x: size.width, y: size.height))
            back.addLine(to: CGPoint(x: 0, y: size.height))
            back.close()
            UIColor.black.withAlphaComponent(0.22).setFill()
            back.fill()

            let front = UIBezierPath()
            front.move(to: CGPoint(x: 0, y: size.height * 0.78))
            front.addLine(to: CGPoint(x: size.width * 0.35, y: size.height * 0.64))
            front.addLine(to: CGPoint(x: size.width * 0.72, y: size.height * 0.75))
            front.addLine(to: CGPoint(x: size.width, y: size.height * 0.66))
            front.addLine(to: CGPoint(x: size.width, y: size.height))
            front.addLine(to: CGPoint(x: 0, y: size.height))
            front.close()
            UIColor.black.withAlphaComponent(0.32).setFill()
            front.fill()

            let orb = CGRect(x: size.width * 0.68, y: size.height * 0.16, width: size.height * 0.22, height: size.height * 0.22)
            UIColor.white.withAlphaComponent(0.85).setFill()
            UIBezierPath(ovalIn: orb).fill()

            if !title.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: max(14, size.height * 0.08), weight: .semibold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.92),
                ]
                (title as NSString).draw(at: CGPoint(x: 18, y: size.height - max(32, size.height * 0.15)), withAttributes: attrs)
            }
            _ = rect
        }
    }
}
#endif
