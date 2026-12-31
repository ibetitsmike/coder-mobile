import Dispatch
import Foundation
import Synchronization
import Testing
@testable import CoderAuth

private final class DeleteCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func record(_ names: [String]) {
        lock.lock()
        stored = names
        lock.unlock()
    }

    var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private final class LockOnSecondCheck: @unchecked Sendable {
    private let lock = NSLock()
    private var checks = 0

    func check() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        checks += 1
        return checks > 1
    }
}

private func waitForSignal(_ semaphore: DispatchSemaphore) async -> Bool {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: semaphore.wait(timeout: .now() + .seconds(5)) == .success)
        }
    }
}

private func putBigEndian<T: FixedWidthInteger>(_ value: T, in data: inout Data, at offset: Int) {
    var value = value.bigEndian
    let replacement = withUnsafeBytes(of: &value) { Data($0) }
    data.replaceSubrange(offset..<(offset + replacement.count), with: replacement)
}

@Suite struct SavedCopiesTests {
    @Test func roundTripSurvivesCloseAndOpen() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let bytes = Data("private chat payload".utf8)
        copies.open()
        fixture.setNow(2)
        #expect(await copies.write("chat:secret", bytes))
        let leftover = fixture.accountDir().appendingPathComponent(".leftover.tmp")
        try Data("old temporary write".utf8).write(to: leftover)
        await copies.close().value
        #expect(await copies.read("chat:secret") == nil)
        fixture.setNow(3)
        copies.open()
        _ = await copies.read("chat:any")
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        fixture.setNow(4)
        let copy = await copies.read("chat:secret")
        #expect(copy?.data == bytes)
        #expect(copy?.confirmedAt == Date(timeIntervalSince1970: 2))
    }

    @Test func writeKeepsASuppliedConfirmationTime() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        fixture.setNow(2)
        #expect(await copies.write("chat:secret", Data("payload".utf8),
            confirmedAt: Date(timeIntervalSince1970: 0.5)))
        let file = try #require(fixture.dataFiles().first)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.modificationDate] as? Date == Date(timeIntervalSince1970: 2))
        #expect((await copies.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 0.5))
    }

    @Test func aNewStoreReadsACopy() async throws {
        let fixture = try SavedCopiesFixture()
        let older = fixture.store()
        older.open()
        #expect(await older.write("chat:secret", Data("payload".utf8)))
        await older.close().value
        let reopened = fixture.store()
        reopened.open()
        #expect((await reopened.read("chat:secret"))?.data == Data("payload".utf8))
    }

    @Test func aKeyThatCannotBeMadeIsTriedOncePerOpen() async throws {
        let fixture = try SavedCopiesFixture()
        fixture.keys.failWrap = true
        let copies = fixture.store()
        copies.open()
        #expect(await copies.read("chat:one") == nil)
        #expect(!(await copies.write("chat:one", Data("payload".utf8))))
        #expect(await copies.read("chat:one") == nil)
        #expect(fixture.keys.wrapCalls == 1)
        copies.open()
        #expect(await copies.read("chat:one") == nil)
        #expect(fixture.keys.wrapCalls == 2)
    }

    @Test func aBusyKeyStoreKeepsTheFiles() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        let oldFiles = fixture.dataFiles()
        let keyFile = fixture.accountDir().appendingPathComponent("key")
        await copies.close().value
        fixture.keys.busy = true
        copies.open()
        #expect(await copies.read("chat:any") == nil)
        #expect(copies.isUnavailable)
        #expect(oldFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: keyFile.path))
        #expect(fixture.keys.deleted.isEmpty)
        fixture.keys.busy = false
        copies.open()
        #expect((await copies.read("chat:one"))?.data == Data("payload".utf8))
        #expect(!copies.isUnavailable)
    }

    @Test func aDeleteWhileTheKeyStoreIsBusyHappensAfterTheNextOpen() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:gone", Data("gone payload".utf8)))
        #expect(await copies.write("chat:kept", Data("kept payload".utf8)))
        await copies.close().value
        fixture.keys.busy = true
        copies.open()
        await copies.delete("chat:gone")
        await copies.close().value
        fixture.keys.busy = false
        copies.open()
        #expect(await copies.read("chat:gone") == nil)
        #expect((await copies.read("chat:kept"))?.data == Data("kept payload".utf8))
    }

    @Test func aNewCopyAfterALateDeleteStays() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:gone", Data("old payload".utf8)))
        #expect(await copies.write("chat:kept", Data("kept payload".utf8)))
        await copies.close().value
        fixture.keys.busy = true
        copies.open()
        await copies.delete("chat:gone")
        await copies.close().value
        fixture.keys.busy = false
        copies.open()
        let replacement = Data("new payload".utf8)
        #expect(await copies.write("chat:gone", replacement))
        #expect((await copies.read("chat:gone"))?.data == replacement)
    }

    @Test func closePreventsALaterReadFromReopening() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        await copies.close().value
        #expect(await copies.read("chat:one") == nil)
    }

    @Test func openRightAfterCloseStartsWins() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:old", Data("old".utf8)))
        let closing = copies.close()
        copies.open()
        await closing.value
        let bytes = Data("new payload".utf8)
        #expect(await copies.write("chat:new", bytes))
        #expect((await copies.read("chat:new"))?.data == bytes)
    }

    @Test func writeAfterDeleteAllDoesNotRecreateTheFolder() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        await copies.deleteAll(isFinal: false).value
        #expect(!(await copies.write("chat:one", Data("payload".utf8))))
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
    }

    @Test func openRightAfterDeleteAllStartsKeepsTheStoreUsable() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:old", Data("old".utf8)))
        let deleting = copies.deleteAll(isFinal: false)
        copies.open()
        await deleting.value
        let bytes = Data("new payload".utf8)
        #expect(await copies.write("chat:new", bytes))
        #expect((await copies.read("chat:new"))?.data == bytes)
    }

    @Test func aClosedStoreIgnoresReadsAndWrites() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let first = Data("first".utf8)
        #expect(!(await copies.write("chat:one", first)))
        #expect(await copies.read("chat:one") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        copies.open()
        fixture.setNow(2)
        #expect(await copies.write("chat:one", first))
        await copies.close().value
        fixture.setNow(3)
        #expect(!(await copies.write("chat:one", Data("second".utf8))))
        #expect(await copies.read("chat:one") == nil)
        fixture.setNow(4)
        copies.open()
        #expect((await copies.read("chat:one"))?.data == first)
    }

    @Test func namesAndBytesRevealNothing() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let id = "20000000-0000-4000-8000-000000000244"
        let name = "chat:\(id)"
        let secret = "a sensitive chat body that must not be readable"
        copies.open()
        fixture.setNow(2)
        #expect(await copies.write(name, Data(secret.utf8)))
        #expect(fixture.dataFiles().allSatisfy {
            $0.lastPathComponent.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
        })
        for file in fixture.files() {
            let contents = try Data(contentsOf: file)
            #expect(!file.lastPathComponent.contains(id))
            for text in [id, name, secret] {
                #expect(contents.range(of: Data(text.utf8)) == nil)
            }
        }
    }

    @Test func swappedFilesDeleteTheAccount() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:first", Data("first payload".utf8)))
        let firstFile = try #require(fixture.dataFiles().first)
        fixture.setNow(2)
        #expect(await copies.write("chat:second", Data("second payload".utf8)))
        let secondFile = try #require(fixture.dataFiles().first { $0 != firstFile })
        let firstBytes = try Data(contentsOf: firstFile)
        try Data(contentsOf: secondFile).write(to: firstFile)
        try firstBytes.write(to: secondFile)
        #expect(await copies.read("chat:first") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.deleted.count == 1)
    }

    @Test func aChangedCiphertextByteDeletesTheAccount() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        let file = try #require(fixture.dataFiles().first)
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        #expect(await copies.read("chat:one") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.deleted.count == 1)
    }

    @Test func aChangedFileDoesNotStopLaterCopies() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:a", Data("a".utf8)))
        #expect(await copies.write("chat:b", Data("b".utf8)))
        let file = try #require(fixture.dataFiles().first)
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        let first = await copies.read("chat:a")
        let second = await copies.read("chat:b")
        #expect(first == nil || second == nil)
        #expect(fixture.dataFiles().isEmpty)
        #expect(await copies.write("chat:c", Data("c".utf8)))
        #expect((await copies.read("chat:c"))?.data == Data("c".utf8))
    }

    @Test func aChangedConfirmationTimeDeletesTheAccount() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        let file = try #require(fixture.dataFiles().first)
        var bytes = try Data(contentsOf: file)
        putBigEndian(Int64(999), in: &bytes, at: 4)
        try bytes.write(to: file)
        #expect(await copies.read("chat:one") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.deleted.count == 1)
    }

    @Test func aLostWrappingKeyDeletesTheOldAccount() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        let oldFiles = fixture.dataFiles()
        fixture.keys.isLost = true
        await copies.close().value
        copies.open()
        #expect(await copies.read("chat:any") == nil)
        #expect(!fixture.keys.deleted.isEmpty)
        #expect(oldFiles.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(fixture.dataFiles().isEmpty)
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir().appendingPathComponent("key").path))
    }

    @Test func anotherFormatDeletesOnlyThatFile() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:first", Data("first".utf8)))
        let firstFile = try #require(fixture.dataFiles().first)
        fixture.setNow(2)
        #expect(await copies.write("chat:second", Data("second".utf8)))
        var bytes = try Data(contentsOf: firstFile)
        putBigEndian(UInt32(2), in: &bytes, at: 0)
        try bytes.write(to: firstFile)
        #expect(await copies.read("chat:first") == nil)
        #expect(!FileManager.default.fileExists(atPath: firstFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect((await copies.read("chat:second"))?.data == Data("second".utf8))
        #expect(fixture.keys.deleted.isEmpty)
    }

    @Test func deleteAllUsesTheRequiredOrder() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:first", Data("first".utf8)))
        fixture.setNow(2)
        #expect(await copies.write("chat:second", Data("second".utf8)))
        let names = fixture.files().map { $0.lastPathComponent }
        let capture = DeleteCapture()
        fixture.keys.onDelete = { capture.record(fixture.files().map { $0.lastPathComponent }) }
        await copies.deleteAll(isFinal: false).value
        #expect(fixture.keys.deleted.count == 1)
        #expect(names.allSatisfy { capture.names.contains($0) })
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
    }

    @Test func aLockedPhoneLeavesTheStoreClosed() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        fixture.setLocked(true)
        copies.open()
        #expect(!(await copies.write("chat:one", Data("payload".utf8))))
        #expect(await copies.read("chat:one") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        fixture.setLocked(false)
        fixture.setNow(2)
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        #expect((await copies.read("chat:one"))?.data == Data("payload".utf8))
    }

    @Test func aFinalDeleteStaysFinal() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        await copies.deleteAll(isFinal: true).value
        let wraps = fixture.keys.wrapCalls
        await copies.close().value
        copies.open()
        #expect(!(await copies.write("chat:one", Data("payload".utf8))))
        #expect(await copies.read("chat:one") == nil)
        await copies.delete("chat:one")
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.wrapCalls == wraps)
    }

    @Test func theBuildIsKept() async throws {
        let fixture = try SavedCopiesFixture()
        let first = fixture.store(build: "1")
        first.open()
        #expect(await first.write("chat:secret", Data("payload".utf8)))
        await first.close().value
        let second = fixture.store(build: "2")
        second.open()
        #expect((await second.read("chat:secret"))?.build == "1")
        #expect(await second.write("chat:secret", Data("payload".utf8), build: "1"))
        #expect((await second.read("chat:secret"))?.build == "1")
    }

    @Test func aLostKeyWhileLockedKeepsTheFiles() async throws {
        let fixture = try SavedCopiesFixture()
        let original = fixture.store()
        original.open()
        #expect(await original.write("chat:one", Data("payload".utf8)))
        await original.close().value
        let oldFiles = fixture.dataFiles()
        let keyFile = fixture.accountDir().appendingPathComponent("key")
        fixture.keys.isLost = true
        let turner = LockOnSecondCheck()
        let copies = SavedCopies(directory: fixture.accountDir(), keyStore: fixture.keys, build: "1",
            isLocked: { turner.check() }, now: { Date(timeIntervalSince1970: 1) })
        copies.open()
        #expect(await copies.read("chat:any") == nil)
        #expect(oldFiles.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: keyFile.path))
        #expect(fixture.keys.deleted.isEmpty)
    }

    @Test func aChangedBuildDeletesTheAccount() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:one", Data("payload".utf8)))
        let file = try #require(fixture.dataFiles().first)
        var bytes = try Data(contentsOf: file)
        bytes[14] ^= 1
        try bytes.write(to: file)
        #expect(await copies.read("chat:one") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.deleted.count == 1)
    }

    @Test func theChatCountLimitRemovesTheLeastRecentlyUsedCopy() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        fixture.setNow(0)
        copies.open()
        for index in 0...SavedCopies.maxFiles {
            fixture.setNow(1_000 + Double(index))
            #expect(await copies.write("chat:\(index)", Data([UInt8(index)])))
        }
        #expect(fixture.dataFiles().count == SavedCopies.maxFiles)
        #expect(await copies.read("chat:0") == nil)
        #expect((await copies.read("chat:\(SavedCopies.maxFiles)"))?.data == Data([UInt8(SavedCopies.maxFiles)]))
    }

    @Test func theAccountSizeLimitRemovesTheLeastRecentlyUsedCopy() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:large", Data("large".utf8)))
        let large = try #require(fixture.dataFiles().first)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(SavedCopies.maxBytes))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: large.path)
        fixture.setNow(2_000)
        #expect(await copies.write("chat:small", Data("small".utf8)))
        #expect(!FileManager.default.fileExists(atPath: large.path))
        #expect(fixture.dataFiles().count == 1)
        #expect((await copies.read("chat:small"))?.data == Data("small".utf8))
    }

    @Test func ageUsesConfirmationTimeAndAReadUpdatesRecency() async throws {
        let fixture = try SavedCopiesFixture()
        let base = 1_000_000.0
        fixture.setNow(base)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:old", Data("old".utf8)))
        let oldFile = try #require(fixture.dataFiles().first)
        fixture.setNow(base + 100)
        #expect(await copies.write("chat:fresh", Data("fresh".utf8)))
        fixture.setNow(base + SavedCopies.maxAge - 1)
        #expect((await copies.read("chat:old"))?.confirmedAt == Date(timeIntervalSince1970: base))
        let attributes = try FileManager.default.attributesOfItem(atPath: oldFile.path)
        #expect(attributes[.modificationDate] as? Date == Date(timeIntervalSince1970: base + SavedCopies.maxAge - 1))
        fixture.setNow(base + SavedCopies.maxAge)
        await copies.prune()
        #expect(await copies.read("chat:old") == nil)
        #expect((await copies.read("chat:fresh"))?.data == Data("fresh".utf8))
    }

    @Test func copyIsGoneWhenTheClockGoesBackAfterThirtyDays() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        fixture.setNow(31 * day)
        #expect(await copies.read("chat:secret") == nil)
        fixture.setNow(day)
        await copies.close().value
        let restarted = fixture.store()
        restarted.open()
        #expect(await restarted.read("chat:secret") == nil)
    }

    @Test func timeSeenCountsAfterARestart() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        let payload = Data("payload".utf8)
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", payload))
        fixture.setNow(20 * day)
        #expect((await copies.read("chat:secret"))?.data == payload)
        fixture.setNow(19.5 * day)
        await copies.close().value
        let restarted = fixture.store()
        restarted.open()
        #expect((await restarted.read("chat:secret"))?.data == payload)
        fixture.setNow(30.1 * day)
        #expect(await restarted.read("chat:secret") == nil)
    }

    @Test func theLatestTimeSeenCountsWhenTheClockGoesBackAFewHours() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        fixture.setNow(30.2 * day)
        _ = await copies.read("chat:other")
        fixture.setNow(29.9 * day)
        #expect(await copies.read("chat:secret") == nil)
    }

    @Test func aClockLessThanADayBehindReads() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        let payload = Data("payload".utf8)
        fixture.setNow(day)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", payload))
        fixture.setNow(day - 23 * 60.0 * 60)
        #expect((await copies.read("chat:secret"))?.data == payload)
    }

    @Test func aClockDaysBehindHides() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        let payload = Data("payload".utf8)
        fixture.setNow(10 * day)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", payload))
        let file = try #require(fixture.dataFiles().first)
        fixture.setNow(8 * day)
        #expect(await copies.read("chat:secret") == nil)
        #expect((await copies.kept(["chat:secret"])).isEmpty)
        await copies.prune()
        #expect(FileManager.default.fileExists(atPath: file.path))
        fixture.setNow(10 * day)
        #expect((await copies.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 10 * day))
        fixture.setNow(8 * day)
        await copies.close().value
        let restarted = fixture.store()
        restarted.open()
        #expect(await restarted.read("chat:secret") == nil)
        #expect((await restarted.kept(["chat:secret"])).isEmpty)
        await restarted.prune()
        #expect(FileManager.default.fileExists(atPath: file.path))
        fixture.setNow(10 * day)
        #expect((await restarted.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 10 * day))
    }

    @Test func aCleanUpBeforeTheFirstReadKeepsTheTime() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(10 * day)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        await copies.close().value
        fixture.setNow(8 * day)
        let restarted = fixture.store()
        await restarted.prune()
        restarted.open()
        #expect(await restarted.read("chat:secret") == nil)
        await restarted.close().value
        fixture.setNow(10 * day)
        let third = fixture.store()
        third.open()
        #expect((await third.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 10 * day))
    }

    @Test func anOldCopyDoesNotSetTheTimeBack() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(10 * day)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        fixture.setNow(8 * day)
        #expect(!(await copies.write("chat:secret", Data("new".utf8), confirmedAt: Date(timeIntervalSince1970: 8 * day))))
        #expect(await copies.read("chat:secret") == nil)
        fixture.setNow(10 * day)
        #expect((await copies.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 10 * day))
    }

    @Test func freshDataRepairsAFutureDate() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("a", Data("a".utf8)))
        let aFile = try #require(fixture.dataFiles().first)
        fixture.setNow(400 * day)
        #expect(await copies.write("b", Data("b".utf8)))
        #expect(!FileManager.default.fileExists(atPath: aFile.path))
        let bFile = try #require(fixture.dataFiles().first)
        fixture.setNow(day)
        #expect(await copies.read("b") == nil)
        #expect(await copies.write("c", Data("c".utf8)))
        #expect((await copies.read("c"))?.data == Data("c".utf8))
        #expect(!FileManager.default.fileExists(atPath: bFile.path))
    }

    @Test func aBrokenSeenFileIsNoTimeYet() async throws {
        let fixture = try SavedCopiesFixture()
        let payload = Data("payload".utf8)
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", payload))
        await copies.close().value
        let seen = fixture.accountDir().appendingPathComponent(".seen")
        try Data([1, 2, 3]).write(to: seen)
        let restarted = fixture.store()
        restarted.open()
        #expect((await restarted.read("chat:secret"))?.data == payload)
        #expect(try Data(contentsOf: seen).count == 8)
    }

    @Test func deleteAllRemovesSeen() async throws {
        let fixture = try SavedCopiesFixture()
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        let seen = fixture.accountDir().appendingPathComponent(".seen")
        #expect(FileManager.default.fileExists(atPath: seen.path))
        await copies.deleteAll(isFinal: false).value
        #expect(!FileManager.default.fileExists(atPath: seen.path))
    }

    @Test func theTimeIsStoredAtMostOnceAnHour() async throws {
        let fixture = try SavedCopiesFixture()
        fixture.setNow(0)
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        let seen = fixture.accountDir().appendingPathComponent(".seen")
        let initial = try Data(contentsOf: seen)
        fixture.setNow(10 * 60.0)
        _ = await copies.read("chat:secret")
        #expect(try Data(contentsOf: seen) == initial)
        fixture.setNow(61 * 60.0)
        _ = await copies.read("chat:secret")
        #expect(try Data(contentsOf: seen) != initial)
    }

    @Test func anUnreadableFileDoesNotDeleteTheOthers() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:first", Data("first".utf8)))
        let unreadable = try #require(fixture.dataFiles().first)
        try FileManager.default.removeItem(at: unreadable)
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: false)
        fixture.setNow(2_000)
        #expect(await copies.write("chat:second", Data("second".utf8)))
        await copies.prune()
        #expect(await copies.read("chat:first") == nil)
        #expect((await copies.read("chat:second"))?.data == Data("second".utf8))
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir().path))
        #expect(fixture.keys.deleted.isEmpty)
    }

    @Test func aStoreOpenedDuringADeleteWorksAgain() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        #expect(await copies.write("chat:old", Data("old".utf8)))
        let deleting = copies.deleteAll(isFinal: false)
        copies.open()
        _ = await copies.read("chat:old")
        await deleting.value
        let replacement = Data("new".utf8)
        #expect(await copies.write("chat:new", replacement))
        #expect((await copies.read("chat:new"))?.data == replacement)
    }

    @Test func aSuccessorWaitsForTheFinalDelete() async throws {
        let fixture = try SavedCopiesFixture()
        let old = fixture.store()
        old.open()
        #expect(await old.write("chat:old", Data("old".utf8)))
        let deleting = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        fixture.keys.onDelete = {
            deleting.signal()
            release.wait()
        }
        let deletion = old.deleteAll(isFinal: true)
        #expect(await waitForSignal(deleting))
        fixture.keys.onDelete = nil
        let successor = SavedCopies(directory: fixture.accountDir(), keyStore: fixture.keys, build: "1",
            isLocked: { false }, now: { Date(timeIntervalSince1970: 2) }, after: deletion)
        successor.open()
        let writing = Task {
            await successor.write("chat:new", Data("new".utf8))
        }
        await Task.yield()
        release.signal()
        #expect(await writing.value)
        await deletion.value
        #expect(!(await old.write("chat:old", Data("again".utf8))))
        #expect((await successor.read("chat:new"))?.data == Data("new".utf8))
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir().appendingPathComponent("key").path))
    }

    @Test func openedWaitsForTheFirstOpen() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let returned = Mutex(false)
        let waiting = Task {
            await copies.opened()
            returned.withLock { $0 = true }
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!returned.withLock { $0 })
        copies.open()
        await waiting.value
        #expect(returned.withLock { $0 })
    }

    @Test func openedReturnsForAnOpenStore() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        copies.open()
        await copies.opened()
    }

    @Test func openedReturnsAfterAFinalDeletion() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let returned = Mutex(false)
        let waiting = Task {
            await copies.opened()
            returned.withLock { $0 = true }
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!returned.withLock { $0 })
        await copies.deleteAll(isFinal: true).value
        await waiting.value
        #expect(returned.withLock { $0 })
        await copies.opened()
    }

    @Test func openedReturnsAfterADeletionThatIsNotFinal() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let returned = Mutex(false)
        let waiting = Task {
            await copies.opened()
            returned.withLock { $0 = true }
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!returned.withLock { $0 })
        await copies.deleteAll(isFinal: false).value
        await waiting.value
        #expect(returned.withLock { $0 })
        copies.open()
        await copies.opened()
    }

    @Test func openedReturnsWhenCancelled() async throws {
        let fixture = try SavedCopiesFixture()
        let copies = fixture.store()
        let returned = Mutex(false)
        let waiting = Task {
            await copies.opened()
            returned.withLock { $0 = true }
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!returned.withLock { $0 })
        waiting.cancel()
        await waiting.value
        #expect(returned.withLock { $0 })
    }
}
