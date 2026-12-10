import Foundation
import IncrementalParsing
import LanguageTooling
import MarkdownLanguage
import YAMLMetadata

/// The same language-owned diagnostics, bindings and repairs serve editors and
/// LSP clients. Rendering remains in MarkdownLanguage; no UI dependency enters.
/// Default shared provider, including its YAML metadata island. Consumers with
/// a larger embedded-language registry can compose MarkdownHostProvider with
/// metadataProvider and their own child providers instead.
public struct MarkdownProvider: LanguageToolingProvider {
    public init() {}
    public static var metadataProvider: any LanguageToolingProvider { YAMLMetadataProvider() }
    private var composed: EmbeddedLanguageProvider {
        .init(host: MarkdownHostProvider(), embedded: [Self.metadataProvider], resolver: MarkdownMetadataRegionResolver())
    }
    public var descriptor: LanguageProviderDescriptor { composed.descriptor }
    public func makeToolingSession() -> any LanguageToolingSession { composed.makeToolingSession() }
    public func makeToolingSession(documentURI: String) -> any LanguageToolingSession { composed.makeToolingSession(documentURI: documentURI) }
    public static func recoveryReplacement(for action: LanguageProviderRecoveryAction) -> String? {
        MarkdownHostProvider.recoveryReplacement(for: action) ?? YAMLMetadataProvider.recoveryReplacement(for: action)
    }
}

public struct MarkdownMetadataRegionResolver: EmbeddedLanguageRegionResolver {
    public init() {}
    public func regions(in snapshot: SourceSnapshot) -> [EmbeddedLanguageRegion] {
        guard let header = MarkdownFrontMatter.parse(in: snapshot.text) else { return [] }
        return [.init(id: "markdown.front-matter", languageID: "yaml-metadata",
                      range: .init(header.body.lowerBound, header.body.upperBound))]
    }
}

public struct MarkdownHostProvider: LanguageToolingProvider {
    public init() {}
    public var descriptor: LanguageProviderDescriptor {
        .init(id: "markdown", displayName: "Markdown", fileExtensions: ["md", "markdown", "mdown"],
              distribution: .externalLanguageKit, capabilities: [.diagnostics, .recovery, .semantics])
    }
    public func makeToolingSession() -> any LanguageToolingSession { makeToolingSession(documentURI: "markdown://document") }
    public func makeToolingSession(documentURI: String) -> any LanguageToolingSession { MarkdownSession(uri: documentURI) }

