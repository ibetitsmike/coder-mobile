import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

@Suite("Workspace files")
struct WorkspaceFilesTests {
    private let nonce = "0123456789abcdef"
    private let path = Data("/work/app/file".utf8)
    private let load = "0123456789abcdef load\n"
    private let ready = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

    private func makeFiles(_ server: FakeFileServer) -> WorkspaceFiles {
        let nonce = self.nonce
        let connector = server.connector
        return WorkspaceFiles {
            FileSession(connector: connector, agentID: "agent", script: Data("script".utf8), nonce: nonce)
        }
    }

    private func start(_ server: FakeFileServer, connection: Int = 1, missing: Bool = false) async throws {
        let connected = await server.wait { server.connectionCount >= connection }
        try #require(connected)
        server.open()
        if missing {
            server.send("\(nonce) missing stat\n")
        } else {
            server.send(load)
            server.send(ready)
        }
    }

    private func requests(_ server: FakeFileServer) -> [String] {
        server.sent.filter { $0.hasPrefix("\(nonce)-") }
    }

    private func waitForRequests(_ server: FakeFileServer, _ count: Int) async throws {
        let arrived = await server.wait { requests(server).count >= count }
        try #require(arrived)
    }

    private func failure<T>(_ task: Task<T, Error>) async -> Error? {
        do {
            _ = try await task.value
            return nil
        } catch {
            return error
        }
    }

    private func fields(_ request: String) -> [String] {
        request.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    }

    private func entry(
        _ name: String,
        kind: FileKind = .file,
        link: Bool = false,
        size: Int64 = 0,
        modified: Int64 = 1
    ) -> FileEntry {
        FileEntry(
            name: Data(name.utf8), kind: kind, isLink: link, size: size,
            modified: Date(timeIntervalSince1970: TimeInterval(modified))
        )
    }

    private func ending(_ id: String, _ end: FileEnd = .ok, detail: String = "") -> String {
        "\(id) end \(end.rawValue) \(Data(detail.utf8).base64EncodedString())"
    }

    private func names(_ entries: [FileEntry], absolute: Bool) -> String {
        var data = Data()
        for entry in entries {
            if !absolute { data.append(Data("./".utf8)) }
            data.append(entry.name)
            data.append(contentsOf: [0])
        }
        return data.base64EncodedString()
    }

    private func stats(_ entries: [FileEntry]) -> String {
        let text = entries.map { entry in
            "81a4 \(entry.size) \(Int64(entry.modified.timeIntervalSince1970))\n"
        }.joined()
        return Data(text.utf8).base64EncodedString()
    }

    private func kinds(_ entries: [FileEntry], mismatch: Bool) -> String {
        var value = entries.map { entry -> String in
            if entry.kind == .folder { return entry.isLink ? "D" : "d" }
            if entry.kind == .file { return entry.isLink ? "F" : "f" }
            return entry.isLink ? "O" : "o"
        }.joined()
        if mismatch { value = String(value.dropLast()) }
        return value
    }

    private func listingResponse(
        _ request: [String],
        entries: [FileEntry],
        pwd: String? = "/real",
        mismatch: Bool = false,
        absolute: Bool = false,
        end: FileEnd = .ok,
        detail: String = ""
    ) -> [String] {
        let id = request[0]
        var lines: [String] = []
        if let pwd { lines.append("\(id) pwd \(Data(pwd.utf8).base64EncodedString())") }
        if end == .ok {
            lines.append("\(id) names \(names(entries, absolute: absolute))")
            lines.append("\(id) kinds \(kinds(entries, mismatch: mismatch))")
            lines.append("\(id) stats \(stats(entries))")
        }
        lines.append(ending(id, end, detail: detail))
        return lines
    }

    private func atResponse(
        _ request: [String],
        size: Int64,
        modified: Int64 = 1,
        link: Bool = false,
        targetSize: Int64? = nil,
        targetModified: Int64? = nil
    ) -> [String] {
        guard let filePath = Data(base64Encoded: request[2]) else { return [] }
        let item = FileEntry(
            name: filePath, kind: .file, isLink: link, size: size,
            modified: Date(timeIntervalSince1970: TimeInterval(modified))
        )
        var lines = listingResponse(request, entries: [item], pwd: nil, absolute: true)
        if let targetSize {
            let target = FileEntry(
                name: filePath, kind: .file, isLink: false, size: targetSize,
                modified: Date(timeIntervalSince1970: TimeInterval(targetModified ?? modified))
            )
            lines.insert("\(request[0]) target \(stats([target]))", at: lines.count - 1)
        }
        return lines
    }

