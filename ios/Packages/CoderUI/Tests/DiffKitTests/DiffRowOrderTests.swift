import Foundation
import Testing
@testable import DiffKit

/// Row order against goldens rendered by `@pierre/diffs` 1.5.1
/// `DiffHunksRenderer` (`tools/worddiff/goldens.mjs`, `rows.json`).
@Suite("diff row order")
struct DiffRowOrderTests {
    private struct RowFile: Decodable {
        var patches: [RowGolden]
    }

    private struct RowGolden: Decodable {
        var name: String
        var patch: String
        var unified: [Cell]
        var split: Split

        struct Split: Decodable {
            var deletions: [Cell]
            var additions: [Cell]
        }
    }

    /// A rendered line (`data-line-type`, `data-line`) or a run of missing
    /// split rows (`data-buffer-size`).
    private enum Cell: Decodable, Equatable, CustomStringConvertible {
        case line(String, Int)
        case buffer(Int)

        private enum Key: String, CodingKey { case type, number, buffer }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            if let size = try container.decodeIfPresent(Int.self, forKey: .buffer) {
                self = .buffer(size)
            } else {
                self = .line(try container.decode(String.self, forKey: .type), try container.decode(Int.self, forKey: .number))
            }
        }

        init(_ line: DiffLine, side: DiffSide) {
            switch line.kind {
            case .deletion: self = .line("change-deletion", line.oldNumber ?? 0)
            case .addition: self = .line("change-addition", line.newNumber ?? 0)
            case .context: self = .line("context", (side == .deletions ? line.oldNumber : line.newNumber) ?? 0)
            }
        }

        var description: String {
            switch self {
            case .line(let type, let number): "\(type) \(number)"
            case .buffer(let size): "buffer \(size)"
            }
        }
    }

    private static let goldens: [RowGolden] = {
        let url = Bundle.module.url(forResource: "rows", withExtension: "json", subdirectory: "WordDiffGoldens")!
        return try! JSONDecoder().decode(RowFile.self, from: Data(contentsOf: url)).patches
    }()

    @Test func goldensCoverTheRowOrderCases() {
        let names = Set(Self.goldens.map(\.name))
        for name in ["rows/realign-one-to-three.patch", "rows/realign-three-to-one.patch", "rows/interleaved-two-three.patch", "rows/pure-addition.patch", "rows/pure-deletion.patch", "rows/two-groups.patch"] {
            #expect(names.contains(name), "\(name)")
        }
    }

    @Test(arguments: goldens.map(\.name))
    func unifiedRowsMatchTheWeb(_ name: String) throws {
        let golden = try #require(Self.goldens.first { $0.name == name })
        let file = try #require(parseGitDiff(golden.patch).first)
        let cells = file.rows(layout: .unified).compactMap { row -> Cell? in
            guard case .unified(_, let line) = row else { return nil }
            return Cell(line, side: .additions)
        }
        #expect(cells == golden.unified)
    }

    @Test(arguments: goldens.map(\.name))
    func splitColumnsMatchTheWeb(_ name: String) throws {
        let golden = try #require(Self.goldens.first { $0.name == name })
        let file = try #require(parseGitDiff(golden.patch).first)
        var deletions: [Cell] = []
        var additions: [Cell] = []
        // The web merges a side's run of missing rows into one buffer and
        // ends the run at a context row or a hunk's end.
        func append(_ line: DiffLine?, side: DiffSide, to column: inout [Cell]) {
            guard let line else {
                if case .buffer(let size) = column.last { column[column.count - 1] = .buffer(size + 1) } else { column.append(.buffer(1)) }
                return
            }
            column.append(Cell(line, side: side))
        }
        for row in file.rows(layout: .split) {
            guard case .split(_, let left, let right) = row else { continue }
            append(left, side: .deletions, to: &deletions)
            append(right, side: .additions, to: &additions)
        }
        #expect(deletions == golden.split.deletions)
        #expect(additions == golden.split.additions)
    }

    /// A tap or selection names a row's lines by side and number, so the
    /// reordering must show every line exactly once, under the same ref.
    @Test(arguments: goldens.map(\.name))
    func reorderedRowsKeepEveryLineRef(_ name: String) throws {
        let golden = try #require(Self.goldens.first { $0.name == name })
        let file = try #require(parseGitDiff(golden.patch).first)
        let lines = file.hunks.flatMap(\.lines)
        let refs = { (refs: [DiffLineRef]) in refs.sorted { ($0.side == .deletions ? 0 : 1, $0.number) < ($1.side == .deletions ? 0 : 1, $1.number) } }
        let unifiedRows = file.rows(layout: .unified)
        for row in unifiedRows {
            guard case .unified(_, let line) = row else { continue }
            #expect(row.refs == [line.ref].compactMap { $0 })
        }
        #expect(refs(unifiedRows.flatMap(\.refs)) == refs(lines.compactMap(\.ref)))
        let splitRefs = lines.flatMap { line -> [DiffLineRef] in
            [
                line.kind == .addition ? nil : line.oldNumber.map { DiffLineRef(side: .deletions, number: $0) },
                line.kind == .deletion ? nil : line.newNumber.map { DiffLineRef(side: .additions, number: $0) },
            ].compactMap { $0 }
        }
        #expect(refs(file.rows(layout: .split).flatMap(\.refs)) == refs(splitRefs))
    }

    @Test func emphasisPairsFollowTheSplitRows() throws {
        let golden = try #require(Self.goldens.first { $0.name == "rows/realign-one-to-three.patch" })
        let file = try #require(parseGitDiff(golden.patch).first)
        let emphasis = try DiffEmphasis.compute(DiffEmphasisKey(file))
        for row in file.rows(layout: .split) {
            guard case .split(_, let left, let right) = row, left?.kind == .deletion else { continue }
            // The deletion sits beside the addition its words were diffed
            // against: only that addition has the inserted ", gamma".
            #expect(right?.newNumber == 4)
            #expect(!emphasis.ranges(for: right).isEmpty)
        }
    }
}
