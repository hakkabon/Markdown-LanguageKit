import Testing
import RenderedTextCore

struct ValidatedMaterializationTests {
    @Test func emptyAndEntirelyHiddenDocumentsKeepBoundaryAffinities() throws {
        let empty = try RenderedDocument(source: "", blocks: [])
        #expect(empty.sourceLength == 0)
        #expect(empty.displayText.isEmpty)
        #expect(empty.map.sourceOffset(for: 0, affinity: .trailing) == 0)

        let source = String(repeating: "x", count: 4096)
        let runs = stride(from: 0, to: source.utf16.count, by: 64).map {
            RenderedRun(sourceRange: $0..<($0 + 64), displayText: "", role: .hiddenSyntax)
        }
        let block = RenderedBlock(id: .init(kind: .paragraph, contentHash: 1, occurrence: 0),
            kind: .paragraph, sourceRange: 0..<source.utf16.count, runs: runs)
        let hidden = try RenderedDocument(source: source, blocks: [block])
        #expect(hidden.sourceLength == source.utf16.count)
        #expect(hidden.displayText.isEmpty)
        #expect(hidden.displayLength == 0)
        #expect(hidden.map.sourceOffset(for: 0, affinity: .leading) == 0)
        #expect(hidden.map.sourceOffset(for: 0, affinity: .trailing) == source.utf16.count)
        for offset in stride(from: 0, through: source.utf16.count, by: 64) {
            #expect(hidden.map.displayOffset(for: offset, affinity: .leading) == 0)
            #expect(hidden.map.displayOffset(for: offset, affinity: .trailing) == 0)
        }
    }

    @Test func lateValidationPreservesErrorPrecedence() throws {
        let id = BlockID(kind: .paragraph, contentHash: 1, occurrence: 0)
        let first = RenderedBlock(id: id, kind: .paragraph, sourceRange: 0..<3, runs: [
            .init(sourceRange: 0..<1, displayText: "👩🏽‍💻"),
            .init(sourceRange: 1..<3, displayText: "", role: .hiddenSyntax)])
        // Both a duplicate identity and a gap are invalid. Identity validation
        // must still win, even after earlier runs have constructed partial output.
        let invalid = RenderedBlock(id: id, kind: .paragraph, sourceRange: 4..<6, runs: [
            .init(sourceRange: 4..<6, displayText: "ef")])
        #expect(throws: RenderedDocumentError.duplicateBlockID(id)) {
            try RenderedDocument(source: "abcdef", blocks: [first, invalid])
        }
        let valid = try RenderedDocument(source: "abc", blocks: [first])
        #expect(valid.displayText == "👩🏽‍💻")
        #expect(valid.sourceLength == 3)
        #expect(valid.displayLength == 7)
    }
}
