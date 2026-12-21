/// A port of jsdiff's `diffWordsWithSpace` (`diff` 9.0.0, the version
/// `@pierre/diffs` 1.5.1 uses in the pinned web): the tokenizer of
/// `libesm/diff/word.js` (`WordsWithSpaceDiff`) and the Myers diff of
/// `libesm/diff/base.js`, tie-breaks included. Text is UTF-16 code units, as
/// in JavaScript, so lengths and offsets match the web's.
enum WordDiff {
    struct Change: Hashable, Sendable {
        enum Kind: Hashable, Sendable { case common, added, removed }

        var kind: Kind
        /// The number of tokens.
        var count: Int
        /// The change's text: a range of the new text for common and added
        /// changes, of the old text for removed ones.
        var range: Range<Int>
    }

    /// `diffWordsWithSpace(old, new)`. Throws `CancellationError` when the
    /// current task is cancelled.
    static func diff(old: [UInt16], new: [UInt16]) throws -> [Change] {
        let oldTokens = tokens(old)
        let newTokens = tokens(new)
        var ids: [ArraySlice<UInt16>: Int] = [:]
        func id(_ token: Range<Int>, in text: [UInt16]) -> Int {
            let slice = text[token]
            if let id = ids[slice] { return id }
            ids[slice] = ids.count
            return ids.count - 1
        }
        let oldIDs = oldTokens.map { id($0, in: old) }
        let newIDs = newTokens.map { id($0, in: new) }
        var components = MyersDiff(old: oldIDs, new: newIDs)
        let list = try components.run()
        var changes: [Change] = []
        changes.reserveCapacity(list.count)
        var oldPos = 0
        var newPos = 0
        func span(_ tokens: [Range<Int>], _ start: Int, _ count: Int) -> Range<Int> {
            guard count > 0 else { return 0..<0 }
            return tokens[start].lowerBound..<tokens[start + count - 1].upperBound
        }
        for component in list {
            if component.removed {
                changes.append(Change(kind: .removed, count: component.count, range: span(oldTokens, oldPos, component.count)))
                oldPos += component.count
            } else {
                changes.append(Change(kind: component.added ? .added : .common, count: component.count, range: span(newTokens, newPos, component.count)))
                newPos += component.count
                if !component.added { oldPos += component.count }
            }
        }
        return changes
    }

    /// The tokens of `(\r?\n)|[extendedWordChars]+|[^\S\n\r]+|[^extendedWordChars]`
    /// with the `u` flag, as ranges. Every scalar matches one alternative, so
    /// the tokens cover the text.
    static func tokens(_ text: [UInt16]) -> [Range<Int>] {
        var tokens: [Range<Int>] = []
        var index = 0
        func scalar(at position: Int) -> (value: UInt32, width: Int) {
            let unit = text[position]
            if UTF16.isLeadSurrogate(unit), position + 1 < text.count, UTF16.isTrailSurrogate(text[position + 1]) {
                let value = 0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(text[position + 1]) - 0xDC00)
                return (value, 2)
            }
            return (UInt32(unit), 1)
        }
        while index < text.count {
            let start = index
            let (first, width) = scalar(at: index)
            index += width
            if first == 0x0D, index < text.count, text[index] == 0x0A {
                index += 1
            } else if first == 0x0A {
                // A newline on its own.
            } else if isWordCharacter(first) {
                while index < text.count {
                    let (next, nextWidth) = scalar(at: index)
                    guard isWordCharacter(next) else { break }
                    index += nextWidth
                }
            } else if isSpace(first), first != 0x0D {
                while index < text.count {
                    let (next, nextWidth) = scalar(at: index)
                    guard isSpace(next), next != 0x0A, next != 0x0D else { break }
                    index += nextWidth
                }
            }
            tokens.append(start..<index)
        }
        return tokens
    }

    /// `extendedWordChars`: `a-zA-Z0-9_` and the Latin letters jsdiff lists.
    static func isWordCharacter(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x30...0x39, 0x41...0x5A, 0x5F, 0x61...0x7A, 0xAD, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2C6,
             0x2C8...0x2D7, 0x2DE...0x2FF, 0x1E00...0x1EFF:
            true
        default:
            false
        }
    }

    /// JavaScript's `\s`: WhiteSpace and LineTerminator of ECMA-262.
    static func isSpace(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
            true
        default:
            false
        }
    }
}

/// `Diff.diffWithOptionsObj` of `base.js` without options or callback, over
/// token IDs.
private struct MyersDiff {
    struct Component {
        var count: Int
        var added: Bool
        var removed: Bool
        var previous: Int
    }

    struct Path {
        var oldPos: Int
        var lastComponent: Int
    }

    let old: [Int]
    let new: [Int]
    /// Components form linked lists shared between paths, as jsdiff's do;
    /// `previous` and `lastComponent` index this array, -1 for none.
    var components: [Component] = []

    init(old: [Int], new: [Int]) {
        self.old = old
        self.new = new
    }

