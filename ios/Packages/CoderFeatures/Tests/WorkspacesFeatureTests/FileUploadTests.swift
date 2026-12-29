import CoderTestSupport
import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

@Suite("File upload")
struct FileUploadTests {
    private let nonce = "0123456789abcdef"
    private let folder = Data("/work/app".utf8)
    private let name = Data("file".utf8)
    private let load = "0123456789abcdef load\n"
    private let ready = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

    private func makeSession(_ server: FakeFileServer) -> FileSession {
        FileSession(
            connector: server.connector, agentID: "agent", script: Data("script".utf8), nonce: nonce
        )
    }

    private func makeChanges(_ server: FakeFileServer) -> FileChanges {
        let session = makeSession
        return FileChanges { session(server) }
    }

    private func makeUpload(_ server: FakeFileServer, partLimit: Duration = .seconds(5)) -> FileUpload {
        FileUpload(session: makeSession(server), partLimit: partLimit)
    }

    private func start(_ server: FakeFileServer) async throws {
        try #require(await server.wait(for: { server.connectionCount >= 1 }))
        server.open()
        server.send(load)
        server.send(ready)
    }

    private func requests(_ server: FakeFileServer) -> [String] {
        server.sent.filter { $0.hasPrefix("\(nonce)-") }
    }

    private func capture(
        _ block: @escaping @Sendable () async throws -> Void
    ) -> Task<Error?, Never> {
        Task {
            do {
                try await block()
                return nil
            } catch {
                return error
            }
        }
    }

    private func source(_ bytes: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try bytes.write(to: url)
        return url
    }

    private func uploadServer(_ checksum: String, saveEnds: [FileEnd] = []) -> FakeFileServer {
        let endings = Mutex(saveEnds)
        return FakeFileServer(nonce: nonce) { operation, fields in
            let id = fields[0]
            switch operation {
            case "new": return [uploadEnding(id)]
            case "part": return ["\(id) go", uploadEnding(id)]
            case "check": return ["\(id) sum \(checksum)", uploadEnding(id)]
            case "save":
                let end = endings.withLock { $0.isEmpty ? .ok : $0.removeFirst() }
                return [uploadEnding(id, end)]
            default: return []
            }
        }
    }

    private func uploadedParts(_ server: FakeFileServer) -> [Data] {
        var result: [Data] = []
        var current: String?
        func finish() {
            if let current {
                result.append(Data(base64Encoded: current)!)
            }
            current = nil
        }
        for frame in server.sent {
            if frame.hasPrefix("\(nonce)-") {
                finish()
                if uploadFields(frame)[1] == "part" { current = "" }
            } else if frame != "script" && frame != "q quit\n" {
                current?.append(frame)
            }
        }
        finish()
        return result
    }

    @Test func uploadSendsEveryBlockAndReportsFileBytes() async throws {
        let block = 192_000
        for size in [0, 1, block, block * 2, block * 2 + 17] {
            let bytes = Data((0..<size).map { UInt8($0 % 251) })
            let url = try source(bytes)
            defer { try? FileManager.default.removeItem(at: url) }
            var checksum = Cksum()
            checksum.update(bytes)
            let server = uploadServer(checksum.result())
            let upload = makeChanges(server).upload()
            let progress = Mutex<[Int64]>([])
            let result = capture {
                try await upload.send(url, size: Int64(size), to: folder, name: name) { sent in
                    progress.withLock { $0.append(sent) }
                }
            }
            try await start(server)
            #expect(await result.value == nil)

            let parts = uploadedParts(server)
            var expected: [Int64] = []
            var total: Int64 = 0
            for part in parts {
                total += Int64(part.count)
                expected.append(total)
            }
            #expect(progress.withLock { $0 } == expected)
            #expect(parts.reduce(Data()) { $0 + $1 } == bytes)
            #expect(parts.count == (size == 0 ? 0 : (size + block - 1) / block))
            let partRequests = requests(server).filter { uploadFields($0)[1] == "part" }
            #expect(partRequests.count == parts.count)
            for (part, request) in zip(parts, partRequests) {
                #expect(Int(uploadFields(request)[3]) == part.base64EncodedString().utf8.count)
            }
            await upload.discard()
        }
    }

