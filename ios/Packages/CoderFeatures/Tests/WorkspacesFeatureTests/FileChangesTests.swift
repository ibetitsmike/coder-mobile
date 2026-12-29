import CoderTestSupport
import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

@Suite("File changes")
struct FileChangesTests {
    private let nonce = "0123456789abcdef"
    private let folder = Data("/work/app".utf8)
    private let name = Data("file".utf8)
    private let load = "0123456789abcdef load\n"
    private let ready = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYXBw ZmFsc2U=\n"

    private func makeChanges(_ server: FakeFileServer) -> FileChanges {
        let connector = server.connector
        let nonce = self.nonce
        return FileChanges {
            FileSession(
                connector: connector, agentID: "agent", script: Data("script".utf8), nonce: nonce
            )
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

    @Test func countDistinguishesAnExactLimitFromMoreEntries() async throws {
        let cases: [(Int, Int, FileCount)] = [
            (2, 1, FileCount(value: 1, hasMore: false)),
            (2, 2, FileCount(value: 2, hasMore: false)),
            (2, 3, FileCount(value: 2, hasMore: true)),
            (1_000, 1_000, FileCount(value: 1_000, hasMore: false)),
            (1_000, 1_001, FileCount(value: 1_000, hasMore: true)),
        ]
        for (limit, actual, expected) in cases {
            let probes = Mutex<[Int]>([])
            let server = FakeFileServer(nonce: nonce) { _, fields in
                let probe = Int(fields[4]) ?? 0
                probes.withLock { $0.append(probe) }
                return [
                    "\(fields[0]) count \(min(actual, probe - 1))",
                    changeEnding(fields[0]),
                ]
            }
            let changes = makeChanges(server)
            let result = Task<FileCount, Error> { try await changes.count(folder, name, limit: limit) }
            try await start(server)
            #expect(try await result.value == expected)
            #expect(probes.withLock { $0 } == [limit + 2])
            #expect(requests(server).count == 1)
            await changes.close()
        }
    }

    @Test func deleteAndNewFolderPreserveEveryFailure() async throws {
        let endings: [FileEnd] = [.gone, .denied, .failed, .exists, .link, .name, .moved, .home, .mount]
        for operation in ["rm", "mkdir"] {
            for ending in endings {
                let server = FakeFileServer(nonce: nonce) { _, fields in
                    [changeEnding(fields[0], ending, detail: "why")]
                }
                let changes = makeChanges(server)
                let result = Task<Void, Error> {
                    if operation == "rm" {
                        try await changes.delete(folder, name, all: false)
                    } else {
                        try await changes.newFolder(folder, name)
                    }
                }
                try await start(server)
                let error = await failure(result)
                let failure = try #require(error as? FileFailure)
                #expect(failure.end == ending)
                #expect(failure.detail == "why")
                let sent = requests(server)
                try #require(sent.count == 1)
                #expect(changeFields(sent[0])[1] == operation)
                await changes.close()
            }
        }
    }

    @Test func aLostDeletionIsUnknownAndIsNotRepeated() async throws {
        let server = FakeFileServer(nonce: nonce) { _, _ in [] }
        let changes = makeChanges(server)
        let result = Task<Void, Error> { try await changes.delete(folder, name, all: false) }
        try await start(server)
        try await waitForRequests(server, 1)
        server.cut()
        let error = await failure(result)
        #expect(error is ChangeUnknown)
        #expect(requests(server).count == 1)
        #expect(server.connectionCount == 1)
        await changes.close()
    }

    @Test func aClosedSessionIsReplacedBeforeANewDeletion() async throws {
        let server = FakeFileServer(nonce: nonce) { _, fields in
            [changeEnding(fields[0])]
        }
        let changes = makeChanges(server)
        let first = Task<Void, Error> { try await changes.delete(folder, name, all: false) }
        try await start(server)
        _ = try await first.value
        await changes.close()

        let second = Task<Void, Error> { try await changes.delete(folder, name, all: false) }
        try await start(server, connection: 2)
        _ = try await second.value
        #expect(server.connectionCount == 2)
        #expect(requests(server).count == 2)
        await changes.close()
    }

    @Test func aStartupFailureIsNotAnUnknownDeletion() async throws {
        let server = FakeFileServer(nonce: nonce) { _, _ in [] }
        let changes = makeChanges(server)
        let result = Task<Void, Error> { try await changes.delete(folder, name, all: false) }
        try await start(server, missing: true)
        let error = await failure(result)
        #expect((error as? FileSessionError) == .unavailable(tool: "stat"))
        #expect(!(error is ChangeUnknown))
        #expect(requests(server).isEmpty)
        await changes.close()
    }

    @Test func changeNamesPreserveNewlinesDashesAndNonUTFBytes() async throws {
        let names = [
            Data("new\nline".utf8), Data("-leading".utf8), Data([0xff, 0xfe]),
        ]
        for (index, rawName) in names.enumerated() {
            let server = FakeFileServer(nonce: nonce) { _, fields in
                [changeEnding(fields[0])]
            }
            let changes = makeChanges(server)
            let result = Task<Void, Error> {
                if index % 2 == 0 {
                    try await changes.delete(folder, rawName, all: false)
                } else {
                    try await changes.newFolder(folder, rawName)
                }
            }
            try await start(server)
            _ = try await result.value
            let sent = requests(server)
            try #require(sent.count == 1)
            let fields = changeFields(sent[0])
            #expect(Data(base64Encoded: fields[3]) == rawName)
            await changes.close()
        }
    }

    @Test func userFileNamesAreValidatedWithoutChangingText() {
        #expect(fileName("") == nil)
        #expect(fileName(".") == nil)
        #expect(fileName("..") == nil)
        #expect(fileName("a/b") == nil)
        #expect(fileName("a\u{0}b") == nil)
        #expect(fileName(" x ") == Data(" x ".utf8))
        #expect(fileName("new\nline") == Data("new\nline".utf8))
        #expect(fileName("-leading") == Data("-leading".utf8))
    }

    @Test func aLostCountIsAPlainFailure() async throws {
        let server = FakeFileServer(nonce: nonce) { _, _ in [] }
        let changes = makeChanges(server)
        let result = Task<FileCount, Error> { try await changes.count(folder, name, limit: 1_000) }
        try await start(server)
        try await waitForRequests(server, 1)
        server.cut()
        let error = await failure(result)
        #expect((error as? FileSessionError) == .connectionLost)
        #expect(!(error is ChangeUnknown))
        #expect(requests(server).count == 1)
        await changes.close()
    }

    @Test func changeFunctionsReplayTheMutatingFixtureRequests() async throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-files.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(object["cases"] as? [[String: Any]])
        let wanted: Set<String> = [
            "the content of a folder is counted",
            "the home folder is refused",
            "a path that leads through a link",
            "a name that is a path",
            "a name that is not text",
            "a folder is deleted",
            "a folder that the app did not show as one",
            "a folder is created",
            "a taken name",
        ]
        var replayed = 0
        for item in cases {
            guard let caseName = item["case"] as? String, wanted.contains(caseName) else { continue }
            let request = try #require(item["request"] as? String)
            let fields = changeFields(request)
            let operation = fields[1]
            let path = try #require(Data(base64Encoded: fields[2]))
            let rawName = try #require(Data(base64Encoded: fields[3]))
            let answers = try #require(item["answer"] as? [String])
            let server = FakeFileServer(nonce: nonce) { _, actual in
                changeFixtureAnswers(answers, actual)
            }
            let changes = makeChanges(server)
            switch operation {
            case "count":
                let limit = (Int(fields[4]) ?? 2) - 2
                let result = Task<FileCount, Error> {
                    try await changes.count(path, rawName, limit: limit)
                }
                try await start(server)
                #expect(try await result.value.value == 1)
            case "rm":
                let all = fields.count > 4 && fields[4] == "folder"
                let result = Task<Void, Error> {
                    try await changes.delete(path, rawName, all: all)
                }
                try await start(server)
                try expectFixtureEnd(item, await failure(result))
            case "mkdir":
                let result = Task<Void, Error> { try await changes.newFolder(path, rawName) }
                try await start(server)
                try expectFixtureEnd(item, await failure(result))
            default:
                continue
            }
            replayed += 1
            let sent = requests(server)
            try #require(sent.count == 1)
            let actual = changeFields(sent[0])
            #expect(Array(actual.dropFirst()) == Array(fields.dropFirst()))
            await changes.close()
        }
        #expect(replayed == wanted.count)
    }

    private func expectFixtureEnd(_ item: [String: Any], _ error: Error?) throws {
        let result = try #require(item["result"] as? [String: Any])
        let expected = try #require(result["end"] as? String)
        if expected == "ok" {
            #expect(error == nil)
        } else {
            let failure = try #require(error as? FileFailure)
            #expect(failure.end.rawValue == expected)
        }
    }
}

private func changeFields(_ text: String) -> [String] {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: " ", omittingEmptySubsequences: false).map(String.init)
}

private func changeEnding(_ id: String, _ end: FileEnd = .ok, detail: String = "") -> String {
    "\(id) end \(end.rawValue) \(Data(detail.utf8).base64EncodedString())"
}

private func changeFixtureAnswers(_ answers: [String], _ fields: [String]) -> [String] {
    answers.map { line in
        guard let space = line.firstIndex(of: " ") else { return fields[0] }
        return fields[0] + String(line[space...])
    }
}