    mutating func run() throws -> [Component] {
        let newLen = new.count
        let oldLen = old.count
        let maxEditLength = newLen + oldLen
        let offset = maxEditLength + 1
        var bestPath = [Path?](repeating: nil, count: 2 * maxEditLength + 3)
        var seed = Path(oldPos: -1, lastComponent: -1)
        var newPos = extractCommon(&seed, diagonal: 0)
        bestPath[offset] = seed
        if seed.oldPos + 1 >= oldLen, newPos + 1 >= newLen {
            return values(seed.lastComponent)
        }
        var minDiagonal = Int.min
        var maxDiagonal = Int.max
        var editLength = 1
        while editLength <= maxEditLength {
            try Task.checkCancellation()
            var diagonal = max(minDiagonal, -editLength)
            while diagonal <= min(maxDiagonal, editLength) {
                defer { diagonal += 2 }
                let removePath = bestPath[offset + diagonal - 1]
                let addPath = bestPath[offset + diagonal + 1]
                if removePath != nil { bestPath[offset + diagonal - 1] = nil }
                var canAdd = false
                if let addPath {
                    let addPathNewPos = addPath.oldPos - diagonal
                    canAdd = 0 <= addPathNewPos && addPathNewPos < newLen
                }
                let canRemove = removePath.map { $0.oldPos + 1 < oldLen } ?? false
                if !canAdd, !canRemove {
                    bestPath[offset + diagonal] = nil
                    continue
                }
                var basePath: Path
                if let addPath, !canRemove || (canAdd && removePath!.oldPos < addPath.oldPos) {
                    basePath = addToPath(addPath, added: true, removed: false, oldPosInc: 0)
                } else {
                    basePath = addToPath(removePath!, added: false, removed: true, oldPosInc: 1)
                }
                newPos = extractCommon(&basePath, diagonal: diagonal)
                if basePath.oldPos + 1 >= oldLen, newPos + 1 >= newLen {
                    return values(basePath.lastComponent)
                }
                bestPath[offset + diagonal] = basePath
                if basePath.oldPos + 1 >= oldLen { maxDiagonal = min(maxDiagonal, diagonal - 1) }
                if newPos + 1 >= newLen { minDiagonal = max(minDiagonal, diagonal + 1) }
            }
            editLength += 1
        }
        // jsdiff returns undefined here; maxEditLength is the full length, so
        // the loop always finds the end first.
        return []
    }

    private mutating func addToPath(_ path: Path, added: Bool, removed: Bool, oldPosInc: Int) -> Path {
        if path.lastComponent >= 0 {
            let last = components[path.lastComponent]
            if last.added == added, last.removed == removed {
                components.append(Component(count: last.count + 1, added: added, removed: removed, previous: last.previous))
                return Path(oldPos: path.oldPos + oldPosInc, lastComponent: components.count - 1)
            }
        }
        components.append(Component(count: 1, added: added, removed: removed, previous: path.lastComponent))
        return Path(oldPos: path.oldPos + oldPosInc, lastComponent: components.count - 1)
    }

    private mutating func extractCommon(_ basePath: inout Path, diagonal: Int) -> Int {
        var oldPos = basePath.oldPos
        var newPos = oldPos - diagonal
        var commonCount = 0
        while newPos + 1 < new.count, oldPos + 1 < old.count, old[oldPos + 1] == new[newPos + 1] {
            newPos += 1
            oldPos += 1
            commonCount += 1
        }
        if commonCount > 0 {
            components.append(Component(count: commonCount, added: false, removed: false, previous: basePath.lastComponent))
            basePath.lastComponent = components.count - 1
        }
        basePath.oldPos = oldPos
        return newPos
    }

    /// `buildValues` without the values: the components in order.
    private func values(_ last: Int) -> [Component] {
        var list: [Component] = []
        var index = last
        while index >= 0 {
            list.append(components[index])
            index = components[index].previous
        }
        return list.reversed()
    }
}

/// The emphasized ranges of a changed line pair, in UTF-16 offsets.
struct LineEmphasis: Hashable, Sendable {
    var deletion: [Range<Int>]
    var addition: [Range<Int>]

    /// `maxLineDiffLength`, `@pierre/diffs` `DiffHunksRenderer.js`.
    static let maxLineLength = 1000

    /// `computeLineDiffDecorations` for the default `"word-alt"` line diff
    /// (`utils/renderDiffWithHighlighter.js`): nil when either line is over
    /// 1000 UTF-16 units. Neighboring changes join into one span, and so
    /// does a single unit of unchanged text after a change, except that the
    /// diff's last change never joins (`pushOrJoinSpan`,
    /// `utils/parseDiffDecorations.js`).
    static func compute(deletion: [UInt16], addition: [UInt16]) throws -> LineEmphasis? {
        guard deletion.count <= maxLineLength, addition.count <= maxLineLength else { return nil }
        let changes = try WordDiff.diff(old: deletion, new: addition)
        var deletionSpans: [(emphasized: Bool, length: Int)] = []
        var additionSpans: [(emphasized: Bool, length: Int)] = []
        func push(_ spans: inout [(emphasized: Bool, length: Int)], emphasized: Bool, length: Int, isLast: Bool) {
            guard let last = spans.last, !isLast else {
                spans.append((emphasized, length))
                return
            }
            if emphasized == last.emphasized || (!emphasized && length == 1 && last.emphasized) {
                spans[spans.count - 1].length += length
            } else {
                spans.append((emphasized, length))
            }
        }
        for (index, change) in changes.enumerated() {
            let isLast = index == changes.count - 1
            let length = change.range.count
            switch change.kind {
            case .common:
                push(&deletionSpans, emphasized: false, length: length, isLast: isLast)
                push(&additionSpans, emphasized: false, length: length, isLast: isLast)
            case .removed:
                push(&deletionSpans, emphasized: true, length: length, isLast: isLast)
            case .added:
                push(&additionSpans, emphasized: true, length: length, isLast: isLast)
            }
        }
        func ranges(_ spans: [(emphasized: Bool, length: Int)]) -> [Range<Int>] {
            var result: [Range<Int>] = []
            var start = 0
            for span in spans {
                if span.emphasized { result.append(start..<start + span.length) }
                start += span.length
            }
            return result
        }
        return LineEmphasis(deletion: ranges(deletionSpans), addition: ranges(additionSpans))
    }
}
