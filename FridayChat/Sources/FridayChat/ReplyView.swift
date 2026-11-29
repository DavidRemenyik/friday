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
    @State private var justFinished = false
    @ObservedObject private var reader = SpeechReader.shared
    @Environment(\.colorScheme) private var colorScheme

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
        return (streaming || isThinkingNow || (message.text.isEmpty && message.sources.isEmpty)) && !message.queries.isEmpty && message.sources.isEmpty && message.text.isEmpty
    }

    private var sourceImages: [ChatSource] {
        message.sources.filter { ($0.image ?? "").hasPrefix("http") || ($0.image ?? "").hasPrefix("data:") }
    }

    private var isActiveFace: Bool {
        streaming || isThinkingNow || isSearchingWeb || justFinished
    }

    private var faceInputs: FaceInputs {
        if isSearchingWeb {
            return FaceInputs(phase: .searching, startAwake: true)
        }
        if isThinkingNow || (streaming && message.text.isEmpty && message.images.isEmpty) {
            return FaceInputs(phase: .thinking, startAwake: true)
        }
        if streaming {
            return FaceInputs(phase: .speaking, startAwake: true, speechBounce: true)
        }
        if justFinished {
            return FaceInputs(phase: .idle, awake: true, cheer: true, startAwake: true)
        }
        return FaceInputs(phase: .idle, awake: true, startAwake: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                FridayEyeBadge(
                    inputs: faceInputs,
                    width: 36,
                    height: 22,
                    animated: isActiveFace,
                    glow: streaming || isThinkingNow || isSearchingWeb
                )

                if hasThought {
                    ThinkingTrigger(
                        seconds: message.thoughtSeconds,
                        active: isThinkingNow,
                        expanded: $thoughtExpanded
                    )
                } else if isSearchingWeb {
                    ShimmerText(text: "Searching the web", font: ChatTheme.doto(size: 14, weight: 800))
                } else if streaming && message.text.isEmpty && message.images.isEmpty, let working, !working.isEmpty {
                    ShimmerText(text: working, font: ChatTheme.doto(size: 14, weight: 800))
                } else if streaming {
                    Text("FRIDAY")
                        .font(ChatTheme.doto(size: 12.5, weight: 800))
                        .foregroundStyle(ChatTheme.mint)
                } else {
                    Text("FRIDAY")
                        .font(ChatTheme.doto(size: 12.5, weight: 800))
                        .foregroundStyle(ChatTheme.inkSecondary)
                }

                Spacer(minLength: 0)
            }

            if hasThought && thoughtExpanded && !message.thought.isEmpty {
                Text(message.thought)
                    .font(.footnote)
                    .foregroundStyle(ChatTheme.inkSecondary)
                    .lineSpacing(3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isSearchingWeb || !message.queries.isEmpty {
                WebSearchStatusRow(queries: message.queries, active: isSearchingWeb, showHeader: hasThought || !isSearchingWeb)
            }

            let nonSearchActions = message.actions.filter { !$0.localizedCaseInsensitiveContains("search") }
            if !nonSearchActions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(nonSearchActions, id: \.self) { action in
                        Label(action, systemImage: "sparkle")
                            .font(.footnote)
                            .foregroundStyle(ChatTheme.inkSecondary)
                    }
                }
            }

            if !sourceImages.isEmpty {
                SourceImageCarousel(sources: sourceImages)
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
        .onChange(of: streaming) { wasStreaming, isStreaming in
            if wasStreaming && !isStreaming && (!message.text.isEmpty || !message.images.isEmpty) {
                justFinished = true
                Task {
                    try? await Task.sleep(for: .milliseconds(1100))
                    justFinished = false
                }
            }
        }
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

private struct ThinkingTrigger: View {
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
        Button {
            withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                if active {
                    ShimmerText(text: heading, font: ChatTheme.doto(size: 14, weight: 800))
                } else {
                    Text(heading)
                        .font(ChatTheme.doto(size: 13.5, weight: 800))
                        .foregroundStyle(ChatTheme.inkSecondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ChatTheme.mint.opacity(0.8))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ShimmerText: View {
    let text: String
    var font: Font = ChatTheme.doto(size: 13.5, weight: 700)
    @State private var phase: CGFloat = -0.8
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mint = ChatTheme.mint(colorScheme)
        Text(text)
            .font(font)
            .foregroundStyle(ChatTheme.inkSecondary)
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, mint, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(geo.size.width * 0.55, 44))
                        .offset(x: phase * geo.size.width)
                        .onAppear {
                            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                                phase = 1.35
                            }
                        }
                    }
                    .mask(Text(text).font(font))
                }
            }
    }
}

