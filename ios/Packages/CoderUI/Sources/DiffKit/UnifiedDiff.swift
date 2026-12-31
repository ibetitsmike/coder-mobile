import Foundation

public enum DiffLineKind: Hashable, Sendable { case context, addition, deletion }

public struct DiffLine: Hashable, Sendable {
    public var kind: DiffLineKind
    public var text: String
    public var oldNumber: Int?
    public var newNumber: Int?

    public init(kind: DiffLineKind, text: String, oldNumber: Int?, newNumber: Int?) {
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}

public struct DiffHunk: Hashable, Sendable {
    public var oldStart: Int
    public var oldLines: Int
    public var newStart: Int
    public var newLines: Int
    public var lines: [DiffLine]
    /// The text after the second `@@` of the header, usually the enclosing
    /// function.
    public var context: String = ""
    public var oldEndsWithoutNewline: Bool = false
    public var newEndsWithoutNewline: Bool = false
}

public struct FileDiff: Hashable, Sendable {
    public var oldPath: String
    public var newPath: String
    public var hunks: [DiffHunk]

    public var additions: Int {
        hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .addition }.count }
    }

    public var deletions: Int {
        hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .deletion }.count }
    }
}

/// Parses unified diff text with one or more files.
public func parseUnifiedDiff(_ text: String) -> [FileDiff] {
    let lines = stripSVNHeaders(splitLines(text))
    var files: [FileDiff] = []
    var i = 0
    while i < lines.count {
        guard i + 1 < lines.count,
              lines[i].hasPrefix("--- "),
              lines[i + 1].hasPrefix("+++ ") else {
            i += 1
            continue
        }
        let oldPath = normalizePath(String(lines[i].dropFirst(4)))
        let newPath = normalizePath(String(lines[i + 1].dropFirst(4)))
        i += 2
        var hunks: [DiffHunk] = []
        while i < lines.count, let header = hunkHeader(lines[i]) {
            let (hunk, next) = parseHunkBody(lines, from: i + 1, header: header)
            hunks.append(hunk)
            i = next
        }
        files.append(FileDiff(oldPath: oldPath, newPath: newPath, hunks: hunks))
    }
    return files
}

/// The most cells of the comparison table for all edits of one call together, about 2,000 by 2,000 lines. Above it only the lines at the start and the end are matched.
public let editDiffBudget = 4_000_000

/// Line diff of two texts as hunks with `context` lines of context (jsdiff `structuredPatch`).
public func structuredPatch(old oldText: String, new newText: String, context: Int = 4) -> [DiffHunk] {
    var budget = editDiffBudget
    return structuredPatch(old: oldText, new: newText, context: context, budget: &budget)
}

func structuredPatch(old oldText: String, new newText: String, context: Int = 4, budget: inout Int) -> [DiffHunk] {
    let ops = lineDiffOps(old: splitLines(oldText), new: splitLines(newText), budget: &budget)
    guard !ops.isEmpty else { return [] }

    var clusters: [(start: Int, end: Int)] = []
    var i = 0
    while i < ops.count {
        if ops[i].kind != .equal {
            var end = i
            while end < ops.count, ops[end].kind != .equal { end += 1 }
            clusters.append((i, end))
            i = end
        } else {
            i += 1
        }
    }
    guard !clusters.isEmpty else { return [] }

    var groups: [(start: Int, end: Int)] = []
    for cluster in clusters {
        if let last = groups.last, cluster.start - last.end <= 2 * context {
            groups[groups.count - 1].end = cluster.end
        } else {
            groups.append(cluster)
        }
    }

    var hunks: [DiffHunk] = []
    for group in groups {
        var s = group.start
        var taken = 0
        while s > 0, taken < context, ops[s - 1].kind == .equal {
            s -= 1
            taken += 1
        }
        var e = group.end
        taken = 0
        while e < ops.count, taken < context, ops[e].kind == .equal {
            e += 1
            taken += 1
        }
        let window = ops[s..<e]
        let oldCount = window.filter { $0.kind != .insert }.count
        let newCount = window.filter { $0.kind != .delete }.count
        // With no old (or new) lines the start is the 0-based position the other
        // side is spliced into, matching unified diff convention.
        let oldStart = window.first { $0.kind != .insert }.map { $0.oldIndex + 1 } ?? window.first!.oldIndex
        let newStart = window.first { $0.kind != .delete }.map { $0.newIndex + 1 } ?? window.first!.newIndex
        var lines: [DiffLine] = []
        var oldNum = oldStart
        var newNum = newStart
        for op in window {
            switch op.kind {
            case .equal:
                lines.append(DiffLine(kind: .context, text: op.text, oldNumber: oldNum, newNumber: newNum))
                oldNum += 1
                newNum += 1
            case .delete:
                lines.append(DiffLine(kind: .deletion, text: op.text, oldNumber: oldNum, newNumber: nil))
                oldNum += 1
            case .insert:
                lines.append(DiffLine(kind: .addition, text: op.text, oldNumber: nil, newNumber: newNum))
                newNum += 1
            }
        }
        hunks.append(DiffHunk(oldStart: oldStart, oldLines: oldCount, newStart: newStart, newLines: newCount, lines: lines))
    }
    return hunks
}

