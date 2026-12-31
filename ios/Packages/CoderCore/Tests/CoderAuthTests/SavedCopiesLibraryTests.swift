import Foundation
import Testing
@testable import CoderAuth

@MainActor
@Suite struct SavedCopiesLibraryTests {
    @Test func onlyUnlistedAccountsAreRemoved() async throws {
        let fixture = try SavedCopiesFixture()
        let library = fixture.library()
        let keep = library.store("keep")
        let remove = library.store("remove")
        keep.open()
        remove.open()
        #expect(await keep.write("chat:keep", Data("keep".utf8)))
        #expect(await remove.write("chat:remove", Data("remove".utf8)))
        await library.cleanUp(keeping: ["keep"])
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir("keep").path))
        #expect(!FileManager.default.fileExists(atPath: fixture.accountDir("remove").path))
        #expect(fixture.keys.deleted.count == 1)
        #expect(fixture.keys.deleted.contains("remove"))
        #expect((await keep.read("chat:keep"))?.data == Data("keep".utf8))
    }

    @Test func aKeptClosedStoreIsPrunedWithoutItsKey() async throws {
        let fixture = try SavedCopiesFixture()
        let base = 1_000_000.0
        fixture.setNow(base)
        let library = fixture.library()
        let copies = library.store("keep")
        copies.open()
        #expect(await copies.write("chat:old", Data("old".utf8)))
        let oldFile = try #require(fixture.dataFiles("keep").first)
        fixture.setNow(base + 100)
        #expect(await copies.write("chat:new", Data("new".utf8)))
        let newFile = try #require(fixture.dataFiles("keep").first { $0 != oldFile })
        await copies.close().value
        fixture.setNow(base + SavedCopies.maxAge + 50)
        await library.cleanUp(keeping: ["keep"])
        #expect(!FileManager.default.fileExists(atPath: oldFile.path))
        #expect(FileManager.default.fileExists(atPath: newFile.path))
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir("keep").appendingPathComponent("key").path))
        copies.open()
        #expect((await copies.read("chat:new"))?.data == Data("new".utf8))
    }

    @Test func aCleanUpBeforeTheFirstReadKeepsTheTime() async throws {
        let fixture = try SavedCopiesFixture()
        let day = 24.0 * 60 * 60
        fixture.setNow(10 * day)
        let library = fixture.library()
        let copies = library.store("folder")
        copies.open()
        #expect(await copies.write("chat:secret", Data("payload".utf8)))
        await copies.close().value
        fixture.setNow(8 * day)
        let restarted = fixture.library()
        let restartedCopies = restarted.store("folder")
        await restarted.cleanUp(keeping: ["folder"])
        restartedCopies.open()
        #expect(await restartedCopies.read("chat:secret") == nil)
        await restartedCopies.close().value
        fixture.setNow(10 * day)
        let third = fixture.library()
        let thirdCopies = third.store("folder")
        thirdCopies.open()
        #expect((await thirdCopies.read("chat:secret"))?.confirmedAt == Date(timeIntervalSince1970: 10 * day))
    }

    @Test func orphanedKeyItemsAreDeletedAndKeyFilesStay() async throws {
        let fixture = try SavedCopiesFixture()
        let library = fixture.library()
        _ = try fixture.keys.wrap(Data(repeating: 7, count: 32), folder: "orphan")
        _ = try fixture.keys.wrap(Data(repeating: 8, count: 32), folder: "withKey")
        try FileManager.default.createDirectory(at: fixture.accountDir("withKey"), withIntermediateDirectories: true)
        try Data("key".utf8).write(to: fixture.accountDir("withKey").appendingPathComponent("key"))
        await library.cleanUp(keeping: ["withKey"])
        let folders = try fixture.keys.folders()
        #expect(!folders.contains("orphan"))
        #expect(folders.contains("withKey"))
    }

    @Test func nothingHappensWhileLocked() async throws {
        let fixture = try SavedCopiesFixture()
        let library = fixture.library()
        let copies = library.store("remove")
        copies.open()
        #expect(await copies.write("chat:remove", Data("remove".utf8)))
        fixture.setLocked(true)
        await library.cleanUp(keeping: [])
        #expect(FileManager.default.fileExists(atPath: fixture.accountDir("remove").path))
        #expect(fixture.keys.deleted.isEmpty)
    }

    @Test func nothingHappensWhenRootCannotBeListed() async throws {
        let fixture = try SavedCopiesFixture()
        try FileManager.default.removeItem(at: fixture.root)
        try Data("not a directory".utf8).write(to: fixture.root)
        let library = fixture.library()
        _ = try fixture.keys.wrap(Data(repeating: 9, count: 32), folder: "orphan")
        await library.cleanUp(keeping: [])
        #expect(try fixture.keys.folders().contains("orphan"))
        #expect(fixture.keys.deleted.isEmpty)
    }

    @Test func endThenStoreGivesAWorkingReplacement() async throws {
        let fixture = try SavedCopiesFixture()
        let library = fixture.library()
        let old = library.store("folder")
        old.open()
        #expect(await old.write("chat:old", Data("old".utf8)))
        let deletion = library.end("folder")
        await deletion.value
        #expect(!(await old.write("chat:old", Data("again".utf8))))
        let replacement = library.store("folder")
        #expect(old !== replacement)
        replacement.open()
        let bytes = Data("new".utf8)
        #expect(await replacement.write("chat:new", bytes))
        #expect((await replacement.read("chat:new"))?.data == bytes)
        #expect(await replacement.read("chat:old") == nil)
    }

    @Test func folderIsStableHexForAnAccount() {
        let first = SavedCopiesLibrary.folder(deployment: "deployment", userID: "user")
        let same = SavedCopiesLibrary.folder(deployment: "deployment", userID: "user")
        let other = SavedCopiesLibrary.folder(deployment: "deployment", userID: "other")
        #expect(first.count == 64)
        #expect(first.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil)
        #expect(first == same)
        #expect(first != other)
    }

    @Test func cleanUpSaysWhetherItRan() async throws {
        let locked = try SavedCopiesFixture()
        locked.setLocked(true)
        #expect(await locked.library().cleanUp(keeping: []) == false)

        let unlistable = try SavedCopiesFixture()
        try FileManager.default.removeItem(at: unlistable.root)
        try Data("not a directory".utf8).write(to: unlistable.root)
        #expect(await unlistable.library().cleanUp(keeping: []) == false)

        let fixture = try SavedCopiesFixture()
        #expect(await fixture.library().cleanUp(keeping: []) == true)
    }
}
