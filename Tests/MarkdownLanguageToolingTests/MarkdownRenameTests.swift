import Foundation
import Testing
import IncrementalParsing
import LanguageTooling
import MarkdownLanguageTooling

struct MarkdownRenameTests {
    private func session(_ source: String) async throws -> any LanguageToolingSession {
        let session = MarkdownProvider().makeToolingSession(documentURI: "untitled:md")
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        return session
    }
    @Test func renamePreservesShortcutCollapsedAndImageCaptions() async throws {
        let source = "😀 [Title][key] [key][] [key] ![key] ` [key] `\n\n[key]: /target\n"
        let session = try await session(source)
        let edits = try await session.rename(at: .init(line: 0, character: 6), to: "next")
        var changed = source as NSString
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            changed = changed.replacingCharacters(in: NSRange(location: edit.range.location, length: edit.range.length), with: edit.replacement) as NSString
        }
        #expect(changed as String == "😀 [Title][next] [key][next] [key][next] ![key][next] ` [key] `\n\n[next]: /target\n")
        #expect(try await session.references(at: .init(line: 2, character: 2), includeDeclaration: false).count == 4)
        let target = try await session.prepareRename(at: .init(line: 2, character: 2))
        #expect(target?.placeholder == "key")
    }
    @Test func rejectsDuplicateCollisionUnresolvedCaptureAndPlainShortcutCapture() async throws {
        for source in ["[key]: /a\n[key]: /b", "[key]: /a\n[next]: /b", "[key]: /a\n\n[other][next]", "[key]: /a\n\n[next]"] {
            let session = try await session(source)
            await #expect(throws: ToolingRenameError.self) {
                _ = try await session.rename(at: .init(line: 0, character: 2), to: "next")
            }
        }
    }
}
