import Foundation
import ParleyDomain

/// The Markdown a model writes, as Google Chat's text and formatting: `**bold**`, `*italic*` or `_italic_`,
/// `~~strike~~`, `` `code` ``, fenced code blocks, `-` and `1.` lists, `>` quotes, `# headings` (sent bold, Google Chat
/// has none) and `[label](https://…)` links. The marks leave the text; ranges are in UTF-16 units over what remains.
// ponytail: a small subset, read line by line. Tables, images and nested quotes stay as typed.
enum MCPMarkdown {
    static func parse(_ markdown: String) -> (text: String, formatting: [TextStyleRange]) {
        var out = ""
        var ranges: [TextStyleRange] = []
        var length: Int { out.utf16.count }
        func add(_ style: TextStyleRange.Style, from start: Int) {
            if length > start { ranges.append(TextStyleRange(style: style, start: start, length: length - start)) }
        }
        /// What `marker` encloses at the start of `rest`: text that neither starts nor ends with a space.
        func enclosed(_ rest: Substring, _ marker: String) -> Substring? {
            let body = rest.dropFirst(marker.count)
            guard let first = body.first, !first.isWhitespace, let close = body.range(of: marker),
                close.lowerBound > body.startIndex, !body[body.index(before: close.lowerBound)].isWhitespace
            else { return nil }
            if marker == "_" {  // snake_case is not emphasis
                if let before = out.last, before.isLetter || before.isNumber { return nil }
                if let after = body[close.upperBound...].first, after.isLetter || after.isNumber { return nil }
            }
            return body[..<close.lowerBound]
        }
        func inline(_ source: Substring) {
            var rest = source
            scan: while let char = rest.first {
                if char == "`", let end = rest.dropFirst().firstIndex(of: "`"), end > rest.index(after: rest.startIndex)
                {
                    let start = length
                    out += rest[rest.index(after: rest.startIndex)..<end]
                    add(.code, from: start)
                    rest = rest[rest.index(after: end)...]
                    continue
                }
                let marks: [(String, TextStyleRange.Style)] = [
                    ("**", .bold), ("~~", .strike), ("*", .italic), ("_", .italic),
                ]
                for (marker, style) in marks where rest.hasPrefix(marker) {
                    guard let inner = enclosed(rest, marker) else { continue }
                    let start = length
                    inline(inner)
                    add(style, from: start)
                    rest = rest[inner.endIndex...].dropFirst(marker.count)
                    continue scan
                }
                if char == "[", let match = rest.prefixMatch(of: /\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/),
                    let url = URL(string: String(match.2))
                {
                    let start = length
                    inline(match.1)
                    add(.link(url), from: start)
                    rest = rest[match.range.upperBound...]
                    continue
                }
                out.append(char)
                rest = rest.dropFirst()
            }
        }

        var block: Int?  // where the open code block starts
        let lines = markdown.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            let newline = index < lines.count - 1 ? "\n" : ""
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if let start = block { add(.codeBlock, from: start) }
                block = block == nil ? length : nil
                continue
            }
            if block != nil {
                out += line + newline
                continue
            }
            let start = length
            if let item = line.wholeMatch(of: /(\s*)(?:[-*•]|(\d+)[.)])\s+(.*)/) {
                let level = min(item.1.count / 2, 4)
                inline(item.3)
                out += newline
                let number = item.2.flatMap { Int($0) }
                add(level == 0 && number == nil ? .listItem : .list(level: level, number: number), from: start)
            } else if let quote = line.wholeMatch(of: />\s?(.*)/) {
                inline(quote.1)
                out += newline
                add(.quote, from: start)
            } else if let heading = line.wholeMatch(of: /#{1,6}\s+(.*)/) {
                inline(heading.1)
                add(.bold, from: start)
                out += newline
            } else {
                inline(Substring(line))
                out += newline
            }
        }
        if let start = block { add(.codeBlock, from: start) }
        // A closing fence on the last line leaves the newline before it: the text ends where the person's did.
        if out.hasSuffix("\n"), !markdown.hasSuffix("\n") {
            out.removeLast()
            ranges = ranges.compactMap { range in
                let length = min(range.length, out.utf16.count - range.start)
                return length > 0 ? TextStyleRange(style: range.style, start: range.start, length: length) : nil
            }
        }
        return (out, ranges)
    }

    /// A tool's `text` argument as it is sent: Markdown read, unless `plain`, then the mentions over its @names.
    static func message(_ arguments: JSONValue) throws -> (text: String, formatting: [TextStyleRange]) {
        let raw = arguments["text"]?.string ?? ""
        let parsed = arguments["plain"]?.bool == true ? (text: raw, formatting: []) : parse(raw)
        return (
            parsed.text, parsed.formatting + (try MCPMentions.ranges(in: parsed.text, argument: arguments["mentions"]))
        )
    }
}
