import Foundation

struct OpenAIContent {
    private enum Mode { case plain, thinking, markup }
    private(set) var markup = ""
    private var pending = ""
    private var mode = Mode.plain
    private static let markers = ["<tool_call", "<think>"]

    mutating func push(_ text: String) -> String {
        pending += text
        var out = ""
        while true {
            switch mode {
            case .thinking:
                guard let end = pending.range(of: "</think>") else { pending = String(pending.suffix(held(pending, marker: "</think>"))); return out }
                pending = String(pending[end.upperBound...])
                mode = .plain
            case .markup:
                markup += pending
                pending = ""
                return out
            default:
                let hit = Self.markers.compactMap { marker in pending.range(of: marker).map { (marker, $0) } }
                    .min { $0.1.lowerBound < $1.1.lowerBound }
                if let (marker, range) = hit {
                    out += pending[..<range.lowerBound]
                    pending = String(pending[range.upperBound...])
                    if marker == "<tool_call" { markup = marker }
                    mode = marker == "<think>" ? .thinking : .markup
                    continue
                }
                let keep = Self.markers.map { held(pending, marker: $0) }.max() ?? 0
                out += pending.dropLast(keep)
                pending = String(pending.suffix(keep))
                return out
            }
        }
    }

    mutating func finish() -> String {
        defer { pending = "" }
        return mode == .plain ? pending : ""
    }

    private func held(_ text: String, marker: String) -> Int {
        for length in stride(from: min(marker.count - 1, text.count), to: 0, by: -1)
        where text.hasSuffix(String(marker.prefix(length))) { return length }
        return 0
    }

    static func calls(_ text: String) -> [JSON] {
        var calls: [JSON] = []
        let blocks = matches(#"<tool_call>(.*?)(?:</tool_call>|$)"#, in: text)
        for (index, block) in blocks.enumerated() {
            let body = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if let object = decodeJSON(Data(body.utf8)), let name = object["name"] as? String {
                calls.append(["functionCall": ["id": "call_\(index)", "name": name, "args": (object["arguments"] as? JSON) ?? [:]]])
            } else if let name = matches(#"<function=([^>\s]+)>"#, in: body).first {
                var arguments = JSON()
                for pair in pairs(#"<parameter=([^>\s]+)>\s*(.*?)\s*</parameter>"#, in: body) {
                    arguments[pair.0] = (try? JSONSerialization.jsonObject(with: Data(pair.1.utf8), options: [.fragmentsAllowed])) ?? pair.1
                }
                calls.append(["functionCall": ["id": "call_\(index)", "name": name, "args": arguments]])
            }
        }
        return calls
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        pairs(pattern, in: text).map(\.0)
    }

    private static func pairs(_ pattern: String, in text: String) -> [(String, String)] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).compactMap { match in
            guard match.numberOfRanges > 1, let first = Range(match.range(at: 1), in: text) else { return nil }
            let second = match.numberOfRanges > 2 ? Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? "" : ""
            return (String(text[first]), second)
        }
    }
}