    private func readResponse(_ request: [String], data: Data) -> [String] {
        ["\(request[0]) data \(data.base64EncodedString())", ending(request[0])]
    }

    private func sumResponse(_ request: [String], sum: String) -> [String] {
        ["\(request[0]) sum \(sum)", ending(request[0])]
    }

    @Test func listSortsFoldersAndCaseInsensitiveNamesAndUsesRealFolder() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [
                entry("z"), entry("b", kind: .folder), entry("A"),
                entry("a", kind: .folder, link: true), entry("B"),
            ])
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(Data("/work".utf8)) }
        try await start(server)
        let listing = try await result.value
        #expect(listing.folder == Data("/real".utf8))
        #expect(listing.entries.map(\.text) == ["a", "b", "A", "B", "z"])
        #expect(!listing.hasMore)
        #expect(server.connectionCount == 1)
        await files.close()
    }

    @Test func listAsksForOneExtraEntryAndReturnsAtMostFiveThousand() async throws {
        let entries = (0..<5001).map { entry(String(format: "n%04d", $0)) }
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: entries)
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server)
        let listing = try await result.value
        #expect(listing.entries.count == 5000)
        #expect(listing.hasMore)
        let request = fields(try #require(requests(server).last))
        #expect(request[3] == "5001")
        await files.close()
    }

    @Test func linkedFolderReportsItsRealPath() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(
                request, entries: [entry("source", kind: .folder, link: true)], pwd: "/real/source"
            )
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server)
        let listing = try await result.value
        #expect(listing.folder == Data("/real/source".utf8))
        #expect(listing.entries.count == 1)
        #expect(listing.entries[0].isLink)
        await files.close()
    }

    @Test func inconsistentListingNumbersAreAskedOnceMore() async throws {
        let calls = Mutex(0)
        let server = FakeFileServer(nonce: nonce) { _, request in
            let call = calls.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return listingResponse(request, entries: [entry("a"), entry("b")], mismatch: call == 0)
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server)
        let listing = try await result.value
        #expect(listing.entries.map(\.text) == ["a", "b"])
        #expect(calls.withLock { $0 } == 2)
        #expect(server.connectionCount == 1)
        await files.close()
    }

    @Test func inconsistentListingNumbersTwiceFailWithoutAnotherSession() async throws {
        let calls = Mutex(0)
        let server = FakeFileServer(nonce: nonce) { _, request in
            calls.withLock { $0 += 1 }
            return listingResponse(request, entries: [entry("a"), entry("b")], mismatch: true)
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server)
        let error = await failure(result)
        #expect((error as? WorkspaceFilesError) == .damaged)
        #expect(calls.withLock { $0 } == 2)
        #expect(server.connectionCount == 1)
        await files.close()
    }

    @Test func deniedListingPreservesTheFailure() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [], end: .denied, detail: "no")
        }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server)
        let error = await failure(result)
        #expect((error as? FileFailure)?.end == .denied)
        #expect((error as? FileFailure)?.detail == "no")
        await files.close()
    }

    @Test func findEscapesPatternAndKeepsAnswerOrder() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("z"), entry("a")], pwd: nil)
        }
        let files = makeFiles(server)
        let result = Task { try await files.find(path, "a*b?[c]\\d") }
        try await start(server)
        let listing = try await result.value
        #expect(listing.entries.map(\.text) == ["z", "a"])
        let request = fields(try #require(requests(server).last))
        let pattern = try #require(Data(base64Encoded: request[4]))
        #expect(String(decoding: pattern, as: UTF8.self) == "*a\\*b\\?\\[c]\\\\d*")
        #expect(listing.folder == path)
        await files.close()
    }

    @Test func lostOldSessionIsReplacedAndRequestIsRepeatedOnce() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let first = Task { try await files.list(path) }
        try await start(server)
        _ = try await first.value
        server.setResponder { _, _ in [] }
        let second = Task { try await files.list(path) }
        try await waitForRequests(server, 2)
        server.cut()
        server.setResponder { _, request in listingResponse(request, entries: [entry("a")]) }
        try await start(server, connection: 2)
        _ = try await second.value
        #expect(server.connectionCount == 2)
        #expect(requests(server).count == 3)
        await files.close()
    }

    @Test func twoRequestsOnLostSessionShareOneReplacement() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let initial = Task { try await files.list(path) }
        try await start(server)
        _ = try await initial.value
        server.setResponder { _, _ in [] }
        let first = Task { try await files.list(path) }
        let second = Task { try await files.list(path) }
        try await waitForRequests(server, 2)
        server.cut()
        server.setResponder { _, request in listingResponse(request, entries: [entry("a")]) }
        try await start(server, connection: 2)
        _ = try await first.value
        _ = try await second.value
        #expect(server.connectionCount == 2)
        await files.close()
    }

    @Test func twentyRequestsOnLostSessionShareOneReplacement() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let initial = Task { try await files.list(path) }
        try await start(server)
        _ = try await initial.value
        server.cut()
        let pending = (0..<20).map { _ in Task { try await files.list(path) } }
        try await start(server, connection: 2)
        for task in pending {
            _ = try await task.value
        }
        #expect(server.connectionCount == 2)
        await files.close()
    }

    @Test func failureOnReplacementSessionIsNotRepeated() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let first = Task { try await files.list(path) }
        try await start(server)
        _ = try await first.value
        server.setResponder { _, _ in [] }
        let second = Task { try await files.list(path) }
        try await waitForRequests(server, 2)
        server.cut()
        try await start(server, connection: 2)
        try await waitForRequests(server, 3)
        server.cut()
        let error = await failure(second)
        #expect((error as? FileSessionError) == .connectionLost)
        #expect(server.connectionCount == 2)
        #expect(requests(server).count == 3)
        await files.close()
    }

    @Test func unavailableToolsAreNotRetried() async throws {
        let server = FakeFileServer(nonce: nonce) { _, _ in [] }
        let files = makeFiles(server)
        let result = Task { try await files.list(path) }
        try await start(server, missing: true)
        let error = await failure(result)
        #expect((error as? FileSessionError) == .unavailable(tool: "stat"))
        #expect(server.connectionCount == 1)
        await files.close()
    }

    @Test func cancellationClosesSessionAndNextRequestOpensAnother() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            if request[1] == "find" { return [] }
            return listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let finding = Task { try await files.find(path, "a") }
        try await start(server)
        try await waitForRequests(server, 1)
        finding.cancel()
        let cancellation = await failure(finding)
        #expect(cancellation is CancellationError)
        let listing = Task { try await files.list(path) }
        try await start(server, connection: 2)
        _ = try await listing.value
        #expect(server.connectionCount == 2)
        await files.close()
    }

    @Test func closeLetsLaterRequestOpenNewSession() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            listingResponse(request, entries: [entry("a")])
        }
        let files = makeFiles(server)
        let first = Task { try await files.list(path) }
        try await start(server)
        _ = try await first.value
        await files.close()
        let second = Task { try await files.list(path) }
        try await start(server, connection: 2)
        _ = try await second.value
        #expect(server.connectionCount == 2)
        await files.close()
    }

    @Test func readAcceptsLimitAndRejectsLargerStatedSize() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at": return atResponse(request, size: 6)
            case "read": return readResponse(request, data: Data("hello\n".utf8))
            default: return []
            }
        }
        let files = makeFiles(server)
        let result = Task { try await files.read(path, limit: 6) }
        try await start(server)
        #expect(try await result.value == Data("hello\n".utf8))

        let otherServer = FakeFileServer(nonce: nonce) { _, request in
            request[1] == "at" ? atResponse(request, size: 7) : []
        }
        let other = makeFiles(otherServer)
        let failureTask = Task { try await other.read(path, limit: 6) }
        try await start(otherServer)
        let error = await failure(failureTask)
        #expect((error as? WorkspaceFilesError) == .tooLarge)
        #expect(requests(otherServer).count == 1)
        await files.close()
        await other.close()
    }

    @Test func readUsesLinkTargetSizeAndStopsIfMoreBytesArrive() async throws {
        let server = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at": return atResponse(request, size: 9, link: true, targetSize: 6)
            case "read": return readResponse(request, data: Data("hello\n".utf8))
            default: return []
            }
        }
        let files = makeFiles(server)
        let result = Task { try await files.read(path, limit: 6) }
        try await start(server)
        #expect(try await result.value == Data("hello\n".utf8))

        let otherServer = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at": return atResponse(request, size: 5)
            case "read": return readResponse(request, data: Data("hello\n".utf8))
            default: return []
            }
        }
        let other = makeFiles(otherServer)
        let failureTask = Task { try await other.read(path, limit: 5) }
        try await start(otherServer)
        let error = await failure(failureTask)
        #expect((error as? WorkspaceFilesError) == .tooLarge)
        await files.close()
        await other.close()
    }

    @Test func downloadWritesThreeBlocksReportsProgressAndVerifiesChecksum() async throws {
        let blocks = [
            Data((0..<262_144).map { UInt8($0 % 251) }),
            Data((0..<262_144).map { UInt8($0 % 239) }),
            Data([1, 2, 3]),
        ]
        let total = blocks.reduce(Int64(0)) { $0 + Int64($1.count) }
        let atCalls = Mutex(0)
        let server = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at":
                atCalls.withLock { $0 += 1 }
                return atResponse(request, size: total)
            case "read":
                return readResponse(request, data: blocks[Int(request[4])!])
            case "sum":
                var checksum = Cksum()
                for block in blocks { checksum.update(block) }
                return sumResponse(request, sum: checksum.result())
            default: return []
            }
        }
        let files = makeFiles(server)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("download-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let progress = Mutex<[(Int64, Int64)]>([])
        let result = Task {
            try await files.download(path, to: url) { done, all in
                progress.withLock { $0.append((done, all)) }
            }
        }
        try await start(server)
        try await result.value
        #expect(try Data(contentsOf: url) == blocks.reduce(into: Data()) { $0.append($1) })
        #expect(progress.withLock { $0.map { [$0.0, $0.1] } } == [
            [0, total],
            [262_144, total], [524_288, total], [total, total],
        ])
        #expect(requests(server).map { fields($0)[1] } == ["at", "read", "read", "read", "at", "sum"])
        #expect(atCalls.withLock { $0 } == 2)
        await files.close()
    }

    @Test func downloadRejectsChangedDateAndWrongChecksum() async throws {
        for changedDate in [true, false] {
            let atCalls = Mutex(0)
            let server = FakeFileServer(nonce: nonce) { _, request in
                switch request[1] {
                case "at":
                    let call = atCalls.withLock { value -> Int in
                        defer { value += 1 }
                        return value
                    }
                    return atResponse(
                        request, size: 0, modified: changedDate && call == 1 ? 2 : 1
                    )
                case "read": return readResponse(request, data: Data())
                case "sum": return sumResponse(request, sum: changedDate ? "4294967295 0" : "1 0")
                default: return []
                }
            }
            let files = makeFiles(server)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("download-\(UUID().uuidString)")
            let result = Task {
                try await files.download(path, to: url) { _, _ in }
            }
            try await start(server)
            let error = await failure(result)
            #expect((error as? WorkspaceFilesError) == .changed)
            await files.close()
            try? FileManager.default.removeItem(at: url)
        }
    }

    @Test func aDownloadStopsWhenTheFileGetsLongerThanItWas() async throws {
        let block = Data(repeating: 1, count: 262_144)
        let server = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at": atResponse(request, size: Int64(block.count))
            // Never the short block that ends a file.
            case "read": readResponse(request, data: block)
            default: []
            }
        }
        let files = makeFiles(server)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("download-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = Task {
            try await files.download(path, to: url) { _, _ in }
        }
        try await start(server)
        let error = await failure(result)
        #expect((error as? WorkspaceFilesError) == .changed)
        #expect(requests(server).map { fields($0)[1] } == ["at", "read", "read"])
        #expect(try Data(contentsOf: url).count == block.count)
        await files.close()
    }

    @Test func downloadDoesNotContinueFromMiddleAfterLostSession() async throws {
        let blocks = [Data(repeating: 1, count: 262_144), Data([2])]
        let total = blocks.reduce(Int64(0)) { $0 + Int64($1.count) }
        let reads = Mutex(0)
        let server = FakeFileServer(nonce: nonce) { _, request in
            switch request[1] {
            case "at": return atResponse(request, size: total)
            case "read":
                let read = reads.withLock { value -> Int in
                    defer { value += 1 }
                    return value
                }
                return read == 1 ? [] : readResponse(request, data: blocks[read])
            default: return []
            }
        }
        let files = makeFiles(server)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("download-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = Task {
            try await files.download(path, to: url) { _, _ in }
        }
        try await start(server)
        try await waitForRequests(server, 3)
        server.cut()
        let error = await failure(result)
        #expect((error as? FileSessionError) == .connectionLost)
        #expect(server.connectionCount == 1)
        #expect(reads.withLock { $0 } == 2)
        await files.close()
    }

    @Test func closeFailsRunningRequestWithoutReopeningIt() async throws {
        let server = FakeFileServer(nonce: nonce) { _, _ in [] }
        let files = makeFiles(server)
        let running = Task { try await files.list(path) }
        try await start(server)
        try await waitForRequests(server, 1)
        await files.close()
        let error = await failure(running)
        #expect((error as? FileSessionError) == .connectionLost)
        #expect(server.connectionCount == 1)
        server.setResponder { _, request in listingResponse(request, entries: [entry("a")]) }
        let later = Task { try await files.list(path) }
        try await start(server, connection: 2)
        _ = try await later.value
        #expect(server.connectionCount == 2)
        await files.close()
    }
}
