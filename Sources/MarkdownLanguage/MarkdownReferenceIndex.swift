import Foundation
import Markdown

/// Single-document, literal reference-label bindings. CommonMark does not expose
/// stripped definitions in its public AST, so source candidates are validated
/// with that same parser. Resolved link/image nodes remain the authority for
/// navigation; source-shaped text alone must not invent a binding.
public struct MarkdownReferenceIndex: Sendable {
    public struct Issue: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case unresolved, duplicate }
        public let kind: Kind
        public let label: String
        public let range: Range<Int>
    }
    private struct Definition: Sendable {
        let range: Range<Int>
        let destination: String
    }
    private struct Reference: Sendable {
        let range: Range<Int>
        let target: Range<Int>?
        let keyRange: Range<Int>
        // Explicit labels replace their contents; collapsed/shortcut forms add
        // an explicit key so the visible caption does not change during rename.
        let editRange: Range<Int>
        let appendBrackets: Bool
    }
    private var definitionsByName: [String: [Range<Int>]] = [:]
    private var references: [Reference] = []
    private var destinations: [Range<Int>: String] = [:]
    public private(set) var issues: [Issue] = []
    private var protectedRanges: [Range<Int>] = []
    /// Validated definition/use ranges, shared by completion and semantic color.
    /// No LSP adapter rescans Markdown or invents reference bindings.
    public var declarationRanges: [Range<Int>] {
        definitionsByName.values.compactMap { $0.first }.sorted { $0.lowerBound < $1.lowerBound }
    }
    public var referenceRanges: [Range<Int>] {
        references.filter { $0.target != nil }.map(\.keyRange).sorted { $0.lowerBound < $1.lowerBound }
    }
    public func completionRange(at offset: Int, source: String) -> Range<Int>? {
        let text = source as NSString
        guard offset >= 0, offset <= text.length,
              !protectedRanges.contains(where: { $0.contains(offset) }) else { return nil }
        var start = offset
        while start > 0 {
            let unit = text.character(at: start - 1)
            if unit == 10 || unit == 13 || unit == 93 { return nil }
            if unit == 91 { break }
            start -= 1
        }
        guard start > 0, text.character(at: start - 1) == 91,
              !escaped(at: start - 1, in: text) else { return nil }
        var end = offset
        while end < text.length, ![10, 13, 91, 93].contains(text.character(at: end)) { end += 1 }
        return start..<end
    }
    public init() {}

    /// A semantic rebuild is intentional: definition edits can change links
    /// anywhere, including forward references. No native semantic reuse is
    /// claimed. All exported locations are UTF-16 in this source snapshot.
    public mutating func update(source: String) {
        references = []
        destinations = [:]
        definitionsByName = [:]
        issues = []
        let frontMatter = MarkdownFrontMatter.parse(in: source)
        let tree = Document(parsing: frontMatter?.masking(in: source) ?? source)
        let index = SourceOffsetIndex(source)
        let text = source as NSString
        var protected: [Range<Int>] = frontMatter.map { [$0.range] } ?? []
        var visible: [Range<Int>] = []
        var resolved: [Range<Int>: String] = [:]
        let definitionPattern = try! NSRegularExpression(pattern: #"(?m)^ {0,3}\[([^\[\]\r\n]+)\]:[^\r\n]+"#)
        var pending: [(any Markup, Int)] = [(tree, 0)]
        while let (node, shift) = pending.popLast() {
            let located = node.range.map { range in
                let lower = SourceLocation(line: range.lowerBound.line + shift, column: range.lowerBound.column, source: nil)
                let upper = SourceLocation(line: range.upperBound.line + shift, column: range.upperBound.column, source: nil)
                return lower..<upper
            }
            if let range = index.range(for: located) {
                if node is CodeBlock || node is InlineCode || node is HTMLBlock || node is InlineHTML {
                    protected.append(range)
                    continue
                }
                if node.childCount == 0 || node is Link || node is Image { visible.append(range) }
                if let link = node as? Link, let destination = link.destination { resolved[range] = destination }
                if let image = node as? Image, let destination = image.source { resolved[range] = destination }
            }
            // cmark keeps a paragraph's original block range after stripping
            // leading definitions, but reports its inline children relative to
            // the stripped text. Count those grammar-validated source lines;
            // never search for a rendered caption to reconstruct a key range.
            var childShift = shift
            if node is Paragraph, let range = index.range(for: located) {
                var cursor = range.lowerBound
                while cursor < range.upperBound {
                    let line = text.lineRange(for: NSRange(location: cursor, length: 0))
                    let value = text.substring(with: line)
                    guard definitionPattern.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)) != nil,
                          Document(parsing: value).childCount == 0 else { break }
                    childShift += 1
                    cursor = NSMaxRange(line)
                }
            }
            pending.append(contentsOf: node.children.map { ($0, childShift) })
        }
        protectedRanges = protected
        let protectedIndex = ReferenceSourceRegions(protected)
        let visibleIndex = ReferenceSourceRegions(visible)
        let resolvedIndex = ReferenceSourceRegions(Array(resolved.keys))
        func label(_ range: NSRange) -> String? {
            let value = text.substring(with: range)
            // Escaped/entity labels and footnote syntax require separate source
            // normalization/grammar support. Leave these to the renderer.
            guard !value.contains(where: { "\\&^".contains($0) }), value.count <= 999 else { return nil }
            let normalized = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            return normalized.isEmpty ? nil : normalized
        }
        var definitions: [String: Definition] = [:]
        var definitionRanges: [Range<Int>] = []
        // Restrict this first increment to complete, single-line definitions.
        // A visible AST leaf at the key means it was literal source, not a
        // definition removed by CommonMark's reference-resolution pass.
        for match in definitionPattern.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            let key = match.range(at: 1)
            let keyRange = key.location..<NSMaxRange(key)
            guard let name = label(key), !protectedIndex.overlaps(keyRange), !visibleIndex.overlaps(keyRange) else { continue }
            let original = text.substring(with: match.range)
            let rawLabel = text.substring(with: key)
            let probe = Document(parsing: original + "\n\n[probe][" + rawLabel + "]")
            var candidates: [any Markup] = Array(probe.children)
            var destination: String?
            while let item = candidates.popLast() {
                if let link = item as? Link { destination = link.destination; break }
                candidates.append(contentsOf: item.children)
            }
            guard let destination else { continue }
            definitionsByName[name, default: []].append(keyRange)
            definitionRanges.append(match.range.location..<NSMaxRange(match.range))
            if definitions[name] == nil {
                definitions[name] = .init(range: keyRange, destination: destination)
                destinations[keyRange] = destination
            } else {
                issues.append(.init(kind: .duplicate, label: rawLabel, range: keyRange))
            }
        }
        let definitionIndex = ReferenceSourceRegions(definitionRanges)
        let explicit = try! NSRegularExpression(pattern: #"!?\[([^\[\]\r\n]*)\]\[([^\[\]\r\n]*)\]"#)
        var explicitRanges: [Range<Int>] = []
        for match in explicit.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            let range = match.range.location..<NSMaxRange(match.range)
            guard !protectedIndex.overlaps(range), !definitionIndex.overlaps(range), !escaped(at: range.lowerBound, in: text) else { continue }
            if resolved[range] == nil && resolvedIndex.overlaps(range) { continue }
            let key = match.range(at: 2).length == 0 ? match.range(at: 1) : match.range(at: 2)
            guard let name = label(key) else { continue }
            explicitRanges.append(range)
            let target = definitions[name].flatMap { definition -> Range<Int>? in
                // The original AST must agree, including when an unsupported
                // earlier definition is the actual first binding.
                resolved[range] == definition.destination ? definition.range : nil
            }
            let explicitKey = match.range(at: 2)
            references.append(.init(range: range, target: target,
                keyRange: key.location..<NSMaxRange(key),
                editRange: explicitKey.location..<NSMaxRange(explicitKey), appendBrackets: false))
            if resolved[range] == nil {
                issues.append(.init(kind: .unresolved, label: text.substring(with: key),
                                    range: key.location..<NSMaxRange(key)))
            }
        }
        // Shortcut labels are ordinary bracketed prose when unresolved. Only
        // actual parsed links/images are eligible; never warn on plain [text].
        let shortcut = try! NSRegularExpression(pattern: #"^!?\[([^\[\]\r\n]+)\]$"#)
        let explicitIndex = ReferenceSourceRegions(explicitRanges)
        for (range, destination) in resolved where !explicitIndex.overlaps(range) {
            let value = text.substring(with: NSRange(location: range.lowerBound, length: range.count))
            guard let match = shortcut.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)) else { continue }
            let local = match.range(at: 1)
            let key = NSRange(location: range.lowerBound + local.location, length: local.length)
            guard let name = label(key), let definition = definitions[name], definition.destination == destination else { continue }
            references.append(.init(range: range, target: definition.range,
                keyRange: key.location..<NSMaxRange(key), editRange: range.upperBound..<range.upperBound,
                appendBrackets: true))
        }
        issues.sort { $0.range.lowerBound < $1.range.lowerBound }
    }

    public func destination(atUTF16Offset offset: Int) -> String? {
        declaration(at: offset).flatMap { destinations[$0] }
    }
    public func definition(atUTF16Offset offset: Int) -> Range<Int>? {
        references.first { $0.range.contains(offset) }?.target
    }

    /// Includes definitions when queried on their key; unresolved prose has no
    /// binding and therefore no reference or rename results.
    private func declaration(at offset: Int) -> Range<Int>? {
        if let reference = references.first(where: { $0.range.contains(offset) }) { return reference.target }
        return definitionsByName.values.flatMap { $0 }.first { $0.contains(offset) }
    }

    public func references(atUTF16Offset offset: Int, includeDeclaration: Bool = true) -> [Range<Int>] {
        guard let target = declaration(at: offset) else { return [] }
        var ranges = references.filter { $0.target == target }.map(\.keyRange)
        if includeDeclaration { ranges.append(target) }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    public func prepareRename(atUTF16Offset offset: Int, source: String) -> (range: Range<Int>, name: String)? {
        guard let target = declaration(at: offset),
              let name = definitionsByName.first(where: { $0.value.contains(target) }), name.value.count == 1 else { return nil }
        let range = references.first { $0.range.contains(offset) && $0.target == target }?.keyRange ?? target
        return (range, (source as NSString).substring(with: NSRange(location: target.lowerBound, length: target.count)))
    }

    public struct RenameEdit: Sendable {
        public let range: Range<Int>
        public let replacement: String
    }
    public struct RenameError: Error, Sendable, CustomStringConvertible {
        public let description: String
    }

    /// Only supported literal labels are renamed. Captions and code examples
    /// remain unchanged; duplicates and newly captured unresolved links reject
    /// the whole operation rather than returning a partial edit list.
    public func rename(atUTF16Offset offset: Int, source: String, to newName: String) throws -> [RenameEdit] {
        guard let target = declaration(at: offset),
              let binding = definitionsByName.first(where: { $0.value.contains(target) }), binding.value.count == 1 else {
            throw RenameError(description: "No unambiguous Markdown reference label at this position")
        }
        guard !newName.isEmpty, newName.count <= 999,
              newName == newName.trimmingCharacters(in: .whitespacesAndNewlines),
              newName.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || " _:.+-".contains($0)) }) else {
            throw RenameError(description: "Use a literal label containing letters, digits, spaces or _:.+-")
        }
        let normalized = newName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        if normalized != binding.key {
            guard definitionsByName[normalized] == nil else { throw RenameError(description: "A Markdown definition already uses that label") }
            let wouldCapture = issues.contains { issue in
                issue.kind == .unresolved && issue.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")) == normalized
            }
            guard !wouldCapture else { throw RenameError(description: "The new label would capture an unresolved reference") }
        }
        var edits = [RenameEdit(range: target, replacement: newName)]
        for reference in references where reference.target == target {
            edits.append(.init(range: reference.editRange,
                               replacement: reference.appendBrackets ? "[" + newName + "]" : newName))
        }
        edits.sort { $0.range.lowerBound < $1.range.lowerBound }
        var candidate = source as NSString
        for edit in edits.reversed() {
            candidate = candidate.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count),
                                                       with: edit.replacement) as NSString
        }
        var verified = MarkdownReferenceIndex()
        verified.update(source: candidate as String)
        // A formerly plain [new-label] can become a shortcut link without ever
        // having an unresolved diagnostic. Reparse to guard that capture too.
        guard verified.references.count == references.count else {
            throw RenameError(description: "The new label would change unrelated Markdown links")
        }
        func relocated(_ offset: Int) -> Int {
            offset + edits.filter { $0.range.upperBound <= offset }.reduce(0) {
                $0 + $1.replacement.utf16.count - $1.range.count
            }
        }
        let byStart = Dictionary(uniqueKeysWithValues: verified.references.map { ($0.range.lowerBound, $0) })
        for reference in references {
            guard let after = byStart[relocated(reference.range.lowerBound)],
                  after.target?.lowerBound == reference.target.map({ relocated($0.lowerBound) }) else {
                throw RenameError(description: "The new label would change a Markdown binding")
            }
        }
        return edits
    }

    private func escaped(at offset: Int, in source: NSString) -> Bool {
        var index = offset
        while index > 0, source.character(at: index - 1) == 92 { index -= 1 }
        return (offset - index) % 2 == 1
    }
}

/// Merge AST ranges once, then query them logarithmically. A document with many
/// links/inline-code spans must not scan every protected range for each label.
private struct ReferenceSourceRegions {
    let ranges: [Range<Int>]
    init(_ input: [Range<Int>]) {
        var merged: [Range<Int>] = []
        for range in input.sorted(by: { $0.lowerBound < $1.lowerBound }) where !range.isEmpty {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges = merged
    }
    func overlaps(_ range: Range<Int>) -> Bool {
        var lower = 0, upper = ranges.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if ranges[middle].upperBound <= range.lowerBound { lower = middle + 1 }
            else { upper = middle }
        }
        return lower < ranges.count && ranges[lower].lowerBound < range.upperBound
    }
}
