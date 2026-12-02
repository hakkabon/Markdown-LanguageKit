import Foundation
import Testing
@testable import RenderedTextCore
@testable import MarkdownLanguage

struct MarkdownRangeOwnershipTests {
    @Test func emphasisBelongsToTheMiddleOccurrence() throws {
        // The emoji takes two UTF-16 units. A text search starting one unit
        // too early can still tile the source while styling the wrong "echo".
        let result = try MarkdownRenderer().render("😀 echo **echo** echo")
        let strong = result.blocks.flatMap(\.runs).filter { $0.attributes.isStrong && !$0.displayText.isEmpty }
        #expect(strong.map(\.sourceRange) == [10..<14])
        #expect(strong.map(\.displayText) == ["echo"])
    }

    @Test(arguments: [UInt64(17), 315, 903])
    func editsPreserveRunOwnership(seed: UInt64) throws {
        var state = seed
        func next(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1
            return Int((state >> 32) % UInt64(count))
        }

        let fragments = ["echo", "**", "&amp;", "\\*", "😀", "e\u{301}", "\r\n", "\n\n", ""]
        var source = "echo **echo** echo\n\n😀 &amp; \\* e\u{301}\r\n"
        var incremental = try MarkdownRenderedText(source: source)
        for step in 0..<60 {
            // TextKit offsets are UTF-16, but an edit should never manufacture
            // an isolated surrogate. Choose boundaries in the actual string.
            let boundaries = Array(source.indices) + [source.endIndex]
            let i = next(boundaries.count)
            let j = min(i + next(4), boundaries.count - 1)
            let range = boundaries[i]..<boundaries[j]
            let utf16 = NSRange(range, in: source)
            let replacement = fragments[next(fragments.count)]
            let replay = "seed \(seed), step \(step), range \(utf16), replacement \(replacement.debugDescription)"
            source.replaceSubrange(range, with: replacement)
            try incremental.replaceText(in: utf16.location..<NSMaxRange(utf16), with: replacement)
            let fresh = try MarkdownRenderer().render(source)
            let runs = incremental.document.blocks.flatMap(\.runs)
            guard runs == fresh.blocks.flatMap(\.runs) else {
                Issue.record("Incremental runs differ from fresh runs: \(replay)")
                return
            }
            var cursor = 0
            for run in runs {
                #expect(run.sourceRange.lowerBound == cursor && !run.sourceRange.isEmpty, "\(replay)")
                cursor = run.sourceRange.upperBound
            }
            #expect(cursor == source.utf16.count, "\(replay)")
        }
    }
}
