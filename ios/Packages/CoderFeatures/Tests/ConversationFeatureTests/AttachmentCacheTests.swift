import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

@Suite("Attachment cache")
struct AttachmentCacheTests {
    private func makeCache(capacity: Int64 = 1024) -> AttachmentCache {
        AttachmentCache(
            root: FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentCacheTests-\(UUID().uuidString)"),
            capacityBytes: capacity
        )
    }

    @Test func keysUseFileIDsAndHashInlineData() {
        let id = "6f1c2a0e-0000-4000-8000-000000000101"
        #expect(attachmentCacheKey(.fileID(id)) == id)
        let inline = attachmentCacheKey(.inline("aGVsbG8="))
        #expect(inline.hasPrefix("inline-"))
        #expect(inline.count == "inline-".count + 32)
        #expect(inline == attachmentCacheKey(.inline("aGVsbG8=")))
        #expect(inline != attachmentCacheKey(.inline("d29ybGQ=")))
    }

    @Test func foldersNeverLeaveTheRoot() {
        #expect(folderName("6f1c2a0e-0000-4000-8000-000000000101") == "6f1c2a0e-0000-4000-8000-000000000101")
        let escaped = folderName("../../Documents")
        #expect(escaped.count == 64)
        #expect(!escaped.contains("/") && !escaped.contains("."))
    }

    @Test func storedFilesKeepASanitizedName() async throws {
        let cache = makeCache()
        let url = try await cache.store(Data("hi".utf8), key: "a", fileName: "../notes:v1.txt")
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == cache.root.standardizedFileURL)
        #expect(!url.lastPathComponent.contains("/") && !url.lastPathComponent.contains(":"))
        #expect(await cache.file(for: "a") == url)
        #expect(try Data(contentsOf: url) == Data("hi".utf8))
        #expect(await cache.file(for: "missing") == nil)
    }

    @Test func leastRecentlyUsedFilesGoFirst() async throws {
        let cache = makeCache(capacity: 12)
        let old = try await cache.store(Data(count: 5), key: "old", fileName: "old.bin")
        let used = try await cache.store(Data(count: 5), key: "used", fileName: "used.bin")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: used.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -30)], ofItemAtPath: old.path)
        #expect(await cache.file(for: "used") != nil)
        try await cache.store(Data(count: 5), key: "new", fileName: "new.bin")
        #expect(await cache.file(for: "old") == nil)
        #expect(await cache.file(for: "used") != nil)
        #expect(await cache.file(for: "new") != nil)
    }

    @Test func aFileLargerThanTheCapStaysUntilTheNextStore() async throws {
        let cache = makeCache(capacity: 4)
        try await cache.store(Data(count: 8), key: "big", fileName: "big.bin")
        #expect(await cache.file(for: "big") != nil)
    }

    @Test func purgeDeletesOnlyThatAccount() async throws {
        let user = UUID().uuidString
        let mine = AttachmentCache.forAccount(deployment: "https://coder.example.com", userID: user)
        let other = AttachmentCache.forAccount(deployment: "https://other.example.com", userID: user)
        try await mine.store(Data("a".utf8), key: "a", fileName: "a.txt")
        try await other.store(Data("b".utf8), key: "b", fileName: "b.txt")
        #expect(!mine.root.path.contains("coder.example.com"))
        AttachmentCache.purge(deployment: "https://coder.example.com", userID: user)
        #expect(!FileManager.default.fileExists(atPath: mine.root.path))
        #expect(await other.file(for: "b") != nil)
        try? FileManager.default.removeItem(at: other.root)
    }
}

@Suite("Attachment loader")
@MainActor
struct AttachmentLoaderTests {
    private final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []
        func record(_ id: String) { lock.withLock { ids.append(id) } }
        var all: [String] { lock.withLock { ids } }
    }

    private func makeLoader(_ fetches: Fetches, fetch: @escaping @Sendable (String) throws -> Data) -> AttachmentLoader {
        let cache = AttachmentCache(root: FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentLoaderTests-\(UUID().uuidString)"))
        return AttachmentLoader(cache: cache) { id in
            fetches.record(id)
            return try fetch(id)
        }
    }

    @Test func loadsOnceAndCachesUnderTheDownloadName() async throws {
        let fetches = Fetches()
        let loader = makeLoader(fetches) { _ in Data("png".utf8) }
        let file = ChatFilePart(mediaType: "image/png", fileID: "f1")
        loader.load(file)
        let url = try #require(await loader.url(file))
        #expect(url.lastPathComponent == "attachment.png")
        #expect(await loader.url(file) == url)
        #expect(fetches.all == ["f1"])
        #expect(loader.state(file) == .loaded(url))
    }

    @Test func notFoundMeansExpiredAndIsNotRetried() async {
        let fetches = Fetches()
        let loader = makeLoader(fetches) { _ in throw APIError.http(status: 404, response: nil, body: nil) }
        let file = ChatFilePart(mediaType: "application/pdf", name: "report.pdf", fileID: "gone")
        #expect(await loader.url(file) == nil)
        #expect(loader.state(file) == .expired)
        loader.retry(file)
        loader.load(file)
        #expect(fetches.all == ["gone"])
    }

    @Test func otherFailuresKeepTheMessageAndRetry() async throws {
        let fetches = Fetches()
        let loader = makeLoader(fetches) { _ in
            if fetches.all.count == 1 {
                throw APIError.http(status: 500, response: APIErrorResponse(message: "Internal error."), body: nil)
            }
            return Data("ok".utf8)
        }
        let file = ChatFilePart(mediaType: "text/plain", name: "notes.txt", fileID: "flaky")
        #expect(await loader.url(file) == nil)
        #expect(loader.state(file) == .failed("Internal error."))
        loader.retry(file)
        let url = try #require(await loader.url(file))
        #expect(try String(contentsOf: url, encoding: .utf8) == "ok")
        #expect(fetches.all == ["flaky", "flaky"])
    }

    @Test func inlineDataDecodesWithoutAFetch() async throws {
        let fetches = Fetches()
        let loader = makeLoader(fetches) { _ in Data() }
        let file = ChatFilePart(mediaType: "text/plain", name: "pasted.txt", data: Data("hello".utf8).base64EncodedString())
        let url = try #require(await loader.url(file))
        #expect(try String(contentsOf: url, encoding: .utf8) == "hello")
        #expect(fetches.all.isEmpty)
    }

    @Test func partsWithoutBytesFailAndEvictedFilesExpire() {
        let loader = makeLoader(Fetches()) { _ in Data() }
        #expect(loader.state(ChatFilePart(mediaType: "image/png")) == .failed(nil))
        let file = ChatFilePart(mediaType: "image/png", fileID: "evicted")
        loader.markExpired(fileID: "evicted")
        #expect(loader.state(file) == .expired)
    }
}
