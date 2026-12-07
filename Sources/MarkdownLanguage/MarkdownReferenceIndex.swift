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
    }
    private var references: [Reference] = []
    public private(set) var issues: [Issue] = []
    public init() {}

    /// A semantic rebuild is intentional: definition edits can change links
    /// anywhere, including forward references. No native semantic reuse is
    /// claimed. All exported locations are UTF-16 in this source snapshot.
    public mutating func update(source: String) {
        references = []
        issues = []
        let tree = Document(parsing: source)
        let index = SourceOffsetIndex(source)
        let text = source as NSString
        var protected: [Range<Int>] = []
        var visible: [Range<Int>] = []
        var resolved: [Range<Int>: String] = [:]
        var pending: [any Markup] = [tree]
        while let node = pending.popLast() {
            if let range = index.range(for: node.range) {
                if node is CodeBlock || node is InlineCode || node is HTMLBlock || node is InlineHTML {
                    protected.append(range)
                    continue
                }
                if node.childCount == 0 || node is Link || node is Image { visible.append(range) }
                if let link = node as? Link, let destination = link.destination { resolved[range] = destination }
                if let image = node as? Image, let destination = image.source { resolved[range] = destination }
            }
            pending.append(contentsOf: node.children)
        }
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
        let definitionPattern = try! NSRegularExpression(pattern: #"(?m)^ {0,3}\[([^\[\]\r\n]+)\]:[^\r\n]+"#)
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
            definitionRanges.append(match.range.location..<NSMaxRange(match.range))
            if definitions[name] == nil {
                definitions[name] = .init(range: keyRange, destination: destination)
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
            references.append(.init(range: range, target: target))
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
            references.append(.init(range: range, target: definition.range))
        }
        issues.sort { $0.range.lowerBound < $1.range.lowerBound }
    }

    public func definition(atUTF16Offset offset: Int) -> Range<Int>? {
        references.first { $0.range.contains(offset) }?.target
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
