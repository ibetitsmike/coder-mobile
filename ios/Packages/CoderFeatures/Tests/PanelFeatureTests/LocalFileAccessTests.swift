import CoderAPI
import CoderModels
import CoderRealtime
import DiffKit
import Foundation
import QueryCache
import Testing
@testable import PanelFeature

private struct FixedToken: CredentialProvider {
    func accessToken() async throws -> String { "t" }
    func refreshedToken(after failedToken: String) async throws -> String { "t" }
}

private struct FileRouteTransport: HTTPTransport {
    let isAllowed: Bool
    let routeStatus: Int
    let sent: SentBox

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.append(request.url!.path)
        let status: Int
        let body: String
        if request.url!.path == "/api/v2/authcheck" {
            status = 200
            body = #"{"canReadFiles":\#(isAllowed)}"#
        } else {
            status = routeStatus
            body = #"{"message":"m"}"#
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (Data(body.utf8), response)
    }
}

@MainActor
func makeAccessModel(
    chat: Chat,
    localFiles: LocalFileReader
) async -> (GitPanelModel, QueryCache, WatcherHarness) {
    let harness = WatcherHarness()
    await harness.send(.open)
    await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
    let cache = QueryCache(sleep: { _ in })
    cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
    let model = GitPanelModel(
        chatID: chat.id, cache: cache, watcher: harness.watcher, preferences: .inMemory(),
        localFiles: localFiles
    ) { _, _ in throw URLError(.badURL) }
    return (model, cache, harness)
}

@MainActor
struct LocalFileAccessTests {
    @Test func allowedWorkspaceAsksOnceAndOpensHiddenLines() async {
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { _ in
                calls.append("check")
                return true
            },
            read: { _, _ in WorkspaceText("") }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        #expect(model.effectiveView == .local(repoRoot: "/r"))
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(calls.all.count == 1)
        await harness.finish()
    }

    @Test func refusedWorkspaceStaysClosedAndIsAskedOnce() async {
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { _ in
                calls.append("check")
                return false
            },
            read: { _, _ in WorkspaceText("") }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(calls.all.count == 1)
        await harness.finish()
    }

    @Test func failedCheckIsRetriedAndCanBecomeAllowed() async {
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { _ in
                calls.append("check")
                if calls.all.count == 1 { throw URLError(.badServerResponse) }
                return true
            },
            read: { _, _ in WorkspaceText("") }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(model.canOpenHiddenLines)
        #expect(calls.all.count == 2)
        await harness.finish()
    }

    @Test func movingWorkspacesRequiresAnotherCheck() async {
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { workspaceID in
                calls.append(workspaceID)
                return true
            },
            read: { _, _ in WorkspaceText("") }
        )
        let (model, cache, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        await model.checkFileAccess()
        #expect(model.canOpenHiddenLines)
        cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { _ in
            makeChat(extra: ["workspace_id": "ws-2"])
        }
        #expect(!model.canOpenHiddenLines)
        await model.checkFileAccess()
        #expect(model.canOpenHiddenLines)
        #expect(calls.all == ["ws-1", "ws-2"])
        await harness.finish()
    }

