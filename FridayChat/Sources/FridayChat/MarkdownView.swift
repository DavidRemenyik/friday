import SwiftUI

public struct MarkdownView: View {
    let text: String
    let streaming: Bool
    let compact: Bool
    let citations: [ChatCitation]
    let sources: [ChatSource]
    let onOpenSources: (([ChatSource]) -> Void)?

    public init(_ text: String, streaming: Bool = false, compact: Bool = false, citations: [ChatCitation] = [], sources: [ChatSource] = [],
                onOpenSources: (([ChatSource]) -> Void)? = nil) {
        self.text = text
        self.streaming = streaming
        self.compact = compact
        self.citations = citations
        self.sources = sources
        self.onOpenSources = onOpenSources
    }

    public var body: some View {
        let blocks = Markdown.blocks(text)
        let annotations = Markdown.annotate(blocks: blocks, citations: citations, sources: sources)
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                let annotation = annotations[index]
                StreamingEdge(active: streaming && index == blocks.count - 1) {
                    VStack(alignment: .leading, spacing: 7) {
                        BlockView(block: block, compact: compact)
                        if !annotation.pillSources.isEmpty {
                            InlineCitationPill(sources: annotation.pillSources, onOpenSources: onOpenSources)
                        }
                        if !annotation.sectionImages.isEmpty {
                            SectionSourceImages(sources: annotation.sectionImages)
                        }
                    }
                }
            }
        }
        .foregroundStyle(ChatTheme.inkPrimary)
        .tint(ChatTheme.mint)
        .textSelection(.enabled)
    }
}

private struct StreamingEdge<Content: View>: View {
    let active: Bool
    @ViewBuilder let content: () -> Content
    @State private var shown = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content()
            .opacity(active ? (shown ? 1 : 0.42) : 1)
            .animation(.easeOut(duration: 0.24), value: shown)
            .overlay {
                if active && !reduceMotion {
                    StreamingShimmerOverlay(color: ChatTheme.mint(colorScheme))
                        .mask { content() }
                }
            }
            .onAppear { shown = true }
    }
}

private struct StreamingShimmerOverlay: View {
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let progress = (t * 0.65).truncatingRemainder(dividingBy: 1.0)
            GeometryReader { geo in
                LinearGradient(
                    colors: [.clear, color.opacity(0.85), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: max(geo.size.width * 0.45, 72))
                .offset(x: (progress * 1.55 - 0.35) * geo.size.width)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct InlineCitationPill: View {
    let sources: [ChatSource]
    let onOpenSources: (([ChatSource]) -> Void)?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let first = sources.first {
            Button {
                if let onOpenSources {
                    onOpenSources(sources)
                } else if let url = URL(string: first.url) {
                    openURL(url)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(ChatTheme.mint)
                    Text(sourceDomain(first))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ChatTheme.inkSecondary)
                        .lineLimit(1)
                    if sources.count > 1 {
                        Text("+\(sources.count - 1)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(ChatTheme.mint)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .fridayGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SectionSourceImages: View {
    let sources: [ChatSource]
    @State private var failedImages: Set<String> = []
    @Environment(\.openURL) private var openURL

    var body: some View {
        let visible = sources.filter { !failedImages.contains($0.image ?? "") }
        if !visible.isEmpty {
            let width: CGFloat = visible.count == 1 ? 210 : 172
            let height: CGFloat = visible.count == 1 ? 124 : 108
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { _, source in
                        Button {
                            if let url = URL(string: source.url) { openURL(url) }
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                sourceThumbnail(source.image ?? "")
                                    .frame(width: width, height: height)
                                    .clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.68)], startPoint: .center, endPoint: .bottom)
                                Text(sourceDomain(source))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                            }
                            .frame(width: width, height: height)
                            .clipShape(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.85))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 2)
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
                    Color.clear
                        .onAppear { failedImages.insert(raw) }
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

func sourceDomain(_ source: ChatSource) -> String {
    if !source.site.isEmpty { return source.site }
    if let host = URL(string: source.url)?.host {
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    return source.title.isEmpty ? "Source" : source.title
}

private struct BlockView: View {
    let block: MarkdownBlock
    let compact: Bool

    private func headingFont(_ level: Int) -> Font {
        if compact { return .system(size: level == 1 ? 15.5 : level == 2 ? 14.5 : 13.5, weight: .semibold) }
        return level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline
    }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(Markdown.inline(text))
                .font(headingFont(level))
                .padding(.top, compact ? 2 : level <= 2 ? 6 : 3)
        case .paragraph(let text):
            if Markdown.hasInlineMath(text) {
                MathBlockView(kind: "inline-math", source: text)
            } else {
                Text(Markdown.inline(text))
                    .lineSpacing(3)
            }
        case .code(let language, let text):
            CodeBlock(language: language, text: text, compact: compact)
        case .mermaid(let source):
            MermaidBlockView(source: source)
        case .chart(let spec):
            ChartBlockView(spec: spec)
        case .math(let expr):
            MathBlockView(kind: "math", source: expr)
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let checked = item.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.callout)
                                .foregroundStyle(checked ? ChatTheme.mint : ChatTheme.inkMuted)
                        } else {
                            Text(item.marker).foregroundStyle(ChatTheme.mint.opacity(0.85)).monospacedDigit()
                        }
                        if Markdown.hasInlineMath(item.text) {
                            MathBlockView(kind: "inline-math", source: item.text)
                        } else {
                            Text(Markdown.inline(item.text))
                                .strikethrough(item.checked == true)
                                .foregroundStyle(item.checked == true ? ChatTheme.inkSecondary : ChatTheme.inkPrimary)
                                .lineSpacing(2)
                        }
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }
        case .quote(let text):
            Text(Markdown.inline(text))
                .foregroundStyle(ChatTheme.inkSecondary)
                .lineSpacing(3)
                .padding(.vertical, 2)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(ChatTheme.hairlineStrong).frame(width: 2.5)
                }
        case .table(let rows):
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { row, cells in
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                Text(Markdown.inline(cell))
                                    .font(row == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(row == 0 ? ChatTheme.inkPrimary : ChatTheme.inkSecondary)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        if row == 0 {
                            Rectangle().fill(ChatTheme.hairlineStrong).frame(height: 1)
                        } else if row < rows.count - 1 {
                            Rectangle().fill(ChatTheme.hairline).frame(height: 0.75)
                        }
                    }
                }
                .padding(ChatTheme.Space.md)
            }
            .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.9))
        case .rule:
            Rectangle().fill(ChatTheme.hairline).frame(height: 1).padding(.vertical, 2)
        }
    }
}

private struct CodeBlock: View {
    let language: String
    let text: String
    let compact: Bool
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(ChatTheme.doto(size: 11.5, weight: 700))
                    .foregroundStyle(ChatTheme.mint)
                Spacer()
                Button {
                    copyToClipboard(text)
                    ChatHaptics.tap()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? ChatTheme.mint : ChatTheme.inkSecondary)
            }
            .padding(.horizontal, ChatTheme.Space.md)
            .padding(.vertical, ChatTheme.Space.sm)
            Rectangle().fill(ChatTheme.hairline).frame(height: 0.75)
            ScrollView(.horizontal, showsIndicators: true) {
                Text(text)
                    .font(compact ? .system(size: 11.5, design: .monospaced) : .system(.callout, design: .monospaced))
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .padding(compact ? ChatTheme.Space.sm : ChatTheme.Space.md)
            }
        }
        .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.9))
    }
}
