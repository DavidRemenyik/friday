import SwiftUI

public enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case code(language: String, text: String)
    case mermaid(String)
    case chart(ChartSpec)
    case math(String)
    case list([Item])
    case quote(String)
    case table([[String]])
    case rule

    public struct Item: Equatable {
        let marker: String
        let depth: Int
        let checked: Bool?
        var text: String
    }
}

public enum Markdown {
    private final class Parsed {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private static let parsed: NSCache<NSString, Parsed> = {
        let cache = NSCache<NSString, Parsed>()
        cache.countLimit = 400
        return cache
    }()
    private static let inlines: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 4000
        return cache
    }()

    public static func blocks(_ text: String) -> [MarkdownBlock] {
        if let hit = parsed.object(forKey: text as NSString) { return hit.blocks }
        let blocks = parse(text)
        parsed.setObject(Parsed(blocks), forKey: text as NSString)
        return blocks
    }

    static func inline(_ text: String) -> AttributedString {
        if let hit = inlines.object(forKey: text as NSString) { return AttributedString(hit) }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        inlines.setObject(NSAttributedString(result), forKey: text as NSString)
        return result
    }

    static func hasInlineMath(_ text: String) -> Bool {
        if text.contains("\\(") && text.contains("\\)") { return true }
        let pattern = #"\$([^$\n]{2,}?)\$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            if let innerRange = Range(match.range(at: 1), in: text) {
                let inner = text[innerRange]
                if inner.contains("\\") || inner.contains("^") || inner.contains("_") || inner.contains("=") || inner.contains("+") || inner.contains("/") {
                    return true
                }
            }
        }
        return false
    }

    private static func item(_ line: Substring) -> MarkdownBlock.Item? {
        let body = line.drop { $0 == " " || $0 == "\t" }
        let depth = (line.count - body.count) / 2
        if let first = body.first, "-*+".contains(first), body.dropFirst().first == " " {
            let content = body.dropFirst(2)
            if content.hasPrefix("[ ] ") {
                return .init(marker: "", depth: depth, checked: false, text: String(content.dropFirst(4)))
            }
            if content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
                return .init(marker: "", depth: depth, checked: true, text: String(content.dropFirst(4)))
            }
            return .init(marker: "•", depth: depth, checked: nil, text: String(content))
        }
        let digits = body.prefix { $0.isNumber }
        let rest = body.dropFirst(digits.count)
        if !digits.isEmpty, digits.count < 4, let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " {
            return .init(marker: "\(digits).", depth: depth, checked: nil, text: String(rest.dropFirst(2)))
        }
        return nil
    }

    private static func cells(_ line: Substring) -> [String] {
        var parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.first == "" { parts.removeFirst() }
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    private static func divider(_ line: Substring) -> Bool {
        let parts = cells(line)
        return line.contains("-") && !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }
    }

    public struct BlockAnnotation: Equatable {
        public var pillSources: [ChatSource]
        public var sectionImages: [ChatSource]

        public init(pillSources: [ChatSource] = [], sectionImages: [ChatSource] = []) {
            self.pillSources = pillSources
            self.sectionImages = sectionImages
        }
    }

    public static func annotate(
        blocks: [MarkdownBlock],
        citations: [ChatCitation],
        sources: [ChatSource]
    ) -> [BlockAnnotation] {
        var annotations = Array(repeating: BlockAnnotation(), count: blocks.count)
        guard !blocks.isEmpty, !citations.isEmpty, !sources.isEmpty else { return annotations }

        let clean = deduplicatedSourcesAndCitations(sources: sources, citations: citations)
        let plainTexts: [String?] = blocks.map { block in
            switch block {
            case .paragraph(let s): stripInlineMarkdown(s)
            case .quote(let s): stripInlineMarkdown(s)
            case .list(let items): stripInlineMarkdown(items.map(\.text).joined(separator: " "))
            default: nil
            }
        }

        var blockSourceIndices = Array(repeating: [Int](), count: blocks.count)
        var cursor = 0
        for citation in clean.citations {
            let needle = stripInlineMarkdown(citation.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { continue }
            let match = (cursor..<blocks.count).first { plainTexts[$0]?.localizedCaseInsensitiveContains(needle) == true }
                ?? (0..<cursor).first { plainTexts[$0]?.localizedCaseInsensitiveContains(needle) == true }
            guard let blockIdx = match else { continue }
            cursor = max(cursor, blockIdx)
            for idx in citation.sources where clean.sources.indices.contains(idx) && !blockSourceIndices[blockIdx].contains(idx) {
                blockSourceIndices[blockIdx].append(idx)
            }
        }

        var sectionSeenSources = Set<Int>()
        for i in blocks.indices {
            switch blocks[i] {
            case .heading, .rule:
                sectionSeenSources.removeAll()
            default:
                let indices = blockSourceIndices[i]
                guard !indices.isEmpty else { continue }
                let current = Set(indices)
                if !current.isSubset(of: sectionSeenSources) {
                    annotations[i].pillSources = indices.map { clean.sources[$0] }
                    sectionSeenSources.formUnion(current)
                }
            }
        }

        var usedImages = Set<String>()
        func takeImages(from indices: [Int]) -> [ChatSource] {
            var picked: [ChatSource] = []
            for idx in indices {
                let source = clean.sources[idx]
                guard let raw = source.image?.trimmingCharacters(in: .whitespacesAndNewlines),
                      raw.hasPrefix("http") || raw.hasPrefix("data:"),
                      usedImages.insert(raw).inserted else { continue }
                picked.append(source)
                if picked.count == 3 { break }
            }
            return picked
        }

        let headings = blocks.indices.filter {
            if case .heading = blocks[$0] { return true }
            return false
        }
        let preHeadingEnd = headings.first ?? blocks.count
        for i in 0..<preHeadingEnd where !blockSourceIndices[i].isEmpty {
            annotations[i].sectionImages = takeImages(from: blockSourceIndices[i])
        }
        for (pos, headingIdx) in headings.enumerated() {
            let end = pos + 1 < headings.count ? headings[pos + 1] : blocks.count
            var sectionIndices: [Int] = []
            for i in (headingIdx + 1)..<end {
                for idx in blockSourceIndices[i] where !sectionIndices.contains(idx) {
                    sectionIndices.append(idx)
                }
            }
            annotations[headingIdx].sectionImages = takeImages(from: sectionIndices)
        }

        return annotations
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        let withoutLinks = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
        let stripped = withoutLinks.replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var blocks: [MarkdownBlock] = []
        var paragraph: [Substring] = []
        func close() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                close()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                var body: [Substring] = []
                index += 1
                var closed = false
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        closed = true
                        break
                    }
                    body.append(lines[index])
                    index += 1
                }
                let content = body.joined(separator: "\n")
                if lang == "mermaid" && closed && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.mermaid(content))
                } else if lang == "chart", let spec = ChartSpec.decode(content) {
                    blocks.append(.chart(spec))
                } else {
                    blocks.append(.code(language: lang, text: content))
                }
            } else if trimmed.hasPrefix("$$") {
                close()
                if trimmed.count > 4 && trimmed.hasSuffix("$$") {
                    let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { blocks.append(.math(expr)) }
                } else {
                    var body: [String] = []
                    let first = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !first.isEmpty { body.append(first) }
                    index += 1
                    while index < lines.count {
                        let cur = lines[index].trimmingCharacters(in: .whitespaces)
                        if cur.hasSuffix("$$") {
                            let before = String(cur.dropLast(2)).trimmingCharacters(in: .whitespaces)
                            if !before.isEmpty { body.append(before) }
                            break
                        }
                        body.append(String(lines[index]))
                        index += 1
                    }
                    let expr = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty { blocks.append(.math(expr)) }
                }
            } else if trimmed.hasPrefix("\\[") {
                close()
                if trimmed.count > 4 && trimmed.hasSuffix("\\]") {
                    let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { blocks.append(.math(expr)) }
                } else {
                    var body: [String] = []
                    let first = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !first.isEmpty { body.append(first) }
                    index += 1
                    while index < lines.count {
                        let cur = lines[index].trimmingCharacters(in: .whitespaces)
                        if cur.hasSuffix("\\]") {
                            let before = String(cur.dropLast(2)).trimmingCharacters(in: .whitespaces)
                            if !before.isEmpty { body.append(before) }
                            break
                        }
                        body.append(String(lines[index]))
                        index += 1
                    }
                    let expr = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty { blocks.append(.math(expr)) }
                }
            } else if trimmed.isEmpty {
                close()
            } else if let level = Optional(trimmed.prefix { $0 == "#" }.count), (1...6).contains(level), trimmed.dropFirst(level).first == " " {
                close()
                blocks.append(.heading(level, String(trimmed.dropFirst(level + 1))))
            } else if trimmed.count >= 3, Set(trimmed).count == 1, "-*_".contains(trimmed.first!) {
                close()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                close()
                var body: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    body.append(lines[index].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(body.joined(separator: "\n")))
                continue
            } else if line.contains("|"), index + 1 < lines.count, divider(lines[index + 1]) {
                close()
                var rows = [cells(line)]
                index += 2
                while index < lines.count, lines[index].contains("|") {
                    rows.append(cells(lines[index]))
                    index += 1
                }
                blocks.append(.table(rows))
                continue
            } else if let first = item(line) {
                close()
                var items = [first]
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    if let next = item(lines[index]) {
                        items.append(next)
                    } else if lines[index].first == " " || lines[index].first == "\t" {
                        items[items.count - 1].text += "\n" + lines[index].trimmingCharacters(in: .whitespaces)
                    } else {
                        break
                    }
                    index += 1
                }
                blocks.append(.list(items))
                continue
            } else {
                paragraph.append(line)
            }
            index += 1
        }
        close()
        return blocks
    }
}

