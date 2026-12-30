import CoderModels
import CoderTestSupport
@testable import ConversationFeature
import Foundation
import QueryCache
import Testing

private func chatModel(id: String, model: String, displayName: String, effort: [String: Any]? = nil) -> ChatModel {
    var json: [String: Any] = [
        "id": id, "organization_id": "org", "ai_provider_id": "provider", "model": model,
        "display_name": displayName, "enabled": true, "is_default": false, "context_limit": 200_000,
        "compression_threshold": 70, "created_at": "2026-11-01T00:00:00Z", "updated_at": "2026-11-01T00:00:00Z",
    ]
    if let effort { json["model_config"] = ["reasoning_effort": effort] }
    return try! WireJSON.decoder.decode(ChatModel.self, from: JSONSerialization.data(withJSONObject: json))
}

private let sonnet = chatModel(
    id: "cfg-sonnet", model: "claude-sonnet-4-6", displayName: "Claude Sonnet 4.6",
    effort: ["default": "medium", "max": "high"]
)
private let noEffortModel = chatModel(id: "cfg-plain", model: "gpt-4.1", displayName: "GPT-4.1")

@Suite("resolveSpawnModelDisplay (spawnModelDisplay.ts)")
struct SpawnModelDisplayTests {
    private func resolve(_ models: [ChatModel]?, _ modelID: String?, _ effort: String? = nil) -> SpawnModelDisplay {
        resolveSpawnModelDisplay(models: models, modelID: modelID, reasoningEffort: effort)
    }

    @Test("A spawn names the effective level, not the raw model bounds")
    func selectableLevels() {
        var model = sonnet
        model.reasoningEfforts = ["low", "medium", "xhigh"]
        model.defaultReasoningEffort = "low"
        #expect(resolve([model], model.id, "high").effortLabel == "xhigh")
        #expect(resolve([model], model.id).effortLabel == "low")
        model.reasoningEfforts = ["none", "low"]
        model.defaultReasoningEffort = "none"
        #expect(resolve([model], model.id).effortLabel == nil)
        #expect(resolve([model], model.id, "none").effortLabel == nil)
    }

    @Test("An explicit empty level list or disabled reasoning suppresses stale legacy bounds")
    func disabledReasoning() {
        var model = sonnet
        model.reasoningEfforts = []
        #expect(resolve([model], model.id, "high").effortLabel == nil)
        model.reasoningEfforts = nil
        model.modelConfig = .object([
            "capabilities": .object(["reasoning": .bool(false)]),
            "reasoning_effort": .object(["default": .string("high"), "max": .string("max")]),
        ])
        #expect(resolve([model], model.id, "high").effortLabel == nil)
    }

    @Test("returns nothing without explicit args")
    func nothingWithoutArgs() {
        #expect(resolve([sonnet], nil) == SpawnModelDisplay())
    }

    @Test("resolves model and explicit effort")
    func modelAndExplicitEffort() {
        #expect(resolve([sonnet], "cfg-sonnet", "low") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6", effortLabel: "low"))
    }

    @Test("falls back to the config default effort when not requested")
    func defaultEffort() {
        #expect(resolve([sonnet], "cfg-sonnet") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6", effortLabel: "medium"))
    }

    @Test("clamps a requested effort above the config max")
    func clampsToMax() {
        #expect(resolve([sonnet], "cfg-sonnet", "max") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6", effortLabel: "high"))
    }

    @Test("omits effort for models without effort settings")
    func noEffortSettings() {
        #expect(resolve([noEffortModel], "cfg-plain", "high") == SpawnModelDisplay(modelLabel: "GPT-4.1"))
    }

    @Test("shows nothing when the config is unknown")
    func unknownConfig() {
        #expect(resolve([sonnet], "deleted-config", "xhigh") == SpawnModelDisplay())
    }

    @Test("shows nothing for effort-only spawns")
    func effortOnly() {
        #expect(resolve([sonnet], nil, "high") == SpawnModelDisplay())
    }

