import Foundation
import Testing
@testable import CoderAuth

private final class FakeCopyKeyStore: CopyKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private let prefix = Data("wrapped:".utf8)
    private var values: [String: Data] = [:]
    var busy = false
    var isLost = false
    var failWrap = false
    var wrapCalls = 0
    var deleted: [String] = []
    var onDelete: (() -> Void)?

    func wrap(_ dataKey: Data, folder: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        wrapCalls += 1
        if busy || failWrap { throw CopyKeyError.unavailable }
        var wrapped = prefix
        wrapped.append(dataKey)
        values[folder] = wrapped
        return wrapped
    }

    func unwrap(_ wrapped: Data, folder: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if busy { throw CopyKeyError.unavailable }
        if isLost { isLost = false; throw CopyKeyError.lost }
        guard wrapped.starts(with: prefix) else { throw CopyKeyError.lost }
        return Data(wrapped.dropFirst(prefix.count))
    }

    func delete(folder: String) throws {
        lock.lock()
        deleted.append(folder)
        values.removeValue(forKey: folder)
        let hook = onDelete
        lock.unlock()
        hook?()
    }

    func folders() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(values.keys)
    }
}

private final class SavedCopiesFixture: @unchecked Sendable {
    let root: URL
    let keys = FakeCopyKeyStore()
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1)
    private var locked = false

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("saved-copies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func store(folder: String = "folder", build: String = "1") -> SavedCopies {
        SavedCopies(directory: accountDir(folder), keyStore: keys, build: build,
            isLocked: { [self] in deviceIsLocked() }, now: { [self] in currentDate() })
    }

    func setNow(_ seconds: Double) {
        lock.lock()
        date = Date(timeIntervalSince1970: seconds)
        lock.unlock()
    }

    func setLocked(_ value: Bool) {
        lock.lock()
        locked = value
        lock.unlock()
    }

    func accountDir(_ folder: String = "folder") -> URL { root.appendingPathComponent(folder) }

    func files(_ folder: String = "folder") -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: accountDir(folder), includingPropertiesForKeys: nil)) ?? []
    }

    func dataFiles(_ folder: String = "folder") -> [URL] {
        files(folder).filter { $0.lastPathComponent != "key" && !$0.lastPathComponent.hasPrefix(".") }
    }

    private func currentDate() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    private func deviceIsLocked() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return locked
    }
}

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
}