/// web `buildEditDiff`: one synthetic diff for a file from search/replace edits. nil when edits is empty.
public func buildEditDiff(path: String, edits: [(search: String, replace: String)]) -> FileDiff? {
    var budget = editDiffBudget
    return buildEditDiff(path: path, edits: edits, budget: &budget)
}

public func buildEditDiff(path: String, edits: [(search: String, replace: String)], budget: inout Int) -> FileDiff? {
    guard !edits.isEmpty else { return nil }
    let kept = edits.filter { !$0.search.isEmpty }
    let diffPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard !kept.isEmpty else {
        return FileDiff(oldPath: diffPath, newPath: diffPath, hunks: [])
    }
    var oldOffset = 0
    var newOffset = 0
    var hunks: [DiffHunk] = []
    for edit in kept {
        for var hunk in structuredPatch(old: edit.search, new: edit.replace, budget: &budget) {
            hunk.oldStart += oldOffset
            hunk.newStart += newOffset
            hunk.lines = hunk.lines.map { line in
                var updated = line
                updated.oldNumber = updated.oldNumber.map { $0 + oldOffset }
                updated.newNumber = updated.newNumber.map { $0 + newOffset }
                return updated
            }
            hunks.append(hunk)
        }
        oldOffset += snippetLineCount(edit.search)
        newOffset += snippetLineCount(edit.replace)
    }
    return FileDiff(oldPath: diffPath, newPath: diffPath, hunks: hunks)
}

/// web `buildWriteFileDiff`: the whole content as additions. nil when content is empty.
public func buildWriteFileDiff(path: String, content: String) -> FileDiff? {
    let contentLines = splitLines(content)
    guard !contentLines.isEmpty else { return nil }
    let lines = contentLines.enumerated().map { index, text in
        DiffLine(kind: .addition, text: text, oldNumber: nil, newNumber: index + 1)
    }
    let hunk = DiffHunk(oldStart: 0, oldLines: 0, newStart: 1, newLines: contentLines.count, lines: lines)
    return FileDiff(oldPath: path, newPath: path, hunks: [hunk])
}

