import Foundation
import Synchronization
import Testing
@testable import DiffKit

/// Word-level emphasis against goldens from the libraries the pinned web
/// runs (`tools/worddiff/goldens.mjs`: `diff` 9.0.0, `@pierre/diffs` 1.5.1).
@Suite("word emphasis")
struct WordEmphasisTests {
    private struct PairGolden: Decodable {
        var old: String
        var new: String
        /// `[kind, count, value]` with kind 1 added, -1 removed, 0 common.
        var changes: [[ChangeField]]
        var emphasis: Ranges?

        struct Ranges: Decodable {
            var deletion: [[Int]]
            var addition: [[Int]]
        }
    }

    private enum ChangeField: Decodable, Equatable {
        case number(Int)
        case text(String)

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) {
                self = .number(number)
            } else {
                self = .text(try container.decode(String.self))
            }
        }
    }

    private struct PairFile: Decodable {
        var pairs: [PairGolden]
    }

    private struct PatchFile: Decodable {
        var patches: [Patch]

        struct Patch: Decodable {
            var name: String
            var patch: String
            var lines: [Line]
        }

        struct Line: Decodable {
            var type: String
            var number: Int
            var text: String
            var spans: [[Int]]
        }
    }

    private static func golden<T: Decodable>(_ name: String) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "WordDiffGoldens"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    /// Whether the port's change objects and ranges match one golden pair.
    private func matches(_ pair: PairGolden) throws -> Bool {
        let old = Array(pair.old.utf16)
        let new = Array(pair.new.utf16)
        let changes = try WordDiff.diff(old: old, new: new).map { change -> [ChangeField] in
            let kind = switch change.kind {
            case .added: 1
            case .removed: -1
            case .common: 0
            }
            let source = change.kind == .removed ? old : new
            return [.number(kind), .number(change.count), .text(String(decoding: source[change.range], as: UTF16.self))]
        }
        // String equality is canonical equivalence; the goldens need code units.
        let sameChanges = changes.count == pair.changes.count && zip(changes, pair.changes).allSatisfy { mine, theirs in
            zip(mine, theirs).allSatisfy { lhs, rhs in
                switch (lhs, rhs) {
                case (.text(let a), .text(let b)): Array(a.utf16) == Array(b.utf16)
                default: lhs == rhs
                }
            }
        }
        let emphasis = try LineEmphasis.compute(deletion: old, addition: new)
        let expected = pair.emphasis.map { ranges in
            LineEmphasis(
                deletion: ranges.deletion.map { $0[0]..<$0[1] },
                addition: ranges.addition.map { $0[0]..<$0[1] }
            )
        }
        return sameChanges && emphasis == expected
    }

    @Test func corpusPairsMatchJsdiffAndPierre() throws {
        let file: PairFile = try Self.golden("words")
        #expect(file.pairs.count == 73)
        for pair in file.pairs {
            #expect(try matches(pair), "\(pair.old.debugDescription) -> \(pair.new.debugDescription)")
        }
    }

    @Test func seededRandomPairsMatchJsdiffAndPierre() throws {
        let file: PairFile = try Self.golden("fuzz")
        let mismatches = try file.pairs.filter { try !matches($0) }
        #expect(file.pairs.count == 2400)
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(file.pairs.count) fuzz pairs differ, first: \(mismatches.first.map { "\($0.old.debugDescription) -> \($0.new.debugDescription)" } ?? "")")
    }

    @Test func renderedPatchesMatchTheWebsDiffSpans() throws {
        let file: PatchFile = try Self.golden("patches")
        for patch in file.patches {
            let parsed = try #require(parseGitDiff(patch.patch).first)
            let emphasis = try DiffEmphasis.compute(DiffEmphasisKey(parsed))
            let lines = parsed.hunks.flatMap(\.lines)
            for golden in patch.lines {
                let line: DiffLine? = switch golden.type {
                case "change-deletion": lines.first { $0.kind == .deletion && $0.oldNumber == golden.number }
                case "change-addition": lines.first { $0.kind == .addition && $0.newNumber == golden.number }
                default: lines.first { $0.kind == .context && $0.newNumber == golden.number }
                }
                let found = try #require(line, "\(patch.name) \(golden.type) \(golden.number)")
                #expect(Array(found.text.utf16) == Array(golden.text.utf16), "\(patch.name) line \(golden.number)")
                #expect(emphasis.ranges(for: found) == golden.spans.map { $0[0]..<$0[1] }, "\(patch.name) \(golden.type) \(golden.number)")
            }
        }
    }

    @Test func largePlainTextFilesGetNoEmphasis() throws {
        let file: PatchFile = try Self.golden("patches")
        func emphasizedLines(_ name: String) throws -> Int {
            let patch = try #require(file.patches.first { $0.name == name })
            let parsed = try #require(parseGitDiff(patch.patch).first)
            return try DiffEmphasis.compute(DiffEmphasisKey(parsed)).ranges.count
        }
        // 1001 rows of a .txt file are over the limit; 1000 rows are not,
        // and a .go file has no limit.
        #expect(try emphasizedLines("generated-1001-rows.txt") == 0)
        #expect(try emphasizedLines("generated-1000-rows.txt") == 998)
        #expect(try emphasizedLines("generated-1001-rows.go") == 1000)
    }

    @Test func fileTypesFollowGetFiletypeFromFileName() {
        #expect(DiffEmphasis.isHighlighted("main.go"))
        #expect(DiffEmphasis.isHighlighted("site/src/app.component.ts"))
        #expect(DiffEmphasis.isHighlighted("Dockerfile"))
        #expect(DiffEmphasis.isHighlighted("lib/CMakeLists.txt") == false)
        #expect(DiffEmphasis.isHighlighted("CMakeLists.txt"))
        #expect(DiffEmphasis.isHighlighted("notes.txt") == false)
        #expect(DiffEmphasis.isHighlighted("LICENSE") == false)
        #expect(DiffEmphasis.isHighlighted("archive.tar.gz") == false)
        #expect(DiffEmphasis.isHighlighted("trailing.") == false)
    }

    @Test func segmentsCutTheDisplayTextAtTheRanges() throws {
        let segments = try #require(emphasisSegments("\tfoo\tbar", [1..<4, 5..<8]))
        #expect(segments.map(\.text) == ["  ", "foo", " ", "bar"])
        #expect(segments.map(\.span) == [nil, 0, nil, 1])
        // Tabs expand by the column across the cuts, as for the whole line.
        #expect(segments.map(\.text).joined() == expandingTabs("\tfoo\tbar"))
        let emoji = try #require(emphasisSegments("a \u{1F600} b", [2..<4]))
        #expect(emoji.map(\.text) == ["a ", "\u{1F600}", " b"])
        #expect(emphasisSegments("short", []) == nil)
        #expect(emphasisSegments("short", [3..<9]) == nil)
    }

    @Test func cacheHitDoesNotRecompute() async throws {
        let calls = Mutex(0)
        let cache = DiffEmphasisCache { key in
            calls.withLock { $0 += 1 }
            return try DiffEmphasis.compute(key)
        }
        let key = DiffEmphasisKey(name: "a.go", hunks: parseUnifiedDiff("--- a/a.go\n+++ b/a.go\n@@ -1 +1 @@\n-foo bar\n+foo baz\n")[0].hunks)
        let first = try await cache.emphasis(for: key)
        let second = try await cache.emphasis(for: key)
        #expect(first == second)
        #expect(first.ranges[DiffLineRef(side: .additions, number: 1)] == [4..<7])
        #expect(cache.cached(key) == first)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func cacheKeepsTheMostRecentFiles() async throws {
        let cache = DiffEmphasisCache(capacity: 2)
        let keys = ["a", "b", "c"].map { DiffEmphasisKey(name: "\($0).go", hunks: []) }
        for key in keys { _ = try await cache.emphasis(for: key) }
        #expect(cache.cached(keys[0]) == nil)
        #expect(cache.cached(keys[1]) != nil)
        #expect(cache.cached(keys[2]) != nil)
    }

    @Test func cancellingALargeFileLeavesNoEntry() async throws {
        // 400 pairs of unrelated 1000 unit lines: seconds of work unless the
        // computation stops between pairs.
        var lines: [DiffLine] = []
        for index in 1...400 {
            lines.append(DiffLine(kind: .deletion, text: String(repeating: "ab \(index) ", count: 1000 / 8), oldNumber: index, newNumber: nil))
        }
        for index in 1...400 {
            lines.append(DiffLine(kind: .addition, text: String(repeating: "cd, \(index); ", count: 1000 / 10), oldNumber: nil, newNumber: index))
        }
        let key = DiffEmphasisKey(name: "big.go", hunks: [DiffHunk(oldStart: 1, oldLines: 400, newStart: 1, newLines: 400, lines: lines)])
        let cache = DiffEmphasisCache()
        let task = Task { try await cache.emphasis(for: key) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(cache.cached(key) == nil)
    }
}

