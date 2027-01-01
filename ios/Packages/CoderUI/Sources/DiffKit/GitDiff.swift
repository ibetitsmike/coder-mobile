import CoderModels
import Foundation

/// How a file changed in a git diff.
public enum GitFileChange: Hashable, Sendable {
    case added
    case modified
    case deleted
    /// A rename; `pure` when the content did not change.
    case renamed(pure: Bool)
}

/// One file of a git diff, named the way the web's `@pierre/diffs`
/// `parsePatchFiles` names it: the post-image path, or the pre-image path
/// for a deleted file.
public struct GitFileDiff: Hashable, Sendable, Identifiable {
    public var name: String
    /// The pre-image path when it differs from `name`.
    public var previousName: String?
    public var change: GitFileChange
    public var hunks: [DiffHunk]
    public var isBinary: Bool
    /// A symlink or submodule, whose patch holds the whole file.
    public var isWhole: Bool = false

    public var id: String { name }

    public var additions: Int {
        hunks.reduce(0) { $0 + $1.lines.count { $0.kind == .addition } }
    }

    public var deletions: Int {
        hunks.reduce(0) { $0 + $1.lines.count { $0.kind == .deletion } }
    }

    public var isExpandable: Bool {
        guard !isWhole, !isBinary, !hunks.isEmpty else { return false }
        if case .modified = change { return true }
        if case .renamed = change { return true }
        return false
    }

    /// `name` as it is shown, with its hidden characters visible.
    public var shownName: String { HiddenCharacters.shown(name, isFile: false) }

    /// The last path component, as it is shown.
    public var fileName: String {
        shownName.split(separator: "/").last.map(String.init) ?? shownName
    }

    /// The path up to and including the last slash, or "" at the root.
    public var directory: String {
        guard let slash = shownName.lastIndex(of: "/") else { return "" }
        return String(shownName[...slash])
    }

    /// Whether its path or a line of it has characters nobody sees.
    public var hasHiddenCharacters: Bool {
        HiddenCharacters.count(in: name, isFile: false) > 0
            || previousName.map { HiddenCharacters.count(in: $0, isFile: false) > 0 } == true
            || hunks.contains { $0.lines.contains { HiddenCharacters.count(in: $0.text) > 0 } }
    }
}

/// Parses `git diff` output (the agent's `unified_diff` and the server's
/// `ChatDiffContents.diff`) into files (`parseDiffString`,
/// `AP/components/DiffViewer/parseDiff.ts`). Text without `diff --git`
/// headers is read as plain unified diff. A path listed twice keeps its
/// first occurrence, as `dedupeFilesByName` does.
public func parseGitDiff(_ text: String?) -> [GitFileDiff] {
    guard let text, !text.isEmpty else { return [] }
    let lines = splitLines(text.replacingOccurrences(of: "\r\n", with: "\n"))
    var files: [GitFileDiff] = []
    var i = 0
    if lines.contains(where: { $0.hasPrefix("diff --git ") }) {
        while i < lines.count {
            guard lines[i].hasPrefix("diff --git ") else {
                i += 1
                continue
            }
            let (file, next) = parseGitFile(lines, from: i)
            files.append(file)
            i = next
        }
    } else {
        files = parseUnifiedDiff(text).map { file in
            let added = file.oldPath == "/dev/null"
            let deleted = file.newPath == "/dev/null"
            return GitFileDiff(
                name: deleted ? file.oldPath : file.newPath,
                previousName: !added && !deleted && file.oldPath != file.newPath ? file.oldPath : nil,
                change: added ? .added : deleted ? .deleted : file.oldPath != file.newPath ? .renamed(pure: false) : .modified,
                hunks: file.hunks,
                isBinary: false
            )
        }
    }
    var seen = Set<String>()
    return files.filter { seen.insert($0.name).inserted }
}

private func parseGitFile(_ lines: [String], from start: Int) -> (GitFileDiff, Int) {
    let headerPaths = gitHeaderPaths(String(lines[start].dropFirst("diff --git ".count)))
    var oldPath = headerPaths?.old
    var newPath = headerPaths?.new
    var renameFrom: String?
    var renameTo: String?
    var isNew = false
    var isDeleted = false
    var isBinary = false
    var isWhole = false
    var i = start + 1
    while i < lines.count, !lines[i].hasPrefix("diff --git "), !lines[i].hasPrefix("@@ ") {
        let line = lines[i]
        if isWholeFileMode(line) {
            isWhole = true
        } else if line.hasPrefix("new file mode") {
            isNew = true
        } else if line.hasPrefix("deleted file mode") {
            isDeleted = true
        } else if line.hasPrefix("rename from ") {
            renameFrom = unquote(String(line.dropFirst("rename from ".count)))
        } else if line.hasPrefix("rename to ") {
            renameTo = unquote(String(line.dropFirst("rename to ".count)))
        } else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
            isBinary = true
        } else if line.hasPrefix("--- ") {
            let path = patchPath(String(line.dropFirst(4)))
            if path == nil { isNew = true } else { oldPath = path }
        } else if line.hasPrefix("+++ ") {
            let path = patchPath(String(line.dropFirst(4)))
            if path == nil { isDeleted = true } else { newPath = path }
        }
        i += 1
    }
    var hunks: [DiffHunk] = []
    while i < lines.count, !lines[i].hasPrefix("diff --git ") {
        if let header = hunkHeader(lines[i]) {
            let (hunk, next) = parseHunkBody(lines, from: i + 1, header: header)
            hunks.append(hunk)
            i = next
        } else {
            i += 1
        }
    }
    let previous = renameFrom ?? oldPath
    let current = renameTo ?? newPath
    let name = (isDeleted ? previous : current) ?? previous ?? ""
    let change: GitFileChange
    if isNew {
        change = .added
    } else if isDeleted {
        change = .deleted
    } else if let previous, let current, previous != current {
        change = .renamed(pure: hunks.isEmpty)
    } else {
        change = .modified
    }
    let file = GitFileDiff(
        name: name,
        previousName: { if case .renamed = change { previous } else { nil } }(),
        change: change,
        hunks: hunks,
        isBinary: isBinary,
        isWhole: isWhole
    )
    return (file, i)
}

