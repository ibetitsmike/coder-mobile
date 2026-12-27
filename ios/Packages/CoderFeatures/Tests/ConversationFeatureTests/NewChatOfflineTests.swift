import Testing
@testable import ConversationFeature

@MainActor
@Suite struct NewChatOfflineTests {
    @Test func offlineTextIsADraftOnly() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.text = "Hello"
        #expect(model.canSend)
        model.isServerUnreachable = { true }
        #expect(!model.canSend)
        #expect(model.isInputDisabled)
        #expect(!model.isTextDisabled)
        #expect(await model.send() == nil)
        #expect(fixture.createBody == nil)
        #expect(fixture.storage.read(NewChatModel.draftKey) == "Hello")
        model.isServerUnreachable = { false }
        #expect(model.canSend)
    }

    @Test func aPageThatNeverLoadedTakesText() async throws {
        let fixture = try NewChatFixture()
        defer { fixture.stop() }
        let model = fixture.model
        model.isServerUnreachable = { true }
        model.text = "Hello"
        #expect(!model.isTextDisabled)
        #expect(!model.canSend)
        model.isServerUnreachable = { false }
        #expect(model.isTextDisabled)
    }
}
