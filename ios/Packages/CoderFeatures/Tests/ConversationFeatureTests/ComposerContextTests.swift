import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Pinned context in the context popover (docs/07 section 3.11)")
struct ComposerContextTests {
    @Test("A clean context needs no attention; a change and an error do, and the error wins")
    func attentionStates() async throws {
        let clean = try ComposerFixture()
        try await clean.start()
        defer { clean.stop() }
        #expect(clean.composer.pinnedContextAttention == nil)
        #expect(clean.composer.pinnedContextNotes.isEmpty)

        let changed = try ComposerFixture(chat: ["context": ["dirty": true]])
        try await changed.start()
        defer { changed.stop() }
        #expect(changed.composer.pinnedContextAttention == .changed)
        #expect(changed.composer.pinnedContextTone == nil)
        #expect(changed.composer.pinnedContextNotes == ["Context changed."])

        let failed = try ComposerFixture(chat: ["context": ["dirty": true, "error": "agent unreachable"]])
        try await failed.start()
        defer { failed.stop() }
        #expect(failed.composer.pinnedContextAttention == .error("agent unreachable"))
        #expect(failed.composer.pinnedContextNotes == ["Context error.", "Context changed."])

        let emptyError = try ComposerFixture(chat: ["context": ["dirty": false, "error": ""]])
        try await emptyError.start()
        defer { emptyError.stop() }
        #expect(emptyError.composer.pinnedContextAttention == nil)
    }

