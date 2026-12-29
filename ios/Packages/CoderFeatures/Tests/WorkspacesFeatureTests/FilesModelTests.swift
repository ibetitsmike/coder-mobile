import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

private let filesTestNonce = "0123456789abcdef"
private let filesTestLoad = "0123456789abcdef load\n"
private let filesTestReady = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYWdlbnQ= ZmFsc2U=\n"

private func makeFiles(_ servers: FakeFileServer...) -> WorkspaceFiles {
    let next = Mutex(0)
    return WorkspaceFiles {
        let index = next.withLock { value -> Int in
            defer { value += 1 }
            return value
        }
        let server = servers[min(index, servers.count - 1)]
        return FileSession(
            connector: server.connector, agentID: "agent", script: Data("script".utf8),
            nonce: filesTestNonce
        )
    }
}

private func makeChanges(_ server: FakeFileServer) -> FileChanges {
    FileChanges {
        FileSession(
            connector: server.connector, agentID: "agent", script: Data("script".utf8),
            nonce: filesTestNonce
        )
    }
}

private func startServer(_ server: FakeFileServer, connection: Int = 1) async throws {
    let connected = await server.wait { server.connectionCount >= connection }
    try #require(connected)
    server.open()
    server.send(filesTestLoad)
    server.send(filesTestReady)
}

private func requests(_ server: FakeFileServer) -> [String] {
    server.sent.filter { $0.hasPrefix("\(filesTestNonce)-") }
}

private func waitForRequests(_ server: FakeFileServer, _ count: Int) async throws {
    let arrived = await server.wait { requests(server).count >= count }
    try #require(arrived)
}

private func fields(_ request: String) -> [String] {
    request.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
}

private func entry(
    _ name: String,
    kind: FileKind = .file,
    link: Bool = false
) -> FileEntry {
    FileEntry(
        name: Data(name.utf8), kind: kind, isLink: link, size: 0,
        modified: Date(timeIntervalSince1970: 1)
    )
}

private func listingResponse(
    _ request: [String],
    entries: [FileEntry],
    folder: String? = "/work",
    end: FileEnd = .ok,
    detail: String = ""
) -> [String] {
    let id = request[0]
    var lines: [String] = []
    if let folder {
        lines.append("\(id) pwd \(Data(folder.utf8).base64EncodedString())")
    }
    if end == .ok {
        var names = Data()
        for item in entries {
            names.append(Data("./".utf8))
            names.append(item.name)
            names.append(contentsOf: [0])
        }
        lines.append("\(id) names \(names.base64EncodedString())")
        let kinds = entries.map { item -> String in
            if item.kind == .folder { return item.isLink ? "D" : "d" }
            if item.kind == .file { return item.isLink ? "F" : "f" }
            return item.isLink ? "O" : "o"
        }.joined()
        lines.append("\(id) kinds \(kinds)")
        let stats = entries.map {
            "81a4 \($0.size) \(Int64($0.modified.timeIntervalSince1970))\n"
        }.joined()
        lines.append("\(id) stats \(Data(stats.utf8).base64EncodedString())")
    }
    lines.append("\(id) end \(end.rawValue) \(Data(detail.utf8).base64EncodedString())")
    return lines
}

@MainActor
@Suite("Files models")
struct FilesModelTests {
    private func model(
        _ files: WorkspaceFiles,
        changes: FileChanges,
        fileTransfers: FileTransfers? = nil,
        findBlock: @escaping @Sendable (FileHost) async throws -> TransferBlock? = { _ in nil }
    ) -> FilesModel {
        FilesModel(
            title: "Files", files: files, changes: changes,
            workspaceID: "workspace", agentID: "agent", agentName: "agent",
            otherWorkspaceName: nil,
            fileTransfers: fileTransfers, findBlock: findBlock
        )
    }

    private func folderPaths(_ model: FilesModel) -> [Data] {
        model.path.compactMap { page in
            guard case .folder(let folder) = page else { return nil }
            return folder.path
        }
    }

