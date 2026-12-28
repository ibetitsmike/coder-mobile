import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

private let transferNonce = "0123456789abcdef"
private let transferPath = Data("/work/app/file".utf8)
private let transferLoad = "0123456789abcdef load\n"
private let transferReady = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

private final class SessionList: Sendable {
    let values = Mutex<[FileSession]>([])
}

@MainActor
@Suite("File transfers")
struct FileTransfersTests {
    private func makeFiles(
        _ server: FakeFileServer, sessions: SessionList? = nil
    ) -> WorkspaceFiles {
        WorkspaceFiles {
            let session = FileSession(
                connector: server.connector, agentID: "agent", script: Data("script".utf8),
                nonce: transferNonce
            )
            sessions?.values.withLock { $0.append(session) }
            return session
        }
    }

    nonisolated private func startServer(_ server: FakeFileServer, connection: Int = 1) async throws {
        let connected = await server.wait { server.connectionCount >= connection }
        try #require(connected)
        server.open()
        server.send(transferLoad)
        server.send(transferReady)
    }

    nonisolated private func requests(_ server: FakeFileServer) -> [String] {
        server.sent.filter { $0.hasPrefix("\(transferNonce)-") }
    }

    nonisolated private func waitForRequests(_ server: FakeFileServer, _ count: Int) async throws {
        let arrived = await server.wait { requests(server).count >= count }
        try #require(arrived)
    }

    private func waitForReady(_ transfers: FileTransfers) async {
        await until {
            if case .ready? = transfers.current?.state { return true }
            return false
        }
    }

    private func waitForFailure(_ transfers: FileTransfers) async {
        await until {
            if case .failed? = transfers.current?.state { return true }
            return false
        }
    }

    nonisolated private func waitForClose(_ session: FileSession) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if await session.isClosed { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        try #require(await session.isClosed)
    }

    nonisolated private func atResponse(_ request: [String], size: Int64, modified: Int64 = 1) -> [String] {
        guard let path = Data(base64Encoded: request[2]) else { return [] }
        var names = path
        names.append(0)
        let stats = "81a4 \(size) \(modified)\n"
        return [
            "\(request[0]) names \(names.base64EncodedString())",
            "\(request[0]) kinds f",
            "\(request[0]) stats \(Data(stats.utf8).base64EncodedString())",
            "\(request[0]) end ok ",
        ]
    }

    nonisolated private func readResponse(_ request: [String], data: Data) -> [String] {
        ["\(request[0]) data \(data.base64EncodedString())", "\(request[0]) end ok "]
    }

    nonisolated private func sumResponse(_ request: [String], sum: String) -> [String] {
        ["\(request[0]) sum \(sum)", "\(request[0]) end ok "]
    }

    private func responder(data: Data, changed: Bool = false) -> FakeFileServer.Responder {
        let atCalls = Mutex(0)
        return { _, request in
            switch request[1] {
            case "at":
                let call = atCalls.withLock { value -> Int in
                    defer { value += 1 }
                    return value
                }
                return atResponse(
                    request, size: Int64(data.count), modified: changed && call == 1 ? 2 : 1
                )
            case "read":
                let block = Int(request[4])!
                let start = block * 262_144
                let end = min(start + 262_144, data.count)
                return readResponse(request, data: data.subdata(in: start..<end))
            case "sum":
                var checksum = Cksum()
                checksum.update(data)
                return sumResponse(request, sum: checksum.result())
            default:
                return []
            }
        }
    }

