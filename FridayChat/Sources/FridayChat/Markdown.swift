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

    private static let inlineMathRegex = try? NSRegularExpression(pattern: #"\$([^$\n]{2,}?)\$"#)

    static func hasInlineMath(_ text: String) -> Bool {
        if text.contains("\\(") && text.contains("\\)") { return true }
        guard text.contains("$"), let regex = inlineMathRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            if let innerRange = Range(match.range(at: 1), in: text),
               text[innerRange].contains(where: { "\\^_=+/".contains($0) }) {
                return true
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
            case .paragraph(let s), .quote(let s): stripInlineMarkdown(s)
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
            } else if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                close()
                let closeDelim = trimmed.hasPrefix("$$") ? "$$" : "\\]"
                if trimmed.count > 4 && trimmed.hasSuffix(closeDelim) {
                    let expr = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { blocks.append(.math(expr)) }
                } else {
                    var body: [String] = []
                    let first = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !first.isEmpty { body.append(first) }
                    index += 1
                    while index < lines.count {
                        let cur = lines[index].trimmingCharacters(in: .whitespaces)
                        if cur.hasSuffix(closeDelim) {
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
            } else if let first = trimmed.first, "-*_".contains(first), trimmed.count >= 3, trimmed.allSatisfy({ $0 == first }) {
                close()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                close()
                var body: [String] = []
                while index < lines.count {
                    let cur = lines[index].trimmingCharacters(in: .whitespaces)
                    guard cur.hasPrefix(">") else { break }
                    body.append(cur.dropFirst().trimmingCharacters(in: .whitespaces))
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