    @Test("omits an effective effort of none")
    func noneHidden() {
        #expect(resolve([sonnet], "cfg-sonnet", "none") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6"))
        #expect(resolve([sonnet], nil, "none") == SpawnModelDisplay())
    }

    @Test("ignores values outside the global scale")
    func outsideScale() {
        #expect(resolve([sonnet], "cfg-sonnet", "ultra") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6", effortLabel: "medium"))
        #expect(resolve([sonnet], nil, "ultra") == SpawnModelDisplay())
    }

    @Test("falls back to the model id when display name is blank")
    func blankDisplayName() {
        let blankName = chatModel(id: "cfg-blank", model: "o4-mini", displayName: "  ")
        #expect(resolve([blankName], "cfg-blank") == SpawnModelDisplay(modelLabel: "o4-mini"))
    }

    @Test("returns nothing while models are still loading")
    func stillLoading() {
        #expect(resolve(nil, "cfg-sonnet") == SpawnModelDisplay())
    }

    @Test("drops the effort when the config max is off the scale")
    func unknownMax() {
        let odd = chatModel(id: "cfg-odd", model: "m", displayName: "Odd", effort: ["default": "low", "max": "turbo"])
        #expect(resolve([odd], "cfg-odd", "low") == SpawnModelDisplay(modelLabel: "Odd"))
    }

    @Test("reads a mixed-case, padded requested effort")
    func mixedCaseEffort() {
        #expect(resolve([sonnet], "cfg-sonnet", " LoW ") == SpawnModelDisplay(modelLabel: "Claude Sonnet 4.6", effortLabel: "low"))
    }
}

private let modelA = "5a3c1f9e-0000-4000-8000-0000000000a1"
private let modelB = "5a3c1f9e-0000-4000-8000-0000000000b2"

private func spawnCall(_ id: String, modelID: String, effort: String? = nil) -> String {
    let effortField = effort.map { #","reasoning_effort":"\#($0)""# } ?? ""
    return #"{"type":"tool-call","tool_call_id":"\#(id)","tool_name":"spawn_agent","args":{"prompt":"p","title":"Refactor bot","model_config_id":"\#(modelID)"\#(effortField)}}"#
}

private func messages(_ parts: [String]) throws -> [ChatMessage] {
    let rows = parts.enumerated().map { index, part in
        #"{"id":\#(index + 1),"chat_id":"c","created_at":"2026-11-20T10:00:0\#(index)Z","role":"assistant","content":[\#(part)]}"#
    }
    return try WireJSON.decoder.decode([ChatMessage].self, from: Data(("[" + rows.joined(separator: ",") + "]").utf8))
}

@Suite("Spawn model IDs a transcript looks up")
struct SpawnModelIDTests {
    @Test func collectsFullUUIDsFromSpawnCallsOnly() throws {
        let rows = try messages([
            spawnCall("a", modelID: modelA),
            spawnCall("b", modelID: "5a3c1f9e-0000-4000"),
            spawnCall("c", modelID: "gpt-5"),
            #"{"type":"tool-call","tool_call_id":"d","tool_name":"wait_agent","args":{"chat_id":"x","model_config_id":"\#(modelB)"}}"#,
        ])
        let live = StreamToolCall(id: "e", name: "spawn_agent", args: .object(["model_config_id": .string(modelB)]))
        #expect(spawnModelIDs(messages: rows, streamToolCalls: [live]) == [modelA, modelB])
    }
}

private final class ModelFetches: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var calls: [String] { lock.withLock { recorded } }
    func record(_ call: String) { lock.withLock { recorded.append(call) } }
}