    private func onlyTarget(in folder: URL, named name: String) throws -> URL {
        let directories = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        )
        return try #require(directories.first).appending(path: name)
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    @Test func progressAndReadyContainDownloadedBytes() async throws {
        let data = Data((0..<300_000).map { UInt8($0 % 251) })
        let server = FakeFileServer(nonce: transferNonce, responder: responder(data: data))
        let sessions = SessionList()
        let files = makeFiles(server, sessions: sessions)
        let transfers = FileTransfers(folder: folder())
        defer { transfers.close() }
        transfers.start(transferPath, name: "file.txt", purpose: .save, owner: NSObject(), files: files)
        try await startServer(server)
        await waitForReady(transfers)
        switch transfers.current?.state {
        case .ready(let url)?:
            #expect(try Data(contentsOf: url) == data)
        default:
            Issue.record("Expected a ready transfer")
        }
        #expect(transfers.current?.done == Int64(data.count))
        #expect(transfers.current?.total == Int64(data.count))
        let session = try #require(sessions.values.withLock { $0.first })
        #expect(await session.isClosed)
    }

    @Test func cancelDuringHeldReadDeletesFileAndClosesSession() async throws {
        let data = Data("payload".utf8)
        let server = FakeFileServer(nonce: transferNonce) { _, request in
            if request[1] == "at" { return atResponse(request, size: Int64(data.count)) }
            return []
        }
        let sessions = SessionList()
        let files = makeFiles(server, sessions: sessions)
        let folder = folder()
        let transfers = FileTransfers(folder: folder)
        defer { transfers.close() }
        transfers.start(transferPath, name: "file.txt", purpose: .save, owner: NSObject(), files: files)
        try await startServer(server)
        try await waitForRequests(server, 2)
        let target = try onlyTarget(in: folder, named: "file.txt")
        #expect(FileManager.default.fileExists(atPath: target.path))
        transfers.cancel()
        #expect(transfers.current == nil)
        #expect(!FileManager.default.fileExists(atPath: target.path))
        let session = try #require(sessions.values.withLock { $0.first })
        try await waitForClose(session)
        #expect(await session.isClosed)
    }

    @Test func changedFileFailsAndLeavesNoFile() async throws {
        let server = FakeFileServer(
            nonce: transferNonce, responder: responder(data: Data("payload".utf8), changed: true)
        )
        let files = makeFiles(server)
        let folder = folder()
        let transfers = FileTransfers(folder: folder)
        defer { transfers.close() }
        transfers.start(transferPath, name: "file.txt", purpose: .save, owner: NSObject(), files: files)
        let id = try #require(transfers.current?.id)
        let target = folder.appending(path: id.uuidString).appending(path: "file.txt")
        try await startServer(server)
        try await waitForRequests(server, 2)
        await waitForFailure(transfers)
        #expect(!FileManager.default.fileExists(atPath: target.path))
        switch transfers.current?.state {
        case .failed(let error)?:
            #expect((error as? WorkspaceFilesError) == .changed)
        default:
            Issue.record("Expected a changed-file failure")
        }
    }

    @Test func secondStartWhileRunningIsIgnored() async throws {
        let data = Data("payload".utf8)
        let server = FakeFileServer(nonce: transferNonce) { _, request in
            if request[1] == "at" { return atResponse(request, size: Int64(data.count)) }
            return []
        }
        let files = makeFiles(server)
        let transfers = FileTransfers(folder: folder())
        defer { transfers.close() }
        let owner = NSObject()
        transfers.start(transferPath, name: "first", purpose: .save, owner: owner, files: files)
        try await startServer(server)
        try await waitForRequests(server, 2)
        let id = transfers.current?.id
        transfers.start(transferPath, name: "second", purpose: .share, owner: owner, files: files)
        #expect(transfers.current?.id == id)
        #expect(transfers.current?.name == "first")
        #expect(server.connectionCount == 1)
        transfers.cancel()
    }

