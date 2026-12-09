import Foundation

/// A leading YAML metadata envelope in host source coordinates. This owns only
/// Markdown's envelope policy; YAML tokens and validation belong to its provider.
public struct MarkdownFrontMatter: Equatable, Sendable {
    public let range: Range<Int>
    public let opening: Range<Int>
    public let body: Range<Int>
    public let closing: Range<Int>?
    public let closingInsertion: String

    public static func parse(in source: String) -> Self? {
        let text = source as NSString
        guard text.length > 0 else { return nil }
        struct Line {
            let start: Int
            let contentEnd: Int
            let end: Int
            let value: String
        }
        var cursor = 0
        // Stop immediately for ordinary Markdown, and at the closing marker
        // for a normal header. Body edits should not rescan the whole document.
        func nextLine() -> Line? {
            guard cursor < text.length else { return nil }
            let start = cursor
            while cursor < text.length && ![10, 13].contains(text.character(at: cursor)) { cursor += 1 }
            let contentEnd = cursor
            if cursor < text.length {
                let cr = text.character(at: cursor) == 13
                cursor += 1
                if cr && cursor < text.length && text.character(at: cursor) == 10 { cursor += 1 }
            }
            return .init(start: start, contentEnd: contentEnd, end: cursor,
                value: text.substring(with: NSRange(location: start, length: contentEnd - start)))
        }
        guard let first = nextLine() else { return nil }
        let bom = first.value.hasPrefix("\u{FEFF}") ? 1 : 0
        func marker(_ value: String) -> String {
            value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        }
        let opener = String(first.value.dropFirst(bom))
        // Indented and later thematic breaks remain ordinary Markdown.
        guard opener.hasPrefix("---"), marker(opener) == "---" else { return nil }
        let newline = first.end - first.contentEnd == 2 ? "\r\n" : "\n"
        var following: [Line] = []
        while let line = nextLine() {
            if line.value.hasPrefix("---") && marker(line.value) == "---"
                || line.value.hasPrefix("...") && marker(line.value) == "..." {
                return .init(range: 0..<line.end, opening: bom..<first.contentEnd,
                    body: first.end..<line.start, closing: line.start..<line.contentEnd, closingInsertion: "")
            }
            following.append(line)
        }
        // An opening thematic break followed by prose is not automatically a
        // broken metadata header. Require evidence of a literal mapping field.
        let meaningful = following.first { !marker($0.value).isEmpty && !marker($0.value).hasPrefix("#") }
        guard let candidate = meaningful, let colon = candidate.value.firstIndex(of: ":"),
              !candidate.value[..<colon].isEmpty,
              candidate.value[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || " _.-".contains($0) }),
              candidate.value.index(after: colon) == candidate.value.endIndex
                || candidate.value[candidate.value.index(after: colon)].isWhitespace else { return nil }
        // With no closing marker the host recovers at the first blank line.
        // This is deliberately conservative: malformed metadata must not turn
        // the following prose into YAML or hide the rest of the preview.
        let stop = following.first(where: { marker($0.value).isEmpty })?.start ?? text.length
        let needsBreak = stop > 0 && ![10, 13].contains(text.character(at: stop - 1))
        return .init(range: 0..<stop, opening: bom..<first.contentEnd,
            body: first.end..<max(first.end, stop), closing: nil,
            closingInsertion: (needsBreak ? newline : "") + "---" + newline)
    }

    /// Preserve UTF-16 offsets and line numbers while keeping metadata opaque to
    /// CommonMark. The original source remains authoritative for runs and edits.
    public func masking(in source: String) -> String {
        var units = Array(source.utf16)
        for i in range where units[i] != 10 && units[i] != 13 { units[i] = 32 }
        return units.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return "" }
            return String(utf16CodeUnits: base, count: buffer.count)
        }
    }
}
