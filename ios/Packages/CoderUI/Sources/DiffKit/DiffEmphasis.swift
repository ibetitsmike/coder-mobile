import Foundation
import SwiftUI
#if DEBUG
import CoderModels
#endif
import Synchronization

/// The word-level emphasis of a file's changed lines: the UTF-16 ranges of
/// each line's text that `@pierre/diffs` wraps in `data-diff-span`.
public struct DiffEmphasis: Hashable, Sendable {
    var ranges: [DiffLineRef: [Range<Int>]] = [:]

    public static let none = DiffEmphasis()

    /// The emphasized ranges of `line`'s text; empty for context lines.
    public func ranges(for line: DiffLine?) -> [Range<Int>] {
        guard let line, line.kind != .context, let ref = line.ref else { return [] }
        return ranges[ref] ?? []
    }
}

/// What the emphasis of one file depends on.
public struct DiffEmphasisKey: Hashable, Sendable {
    let name: String
    /// The pre-image path of a rename.
    let previousName: String?
    let hunks: [DiffHunk]
    /// A key holds every line of its file and is hashed on each cache
    /// lookup, so the hash is computed once.
    private let hash: Int

    public init(name: String, previousName: String? = nil, hunks: [DiffHunk]) {
        self.name = name
        self.previousName = previousName
        self.hunks = hunks
        var hasher = Hasher()
        hasher.combine(name)
        hasher.combine(previousName)
        hasher.combine(hunks)
        hash = hasher.finalize()
    }

    public init(_ file: GitFileDiff) {
        self.init(name: file.name, previousName: file.previousName, hunks: file.hunks)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hash == rhs.hash && lhs.name == rhs.name && lhs.previousName == rhs.previousName && lhs.hunks == rhs.hunks
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(hash)
    }
}

extension DiffEmphasis {
    /// The web's emphasis for a file, as `renderDiffWithHighlighter` computes
    /// it (`@pierre/diffs` 1.5.1): the paired deletion and addition lines of
    /// each change block (`DiffHunk.blocks`) are word diffed. Throws
    /// `CancellationError` between pairs.
    static func compute(_ key: DiffEmphasisKey) throws -> DiffEmphasis {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("diff.emphasis", span) }
        #endif
        guard !isWordDiffOff(key) else { return .none }
        var emphasis = DiffEmphasis()
        for hunk in key.hunks {
            for case .change(let deletions, let additions) in hunk.blocks {
                for (deletion, addition) in zip(deletions, additions) {
                    try Task.checkCancellation()
                    guard let old = deletion.oldNumber, let new = addition.newNumber,
                          let line = try LineEmphasis.compute(deletion: Array(deletion.text.utf16), addition: Array(addition.text.utf16))
                    else { continue }
                    if !line.deletion.isEmpty { emphasis.ranges[DiffLineRef(side: .deletions, number: old)] = line.deletion }
                    if !line.addition.isEmpty { emphasis.ranges[DiffLineRef(side: .additions, number: new)] = line.addition }
                }
            }
        }
        return emphasis
    }

    /// The large-file rule of `renderDiffWithHighlighter`: no word diff for
    /// a file rendered as plain text (`forcePlainText`,
    /// `renderers/DiffHunksRenderer.js`) with over 1000 unified or split rows.
    static func isWordDiffOff(_ key: DiffEmphasisKey) -> Bool {
        var contextCount = 0
        var additionCount = 0
        var deletionCount = 0
        var unifiedRows = 0
        var splitRows = 0
        var lastHunkEnd = 0
        for hunk in key.hunks {
            // `collapsedBefore` (`parsePatchFiles.js`): the unshown lines
            // before the hunk on the post-image side.
            let start = hunk.newStart - (hunk.newLines == 0 ? 0 : 1)
            unifiedRows += max(start - lastHunkEnd, 0)
            splitRows += max(start - lastHunkEnd, 0)
            lastHunkEnd = start + hunk.newLines
            var groupDeletions = 0
            var groupAdditions = 0
            func flush() {
                unifiedRows += groupDeletions + groupAdditions
                splitRows += max(groupDeletions, groupAdditions)
                groupDeletions = 0
                groupAdditions = 0
            }
            for line in hunk.lines {
                switch line.kind {
                case .context:
                    flush()
                    contextCount += 1
                    unifiedRows += 1
                    splitRows += 1
                case .addition:
                    additionCount += 1
                    groupAdditions += 1
                case .deletion:
                    deletionCount += 1
                    groupDeletions += 1
                }
            }
            flush()
        }
        // `hasContent`, `isDiffPlainText` and `isDiffMassive`. A patch's
        // context lines count on both sides.
        let hasContent = contextCount + additionCount + deletionCount > 0
        let isPlainText = !isHighlighted(key.name) && key.previousName.map { !isHighlighted($0) } ?? true
        let isMassive = max(contextCount + additionCount, contextCount + deletionCount) > 100_000
        return (!hasContent || isPlainText || isMassive) && (unifiedRows > 1000 || splitRows > 1000)
    }

    /// Whether `getFiletypeFromFileName` (`utils/getFiletypeFromFileName.js`)
    /// finds a language for the path: the whole path, then a two-part
    /// extension, then the last extension.
    static func isHighlighted(_ path: String) -> Bool {
        if pierreHighlightedExtensions.contains(path) { return true }
        let units = Array(path.utf16)
        let isSeparator: (UInt16) -> Bool = { $0 == 0x2F || $0 == 0x5C }
        let dot: UInt16 = 0x2E
        // `/\.([^/\\]+\.[^/\\]+)$/`: the leftmost dot of the last path
        // component that has another dot after it, not right after it, and
        // not at the end.
        let componentStart = (units.lastIndex(where: isSeparator) ?? -1) + 1
        for index in componentStart..<units.count where units[index] == dot {
            let rest = units[(index + 1)...]
            if rest.dropFirst().dropLast().contains(dot) {
                if pierreHighlightedExtensions.contains(String(decoding: rest, as: UTF16.self)) { return true }
                break
            }
        }
        // `/\.([^.]+)$/`: the text after the last dot, which may hold slashes.
        guard let lastDot = units.lastIndex(of: dot), lastDot + 1 < units.count else { return false }
        return pierreHighlightedExtensions.contains(String(decoding: units[(lastDot + 1)...], as: UTF16.self))
    }
}