    @Test func uploadRejectsWrongChecksumAndQuits() async throws {
        let url = try source(Data("upload".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let server = uploadServer("1 0")
        let upload = makeUpload(server)
        let result = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect((await result.value as? WorkspaceFilesError) == .changed)
        #expect(server.sent.contains("q quit\n"))
    }

    @Test func unreadableSourceFailsAndQuits() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let server = uploadServer("unused")
        let upload = makeUpload(server)
        let result = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await result.value is SourceFailed)
        #expect(requests(server).filter { uploadFields($0)[1] == "part" }.isEmpty)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.isEmpty)
        #expect(server.sent.contains("q quit\n"))
    }

    @Test func fileEndingBeforeAnnouncedSizeIsNotChecked() async throws {
        let url = try source(Data("upload".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let server = uploadServer("unused")
        let upload = makeUpload(server)
        let result = capture { try await upload.send(url, size: 7, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await result.value is SourceFailed)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.isEmpty)
        #expect(server.sent.contains("q quit\n"))
    }

    @Test func fileLongerThanAnnouncedSizeIsFine() async throws {
        let bytes = Data("upload".utf8)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        var checksum = Cksum()
        checksum.update(bytes)
        let server = uploadServer(checksum.result())
        let upload = makeUpload(server)
        let result = capture { try await upload.send(url, size: 1, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await result.value == nil)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.count == 1)
        await upload.discard()
    }

    @Test func emptyFileHasNoPart() async throws {
        let url = try source(Data())
        defer { try? FileManager.default.removeItem(at: url) }
        let server = uploadServer(Cksum().result())
        let upload = makeUpload(server)
        let result = capture { try await upload.send(url, size: 0, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await result.value == nil)
        #expect(requests(server).filter { uploadFields($0)[1] == "part" }.isEmpty)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.count == 1)
        await upload.discard()
    }

    @Test func saveRetriesAnotherNameAndReplaceAfterFailures() async throws {
        let cases: [(FileEnd, Bool)] = [(.exists, false), (.link, true)]
        for (firstEnd, replace) in cases {
            let bytes = Data("upload".utf8)
            let url = try source(bytes)
            defer { try? FileManager.default.removeItem(at: url) }
            var checksum = Cksum()
            checksum.update(bytes)
            let server = uploadServer(checksum.result(), saveEnds: [firstEnd, .ok])
            let upload = makeUpload(server)
            let sending = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
            try await start(server)
            #expect(await sending.value == nil)

            let first = capture { try await upload.save(name, replace: replace) }
            #expect((await first.value as? FileFailure)?.end == firstEnd)
            let other = Data("other".utf8)
            let second = capture { try await upload.save(other, replace: replace) }
            #expect(await second.value == nil)
            let saves = requests(server).filter { uploadFields($0)[1] == "save" }
            #expect(saves.count == 2)
            #expect(Data(base64Encoded: uploadFields(saves[1])[3]) == other)
            #expect(uploadFields(saves[1])[4] == (replace ? "replace" : "new"))
            #expect(server.connectionCount == 1)
            await upload.discard()
        }
    }

    @Test func lostSaveIsUnknownWithoutAnotherSession() async throws {
        let bytes = Data("upload".utf8)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        var checksum = Cksum()
        checksum.update(bytes)
        let server = uploadServer(checksum.result())
        let upload = makeUpload(server)
        let sending = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await sending.value == nil)
        server.holdAnswers()
        let saving = capture { try await upload.save(name, replace: false) }
        try #require(await server.wait(for: {
            requests(server).filter { uploadFields($0)[1] == "save" }.count == 1
        }))
        server.cut()
        #expect(await saving.value is ChangeUnknown)
        #expect(server.connectionCount == 1)
        #expect(requests(server).filter { uploadFields($0)[1] == "save" }.count == 1)
    }

    @Test func connectionLostBeforeSaveIsPlainFailure() async throws {
        let bytes = Data("upload".utf8)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        var checksum = Cksum()
        checksum.update(bytes)
        let server = uploadServer(checksum.result())
        let upload = makeUpload(server)
        let sending = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await sending.value == nil)
        server.cut()
        let saving = capture { try await upload.save(name, replace: false) }
        let error = await saving.value
        #expect(error is FileSessionError)
        #expect(!(error is ChangeUnknown))
        #expect(server.connectionCount == 1)
    }

    @Test func cancellationFinishesPartAnswerBeforeQuitting() async throws {
        let bytes = Data(repeating: 1, count: 192_000)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        let partID = Mutex<String?>(nil)
        let server = FakeFileServer(nonce: nonce) { operation, fields in
            switch operation {
            case "new": return [uploadEnding(fields[0])]
            case "part":
                partID.withLock { $0 = fields[0] }
                return ["\(fields[0]) go"]
            default: return []
            }
        }
        let upload = makeUpload(server)
        let sending = capture {
            try await upload.send(url, size: nil, to: folder, name: name) { _ in }
        }
        try await start(server)
        try #require(await server.wait(for: { partID.withLock { $0 != nil } }))
        sending.cancel()
        let id = try #require(partID.withLock { $0 })
        server.send("\(id) end ok \n")
        #expect(await sending.value is CancellationError)
        #expect(requests(server).filter { uploadFields($0)[1] == "part" }.count == 1)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.isEmpty)
        #expect(server.sent.last == "q quit\n")
    }

    @Test func cancellationWithoutAnswerClosesAfterPartLimit() async throws {
        let url = try source(Data(repeating: 1, count: 192_000))
        defer { try? FileManager.default.removeItem(at: url) }
        let partID = Mutex<String?>(nil)
        let server = FakeFileServer(nonce: nonce) { operation, fields in
            switch operation {
            case "new": return [uploadEnding(fields[0])]
            case "part":
                partID.withLock { $0 = fields[0] }
                return ["\(fields[0]) go"]
            default: return []
            }
        }
        let session = makeSession(server)
        let upload = FileUpload(session: session, partLimit: .milliseconds(50))
        let sending = capture {
            try await upload.send(url, size: nil, to: folder, name: name) { _ in }
        }
        try await start(server)
        try #require(await server.wait(for: { partID.withLock { $0 != nil } }))
        sending.cancel()
        #expect(await sending.value is CancellationError)
        #expect(requests(server).filter { uploadFields($0)[1] == "part" }.count == 1)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.isEmpty)
        #expect(await session.isClosed)
    }

    @Test func cancellationDuringNewFinishesRequestAndQuits() async throws {
        let url = try source(Data("upload".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let requestID = Mutex<String?>(nil)
        let server = FakeFileServer(nonce: nonce) { operation, fields in
            if operation == "new" { requestID.withLock { $0 = fields[0] } }
            return []
        }
        let upload = makeUpload(server)
        let sending = capture {
            try await upload.send(url, size: nil, to: folder, name: name) { _ in }
        }
        try await start(server)
        try #require(await server.wait(for: { requestID.withLock { $0 != nil } }))
        sending.cancel()
        let id = try #require(requestID.withLock { $0 })
        server.send(uploadEnding(id) + "\n")
        #expect(await sending.value is CancellationError)
        #expect(requests(server).filter { uploadFields($0)[1] == "new" }.count == 1)
        #expect(server.sent.last == "q quit\n")
    }

    @Test func cancellationDuringCheckFinishesRequestAndQuits() async throws {
        let url = try source(Data("upload".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let requestID = Mutex<String?>(nil)
        let server = FakeFileServer(nonce: nonce) { operation, fields in
            switch operation {
            case "new": return [uploadEnding(fields[0])]
            case "part": return ["\(fields[0]) go", uploadEnding(fields[0])]
            case "check": requestID.withLock { $0 = fields[0] }
            default: break
            }
            return []
        }
        let upload = makeUpload(server)
        let sending = capture {
            try await upload.send(url, size: nil, to: folder, name: name) { _ in }
        }
        try await start(server)
        try #require(await server.wait(for: { requestID.withLock { $0 != nil } }))
        sending.cancel()
        let id = try #require(requestID.withLock { $0 })
        server.send(uploadEnding(id) + "\n")
        #expect(await sending.value is CancellationError)
        #expect(requests(server).filter { uploadFields($0)[1] == "check" }.count == 1)
        #expect(server.sent.last == "q quit\n")
    }

    @Test func cancellationDuringSaveFinishesRequestAndQuits() async throws {
        let bytes = Data("upload".utf8)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        var checksum = Cksum()
        checksum.update(bytes)
        let server = uploadServer(checksum.result())
        let upload = makeUpload(server)
        let sending = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await sending.value == nil)
        let requestID = Mutex<String?>(nil)
        server.setResponder { operation, fields in
            if operation == "save" { requestID.withLock { $0 = fields[0] } }
            return []
        }
        let saving = capture { try await upload.save(name, replace: false) }
        try #require(await server.wait(for: { requestID.withLock { $0 != nil } }))
        saving.cancel()
        let id = try #require(requestID.withLock { $0 })
        server.send(uploadEnding(id) + "\n")
        #expect(await saving.value is CancellationError)
        #expect(requests(server).filter { uploadFields($0)[1] == "save" }.count == 1)
        #expect(server.sent.last == "q quit\n")
    }

    @Test func discardQuitsUploadSession() async throws {
        let bytes = Data("upload".utf8)
        let url = try source(bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        var checksum = Cksum()
        checksum.update(bytes)
        let server = uploadServer(checksum.result())
        let upload = makeUpload(server)
        let sending = capture { try await upload.send(url, size: nil, to: folder, name: name) { _ in } }
        try await start(server)
        #expect(await sending.value == nil)
        await upload.discard()
        #expect(server.sent.last == "q quit\n")
    }

    @Test func uploadFunctionsReplayFixtureRequestsAndData() async throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-files.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(object["cases"] as? [[String: Any]])
        let wanted = ["an upload starts", "a part of an upload", "the checksum of the upload", "the upload gets its name"]
        var fixtures: [UploadFixture] = []
        for caseName in wanted {
            let item = try #require(cases.first { $0["case"] as? String == caseName })
            let request = try #require(item["request"] as? String)
            let answers = try #require(item["answer"] as? [String])
            fixtures.append(UploadFixture(request: uploadFields(request), answers: answers))
        }
        let remaining = Mutex(fixtures)
        let server = FakeFileServer(nonce: nonce) { _, fields in
            let fixture = remaining.withLock { $0.removeFirst() }
            return fixture.answers.map { line in
                guard let space = line.firstIndex(of: " ") else { return fields[0] }
                return fields[0] + String(line[space...])
            }
        }
        let upload = makeUpload(server)
        let url = try source(Data("upload".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let sending = capture {
            try await upload.send(url, size: nil, to: Data("/work".utf8), name: Data("up.txt".utf8)) { _ in }
        }
        try await start(server)
        #expect(await sending.value == nil)
        let saving = capture { try await upload.save(Data("up.txt".utf8), replace: false) }
        #expect(await saving.value == nil)
        let sent = requests(server)
        #expect(sent.count == fixtures.count)
        for (fixture, request) in zip(fixtures, sent) {
            #expect(Array(uploadFields(request).dropFirst()) == Array(fixture.request.dropFirst()))
        }
        #expect(uploadedParts(server).map { $0.base64EncodedString() } == ["dXBsb2Fk"])
        await upload.discard()
    }
}

private struct UploadFixture: Sendable {
    let request: [String]
    let answers: [String]
}

private func uploadFields(_ text: String) -> [String] {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
}

private func uploadEnding(_ id: String, _ end: FileEnd = .ok) -> String {
    "\(id) end \(end.rawValue) "
}