/// Timings, printed rather than asserted. Run with
/// `TEST_RUNNER_WORD_EMPHASIS_PERF=1` in the environment of `xcodebuild test`.
@Suite("word emphasis timing", .enabled(if: ProcessInfo.processInfo.environment["WORD_EMPHASIS_PERF"] != nil))
struct WordEmphasisTimingTests {
    /// Two random 1000 unit lines of `.,;:`, one token per unit, the slowest
    /// input found for jsdiff (15 ms in Node). The generator is the C
    /// library LCG so Node can rebuild it.
    static let worstPair: (old: [UInt16], new: [UInt16]) = {
        var seed = 1
        func line() -> [UInt16] {
            let alphabet = Array(".,;:".utf16)
            return (0..<1000).map { _ in
                seed = (seed * 1_103_515_245 + 12345) % 2_147_483_648
                return alphabet[Int(Double(seed) / 2_147_483_648 * 4)]
            }
        }
        let old = line()
        return (old, line())
    }()

    /// 500 changed pairs, 1000 rows.
    static let typicalFile: DiffEmphasisKey = {
        var lines: [DiffLine] = []
        for index in 1...500 {
            lines.append(DiffLine(kind: .deletion, text: "\tvalue\(index) := compute(alpha, \(index)) // old", oldNumber: index, newNumber: nil))
            lines.append(DiffLine(kind: .addition, text: "\tvalue\(index) := compute(beta, \(index), opts) // new", oldNumber: nil, newNumber: index))
        }
        return DiffEmphasisKey(name: "main.go", hunks: [DiffHunk(oldStart: 1, oldLines: 500, newStart: 1, newLines: 500, lines: lines)])
    }()

