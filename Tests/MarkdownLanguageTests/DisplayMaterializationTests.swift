import Foundation
import Testing
@testable import RenderedTextCore

struct DisplayMaterializationTests {
    @Test func foreignUnicodeRunsKeepExactSpellingAndMaps() throws {
        // Cocoa substrings exercise the representation received from lexers.
        // These include decomposed text and a grapheme assembled across runs.
        let pieces = ["café ", "e", "\u{301}", " 👩", "🏽", "\u{200D}", "💻", "\r\n", "漢字", " ", "α"]
        let foreign = pieces.map { ("[" + $0 + "]" as NSString).substring(with:
            NSRange(location: 1, length: $0.utf16.count)) }
        var cursor = 0
        let blocks = foreign.enumerated().map { index, text in
            let start = cursor
            cursor += text.utf16.count
            return RenderedBlock(id: .init(kind: .paragraph, contentHash: UInt64(index), occurrence: 0),
                kind: .paragraph, sourceRange: start..<cursor,
                runs: [.init(sourceRange: start..<cursor, displayText: text)])
        }
        let source = foreign.joined()
        let document = try RenderedDocument(source: source, blocks: blocks)
        #expect(document.displayText.utf8.elementsEqual(source.utf8))
        #expect(document.displayText.utf16.elementsEqual(source.utf16))
        #expect(document.displayLength == source.utf16.count)
        for offset in 0...source.utf16.count {
            #expect(document.map.displayOffset(for: offset) == offset)
            #expect(document.map.sourceOffset(for: offset) == offset)
        }
        for (block, original) in zip(blocks, foreign) {
            #expect(block.displayText.utf16.elementsEqual(original.utf16))
        }
    }

    @Test func repairedCocoaTextAndCanonicalEqualityRemainCompatible() {
        for units: [UInt16] in [[0xD800], [0xDC00], [0xD83D, 0xDE00], [0xD800, 0x61]] {
            let text = NSString(characters: units, length: units.count) as String
            let run = RenderedRun(sourceRange: 0..<units.count, displayText: text)
            #expect(run.displayText.utf8.elementsEqual(text.utf8))
            #expect(run.displayText.utf16.elementsEqual(text.utf16))
            #expect(run.displayLength == text.utf16.count)
        }
        let composed = RenderedRun(sourceRange: 0..<2, displayText: "é")
        let decomposed = RenderedRun(sourceRange: 0..<2, displayText: "e\u{301}")
        #expect(composed == decomposed)
        #expect(Set([composed, decomposed]).count == 1)
        #expect(decomposed.displayText.utf16.elementsEqual("e\u{301}".utf16))
    }

    @Test func hiddenAndExpandingRunsKeepTheirDisplayPolicy() throws {
        let runs: [RenderedRun] = [
            .init(sourceRange: 0..<1, displayText: "", role: .hiddenSyntax),
            .init(sourceRange: 1..<2, displayText: "👩🏽‍💻"),
            .init(sourceRange: 2..<3, displayText: "α")]
        let block = RenderedBlock(id: .init(kind: .paragraph, contentHash: 0, occurrence: 0),
            kind: .paragraph, sourceRange: 0..<3, runs: runs)
        let document = try RenderedDocument(source: "abc", blocks: [block])
        #expect(document.displayText == "👩🏽‍💻α")
        #expect(document.displayLength == 8)
        #expect(document.map.displayOffset(for: 1) == 0)
        #expect(document.map.displayOffset(for: 2) == 7)
        #expect(document.map.displayOffset(for: 3) == 8)
    }
}
