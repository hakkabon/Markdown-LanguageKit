import Foundation
import Testing
import IncrementalParsing
import LanguageTooling
import LanguageToolingLSP
import MarkdownLanguageTooling

@MainActor
struct MarkdownLSPTests {
    private func call(_ server: ProviderLanguageServer, _ method: String, params: [String: Any], id: Int? = nil) async throws -> [[String: Any]] {
        var value: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if let id { value["id"] = id }
        return try await server.process(JSONSerialization.data(withJSONObject: value)).map {
            try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
    }
    @Test func wireDiagnosticsDefinitionsAndQuickFixesMatchProvider() async throws {
        let source = "😀 [Guide][key]\r\n\r\n[key]: /guide\r\n\r\n| A | B |\r\n| --- | --- |\r\n| value |\r\n"
        let uri = "file:///workspace/example.md"
        let server = ProviderLanguageServer(provider: MarkdownProvider(), name: "markdown", supportsDefinitions: true,
            recoveryReplacement: MarkdownProvider.recoveryReplacement)
        _ = try await call(server, "initialize", params: ["capabilities": ["workspace": ["workspaceEdit": ["documentChanges": true]],
            "textDocument": ["codeAction": ["codeActionLiteralSupport": ["codeActionKind": ["valueSet": ["quickfix"]]]]]]], id: 1)
        let published = try await call(server, "textDocument/didOpen", params: ["textDocument": ["uri": uri, "languageId": "markdown", "version": 5, "text": source]])
        let params = try #require(published.first?["params"] as? [String: Any])
        let diagnostics = try #require(params["diagnostics"] as? [[String: Any]])
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0]["severity"] as? Int == 3)
        let defined = try await call(server, "textDocument/definition", params: ["textDocument": ["uri": uri], "position": ["line": 0, "character": 5]], id: 2)
        let target = try #require(defined.first?["result"] as? [String: Any])
        #expect(target["uri"] as? String == uri)
        let range = try #require(target["range"] as? [String: Any])
        #expect((range["start"] as? [String: Int]) == ["line": 2, "character": 1])
        let actions = try await call(server, "textDocument/codeAction", params: ["textDocument": ["uri": uri],
            "range": ["start": ["line": 6, "character": 0], "end": ["line": 6, "character": 9]],
            "context": ["diagnostics": diagnostics]], id: 3)
        let fixes = try #require(actions.first?["result"] as? [[String: Any]])
        let edit = try #require(fixes.first?["edit"] as? [String: Any])
        let documents = try #require(edit["documentChanges"] as? [[String: Any]])
        #expect((documents[0]["textDocument"] as? [String: Any])?["version"] as? Int == 5)
        let edits = try #require(documents[0]["edits"] as? [[String: Any]])
        #expect(edits[0]["newText"] as? String == "  |")
        let provider = MarkdownProvider().makeToolingSession(documentURI: uri)
        let direct = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(direct.diagnostics.map(\.message) == diagnostics.compactMap { $0["message"] as? String })
        #expect(MarkdownProvider.recoveryReplacement(for: direct.recoveryEdits[0].action) == edits[0]["newText"] as? String)
    }
    @Test func providerEditsClearBindingsAndTableHintsWithoutChangingSemantics() async throws {
        let session = MarkdownProvider().makeToolingSession(documentURI: "untitled:markdown")
        let first = SourceSnapshot(text: "[go][key]\n\n[key]: /target", revision: .init(1))
        _ = try await session.analyze(first, change: nil)
        #expect(try await session.definition(at: .init(line: 0, character: 2))?.uri == "untitled:markdown")
        let start = (first.text as NSString).range(of: "key", options: .backwards).location
        let change = try SourceEdit(baseRevision: first.revision, range: .init(location: start, length: 3), replacement: "other").applying(to: first)
        let result = try await session.analyze(change.after, change: change)
        #expect(result.diagnostics.first?.message == "Unresolved reference ‘key’")
        #expect(try await session.definition(at: .init(line: 0, character: 2)) == nil)
    }
}
