import AVFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechReader()
    @Published private(set) var speakingID: String?
    private let synthesizer = AVSpeechSynthesizer()

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(id: String, text: String) {
        if speakingID == id {
            stop()
            return
        }
        stop()
        let cleaned = text.replacingOccurrences(of: #"```[\s\S]*?```"#, with: "code block", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>\[\]]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingID = id
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speakingID = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingID = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingID = nil }
    }
}

struct ReplyView: View {
    let message: ChatMessage
    let working: String?
    let streaming: Bool
    @ObservedObject var engine: ChatEngine
    let defaultThoughtExpanded: Bool
    let defaultSourcesOpen: Bool

    @State private var thoughtExpanded: Bool
    @State private var showingSources: Bool
    @State private var copied = false
    @State private var selectedImage: String?
    @State private var selectingText = false
    @ObservedObject private var reader = SpeechReader.shared

    init(message: ChatMessage, working: String?, streaming: Bool, engine: ChatEngine,
         defaultThoughtExpanded: Bool = false, defaultSourcesOpen: Bool = false) {
        self.message = message
        self.working = working
        self.streaming = streaming
        self.engine = engine
        self.defaultThoughtExpanded = defaultThoughtExpanded
        self.defaultSourcesOpen = defaultSourcesOpen
        _thoughtExpanded = State(initialValue: defaultThoughtExpanded)
        _showingSources = State(initialValue: defaultSourcesOpen)
    }

    private var isThinkingNow: Bool {
        if streaming && message.text.isEmpty && !message.thought.isEmpty { return true }
        if !message.thought.isEmpty && message.thoughtSeconds == nil && message.text.isEmpty { return true }
        return false
    }

    private var hasThought: Bool {
        !message.thought.isEmpty || message.thoughtSeconds != nil
    }

    private var isSearchingWeb: Bool {
        if let working, working.localizedCaseInsensitiveContains("search") { return true }
        return (streaming || isThinkingNow) && !message.queries.isEmpty && message.sources.isEmpty && message.text.isEmpty
    }

    private var sourceImages: [ChatSource] {
        message.sources.filter { ($0.image ?? "").hasPrefix("http") || ($0.image ?? "").hasPrefix("data:") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasThought {
                ThinkingBlock(thought: message.thought, seconds: message.thoughtSeconds, active: isThinkingNow, expanded: $thoughtExpanded)
            }

            if isSearchingWeb || !message.queries.isEmpty {
                WebSearchStatusRow(queries: message.queries, active: isSearchingWeb)
            }

            let nonSearchActions = message.actions.filter { !$0.localizedCaseInsensitiveContains("search") }
            if !nonSearchActions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(nonSearchActions, id: \.self) { action in
                        Label(action, systemImage: "sparkle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !sourceImages.isEmpty {
                SourceImageCarousel(sources: sourceImages)
            }

            if message.text.isEmpty && message.images.isEmpty && !isThinkingNow && !isSearchingWeb, let working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    ShimmerText(text: working.isEmpty ? "Thinking..." : working)
                        .font(.subheadline)
                }
            }

            if !message.text.isEmpty {
                MarkdownView(message.text, streaming: streaming, citations: message.citations, sources: message.sources) {
                    showingSources = true
                }
            }

            if !message.images.isEmpty {
                GeneratedImagesGrid(images: message.images) { selectedImage = $0 }
            }

            if !message.sources.isEmpty {
                SourcesChipRow(sources: message.sources) { showingSources = true }
            }

            if !streaming && (!message.text.isEmpty || !message.images.isEmpty) {
                MessageActionsBar(
                    message: message,
                    copied: copied,
                    speaking: reader.speakingID == message.id,
                    onCopy: {
                        copyToClipboard(message.text)
                        ChatHaptics.tap()
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    },
                    onSpeak: {
                        ChatHaptics.tap()
                        reader.toggle(id: message.id, text: message.text)
                    },
                    onRate: { value in
                        ChatHaptics.tap()
                        engine.rate(message.id, message.feedback == value ? 0 : value)
                    },
                    onRegenerate: {
                        ChatHaptics.tap()
                        engine.regenerate(message.id)
                    },
                    onSelectText: {
                        ChatHaptics.tap()
                        selectingText = true
                    },
                    onVersion: { index in
                        ChatHaptics.tap()
                        engine.showVersion(message.id, index)
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showingSources) {
            SourcesSheet(sources: message.sources, queries: message.queries)
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { selectedImage != nil }, set: { if !$0 { selectedImage = nil } })) {
            if let base64 = selectedImage {
                GeneratedImageLightbox(base64: base64)
            }
        }
        .sheet(isPresented: $selectingText) {
            SelectTextSheet(text: message.text)
        }
        #endif
    }
}

private struct ThinkingBlock: View {
    let thought: String
    let seconds: Double?
    let active: Bool
    @Binding var expanded: Bool

