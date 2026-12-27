import CoderAuth
import CoderModels
import Foundation
import Synchronization
import Testing
@testable import AgentsFeature

private struct PlainCopyKeyStore: CopyKeyStore {
    func wrap(_ dataKey: Data, folder: String) throws -> Data { dataKey }
    func unwrap(_ wrapped: Data, folder: String) throws -> Data { wrapped }
    func delete(folder: String) throws {}
    func folders() throws -> [String] { [] }
}

private func makeCopies() throws -> (SavedCopies, URL) {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("saved-list-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copies = SavedCopies(
        directory: folder, keyStore: PlainCopyKeyStore(), build: "1", isLocked: { false }
    )
    copies.open()
    return (copies, folder)
}

private func chat(_ id: String, extra: [String: Any] = [:]) -> Chat {
    makeChat(id: id, updatedAt: stamp(Date.now), extra: extra)
}

private func readChats(_ copies: SavedCopies, _ name: String) async throws -> [Chat]? {
    guard let copy = await copies.read(name) else { return nil }
    return try WireJSON.decoder.decode([Chat].self, from: copy.data)
}

@Suite struct SavedChatListTests {
    @Test func pageAndOpenedChats() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let b = chat("b"), c = chat("c"), d = chat("d")
        let a = chat("a", extra: ["children": [chatObject(id: "b", updatedAt: stamp(Date.now))]])
        for id in ["a", "b", "d"] { await copies.write("chat:\(id)", Data("x".utf8)) }
        let list = SavedChatList(copies: copies)
        await list.savePage([a, c])
        await list.opened(d)
        await list.opened(b)
        await list.opened(a)
        let rows = try #require(await list.load())
        #expect(rows.chats.map(\.id) == ["a", "c", "d"])
        #expect(rows.kept == Set(["a", "b", "d"]))
    }

    @Test func anOpenedChatWithoutCopyLeaves() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let d = chat("d"), e = chat("e"), f = chat("f")
        for id in ["d", "e", "f"] { await copies.write("chat:\(id)", Data("x".utf8)) }
        let list = SavedChatList(copies: copies)
        await list.opened(d)
        await list.opened(e)
        await copies.delete("chat:d")
        await list.opened(f)
        let rows = try #require(await list.load())
        #expect(rows.chats.map(\.id) == ["f", "e"])
        let stored = try #require(await readChats(copies, "opened"))
        #expect(stored.map(\.id) == ["f", "e"])
    }

    @Test func anArchivedChatIsNoRow() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let d = chat("d", extra: ["archived": true])
        await copies.write("chat:d", Data("x".utf8))
        let list = SavedChatList(copies: copies)
        await list.opened(d)
        let rows = try #require(await list.load())
        #expect(rows.chats.isEmpty)
    }

    @Test func aSubAgentOfAChildStaysARow() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = chat("root", extra: ["children": [chatObject(id: "child", updatedAt: stamp(Date.now))]])
        let deep = chat("deep", extra: ["parent_chat_id": "child"])
        let second = chat("second", extra: ["parent_chat_id": "root"])
        for id in ["deep", "second"] { await copies.write("chat:\(id)", Data("x".utf8)) }
        let list = SavedChatList(copies: copies)
        await list.savePage([root])
        await list.opened(deep)
        var rows = try #require(await list.load())
        #expect(rows.chats.map(\.id) == ["root", "deep"])
        #expect(rows.chats[1].parentChatID == nil)
        await list.opened(second)
        rows = try #require(await list.load())
        #expect(rows.chats.first { $0.id == "second" }?.parentChatID == "root")
    }

    @Test func pageWaitsAMinute() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Mutex(Date.now)
        let list = SavedChatList(copies: copies, now: { clock.withLock { $0 } })
        let a = chat("a"), b = chat("b")
        await list.savePage([a])
        clock.withLock { $0 += 59 }
        await list.savePage([b])
        let first = try #require(await readChats(copies, "chats"))
        #expect(first.map(\.id) == ["a"])
        clock.withLock { $0 += 1 }
        await list.savePage([b])
        let second = try #require(await readChats(copies, "chats"))
        #expect(second.map(\.id) == ["b"])
    }

    @Test func aFailedWriteDoesNotStartTheMinute() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = SavedChatList(copies: copies)
        let a = chat("a"), b = chat("b")
        let close = copies.close()
        await close.value
        await list.savePage([a])
        copies.open()
        await list.savePage([b])
        let stored = try #require(await readChats(copies, "chats"))
        #expect(stored.map(\.id) == ["b"])
    }

    @Test func aBrokenPageIsDeleted() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        await copies.write("chats", Data("no json".utf8))
        let d = chat("d")
        await copies.write("chat:d", Data("x".utf8))
        let list = SavedChatList(copies: copies)
        await list.opened(d)
        let rows = try #require(await list.load())
        #expect(rows.chats.map(\.id) == ["d"])
        let page = await copies.read("chats")
        #expect(page == nil)
    }

    @Test func twoChatsOpenedAtOnce() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chats = (0..<20).map { chat("c\($0)") }
        for chat in chats { await copies.write("chat:\(chat.id)", Data("x".utf8)) }
        let list = SavedChatList(copies: copies)
        await withTaskGroup(of: Void.self) { group in
            for chat in chats { group.addTask { await list.opened(chat) } }
        }
        let stored = try #require(await readChats(copies, "opened"))
        #expect(stored.count == 20)
        #expect(Set(stored.map(\.id)) == Set(chats.map(\.id)))
    }

    @Test func confirmedAtIsThePages() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let confirmedAt = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 3600).rounded(.down))
        let data = try WireJSON.encoder.encode([chat("a")])
        #expect(await copies.write("chats", data, confirmedAt: confirmedAt))
        let list = SavedChatList(copies: copies)
        let rows = try #require(await list.load())
        #expect(rows.confirmedAt == confirmedAt)
    }
}
