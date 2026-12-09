import Foundation
import RenderedTextCore
import Testing
@testable import MarkdownLanguage

struct FrontMatterTests {
    @Test func recognizesOnlyLeadingEnvelopesAndKeepsOriginalOffsets() throws {
        let source = "\u{FEFF}---\r\ntitle: 😀 Café\r\n...\r\n\r\n# Body\r\n"
        let header = try #require(MarkdownFrontMatter.parse(in: source))
        #expect(header.body.lowerBound == 6)
        #expect((source as NSString).substring(with: NSRange(location: header.body.lowerBound, length: header.body.count)) == "title: 😀 Café\r\n")
        #expect(header.closing != nil)
        #expect(header.masking(in: source).utf16.count == source.utf16.count)
        let rendered = try MarkdownRenderer().render(source)
        #expect(rendered.blocks.first?.kind == .frontMatter)
        #expect(rendered.blocks.first?.runs.map(\.displayText).joined().contains("Café") == true)
        let heading = try #require(rendered.blocks.first { $0.kind == .heading })
        #expect(heading.sourceRange.lowerBound == (source as NSString).range(of: "# Body").location)
        #expect(MarkdownFrontMatter.parse(in: "paragraph\n\n---\ntitle: later\n---") == nil)
        #expect(MarkdownFrontMatter.parse(in: "---\nordinary prose") == nil)
    }
    @Test func brokenEnvelopeRecoversBeforeFollowingProse() throws {
        let source = "---\ntitle: Draft\n\n# Visible body\n"
        let header = try #require(MarkdownFrontMatter.parse(in: source))
        #expect(header.closing == nil)
        #expect(header.range.upperBound == (source as NSString).range(of: "\n\n").location + 1)
        let fixed = (source as NSString).replacingCharacters(in: NSRange(location: header.range.upperBound, length: 0), with: header.closingInsertion)
        #expect(MarkdownFrontMatter.parse(in: fixed)?.closing != nil)
        #expect(try MarkdownRenderer().render(source).blocks.contains { $0.kind == .heading })
    }
    @Test func metadataIsOpaqueToMarkdownBindingsTablesMathAndFences() {
        let source = "---\ntitle: '[go][missing] $x$'\nexample: |\n  ```json\n  {bad}\n  ```\n[key]: /not-a-definition\n---\n\n[go][key]\n"
        let islands = MarkdownRenderer().islands(in: source)
        #expect(islands.count == 1 && islands[0].language == "yaml-metadata")
        var references = MarkdownReferenceIndex()
        references.update(source: source)
        #expect(references.issues.count == 1)
        #expect(references.issues.first?.label == "key")
        #expect(MarkdownTableRecovery.suggestions(in: source).isEmpty)
    }
    @Test func incrementalMetadataAndBodyEditsMatchFreshProjection() throws {
        var source = "---\ntitle: Draft\ntags: [swift]\n---\n\n# Heading\n\nFirst paragraph.\n\nSecond paragraph.\n"
        var incremental = try MarkdownRenderedText(source: source)
        for (needle, replacement) in [("Draft", "😀 Published"), ("First", "Changed"), ("tags: [swift]", "tags: [swift, grammar]"), ("---\n\n#", "--\n\n#")] {
            let range = (source as NSString).range(of: needle)
            source = (source as NSString).replacingCharacters(in: range, with: replacement)
            try incremental.replaceText(in: range.location..<NSMaxRange(range), with: replacement)
            let fresh = try MarkdownRenderer().render(source)
            #expect(incremental.document.blocks == fresh.blocks)
        }
    }
    @Test func aRestartedBodyFragmentCannotCreateAnotherMetadataHeader() throws {
        let source = "Opening paragraph.\n\n---\nfield: body\n---\n\nLast paragraph.\n"
        var incremental = try MarkdownRenderedText(source: source)
        let range = (source as NSString).range(of: "Opening")
        try incremental.replaceText(in: range.location..<NSMaxRange(range), with: "Beginning")
        #expect(!incremental.document.blocks.contains { $0.kind == .frontMatter })
    }
}