    @Test func firstFolderIsTheAgentsFolder() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [], folder: "/work/agent")
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        model.root.loadIfNeeded()
        try await startServer(server)
        await until { model.root.listing != nil }
        #expect(model.root.path == Data("/work/agent".utf8))
        let request = fields(try #require(requests(server).last))
        #expect(request[2] == Data("/work/agent".utf8).base64EncodedString())
        await files.close()
    }

    @Test func openFolderAndLinkedFolderUseTheirLoadedPaths() async throws {
        let rootEntries = [
            entry("child", kind: .folder), entry("alias", kind: .folder, link: true),
            entry("plain", kind: .other), entry("file", kind: .file),
        ]
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            let path = Data(base64Encoded: request[2]) ?? Data()
            if path == Data("/work/agent".utf8) {
                return listingResponse(request, entries: rootEntries, folder: "/work/agent")
            }
            if path == Data("/work/agent/child".utf8) {
                return listingResponse(request, entries: [], folder: "/work/agent/child")
            }
            if path == Data("/work/agent/alias".utf8) {
                return listingResponse(request, entries: [], folder: "/real/alias")
            }
            return listingResponse(request, entries: [], end: .denied)
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        let initial = Task { await model.root.reload() }
        try await startServer(server)
        await initial.value
        let rootFolder = try #require(model.root.listing?.folder)
        let child = try #require(model.root.listing?.entries.first { $0.text == "child" })
        let alias = try #require(model.root.listing?.entries.first { $0.text == "alias" })
        let plain = try #require(model.root.listing?.entries.first { $0.text == "plain" })
        let file = try #require(model.root.listing?.entries.first { $0.text == "file" })
        model.open(child, in: rootFolder)
        model.open(plain, in: rootFolder)
        #expect(model.path.count == 1)
        let childFolder = model.current
        let childLoad = Task { await childFolder.reload() }
        await childLoad.value
        #expect(childFolder.path == Data("/work/agent/child".utf8))
        model.open(alias, in: rootFolder)
        let aliasFolder = model.current
        let aliasLoad = Task { await aliasFolder.reload() }
        await aliasLoad.value
        #expect(aliasFolder.path == Data("/real/alias".utf8))
        let pageCount = model.path.count
        model.open(file, in: rootFolder)
        #expect(model.path.count == pageCount + 1)
        guard let last = model.path.last, case .file = last else {
            Issue.record("Expected a file page")
            return
        }
        await files.close()
    }

    @Test func failedReloadKeepsTheListingAndShowsFailure() async throws {
        let calls = Mutex(0)
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            let call = calls.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            if call == 0 {
                return listingResponse(request, entries: [entry("old")], folder: "/work")
            }
            return listingResponse(request, entries: [], folder: "/work", end: .denied, detail: "no")
        }
        let files = makeFiles(server)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let first = Task { await folder.reload() }
        try await startServer(server)
        await first.value
        #expect(folder.listing?.entries.map(\.text) == ["old"])
        server.holdAnswers()
        let second = Task { await folder.reload() }
        try await waitForRequests(server, 2)
        #expect(folder.failure == nil)
        #expect(folder.listing?.entries.map(\.text) == ["old"])
        server.releaseAnswers()
        await second.value
        #expect(folder.listing?.entries.map(\.text) == ["old"])
        #expect((folder.failure as? FileFailure)?.end == .denied)
        await files.close()
    }

    @Test func theNewerLoadWinsWhenTheOlderAnswerArrivesLater() async throws {
        let older = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("old")], folder: "/work")
        }
        older.holdAnswers()
        let newer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("new")], folder: "/work")
        }
        let files = makeFiles(older, newer)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let first = Task { await folder.reload() }
        try await startServer(older)
        try await waitForRequests(older, 1)
        let second = Task { await folder.reload() }
        try await startServer(newer)
        try await waitForRequests(newer, 1)
        await second.value
        #expect(folder.listing?.entries.map(\.text) == ["new"])
        older.releaseAnswers()
        await first.value
        #expect(folder.listing?.entries.map(\.text) == ["new"])
        #expect(folder.failure == nil)
        await files.close()
    }

    @Test func aNewSearchCancelsTheOldSearch() async throws {
        let older = FakeFileServer(nonce: filesTestNonce) { _, request in
            if request[1] == "ls" {
                return listingResponse(request, entries: [entry("folder")], folder: "/work")
            }
            return listingResponse(request, entries: [entry("seed")], folder: nil)
        }
        let newer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("new")], folder: nil)
        }
        let files = makeFiles(older, newer)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let initial = Task { await folder.reload() }
        try await startServer(older)
        await initial.value
        folder.query = "seed"
        folder.search()
        await until {
            folder.results?.entries.map(\.text) == ["seed"] && !folder.isSearching
        }
        folder.query = "old"
        older.holdAnswers()
        let old = Task { await folder.reload() }
        try await waitForRequests(older, 3)
        folder.query = "new"
        folder.search()
        try await startServer(newer)
        await until {
            folder.results?.entries.map(\.text) == ["new"] && !folder.isSearching
        }
        older.releaseAnswers()
        await old.value
        #expect(folder.results?.entries.map(\.text) == ["new"])
        #expect(folder.searchFailure == nil)
        await files.close()
    }

    @Test func clearSearchCancelsARunningSearch() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            if request[1] == "ls" {
                return listingResponse(request, entries: [], folder: "/work")
            }
            return listingResponse(request, entries: [entry("old")], folder: nil)
        }
        let files = makeFiles(server)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let initial = Task { await folder.reload() }
        try await startServer(server)
        await initial.value
        folder.query = "seed"
        folder.search()
        await until { folder.results != nil && !folder.isSearching }
        folder.query = "old"
        server.holdAnswers()
        let search = Task { await folder.reload() }
        try await waitForRequests(server, 3)
        folder.clearSearch()
        #expect(folder.query.isEmpty)
        #expect(folder.results == nil)
        #expect(folder.searchFailure == nil)
        #expect(!folder.isSearching)
        server.releaseAnswers()
        await search.value
        #expect(folder.query.isEmpty)
        #expect(folder.results == nil)
        await files.close()
    }

    @Test func reloadRepeatsAShownSearch() async throws {
        let finds = Mutex(0)
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            if request[1] == "ls" {
                return listingResponse(request, entries: [], folder: "/work")
            }
            let call = finds.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return listingResponse(request, entries: [entry(call == 0 ? "first" : "second")], folder: nil)
        }
        let files = makeFiles(server)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let initial = Task { await folder.reload() }
        try await startServer(server)
        await initial.value
        folder.query = "needle"
        folder.search()
        await until {
            folder.results?.entries.map(\.text) == ["first"] && !folder.isSearching
        }
        let reload = Task { await folder.reload() }
        await reload.value
        #expect(folder.results?.entries.map(\.text) == ["second"])
        #expect(finds.withLock { $0 } == 2)
        await files.close()
    }

    @Test func leaveDuringFirstLoadAndComeBackUsesANewSession() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("loaded")], folder: "/work/agent")
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        server.holdAnswers()
        model.root.loadIfNeeded()
        try await startServer(server)
        try await waitForRequests(server, 1)
        await model.leave()
        #expect(model.root.listing == nil)
        #expect(!model.root.isLoading)
        #expect(model.root.failure == nil)
        server.releaseAnswers()
        model.comeBack()
        try await startServer(server, connection: 2)
        await until { model.root.listing != nil }
        #expect(model.root.path == Data("/work/agent".utf8))
        #expect(server.connectionCount == 2)
        await files.close()
    }

    @Test func openFolderPopsAndPushesAndParentsStopAtRoot() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [], folder: "/work/agent")
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        let initial = Task { await model.root.reload() }
        try await startServer(server)
        await initial.value
        model.open(folder: Data("/a".utf8))
        model.open(folder: Data("/a/b".utf8))
        #expect(folderPaths(model) == [Data("/a".utf8), Data("/a/b".utf8)])
        model.open(folder: Data("/a".utf8))
        #expect(folderPaths(model) == [Data("/a".utf8)])
        model.open(folder: Data("/a/c".utf8))
        #expect(folderPaths(model) == [Data("/a".utf8), Data("/a/c".utf8)])
        model.open(folder: Data("/work/agent".utf8))
        #expect(model.path.isEmpty)
        #expect(model.parents(of: Data("/a/b".utf8)) == [Data("/a".utf8), Data("/".utf8)])
        #expect(model.parents(of: Data("/".utf8)).isEmpty)
        await files.close()
    }

    @Test func refusedFirstConnectionCanBeRetriedForTransfers() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [], folder: "/work/agent")
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        let first = Task { await model.checkTransfers() }
        let connected = await server.waitForConnection()
        try #require(connected)
        server.close(httpStatus: 502)
        await first.value
        #expect(model.transfers == .unknown)

        let reload = Task { await model.root.reload() }
        try await startServer(server, connection: 2)
        await reload.value
        #expect(model.root.listing != nil)
        await model.checkTransfers()
        #expect(model.transfers == .allowed)
        await files.close()
    }

    @Test func comeBackRetriesAFailedTransferCheck() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [], folder: "/work/agent")
        }
        let files = makeFiles(server)
        let calls = Mutex(0)
        let model = model(files, changes: makeChanges(server)) { _ in
            let call = calls.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            if call == 0 { throw WorkspaceFilesError.damaged }
            return nil
        }
        let first = Task { await model.checkTransfers() }
        try await startServer(server)
        await first.value
        #expect(model.transfers == .unknown)

        model.comeBack()
        await until { model.transfers == .allowed }
        #expect(calls.withLock { $0 } == 2)
        await until { model.root.listing != nil }
        await files.close()
    }

    @Test func failedTransferCheckIsAskedAgainAndAnswerIsCached() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, _ in [] }
        let files = makeFiles(server)
        let calls = Mutex(0)
        let model = model(files, changes: makeChanges(server)) { _ in
            let call = calls.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            if call == 0 { throw WorkspaceFilesError.damaged }
            return nil
        }
        let first = Task { await model.checkTransfers() }
        try await startServer(server)
        await first.value
        #expect(model.transfers == .unknown)
        #expect(calls.withLock { $0 } == 1)
        let second = Task { await model.checkTransfers() }
        let simultaneous = Task { await model.checkTransfers() }
        await second.value
        await simultaneous.value
        #expect(model.transfers == .allowed)
        #expect(calls.withLock { $0 } == 2)
        let answered = Task { await model.checkTransfers() }
        await answered.value
        #expect(calls.withLock { $0 } == 2)
        await files.close()
    }

    @Test func deletionMarksOtherFoldersStaleAndReturningLoadsThem() async throws {
        let filesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            let path = Data(base64Encoded: request[2]) ?? Data()
            if path == Data("/work/agent".utf8) {
                return listingResponse(
                    request, entries: [entry("child", kind: .folder), entry("file")],
                    folder: "/work/agent"
                )
            }
            if path == Data("/work/agent/child".utf8) {
                return listingResponse(request, entries: [], folder: "/work/agent/child")
            }
            return listingResponse(request, entries: [], end: .denied)
        }
        let changesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            ["\(request[0]) end ok "]
        }
        let files = makeFiles(filesServer)
        let changes = makeChanges(changesServer)
        let model = model(files, changes: changes)
        let initial = Task { await model.root.reload() }
        try await startServer(filesServer)
        await initial.value
        let rootFolder = try #require(model.root.listing?.folder)
        let childEntry = try #require(model.root.listing?.entries.first { $0.text == "child" })
        model.open(childEntry, in: rootFolder)
        let child = model.current
        await child.reload()
        let fileEntry = try #require(model.root.listing?.entries.first { $0.text == "file" })
        model.editing.ask(folder: rootFolder, entry: fileEntry)
        model.editing.delete()
        try await startServer(changesServer)
        try await waitForRequests(changesServer, 1)
        await until { !model.editing.isDeleting }
        #expect(model.root.isStale)
        await until {
            requests(filesServer).filter { request in
                let parts = fields(request)
                return parts.count > 2 && parts[1] == "ls"
                    && parts[2] == Data("/work/agent/child".utf8).base64EncodedString()
            }.count >= 2
        }
        await until { !child.isLoading }
        model.open(folder: rootFolder)
        model.current.loadIfNeeded()
        await until {
            requests(filesServer).filter { request in
                let parts = fields(request)
                return parts.count > 2 && parts[1] == "ls"
                    && parts[2] == Data("/work/agent".utf8).base64EncodedString()
            }.count >= 2
        }
        await until { !model.root.isLoading }
        #expect(model.root.listing != nil)
        await files.close()
        await changes.close()
    }

    @Test func deletionRepeatsSearchAndClearSearchLoadsFolder() async throws {
        let loads = Mutex(0)
        let finds = Mutex(0)
        let filesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            if request[1] == "ls" {
                let call = loads.withLock { value -> Int in
                    defer { value += 1 }
                    return value
                }
                return listingResponse(
                    request, entries: [entry(call == 0 ? "file" : "after")], folder: "/work/agent"
                )
            }
            let call = finds.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return listingResponse(
                request, entries: [entry(call == 0 ? "first" : "second")], folder: nil
            )
        }
        let changesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            ["\(request[0]) end ok "]
        }
        let files = makeFiles(filesServer)
        let changes = makeChanges(changesServer)
        let model = model(files, changes: changes)
        let initial = Task { await model.root.reload() }
        try await startServer(filesServer)
        await initial.value
        let rootFolder = try #require(model.root.listing?.folder)
        let fileEntry = try #require(model.root.listing?.entries.first { $0.text == "file" })
        model.root.query = "needle"
        model.root.search()
        await until {
            model.root.results?.entries.map(\.text) == ["first"] && !model.root.isSearching
        }
        model.editing.ask(folder: rootFolder, entry: fileEntry)
        model.editing.delete()
        try await startServer(changesServer)
        try await waitForRequests(changesServer, 1)
        await until { !model.editing.isDeleting }
        await until {
            model.root.results?.entries.map(\.text) == ["second"] && !model.root.isSearching
        }
        #expect(finds.withLock { $0 } == 2)
        #expect(model.root.isStale)
        model.root.clearSearch()
        await until {
            model.root.listing?.entries.map(\.text) == ["after"] && !model.root.isLoading
        }
        #expect(loads.withLock { $0 } == 2)
        #expect(model.root.results == nil)
        #expect(!model.root.isStale)
        await files.close()
        await changes.close()
    }

    @Test func uploadEndingWhileAwayLoadsNothingUntilComeBack() async throws {
        let filesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [], folder: "/work/agent")
        }
        let bytes = Data("abc".utf8)
        var checksum = Cksum()
        checksum.update(bytes)
        let sum = checksum.result()
        let changesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            let id = request[0]
            switch request[1] {
            case "new": return ["\(id) end ok "]
            case "part": return ["\(id) go", "\(id) end ok "]
            case "check": return ["\(id) sum \(sum)", "\(id) end ok "]
            case "save": return []
            default: return []
            }
        }
        let transfers = FileTransfers(
            folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        )
        let files = makeFiles(filesServer)
        let changes = makeChanges(changesServer)
        let model = model(files, changes: changes, fileTransfers: transfers)
        let initial = Task { await model.root.reload() }
        try await startServer(filesServer)
        await initial.value
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try bytes.write(to: url)
        model.upload(url)
        try await startServer(changesServer)
        await until {
            requests(changesServer).contains { request in
                let parts = fields(request)
                return parts.count > 1 && parts[1] == "save"
            }
        }
        let listingCount = requests(filesServer).count
        await model.leave()
        changesServer.cut()
        await until {
            guard case .failed(let error)? = transfers.current?.state else { return false }
            return error is ChangeUnknown
        }
        #expect(requests(filesServer).count == listingCount)
        #expect(filesServer.connectionCount == 1)
        model.comeBack()
        try await startServer(filesServer, connection: 2)
        await until { requests(filesServer).count > listingCount }
        await until { !model.root.isLoading }
        transfers.close()
        try? FileManager.default.removeItem(at: url)
        await files.close()
        await changes.close()
    }

    @Test func appearingReloadsAndUploadNotifiesAgain() async throws {
        let entries = Mutex([entry("old")])
        let filesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(
                request, entries: entries.withLock { $0 }, folder: "/work/agent"
            )
        }
        let bytes = Data("abc".utf8)
        var checksum = Cksum()
        checksum.update(bytes)
        let sum = checksum.result()
        let changesServer = FakeFileServer(nonce: filesTestNonce) { _, request in
            let id = request[0]
            switch request[1] {
            case "new": return ["\(id) end ok "]
            case "part": return ["\(id) go", "\(id) end ok "]
            case "check": return ["\(id) sum \(sum)", "\(id) end ok "]
            case "save": return ["\(id) end ok "]
            default: return []
            }
        }
        let transfers = FileTransfers(
            folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        )
        let files = makeFiles(filesServer)
        let changes = makeChanges(changesServer)
        let model = model(files, changes: changes, fileTransfers: transfers)
        model.root.loadIfNeeded()
        try await startServer(filesServer)
        await until {
            model.root.listing?.entries.map(\.text) == ["old"] && !model.root.isLoading
        }
        await model.close()
        entries.withLock { $0 = [entry("new")] }
        model.appear()
        try await startServer(filesServer, connection: 2)
        await until {
            model.root.listing?.entries.map(\.text) == ["new"] && !model.root.isLoading
        }
        let listingCount = requests(filesServer).count
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try bytes.write(to: url)
        model.upload(url)
        try await startServer(changesServer)
        await until {
            if case .done? = transfers.current?.state { return true }
            return false
        }
        await until { requests(filesServer).count > listingCount }
        await until {
            model.root.listing?.entries.map(\.text) == ["new"] && !model.root.isLoading
        }
        #expect(requests(filesServer).count == listingCount + 1)
        transfers.close()
        try? FileManager.default.removeItem(at: url)
        await files.close()
        await changes.close()
    }

    @Test func staleFirstLoadStartsAgainAndShowsSecondAnswer() async throws {
        let older = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("old")], folder: "/work")
        }
        older.holdAnswers()
        let newer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("new")], folder: "/work")
        }
        let files = makeFiles(older, newer)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let first = Task { await folder.reload() }
        try await startServer(older)
        try await waitForRequests(older, 1)
        #expect(folder.isLoading)
        folder.markStale()
        folder.loadIfNeeded()
        try await startServer(newer)
        try await waitForRequests(newer, 1)
        await until {
            folder.listing?.entries.map(\.text) == ["new"] && !folder.isLoading
        }
        older.releaseAnswers()
        await first.value
        #expect(folder.listing?.entries.map(\.text) == ["new"])
        await files.close()
    }

    @Test func staleFolderKeepsListingUntilNewListingArrives() async throws {
        let calls = Mutex(0)
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            let call = calls.withLock { value -> Int in
                defer { value += 1 }
                return value
            }
            return listingResponse(
                request, entries: [entry(call == 0 ? "old" : "new")], folder: "/work/agent"
            )
        }
        let files = makeFiles(server)
        let model = model(files, changes: makeChanges(server))
        let initial = Task { await model.root.reload() }
        try await startServer(server)
        await initial.value
        server.holdAnswers()
        model.root.markStale()
        model.root.loadIfNeeded()
        try await waitForRequests(server, 2)
        #expect(model.root.listing?.entries.map(\.text) == ["old"])
        #expect(model.root.isLoading)
        #expect(!model.root.isStale)
        server.releaseAnswers()
        await until {
            model.root.listing?.entries.map(\.text) == ["new"] && !model.root.isLoading
        }
        await files.close()
    }

    @Test func stoppedStaleReloadLoadsAgain() async throws {
        let older = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("old")], folder: "/work")
        }
        let newer = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("new")], folder: "/work")
        }
        let files = makeFiles(older, newer)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let initial = Task { await folder.reload() }
        try await startServer(older)
        await initial.value
        older.holdAnswers()
        folder.markStale()
        let stopped = Task { await folder.reload() }
        try await waitForRequests(older, 2)
        folder.stop()
        await stopped.value
        older.releaseAnswers()
        folder.loadIfNeeded()
        try await startServer(newer)
        await until {
            folder.listing?.entries.map(\.text) == ["new"] && !folder.isLoading
        }
        await files.close()
    }

    @Test func failedStaleReloadLoadsAgain() async throws {
        let server = FakeFileServer(nonce: filesTestNonce) { _, request in
            listingResponse(request, entries: [entry("old")], folder: "/work")
        }
        let files = makeFiles(server)
        let folder = FilesFolder(path: Data("/work".utf8), files: files)
        let initial = Task { await folder.reload() }
        try await startServer(server)
        await initial.value
        server.setResponder { _, request in
            listingResponse(request, entries: [], folder: "/work", end: .denied, detail: "no")
        }
        folder.markStale()
        let failed = Task { await folder.reload() }
        await failed.value
        #expect(folder.failure != nil)
        server.setResponder { _, request in
            listingResponse(request, entries: [entry("new")], folder: "/work")
        }
        folder.loadIfNeeded()
        await until {
            folder.listing?.entries.map(\.text) == ["new"] && !folder.isLoading && folder.failure == nil
        }
        await files.close()
    }

    @Test func otherPlaceNameIdentifiesTheUploadPlace() async {
        let server = FakeFileServer(nonce: filesTestNonce) { _, _ in [] }
        let files = makeFiles(server)
        let changes = makeChanges(server)
        let model = model(files, changes: changes)
        let own = FileTransfers.Transfer(
            id: UUID(), name: "file.txt", purpose: .upload, owner: ObjectIdentifier(model),
            place: FileTransfers.UploadPlace(
                workspace: "workspace", agent: "agent",
                workspaceName: "Files", agentName: "Agent"
            )
        )
        #expect(model.otherPlaceName(own) == nil)
        var otherWorkspace = own
        otherWorkspace.place = FileTransfers.UploadPlace(
            workspace: "other", agent: "agent",
            workspaceName: "owner/name", agentName: "Agent"
        )
        #expect(model.otherPlaceName(otherWorkspace) == "owner/name")
        var otherAgent = own
        otherAgent.place = FileTransfers.UploadPlace(
            workspace: "workspace", agent: "other",
            workspaceName: "Files", agentName: "Other"
        )
        #expect(model.otherPlaceName(otherAgent) == "Files.Other")
        await files.close()
        await changes.close()
    }

}
