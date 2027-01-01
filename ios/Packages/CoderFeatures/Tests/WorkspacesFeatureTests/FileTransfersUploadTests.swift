import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

private let uploadTestNonce = "0123456789abcdef"
private let uploadTestFolder = Data("/work/app".utf8)
private let uploadTestLoad = "0123456789abcdef load\n"
private let uploadTestReady = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

@MainActor
@Suite("Workspace uploads")
struct FileTransfersUploadTests {
    nonisolated private func makeChanges(_ server: FakeFileServer) -> FileChanges {
        FileChanges {
            FileSession(
                connector: server.connector, agentID: "agent", script: Data("script".utf8),
                nonce: uploadTestNonce
            )
        }
    }

    nonisolated private func start(_ server: FakeFileServer) async throws {
        try #require(await server.wait(for: { server.connectionCount >= 1 }))
        server.open()
        server.send(uploadTestLoad)
        server.send(uploadTestReady)
    }

    nonisolated private func requests(_ server: FakeFileServer) -> [String] {
        server.sent.filter { $0.hasPrefix("\(uploadTestNonce)-") }
    }

    nonisolated private func saves(_ server: FakeFileServer) -> [String] {
        requests(server).filter { uploadFields($0)[1] == "save" }
    }

    nonisolated private func waitForRequests(_ server: FakeFileServer, _ count: Int) async throws {
        try #require(await server.wait(for: { requests(server).count >= count }))
    }

    nonisolated private func waitForSaves(_ server: FakeFileServer, _ count: Int) async throws {
        try #require(await server.wait(for: { saves(server).count >= count }))
    }

    nonisolated private func waitFor(
        _ server: FakeFileServer, _ condition: @escaping @Sendable () -> Bool
    ) async throws {
        let arrived = await server.wait(for: condition)
        try #require(arrived)
    }

    nonisolated private func singleSave(_ server: FakeFileServer) throws -> String {
        try #require(saves(server).first)
    }

    nonisolated private func source(_ bytes: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try bytes.write(to: url)
        return url
    }

    nonisolated private func uploadServer(
        _ bytes: Data = Data("abc".utf8), saveEnds: [FileEnd] = [],
        onSave: (@Sendable (Int, String) -> [String]?)? = nil
    ) -> FakeFileServer {
        let endings = Mutex(saveEnds)
        let count = Mutex(0)
        var checksum = Cksum()
        checksum.update(bytes)
        let sum = checksum.result()
        return FakeFileServer(nonce: uploadTestNonce) { operation, fields in
            let id = fields[0]
            switch operation {
            case "new": return [uploadEnding(id)]
            case "part": return ["\(id) go", uploadEnding(id)]
            case "check": return ["\(id) sum \(sum)", uploadEnding(id)]
            case "save":
                let number = count.withLock { value -> Int in
                    value += 1
                    return value
                }
                if let onSave, let lines = onSave(number, id) { return lines }
                let end = endings.withLock { $0.isEmpty ? .ok : $0.removeFirst() }
                return [uploadEnding(id, end)]
            default: return []
            }
        }
    }

    private func startUpload(_ transfers: FileTransfers, _ server: FakeFileServer, url: URL) {
        transfers.upload(
            url, name: "file.txt", to: uploadTestFolder,
            place: FileTransfers.UploadPlace(
                workspace: "workspace", agent: "agent", workspaceName: "workspace", agentName: "agent"
            ),
            owner: NSObject(), changes: makeChanges(server)
        )
    }

    private func makeUpload(
        _ server: FakeFileServer, bytes: Data = Data("abc".utf8),
        owner: AnyObject = NSObject(), name: String = "file.txt", starts: Bool = true
    ) async throws -> (FileTransfers, URL) {
        let transfers = FileTransfers(folder: temporaryFolder())
        let url = try source(bytes)
        transfers.upload(
            url, name: name, to: uploadTestFolder,
            place: FileTransfers.UploadPlace(
                workspace: "workspace", agent: "agent", workspaceName: "workspace", agentName: "agent"
            ),
            owner: owner, changes: makeChanges(server)
        )
        if starts { try await start(server) }
        return (transfers, url)
    }

    private func closeUpload(_ transfers: FileTransfers, _ url: URL) {
        transfers.close()
        try? FileManager.default.removeItem(at: url)
    }

