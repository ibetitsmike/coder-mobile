import Testing
@testable import ConversationFeature

@MainActor
@Suite struct ComposerOfflineTests {
    @Test func offlineTextCanBeTypedButNotSent() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Hello"
        #expect(fixture.composer.canSend)
        fixture.conversation.isServerUnreachable = { true }
        #expect(!fixture.composer.canSend)
        #expect(!fixture.composer.isPrimaryActionEnabled)
        #expect(!fixture.composer.isTextDisabled)
        #expect(fixture.composer.isInputDisabled)
        await fixture.composer.send()
        #expect(fixture.server.calls.isEmpty)
        #expect(fixture.composer.text == "Hello")
        fixture.conversation.isServerUnreachable = { false }
        #expect(fixture.composer.canSend)
    }

    @Test func offlineSpokenTextFails() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.conversation.isServerUnreachable = { true }
        await #expect(throws: SubmissionNotStartedError.self) {
            try await fixture.composer.sendSpoken("Hi")
        }
        #expect(fixture.server.calls.isEmpty)
    }

    @Test func offlineARunningChatOffersNoStop() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.isBusy)
        #expect(fixture.composer.primaryAction == .stop)
        fixture.conversation.isServerUnreachable = { true }
        #expect(!fixture.composer.isBusy)
        #expect(fixture.composer.primaryAction == .send)
        #expect(fixture.composer.contextCompactAvailability == .disabled)
        #expect(fixture.composer.contextClearAvailability == .running)
    }

    @Test func offlineTheQueueCannotBeChanged() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        await fixture.composer.loadQueuePermission()
        #expect(fixture.composer.canUpdateQueue)
        fixture.conversation.isServerUnreachable = { true }
        #expect(!fixture.composer.canUpdateQueue)
        #expect(!fixture.composer.canEditHistoryMessage(1))
    }

    @Test func offlineNoModelNoticeShows() async throws {
        let fixture = try ComposerFixture(chat: ["last_model_config_id": "unknown-model"])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.unavailableModelNotice != nil)
        fixture.conversation.isServerUnreachable = { true }
        #expect(fixture.composer.unavailableModelNotice == nil)
    }

    @Test func offlineAnArchivedChatTakesNoText() async throws {
        let fixture = try ComposerFixture(chat: ["archived": true])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.conversation.isServerUnreachable = { true }
        #expect(fixture.composer.isTextDisabled)
    }
}
