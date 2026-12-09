import Foundation
import Testing
import IncrementalParsing
import LanguageTooling
import MarkdownLanguageTooling

struct FrontMatterProviderTests {
    @Test func metadataRepairsHaveAbsoluteRangesAndKeepBodyBindings() async throws {
        let source = "---\r\ntitle: 😀\r\ntags: [one\r\nnext: valid\r\n---\r\n\r\n[go][key]\r\n\r\n[key]: /target\r\n"
        let session = MarkdownProvider().makeToolingSession(documentURI: "untitled:metadata")
        let result = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(result.embeddedRegions.map(\.languageID) == ["yaml-metadata"])
        let repair = try #require(result.recoveryEdits.first {
            if case .insert(let text, _) = $0.action { return text == "]" }; return false
        })
        #expect(repair.diagnosticID != nil)
        if case .insert(_, let offset) = repair.action {
            #expect(offset > (source as NSString).range(of: "tags:").location)
            #expect(offset <= (source as NSString).range(of: "next:").location)
        }
        #expect(try await session.references(at: .init(line: 6, character: 6), includeDeclaration: true).count == 2)
        #expect(try await session.rename(at: .init(line: 6, character: 6), to: "new").count == 2)
        #expect(try await session.prepareRename(at: .init(line: 1, character: 2)) == nil)
    }
    @Test func bodyEditRetainsTheMetadataSession() async throws {
        let first = SourceSnapshot(text: "---\ntitle: Draft\n---\n\nBody\n", revision: .init(1))
        let session = MarkdownProvider().makeToolingSession()
        _ = try await session.analyze(first, change: nil)
        let range = (first.text as NSString).range(of: "Body")
        let change = try SourceEdit(baseRevision: first.revision, range: .init(location: range.location, length: range.length), replacement: "Changed").applying(to: first)
        let result = try await session.analyze(change.after, change: change)
        #expect(result.evidence(for: "embedding")?.strategy == .incremental)
        #expect(result.diagnostics.isEmpty)
    }
}
