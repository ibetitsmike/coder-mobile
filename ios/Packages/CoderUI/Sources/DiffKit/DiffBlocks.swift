import Foundation

/// A run of a hunk's lines as `@pierre/diffs` 1.5.1 lays them out.
enum DiffBlock: Hashable, Sendable {
    case context([DiffLine])
    /// The web draws a change block's deletions, then its additions; split
    /// pairs its i-th deletion with its i-th addition.
    case change(deletions: [DiffLine], additions: [DiffLine])
}

extension DiffHunk {
    /// The hunk's blocks. `parsePatchFiles.js` keeps only the counts of a run
    /// of changed lines, so the order of deletions and additions inside the
    /// run is lost; `realignChangeContentBySimilarity` then splits a run
    /// whose sides differ in length (`utils/realignChangeContent.js`).
    var blocks: [DiffBlock] {
        var blocks: [DiffBlock] = []
        var context: [DiffLine] = []
        var deletions: [DiffLine] = []
        var additions: [DiffLine] = []
        func flushChange() {
            guard !deletions.isEmpty || !additions.isEmpty else { return }
            blocks += DiffBlock.realigned(deletions: deletions, additions: additions)
            deletions.removeAll()
            additions.removeAll()
        }
        for line in lines {
            switch line.kind {
            case .context:
                flushChange()
                context.append(line)
            case .deletion, .addition:
                if !context.isEmpty {
                    blocks.append(.context(context))
                    context.removeAll()
                }
                if line.kind == .deletion { deletions.append(line) } else { additions.append(line) }
            }
        }
        flushChange()
        if !context.isEmpty { blocks.append(.context(context)) }
        return blocks
    }

    /// The hunk's lines in the order the web's unified view draws them.
    public var unifiedLines: [DiffLine] {
        blocks.flatMap { block in
            switch block {
            case .context(let lines): lines
            case .change(let deletions, let additions): deletions + additions
            }
        }
    }
}

extension DiffBlock {
    /// `realignChangeBlock`: when a run's sides differ in length, the shorter
    /// side pairs with the stretch of the longer side, at some offset, that
    /// its lines resemble most. Offset 0 wins unless another offset scores
    /// at least half a point per pair more. The longer side's lines before
    /// and after the stretch become blocks of their own.
    static func realigned(deletions: [DiffLine], additions: [DiffLine]) -> [DiffBlock] {
        let pairCount = min(deletions.count, additions.count)
        let surplus = abs(additions.count - deletions.count)
        guard pairCount > 0, surplus > 0, pairCount * (surplus + 1) <= 4096 else {
            return [.change(deletions: deletions, additions: additions)]
        }
        let strippedDeletions = deletions.map { strippingWhitespace($0.text) }
        let strippedAdditions = additions.map { strippingWhitespace($0.text) }
        let additionsAreLonger = additions.count > deletions.count
        var offset = 0
        var bestScore = -1.0
        for candidate in 0...surplus {
            var score = 0.0
            for pair in 0..<pairCount {
                score += similarity(
                    strippedDeletions[pair + (additionsAreLonger ? 0 : candidate)],
                    strippedAdditions[pair + (additionsAreLonger ? candidate : 0)]
                )
            }
            if candidate == 0 {
                bestScore = score + Double(pairCount) * 0.5
            } else if score > bestScore {
                bestScore = score
                offset = candidate
            }
        }
        guard offset > 0 else { return [.change(deletions: deletions, additions: additions)] }
        let blocks: [DiffBlock] = if additionsAreLonger {
            [
                .change(deletions: [], additions: Array(additions[..<offset])),
                .change(deletions: deletions, additions: Array(additions[offset..<(offset + pairCount)])),
                .change(deletions: [], additions: Array(additions[(offset + pairCount)...])),
            ]
        } else {
            [
                .change(deletions: Array(deletions[..<offset]), additions: []),
                .change(deletions: Array(deletions[offset..<(offset + pairCount)]), additions: additions),
                .change(deletions: Array(deletions[(offset + pairCount)...]), additions: []),
            ]
        }
        return blocks.filter { $0 != .change(deletions: [], additions: []) }
    }

    private static func strippingWhitespace(_ text: String) -> [UInt16] {
        text.utf16.filter { !WordDiff.isSpace(UInt32($0)) }
    }

    /// `lineSimilarity`: the shared prefix and suffix over the longer length.
    private static func similarity(_ a: [UInt16], _ b: [UInt16]) -> Double {
        if a == b { return 1 }
        let maxLength = max(a.count, b.count)
        let minLength = min(a.count, b.count)
        if minLength == 0 { return 0 }
        var prefix = 0
        while prefix < minLength, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < minLength - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return Double(prefix + suffix) / Double(maxLength)
    }
}
