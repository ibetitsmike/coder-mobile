import CoderAPI
import CoderAuth
import CoderModels
import CoderRealtime
import Foundation
import Synchronization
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

private final class NestedFetchCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

@MainActor
private func makeSharedModel(
    chat: Chat, page: ChatMessagesResponse, copies: SavedCopies, registry: ChatStoreRegistry
) -> ConversationModel {
    ConversationModel(
        chatID: chat.id,
        service: ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(writeFrame([writeStatus(chat.id, .waiting)]))
                    continuation.finish()
                }
            }
        ),
        cache: QueryCache(), registry: registry, copies: { copies }
    )
}

@MainActor
@Suite struct SavedChatWriteTests {
    private let open = SavedChatOpenTests()

    @MainActor private final class CopiesBox {
        var value: SavedCopies?
    }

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

    @Test func aQuestionSentThroughBashIsThereWithoutAConnection() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = ChatMessagesResponse(
            messages: nestedFetchMessages().reversed(), queuedMessages: [], hasMore: false, snapshotVersion: 7
        )
        let offline = URLError(.notConnectedToInternet)
        let fetches = NestedFetchCount()
        func visit(online: Bool) -> ConversationModel {
            open.makeModel(
                chat: chat, copies: copies, script: SavedChatScript(),
                getChat: { _ in if online { chat } else { throw offline } },
                fetchMessages: { _, _, _, _ in if online { page } else { throw offline } },
                events: { _ in online ? [.open] : [writeDisconnected()] },
                fetchNestedCalls: { _ in
                    fetches.add()
                    guard online else { throw offline }
                    return ChatNestedCallSnapshot(calls: [nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult("sent"))])
                }
            )
        }
        func question(_ model: ConversationModel) -> String? {
            guard case .question(let form) = model.transcript?.pendingQuestion?.interaction else { return nil }
            return form.questions.first?.question
        }
        let first = visit(online: true)
        let run = Task { await first.run() }
        try await open.until { question(first) == "Which database?" }
        run.cancel()
        await run.value
        _ = try #require(await waitForSaved(copies, chatID: chat.id, matching: { copy, _ in copy.nestedCalls.count == 1 }))

        let second = visit(online: false)
        let secondRun = Task { await second.run() }
        defer { secondRun.cancel() }
        try await open.until { question(second) == "Which database?" }
        #expect(second.store?.savedAt != nil)
        #expect(fetches.value == 1)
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
        let late = model.saveCopy()
        await late?.value
        #expect(late == nil)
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

    @Test func aLossNoticedAfterSleepKeepsTheLeavingTime() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let leaving = Date.now.addingTimeInterval(-5 * 60 * 60)
        let clock = Mutex(leaving)
        let registry = ChatStoreRegistry()
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in stream }
            ),
            cache: QueryCache(), registry: registry, copies: { copies },
            clock: { clock.withLock { $0 } }
        )
        var connected = false
        model.onStreamConnection = { connected = $0 }
        let run = Task { await model.run() }
        defer { run.cancel() }
        continuation.yield(.open)
        try await open.until {
            connected && model.store?.state.orderedMessageIDs == open.ids(page)
        }
        registry.setInFront(false)
        let returned = leaving.addingTimeInterval(4 * 60 * 60)
        clock.withLock { $0 = returned }
        registry.setInFront(true)
        continuation.yield(writeDisconnected())
        try await open.until { !connected }
        let shown = try #require(model.shownConfirmedAt)
        #expect(abs(shown.timeIntervalSince(leaving)) < 1)
        #expect(Date.now.timeIntervalSince(shown) >= 0)
        #expect(Date.now.timeIntervalSince(shown) < 30 * 24 * 60 * 60)
        run.cancel()
        await run.value
        for write in registry.saveCopies() { await write.value }
        let saved = try #require(await saved(copies, chatID: chat.id))
        #expect(abs(saved.confirmedAt.timeIntervalSince(leaving)) < 1)
        #expect(Date.now.timeIntervalSince(saved.confirmedAt) >= 0)
        #expect(Date.now.timeIntervalSince(saved.confirmedAt) < 30 * 24 * 60 * 60)
    }

    @Test func theServerHeardAfterTheReturnCounts() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let leaving = Date.now.addingTimeInterval(-5 * 60 * 60)
        let clock = Mutex(leaving)
        let registry = ChatStoreRegistry()
        let (stream, continuation) = AsyncStream<RealtimeEvent>.makeStream()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in stream }
            ),
            cache: QueryCache(), registry: registry, copies: { copies },
            clock: { clock.withLock { $0 } }
        )
        var connected = false
        model.onStreamConnection = { connected = $0 }
        let run = Task { await model.run() }
        defer { run.cancel() }
        continuation.yield(.open)
        try await open.until {
            connected && model.store?.state.orderedMessageIDs == open.ids(page)
        }
        registry.setInFront(false)
        let returned = leaving.addingTimeInterval(4 * 60 * 60)
        clock.withLock { $0 = returned }
        registry.setInFront(true)
        continuation.yield(writeFrame([writeStatus(chat.id, .running)]))
        continuation.yield(writeDisconnected())
        try await open.until { !connected }
        let shown = try #require(model.shownConfirmedAt)
        #expect(abs(shown.timeIntervalSince(returned)) < 1)
        #expect(Date.now.timeIntervalSince(shown) >= 0)
        #expect(Date.now.timeIntervalSince(shown) < 30 * 24 * 60 * 60)
        run.cancel()
        await run.value
        for write in registry.saveCopies() { await write.value }
        let saved = try #require(await saved(copies, chatID: chat.id))
        #expect(abs(saved.confirmedAt.timeIntervalSince(returned)) < 1)
        #expect(Date.now.timeIntervalSince(saved.confirmedAt) >= 0)
        #expect(Date.now.timeIntervalSince(saved.confirmedAt) < 30 * 24 * 60 * 60)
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
        let late = model.saveCopy()
        await late?.value
        #expect(late == nil)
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
        let late = model.saveCopy()
        await late?.value
        #expect(late == nil)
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

    @Test func saveCopiesWritesEveryOpenChat() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstChat = try open.chat()
        var secondChat = firstChat
        secondChat.id = "second"
        let firstPage = open.makePage(chatID: firstChat.id, messageIDs: [10, 11], version: 4)
        let secondPage = open.makePage(chatID: secondChat.id, messageIDs: [20, 21], version: 5)
        let registry = ChatStoreRegistry()
        let first = makeSharedModel(chat: firstChat, page: firstPage, copies: copies, registry: registry)
        let second = makeSharedModel(chat: secondChat, page: secondPage, copies: copies, registry: registry)
        let firstRun = Task { await first.run() }
        let secondRun = Task { await second.run() }
        defer {
            firstRun.cancel()
            secondRun.cancel()
        }
        try await open.until {
            first.store?.state.orderedMessageIDs == open.ids(firstPage)
                && second.store?.state.orderedMessageIDs == open.ids(secondPage)
        }
        _ = try #require(await waitForSaved(copies, chatID: firstChat.id))
        _ = try #require(await waitForSaved(copies, chatID: secondChat.id))
        let writes = registry.saveCopies()
        #expect(writes.count == 2)
        for write in writes { await write.value }
        #expect(await saved(copies, chatID: firstChat.id) != nil)
        #expect(await saved(copies, chatID: secondChat.id) != nil)
        firstRun.cancel()
        secondRun.cancel()
        await firstRun.value
        await secondRun.value
        for write in registry.saveCopies() { await write.value }
        #expect(registry.saveCopies().isEmpty)
    }

    @Test func leavingAChatAndTheAppAtOnceSavesIt() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: Array(1...4000), version: 4)
        let registry = ChatStoreRegistry()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: registry, copies: { copies }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.chat != nil && model.store?.state.orderedMessageIDs == open.ids(page) }
        #expect(await copies.read("chat:\(chat.id)") == nil)
        run.cancel()
        await run.value
        let writes = registry.saveCopies()
        for write in writes { await write.value }
        let saved = try #require(await saved(copies, chatID: chat.id))
        #expect(saved.copy.page.messages.map(\.id).contains(4000))
        #expect(registry.saveCopies().isEmpty)
    }

    @Test func aSavedCopyIsAnnounced() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let registry = ChatStoreRegistry()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: registry, copies: { copies }
        )
        let announced = Mutex<String?>(nil)
        model.onCopySaved = { chat in announced.withLock { $0 = chat.id } }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.chat != nil && model.store?.state.orderedMessageIDs == open.ids(page) }
        run.cancel()
        await run.value
        for write in registry.saveCopies() { await write.value }
        #expect(announced.withLock { $0 } == chat.id)
    }

    @Test func aFailedWriteIsNotAnnounced() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let registry = ChatStoreRegistry()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: registry, copies: { copies }
        )
        let announced = Mutex<String?>(nil)
        model.onCopySaved = { chat in announced.withLock { $0 = chat.id } }
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.chat != nil && model.store?.state.orderedMessageIDs == open.ids(page) }
        let close = copies.close()
        await close.value
        run.cancel()
        await run.value
        for write in registry.saveCopies() { await write.value }
        #expect(announced.withLock { $0 } == nil)
    }

    @Test func aChatOpenedWithTheSettingOffIsSavedAfterItIsTurnedOn() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [10, 11], version: 4)
        let currentCopies = CopiesBox()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: ChatStoreRegistry(), copies: { currentCopies.value }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.chat != nil && model.store?.state.orderedMessageIDs == open.ids(page) }
        #expect(model.saveCopy() == nil)
        #expect(await copies.read("chat:\(chat.id)") == nil)
        currentCopies.value = copies
        await model.saveCopy()?.value
        let saved = try #require(await saved(copies, chatID: chat.id))
        #expect(saved.copy.page.messages.map(\.id).sorted() == open.ids(page))
        currentCopies.value = nil
        #expect(model.saveCopy() == nil)
    }

    @Test func tryAgainReadsARefusedRecordAgain() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = try open.savedPage()
        try await open.writeCopy(copies, chat: chat, page: page)
        let refusal = APIError.http(
            status: 403, response: APIErrorResponse(message: "Chat refused."), body: nil
        )
        let script = SavedChatScript()
        let refuse = SavedChatGate()
        defer { refuse.release() }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { call in
                if call == 0 {
                    await refuse.wait()
                    throw refusal
                }
                return chat
            },
            fetchMessages: { _, _, _, _ in throw URLError(.notConnectedToInternet) },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until { model.store?.savedAt == savedChatDate }
        refuse.release()
        try await open.until { model.pageState == .failed(message: "Chat refused.", detail: nil) }
        let calls = script.chatCallCount
        await model.retry()
        #expect(model.pageState == .loaded)
        #expect(script.chatCallCount == calls + 1)
    }

    @Test func aRefusalWinsOverTheWriteOfAnEarlierVisit() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: Array(1...400), version: 4)
        let registry = ChatStoreRegistry()
        let first = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: registry, copies: { copies }
        )
        let firstRun = Task { await first.run() }
        defer { firstRun.cancel() }
        try await open.until { first.chat != nil && first.store?.state.orderedMessageIDs == open.ids(page) }
        let refusal = APIError.http(
            status: 404, response: APIErrorResponse(message: "Chat refused."), body: nil
        )
        let second = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { throw refusal },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: QueryCache(), registry: registry, copies: { copies }
        )
        let late = first.saveCopy()
        #expect(late != nil)
        let secondRun = Task { await second.run() }
        defer { secondRun.cancel() }
        try await open.until { registry.isRefused(chat.id) }
        firstRun.cancel()
        secondRun.cancel()
        await late?.value
        await firstRun.value
        await secondRun.value
        #expect(await waitForMissing(copies, chatID: chat.id))
        #expect(first.saveCopy() == nil)
    }

    @Test(arguments: [403, 404])
    func aRefusalOfOlderMessagesDeletesTheCopy(status: Int) async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [6], version: 7, hasMore: true)
        let refusal = APIError.http(
            status: status, response: APIErrorResponse(message: "Chat refused."), body: nil
        )
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, beforeID, _, _ in
                if beforeID != nil { throw refusal }
                return page
            },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.chat != nil && model.store?.state.orderedMessageIDs == [6]
        }
        await model.saveCopy()?.value
        _ = try #require(await waitForSaved(copies, chatID: chat.id))
        await model.fetchOlderMessages()
        #expect(await waitForMissing(copies, chatID: chat.id))
        #expect(model.saveCopy() == nil)
        #expect(model.store?.state.orderedMessageIDs == [6])
        run.cancel()
        await run.value
    }

    @Test func aRefusalWhileATurnIsFilledSavesNothing() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(
            chatID: chat.id, messageIDs: [6], version: 7, turnStartID: 5, hasMore: true
        )
        let refusal = APIError.http(
            status: 404, response: APIErrorResponse(message: "Chat refused."), body: nil
        )
        let script = SavedChatScript()
        let gate = SavedChatGate()
        defer { gate.release() }
        let cache = QueryCache()
        cache.setData(QueryKey.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in
                await gate.wait()
                return chat
            },
            fetchMessages: { _, beforeID, _, _ in
                if beforeID == 6 { throw refusal }
                return page
            },
            events: { _ in [] },
            cache: cache
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.pageState == .loaded && model.store?.state.orderedMessageIDs == [6]
        }
        #expect(model.saveCopy() == nil)
        run.cancel()
        await run.value
        #expect(await copies.read("chat:\(chat.id)") == nil)
    }

    @Test func aURLErrorForOlderMessagesKeepsTheCopy() async throws {
        let (copies, folder) = try open.makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = try open.chat()
        let page = open.makePage(chatID: chat.id, messageIDs: [6], version: 7, hasMore: true)
        let offline = URLError(.notConnectedToInternet)
        let script = SavedChatScript()
        let model = open.makeModel(
            chat: chat, copies: copies, script: script,
            getChat: { _ in chat },
            fetchMessages: { _, beforeID, _, _ in
                if beforeID != nil { throw offline }
                return page
            },
            events: { _ in [] }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await open.until {
            model.chat != nil && model.store?.state.orderedMessageIDs == [6]
        }
        await model.saveCopy()?.value
        _ = try #require(await waitForSaved(copies, chatID: chat.id))
        await model.fetchOlderMessages()
        #expect(await saved(copies, chatID: chat.id) != nil)
        run.cancel()
        await run.value
    }
}
