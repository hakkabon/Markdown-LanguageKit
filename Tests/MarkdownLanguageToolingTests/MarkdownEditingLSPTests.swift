import Foundation
import Testing
import IncrementalParsing
import LanguageTooling
import LanguageToolingLSP
import MarkdownLanguageTooling
import MarkdownLanguage

@MainActor
struct MarkdownEditingLSPTests {
    private func call(_ server: ProviderLanguageServer, _ method: String, _ params: [String: Any], id: Int? = 1) async throws -> [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if let id { message["id"] = id }
        let response = await server.process(try JSONSerialization.data(withJSONObject: message))
        return try response.last.map { try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any]) } ?? [:]
    }
    @Test func labelsCompleteAndHoverThroughTheMetadataComposedProvider() async throws {
        let uri = "untitled:markdown", server = ProviderLanguageServer(provider: MarkdownProvider(), name: "markdown",
            features: .init(completion: true, hover: true, semanticTokens: true))
        _ = try await call(server, "initialize", [:])
        let source = "---\r\ntitle: Draft\r\n---\r\n😀 [go][al]\r\n\r\n[alpha]: /guide\r\n[go][alpha]"
        var index = MarkdownReferenceIndex()
        index.update(source: source)
        #expect(index.declarationRanges.count == 1)
        let at = SourceLineMap(source).offset(of: .init(line: 3, character: 10))!
        #expect(index.completionRange(at: at, source: source) != nil)
        _ = try await call(server, "textDocument/didOpen", ["textDocument": ["uri": uri, "languageId": "markdown", "version": 1, "text": source]], id: nil)
        let params: [String: Any] = ["textDocument": ["uri": uri], "position": ["line": 3, "character": 10]]
        let result = try await call(server, "textDocument/completion", params)
        let items = try #require((result["result"] as? [String: Any])?["items"] as? [[String: Any]])
        #expect(items.first?["label"] as? String == "alpha")
        let edit = try #require(items.first?["textEdit"] as? [String: Any])
        #expect(((edit["range"] as? [String: Any])?["start"] as? [String: Int]) == ["line": 3, "character": 8])
        let hover = try await call(server, "textDocument/hover", ["textDocument": ["uri": uri], "position": ["line": 6, "character": 6]])
        let hoverText = ((hover["result"] as? [String: Any])?["contents"] as? [String: String])?["value"] ?? ""
        #expect(hoverText.contains("alpha"))
        #expect(hoverText.contains("/guide"))
        let tokens = try await call(server, "textDocument/semanticTokens/full", ["textDocument": ["uri": uri]])
        #expect(tokens["error"] == nil)
        #expect(((tokens["result"] as? [String: Any])?["data"] as? [Int])?.isEmpty == false)
        _ = try await call(server, "textDocument/didChange", ["textDocument": ["uri": uri, "version": 2], "contentChanges": [["text": "[go][al]\n\n[alpine]: /new"]]], id: nil)
        let changed = try await call(server, "textDocument/completion", ["textDocument": ["uri": uri], "position": ["line": 0, "character": 7]])
        #expect(((changed["result"] as? [String: Any])?["items"] as? [[String: Any]])?.first?["label"] as? String == "alpine")
    }
    @Test func codeAndMetadataDoNotReceiveHostReferenceCompletions() async throws {
        for (source, position) in [
            ("`[al]`\n\n[alpha]: /target", ToolingPosition(line: 0, character: 4)),
            ("```\n[al]\n```\n\n[alpha]: /target", .init(line: 1, character: 3)),
            ("---\ntitle: [al]\n---\n\n[alpha]: /target", .init(line: 1, character: 10))] {
            let session = MarkdownProvider().makeToolingSession()
            _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
            #expect(try await session.completions(at: position).isEmpty)
            #expect(try await session.hover(at: position) == nil)
        }
    }
}
