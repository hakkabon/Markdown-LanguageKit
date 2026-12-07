import Foundation
import Testing
@testable import MarkdownLanguage

struct MarkdownTableRecoveryTests {
    @Test func fillsOnlyMissingCellsAndPreservesExistingText() throws {
        for (row, repaired) in [("| a |", "| a |  |  |"), ("a | b", "a | b |  |"),
                                ("| |", "| |  |  |"), ("| a | b | c |", "| a | b | c |") ] {
            let prefix = "| A | B | C |\n| --- | --- | --- |\n"
            let source = prefix + row + "\n"
            let fixes = MarkdownTableRecovery.suggestions(in: source)
            if row == repaired { #expect(fixes.isEmpty); continue }
            let fix = try #require(fixes.first)
            #expect(fixes.count == 1)
            let actual = (source as NSString).replacingCharacters(in: NSRange(location: fix.insertionOffset, length: 0), with: fix.insertion)
            #expect(actual == prefix + repaired + "\n")
            #expect(MarkdownTableRecovery.suggestions(in: actual).isEmpty)
        }
    }
    @Test func escapedPipesUnicodeAndCRLFKeepExactCoordinates() throws {
        let source = "😀\r\n\r\n| A | B |\r\n| --- | --- |\r\n| 潮\\|😀 |  \r\n"
        let fix = try #require(MarkdownTableRecovery.suggestions(in: source).first)
        #expect(fix.missingCells == 1)
        #expect(fix.insertionOffset == (source as NSString).range(of: "|  \r\n").location + 1)
        let repaired = (source as NSString).replacingCharacters(in: NSRange(location: fix.insertionOffset, length: 0), with: fix.insertion)
        #expect(repaired.hasSuffix("| 潮\\|😀 |  |  \r\n"))
        #expect(MarkdownTableRecovery.suggestions(in: repaired).isEmpty)
    }
    @Test func proseCodeAndContainerTablesAreNotSpeculativeFixes() {
        for source in ["text | pipe\nnext", "```md\n| A | B |\n| --- | --- |\n| x |\n```",
                       "    | A | B |\n    | --- | --- |\n    | x |",
                       "> | A | B |\n> | --- | --- |\n> | x |"] {
            #expect(MarkdownTableRecovery.suggestions(in: source).isEmpty)
        }
    }
    @Test func excessCellsAreNeverDeleted() {
        #expect(MarkdownTableRecovery.suggestions(in: "| A | B |\n| --- | --- |\n| a | b | c |\n").isEmpty)
    }
}

extension MarkdownTableRecoveryTests {
    @Test func editsAboveTablesReuseFactsAndRelocateRanges() throws {
        let source = "Intro\n\n| A | B |\n| --- | --- |\n| x |\n"
        var session = try MarkdownTableRecoverySession(source: source)
        #expect(session.parsedTableCount == 1)
        let before = try #require(session.suggestions.first)
        try session.apply(.init(range: 0..<0, replacement: "😀\r\n\r\n"))
        #expect(session.parsedTableCount == 0 && session.reusedTableCount == 1)
        let after = try #require(session.suggestions.first)
        #expect(after.insertionOffset == before.insertionOffset + 6)
        #expect(session.suggestions == MarkdownTableRecovery.suggestions(in: session.source))
    }
    @Test func editsRemoveSuggestionsAndMatchFreshAnalysis() throws {
        var session = try MarkdownTableRecoverySession(source: "| A | B |\n| --- | --- |\n| x |\n")
        let fix = try #require(session.suggestions.first)
        try session.apply(.init(range: fix.insertionOffset..<fix.insertionOffset, replacement: fix.insertion))
        #expect(session.suggestions.isEmpty)
        #expect(session.suggestions == MarkdownTableRecovery.suggestions(in: session.source))
        try session.apply(.init(range: 0..<session.source.utf16.count, replacement: "ordinary | text"))
        #expect(session.suggestions.isEmpty)
        #expect(session.reusedTableCount == 0)
    }
}

extension MarkdownTableRecoveryTests {
    @Test func unicodeSeparatorsInsideCellsAreNotMarkdownLineBreaks() throws {
        let source = "| A | B |\n| --- | --- |\n| a\u{2028}b |\n"
        let fix = try #require(MarkdownTableRecovery.suggestions(in: source).first)
        let repaired = (source as NSString).replacingCharacters(in: NSRange(location: fix.insertionOffset, length: 0), with: fix.insertion)
        #expect(repaired.hasSuffix("| a\u{2028}b |  |\n"))
        #expect(MarkdownTableRecovery.suggestions(in: repaired).isEmpty)
    }
}
