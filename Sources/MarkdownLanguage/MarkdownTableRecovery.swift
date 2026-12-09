import Foundation
import Markdown
import RenderedTextCore

/// A source-preserving suggestion for an already recognized top-level GFM table.
/// Short rows are legal Markdown: this is an optional consistency improvement,
/// not a syntax error. Coordinates are UTF-16 in the analyzed source snapshot.
public struct MarkdownTableQuickFix: Equatable, Sendable {
    public let rowRange: Range<Int>
    public let insertionOffset: Int
    public let insertion: String
    public let missingCells: Int
    public let expectedCells: Int
}

public enum MarkdownTableRecovery {
    /// Let the Markdown parser identify tables, excluding code fences, indented
    /// code and prose. Only count separators within those source rows: no second
    /// document parser or speculative conversion of pipe-containing prose.
    public static func suggestions(in source: String) -> [MarkdownTableQuickFix] {
        let frontMatter = MarkdownFrontMatter.parse(in: source)
        let document = Document(parsing: frontMatter?.masking(in: source) ?? source)
        let offsets = SourceOffsetIndex(source)
        let text = source as NSString
        var result: [MarkdownTableQuickFix] = []
        for case let table as Table in document.children {
            let expected = table.head.childCount
            for row in table.body.rows {
                guard let range = offsets.range(for: row.range) else { continue }
                // CommonMark lines end only at CR/LF. NSString's line API
                // also splits Unicode separators that can be literal cell text.
                var start = range.lowerBound, contentEnd = range.lowerBound
                while start > 0, ![10, 13].contains(text.character(at: start - 1)) { start -= 1 }
                while contentEnd < text.length, ![10, 13].contains(text.character(at: contentEnd)) { contentEnd += 1 }
                // Preserve indentation, trailing whitespace and the exact line
                // ending. Escaped pipes remain cell content, including parity
                // of preceding backslashes. GFM splits unescaped pipes even in
                // code spans; backticks therefore do not change this count.
                var lower = start, upper = contentEnd
                while lower < upper, [9, 32].contains(text.character(at: lower)) { lower += 1 }
                while upper > lower, [9, 32].contains(text.character(at: upper - 1)) { upper -= 1 }
                var pipes: [Int] = []
                var escaped = false
                for index in lower..<upper {
                    let unit = text.character(at: index)
                    if unit == 124 && !escaped { pipes.append(index) }
                    escaped = unit == 92 ? !escaped : false
                }
                let leading = pipes.first == lower
                let trailing = pipes.last == upper - 1
                let actual = max(0, pipes.count + 1 - (leading ? 1 : 0) - (trailing ? 1 : 0))
                guard actual < expected else { continue }
                let missing = expected - actual
                // With no trailing border, first add that border; then append
                // one explicit empty cell per missing column. Never remove data.
                let insertion = (trailing ? "" : " |") + String(repeating: "  |", count: missing)
                result.append(.init(rowRange: start..<contentEnd, insertionOffset: upper,
                                    insertion: insertion, missingCells: missing, expectedCells: expected))
            }
        }
        return result
    }
}

/// Reuse the existing incremental block/container pipeline for live checking.
/// Only top-level table blocks are analyzed; unchanged table text keeps its
/// relative facts and is relocated when edits above it shift the source.
public struct MarkdownTableRecoverySession: Sendable {
    private var projection: MarkdownRenderedText
    private var cache: [RenderedTextCore.BlockID: (text: String, fixes: [MarkdownTableQuickFix])] = [:]
    public private(set) var suggestions: [MarkdownTableQuickFix] = []
    public private(set) var parsedTableCount = 0
    public private(set) var reusedTableCount = 0
    public var source: String { projection.document.source }

    public init(source: String) throws {
        projection = try MarkdownRenderedText(source: source)
        refresh()
    }

    public mutating func apply(_ edit: RenderedTextCore.SourceEdit) throws {
        try projection.apply(edit)
        refresh()
    }

    private mutating func refresh() {
        let source = projection.document.source as NSString
        var next: [RenderedTextCore.BlockID: (text: String, fixes: [MarkdownTableQuickFix])] = [:]
        suggestions = []
        parsedTableCount = 0
        reusedTableCount = 0
        for block in projection.document.blocks where block.kind == .table {
            let text = source.substring(with: NSRange(location: block.sourceRange.lowerBound, length: block.sourceRange.count))
            let facts: [MarkdownTableQuickFix]
            if let old = cache[block.id], old.text.utf8.elementsEqual(text.utf8) {
                facts = old.fixes
                reusedTableCount += 1
            } else {
                facts = MarkdownTableRecovery.suggestions(in: text)
                parsedTableCount += 1
            }
            next[block.id] = (text, facts)
            let delta = block.sourceRange.lowerBound
            suggestions += facts.map {
                .init(rowRange: ($0.rowRange.lowerBound + delta)..<($0.rowRange.upperBound + delta),
                      insertionOffset: $0.insertionOffset + delta, insertion: $0.insertion,
                      missingCells: $0.missingCells, expectedCells: $0.expectedCells)
            }
        }
        cache = next
    }
}
