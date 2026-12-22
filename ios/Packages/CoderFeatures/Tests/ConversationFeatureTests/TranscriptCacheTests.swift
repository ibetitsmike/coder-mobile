import CoderModels
import CoderTestSupport
@testable import ConversationFeature
import Foundation
import QueryCache
import Testing

/// `ConversationModel.transcript` derives once per change of its inputs.
/// Each test changes one input and reads the transcript twice, as a view
/// body does, so a hit or a missed input shows in the derivation count.
@Suite("Transcript derivation cache")
@MainActor
struct TranscriptCacheTests {
    private let fx = WorkingFixture()
    private let spawnModelID = "5a3c1f9e-0000-4000-8000-0000000000a1"

    private func loaded() async throws -> (ConversationModel, QueryCache, Task<Void, Never>) {
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let spawn = fx.call(
            "s", fx.at(3), name: "spawn_agent",
            args: ["prompt": "p", "title": "Refactor bot", "model_config_id": spawnModelID]
        )
        let messages = [fx.user("Report")] + fx.step("a", 1, 2)
            + [fx.message(.assistant, [spawn], fx.at(3)), fx.message(.assistant, [fx.text("Done.")], fx.at(5))]
        let page = ChatMessagesResponse(messages: messages.reversed(), queuedMessages: [], hasMore: false)
        let cache = QueryCache()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        let run = Task { await model.run() }
        for _ in 0..<400 where model.transcript == nil || model.chat == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(model.transcript != nil && model.chat != nil)
        return (model, cache, run)
    }

    /// Runs `change`, reads the transcript twice, and returns how many
    /// derivations that took.
    private func derivations(_ model: ConversationModel, after change: () -> Void) -> Int {
        _ = model.transcript
        let before = model.transcriptDerivations
        change()
        _ = model.transcript
        _ = model.transcript
        return model.transcriptDerivations - before
    }

    private func preferences(collapsesSteps: Bool?) -> UserPreferenceSettings {
        UserPreferenceSettings(
            thinkingDisplayMode: .auto, shellToolDisplayMode: .alwaysCollapsed, codeDiffDisplayMode: .auto,
            collapseAssistantSteps: collapsesSteps, agentChatSendShortcut: .enter
        )
    }