    private var heading: String {
        if active { return "Thinking..." }
        guard let seconds else { return "Thought" }
        let rounded = Int(seconds.rounded())
        if rounded <= 0 { return "Thought for <1s" }
        if rounded == 1 { return "Thought for 1s" }
        return "Thought for \(rounded)s"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if active {
                        ShimmerText(text: heading)
                            .font(.subheadline.weight(.medium))
                    } else {
                        Text(heading)
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded && !thought.isEmpty {
                Text(thought)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(ChatTheme.hairline.opacity(2))
                            .frame(width: 2)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct ShimmerText: View {
    let text: String
    @State private var phase: CGFloat = -0.8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, Color.primary.opacity(0.75), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(geo.size.width * 0.55, 40))
                        .offset(x: phase * geo.size.width)
                        .onAppear {
                            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                                phase = 1.3
                            }
                        }
                    }
                    .mask(Text(text))
                }
            }
    }
}

private struct WebSearchStatusRow: View {
    let queries: [String]
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if active {
                    ShimmerText(text: "Searching the web")
                        .font(.subheadline.weight(.medium))
                } else {
                    Text("Searched the web")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if !queries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(queries, id: \.self) { query in
                            HStack(spacing: 4) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10, weight: .medium))
                                Text(query)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(ChatTheme.surfaceSubtle, in: Capsule())
                            .overlay(Capsule().stroke(ChatTheme.hairline, lineWidth: 0.75))
                        }
                    }
                }
            }
        }
    }
}

