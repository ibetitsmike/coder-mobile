import CoderAPI
import CoderAuth
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private func writeStatus(_ chatID: String, _ status: ChatStatus) -> ChatStreamEvent {
    ChatStreamEvent(type: .status, chatID: chatID, status: ChatStreamStatus(status: status))
}

private func writeMessage(_ chatID: String, _ message: ChatMessage, version: Int64) -> ChatStreamEvent {
    ChatStreamEvent(type: .message, chatID: chatID, message: message, snapshotVersion: version)
}

private func writeFrame(_ events: [ChatStreamEvent]) -> RealtimeEvent {
    .frame(.binary(try! WireJSON.encoder.encode(events)))
}

private func writeDisconnected() -> RealtimeEvent {
    .disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: .now))
}

@MainActor
@Suite struct SavedChatWriteTests {
    private let open = SavedChatOpenTests()

    private func saved(_ copies: SavedCopies, chatID: String) async -> (copy: ChatCopy, confirmedAt: Date)? {
        guard let saved = await copies.read("chat:\(chatID)") else { return nil }
        guard let copy = ChatCopy.decode(saved.data) else { return nil }
        return (copy, saved.confirmedAt)
    }

    private func waitForSaved(
        _ copies: SavedCopies, chatID: String,
        matching predicate: @escaping (ChatCopy, Date) -> Bool = { _, _ in true }
    ) async -> (copy: ChatCopy, confirmedAt: Date)? {
        for _ in 0..<400 {
            if let saved = await saved(copies, chatID: chatID), predicate(saved.copy, saved.confirmedAt) {
                return saved
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    private func waitForMissing(_ copies: SavedCopies, chatID: String) async -> Bool {
        for _ in 0..<400 {
            if await copies.read("chat:\(chatID)") == nil { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test func aNewChatIsSavedOnceTheServerHasConfirmedIt() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in page },
            events: { _ in [.open, writeFrame([writeStatus(chat.id, .waiting)])] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.store?.state.orderedMessageIDs == open.ids(page) }
        let saved = try #require(await waitForSaved(copies, chatID: chat.id))
        #expect(saved.copy.page.messages.map(\.id).sorted() == open.ids(page))
        #expect(saved.copy.chat.status == .waiting)
        #expect(!run.isCancelled)
    }

    @Test func aFinishedTurnIsSaved() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        let assistant = ChatMessage(
            id: 12, chatID: chat.id, createdAt: Timestamp(date: Date(timeIntervalSince1970: 2)), role: .assistant
        )
        var serverPage = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 9)
        serverPage.messages.append(assistant)
        let finalPage = serverPage
        let script = SavedChatScript()
        let reload = SavedChatGate()
        defer { reload.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { call, _, _, _ in
                if call == 1 { await reload.wait() }
                return call == 0 ? page : finalPage
            },
            events: { attempt in
                if attempt == 0 {
                    return [
                        .open,
                        writeFrame([writeStatus(chat.id, .running)]),
                        writeFrame([writeMessage(chat.id, assistant, version: 9)]),
                        .closed(SocketClosed(httpStatus: 400)),
                    ]
                }
                return [.open, writeFrame([writeStatus(chat.id, .waiting)])]
            }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            script.messageCallCount == 2 && model.store?.state.messagesByID[12] != nil
        }
        let before = try #require(await waitForSaved(copies, chatID: chat.id))
        #expect(!before.copy.page.messages.contains { $0.id == 12 })
        reload.release()
        let after = try #require(await waitForSaved(copies, chatID: chat.id, matching: { copy, _ in
            copy.page.messages.contains { $0.id == 12 } && copy.chat.status == .waiting
        }))
        #expect(after.copy.page.snapshotVersion == 9)
        #expect(after.copy.chat.status == .waiting)
        #expect(after.copy.page.messages.first(where: { $0.id == 12 })?.role == .assistant)
    }

    @Test func leavingSavesTheChat() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 7)
        let assistant = ChatMessage(
            id: 12, chatID: chat.id, createdAt: Timestamp(date: Date(timeIntervalSince1970: 2)), role: .assistant
        )
        let script = SavedChatScript()
        let reload = SavedChatGate()
        defer { reload.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { call, _, _, _ in
                if call == 1 { await reload.wait() }
                return page
            },
            events: { _ in
                [
                    .open,
                    writeFrame([writeStatus(chat.id, .running)]),
                    writeFrame([writeMessage(chat.id, assistant, version: 9)]),
                    .closed(SocketClosed(httpStatus: 400)),
                ]
            }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            script.messageCallCount == 2 && model.store?.state.messagesByID[12] != nil
        }
        run.cancel()
        reload.release()
        await run.value
        let saved = try #require(await waitForSaved(copies, chatID: chat.id, matching: { copy, _ in
            copy.page.messages.contains { $0.id == 12 } && copy.chat.status == .running
        }))
        #expect(saved.copy.page.messages.contains { $0.id == 12 })
        #expect(saved.copy.chat.status == .running)
    }

    @Test func leavingWhileTheSocketOpensSavesTheChat() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let script = SavedChatScript()
        let never = SavedChatGate()
        defer { never.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in page },
            events: { _ in
                await never.wait()
                return []
            }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.store?.state.orderedMessageIDs == open.ids(page) && script.snapshotVersions == [4]
        }
        run.cancel()
        never.release()
        await run.value
        let saved = try #require(await waitForSaved(copies, chatID: chat.id))
        #expect(saved.copy.page.messages.map(\.id).sorted() == open.ids(page))
    }

    @Test func aChatThatWasNotConfirmedIsNotWritten() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page)
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in throw URLError(.notConnectedToInternet) },
            events: { _ in [writeDisconnected()] }
        )
        var disconnected = false
        model.onStreamConnection = { connected in
            if !connected { disconnected = true }
        }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { disconnected && model.store?.savedAt == savedChatDate }
        run.cancel()
        await run.value
        let saved = try #require(await saved(copies, chatID: chat.id))
        #expect(saved.confirmedAt == savedChatDate)
    }

    @Test func aLostConnectionKeepsItsTime() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in page },
            events: { _ in
                [.open, writeFrame([writeStatus(chat.id, .running)]), writeDisconnected()]
            }
        )
        var disconnected = false
        model.onStreamConnection = { connected in
            if !connected { disconnected = true }
        }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { disconnected && model.store != nil && script.snapshotVersions == [4] }
        try await Task.sleep(for: .milliseconds(1100))
        run.cancel()
        await run.value
        let saved = try #require(await waitForSaved(copies, chatID: chat.id, matching: { _, confirmedAt in
            Date.now.timeIntervalSince(confirmedAt) >= 1
        }))
        #expect(Date.now.timeIntervalSince(saved.confirmedAt) >= 1)
    }

    @Test func aCopyOfAnotherBuildIsNotWrittenBeforeTheReload() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page, build: "0")
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, _, _, _ in throw URLError(.notConnectedToInternet) },
            events: { _ in [.open] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.isStreamStopped }
        run.cancel()
        await run.value
        #expect((await copies.read("chat:\(chat.id)"))?.build == "0")
    }

    @Test(arguments: [403, 404])
    func aRefusedChatLosesItsCopy(status: Int) async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page)
        let refusal = APIError.http(
            status: status, response: APIErrorResponse(message: "Chat refused."), body: nil
        )
        let script = SavedChatScript()
        let refuse = SavedChatGate()
        defer { refuse.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in
                await refuse.wait()
                throw refusal
            },
            fetchMessages: { _, _, _, _ in throw URLError(.notConnectedToInternet) },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.store?.savedAt == savedChatDate }
        refuse.release()
        try await open.until { model.pageState != .loaded }
        #expect(await waitForMissing(copies, chatID: chat.id))
        run.cancel()
        await run.value
        #expect(await copies.read("chat:\(chat.id)") == nil)
    }

    @Test func aServerErrorKeepsTheCopy() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page)
        let failure = APIError.http(status: 500, response: APIErrorResponse(message: "Server error."), body: nil)
        let script = SavedChatScript()
        let fail = SavedChatGate()
        defer { fail.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in
                await fail.wait()
                throw failure
            },
            fetchMessages: { _, _, _, _ in throw URLError(.notConnectedToInternet) },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.store?.savedAt == savedChatDate }
        fail.release()
        try await open.until { model.chatQueryState.status == .error && model.pageState == .loaded }
        #expect(model.chat != nil)
        #expect(await saved(copies, chatID: chat.id) != nil)
        run.cancel()
        await run.value
        #expect(await saved(copies, chatID: chat.id) != nil)
    }

    @Test func aRecordThatFailedBeforeTheCopyOpenedIsReadAgain() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page)
        await copies.close().value
        let script = SavedChatScript()
        let offline = URLError(.notConnectedToInternet)
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { call in
                if call == 0 { throw offline }
                return chat
            },
            fetchMessages: { _, _, _, _ in throw offline },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.chatQueryState.status == .error && model.store == nil }
        copies.open()
        try await open.until {
            script.chatCallCount >= 2 && model.chatQueryState.status == .success
                && model.chatQueryState.fetchStatus == .idle
        }
        run.cancel()
        await run.value
        #expect(model.chatQueryState.status == .success)
    }
}