private func isWholeFileMode(_ line: String) -> Bool {
    line.range(of: #"^(index \S+|new mode) 1[26]0000$"#, options: .regularExpression) != nil
}

/// The path of a `---` or `+++` line, nil for `/dev/null`.
private func patchPath(_ raw: String) -> String? {
    var path = unquote(raw)
    if let tab = path.firstIndex(of: "\t") { path = String(path[..<tab]) }
    if path == "/dev/null" { return nil }
    return stripPrefix(path)
}

/// `a/x b/y` from a `diff --git` line. Unquoted paths with spaces are
/// ambiguous there, so the split assumes both sides have the same length
/// when they do not contain " b/" once.
private func gitHeaderPaths(_ rest: String) -> (old: String, new: String)? {
    if rest.hasPrefix("\"") {
        let parts = quotedParts(rest)
        guard parts.count == 2 else { return nil }
        return (stripPrefix(parts[0]), stripPrefix(parts[1]))
    }
    let ranges = rest.ranges(of: " b/")
    if ranges.count == 1, let range = ranges.first {
        return (stripPrefix(String(rest[..<range.lowerBound])), String(rest[range.upperBound...]))
    }
    let half = (rest.count - 1) / 2
    guard rest.count % 2 == 1, rest[rest.index(rest.startIndex, offsetBy: half)] == " " else { return nil }
    let old = String(rest.prefix(half))
    let new = String(rest.suffix(half))
    return (stripPrefix(old), stripPrefix(new))
}

private func stripPrefix(_ path: String) -> String {
    path.hasPrefix("a/") || path.hasPrefix("b/") ? String(path.dropFirst(2)) : path
}

private func quotedParts(_ text: String) -> [String] {
    var parts: [String] = []
    var current = ""
    var inQuote = false
    var escaped = false
    for character in text {
        if escaped {
            current.append(character)
            escaped = false
        } else if character == "\\", inQuote {
            current.append(character)
            escaped = true
        } else if character == "\"" {
            if inQuote {
                parts.append(unquote("\"\(current)\""))
                current = ""
            }
            inQuote.toggle()
        } else if inQuote {
            current.append(character)
        } else if character != " " {
            current.append(character)
        } else if !current.isEmpty {
            parts.append(current)
            current = ""
        }
    }
    if !current.isEmpty { parts.append(current) }
    return parts
}

/// Git quotes a path with unusual characters in C style.
private func unquote(_ path: String) -> String {
    guard path.count >= 2, path.hasPrefix("\""), path.hasSuffix("\"") else { return path }
    var bytes: [UInt8] = []
    let input = Array(path.dropFirst().dropLast().utf8)
    var index = 0
    while index < input.count {
        let byte = input[index]
        index += 1
        guard byte == UInt8(ascii: "\\"), index < input.count else {
            bytes.append(byte)
            continue
        }
        let next = input[index]
        index += 1
        switch next {
        case UInt8(ascii: "n"): bytes.append(10)
        case UInt8(ascii: "t"): bytes.append(9)
        case UInt8(ascii: "0")...UInt8(ascii: "7"):
            var value = Int(next - UInt8(ascii: "0"))
            for _ in 0..<2 {
                guard index < input.count, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(input[index]) else { break }
                value = value * 8 + Int(input[index] - UInt8(ascii: "0"))
                index += 1
            }
            bytes.append(UInt8(truncatingIfNeeded: value))
        default: bytes.append(next)
        }
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// A side of a diff: line numbers of the post-image or of the pre-image.
public enum DiffSide: Hashable, Sendable {
    case additions
    case deletions
}

extension GitFileDiff {
    /// The text of the lines numbered `startLine...endLine` on `side`,
    /// context lines included, joined by newlines (`extractDiffContent`,
    /// `AP/components/DiffViewer/CommentableDiffViewer.tsx:33-94`).
    public func content(startLine: Int, endLine: Int, side: DiffSide) -> String {
        var collected: [String] = []
        for hunk in hunks {
            for line in hunk.lines {
                let number: Int? = switch (side, line.kind) {
                case (.additions, .addition), (.additions, .context): line.newNumber
                case (.deletions, .deletion), (.deletions, .context): line.oldNumber
                default: nil
                }
                if let number, number >= startLine, number <= endLine {
                    collected.append(line.text)
                }
            }
        }
        return collected.joined(separator: "\n")
    }
}
