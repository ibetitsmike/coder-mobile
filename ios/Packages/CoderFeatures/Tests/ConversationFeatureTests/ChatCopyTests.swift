import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
struct ChatCopyTests {
    private let chatID = "20000000-0000-4000-8000-000000000244"

    private func fixture() throws -> [String: Any] {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/saved-chat.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func chat() throws -> Chat {
        try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    private func feed(_ frames: [[Any]], to replay: Replay) throws {
        replay.feed(try frames.map { try JSONSerialization.data(withJSONObject: $0) })
    }

    private func expectReopen(_ state: ChatStoreState, _ copy: ChatCopy, _ comment: Comment) throws {
        let data = try #require(copy.encoded())
        let decoded = try #require(ChatCopy.decode(data))
        #expect(decoded == copy, comment)
        var reopened = ChatStoreState()
        reopened.seed(copy.page)
        #expect(reopened.messagesByID == state.messagesByID, comment)
        #expect(reopened.orderedMessageIDs == state.orderedMessageIDs, comment)
        #expect(reopened.queuedMessages == state.queuedMessages, comment)
        #expect(reopened.hasMoreMessages == state.hasMoreMessages, comment)
        #expect(reopened.turnStartID == state.turnStartID, comment)
        #expect(reopened.syncedSnapshotVersion == state.syncedSnapshotVersion, comment)
    }

    private func expectRoundTrip(_ page: ChatMessagesResponse, _ name: String) throws {
        let data = try WireJSON.encoder.encode(page)
        let decoded = try WireJSON.decoder.decode(ChatMessagesResponse.self, from: data)
        #expect(decoded == page, Comment(rawValue: name))
    }

    @Test func updatesMatchTheSharedCases() throws {
        let root = try fixture()
        let chat = try chat()
        let cases = try #require(root["updates"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let comment = Comment(rawValue: item["name"] as? String ?? "")
            let pageObject = try #require(item["page"])
            let page = try decode(ChatMessagesResponse.self, pageObject)
            let replay = Replay(seed: page, chatID: chatID)
            try feed(try #require(item["frames"] as? [[Any]]), to: replay)
            let copy = try #require(ChatCopy(state: replay.store.state, chat: chat, maxBytes: .max))
            let saved = try #require(item["saved"])
            let expected = try decode(ChatMessagesResponse.self, saved)
            #expect(copy.page == expected, comment)
            if let after = item["after_reopen"] as? [[Any]] {
                replay.controller.handleOpen()
                try feed(after, to: replay)
                let reopened = try #require(ChatCopy(state: replay.store.state, chat: chat, maxBytes: .max))
                let savedAfter = try #require(item["saved_after_reopen"])
                let expectedAfter = try decode(ChatMessagesResponse.self, savedAfter)
                #expect(reopened.page == expectedAfter, comment)
            }
        }
    }

    @Test func aSavedChatReopensTheSame() throws {
        let root = try fixture()
        let chat = try chat()
        let cases = try #require(root["updates"] as? [[String: Any]])
        for item in cases {
            let comment = Comment(rawValue: item["name"] as? String ?? "")
            let page = try decode(ChatMessagesResponse.self, try #require(item["page"]))
            let replay = Replay(seed: page, chatID: chatID)
            try feed(try #require(item["frames"] as? [[Any]]), to: replay)
            let copy = try #require(ChatCopy(state: replay.store.state, chat: chat, maxBytes: .max))
            try expectReopen(replay.store.state, copy, comment)
            if let after = item["after_reopen"] as? [[Any]] {
                replay.controller.handleOpen()
                try feed(after, to: replay)
                let reopened = try #require(ChatCopy(state: replay.store.state, chat: chat, maxBytes: .max))
                try expectReopen(replay.store.state, reopened, comment)
            }
        }
    }

    @Test func aDeepToolResultLeavesTheSavedChatReadable() async throws {
        let result = String(repeating: "[", count: 400) + "1" + String(repeating: "]", count: 400)
        let message = #"{"id":2,"chat_id":"\#(chatID)","created_at":"2026-12-01T10:00:00Z","role":"tool","content":[{"type":"tool-result","tool_call_id":"t","tool_name":"search","result":\#(result)}]}"#
        let data = Data(#"{"messages":[\#(message)],"queued_messages":[],"has_more":false,"snapshot_version":3}"#.utf8)
        let (chatID, chat) = (chatID, try chat())
        let card = try await Task.detached {
            let page = try WireJSON.decoder.decode(ChatMessagesResponse.self, from: data)
            let state = await Replay(seed: page, chatID: chatID).store.state
            let data = try #require(ChatCopy(state: state, chat: chat)?.encoded())
            let reopened = try #require(ChatCopy.decode(data))
            guard case .toolResult(let part)? = reopened.page.messages.first?.content?.first else { return nil as ToolPresentation? }
            return presentTool(MergedTool(id: "t", name: "search", args: nil, result: part.result, isError: false, status: .completed))
        }.value
        #expect(card?.body != nil)
    }

    @Test func trimsMatchTheSharedCases() throws {
        let root = try fixture()
        let chat = try chat()
        let cases = try #require(root["trims"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let comment = Comment(rawValue: item["name"] as? String ?? "")
            let page = try decode(ChatMessagesResponse.self, try #require(item["page"]))
            var state = ChatStoreState()
            state.seed(page)
            let copy = ChatCopy(
                state: state,
                chat: chat,
                maxBytes: try #require(item["chat_bytes"] as? Int)
            )
            if let saved = item["saved"] as? [String: Any] {
                let expected = try decode(ChatMessagesResponse.self, saved)
                #expect(copy?.page == expected, comment)
            } else {
                #expect(copy == nil, comment)
            }
        }
    }

    @Test func aJournalEntryCountsWithItsMessage() throws {
        var state = ChatStoreState()
        state.seed(ChatMessagesResponse(
            messages: nestedFetchMessages().reversed(), queuedMessages: [], hasMore: false, snapshotVersion: 1
        ))
        let chat = try chat()
        let call = nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult("sent"))
        func size(_ value: some Encodable) throws -> Int { try WireJSON.encoder.encode(value).count }
        let total = try nestedFetchMessages().reduce(size(call)) { try $0 + size($1) }

        let whole = try #require(ChatCopy(state: state, chat: chat, nestedCalls: [call], maxBytes: total))
        #expect(whole.nestedCalls == [call])
        #expect(whole.page.messages.count == 3)
        // Without the user's message and the bash call its entry leaves too.
        let cut = try #require(ChatCopy(
            state: state, chat: chat, nestedCalls: [call], maxBytes: size(nestedFetchMessages()[2]) + size(nestedFetchMessages()[1])
        ))
        #expect(cut.page.messages.map(\.id) == [3])
        #expect(cut.nestedCalls.isEmpty)
    }

    @Test func anOlderPageMovesTheTurnStart() throws {
        let root = try fixture()
        let chat = try chat()
        let item = try #require((root["updates"] as? [[String: Any]])?.first)
        let pageObject = try #require(item["page"] as? [String: Any])
        let page = try decode(ChatMessagesResponse.self, pageObject)
        let messages = try #require(pageObject["messages"] as? [[String: Any]])
        var olderMessage = try #require(messages.last)
        olderMessage["id"] = 99
        olderMessage["role"] = "user"
        olderMessage["content"] = [["type": "text", "text": "Older"]]
        let olderObject: [String: Any] = [
            "messages": [olderMessage], "queued_messages": [], "has_more": true, "turn_start_id": 90,
        ]
        let older = try decode(ChatMessagesResponse.self, olderObject)

        var state = ChatStoreState()
        state.seed(page)
        let position = state.historyPosition
        let applied = state.applyOlderPage(older, requestedAt: position)
        #expect(applied)
        let copy = try #require(ChatCopy(state: state, chat: chat, maxBytes: .max))
        #expect(copy.page.messages.map(\.id) == [103, 102, 101, 100, 99])
        #expect(copy.page.turnStartID == 90)
        #expect(copy.page.hasMore)

        var resetState = ChatStoreState()
        resetState.seed(page)
        let stalePosition = resetState.historyPosition
        resetState.resetHistory(from: 102, snapshotVersion: 2)
        let resetApplied = resetState.applyOlderPage(older, requestedAt: stalePosition)
        #expect(!resetApplied)
        let resetCopy = try #require(ChatCopy(state: resetState, chat: chat, maxBytes: .max))
        #expect(!resetCopy.page.messages.contains { $0.id == 99 })
        #expect(resetCopy.page.turnStartID == 100)
    }

    @Test func aPendingSendIsNotSaved() throws {
        let root = try fixture()
        let chat = try chat()
        let item = try #require((root["updates"] as? [[String: Any]])?.first)
        let page = try decode(ChatMessagesResponse.self, try #require(item["page"]))
        var state = ChatStoreState()
        state.seed(page)
        let before = try #require(ChatCopy(state: state, chat: chat, maxBytes: .max))
        let content: [ChatMessagePart] = [.text(ChatTextPart(text: "Pending"))]
        _ = state.beginPendingAction(
            .send(chatID: chatID, content: content, modelConfigID: nil, busyBehavior: .steer)
        )
        let after = try #require(ChatCopy(state: state, chat: chat, maxBytes: .max))
        #expect(after == before)
    }

    @Test func everyFixtureMessageSurvivesTheCopy() throws {
        let directory = Fixture.root.appending(path: "chat-messages")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let streamPages = ["turn-text.page.json", "turn-tools.page.json"].map {
            Fixture.root.appending(path: "chat-stream/\($0)")
        }
        #expect(!files.isEmpty)
        for url in files + streamPages {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            let body = (object as? [String: Any])?["body"] ?? object
            let page = try decode(ChatMessagesResponse.self, body)
            try expectRoundTrip(page, url.lastPathComponent)
        }

        let unknownPart: [String: Any] = [
            "type": "new-part",
            "value": [
                "n": Int64(9_007_199_254_740_993),
                "list": [1.5, NSNull(), true] as [Any],
            ],
        ]
        let toolCall: [String: Any] = [
            "type": "tool-call", "tool_call_id": "call", "tool_name": "execute",
            "args": ["id": Int64.max],
        ]
        let message: [String: Any] = [
            "id": 999, "chat_id": chatID, "role": "new-role",
            "content": [unknownPart, toolCall], "created_at": "2026-12-26T10:00:00Z",
        ]
        let pageObject: [String: Any] = [
            "messages": [message], "queued_messages": [], "has_more": false, "snapshot_version": 1,
        ]
        try expectRoundTrip(try decode(ChatMessagesResponse.self, pageObject), "unknown message parts")
    }

    @Test func aCopyWithoutAVersionIsNone() throws {
        let root = try fixture()
        let chat = try chat()
        let item = try #require((root["updates"] as? [[String: Any]])?.first)
        let page = try decode(ChatMessagesResponse.self, try #require(item["page"]))
        var state = ChatStoreState()
        state.seed(page)
        let copy = try #require(ChatCopy(state: state, chat: chat, maxBytes: .max))
        let data = try #require(copy.encoded())
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["snapshot_version"] = 0
        let zeroVersion = try JSONSerialization.data(withJSONObject: object)
        #expect(ChatCopy.decode(zeroVersion) == nil)
        object["snapshot_version"] = 1
        object.removeValue(forKey: "chat")
        let withoutChat = try JSONSerialization.data(withJSONObject: object)
        #expect(ChatCopy.decode(withoutChat) == nil)
        #expect(ChatCopy.decode(Data("x".utf8)) == nil)
    }
}
