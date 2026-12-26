import CoderAPI
import DiffKit
import Foundation
import Testing
@testable import PanelFeature

private let stretchPatch = """
diff --git a/f b/f
index 1..2 100644
--- a/f
+++ b/f
@@ -149,3 +149,4 @@ fun
 line 149
-line 150
+LINE 150
+extra
 line 151
"""

private func numbered(_ range: ClosedRange<Int>) -> String {
    range.map { "line \($0)\n" }.joined()
}

private let stretchText = WorkspaceText(
    numbered(1...149) + "LINE 150\nextra\n" + numbered(151...400)
)

private final class ReadCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

@MainActor
struct HiddenLinesModelTests {
    private static func file(_ patch: String) throws -> GitFileDiff {
        try #require(parseGitDiff(patch).first)
    }

    private func hidden(_ model: HiddenLinesModel, root: String = "/r", file: GitFileDiff, stretch: Int) throws -> HiddenLines {
        let expanded = try #require(model.expanded(root: root, file: file))
        return try #require(expanded.hidden[stretch])
    }

    @Test func opensInSteps() async throws {
        let file = try Self.file(stretchPatch)
        let calls = SentBox()
        let model = HiddenLinesModel { _, _ in
            calls.append("read")
            return stretchText
        }
        await model.open(try hidden(model, file: file, stretch: 0), .end, root: "/r", file: file)
        var expanded = try #require(model.expanded(root: "/r", file: file))
        #expect(expanded.hidden[0]?.count == 48)
        await model.open(try #require(expanded.hidden[1]), .start, root: "/r", file: file)
        expanded = try #require(model.expanded(root: "/r", file: file))
        #expect(expanded.hidden[1]?.count == 149)
        #expect(calls.all.count == 1)
    }

    @Test func opensAll() async throws {
        let file = try Self.file(stretchPatch)
        let model = HiddenLinesModel { _, _ in stretchText }
        await model.open(try hidden(model, file: file, stretch: 1), .start, root: "/r", file: file)
        await model.open(try hidden(model, file: file, stretch: 1), .all, root: "/r", file: file)
        let expanded = try #require(model.expanded(root: "/r", file: file))
        #expect(expanded.hidden[1] == nil)
    }

    @Test func aFileThatChangedOpensNothing() async throws {
        let file = try Self.file(stretchPatch)
        let calls = SentBox()
        let model = HiddenLinesModel { _, _ in
            calls.append("read")
            return WorkspaceText("other\n")
        }
        await model.open(try hidden(model, file: file, stretch: 0), .end, root: "/r", file: file)
        let state = model.state(root: "/r", file: file)
        #expect(state.failure?.message == "The file does not match this diff.")
        #expect(state.failure?.stretch == 0)
        #expect(state.opened.isEmpty)
        #expect(state.loading == nil)
        #expect(state.text == nil)
        await model.open(try hidden(model, file: file, stretch: 0), .end, root: "/r", file: file)
        #expect(calls.all.count == 2)
    }

    @Test func aFailedReadSaysWhy() async throws {
        let file = try Self.file(stretchPatch)
        let model = HiddenLinesModel { _, _ in
            throw APIError.http(status: 409, response: APIErrorResponse(
                message: "Your workspace agent is out of date.", detail: "Restart your workspace to expand the diff."
            ), body: nil)
        }
        await model.open(try hidden(model, file: file, stretch: 0), .end, root: "/r", file: file)
        let failure = try #require(model.state(root: "/r", file: file).failure)
        #expect(failure.message == "Your workspace agent is out of date.")
        #expect(failure.detail == "Restart your workspace to expand the diff.")
    }

    @Test func aNewPatchClosesTheLines() async throws {
        let file = try Self.file(stretchPatch)
        let model = HiddenLinesModel { _, _ in stretchText }
        await model.open(try hidden(model, file: file, stretch: 0), .end, root: "/r", file: file)
        #expect(!model.state(root: "/r", file: file).opened.isEmpty)
        let other = try Self.file(stretchPatch.replacingOccurrences(of: "+extra", with: "+different"))
        let state = model.state(root: "/r", file: other)
        #expect(state.text == nil)
        #expect(state.opened.isEmpty)
    }

    @Test func anAnswerForAnOldPatchIsDropped() async throws {
        let file = try Self.file(stretchPatch)
        let other = try Self.file(stretchPatch.replacingOccurrences(of: "+extra", with: "+different"))
        let otherText = WorkspaceText(numbered(1...149) + "LINE 150\ndifferent\n" + numbered(151...400))
        let count = ReadCount()
        let (answers, answer) = AsyncStream<WorkspaceText>.makeStream()
        let (started, start) = AsyncStream<Void>.makeStream()
        let model = HiddenLinesModel { _, _ in
            if count.next() == 1 {
                start.yield(())
                for await text in answers { return text }
                throw URLError(.cancelled)
            }
            return otherText
        }
        let firstHidden = try hidden(model, file: file, stretch: 0)
        let first = Task { await model.open(firstHidden, .end, root: "/r", file: file) }
        var startedIterator = started.makeAsyncIterator()
        _ = await startedIterator.next()
        await model.open(try hidden(model, file: other, stretch: 0), .end, root: "/r", file: other)
        let second = model.state(root: "/r", file: other)
        #expect(second.text == otherText)
        #expect(!second.opened.isEmpty)
        answer.yield(stretchText)
        answer.finish()
        await first.value
        let after = model.state(root: "/r", file: other)
        #expect(after.patch == second.patch)
        #expect(after.text == second.text)
        #expect(after.opened == second.opened)
        #expect(after.loading == second.loading)
        #expect(after.failure == second.failure)
    }

    @Test func twoRepositoriesDoNotShare() async throws {
        let file = try Self.file(stretchPatch)
        let calls = SentBox()
        let model = HiddenLinesModel { root, _ in
            calls.append(root)
            return stretchText
        }
        await model.open(try hidden(model, root: "/a", file: file, stretch: 0), .end, root: "/a", file: file)
        #expect(model.state(root: "/a", file: file).text != nil)
        #expect(model.state(root: "/b", file: file).text == nil)
        #expect(model.state(root: "/b", file: file).opened.isEmpty)
        #expect(calls.all == ["/a"])
    }
}
