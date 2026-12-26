import Foundation

/// The workspace file text, with LF and CRLF treated alike.
public struct WorkspaceText: Hashable, Sendable {
    public var lines: [String]
    public var endsWithNewline: Bool

    public init(_ contents: String) {
        let normalized = contents.replacingOccurrences(of: "\r\n", with: "\n")
        lines = splitLines(normalized)
        endsWithNewline = normalized.hasSuffix("\n")
    }
}

/// Unchanged lines hidden before a hunk, or after the last hunk.
public struct HiddenLines: Hashable, Sendable {
    /// The most lines one tap opens.
    public static let linesPerStep = 100
    public var stretch: Int
    public var count: Int?
    public var isFirst: Bool
    public var isLast: Bool
    public var opensInSteps: Bool { count.map { $0 > Self.linesPerStep } ?? false }
}

/// The lines opened at the two ends of one hidden stretch.
public struct OpenedLines: Hashable, Sendable {
    public var fromStart: Int
    public var fromEnd: Int
    public init(fromStart: Int = 0, fromEnd: Int = 0) {
        self.fromStart = fromStart
        self.fromEnd = fromEnd
    }
}

/// A diff with opened context lines and the stretches that remain hidden.
public struct ExpandedDiff: Hashable, Sendable {
    public var file: GitFileDiff
    public var hidden: [HiddenLines?]
}

private func hunkRanges(_ file: GitFileDiff) -> [(old: Range<Int>, new: Range<Int>)]? {
    guard !file.hunks.isEmpty else { return nil }
    var ranges: [(old: Range<Int>, new: Range<Int>)] = []
    var oldCursor = 0, newCursor = 0
    for hunk in file.hunks {
        guard hunk.oldStart >= 0, hunk.newStart >= 0, hunk.oldLines >= 0, hunk.newLines >= 0,
              hunk.oldLines == 0 || hunk.oldStart > 0, hunk.newLines == 0 || hunk.newStart > 0 else { return nil }
        let oldStart = hunk.oldLines == 0 ? hunk.oldStart : hunk.oldStart - 1
        let newStart = hunk.newLines == 0 ? hunk.newStart : hunk.newStart - 1
        let old = oldStart..<(oldStart + hunk.oldLines), new = newStart..<(newStart + hunk.newLines)
        guard old.lowerBound >= oldCursor, new.lowerBound >= newCursor,
              old.lowerBound - oldCursor == new.lowerBound - newCursor else { return nil }
        ranges.append((old: old, new: new))
        oldCursor = old.upperBound
        newCursor = new.upperBound
    }
    return ranges
}

extension GitFileDiff {
    /// Whether the workspace file still has every visible post-image line.
    public func matches(_ text: WorkspaceText) -> Bool {
        guard let ranges = hunkRanges(self) else { return false }
        var oldEnded = false
        var newEnd = 0
        for (hunk, range) in zip(hunks, ranges) {
            guard !oldEnded, range.new.upperBound <= text.lines.count,
                  hunk.lines.count(where: { $0.oldNumber != nil }) == hunk.oldLines,
                  hunk.lines.count(where: { $0.newNumber != nil }) == hunk.newLines,
                  !hunk.oldEndsWithoutNewline || hunk.oldLines > 0,
                  !hunk.newEndsWithoutNewline || hunk.newLines > 0 else { return false }
            let lastNewIndex = hunk.lines.lastIndex { $0.newNumber != nil }
            for (lineIndex, line) in hunk.lines.enumerated() {
                guard let newNumber = line.newNumber else { continue }
                let at = newNumber - 1
                guard text.lines[at].utf8.elementsEqual(line.text.utf8) else { return false }
                let marked = hunk.newEndsWithoutNewline && (lastNewIndex.map { $0 == lineIndex } ?? false)
                guard marked == (at == text.lines.count - 1 && !text.endsWithNewline) else { return false }
            }
            newEnd = range.new.upperBound
            if hunk.oldEndsWithoutNewline { oldEnded = true }
        }
        return !oldEnded || newEnd == text.lines.count
    }

    /// Fill opened stretches into the existing hunks, leaving the rest hidden.
    /// Returns nil when the diff or text cannot be expanded. A hidden array
    /// full of nil means nothing is hidden.
    public func expanded(with text: WorkspaceText?, opened: [Int: OpenedLines]) -> ExpandedDiff? {
        guard let ranges = hunkRanges(self) else { return nil }
        if let text, text.lines.count < ranges[ranges.count - 1].new.upperBound { return nil }
        var hidden: [HiddenLines?] = Array(repeating: nil, count: hunks.count + 1)
        guard let text else {
            var newCursor = 0
            for (index, range) in ranges.enumerated() {
                let count = range.new.lowerBound - newCursor
                if count > 0 {
                    hidden[index] = HiddenLines(stretch: index, count: count,
                        isFirst: index == 0, isLast: false)
                }
                newCursor = range.new.upperBound
            }
            hidden[hunks.count] = HiddenLines(stretch: hunks.count, count: nil, isFirst: false, isLast: true)
            return ExpandedDiff(file: self, hidden: hidden)
        }
        var expandedHunks = hunks
        var oldCursor = 0, newCursor = 0
        func fill(_ from: Int, _ to: Int, _ index: Int, atStart: Bool) {
            let lines = openedContextLines(text, oldBase: oldCursor, newBase: newCursor, from: from, to: to)
            if atStart { expandedHunks[index].lines.insert(contentsOf: lines, at: 0) }
            else { expandedHunks[index].lines.append(contentsOf: lines) }
        }
        for index in 0...hunks.count {
            let count = index < hunks.count ? ranges[index].new.lowerBound - newCursor : text.lines.count - newCursor
            let request = opened[index] ?? OpenedLines()
            let first = index == 0, last = index == hunks.count
            var start = first ? 0 : min(max(0, request.fromStart), count)
            var end = last ? 0 : min(max(0, request.fromEnd), count - start)
            if count <= 1 || end == count - start {
                start = count
                end = 0
            }
            let remaining = count - start - end
            if remaining > 0 {
                hidden[index] = HiddenLines(stretch: index, count: remaining,
                    isFirst: first, isLast: last)
            }
            if remaining == 0, count > 0 {
                if index < hunks.count { fill(0, count, index, atStart: true) }
                else { fill(0, count, hunks.count - 1, atStart: false) }
            } else if remaining > 0 {
                if start > 0, index > 0 { fill(0, start, index - 1, atStart: false) }
                if end > 0, index < hunks.count { fill(count - end, count, index, atStart: true) }
            }
            if index < hunks.count {
                oldCursor = ranges[index].old.upperBound
                newCursor = ranges[index].new.upperBound
            }
        }
        expandedHunks = expandedHunks.map { hunk in
            var hunk = hunk
            let old = hunk.lines.compactMap { $0.oldNumber }, new = hunk.lines.compactMap { $0.newNumber }
            hunk.oldLines = old.count
            hunk.newLines = new.count
            if let first = old.first { hunk.oldStart = first }
            if let first = new.first { hunk.newStart = first }
            return hunk
        }
        var file = self
        file.hunks = expandedHunks
        return ExpandedDiff(file: file, hidden: hidden)
    }
}

private func openedContextLines(_ text: WorkspaceText, oldBase: Int, newBase: Int, from: Int, to: Int) -> [DiffLine] {
    (from..<to).map { offset in
        let newIndex = newBase + offset
        return DiffLine(kind: .context, text: text.lines[newIndex],
            oldNumber: oldBase + offset + 1, newNumber: newIndex + 1)
    }
}