private struct WebSearchStatusRow: View {
    let queries: [String]
    let active: Bool
    let showHeader: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ChatTheme.mint)
                    if active {
                        ShimmerText(text: "Searching the web", font: ChatTheme.doto(size: 13, weight: 700))
                    } else {
                        Text("Searched the web")
                            .font(ChatTheme.doto(size: 12.5, weight: 700))
                            .foregroundStyle(ChatTheme.inkSecondary)
                    }
                }
            }
            if !queries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(queries, id: \.self) { query in
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(ChatTheme.mint)
                                Text(query)
                                    .font(.caption)
                                    .foregroundStyle(ChatTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .fridayGlass(in: Capsule())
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
                            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                            Text(sourceDomain(source))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .frame(width: 176, height: 116)
                        .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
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
                        ChatTheme.surfaceSubtle
                        Image(systemName: "photo").foregroundStyle(ChatTheme.inkMuted)
                    }
                default:
                    ZStack {
                        ChatTheme.surfaceSubtle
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
                            .font(ChatTheme.doto(size: 12, weight: 700))
                            .foregroundStyle(ChatTheme.inkPrimary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .fridayGlass(in: Capsule(), interactive: true, borderColor: ChatTheme.hairlineStrong)
                }
                .buttonStyle(.plain)

                ForEach(Array(sources.prefix(5).enumerated()), id: \.offset) { _, source in
                    Button(action: onOpen) {
                        HStack(spacing: 5) {
                            SourceBadgeIcon(source: source, size: 14)
                            Text(sourceDomain(source))
                                .font(.caption)
                                .foregroundStyle(ChatTheme.inkSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .fridayGlass(in: Capsule(), interactive: true)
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
            Circle().fill(ChatTheme.mintSoft)
            Text(initial)
                .font(.system(size: size * 0.56, weight: .bold))
                .foregroundStyle(ChatTheme.mint)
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
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !queries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Search queries")
                                .font(ChatTheme.doto(size: 13, weight: 800))
                                .foregroundStyle(ChatTheme.inkSecondary)
                                .padding(.horizontal, 4)

                            VStack(spacing: 6) {
                                ForEach(queries, id: \.self) { query in
                                    HStack(spacing: 8) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(ChatTheme.mint)
                                        Text(query)
                                            .font(.subheadline)
                                            .foregroundStyle(ChatTheme.inkPrimary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .fridayGlass(in: RoundedRectangle(cornerRadius: ChatTheme.Radius.chip, style: .continuous))
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sources (\(sources.count))")
                            .font(ChatTheme.doto(size: 13, weight: 800))
                            .foregroundStyle(ChatTheme.inkSecondary)
                            .padding(.horizontal, 4)

                        VStack(spacing: 10) {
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
                                                    .foregroundStyle(ChatTheme.mint)
                                                    .lineLimit(1)
                                            }
                                            Text(source.title.isEmpty ? sourceDomain(source) : source.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(ChatTheme.inkPrimary)
                                                .multilineTextAlignment(.leading)
                                                .lineLimit(2)
                                            if let snippet = source.snippet, !snippet.isEmpty {
                                                Text(snippet)
                                                    .font(.footnote)
                                                    .foregroundStyle(ChatTheme.inkSecondary)
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(3)
                                            }
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(ChatTheme.mint.opacity(0.85))
                                            .padding(.top, 2)
                                    }
                                    .padding(14)
                                    .fridayGlass(in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous), interactive: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(ChatTheme.background.ignoresSafeArea())
            .navigationTitle("Sources")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(ChatTheme.mint)
                }
            }
        }
        .tint(ChatTheme.mint)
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
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 1))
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
                        .tint(ChatTheme.brandMint)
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
                .background(ChatTheme.background.ignoresSafeArea())
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .foregroundStyle(ChatTheme.mint)
                    }
                }
        }
        .tint(ChatTheme.mint)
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
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                actionButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy", active: copied, action: onCopy)
                actionButton(speaking ? "stop.circle.fill" : "speaker.wave.2", label: speaking ? "Stop reading" : "Read aloud", active: speaking, action: onSpeak)
                actionButton(message.feedback == 1 ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Good response", active: message.feedback == 1) { onRate(1) }
                actionButton(message.feedback == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Bad response", active: message.feedback == -1) { onRate(-1) }
                actionButton("arrow.clockwise", label: "Regenerate", active: false, action: onRegenerate)
                ShareLink(item: message.text) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(ChatTheme.inkSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
                #if os(iOS)
                actionButton("selection.pin.in.out", label: "Select text", active: false, action: onSelectText)
                #endif
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .fridayGlass(in: Capsule())

            if message.versions.count > 1 {
                HStack(spacing: 2) {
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
                    .foregroundStyle(message.version > 0 ? ChatTheme.inkSecondary : ChatTheme.inkMuted.opacity(0.4))
                    .accessibilityLabel("Previous version")

                    Text("\(message.version + 1)/\(message.versions.count)")
                        .font(ChatTheme.doto(size: 11.5, weight: 700))
                        .foregroundStyle(ChatTheme.inkSecondary)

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
                    .foregroundStyle(message.version < message.versions.count - 1 ? ChatTheme.inkSecondary : ChatTheme.inkMuted.opacity(0.4))
                    .accessibilityLabel("Next version")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .fridayGlass(in: Capsule())
            }
        }
        .padding(.top, 2)
    }

    private func actionButton(_ symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(active ? ChatTheme.mint : ChatTheme.inkSecondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
