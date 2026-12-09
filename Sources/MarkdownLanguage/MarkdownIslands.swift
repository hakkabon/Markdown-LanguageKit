import RenderedTextCore
import Foundation
import Markdown

public struct MarkdownIsland: Sendable {
    public let language: String
    public let body: Range<Int>
}

extension MarkdownRenderer {
    /// Source coordinates come from the same CommonMark tree as rendered text.
    public func islands(in source: String) -> [MarkdownIsland] {
        let offsets = SourceOffsetIndex(source)
        let text = source as NSString
        var result: [MarkdownIsland] = []
        func visit(_ node: any Markup) {
            if let block = node as? CodeBlock, let range = offsets.range(for: block.range) {
                guard let label = block.language?.split(whereSeparator: \.isWhitespace).first,
                      !range.isEmpty else { return }
                let first = text.character(at: range.lowerBound)
                guard first == 96 || first == 126 else { return }
                var markerEnd = range.lowerBound
                while markerEnd < range.upperBound && text.character(at: markerEnd) == first { markerEnd += 1 }
                let start = NSMaxRange(text.lineRange(for: NSRange(location: range.lowerBound, length: 0)))
                guard start <= range.upperBound else { return }
                let last = text.lineRange(for: NSRange(location: max(start, range.upperBound - 1), length: 0))
                let closing = text.substring(with: last).trimmingCharacters(in: .whitespacesAndNewlines)
                let closed = closing.utf16.count >= markerEnd - range.lowerBound
                    && closing.utf16.allSatisfy { $0 == first }
                let end = closed ? last.location : min(text.length, NSMaxRange(last))
                if start <= end { result.append(.init(language: label.lowercased(), body: start..<end)) }
                return
            }
            if node is Text, let range = offsets.range(for: node.range) {
                var opener: Int?
                var escapes = 0
                for i in range {
                    let unit = text.character(at: i)
                    if unit == 36 && escapes.isMultiple(of: 2) {
                        if let start = opener {
                            if start + 1 < i { result.append(.init(language: "latex", body: start + 1..<i)) }
                            opener = nil
                        } else { opener = i }
                    }
                    escapes = unit == 92 ? escapes + 1 : 0
                }
                return
            }
            for child in node.children { visit(child) }
        }
        let frontMatter = MarkdownFrontMatter.parse(in: source)
        if let frontMatter {
            result.append(.init(language: "yaml-metadata", body: frontMatter.body))
        }
        visit(Document(parsing: frontMatter?.masking(in: source) ?? source))
        return result
    }
}
