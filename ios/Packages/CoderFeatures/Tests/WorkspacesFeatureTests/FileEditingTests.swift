import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

private let editingNonce = "0123456789abcdef"
private let editingFolder = Data("/work/app".utf8)
private let editingName = Data("file".utf8)
private let editingLoad = "0123456789abcdef load\n"
private let editingReady = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

private func editingEntry(
    _ name: String, kind: FileKind = .file, link: Bool = false
) -> FileEntry {
    editingEntry(Data(name.utf8), kind: kind, link: link)
}

private func editingEntry(
    _ name: Data, kind: FileKind = .file, link: Bool = false
) -> FileEntry {
    FileEntry(
        name: name, kind: kind, isLink: link, size: 0,
        modified: Date(timeIntervalSince1970: 1)
    )
}

private func editingFields(_ request: String) -> [String] {
    request.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
}

private func editingOperation(_ request: String) -> String? {
    let fields = editingFields(request)
    return fields.count > 1 ? fields[1] : nil
}

private func editingEnding(_ id: String, _ end: FileEnd = .ok, detail: String = "") -> String {
    "\(id) end \(end.rawValue) \(Data(detail.utf8).base64EncodedString())"
}

private func editingRequests(_ server: FakeFileServer) -> [String] {
    server.sent.filter { $0.hasPrefix("\(editingNonce)-") }
}

private func editingListing(
    _ request: [String], entries: [FileEntry], folder: String? = "/work/app",
    end: FileEnd = .ok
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
    lines.append(editingEnding(id, end))
    return lines
}

@MainActor
@Suite("File editing")
struct FileEditingTests {
    private func makeChanges(_ server: FakeFileServer) -> FileChanges {
        let connector = server.connector
        return FileChanges {
            FileSession(
                connector: connector, agentID: "agent", script: Data("script".utf8),
                nonce: editingNonce
            )
        }
    }

    private func makeFiles(_ server: FakeFileServer) -> WorkspaceFiles {
        let connector = server.connector
        return WorkspaceFiles {
            FileSession(
                connector: connector, agentID: "agent", script: Data("script".utf8),
                nonce: editingNonce
            )
        }
    }

    private func makeEditing(
        _ server: FakeFileServer, changed: @escaping @MainActor () -> Void = {}
    ) -> FileEditing {
        FileEditing(changes: makeChanges(server), changed: changed)
    }

    private func makePage(_ server: FakeFileServer) -> (
        folder: FilesFolder, editing: FileEditing, files: WorkspaceFiles, changes: FileChanges
    ) {
        let files = makeFiles(server)
        let changes = makeChanges(server)
        let folder = FilesFolder(path: editingFolder, files: files)
        let editing = FileEditing(changes: changes) {
            Task { @MainActor in await folder.reload() }
        }
        return (folder, editing, files, changes)
    }

    nonisolated private func start(_ server: FakeFileServer, connection: Int = 1) async throws {
        let connected = await server.wait(for: { server.connectionCount >= connection })
        try #require(connected)
        server.open()
        server.send(editingLoad)
        server.send(editingReady)
    }

    private func startPage(_ server: FakeFileServer, folder: FilesFolder) async throws {
        let loading = Task { await folder.reload() }
        try await start(server)
        await loading.value
        await until { folder.listing != nil }
    }

    nonisolated private func waitForOperation(
        _ server: FakeFileServer, _ operation: String, count: Int = 1
    ) async throws {
        let arrived = await server.wait(for: {
            editingRequests(server).filter { editingOperation($0) == operation }.count >= count
        })
        try #require(arrived)
    }

    nonisolated private func waitForQuit(_ server: FakeFileServer) async throws {
        let quit = await server.wait(for: { server.sent.contains("q quit\n") })
        try #require(quit)
    }

    private func counted(_ editing: FileEditing) -> FileCount? {
        guard case .counted(let count)? = editing.question?.content else { return nil }
        return count
    }