    private func waitDone(_ transfers: FileTransfers) async {
        await until {
            if case .done? = transfers.current?.state { return true }
            return false
        }
    }

    private func waitFailed(_ transfers: FileTransfers) async {
        await until {
            if case .failed? = transfers.current?.state { return true }
            return false
        }
    }

    private func waitAsking(_ transfers: FileTransfers, _ end: FileEnd? = nil) async {
        await until {
            guard case .asking(let actual)? = transfers.current?.state else { return false }
            return end == nil || actual == end
        }
    }

    private func waitCurrentNull(_ transfers: FileTransfers) async {
        await until { transfers.current == nil }
    }

    nonisolated private func atResponse(_ request: [String], size: Int64) -> [String] {
        guard let path = Data(base64Encoded: request[2]) else { return [] }
        var names = path
        names.append(0)
        let stats = "81a4 \(size) 1\n"
        return [
            "\(request[0]) names \(names.base64EncodedString())",
            "\(request[0]) kinds f",
            "\(request[0]) stats \(Data(stats.utf8).base64EncodedString())",
            "\(request[0]) end ok ",
        ]
    }

    @Test func keepBothNamesUseRawBytesAndLastEnding() {
        let cases = [
            "a.txt": "a (1).txt", "a.tar.gz": "a.tar (1).gz", ".env": ".env (1)",
            ".bashrc": ".bashrc (1)", ".a.txt": ".a (1).txt", "README": "README (1)",
            "a.": "a. (1)",
        ]
        for (original, expected) in cases {
            #expect(keepBothName(Data(original.utf8), 1) == Data(expected.utf8))
        }
        let original = Data([0xff, 97, 46, 116])
        let expected = Data([0xff, 97, 32, 40, 49, 41, 46, 116])
        #expect(keepBothName(original, 1) == expected)
    }

    @Test func uploadSendsOnceReportsProgressAndFinishes() async throws {
        let bytes = Data("abc".utf8)
        let server = uploadServer(bytes)
        let (transfers, url) = try await makeUpload(server, bytes: bytes)
        defer { closeUpload(transfers, url) }
        await waitDone(transfers)
        #expect(transfers.current?.purpose == .upload)
        #expect(transfers.current?.done == 3)
        #expect(transfers.current?.total == 3)
        #expect(requests(server).map { uploadFields($0)[1] } == ["new", "part", "check", "save"])
        #expect(uploadFields(try singleSave(server))[4] == "new")
    }

    @Test func existsThenReplaceKeepBothOrCancel() async throws {
        for answer in ["replace", "keepBoth", "cancel"] {
            let server = uploadServer(saveEnds: [.exists, .ok])
            let (transfers, url) = try await makeUpload(server)
            defer { closeUpload(transfers, url) }
            await waitAsking(transfers, .exists)
            #expect(saves(server).count == 1)
            #expect(uploadFields(try singleSave(server))[4] == "new")
            if answer == "replace" {
                transfers.replace()
            } else if answer == "keepBoth" {
                transfers.keepBoth()
            } else {
                transfers.cancel()
            }
            if answer == "cancel" {
                await waitCurrentNull(transfers)
                try await waitFor(server) { server.sent.contains("q quit\n") }
                #expect(saves(server).count == 1)
            } else {
                await waitDone(transfers)
                #expect(saves(server).count == 2)
                #expect(uploadFields(saves(server)[1])[4] == (answer == "replace" ? "replace" : "new"))
                if answer == "keepBoth" { #expect(transfers.current?.name == "file (1).txt") }
            }
        }
    }

    @Test func unusualNameAsksBeforeAnythingIsSent() async throws {
        for name in [".npmrc", "re\u{202E}port.txt"] {
            let server = uploadServer(saveEnds: [.exists, .ok])
            let (transfers, url) = try await makeUpload(server, name: name, starts: false)
            defer { closeUpload(transfers, url) }
            await waitAsking(transfers, .name)
            transfers.keepBoth()
            transfers.replace()
            try await Task.sleep(for: .milliseconds(50))
            #expect(server.connectionCount == 0)
            transfers.confirmName()
            try await start(server)
            await waitAsking(transfers, .exists)
            transfers.replace()
            await waitDone(transfers)
            #expect(transfers.current?.name == name)
        }

        let server = uploadServer()
        let (transfers, url) = try await makeUpload(server, name: ".npmrc", starts: false)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .name)
        transfers.cancel()
        await waitCurrentNull(transfers)
        #expect(server.connectionCount == 0)
    }

