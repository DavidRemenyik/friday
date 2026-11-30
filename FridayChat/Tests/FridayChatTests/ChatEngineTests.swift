import Foundation
import Testing
@testable import FridayChat

final class ScriptedTurns: TurnTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [[[String: Any]]]
    private(set) var calls: [(model: String, body: [String: Any])] = []

    init(_ streams: [[[String: Any]]]) {
        self.streams = streams
    }

    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        lock.lock()
        calls.append((model, (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]))
        let chunks = streams.isEmpty ? [] : streams.removeFirst()
        lock.unlock()
        return AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(try! JSONSerialization.data(withJSONObject: chunk)) }
            continuation.finish()
        }
    }
}

@MainActor
final class NoTools: ChatTools {
    func declarations() async -> [[String: Any]] { [] }
    func label(_ name: String, _ arguments: [String: Any]) -> String { "Working" }
    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] { [:] }
}

func chunk(_ parts: [[String: Any]], grounding: [String: Any]? = nil) -> [String: Any] {
    var candidate: [String: Any] = ["content": ["role": "model", "parts": parts]]
    if let grounding { candidate["groundingMetadata"] = grounding }
    return ["candidates": [candidate]]
}

let searched: [[String: Any]] = [
    chunk([["text": "**Looking it up**\nThe user wants the capital.", "thought": true]]),
    chunk([["toolCall": ["toolType": "GOOGLE_SEARCH_WEB", "args": ["queries": ["capital of norway"]]], "thoughtSignature": "sig1"]]),
    chunk([["toolResponse": ["response": ["ok": true]], "thoughtSignature": "sig2"]]),
    chunk([["text": "Oslo is the capital."]]),
    chunk([["text": " About 700k people live there."]], grounding: [
        "webSearchQueries": ["capital of norway"],
        "groundingChunks": [
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/a", "title": "wikipedia.org"]],
            ["retrievedContext": ["uri": "gs://x"]],
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/b", "title": "snl.no"]],
        ],
        "groundingSupports": [["segment": ["endIndex": 20, "text": "Oslo is the capital."], "groundingChunkIndices": [0, 2]]],
    ]),
]

@MainActor
func settle(_ engine: ChatEngine) async throws {
    struct Timeout: Error {}
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { @MainActor in for await replying in engine.$replying.values where !replying { return } }
        group.addTask {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            throw Timeout()
        }
        try await group.next()
        group.cancelAll()
    }
}

@MainActor
func engine(_ turns: ScriptedTurns, model: String? = nil, mode: ChatMode = .thinking) -> ChatEngine {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fridaychat-\(UUID().uuidString)")
    let engine = ChatEngine(folder: folder, turns: turns, tools: NoTools(), model: model, context: { nil }, persona: { "You are Friday." })
    engine.mode = mode
    return engine
}