    @Test(arguments: [
        (true, 400, true, 2),
        (true, 404, false, 2),
        (true, 500, nil, 2),
        (false, 400, false, 1),
    ] as [(Bool, Int, Bool?, Int)])
    func liveCheckAsksForPermissionThenForTheRoute(
        _ isAllowed: Bool, _ routeStatus: Int, _ expected: Bool?, _ requests: Int
    ) async throws {
        let sent = SentBox()
        let transport = FileRouteTransport(isAllowed: isAllowed, routeStatus: routeStatus, sent: sent)
        let client = APIClient(
            baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: transport
        )
        let files = LocalFileReader.live(chatID: "chat-1", client: client)
        if let expected {
            #expect(try await files.isAvailable("ws-1") == expected)
        } else {
            await #expect(throws: APIError.self) {
                _ = try await files.isAvailable("ws-1")
            }
        }
        #expect(sent.all.count == requests)
        if requests == 2 {
            #expect(sent.all.last == "/api/v2/chats/chat-1/diff/local-file")
        }
    }

    @Test func remoteViewStaysClosedAlthoughAccessIsAllowed() async {
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { _ in
                calls.append("check")
                return true
            },
            read: { _, _ in WorkspaceText("") }
        )
        let status = diffStatus()
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(diffStatus: status, diffStatuses: [status], extra: ["workspace_id": "ws-1"]),
            localFiles: files
        )
        #expect(model.effectiveView == .remote(refID: model.primaryRefID))
        await model.checkFileAccess()
        #expect(!model.canOpenHiddenLines)
        #expect(calls.all.count == 1)
        await harness.finish()
    }
    @Test func hiddenLinesShowOnlyWithAccess() async throws {
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in WorkspaceText("") }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        #expect(model.hiddenLines(in: file) == nil)
        await model.checkFileAccess()
        #expect(model.hiddenLines(in: file) != nil)
        await harness.finish()
    }

    @Test func aQuoteHasTheOpenedLines() async throws {
        let text = WorkspaceText(
            (1...9).map { "line \($0)\n" }.joined() + "a := 1\nb := 3\nc := 4\nd := 5\n"
        )
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in text }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        await model.checkFileAccess()
        var display = try #require(model.hiddenLines(in: file))
        let hidden = try #require(display.expanded.hidden[0])
        await model.openHiddenLines(hidden, .end, in: file)
        display = try #require(model.hiddenLines(in: file))
        let box = DiffCommentBox(fileName: file.name, line: 9, side: .additions)
        let comment = DiffLineComment(box: box, files: [display.expanded.file], text: "quote")
        #expect(comment?.content == "line 9")
        await harness.finish()
    }

    @Test func aPatchThatComesBackIsClosed() async throws {
        let text = WorkspaceText(
            (1...9).map { "line \($0)\n" }.joined() + "a := 1\nb := 3\nc := 4\nd := 5\n"
        )
        let calls = SentBox()
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in
                calls.append("read")
                return text
            }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        await model.checkFileAccess()
        let display = try #require(model.hiddenLines(in: file))
        let hidden = try #require(display.expanded.hidden[0])
        await model.openHiddenLines(hidden, .end, in: file)
        let otherDiff = sampleDiff.replacingOccurrences(of: "c := 4", with: "c := 5")
        await harness.send(changesFrame([repo("/r", diff: otherDiff)]))
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        let closed = try #require(model.hiddenLines(in: file))
        #expect(closed.expanded.hidden[0] != nil)
        #expect(calls.all.count == 1)
        await model.openHiddenLines(try #require(closed.expanded.hidden[0]), .end, in: file)
        #expect(calls.all.count == 2)
        await harness.finish()
    }

    @Test func anotherFrameWithTheSamePatchKeepsTheLines() async throws {
        let text = WorkspaceText(
            (1...9).map { "line \($0)\n" }.joined() + "a := 1\nb := 3\nc := 4\nd := 5\n"
        )
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in text }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        await model.checkFileAccess()
        let display = try #require(model.hiddenLines(in: file))
        await model.openHiddenLines(try #require(display.expanded.hidden[0]), .end, in: file)
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        let opened = try #require(model.hiddenLines(in: file))
        #expect(opened.expanded.hidden[0] == nil)
        await harness.finish()
    }

    @Test func aCommentKeepsTheLinesOpen() async throws {
        let text = WorkspaceText(
            (1...9).map { "line \($0)\n" }.joined() + "a := 1\nb := 3\nc := 4\nd := 5\n"
        )
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in text }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        await model.checkFileAccess()
        let display = try #require(model.hiddenLines(in: file))
        await model.openHiddenLines(try #require(display.expanded.hidden[0]), .end, in: file)
        model.commentBox = DiffCommentBox(fileName: file.name, line: 9, side: .additions)
        let otherDiff = sampleDiff.replacingOccurrences(of: "c := 4", with: "c := 5")
        await harness.send(changesFrame([repo("/r", diff: otherDiff)]))
        let heldFile = try #require(model.currentFiles.first)
        let held = try #require(model.hiddenLines(in: heldFile))
        #expect(held.expanded.hidden[0] == nil)
        model.commentBox = nil
        await harness.send(changesFrame([repo("/r", diff: sampleDiff)]))
        let closed = try #require(model.hiddenLines(in: heldFile))
        #expect(closed.expanded.hidden[0] != nil)
        await harness.finish()
    }
}
