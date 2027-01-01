import CoderAPI
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Uploads in the background")
struct BackgroundUploadsTests {
    /// Stands in for the system's continued processing task.
    @MainActor
    private final class FakeSystem {
        var starts = 0
        var last: BackgroundUploads.Status?
        var ends: [Bool] = []
        var stop: () -> Void = {}

        func uploads(interval: Duration = .seconds(1)) -> BackgroundUploads {
            BackgroundUploads(storage: .inMemory(), interval: interval) { status, stop in
                self.starts += 1
                self.last = status
                self.stop = stop
                return .init(update: { self.last = $0 }, end: { self.ends.append($0) })
            }
        }
    }

    /// An upload that lasts until the test ends it or it is cancelled.
    private final class Gate: Sendable {
        let report = LockedValue<(@Sendable (Double) -> Void)?>(nil)
        let isOpen = LockedValue(false)

        func upload(_ report: @escaping @Sendable (Double) -> Void) async throws -> Int {
            self.report.withLock { $0 = report }
            while !isOpen.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
            return 1
        }
        func open() { isOpen.withLock { $0 = true } }
        var hasStarted: Bool { report.withLock { $0 != nil } }
        func send(_ fraction: Double) { report.withLock { $0 }?(fraction) }
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<2_000 where !condition() { try await Task.sleep(for: .milliseconds(1)) }
        try #require(condition())
    }

    @Test func oneTaskCoversUploadsThatOverlapAndEndsWithTheLast() async throws {
        let system = FakeSystem(), uploads = system.uploads()
        let first = Gate(), second = Gate()
        let a = Task { try await uploads.run(name: "a", bytes: 10, scope: "c", operation: first.upload) }
        try await until { first.hasStarted }
        let b = Task { try await uploads.run(name: "b", bytes: 10, scope: "c", operation: second.upload) }
        try await until { second.hasStarted }
        first.open()
        _ = try await a.value
        #expect(system.starts == 1)
        #expect(system.ends.isEmpty)
        second.open()
        _ = try await b.value
        #expect(system.ends == [true])

        let third = Gate()
        third.open()
        _ = try await uploads.run(name: "c", bytes: 10, scope: "c", operation: third.upload)
        #expect(system.starts == 2)
    }

    @Test func progressFollowsTheBytesAndNeverLooksStalled() async throws {
        let system = FakeSystem(), uploads = system.uploads(interval: .milliseconds(1))
        let gate = Gate()
        let run = Task { try await uploads.run(name: "a", bytes: 100, scope: "c", operation: gate.upload) }
        try await until { gate.hasStarted }
        gate.send(0.5)
        try await until { (system.last?.fraction ?? 0) >= 0.45 }
        #expect(system.last?.isFinishing == false)
        #expect((system.last?.fraction ?? 1) < 0.46)

        gate.send(1)
        try await until { system.last?.isFinishing == true && (system.last?.fraction ?? 0) >= 0.9 }
        let waiting = try #require(system.last?.fraction)
        try await until { (system.last?.fraction ?? 0) > waiting }
        #expect((system.last?.fraction ?? 1) < 1)
        gate.open()
        _ = try await run.value
    }

    @Test func aStopFromTheSystemFailsTheUploads() async throws {
        let system = FakeSystem(), uploads = system.uploads()
        let gate = Gate()
        let run = Task { try await uploads.run(name: "a", bytes: 1, scope: "c", operation: gate.upload) }
        try await until { gate.hasStarted }
        system.stop()
        await #expect(throws: UploadStopped.self) { try await run.value }
        #expect(system.ends == [false])
        #expect(workspaceUploadError(UploadStopped()) == L10n.string("upload.stopped"))
        #expect(attachmentUploadError(UploadStopped()) == L10n.string("upload.stopped"))
    }

    @Test func aHoldKeepsOneTaskBetweenFiles() async throws {
        let system = FakeSystem(), uploads = system.uploads()
        let endHold = uploads.hold([("a", 10), ("b", 10)], scope: "new")
        #expect(system.last?.fileCount == 2)
        let gate = Gate()
        gate.open()
        _ = try await uploads.run(name: "a", bytes: 10, scope: "new", operation: gate.upload)
        #expect(system.ends.isEmpty)
        // A stop also keeps the files that have not begun from starting.
        system.stop()
        await #expect(throws: UploadStopped.self) {
            _ = try await uploads.run(name: "b", bytes: 10, scope: "new", operation: gate.upload)
        }
        endHold()
        #expect(system.starts == 1)
        #expect(system.ends == [false])
    }

    @Test func theNextLaunchNamesTheFilesThatWereUploading() async throws {
        let storage = DraftStorage.inMemory()
        let uploads = BackgroundUploads(storage: storage)
        let gate = Gate()
        let run = Task { try await uploads.run(name: "big.zip", bytes: 1, scope: "c", operation: gate.upload) }
        try await until { gate.hasStarted }
        // The same launch says nothing about a file that is still on its way.
        #expect(uploads.takeInterrupted(scope: "c") == nil)

        let next = BackgroundUploads(storage: storage)
        #expect(next.takeInterrupted(scope: "other") == nil)
        #expect(BackgroundUploads(storage: storage, account: "other").takeInterrupted(scope: "c") == nil)
        #expect(next.takeInterrupted(scope: "c")?.notice == L10n.format("upload.interrupted", "big.zip"))
        #expect(next.takeInterrupted(scope: "c") == nil)

        gate.open()
        _ = try await run.value
        #expect(BackgroundUploads(storage: storage).takeInterrupted(scope: "c") == nil)
    }

    @Test func aReopenedChatSaysWhichFileDidNotFinish() async throws {
        let fixture = try ComposerFixture()
        let storage = DraftStorage.inMemory()
        let uploads = BackgroundUploads(storage: storage)
        let gate = Gate()
        let scope = fixture.conversation.chatID
        let run = Task { try await uploads.run(name: "big.zip", bytes: 1, scope: scope, operation: gate.upload) }
        try await until { gate.hasStarted }

        let composer = ComposerModel(
            conversation: fixture.conversation, service: fixture.composer.service, cache: fixture.cache,
            currentUserID: nil, drafts: fixture.drafts, uploads: BackgroundUploads(storage: storage)
        )
        composer.showInterruptedUploads()
        #expect(composer.notice?.text == L10n.format("upload.interrupted", "big.zip"))
        composer.notice = nil
        composer.showInterruptedUploads()
        #expect(composer.notice == nil)
        gate.open()
        _ = try await run.value
    }

    @Test func theEndOfASessionStopsItsUploadsAndForgetsThem() async throws {
        let scope = UUID().uuidString
        let uploads = BackgroundUploads.account(scope, storage: .inMemory())
        #expect(BackgroundUploads.account(scope, storage: .inMemory()) === uploads)
        let upload = Task {
            try await uploads.run(name: "notes.zip", bytes: 3, scope: "c") { _ in try await Task.sleep(for: .seconds(60)) }
        }
        await Task.yield()
        BackgroundUploads.end(scope)
        await #expect(throws: UploadStopped.self) { try await upload.value }
        #expect(BackgroundUploads.account(scope, storage: .inMemory()) !== uploads)
    }
}
