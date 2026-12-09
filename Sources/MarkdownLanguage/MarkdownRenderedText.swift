import RenderedTextCore
import Foundation

/// A Markdown document that supports incremental projection updates.
///
/// Restarts at a known top-level block and converges when the CommonMark
/// parser recognizes an unchanged following block at its relocated boundary.
public struct MarkdownRenderedText: Sendable {
    public private(set) var document: RenderedDocument
    public private(set) var lastInvalidatedBlockIDs: Set<BlockID>
    public private(set) var lastRenderedBlockIDs: Set<BlockID>
    public private(set) var lastReusedBlockIDs: Set<BlockID>
    /// UTF-16 source submitted to the syntax parser on the last update.
    public private(set) var lastParsedRange: Range<Int> = 0..<0
    public let renderer: MarkdownRenderer

    public init(source: String,
                renderer: MarkdownRenderer = MarkdownRenderer()) throws {
        self.renderer = renderer
        self.document = try renderer.render(source)
        self.lastParsedRange = 0..<document.sourceLength
        self.lastInvalidatedBlockIDs = []
        self.lastRenderedBlockIDs = []
        self.lastReusedBlockIDs = []
    }

    /// Applies an edit and returns the old block IDs that the edit could affect.
    @discardableResult
    public mutating func apply(_ edit: SourceEdit) throws -> Set<BlockID> {
        let oldSource = document.source as NSString
        guard edit.range.lowerBound >= 0,
              edit.range.lowerBound <= edit.range.upperBound,
              edit.range.upperBound <= oldSource.length else {
            throw RenderedDocumentError.invalidEditRange
        }

        let invalidated = document.invalidatedBlockIDs(for: edit)
        let newSource = oldSource.replacingCharacters(
            in: NSRange(location: edit.range.lowerBound, length: edit.range.count),
            with: edit.replacement)
        let old = document.blocks
        let newText = newSource as NSString
        let delta = newText.length - oldSource.length

        // Reference definitions affect links anywhere in the document. A full
        // semantic pass also catches removal of the last definition.
        let global = oldSource.range(of: "]:").location != NSNotFound
            || newText.range(of: "]:").location != NSNotFound
        func checkpoint(_ index: Int) -> Bool {
            let block = old[index]
            let start = block.sourceRange.lowerBound
            guard start >= 2, oldSource.character(at: start - 1) == 10,
                  oldSource.character(at: start - 2) == 10 else { return false }
            // These units have no inherited container or indentation state.
            return block.kind == .paragraph || block.kind == .heading || block.kind == .codeBlock
        }
        var candidates: [RenderedBlock]
        let parsedRange: Range<Int>
        // Preserve the cached container if both paragraph boundaries survive.
        // Restrict this path to unindented single lines with neutral neighbors.
        let direct = global ? nil : old.firstIndex { block in
            let r = block.sourceRange
            return block.kind == .paragraph && r.lowerBound <= edit.range.lowerBound
                && r.upperBound >= edit.range.upperBound
                && (r.lowerBound == 0 || (r.lowerBound >= 2 && oldSource.substring(
                    with: NSRange(location: r.lowerBound - 2, length: 2)) == "\n\n"))
                && (r.upperBound == oldSource.length || (r.upperBound + 2 <= oldSource.length
                    && oldSource.substring(with: NSRange(location: r.upperBound, length: 2)) == "\n\n"))
        }
        if let i = direct, let block = MarkdownInlineParagraph.parse(newText.substring(with: NSRange(
            location: old[i].sourceRange.lowerBound, length: old[i].sourceRange.count + delta)),
            at: old[i].sourceRange.lowerBound) {
            parsedRange = block.sourceRange
            candidates = Array(old.prefix(i)) + [block] + old.dropFirst(i + 1).map { $0.moving(by: delta) }
        } else {
            let first = global ? 0 : old.indices.last {
                old[$0].sourceRange.upperBound < edit.range.lowerBound && checkpoint($0)
            } ?? 0
            let start = old.isEmpty ? 0 : old[first].sourceRange.lowerBound
            var boundary = global ? nil : old.indices.first {
                old[$0].sourceRange.lowerBound > edit.range.upperBound + 1
                    && checkpoint($0) && old[$0].kind != .codeBlock
            }
            var finish = boundary.map { min(newText.length, old[$0].sourceRange.upperBound + delta + 1) }
                ?? newText.length
            func parse(to end: Int) -> MarkdownRenderTree {
                MarkdownRenderTree(source: newText.substring(with: NSRange(location: start, length: end - start)), recognizesFrontMatter: start == 0)
            }
            var tree = parse(to: finish)
            if let i = boundary {
                let anchor = old[i]
                let matched = tree.descriptors.contains {
                    $0.kind == anchor.kind && $0.contentHash == anchor.id.contentHash
                        && $0.sourceRange.lowerBound + start == anchor.sourceRange.lowerBound + delta
                        && $0.sourceRange.upperBound + start == anchor.sourceRange.upperBound + delta
                }
                if !matched {
                    // A newly opened fence, list, or HTML container crossed the
                    // former boundary. Continue parsing through the affected tail.
                    boundary = nil
                    if finish != newText.length { finish = newText.length; tree = parse(to: finish) }
                }
            }
            let stop = boundary.map { old[$0].sourceRange.lowerBound + delta } ?? newText.length
            candidates = Array(old.prefix(first))
            for descriptor in tree.descriptors where descriptor.sourceRange.lowerBound + start < stop {
                candidates.append(renderer.render(descriptor, in: tree).moving(by: start))
            }
            if let boundary {
                candidates.append(contentsOf: old[boundary...].map { $0.moving(by: delta) })
            }

            parsedRange = start..<finish
        }

        // Normalize duplicate ordinals across the splice. A link can keep its
        // spelling and acquire a new destination, so compare its rendered runs.
        let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        var counts: [BlockID: Int] = [:]
        var rendered: Set<BlockID> = [], reused: Set<BlockID> = []
        let blocks = candidates.map { candidate -> RenderedBlock in
            let key = BlockID(kind: candidate.kind, contentHash: candidate.id.contentHash, occurrence: 0)
            let id = BlockID(kind: key.kind, contentHash: key.contentHash, occurrence: counts[key, default: 0])
            counts[key, default: 0] += 1
            let block = candidate.moving(by: 0, id: id)
            if let prior = oldByID[id],
               prior.moving(by: block.sourceRange.lowerBound - prior.sourceRange.lowerBound) == block {
                reused.insert(id)
            } else { rendered.insert(id) }
            return block
        }
        document = try RenderedDocument(source: newSource, blocks: blocks)
        lastParsedRange = parsedRange
        lastInvalidatedBlockIDs = invalidated
        lastRenderedBlockIDs = rendered
        lastReusedBlockIDs = reused
        return invalidated
    }

    /// Convenience for a replacement expressed as a UTF-16 range.
    @discardableResult
    public mutating func replaceText(in range: Range<Int>,
                                     with replacement: String) throws -> Set<BlockID> {
        try apply(SourceEdit(range: range, replacement: replacement))
    }
}

private extension RenderedBlock {
    func moving(by delta: Int, id newID: BlockID? = nil) -> Self {
        let id = newID ?? self.id
        if delta == 0 && id == self.id { return self }
        func moved(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound + delta)..<(range.upperBound + delta)
        }
        return .init(id: id, kind: kind, sourceRange: moved(sourceRange),
                     runs: delta == 0 ? runs : runs.map {
            .init(sourceRange: moved($0.sourceRange), displayText: $0.displayText,
                  role: $0.role, attributes: $0.attributes)
        })
    }
}