private struct SourceImageCarousel: View {
    let sources: [ChatSource]
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(sources.enumerated()), id: \.offset) { _, source in
                    Button {
                        if let url = URL(string: source.url) { openURL(url) }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            sourceThumbnail(source.image ?? "")
                                .frame(width: 176, height: 116)
                                .clipped()
                            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                            Text(sourceDomain(source))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .frame(width: 176, height: 116)
                        .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card).stroke(ChatTheme.hairline, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func sourceThumbnail(_ raw: String) -> some View {
        if raw.hasPrefix("data:image/"),
           let comma = raw.firstIndex(of: ","),
           let image = decodeChatImage(String(raw[raw.index(after: comma)...])) {
            image.resizable().scaledToFill()
        } else if let url = URL(string: raw) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    ZStack {
                        ChatTheme.surface
                        Image(systemName: "photo").foregroundStyle(.tertiary)
                    }
                default:
                    ZStack {
                        ChatTheme.surface
                        ProgressView().controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct SourcesChipRow: View {
    let sources: [ChatSource]
    let onOpen: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    HStack(spacing: 6) {
                        HStack(spacing: -5) {
                            ForEach(0..<min(sources.count, 3), id: \.self) { idx in
                                SourceBadgeIcon(source: sources[idx], size: 16)
                                    .overlay(Circle().stroke(ChatTheme.background, lineWidth: 1.5))
                            }
                        }
                        Text("Sources")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(ChatTheme.surfaceSubtle, in: Capsule())
                    .overlay(Capsule().stroke(ChatTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)

                ForEach(Array(sources.prefix(5).enumerated()), id: \.offset) { _, source in
                    Button(action: onOpen) {
                        HStack(spacing: 5) {
                            SourceBadgeIcon(source: source, size: 14)
                            Text(sourceDomain(source))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(ChatTheme.surfaceSubtle, in: Capsule())
                        .overlay(Capsule().stroke(ChatTheme.hairline, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SourceBadgeIcon: View {
    let source: ChatSource
    let size: CGFloat

    private var initial: String {
        String(sourceDomain(source).prefix(1)).uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.16))
            Text(initial)
                .font(.system(size: size * 0.56, weight: .bold))
                .foregroundStyle(Color.accentColor)
        }
        .frame(width: size, height: size)
    }
}

struct SourcesSheet: View {
    let sources: [ChatSource]
    let queries: [String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if !queries.isEmpty {
                    Section("Search queries") {
                        ForEach(queries, id: \.self) { query in
                            Label(query, systemImage: "magnifyingglass")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Sources (\(sources.count))") {
                    ForEach(Array(sources.enumerated()), id: \.offset) { _, source in
                        Button {
                            if let url = URL(string: source.url) { openURL(url) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        SourceBadgeIcon(source: source, size: 18)
                                        Text(sourceDomain(source))
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Text(source.title.isEmpty ? sourceDomain(source) : source.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    if let snippet = source.snippet, !snippet.isEmpty {
                                        Text(snippet)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 2)
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Sources")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct GeneratedImagesGrid: View {
    let images: [String]
    let onTap: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, base64 in
                if let image = decodeChatImage(base64) {
                    Button { onTap(base64) } label: {
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 320, maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card).stroke(ChatTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

#if os(iOS)
private struct GeneratedImageLightbox: View {
    let base64: String
    @State private var saved = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let uiImage = decodeUIImage(base64) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .padding()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .tint(.white)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let uiImage = decodeUIImage(base64) {
                        Button {
                            UIImageWriteToSavedPhotosAlbum(uiImage, nil, nil, nil)
                            ChatHaptics.tap()
                            saved = true
                        } label: {
                            Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                        }
                        .tint(.white)
                        Spacer()
                        let img = Image(uiImage: uiImage)
                        ShareLink(item: img, preview: SharePreview("Friday Image", image: img)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .tint(.white)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

private struct SelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .padding(.horizontal, 12)
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.text = text
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
    }
}
#endif

private struct MessageActionsBar: View {
    let message: ChatMessage
    let copied: Bool
    let speaking: Bool
    let onCopy: () -> Void
    let onSpeak: () -> Void
    let onRate: (Int) -> Void
    let onRegenerate: () -> Void
    let onSelectText: () -> Void
    let onVersion: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            actionButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy", active: copied, action: onCopy)
            actionButton(speaking ? "stop.circle.fill" : "speaker.wave.2", label: speaking ? "Stop reading" : "Read aloud", active: speaking, action: onSpeak)
            actionButton(message.feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Good response", active: message.feedback == 1) { onRate(1) }
            actionButton(message.feedback == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Bad response", active: message.feedback == -1) { onRate(-1) }
            actionButton("arrow.clockwise", label: "Regenerate", active: false, action: onRegenerate)
            ShareLink(item: message.text) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
            #if os(iOS)
            actionButton("selection.pin.in.out", label: "Select text", active: false, action: onSelectText)
            #endif

            if message.versions.count > 1 {
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Button {
                        if message.version > 0 { onVersion(message.version - 1) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(message.version <= 0)
                    .foregroundStyle(message.version > 0 ? .secondary : .quaternary)
                    .accessibilityLabel("Previous version")

                    Text("\(message.version + 1)/\(message.versions.count)")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)

                    Button {
                        if message.version < message.versions.count - 1 { onVersion(message.version + 1) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .frame(width: 24, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(message.version >= message.versions.count - 1)
                    .foregroundStyle(message.version < message.versions.count - 1 ? .secondary : .quaternary)
                    .accessibilityLabel("Next version")
                }
            }
        }
        .padding(.top, 2)
    }

    private func actionButton(_ symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