    private func milliseconds(_ runs: Int, _ body: () throws -> Void) rethrows -> Double {
        var best = Double.infinity
        for _ in 0..<runs {
            let start = ContinuousClock.now
            try body()
            let elapsed = ContinuousClock.now - start
            best = min(best, Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        return best
    }

    @Test func printTimings() throws {
        let pair = try milliseconds(5) { _ = try LineEmphasis.compute(deletion: Self.worstPair.old, addition: Self.worstPair.new) }
        let file = try milliseconds(5) { _ = try DiffEmphasis.compute(Self.typicalFile) }
        print("WORD_EMPHASIS_PERF worst pair \(String(format: "%.2f", pair)) ms, 1000 row file \(String(format: "%.2f", file)) ms")
        let key = Self.typicalFile
        let cache = [key: DiffEmphasis.none]
        var sink = 0
        let hash = milliseconds(5) { for _ in 0..<100 { sink &+= key.hashValue } } / 100
        let lookup = milliseconds(5) { for _ in 0..<100 { sink &+= cache[key] == nil ? 0 : 1 } } / 100
        print("WORD_EMPHASIS_PERF 1000 row key hash \(String(format: "%.6f", hash)) ms, lookup \(String(format: "%.6f", lookup)) ms (\(sink & 1))")
    }
}