/// Computed emphasis for the files shown recently, so scrolling back to a
/// file or reopening it does not diff it again.
public final class DiffEmphasisCache: Sendable {
    public static let shared = DiffEmphasisCache()

    private struct State {
        var entries: [DiffEmphasisKey: DiffEmphasis] = [:]
        /// Least recently used first.
        var order: [DiffEmphasisKey] = []
    }

    private let capacity: Int
    private let compute: @Sendable (DiffEmphasisKey) throws -> DiffEmphasis
    private let state = Mutex(State())

    init(capacity: Int = 32, compute: @escaping @Sendable (DiffEmphasisKey) throws -> DiffEmphasis = DiffEmphasis.compute) {
        self.capacity = capacity
        self.compute = compute
    }

    /// The emphasis for `key` if it was computed.
    public func cached(_ key: DiffEmphasisKey) -> DiffEmphasis? {
        state.withLock { state in
            guard let hit = state.entries[key] else { return nil }
            if let index = state.order.firstIndex(of: key) {
                state.order.append(state.order.remove(at: index))
            }
            return hit
        }
    }

    /// The emphasis for `key`, computed off the caller's actor on a miss. A
    /// cancelled computation throws and stores nothing.
    @concurrent
    public func emphasis(for key: DiffEmphasisKey) async throws -> DiffEmphasis {
        if let hit = cached(key) { return hit }
        let emphasis = try compute(key)
        try Task.checkCancellation()
        state.withLock { state in
            if state.entries.updateValue(emphasis, forKey: key) == nil {
                state.order.append(key)
                if state.order.count > capacity {
                    state.entries[state.order.removeFirst()] = nil
                }
            }
        }
        return emphasis
    }
}

/// Shows `content` with a file's word emphasis: the cached emphasis at
/// once, otherwise none until the cache has computed it off the main actor.
public struct DiffEmphasisReader<Content: View>: View {
    private let key: DiffEmphasisKey
    private let content: (DiffEmphasis) -> Content
    @State private var computed: (key: DiffEmphasisKey, emphasis: DiffEmphasis)?

    public init(_ key: DiffEmphasisKey, @ViewBuilder content: @escaping (DiffEmphasis) -> Content) {
        self.key = key
        self.content = content
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.EmphasisReader")
#endif
        content(emphasis)
            .task(id: key) {
                // Kept in the view as well, so a file stays emphasized after
                // the cache evicts it.
                if let emphasis = try? await DiffEmphasisCache.shared.emphasis(for: key) {
                    computed = (key, emphasis)
                }
            }
    }

    private var emphasis: DiffEmphasis {
        if let computed, computed.key == key { return computed.emphasis }
        return DiffEmphasisCache.shared.cached(key) ?? .none
    }
}