    /// Recovery terminal names may be categories in other languages. Only
    /// literal empty-cell separators from this provider are directly editable.
    public static func recoveryReplacement(for action: LanguageProviderRecoveryAction) -> String? {
        guard case .insert(let text, _) = action else { return nil }
        if ["---\n", "\n---\n", "---\r\n", "\r\n---\r\n"].contains(text) { return text }
        return text.contains("|") && text.allSatisfy({ $0 == " " || $0 == "|" }) ? text : nil
    }
}
private actor MarkdownSession: LanguageToolingSession {
    let uri: String
    var source: String?
    var revision: SourceRevision?
    var tables: MarkdownTableRecoverySession?
    var references = MarkdownReferenceIndex()
    init(uri: String) { self.uri = uri }

    func analyze(_ snapshot: SourceSnapshot, change: SourceChange?) async throws -> LanguageProviderAnalysis {
        if let change, change.after != snapshot { throw LanguageProviderError.inconsistentChange }
        let edit = change?.before.revision == revision && change?.replacements.count == 1 ? change?.replacements.first : nil
        if let edit, var session = tables {
            try session.apply(.init(range: edit.range.lowerBound..<edit.range.upperBound, replacement: edit.replacement))
            tables = session.source.utf8.elementsEqual(snapshot.text.utf8) ? session : try MarkdownTableRecoverySession(source: snapshot.text)
        } else { tables = try MarkdownTableRecoverySession(source: snapshot.text) }
        var diagnostics: [LanguageProviderDiagnostic] = []
        var repairs: [LanguageProviderRecoveryEdit] = []
        var tokens: [LanguageProviderToken] = []
        if let header = MarkdownFrontMatter.parse(in: snapshot.text) {
            for marker in [header.opening, header.closing].compactMap({ $0 }) {
                tokens.append(.init(range: .init(marker.lowerBound, marker.upperBound), classification: "operator"))
            }
            if header.closing == nil {
                let offset = header.range.upperBound
                let id = "markdown.front-matter.closer"
                diagnostics.append(.init(id: id, severity: .warning, message: "Close the YAML front-matter header",
                    range: .init(location: offset, length: 0), expected: ["---"]))
                repairs.append(.init(action: .insert(terminal: header.closingInsertion, atUTF16Offset: offset), diagnosticID: id))
            }
        }
        for fix in tables?.suggestions ?? [] {
            let id = "markdown.table.cells.\(fix.rowRange.lowerBound)"
            diagnostics.append(.init(id: id, severity: .information,
                message: "Table row has \(fix.expectedCells - fix.missingCells) of \(fix.expectedCells) explicit cells",
                range: .init(location: fix.rowRange.lowerBound, length: fix.rowRange.count)))
            repairs.append(.init(action: .insert(terminal: fix.insertion, atUTF16Offset: fix.insertionOffset),
                                 expected: ["\(fix.expectedCells) cells"], diagnosticID: id))
        }
        references.update(source: snapshot.text)
        for range in references.declarationRanges {
            tokens.append(.init(range: .init(range.lowerBound, range.upperBound), classification: "variable", modifiers: ["declaration"]))
        }
        for range in references.referenceRanges {
            tokens.append(.init(range: .init(range.lowerBound, range.upperBound), classification: "variable"))
        }
        for issue in references.issues {
            let duplicate = issue.kind == .duplicate
            diagnostics.append(.init(id: "markdown.binding.\(duplicate ? "duplicate" : "unresolved").\(issue.range.lowerBound)",
                severity: duplicate ? .information : .warning,
                message: duplicate ? "Duplicate reference definition ‘\(issue.label)’; the first definition is used"
                    : "Unresolved reference ‘\(issue.label)’",
                range: .init(location: issue.range.lowerBound, length: issue.range.count)))
        }
        source = snapshot.text; revision = snapshot.revision
        return .init(languageID: "markdown", revision: snapshot.revision, tokens: tokens, diagnostics: diagnostics, recoveryEdits: repairs)
    }
    func completions(at position: ToolingPosition) async throws -> [ToolingCompletionItem] {
        let (source, map, offset) = try context(position)
        guard let range = references.completionRange(at: offset, source: source) else { return [] }
        let text = source as NSString
        let prefix = text.substring(with: NSRange(location: range.lowerBound, length: offset - range.lowerBound))
        return references.declarationRanges.compactMap { key in
            let label = text.substring(with: NSRange(location: key.lowerBound, length: key.count))
            guard label.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
            return .init(label: label, kind: .constant, detail: "Markdown reference label", insertText: label,
                         replacementRange: map.toolingRange(.init(range.lowerBound, range.upperBound)))
        }
    }
    func hover(at position: ToolingPosition) async throws -> ToolingHover? {
        let (source, map, offset) = try context(position)
        guard let target = references.prepareRename(atUTF16Offset: offset, source: source) else { return nil }
        return .init(contents: "Markdown reference: \(target.name)\n\(references.destination(atUTF16Offset: offset) ?? "")",
                     range: map.toolingRange(.init(target.range.lowerBound, target.range.upperBound)))
    }
    func definition(at position: ToolingPosition) async throws -> ToolingLocation? {
        guard let source else { throw LanguageToolingError.documentNotAnalyzed }
        let map = SourceLineMap(source)
        guard let offset = map.offset(of: position), let target = references.definition(atUTF16Offset: offset) else { return nil }
        return .init(uri: uri, range: map.toolingRange(.init(location: target.lowerBound, length: target.count)))
    }
    func references(at position: ToolingPosition) async throws -> [ToolingLocation] {
        try await references(at: position, includeDeclaration: true)
    }
    func references(at position: ToolingPosition, includeDeclaration: Bool) async throws -> [ToolingLocation] {
        let (_, map, offset) = try context(position)
        return references.references(atUTF16Offset: offset, includeDeclaration: includeDeclaration).map {
            .init(uri: uri, range: map.toolingRange(.init(location: $0.lowerBound, length: $0.count)))
        }
    }
    func prepareRename(at position: ToolingPosition) async throws -> ToolingRenameTarget? {
        let (source, map, offset) = try context(position)
        guard let target = references.prepareRename(atUTF16Offset: offset, source: source) else { return nil }
        return .init(range: map.toolingRange(.init(location: target.range.lowerBound, length: target.range.count)),
                     placeholder: target.name)
    }
    func rename(at position: ToolingPosition, to newName: String) async throws -> [ToolingTextEdit] {
        let (source, _, offset) = try context(position)
        do {
            return try references.rename(atUTF16Offset: offset, source: source, to: newName).map {
                .init(range: .init(location: $0.range.lowerBound, length: $0.range.count), replacement: $0.replacement)
            }
        } catch let error as MarkdownReferenceIndex.RenameError { throw ToolingRenameError(error.description) }
    }
    private func context(_ position: ToolingPosition) throws -> (String, SourceLineMap, Int) {
        guard let source else { throw LanguageToolingError.documentNotAnalyzed }
        let map = SourceLineMap(source)
        guard let offset = map.offset(of: position) else { throw LanguageToolingError.invalidPosition(position) }
        return (source, map, offset)
    }

}