@Suite("Spawn model queries on the open chat (SubagentTool.tsx:170-182)")
@MainActor
struct SpawnModelQueryTests {
    private func conversation(
        organizationID: String,
        rows: [ChatMessage],
        fetches: ModelFetches,
        fail: Bool = false
    ) throws -> (ConversationModel, QueryCache) {
        var chatJSON = try JSONSerialization.jsonObject(with: Fixture.data("chat", "no-children")) as! [String: Any]
        chatJSON["organization_id"] = organizationID
        let chat = try WireJSON.decoder.decode(Chat.self, from: JSONSerialization.data(withJSONObject: chatJSON))
        let page = ChatMessagesResponse(messages: rows.reversed(), queuedMessages: [], hasMore: false)
        let cache = QueryCache()
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } },
                getChatModel: { organization, modelID in
                    fetches.record("\(organization)/\(modelID)")
                    if fail { throw APIErrorStub() }
                    return chatModel(id: modelID, model: "claude-sonnet-4-6", displayName: "Claude Sonnet 4.6", effort: ["default": "medium"])
                }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, cache)
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    private func spawnLabel(_ conversation: ConversationModel, id: String) throws -> String {
        let transcript = try #require(conversation.transcript)
        var context = ToolPresentationContext()
        context.spawnModels = transcript.spawnModels
        let tool = try #require(transcript.parsedMessages.flatMap(\.parsed.tools).first { $0.id == id })
        return try #require(presentTool(tool, context: context)).label
    }

    @Test func fetchesEachModelOnceAndNamesIt() async throws {
        let fetches = ModelFetches()
        let rows = try messages([spawnCall("a", modelID: modelA, effort: "high"), spawnCall("b", modelID: modelA), spawnCall("c", modelID: modelB)])
        let (conversation, cache) = try conversation(organizationID: "org-1", rows: rows, fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.transcript?.spawnModels.count == 2 }
        #expect(try spawnLabel(conversation, id: "a") == "Spawned Refactor bot with Claude Sonnet 4.6, high thinking")
        #expect(try spawnLabel(conversation, id: "b") == "Spawned Refactor bot with Claude Sonnet 4.6, medium thinking")

        // Reconfiguring cells and other cache changes do not refetch.
        for _ in 0..<5 {
            _ = conversation.transcript
            cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in nil }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(fetches.calls.sorted() == ["org-1/\(modelA)", "org-1/\(modelB)"])
    }

    @Test func aMessageReplacedUnderItsIDLooksUpItsNewModel() async throws {
        let fetches = ModelFetches()
        let (conversation, _) = try conversation(organizationID: "org-1", rows: messages([spawnCall("a", modelID: modelA)]), fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.transcript?.spawnModels.count == 1 }
        let replacement = try messages([spawnCall("a", modelID: modelB)])
        conversation.store?.batch { $0.upsertDurableMessages(replacement) }
        try await until { conversation.transcript?.spawnModels[modelB] != nil }
        #expect(fetches.calls == ["org-1/\(modelA)", "org-1/\(modelB)"])
    }

    @Test func aFailedLookupNamesNothingAndIsNotRetried() async throws {
        let fetches = ModelFetches()
        let rows = try messages([spawnCall("a", modelID: modelA, effort: "high")])
        let (conversation, cache) = try conversation(organizationID: "org-1", rows: rows, fetches: fetches, fail: true)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { cache.state(.chatModel(organizationID: "org-1", modelID: modelA)).status == .error }
        for _ in 0..<5 {
            _ = conversation.transcript
            cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in nil }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try spawnLabel(conversation, id: "a") == "Spawned Refactor bot")
        #expect(fetches.calls == ["org-1/\(modelA)"])
    }

    @Test func anEmptyOrganizationFetchesNothing() async throws {
        let fetches = ModelFetches()
        let rows = try messages([spawnCall("a", modelID: modelA)])
        let (conversation, _) = try conversation(organizationID: "", rows: rows, fetches: fetches)
        let run = Task { await conversation.run() }
        defer { run.cancel() }
        try await until { conversation.transcript != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fetches.calls.isEmpty)
        #expect(try spawnLabel(conversation, id: "a") == "Spawned Refactor bot")
    }
}

private struct APIErrorStub: Error {}