@MainActor
@Test func searchedReplyCarriesThoughtQueriesSourcesAndCitations() async throws {
    let turns = ScriptedTurns([searched])
    let engine = engine(turns)
    engine.send("What is the capital of Norway?")
    try await settle(engine)

    let reply = try #require(engine.chat.messages.last)
    #expect(reply.text == "Oslo is the capital. About 700k people live there.")
    #expect(reply.thought.hasPrefix("**Looking it up**"))
    #expect(reply.thoughtSeconds != nil)
    #expect(reply.queries == ["capital of norway"])
    #expect(reply.sources.map(\.site) == ["wikipedia.org", "snl.no"])
    #expect(reply.sources[1].url.hasSuffix("/b"))
    #expect(reply.citations == [ChatCitation(text: "Oslo is the capital.", sources: [0, 1])])
    #expect(reply.actions == ["Searching the web"])
    #expect(reply.mode == .thinking)

    let call = try #require(turns.calls.first)
    #expect(call.model == "gemini-4-hydrogen")
    let thinking = (call.body["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any]
    #expect(thinking?["thinkingLevel"] as? String == "high")
    #expect(thinking?["includeThoughts"] as? Bool == true)
    #expect((call.body["toolConfig"] as? [String: Any])?["includeServerSideToolInvocations"] as? Bool == true)
    let tools = call.body["tools"] as? [[String: Any]] ?? []
    #expect(tools.first?["googleSearch"] != nil)
    let declared = (tools.last?["functionDeclarations"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    #expect(declared == ["create_image"])
}

@MainActor
@Test func explicitModelWinsAndFastThinksLow() async throws {
    let turns = ScriptedTurns([[chunk([["text": "Hi."]])]])
    let engine = engine(turns, model: "custom-model", mode: .fast)
    engine.send("Hello")
    try await settle(engine)
    let call = try #require(turns.calls.first)
    #expect(call.model == "custom-model")
    let thinking = (call.body["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any]
    #expect(thinking?["thinkingLevel"] as? String == "low")
    #expect(thinking?["includeThoughts"] == nil)
}

@MainActor
@Test func regenerateKeepsVersionsAndEditAnswersAgain() async throws {
    let turns = ScriptedTurns([searched, [chunk([["text": "Second answer."]])], [chunk([["text": "Third answer."]])],
                               [chunk([["text": "Follow-up."]])]])
    let engine = engine(turns)
    let file = ChatFile(name: "notes.txt", mime: "text/plain", data: Data("Oslo notes".utf8))
    engine.send("What is the capital of Norway?", files: [file])
    try await settle(engine)
    let first = try #require(engine.chat.messages.last)

    engine.regenerate(first.id)
    try await settle(engine)
    var reply = try #require(engine.chat.messages.last)
    #expect(engine.chat.messages.count == 2)
    #expect(reply.id == first.id)
    #expect(reply.text == "Second answer.")
    #expect(reply.versions.map(\.text) == [first.text, "Second answer."])
    #expect(reply.version == 1)
    #expect(reply.sources.isEmpty)
    let regenerated = turns.calls[1].body["contents"] as? [[String: Any]] ?? []
    #expect(regenerated.count == 1)
    let sent = regenerated.first?["parts"] as? [[String: Any]] ?? []
    #expect((sent.first?["inlineData"] as? [String: Any])?["mimeType"] as? String == "text/plain")

    engine.showVersion(reply.id, 0)
    engine.rate(reply.id, 1)
    reply = try #require(engine.chat.messages.last)
    #expect(reply.text == first.text)
    #expect(reply.sources.count == 2)
    #expect(reply.versions[0].feedback == 1)
    #expect(reply.versions[1].feedback == 0)

    let question = try #require(engine.chat.messages.first)
    engine.edit(question.id, to: "And Sweden?")
    try await settle(engine)
    #expect(engine.chat.messages.map(\.text) == ["And Sweden?", "Third answer."])
    #expect(engine.chat.messages.last?.versions.isEmpty == true)

    engine.send("Thanks")
    try await settle(engine)
    let history = turns.calls[3].body["contents"] as? [[String: Any]] ?? []
    #expect(history.count == 3)
    #expect(history.allSatisfy { ($0["parts"] as? [[String: Any]] ?? []).allSatisfy { $0["thought"] == nil } })
}

@MainActor
@Test func createImageAddsTheImageToTheReply() async throws {
    let turns = ScriptedTurns([
        [chunk([["functionCall": ["name": "create_image", "args": ["prompt": "a red fox"]]]])],
        [chunk([["inlineData": ["mimeType": "image/jpeg", "data": "aW1hZ2U="]]])],
        [chunk([["text": "Here is your fox."]])],
    ])
    let engine = engine(turns, mode: .fast)
    engine.send("Draw a fox")
    try await settle(engine)
    let reply = try #require(engine.chat.messages.last)
    #expect(reply.images == ["aW1hZ2U="])
    #expect(reply.actions == ["Creating image"])
    #expect(reply.text == "Here is your fox.")
    #expect(turns.calls.map(\.model) == ["gemini-3.8-flash", "gemini-3.1-flash-image", "gemini-3.8-flash"])
}

@MainActor
@Test func searchRenameArchiveAndPin() async throws {
    let turns = ScriptedTurns([[chunk([["text": "Fjords are long, narrow inlets carved by glaciers over many thousands of years."]])],
                               [chunk([["text": "Pasta needs salted water."]])]])
    let engine = engine(turns)
    engine.send("Tell me about fjords")
    try await settle(engine)
    let fjords = engine.chat.id
    engine.newChat()
    engine.send("How do I cook pasta?")
    try await settle(engine)
    let pasta = engine.chat.id

    let hits = engine.search("GLACIERS")
    #expect(hits.map(\.chat) == [fjords])
    #expect(hits.first?.excerpt.lowercased().contains("glaciers") == true)
    #expect(engine.search("cook").map(\.chat) == [pasta])
    #expect(engine.search("").isEmpty)

    await engine.rename(fjords, "Norway trip")
    #expect(engine.search("norway trip").map(\.chat) == [fjords])
    await engine.pin(fjords, true)
    #expect(engine.summaries.first { $0.id == fjords }?.pinned == true)
    await engine.archive(pasta, true)
    #expect(engine.summaries.map(\.id) == [fjords])
    #expect(engine.archived.map(\.id) == [pasta])
    #expect(engine.chat.messages.isEmpty)
    #expect(engine.search("pasta").isEmpty)
}

@Test func deduplicatesResolvedURLsAndRemapsCitations() {
    let sources = [
        ChatSource(url: "https://www.swift.org/blog/swift-6.1/?utm_source=test#top", title: "swift.org", site: "swift.org"),
        ChatSource(url: "https://developer.apple.com/swiftui/", title: "SwiftUI", site: "developer.apple.com", image: "https://developer.apple.com/og.png"),
        ChatSource(url: "https://swift.org/blog/swift-6.1", title: "Swift 6.1 Released", site: "swift.org", image: "https://swift.org/og.png", snippet: "Package traits and concurrency."),
    ]
    let citations = [
        ChatCitation(text: "Swift 6.1 is out.", sources: [0, 2, 1, 0]),
        ChatCitation(text: "Swift 6.1 is out.", sources: [2]),
    ]

    let clean = deduplicatedSourcesAndCitations(sources: sources, citations: citations)
    #expect(clean.sources.count == 2)
    #expect(clean.sources[0].title == "Swift 6.1 Released")
    #expect(clean.sources[0].image == "https://swift.org/og.png")
    #expect(clean.sources[0].snippet == "Package traits and concurrency.")
    #expect(clean.sources[1].site == "developer.apple.com")
    #expect(clean.citations == [ChatCitation(text: "Swift 6.1 is out.", sources: [0, 1])])
}

@MainActor
@Test func groundingDeduplicatesRepeatedChunks() async throws {
    let duplicateTurn: [[String: Any]] = [
        chunk([["text": "Oslo is the capital."]], grounding: [
            "webSearchQueries": ["oslo"],
            "groundingChunks": [
                ["web": ["uri": "https://snl.no/Oslo/", "title": "snl.no"]],
                ["web": ["uri": "https://www.snl.no/Oslo#history", "title": "SNL Oslo"]],
                ["web": ["uri": "https://wikipedia.org/wiki/Oslo", "title": "wikipedia.org"]],
            ],
            "groundingSupports": [
                ["segment": ["text": "Oslo is the capital."], "groundingChunkIndices": [0, 1, 2]],
            ],
        ]),
    ]
    let turns = ScriptedTurns([duplicateTurn])
    let engine = engine(turns)
    engine.send("Tell me about Oslo")
    try await settle(engine)

    let reply = try #require(engine.chat.messages.last)
    #expect(reply.sources.count == 2)
    #expect(reply.sources.map(\.site) == ["snl.no", "wikipedia.org"])
    #expect(reply.citations == [ChatCitation(text: "Oslo is the capital.", sources: [0, 1])])
}

@Test func markdownAnnotationsCollapseSectionPillsAndPlaceSectionImages() {
    let markdown = """
    ## Swift 6.1

    **Swift 6.1** refines concurrency ergonomics across packages.

    - Package traits work in Swift 6.1.

    ## Fjord Pavilions

    Contemporary timber pavilions pair spruce with zinc roofs.
    """
    let sources = [
        ChatSource(url: "https://swift.org/6.1", title: "Swift 6.1", site: "swift.org", image: "https://swift.org/img.png"),
        ChatSource(url: "https://developer.apple.com/swift", title: "Apple Swift", site: "developer.apple.com", image: "https://apple.com/img.png"),
        ChatSource(url: "https://archdaily.com/fjords", title: "Fjord Pavilions", site: "archdaily.com", image: "https://archdaily.com/img.png"),
    ]
    let citations = [
        ChatCitation(text: "Swift 6.1 refines concurrency ergonomics", sources: [0, 1]),
        ChatCitation(text: "Package traits work in Swift 6.1", sources: [0]),
        ChatCitation(text: "Contemporary timber pavilions pair spruce", sources: [2, 0]),
    ]

    let blocks = Markdown.blocks(markdown)
    let annotations = Markdown.annotate(blocks: blocks, citations: citations, sources: sources)

    #expect(blocks.count == 5)
    #expect(annotations[0].pillSources.isEmpty)
    #expect(annotations[0].sectionImages.map(\.site) == ["swift.org", "developer.apple.com"])
    #expect(annotations[1].pillSources.map(\.site) == ["swift.org", "developer.apple.com"])
    #expect(annotations[1].sectionImages.isEmpty)
    #expect(annotations[2].pillSources.isEmpty)
    #expect(annotations[3].sectionImages.map(\.site) == ["archdaily.com"])
    #expect(annotations[4].pillSources.map(\.site) == ["archdaily.com", "swift.org"])
}