    @Test func startAfterFailureReplacesCurrent() async throws {
        let server = FakeFileServer(nonce: transferNonce) { _, request in
            if request[1] == "at" { return ["\(request[0]) end gone "] }
            return []
        }
        let files = makeFiles(server)
        let transfers = FileTransfers(folder: folder())
        defer { transfers.close() }
        let owner = NSObject()
        transfers.start(transferPath, name: "first", purpose: .save, owner: owner, files: files)
        try await startServer(server)
        await waitForFailure(transfers)
        let firstID = transfers.current?.id
        let data = Data("new".utf8)
        server.setResponder(responder(data: data))
        server.clearSent()
        transfers.start(transferPath, name: "second", purpose: .save, owner: owner, files: files)
        try await startServer(server, connection: 2)
        await waitForReady(transfers)
        #expect(transfers.current?.id != firstID)
        #expect(transfers.current?.name == "second")
        switch transfers.current?.state {
        case .ready(let url)?:
            #expect(try Data(contentsOf: url) == data)
        default:
            Issue.record("Expected the replacement to be ready")
        }
    }

    @Test func pageClosedHandlesShareSaveAndAnotherOwner() async throws {
        let server = FakeFileServer(nonce: transferNonce, responder: responder(data: Data("payload".utf8)))
        let files = makeFiles(server)
        let transfers = FileTransfers(folder: folder())
        defer { transfers.close() }
        let owner = NSObject()
        transfers.start(transferPath, name: "share", purpose: .share, owner: owner, files: files)
        try await startServer(server)
        await waitForReady(transfers)
        let shareID = transfers.current?.id
        var shareURL: URL?
        switch transfers.current?.state {
        case .ready(let url)?: shareURL = url
        default: Issue.record("Expected a ready share")
        }
        transfers.pageClosed(owner: NSObject())
        #expect(transfers.current?.id == shareID)
        transfers.pageClosed(owner: owner)
        #expect(transfers.current == nil)
        #expect(shareURL.map { !FileManager.default.fileExists(atPath: $0.path) } == true)

        server.holdAnswers()
        server.clearSent()
        transfers.start(transferPath, name: "save", purpose: .save, owner: owner, files: files)
        try await startServer(server, connection: 2)
        try await waitForRequests(server, 1)
        let saveID = transfers.current?.id
        transfers.pageClosed(owner: owner)
        #expect(transfers.current?.id == saveID)
        server.releaseAnswers()
        await waitForReady(transfers)
        transfers.pageClosed(owner: owner)
        #expect(transfers.current?.id == saveID)
        transfers.finish()
        #expect(transfers.current == nil)
    }

    @Test func backgroundExpiryFailsConnection() async throws {
        let data = Data("payload".utf8)
        let server = FakeFileServer(nonce: transferNonce) { _, request in
            if request[1] == "at" { return atResponse(request, size: Int64(data.count)) }
            return []
        }
        let files = makeFiles(server)
        let time = FakeBackgroundTime()
        let transfers = FileTransfers(folder: folder()) { onExpire in
            time.begin("file", onExpire)
        }
        defer { transfers.close() }
        transfers.start(transferPath, name: "file", purpose: .save, owner: NSObject(), files: files)
        try await startServer(server)
        try await waitForRequests(server, 2)
        time.expire()
        #expect(!transfers.isBusy)
        #expect(time.ended == 1)
        switch transfers.current?.state {
        case .failed(let error)?:
            #expect((error as? FileSessionError) == .connectionLost)
        default:
            Issue.record("Expected background expiry to fail")
        }
    }

    @Test func initEmptiesFolder() throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "old")
        try Data("old".utf8).write(to: old)
        _ = FileTransfers(folder: folder)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).isEmpty)
    }

    @Test func safeNamesReplaceControlsAndKeepEnding() {
        #expect(safeFileName("") == "file")
        #expect(safeFileName(".") == "file")
        #expect(safeFileName("..") == "file")
        #expect(safeFileName("a/b\u{0}c") == "a_b_c")
        let long = safeFileName(String(repeating: "a", count: 250) + ".txt")
        #expect(long.utf8.count == 200)
        #expect(long.hasSuffix(".txt"))
        #expect(safeFileName(String(repeating: "☃", count: 100)).utf8.count <= 200)
    }
}