    @Test func linkAllowsKeepBothButNotReplace() async throws {
        let server = uploadServer(saveEnds: [.link, .ok])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .link)
        transfers.replace()
        try await Task.sleep(for: .milliseconds(50))
        #expect(saves(server).count == 1)
        if case .asking(.link)? = transfers.current?.state {} else {
            Issue.record("Expected the link question to remain open")
        }
        transfers.keepBoth()
        await waitDone(transfers)
        #expect(saves(server).count == 2)
        #expect(uploadFields(saves(server)[1])[4] == "new")
        #expect(transfers.current?.name == "file (1).txt")
    }

    @Test func keepBothTriesConsecutiveTakenNames() async throws {
        let server = uploadServer(saveEnds: [.exists, .exists, .exists, .exists, .ok])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.keepBoth()
        await waitDone(transfers)
        #expect(savedNames(server) == ["file.txt", "file (1).txt", "file (2).txt", "file (3).txt", "file (4).txt"])
        #expect(saves(server).allSatisfy { uploadFields($0)[4] == "new" })
    }

    @Test func twoAnswersWhileSavingSendOneSave() async throws {
        let secondID = Mutex<String?>(nil)
        let server = uploadServer(saveEnds: [.exists], onSave: { number, id in
            if number == 1 { return nil }
            secondID.withLock { $0 = id }
            return []
        })
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.replace()
        transfers.keepBoth()
        transfers.replace()
        try await waitForSaves(server, 2)
        let id = try #require(secondID.withLock { $0 })
        server.send(uploadEnding(id) + "\n")
        await waitDone(transfers)
        #expect(saves(server).count == 2)
    }

    @Test func cancelWhileSendingDiscards() async throws {
        let requestID = Mutex<String?>(nil)
        let server = FakeFileServer(nonce: uploadTestNonce) { _, fields in
            if fields[1] == "new" { requestID.withLock { $0 = fields[0] } }
            return []
        }
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        try await waitFor(server) { requestID.withLock { $0 != nil } }
        transfers.cancel()
        let id = try #require(requestID.withLock { $0 })
        server.send(uploadEnding(id) + "\n")
        await waitCurrentNull(transfers)
        try await waitFor(server) { server.sent.contains("q quit\n") }
        #expect(saves(server).isEmpty)
    }

    @Test func cancelWhileAskingDiscardsWithoutAnotherSave() async throws {
        let server = uploadServer(saveEnds: [.exists])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.cancel()
        await waitCurrentNull(transfers)
        try await waitFor(server) { server.sent.contains("q quit\n") }
        #expect(saves(server).count == 1)
    }

    @Test func cancelWhileSavingDiscards() async throws {
        let secondID = Mutex<String?>(nil)
        let server = uploadServer(saveEnds: [.exists], onSave: { number, id in
            if number == 1 { return nil }
            secondID.withLock { $0 = id }
            return []
        })
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.replace()
        try await waitForSaves(server, 2)
        let id = try #require(secondID.withLock { $0 })
        transfers.cancel()
        server.send(uploadEnding(id) + "\n")
        await waitCurrentNull(transfers)
        try await waitFor(server) { server.sent.contains("q quit\n") }
        #expect(saves(server).count == 2)
    }

    @Test func lostConnectionFailsSending() async throws {
        let server = FakeFileServer(nonce: uploadTestNonce) { _, _ in [] }
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        try await waitForRequests(server, 1)
        server.cut()
        await waitFailed(transfers)
        if case .failed? = transfers.current?.state {} else { Issue.record("Expected a failed upload") }
    }

    @Test func lostConnectionWhileAskingFailsAfterAnswer() async throws {
        let server = uploadServer(saveEnds: [.exists])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        server.cut()
        transfers.keepBoth()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect(error is FileSessionError)
        #expect(!(error is ChangeUnknown))
        #expect(saves(server).count == 1)
    }

    @Test func lostConnectionWhileSavingIsUnknown() async throws {
        let secondID = Mutex<String?>(nil)
        let server = uploadServer(saveEnds: [.exists], onSave: { number, id in
            if number == 1 { return nil }
            secondID.withLock { $0 = id }
            return []
        })
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.replace()
        try await waitForSaves(server, 2)
        _ = try #require(secondID.withLock { $0 })
        server.cut()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect(error is ChangeUnknown)
    }

    @Test func backgroundExpiryWhileSavingIsUnknown() async throws {
        let server = uploadServer(onSave: { _, _ in [] })
        let time = FakeBackgroundTime()
        let transfers = FileTransfers(folder: temporaryFolder()) { onExpire in
            time.begin("file", onExpire)
        }
        let url = try source(Data("abc".utf8))
        defer { closeUpload(transfers, url) }
        startUpload(transfers, server, url: url)
        try await start(server)
        try await waitForSaves(server, 1)
        time.expire()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect(error is ChangeUnknown)
        #expect(saves(server).count == 1)
    }

    @Test func uploadIsRefusedWhileDownloadRuns() async throws {
        let downloadServer = FakeFileServer(nonce: uploadTestNonce) { _, fields in
            fields[1] == "at" ? atResponse(fields, size: 1) : []
        }
        let transfers = FileTransfers(folder: temporaryFolder())
        defer { transfers.close() }
        let owner = NSObject()
        let files = WorkspaceFiles {
            FileSession(
                connector: downloadServer.connector, agentID: "agent", script: Data("script".utf8),
                nonce: uploadTestNonce
            )
        }
        transfers.start(Data("/work/app/file.txt".utf8), name: "download.txt", purpose: .save, owner: owner, files: files)
        try await start(downloadServer)
        try await waitForRequests(downloadServer, 2)
        let downloadID = transfers.current?.id
        let uploadServer = uploadServer()
        let url = try source(Data("abc".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        transfers.upload(
            url, name: "file.txt", to: uploadTestFolder,
            place: FileTransfers.UploadPlace(
                workspace: "workspace", agent: "agent", workspaceName: "workspace", agentName: "agent"
            ),
            owner: owner, changes: makeChanges(uploadServer)
        )
        #expect(transfers.current?.id == downloadID)
        #expect(uploadServer.connectionCount == 0)
        transfers.cancel()
    }

    @Test func pageCloseLeavesAskingUploadPending() async throws {
        let server = uploadServer(saveEnds: [.exists])
        let owner = NSObject()
        let (transfers, url) = try await makeUpload(server, owner: owner)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        let id = transfers.current?.id
        transfers.pageClosed(owner: owner)
        #expect(transfers.current?.id == id)
        if case .asking(.exists)? = transfers.current?.state {} else {
            Issue.record("Expected the upload question to remain open")
        }
        #expect(!server.sent.contains("q quit\n"))
        transfers.cancel()
        await waitCurrentNull(transfers)
    }

    @Test func successfulUploadRefreshesOnlyMatchingListener() async throws {
        let server = uploadServer()
        let transfers = FileTransfers(folder: temporaryFolder())
        defer { transfers.close() }
        let matching = Mutex(0)
        let other = Mutex(0)
        let stopped = Mutex(0)
        let id = transfers.listen(workspace: "workspace", agent: "agent") {
            matching.withLock { $0 += 1 }
        }
        _ = transfers.listen(workspace: "other", agent: "agent") {
            other.withLock { $0 += 1 }
        }
        let stoppedID = transfers.listen(workspace: "workspace", agent: "agent") {
            stopped.withLock { $0 += 1 }
        }
        transfers.stopListening(stoppedID)
        let url = try source(Data("abc".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        startUpload(transfers, server, url: url)
        try await start(server)
        await waitDone(transfers)
        #expect(matching.withLock { $0 } == 1)
        #expect(other.withLock { $0 } == 0)
        #expect(stopped.withLock { $0 } == 0)
        transfers.stopListening(id)
    }

    @Test func failedReplaceIsNotSentAgain() async throws {
        let server = uploadServer(saveEnds: [.exists, .failed])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.replace()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect((error as? FileFailure)?.end == .failed)
        #expect(saves(server).count == 2)
        let count = requests(server).count
        try await Task.sleep(for: .milliseconds(50))
        #expect(requests(server).count == count)
    }

    @Test func fileEndingBeforeAnnouncedSizeIsNotSaved() async throws {
        let server = uploadServer(saveEnds: [.exists])
        server.holdAnswers()
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        try await waitForRequests(server, 1)
        try Data("ab".utf8).write(to: url)
        server.releaseAnswers()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect(error is SourceFailed)
        #expect(requests(server).map { uploadFields($0)[1] } == ["new", "part"])
    }

    @Test func fileLongerThanAnnouncedSizeIsSaved() async throws {
        let server = uploadServer(Data("abc".utf8))
        server.holdAnswers()
        let (transfers, url) = try await makeUpload(server, bytes: Data("ab".utf8))
        defer { closeUpload(transfers, url) }
        try await waitForRequests(server, 1)
        try Data("abc".utf8).write(to: url)
        server.releaseAnswers()
        await waitDone(transfers)
    }

    @Test func replacedFileThatIsGoneIsSavedAsNew() async throws {
        let server = uploadServer(saveEnds: [.exists, .gone, .ok])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.replace()
        await waitDone(transfers)
        #expect(saves(server).map { uploadFields($0)[4] } == ["new", "replace", "new"])
        #expect(Set(savedNames(server)).count == 1)
    }

    @Test func keepBothNeverReplaces() async throws {
        let server = uploadServer(saveEnds: [.exists, .exists, .ok])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.keepBoth()
        await waitDone(transfers)
        #expect(saves(server).count == 3)
        #expect(saves(server).allSatisfy { uploadFields($0)[4] == "new" })
    }

    @Test func ninetyNineTakenNumbersEndAsFailed() async throws {
        let server = uploadServer(saveEnds: Array(repeating: .exists, count: 100))
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.keepBoth()
        await waitFailed(transfers)
        guard case .failed(let error)? = transfers.current?.state else {
            Issue.record("Expected a failed upload")
            return
        }
        #expect((error as? FileFailure)?.end == .exists)
        #expect(saves(server).count == 100)
    }

    @Test func linkOnNumberedNameAsksAgain() async throws {
        let server = uploadServer(saveEnds: [.exists, .link, .ok])
        let (transfers, url) = try await makeUpload(server)
        defer { closeUpload(transfers, url) }
        await waitAsking(transfers, .exists)
        transfers.keepBoth()
        await waitAsking(transfers, .link)
        #expect(transfers.current?.name == "file (1).txt")
        #expect(saves(server).count == 2)
        transfers.replace()
        try await Task.sleep(for: .milliseconds(50))
        if case .asking(.link)? = transfers.current?.state {} else {
            Issue.record("Expected the numbered link question to remain open")
        }
        #expect(saves(server).count == 2)
        transfers.keepBoth()
        await waitDone(transfers)
        #expect(savedNames(server) == ["file.txt", "file (1).txt", "file (2).txt"])
    }

    @Test func uncertainAndCanceledSavesRefreshMatchingListener() async throws {
        for cancelWhileSaving in [false, true] {
            let secondID = Mutex<String?>(nil)
            let server = uploadServer(saveEnds: [.exists], onSave: { number, id in
                if number == 1 { return nil }
                secondID.withLock { $0 = id }
                return []
            })
            let (transfers, url) = try await makeUpload(server)
            defer { closeUpload(transfers, url) }
            let changed = Mutex(0)
            _ = transfers.listen(workspace: "workspace", agent: "agent") {
                changed.withLock { $0 += 1 }
            }
            await waitAsking(transfers, .exists)
            transfers.replace()
            try await waitForSaves(server, 2)
            let id = try #require(secondID.withLock { $0 })
            if cancelWhileSaving {
                transfers.cancel()
                server.send(uploadEnding(id) + "\n")
                await waitCurrentNull(transfers)
            } else {
                server.cut()
                await waitFailed(transfers)
            }
            await until { changed.withLock { $0 } == 1 }
        }
    }

    nonisolated private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    nonisolated private func savedNames(_ server: FakeFileServer) -> [String] {
        saves(server).map { request in
            guard let data = Data(base64Encoded: uploadFields(request)[3]) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }
}

private func uploadFields(_ text: String) -> [String] {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
}

private func uploadEnding(_ id: String, _ end: FileEnd = .ok) -> String {
    "\(id) end \(end.rawValue) "
}
