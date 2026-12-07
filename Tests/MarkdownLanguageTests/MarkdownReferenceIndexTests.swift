import Foundation
import Testing
@testable import MarkdownLanguage

struct MarkdownReferenceIndexTests {
    @Test func forwardFullCollapsedShortcutAndImageLinksFindDefinitions() throws {
        let source = "😀\r\n[caption][Key] [key][] [key] ![picture][key]\r\n\r\n[KEY]: https://example.org \"Title\"\r\n"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.issues.isEmpty)
        let target = (source as NSString).range(of: "KEY")
        for text in ["caption", "[key][]", "[key] ", "picture"] {
            let offset = (source as NSString).range(of: text).location
            #expect(index.definition(atUTF16Offset: offset) == target.location..<NSMaxRange(target))
        }
    }
    @Test func explicitUnknownLabelsWarnButBracketedProseDoesNot() {
        var index = MarkdownReferenceIndex()
        index.update(source: "[caption][missing] [lost][] [ordinary] [^footnote]")
        #expect(index.issues.map(\.label) == ["missing", "lost"])
        #expect(index.issues.allSatisfy { $0.kind == .unresolved })
    }
    @Test func duplicatesKeepCommonMarkFirstDefinition() throws {
        let source = "[go][key]\n\n[key]: /first\n[KEY]: /second\n"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.issues.count == 1)
        #expect(index.issues.first?.kind == .duplicate)
        let target = (source as NSString).range(of: "[key]:").location + 1
        #expect(index.definition(atUTF16Offset: 2) == target..<(target + 3))
    }
    @Test func codeCommentsInlineDestinationsAndEscapesAreNotFalseReferences() {
        let source = "```md\n[caption][missing]\n[key]: /x\n```\n\n`[caption][missing]`\n<!-- [caption][missing] -->\n\\[caption][missing]\n[inline](https://example.org/[a][b])\n"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.issues.isEmpty)
    }
    @Test func renamesAndDeletionInvalidateForwardBindings() throws {
        var index = MarkdownReferenceIndex()
        let source = "[go][key]\n\n[key]: /target\n"
        index.update(source: source)
        #expect(index.definition(atUTF16Offset: 2) != nil)
        index.update(source: "[go][key]\n\n[other]: /target\n")
        #expect(index.definition(atUTF16Offset: 2) == nil)
        #expect(index.issues.first?.label == "key")
        index.update(source: source)
        #expect(index.issues.isEmpty)
    }
    @Test func definitionShapedParagraphTextDoesNotBecomeATarget() {
        var index = MarkdownReferenceIndex()
        index.update(source: "prose\n[key]: /not-a-definition\n\n[go][key]")
        #expect(index.issues.filter { $0.kind == .unresolved }.count == 1)
        #expect(index.definition(atUTF16Offset: 45) == nil)
    }
}

extension MarkdownReferenceIndexTests {
    @Test func referenceShapedDestinationsAndTitlesDoNotCreateUses() {
        let source = "[go][key]\n\n[key]: /[a][b] \"[title][missing]\"\n"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.issues.isEmpty)
        #expect(index.definition(atUTF16Offset: 2) != nil)
    }
    @Test func labelWhitespaceAndCaseMatchTheParser() {
        let source = "[go][Some  Key]\n\n[some key]: /target\n"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.issues.isEmpty)
        #expect(index.definition(atUTF16Offset: 2) != nil)
    }
}
