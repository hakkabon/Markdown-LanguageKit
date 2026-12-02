import RenderedTextCore
import Foundation

/// Direct inline parse for a single independent prose line. Ambiguous delimiter
/// runs, escapes, links with destinations and extension syntax use CommonMark.
enum MarkdownInlineParagraph {
    static func parse(_ value: String, at offset: Int) -> RenderedBlock? {
        guard value.first?.isLetter == true, value.last != " " else { return nil }
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ,"))
        var runs: [RenderedRun] = []
        var cursor = value.startIndex
        var plainStart = cursor
        var position = offset
        func append(_ text: Substring, hidden: Bool = false, bold: Bool = false) {
            guard !text.isEmpty else { return }
            let end = position + text.utf16.count
            runs.append(.init(sourceRange: position..<end, displayText: hidden ? "" : String(text),
                              role: hidden ? .hiddenSyntax : .text,
                              attributes: .init(isStrong: bold)))
            position = end
        }
        func simple(_ text: Substring) -> Bool { text.unicodeScalars.allSatisfy(plain.contains) }
        while cursor < value.endIndex {
            let next = value.index(after: cursor)
            if simple(value[cursor..<next]) { cursor = next; continue }
            let tail = value[cursor...]
            let marker: String
            if tail.hasPrefix("**") { marker = "**" }
            else if tail.hasPrefix("`") { marker = "`" }
            else if tail.hasPrefix("[") { marker = "[" }
            else { return nil }
            guard cursor == value.startIndex || value[value.index(before: cursor)] == " " else { return nil }
            let content = value.index(cursor, offsetBy: marker.count)
            let closer = marker == "[" ? "]" : marker
            guard let close = value.range(of: closer, range: content..<value.endIndex) else {
                // An unfinished inline construct remains editable literal text
                // until its closer arrives. Recovery stops at this paragraph.
                guard simple(value[content...]) else { return nil }
                break
            }
            let body = value[content..<close.lowerBound]
            guard marker != "[", !body.isEmpty, simple(body),
                  body.first != " ", body.last != " ",
                  close.upperBound == value.endIndex || value[close.upperBound] == " " else { return nil }
            append(value[plainStart..<cursor])
            if marker == "`" {
                let end = position + value[cursor..<close.upperBound].utf16.count
                runs.append(.init(sourceRange: position..<end, displayText: String(body),
                                  role: .code, attributes: .init(isCode: true)))
                position = end
            } else {
                append(value[cursor..<content], hidden: true)
                append(body, bold: true)
                append(value[close], hidden: true)
            }
            cursor = close.upperBound
            plainStart = cursor
        }
        append(value[plainStart...])
        return .init(id: .init(kind: .paragraph, contentHash: StableHash.fnv1a(value), occurrence: 0),
                     kind: .paragraph, sourceRange: offset..<position, runs: runs)
    }
}