    private func collapseSteps(_ model: ConversationModel, _ cache: QueryCache) throws -> TranscriptBlock {
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences(collapsesSteps: true) }
        return try #require(firstBlock(model))
    }

    private func firstBlock(_ model: ConversationModel) -> TranscriptBlock? {
        model.transcript?.items.lazy.compactMap { item -> TranscriptBlock? in
            if case .block(let block) = item { block } else { nil }
        }.first
    }

    @Test func unchangedInputsReuseTheTranscript() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        #expect(derivations(model) {} == 0)
        // A model query no spawn row names is not an input.
        let organizationID = try #require(model.chat?.organizationID)
        #expect(derivations(model) {
            cache.setData(.chatModel(organizationID: organizationID, modelID: "5a3c1f9e-0000-4000-8000-0000000000ff"), as: ChatModel.self) { _ in
                chatModel(id: "other")
            }
        } == 0)
        // Equal values are a hit.
        let chat = model.chat
        #expect(derivations(model) { cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { _ in chat } } == 0)
    }

    @Test func aStoreBatchRederives() async throws {
        let (model, _, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        #expect(derivations(model) { store.batch { $0.subagentStatusOverrides["child"] = .running } } == 1)
        #expect(model.transcript?.subagentStatusOverrides["child"] == .running)
    }

    @Test func theCachedErrorReasonRederives() async throws {
        let (model, _, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        #expect(derivations(model) { store.cachedErrorReason = ChatDetailError(message: "Provider failed") } == 1)
    }

    @Test func theChatRecordRederives() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        #expect(derivations(model) {
            cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { chat in
                var chat = chat
                chat?.status = .running
                return chat
            }
        } == 1)
        #expect(model.transcript?.chatStatus == .running)
    }

    @Test func displayPreferencesRederive() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        #expect(firstBlock(model) == nil)
        #expect(derivations(model) {
            cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences(collapsesSteps: true) }
        } == 1)
        #expect(firstBlock(model) != nil)
    }

    @Test func aServerWithoutTheSettingCollapsesSteps() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences(collapsesSteps: nil) }
        #expect(firstBlock(model) != nil)
    }

    @Test func aSpawnModelRederives() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        let organizationID = try #require(model.chat?.organizationID)
        try #require(!organizationID.isEmpty)
        #expect(model.transcript?.spawnModels.isEmpty == true)
        #expect(derivations(model) {
            cache.setData(.chatModel(organizationID: organizationID, modelID: spawnModelID), as: ChatModel.self) { _ in
                chatModel(id: spawnModelID)
            }
        } == 1)
        #expect(model.transcript?.spawnModels[spawnModelID] != nil)
    }

    @Test func keepingABlockRederives() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        var block = try collapseSteps(model, cache)
        // No expansion keys, so only the kept keys change.
        block.expansionKeys = []
        #expect(derivations(model) { model.setBlockExpanded(block, true) } == 1)
        #expect(derivations(model) { model.setBlockExpanded(block, true) } == 0)
    }

    @Test func expandingABlockRederives() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        let block = try collapseSteps(model, cache)
        #expect(!block.isExpanded)
        #expect(derivations(model) { model.setBlockExpanded(block, true) } == 1)
        #expect(firstBlock(model)?.isExpanded == true)
        #expect(derivations(model) { model.setBlockExpanded(block, true) } == 0)
        #expect(derivations(model) { model.setBlockExpanded(block, false) } == 1)
        #expect(firstBlock(model)?.isExpanded == false)
    }

    // MARK: Durable parse

    /// Runs `change`, reads the transcript, and returns how many times the
    /// durable messages were parsed again.
    private func durableBuilds(_ model: ConversationModel, after change: () -> Void) -> Int {
        _ = model.transcript
        let before = model.durableParseBuilds
        change()
        _ = model.transcript
        return model.durableParseBuilds - before
    }

    /// The cached parse must give the transcript a fresh one would.
    private func expectMatchesFreshDerivation(_ model: ConversationModel) throws {
        let store = try #require(model.store)
        let cached = try #require(model.transcript)
        let fresh = ConversationTranscript(state: store.state, view: store.view, chat: model.chat, cachedErrorReason: store.cachedErrorReason)
        #expect(cached.parsedMessages == fresh.parsedMessages)
        #expect(cached.rows == fresh.rows)
        #expect(cached.liveStream == fresh.liveStream)
        #expect(cached.streamTools == fresh.streamTools)
        #expect(cached.acpSessions == fresh.acpSessions)
        #expect(cached.askUserQuestions == fresh.askUserQuestions)
        #expect(cached.subagentTitles == fresh.subagentTitles)
        #expect(cached.evictedFileIDs == fresh.evictedFileIDs)
        #expect(cached.chatImages == fresh.chatImages)
    }

    @Test func aStreamingFlushReusesTheDurableParse() async throws {
        let (model, _, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        store.batch { $0.applyServerChatStatus(.running) }
        #expect(durableBuilds(model) { store.batch { $0.applyMessageParts([fx.text("Streaming")]) } } == 0)
        #expect(durableBuilds(model) { store.batch { $0.applyMessageParts([fx.text(" more")]) } } == 0)
        #expect(model.transcript?.liveStream?.responseText == "Streaming more")
        try expectMatchesFreshDerivation(model)
    }

    @Test func aDurableMessageReparses() async throws {
        let (model, _, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        let message = fx.message(.assistant, [fx.text("Later")], fx.at(9))
        #expect(durableBuilds(model) { store.batch { $0.upsertDurableMessages([message]) } } == 1)
        #expect(model.transcript?.parsedMessages.last?.message.id == message.id)
        try expectMatchesFreshDerivation(model)
    }

    @Test func theChatStatusReparses() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        // The record's status counts while the stream has sent none.
        #expect(durableBuilds(model) {
            cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { chat in
                var chat = chat
                chat?.status = .running
                return chat
            }
        } == 1)
        #expect(durableBuilds(model) { store.batch { $0.applyServerChatStatus(.waiting) } } == 1)
        try expectMatchesFreshDerivation(model)
    }

    @Test func aLiveResultForADurableCallReparses() async throws {
        let (model, _, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        store.batch { $0.applyServerChatStatus(.running) }
        let result = ChatMessagePart.toolResult(ChatToolResultPart(
            toolCallID: "s", toolName: "spawn_agent", result: .object(["chat_id": .string("child")])
        ))
        #expect(durableBuilds(model) { store.batch { $0.applyMessageParts([result]) } } == 1)
        try expectMatchesFreshDerivation(model)
    }

    @Test func theChatFilesReparse() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        let file = try WireJSON.decoder.decode(ChatFileMetadata.self, from: Data(#"""
        {"id": "report-file", "owner_id": "o", "organization_id": "org", "name": "report.csv",
         "mime_type": "text/csv", "size_bytes": 3, "created_at": "2026-11-01T00:00:00Z"}
        """#.utf8))
        #expect(durableBuilds(model) {
            cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { chat in
                var chat = chat
                chat?.files = [file]
                return chat
            }
        } == 1)
        try expectMatchesFreshDerivation(model)
    }

    @Test func inputsOutsideTheKeyKeepTheDurableParse() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        let store = try #require(model.store)
        #expect(durableBuilds(model) { store.batch { $0.subagentStatusOverrides["child"] = .running } } == 0)
        #expect(durableBuilds(model) { store.cachedErrorReason = ChatDetailError(message: "Provider failed") } == 0)
        #expect(durableBuilds(model) {
            cache.setData(.chatEntity(chatID: model.chatID), as: Chat.self) { chat in
                var chat = chat
                chat?.title = "Renamed"
                return chat
            }
        } == 0)
        #expect(durableBuilds(model) {
            cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences(collapsesSteps: true) }
        } == 0)
        try expectMatchesFreshDerivation(model)
    }

    #if DEBUG
    @Test func theHarnessFlagRederives() async throws {
        let (model, cache, run) = try await loaded()
        defer { run.cancel() }
        _ = try collapseSteps(model, cache)
        #expect(derivations(model) { model.harnessExpandsBlocks = true } == 1)
        #expect(firstBlock(model)?.isExpanded == true)
    }
    #endif
}

private func chatModel(id: String) -> ChatModel {
    let json: [String: Any] = [
        "id": id, "organization_id": "org", "ai_provider_id": "provider", "model": "claude-sonnet-4-6",
        "display_name": "Claude Sonnet 4.6", "enabled": true, "is_default": false, "context_limit": 200_000,
        "compression_threshold": 70, "created_at": "2026-11-01T00:00:00Z", "updated_at": "2026-11-01T00:00:00Z",
    ]
    // swiftlint:disable:next force_try
    return try! WireJSON.decoder.decode(ChatModel.self, from: JSONSerialization.data(withJSONObject: json))
}
