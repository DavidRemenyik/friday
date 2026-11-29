import SwiftUI

public enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case code(language: String, text: String)
    case list([Item])
    case quote(String)
    case table([[String]])
    case rule

    public struct Item: Equatable {
        let marker: String
        let depth: Int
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

    private static func item(_ line: Substring) -> MarkdownBlock.Item? {
        let body = line.drop { $0 == " " || $0 == "\t" }
        let depth = (line.count - body.count) / 2
        if let first = body.first, "-*+".contains(first), body.dropFirst().first == " " {
            return .init(marker: "•", depth: depth, text: String(body.dropFirst(2)))
        }
        let digits = body.prefix { $0.isNumber }
        let rest = body.dropFirst(digits.count)
        if !digits.isEmpty, digits.count < 4, let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " {
            return .init(marker: "\(digits).", depth: depth, text: String(rest.dropFirst(2)))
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
                var body: [Substring] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: String(trimmed.dropFirst(3)), text: body.joined(separator: "\n")))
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

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                BlockView(block: block).equatable()
            }
        }
        .textSelection(.enabled)
    }
}

private struct BlockView: View, Equatable {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(Markdown.inline(text))
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
        case .paragraph(let text):
            Text(Markdown.inline(text))
        case .code(let language, let text):
            CodeBlock(language: language, text: text)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.marker).foregroundStyle(.secondary).monospacedDigit()
                        Text(Markdown.inline(item.text))
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }
        case .quote(let text):
            Text(Markdown.inline(text))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
        case .table(let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { row, cells in
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                Text(Markdown.inline(cell)).fontWeight(row == 0 ? .semibold : .regular)
                            }
                        }
                        if row == 0 { Divider() }
                    }
                }
                .padding(12)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        case .rule:
            Divider()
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
                Text(language.isEmpty ? "code" : language).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    copy(text)
                    copied = true
                }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(.system(.callout, design: .monospaced)).padding(12)
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
}

func copy(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}