func splitLines(_ text: String) -> [String] {
    guard !text.isEmpty else { return [] }
    var body = Substring(text)
    if body.hasSuffix("\n") { body = body.dropLast() }
    return body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

private func snippetLineCount(_ snippet: String) -> Int {
    guard !snippet.isEmpty else { return 0 }
    var count = snippet.split(separator: "\n", omittingEmptySubsequences: false).count
    if snippet.hasSuffix("\n") { count -= 1 }
    return count
}

private enum DiffOpKind { case equal, delete, insert }

private struct DiffOp {
    var kind: DiffOpKind
    var text: String
    var oldIndex: Int
    var newIndex: Int
}

private func lineDiffOps(old: [String], new: [String]) -> [DiffOp] {
    let n = old.count
    let m = new.count
    var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
    for i in stride(from: n - 1, through: 0, by: -1) {
        for j in stride(from: m - 1, through: 0, by: -1) {
            table[i][j] = old[i] == new[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
        }
    }
    var ops: [DiffOp] = []
    var i = 0
    var j = 0
    while i < n, j < m {
        if old[i] == new[j] {
            ops.append(DiffOp(kind: .equal, text: old[i], oldIndex: i, newIndex: j))
            i += 1
            j += 1
        } else if table[i + 1][j] >= table[i][j + 1] {
            ops.append(DiffOp(kind: .delete, text: old[i], oldIndex: i, newIndex: j))
            i += 1
        } else {
            ops.append(DiffOp(kind: .insert, text: new[j], oldIndex: i, newIndex: j))
            j += 1
        }
    }
    while i < n {
        ops.append(DiffOp(kind: .delete, text: old[i], oldIndex: i, newIndex: j))
        i += 1
    }
    while j < m {
        ops.append(DiffOp(kind: .insert, text: new[j], oldIndex: i, newIndex: j))
        j += 1
    }
    return ops
}

// Inside the budget the table compares everything; above it the equal ends are kept and the rest is removed and added.
private func lineDiffOps(old: [String], new: [String], budget: inout Int) -> [DiffOp] {
    let (whole, overflow) = (old.count + 1).multipliedReportingOverflow(by: new.count + 1)
    if !overflow, whole <= budget {
        budget -= whole
        return lineDiffOps(old: old, new: new)
    }
    var prefix = 0, suffix = 0
    while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
    while suffix < old.count - prefix, suffix < new.count - prefix,
          old[old.count - suffix - 1] == new[new.count - suffix - 1] { suffix += 1 }
    let oldEnd = old.count - suffix, newEnd = new.count - suffix
    let oldMiddle = Array(old[prefix..<oldEnd]), newMiddle = Array(new[prefix..<newEnd])
    let (cells, middleOverflow) = (oldMiddle.count + 1).multipliedReportingOverflow(by: newMiddle.count + 1)
    var middle: [DiffOp]
    if !middleOverflow, cells <= budget {
        budget -= cells
        middle = lineDiffOps(old: oldMiddle, new: newMiddle).map {
            DiffOp(kind: $0.kind, text: $0.text, oldIndex: $0.oldIndex + prefix, newIndex: $0.newIndex + prefix)
        }
    } else {
        middle = oldMiddle.enumerated().map { DiffOp(kind: .delete, text: $0.element, oldIndex: prefix + $0.offset, newIndex: prefix) }
        middle += newMiddle.enumerated().map { DiffOp(kind: .insert, text: $0.element, oldIndex: oldEnd, newIndex: prefix + $0.offset) }
    }
    return (0..<prefix).map { DiffOp(kind: .equal, text: old[$0], oldIndex: $0, newIndex: $0) } + middle +
        (0..<suffix).map { DiffOp(kind: .equal, text: old[oldEnd + $0], oldIndex: oldEnd + $0, newIndex: newEnd + $0) }
}

private func stripSVNHeaders(_ lines: [String]) -> [String] {
    var result: [String] = []
    var i = 0
    while i < lines.count {
        if lines[i].hasPrefix("Index: ") {
            i += 1
            if i < lines.count, !lines[i].isEmpty, lines[i].allSatisfy({ $0 == "=" }) {
                i += 1
            }
            continue
        }
        result.append(lines[i])
        i += 1
    }
    return result
}

func normalizePath(_ raw: String) -> String {
    var path = raw
    if let tab = path.firstIndex(of: "\t") {
        path = String(path[..<tab])
    }
    if path.hasPrefix("a/") || path.hasPrefix("b/") {
        path = String(path.dropFirst(2))
    }
    return path
}

struct HunkHeader {
    var oldStart: Int
    var oldLines: Int
    var newStart: Int
    var newLines: Int
    var context = ""
}

func hunkHeader(_ line: String) -> HunkHeader? {
    guard line.hasPrefix("@@ ") else { return nil }
    var oldStart: Int?
    var oldLines = 1
    var newStart: Int?
    var newLines = 1
    for token in line.split(separator: " ") {
        if token.hasPrefix("-"), token.count > 1, oldStart == nil,
           let range = parseRange(String(token.dropFirst())) {
            oldStart = range.start
            oldLines = range.count
        } else if token.hasPrefix("+"), token.count > 1, newStart == nil,
                  let range = parseRange(String(token.dropFirst())) {
            newStart = range.start
            newLines = range.count
        }
    }
    guard let o = oldStart, let n = newStart else { return nil }
    var context = ""
    let rest = line.dropFirst(3)
    if let close = rest.range(of: "@@") {
        context = rest[close.upperBound...].trimmingCharacters(in: .whitespaces)
    }
    return HunkHeader(oldStart: o, oldLines: oldLines, newStart: n, newLines: newLines, context: context)
}

private func parseRange(_ text: String) -> (start: Int, count: Int)? {
    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
    guard parts.count <= 2, let start = parseRangeNumber(parts[0]) else { return nil }
    var count = 1
    if parts.count == 2 {
        guard let parsedCount = parseRangeNumber(parts[1]) else { return nil }
        count = parsedCount
    }
    return (start, count)
}

private func parseRangeNumber(_ text: Substring) -> Int? {
    guard !text.isEmpty, text.count <= 10,
          text.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
    return Int(text)
}

func parseHunkBody(_ lines: [String], from start: Int, header: HunkHeader) -> (DiffHunk, Int) {
    var result: [DiffLine] = []
    var oldNum = header.oldStart
    var newNum = header.newStart
    var oldRem = header.oldLines
    var newRem = header.newLines
    var parsed = hunk(from: header, lines: [])
    var i = start
    func markNoNewline() {
        switch result.last?.kind {
        case .deletion: parsed.oldEndsWithoutNewline = true
        case .addition: parsed.newEndsWithoutNewline = true
        case .context:
            parsed.oldEndsWithoutNewline = true
            parsed.newEndsWithoutNewline = true
        case nil: break
        }
    }
    body: while i < lines.count, oldRem > 0 || newRem > 0 {
        let line = lines[i]
        if line.hasPrefix("\\") {
            markNoNewline()
            i += 1
            continue
        }
        let marker = line.isEmpty ? " " : String(line.prefix(1))
        let text = line.isEmpty ? "" : String(line.dropFirst())
        switch marker {
        case " ":
            result.append(DiffLine(kind: .context, text: text,
                oldNumber: oldRem > 0 ? oldNum : nil, newNumber: newRem > 0 ? newNum : nil))
            if oldRem > 0 { oldNum += 1; oldRem -= 1 }
            if newRem > 0 { newNum += 1; newRem -= 1 }
        case "+":
            result.append(DiffLine(kind: .addition, text: text,
                oldNumber: nil, newNumber: newRem > 0 ? newNum : nil))
            if newRem > 0 { newNum += 1; newRem -= 1 }
        case "-":
            result.append(DiffLine(kind: .deletion, text: text,
                oldNumber: oldRem > 0 ? oldNum : nil, newNumber: nil))
            if oldRem > 0 { oldNum += 1; oldRem -= 1 }
        default:
            break body
        }
        i += 1
    }
    if i < lines.count, lines[i].hasPrefix("\\") {
        markNoNewline()
        i += 1
    }
    parsed.lines = result
    return (parsed, i)
}

func hunk(from header: HunkHeader, lines: [DiffLine]) -> DiffHunk {
    DiffHunk(oldStart: header.oldStart, oldLines: header.oldLines,
             newStart: header.newStart, newLines: header.newLines, lines: lines, context: header.context)
}