    private func isNone(_ editing: FileEditing) -> Bool {
        if case .none? = editing.question?.content { return true }
        return false
    }

    private func isCounting(_ editing: FileEditing) -> Bool {
        if case .counting? = editing.question?.content { return true }
        return false
    }

    private func isFailed(_ editing: FileEditing) -> Bool {
        if case .failed? = editing.question?.content { return true }
        return false
    }

    private func waitForCount(_ editing: FileEditing, _ value: Int, hasMore: Bool = false) async {
        await until {
            guard let count = counted(editing) else { return false }
            return count.value == value && count.hasMore == hasMore
        }
    }

    private func waitForFailure(_ editing: FileEditing) async {
        await until { isFailed(editing) }
    }

    @Test func questionDescribesEveryEntryKindAndLink() async throws {
        for kind in [FileKind.folder, .file, .other] {
            for link in [false, true] {
                let server = FakeFileServer(nonce: editingNonce) { operation, fields in
                    guard operation == "count" else { return [] }
                    return ["\(fields[0]) count 0", editingEnding(fields[0])]
                }
                let editing = makeEditing(server)
                editing.ask(folder: editingFolder, entry: editingEntry("name", kind: kind, link: link))
                if kind == .folder && !link {
                    try await start(server)
                    await waitForCount(editing, 0)
                    #expect(counted(editing) == FileCount(value: 0, hasMore: false))
                } else {
                    #expect(isNone(editing))
                }
                let question = try #require(editing.question)
                #expect(question.folder == editingFolder)
                #expect(question.name == Data("name".utf8))
                #expect(question.kind == kind)
                #expect(question.isLink == link)
                editing.close()
            }
        }
    }

    @Test func folderCountDistinguishesZeroOneLimitAndMore() async throws {
        let cases = [(0, 0, false), (1, 1, false), (1_000, 1_000, false), (1_001, 1_000, true)]
        for (actual, value, more) in cases {
            let probes = Mutex<[Int]>([])
            let server = FakeFileServer(nonce: editingNonce) { operation, fields in
                probes.withLock { $0.append(fields.count > 4 ? Int(fields[4]) ?? 0 : 0) }
                return ["\(fields[0]) count \(actual)", editingEnding(fields[0])]
            }
            let editing = makeEditing(server)
            editing.ask(folder: editingFolder, entry: editingEntry("folder", kind: .folder))
            try await start(server)
            await waitForCount(editing, value, hasMore: more)
            #expect(counted(editing) == FileCount(value: value, hasMore: more))
            #expect(probes.withLock { $0 } == [1_002])
            editing.close()
        }
    }

