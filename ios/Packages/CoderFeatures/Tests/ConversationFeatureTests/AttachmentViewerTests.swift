import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Attachment viewer")
struct AttachmentViewerTests {
    private final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []
        var all: [String] { lock.withLock { ids } }
        func add(_ id: String) { lock.withLock { ids.append(id) } }
    }

    private let requests = Requests()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentViewerTests-\(UUID().uuidString)")

    private func loader() -> AttachmentLoader {
        AttachmentLoader(cache: AttachmentCache(root: root)) { [requests] id in
            requests.add(id)
            if id == "gone" { throw APIError.http(status: 404, response: nil, body: nil) }
            if id == "broken" { throw APIError.http(status: 500, response: nil, body: nil) }
            return Data(id.utf8)
        }
    }

    private func file(_ id: String, _ mediaType: String = "image/png") -> ChatFilePart {
        ChatFilePart(mediaType: mediaType, name: "\(id).png", fileID: id)
    }

    private func list(_ ids: [String]) -> [AttachmentViewerFile] { ids.map { AttachmentViewerFile(file($0)) } }

    private func settle(_ model: AttachmentViewerModel) async {
        for near in model.index - 1...model.index + 1 where model.files.indices.contains(near) {
            _ = await model.loader.url(model.files[near].file)
        }
    }

    @Test("Fetches the shown file and its neighbours only")
    func neighbours() async {
        let model = AttachmentViewerModel(opening: file("c"), among: list(["a", "b", "c", "d", "e", "f"]), loader: loader())
        #expect(model.index == 2)
        await settle(model)
        #expect(Set(requests.all) == ["b", "c", "d"])
        model.show(3)
        await settle(model)
        #expect(requests.all.sorted() == ["b", "c", "d", "e"])
    }

    @Test("Stops at both ends and names the place")
    func ends() {
        let model = AttachmentViewerModel(opening: file("a"), among: list(["a", "b"]), loader: loader())
        #expect(!model.hasPrevious)
        model.show(-1)
        #expect(model.index == 0)
        model.show(1)
        #expect(!model.hasNext)
        model.show(2)
        #expect(model.index == 1)
        #expect(model.position(1) == "2 of 2")
        #expect(model.accessibilityLabel(1) == "b.png, 2 of 2")
    }

    @Test("A file the list lacks opens alone, a repeated one counts once")
    func membership() {
        let alone = AttachmentViewerModel(opening: file("draft"), among: list(["a", "b"]), loader: loader())
        #expect(alone.files.map(\.file.fileID) == ["draft"])
        #expect(alone.accessibilityLabel(0) == "draft.png")
        let repeated = AttachmentViewerModel(opening: file("b"), among: list(["a", "b", "a", "b"]), loader: loader())
        #expect(repeated.files.map(\.file.fileID) == ["a", "b"])
        #expect(repeated.index == 1)
    }

    @Test("Leaves out expired files and waits for Retry after a failure")
    func failures() async {
        let loader = loader()
        loader.markExpired(fileID: "old")
        let model = AttachmentViewerModel(opening: file("a"), among: list(["old", "a", "broken", "gone"]), loader: loader)
        #expect(model.files.map(\.file.fileID) == ["a", "broken", "gone"])
        _ = await loader.url(file("a"))
        while loader.state(file("broken")) == .loading { await Task.yield() }
        model.show(1)
        while loader.state(file("gone")) == .loading { await Task.yield() }
        model.show(2)
        #expect(loader.state(file("gone")) == .expired)
        #expect(requests.all.filter { $0 == "broken" }.count == 1)
        loader.retry(file("broken"))
        while loader.state(file("broken")) == .loading { await Task.yield() }
        #expect(requests.all.filter { $0 == "broken" }.count == 2)
    }

    @Test("Fetches a file again once the cache has dropped it")
    func droppedFile() async throws {
        let loader = loader()
        let url = try #require(await loader.url(file("a")))
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
        #expect(await loader.url(file("a")) == url)
        #expect(requests.all == ["a", "a"])
    }

    @Test("Ends the downloads of files that are no longer near, and all of them when it closes")
    func obsoleteDownloads() async {
        let loader = AttachmentLoader(cache: AttachmentCache(root: root)) { [requests] id in
            do { try await Task.sleep(for: .seconds(60)) } catch { requests.add(id); throw error }
            return Data()
        }
        let ids = ["a", "b", "c", "d", "e", "f"]
        let model = AttachmentViewerModel(opening: file("a"), among: list(ids), loader: loader)
        // The transcript shows this one too.
        loader.load(file("b"))
        model.show(4)
        #expect(ids.map { loader.state(file($0)) } == [.idle, .loading, .idle, .loading, .loading, .loading])
        model.show(3)
        #expect(ids.map { loader.state(file($0)) } == [.idle, .loading, .loading, .loading, .loading, .idle])
        model.close()
        #expect(ids.map { loader.state(file($0)) } == [.idle, .loading, .idle, .idle, .idle, .idle])
        for _ in 0..<400 where requests.all.count < 5 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!requests.all.contains("b"))
        #expect(Set(requests.all).isSubset(of: ["a", "c", "d", "e", "f"]))
    }

    @Test("A file that two views hold loads until both let go")
    func holds() {
        let loader = AttachmentLoader(cache: AttachmentCache(root: root)) { _ in
            try await Task.sleep(for: .seconds(60))
            return Data()
        }
        loader.hold(file("a"))
        loader.hold(file("a"))
        loader.release(file("a"))
        #expect(loader.state(file("a")) == .loading)
        loader.release(file("a"))
        #expect(loader.state(file("a")) == .idle)
    }

    @Test("A file in the composer opens alone, also when the chat has it")
    func composer() {
        let presenter = AttachmentPresenter(loader: loader())
        presenter.files = list(["a", "b"])
        presenter.open(file("b"), alone: true)
        #expect(presenter.viewer?.files.map(\.file.fileID) == ["b"])
        presenter.open(file("b"))
        #expect(presenter.viewer?.files.count == 2)
    }

    @Test("A very large animation stays a still picture")
    func animations() {
        #expect(PictureDetail.canAnimate(CGSize(width: 1920, height: 1080)))
        #expect(!PictureDetail.canAnimate(CGSize(width: 12_000, height: 9_000)))
    }

    @Test("Limits the pixels of a zoomed picture")
    func detail() {
        #expect(PictureDetail.longSide(of: CGSize(width: 4000, height: 3000)) == 4000)
        let side = PictureDetail.longSide(of: CGSize(width: 12_000, height: 9_000))
        #expect(side * side * 0.75 <= PictureDetail.maximumPixels)
        #expect(side > 5_000)
        #expect(PictureDetail.maximumZoom(pixels: CGSize(width: 300, height: 300), fitted: CGSize(width: 300, height: 300), displayScale: 3) == 4)
        #expect(PictureDetail.maximumZoom(pixels: CGSize(width: 12_000, height: 9_000), fitted: CGSize(width: 400, height: 300), displayScale: 3) == 15)
    }

    @Test("Reads text up to a limit and leaves the rest to the system")
    func text() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("notes.txt")
        try Data("h\u{E9}llo".utf8).write(to: url)
        #expect(viewerText(at: url) == "h\u{E9}llo")
        #expect(viewerText(at: url, limit: 3) == nil)
        try Data([0xFF, 0xFE, 0x41]).write(to: url)
        #expect(viewerText(at: url) == nil)
        #expect(AttachmentPageKind(mediaType: "application/json") == .text)
        #expect(AttachmentPageKind(mediaType: "text/csv") == .system)
        #expect(AttachmentPageKind(mediaType: "image/svg+xml") == .system)
    }

    @Test("Only web links of a document open", arguments: [
        ("https://example.com/a", true), ("http://localhost:3000", true), ("tel:112", false), ("coder://chat/1", false),
        ("coder-ask://link?url=https://example.com", false), ("file:///etc/hosts", false), ("mailto:a@example.com", false),
        ("javascript:alert(1)", false), ("https://coder.com@example.com", false), ("https:///a", false),
    ])
    func links(address: String, opens: Bool) throws {
        #expect(documentLinkMayOpen(try #require(URL(string: address))) == opens)
    }
}