    @Test("The context sheet's subtitle is the chat's project, once the project list has it")
    func projectSubtitle() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let projectID = try #require(fixture.conversation.chat?.projectID)
        let capture = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
        var project = try #require(try WireJSON.decoder.decode([ChatProject].self, from: JSONSerialization.data(withJSONObject: capture["body"]!)).first)
        project.id = projectID
        project.name = "Agents iOS"
        var other = project
        other.id = UUID().uuidString
        other.name = "Dashboard"
        fixture.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [other, project] }
        #expect(fixture.composer.contextProjectName == "Agents iOS")

        project.name = "  "
        fixture.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [project] }
        #expect(fixture.composer.contextProjectName == nil)

        let unfiled = try ComposerFixture(chat: ["project_id": NSNull()])
        try await unfiled.start()
        defer { unfiled.stop() }
        unfiled.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [other] }
        #expect(unfiled.composer.contextProjectName == nil)
    }

    @Test("A resource the agent could not use warns without the drift panel, and an error still wins")
    func resourceIssues() async throws {
        let failed = ["source": "/home/coder/AGENTS.md", "kind": "instruction_file", "status": "unreadable", "size_bytes": 0] as [String: Any]
        let issues = try ComposerFixture(chat: ["context": ["dirty": false, "resources": [failed]]])
        try await issues.start()
        defer { issues.stop() }
        #expect(issues.composer.pinnedContextAttention == nil)
        #expect(issues.composer.pinnedContextTone == .warning)
        #expect(issues.composer.pinnedContextNotes == ["Some context resources failed to load."])

        let all = try ComposerFixture(chat: ["context": ["dirty": true, "error": "agent unreachable", "resources": [failed]]])
        try await all.start()
        defer { all.stop() }
        #expect(all.composer.pinnedContextTone == .error)
        #expect(all.composer.pinnedContextNotes == ["Context error.", "Context changed.", "Some context resources failed to load."])

        let clean = try ComposerFixture(chat: ["context": ["dirty": false, "resources": [["source": "/a/AGENTS.md", "kind": "instruction_file", "status": "ok", "size_bytes": 1]]]])
        try await clean.start()
        defer { clean.stop() }
        #expect(clean.composer.pinnedContextTone == nil)
        #expect(clean.composer.pinnedContextList.files.count == 1)
    }

    @Test("The accessible name appends the notes, with or without a percent (ContextUsageIndicator.tsx:426-438)")
    func accessibilityLabel() {
        let usage = ContextUsage(usedTokens: 12_500, contextLimitTokens: 200_000)
        #expect(contextUsageAccessibilityLabel(usage, percentLabel: "6%", notes: ["Context error.", "Context changed."])
            == "Context usage 6%. 12.5K of 200K tokens used. Context error. Context changed.")
        #expect(contextUsageAccessibilityLabel(nil, percentLabel: "--", notes: ["Context changed."]) == "Context usage. Context changed.")
        #expect(contextUsageAccessibilityLabel(nil, percentLabel: "--", notes: []) == "Context usage")
    }

    @Test("A context_dirty watch event shows the change without a reload")
    func watchEventShowsChange() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.pinnedContextAttention == nil)
        fixture.server.update { $0.context?.dirty = true }
        var chatJSON = try JSONSerialization.jsonObject(with: WireJSON.encoder.encode(fixture.server.chat)) as! [String: Any]
        chatJSON["context"] = ["dirty": true]
        let event = try WireJSON.decoder.decode(ChatWatchEvent.self, from: JSONSerialization.data(withJSONObject: ["kind": "context_dirty", "chat": chatJSON]))
        fixture.cache.applyChatWatchEvent(event, activeChatID: fixture.conversation.chatID, hasPRStatusFilter: false)
        #expect(fixture.composer.pinnedContextAttention == .changed)
    }

    @Test("Refresh writes the context into the chat, list and parent caches and says so")
    func refreshWritesCaches() async throws {
        let fixture = try ComposerFixture(chat: ["context": ["dirty": true]])
        try await fixture.start()
        defer { fixture.stop() }
        let chat = try #require(fixture.conversation.chat)
        var parent = chat
        parent.id = "parent-1"
        parent.children = [chat]
        let listKey = QueryKey.chatList(ChatListParams(sources: [.createdByMe]))
        fixture.cache.setData(listKey, as: ChatPages.self) { _ in ChatPages(pages: [[chat, parent]], pageParams: [0]) }

        await fixture.composer.refreshContext()

        #expect(fixture.server.calls == [.refreshContext])
        #expect(fixture.conversation.chat?.context?.dirty == false)
        #expect(fixture.composer.pinnedContextAttention == nil)
        let page = try #require(fixture.cache.data(listKey, as: ChatPages.self)?.pages.first)
        #expect(page.first { $0.id == chat.id }?.context?.dirty == false)
        #expect(page.first { $0.id == "parent-1" }?.context?.dirty == true)
        #expect(page.first { $0.id == "parent-1" }?.children.first?.context?.dirty == false)
        #expect(fixture.composer.notice?.text == "Context refreshed.")
        #expect(fixture.composer.notice?.style == .info)
    }

    @Test("A failed refresh keeps the change and says so")
    func refreshFailure() async throws {
        let fixture = try ComposerFixture(chat: ["context": ["dirty": true]])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("refreshContext", with: URLError(.notConnectedToInternet))
        await fixture.composer.refreshContext()
        #expect(fixture.composer.pinnedContextAttention == .changed)
        #expect(fixture.composer.notice?.text == "Failed to refresh context.")
        #expect(fixture.composer.notice?.style == .error)
        #expect(!fixture.composer.isRefreshingContext)
    }

    @Test("A cancelled refresh posts no toast")
    func refreshCancelled() async throws {
        let fixture = try ComposerFixture(chat: ["context": ["dirty": true]], refreshContext: { throw CancellationError() })
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.refreshContext()
        #expect(fixture.composer.notice == nil)
        #expect(fixture.composer.pinnedContextAttention == .changed)
    }

    @Test("A second tap while a refresh is pending sends nothing")
    func refreshPendingGuard() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let fixture = try ComposerFixture(chat: ["context": ["dirty": true]], refreshContext: {
            for await _ in gate { break }
        })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let first = Task { await composer.refreshContext() }
        try await fixture.until { composer.isRefreshingContext }
        let second = Task { await composer.refreshContext() }
        try await Task.sleep(for: .milliseconds(50))
        open.finish()
        await first.value
        await second.value
        #expect(fixture.server.calls == [.refreshContext])
        #expect(!composer.isRefreshingContext)
    }
}