    @Test func failedCountForbidsDeletionEvenWhenDeleteIsCalled() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            return [editingEnding(fields[0], .denied, detail: "no")]
        }
        let editing = makeEditing(server)
        editing.ask(folder: editingFolder, entry: editingEntry("folder", kind: .folder))
        try await start(server)
        await waitForFailure(editing)
        #expect(isFailed(editing))
        editing.delete()
        #expect(editingRequests(server).filter { editingOperation($0) == "rm" }.isEmpty)
        #expect(editing.notice == nil)
        editing.close()
    }

    @Test func searchResultIsSplitIntoContainingFolderAndRawName() throws {
        let server = FakeFileServer(nonce: editingNonce) { _, _ in [] }
        let editing = makeEditing(server)
        let rawName = Data("nested/line\nname".utf8)
        editing.ask(folder: editingFolder, entry: editingEntry(rawName))
        #expect(editing.question?.folder == Data("/work/app/nested".utf8))
        #expect(editing.question?.name == Data("line\nname".utf8))
        let plain = fileLocation(editingFolder, editingName)
        #expect(plain.folder == editingFolder)
        #expect(plain.name == editingName)
        editing.close()
    }

    @Test func deleteTwiceSendsOneRemoval() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            return [editingEnding(fields[0])]
        }
        let changed = Mutex(0)
        let editing = makeEditing(server) { changed.withLock { $0 += 1 } }
        editing.ask(folder: editingFolder, entry: editingEntry("file"))
        editing.delete()
        editing.delete()
        try await start(server)
        try await waitForOperation(server, "rm")
        await until {
            !editing.isDeleting && editing.question == nil && changed.withLock { $0 } == 1
        }
        #expect(editingRequests(server).filter { editingOperation($0) == "rm" }.count == 1)
        #expect(changed.withLock { $0 } == 1)
        #expect(editing.question == nil)
        #expect(!editing.isDeleting)
        editing.close()
    }

    @Test func dismissDuringCountCancelsQuestionWithoutDeleting() async throws {
        let server = FakeFileServer(nonce: editingNonce) { _, _ in [] }
        server.holdAnswers()
        let editing = makeEditing(server)
        editing.ask(folder: editingFolder, entry: editingEntry("folder", kind: .folder))
        try await start(server)
        try await waitForOperation(server, "count")
        editing.dismiss()
        server.releaseAnswers()
        #expect(editing.question == nil)
        editing.delete()
        #expect(editingRequests(server).filter { editingOperation($0) == "rm" }.isEmpty)
        editing.close()
    }

    @Test func dismissDuringDeletionDoesNothing() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            return [editingEnding(fields[0])]
        }
        server.holdAnswers()
        let changed = Mutex(0)
        let editing = makeEditing(server) { changed.withLock { $0 += 1 } }
        editing.ask(folder: editingFolder, entry: editingEntry("file"))
        editing.delete()
        try await start(server)
        try await waitForOperation(server, "rm")
        editing.dismiss()
        #expect(editing.isDeleting)
        #expect(editing.question != nil)
        server.releaseAnswers()
        await until {
            !editing.isDeleting && editing.question == nil && changed.withLock { $0 } == 1
        }
        #expect(editing.question == nil)
        #expect(!editing.isDeleting)
        #expect(changed.withLock { $0 } == 1)
        editing.close()
    }

    @Test func lostDeletionRefreshesAndLeavesNotice() async throws {
        let server = FakeFileServer(nonce: editingNonce) { _, _ in [] }
        server.holdAnswers()
        let changed = Mutex(0)
        let editing = makeEditing(server) { changed.withLock { $0 += 1 } }
        editing.ask(folder: editingFolder, entry: editingEntry("file"))
        editing.delete()
        try await start(server)
        try await waitForOperation(server, "rm")
        server.cut()
        await until {
            editing.notice != nil && !editing.isDeleting && changed.withLock { $0 } == 1
        }
        #expect(editing.notice?.error is ChangeUnknown)
        #expect(editing.notice?.question.name == editingName)
        #expect(changed.withLock { $0 } == 1)
        #expect(editing.question == nil)
        editing.dismissNotice()
        #expect(editing.notice == nil)
        editing.close()
    }

    @Test func lostDeletionRefreshesShownFolder() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            switch operation {
            case "ls": return editingListing(fields, entries: [])
            default: return []
            }
        }
        let page = makePage(server)
        try await startPage(server, folder: page.folder)
        page.editing.ask(
            folder: try #require(page.folder.listing).folder,
            entry: editingEntry("file")
        )
        server.holdAnswers()
        page.editing.delete()
        try await start(server, connection: 2)
        try await waitForOperation(server, "rm")
        server.cut()
        await until { page.editing.notice != nil && !page.editing.isDeleting }
        try await waitForOperation(server, "ls", count: 2)
        server.releaseAnswers()
        await until { !page.folder.isLoading }
        #expect(page.editing.notice?.error is ChangeUnknown)
        #expect(editingRequests(server).filter { editingOperation($0) == "ls" }.count == 2)
        await page.files.close()
        await page.changes.close()
    }

    @Test func everyAnswerRefreshesUnlessItCameBeforeDeletion() async throws {
        let untouched: [FileEnd] = [.home, .mount, .name, .denied]
        for ending in [.gone, .moved, .failed] + untouched {
            let server = FakeFileServer(nonce: editingNonce) { operation, fields in
                return [editingEnding(fields[0], ending, detail: "why")]
            }
            let changed = Mutex(0)
            let editing = makeEditing(server) { changed.withLock { $0 += 1 } }
            editing.ask(folder: editingFolder, entry: editingEntry("file"))
            editing.delete()
            try await start(server)
            let refreshes = !untouched.contains(ending)
            let expectedChanges = refreshes ? 1 : 0
            await until {
                editing.notice != nil && !editing.isDeleting
                    && changed.withLock { $0 } == expectedChanges
            }
            #expect(changed.withLock { $0 } == expectedChanges)
            #expect((editing.notice?.error as? FileFailure)?.end == ending)
            editing.close()
        }
    }

    @Test func onlyShownFolderIsDeletedAsOne() async throws {
        for kind in [FileKind.folder, .file, .other] {
            for link in [false, true] {
                let server = FakeFileServer(nonce: editingNonce) { operation, fields in
                    if operation == "count" {
                        return ["\(fields[0]) count 2", editingEnding(fields[0])]
                    }
                    return [editingEnding(fields[0])]
                }
                let editing = makeEditing(server)
                editing.ask(folder: editingFolder, entry: editingEntry("name", kind: kind, link: link))
                if kind == .folder && !link {
                    try await start(server)
                    await waitForCount(editing, 2)
                }
                editing.delete()
                if kind != .folder || link { try await start(server) }
                try await waitForOperation(server, "rm")
                await until { !editing.isDeleting && editing.question == nil }
                let sent = editingRequests(server).filter { editingOperation($0) == "rm" }
                try #require(sent.count == 1)
                let fields = editingFields(sent[0])
                try #require(fields.count >= 4)
                let expected = kind == .folder && !link ? ["folder"] : []
                #expect(Array(fields.dropFirst(4)) == expected)
                editing.close()
            }
        }
    }

    @Test func openFolderQuestionCountsAgainAfterPageWasAway() async throws {
        let count = Mutex(2)
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            if operation == "count" {
                return ["\(fields[0]) count \(count.withLock { $0 })", editingEnding(fields[0])]
            }
            return []
        }
        let editing = makeEditing(server)
        editing.ask(folder: editingFolder, entry: editingEntry("folder", kind: .folder))
        try await start(server)
        await waitForCount(editing, 2)
        #expect(counted(editing) == FileCount(value: 2, hasMore: false))
        editing.leave()
        #expect(isCounting(editing))
        count.withLock { $0 = 7 }
        editing.delete()
        #expect(editingRequests(server).filter { editingOperation($0) == "rm" }.isEmpty)
        editing.comeBack()
        try await start(server, connection: 2)
        await waitForCount(editing, 7)
        #expect(counted(editing) == FileCount(value: 7, hasMore: false))
        #expect(editingRequests(server).filter { editingOperation($0) == "rm" }.isEmpty)
        editing.close()
    }

    @Test func deletionRefreshesShownSearch() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            switch operation {
            case "ls": return editingListing(fields, entries: [editingEntry("file")])
            case "find":
                return editingListing(
                    fields, entries: [editingEntry("nested/result.txt")], folder: nil
                )
            case "rm": return [editingEnding(fields[0])]
            default: return []
            }
        }
        let page = makePage(server)
        try await startPage(server, folder: page.folder)
        page.folder.query = "result"
        page.folder.search()
        await until { page.folder.results != nil && !page.folder.isSearching }
        let result = try #require(page.folder.results?.entries.first)
        page.editing.ask(folder: try #require(page.folder.listing).folder, entry: result)
        page.editing.delete()
        try await start(server, connection: 2)
        try await waitForOperation(server, "rm")
        await until { !page.editing.isDeleting && page.editing.question == nil }
        try await waitForOperation(server, "find", count: 2)
        await until { page.folder.results != nil && !page.folder.isSearching }
        #expect(page.folder.query == "result")
        #expect(editingRequests(server).filter { editingOperation($0) == "find" }.count == 2)
        #expect(editingRequests(server).filter { editingOperation($0) == "ls" }.count == 1)
        #expect(page.folder.results?.entries.map { $0.text } == ["nested/result.txt"])
        await page.files.close()
        await page.changes.close()
    }

    @Test func pageLeaveWaitsForRunningDeletionBeforeClosingChanges() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            switch operation {
            case "ls": return editingListing(fields, entries: [editingEntry("file")])
            case "rm": return [editingEnding(fields[0])]
            default: return []
            }
        }
        let page = makePage(server)
        try await startPage(server, folder: page.folder)
        page.editing.ask(
            folder: try #require(page.folder.listing).folder,
            entry: editingEntry("file")
        )
        server.holdAnswers()
        page.editing.delete()
        try await start(server, connection: 2)
        try await waitForOperation(server, "rm")
        page.editing.leave()
        #expect(page.editing.isDeleting)
        #expect(!server.sent.contains("q quit\n"))
        server.releaseAnswers()
        await until { !page.editing.isDeleting }
        try await waitForQuit(server)
        #expect(!page.editing.isDeleting)
        await page.files.close()
        await page.changes.close()
    }

    @Test func closingDuringRunningDeletionWaitsForItsEnd() async throws {
        let server = FakeFileServer(nonce: editingNonce) { operation, fields in
            return [editingEnding(fields[0])]
        }
        server.holdAnswers()
        let editing = makeEditing(server)
        editing.ask(folder: editingFolder, entry: editingEntry("file"))
        editing.delete()
        try await start(server)
        try await waitForOperation(server, "rm")
        editing.close()
        #expect(editing.isDeleting)
        #expect(!server.sent.contains("q quit\n"))
        server.releaseAnswers()
        await until { !editing.isDeleting }
        try await waitForQuit(server)
        #expect(!editing.isDeleting)
        editing.close()
    }

    @Test func newFolderRejectsInvalidNamesWithoutSending() async throws {
        for text in ["", ".", "..", "a/b", "a\u{0}b"] {
            let server = FakeFileServer(nonce: editingNonce) { _, _ in [] }
            let editing = makeEditing(server)
            editing.askFolder(editingFolder)
            editing.createFolder(text)
            let state = try #require(editing.newFolder)
            #expect((state.error as? FileFailure)?.end == .name)
            #expect(!state.isRunning)
            #expect(editingRequests(server).filter { editingOperation($0) == "mkdir" }.isEmpty)
            editing.close()
        }
    }

    @Test func newFolderKeepsTakenNameErrorAndClosesAfterSuccess() async throws {
        let cases = [("taken", FileEnd.exists, false), ("good", FileEnd.ok, true)]
        for (text, ending, succeeds) in cases {
            let server = FakeFileServer(nonce: editingNonce) { operation, fields in
                return [editingEnding(fields[0], ending, detail: "why")]
            }
            let changed = Mutex(0)
            let editing = makeEditing(server) { changed.withLock { $0 += 1 } }
            editing.askFolder(editingFolder)
            editing.createFolder(text)
            try await start(server)
            try await waitForOperation(server, "mkdir")
            await until {
                if succeeds {
                    return editing.newFolder == nil && changed.withLock { $0 } == 1
                }
                return editing.newFolder?.isRunning == false
            }
            if succeeds {
                #expect(editing.newFolder == nil)
                #expect(changed.withLock { $0 } == 1)
            } else {
                #expect((editing.newFolder?.error as? FileFailure)?.end == ending)
                #expect(editing.newFolder?.isRunning == false)
                #expect(changed.withLock { $0 } == 0)
            }
            let sent = editingRequests(server).filter { editingOperation($0) == "mkdir" }
            try #require(sent.count == 1)
            let fields = editingFields(sent[0])
            try #require(fields.count > 3)
            #expect(Data(base64Encoded: fields[3]) == Data(text.utf8))
            editing.close()
        }
    }
}