public struct MarkdownView: View {
    let text: String
    let streaming: Bool
    let citations: [ChatCitation]
    let sources: [ChatSource]
    let onOpenSources: (([ChatSource]) -> Void)?

    public init(_ text: String, streaming: Bool = false, citations: [ChatCitation] = [], sources: [ChatSource] = [],
                onOpenSources: (([ChatSource]) -> Void)? = nil) {
        self.text = text
        self.streaming = streaming
        self.citations = citations
        self.sources = sources
        self.onOpenSources = onOpenSources
    }

    public var body: some View {
        let blocks = Markdown.blocks(text)
        let annotations = Markdown.annotate(blocks: blocks, citations: citations, sources: sources)
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                let annotation = annotations[index]
                StreamingEdge(active: streaming && index == blocks.count - 1) {
                    VStack(alignment: .leading, spacing: 7) {
                        BlockView(block: block)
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

    private var visible: [ChatSource] {
        sources.filter { !failedImages.contains($0.image ?? "") }
    }

    var body: some View {
        if !visible.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { _, source in
                        let width: CGFloat = visible.count == 1 ? 210 : 172
                        let height: CGFloat = visible.count == 1 ? 124 : 108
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

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(Markdown.inline(text))
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, level <= 2 ? 6 : 3)
        case .paragraph(let text):
            if Markdown.hasInlineMath(text) {
                MathBlockView(kind: "inline-math", source: text)
            } else {
                Text(Markdown.inline(text))
                    .lineSpacing(3)
            }
        case .code(let language, let text):
            CodeBlock(language: language, text: text)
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
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(ChatTheme.inkPrimary)
                    .padding(ChatTheme.Space.md)
            }
        }
        .background(ChatTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatTheme.Radius.card, style: .continuous).strokeBorder(ChatTheme.hairline, lineWidth: 0.9))
    }
}
