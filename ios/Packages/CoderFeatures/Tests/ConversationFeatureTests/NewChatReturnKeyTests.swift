import CoderModels
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private func preferences(_ shortcut: AgentChatSendShortcut) -> @Sendable () async throws -> UserPreferenceSettings {
    {
        UserPreferenceSettings(
            thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
            collapseAssistantSteps: false, agentChatSendShortcut: shortcut
        )
    }
}

@MainActor
private final class Created {
    var chats: [Chat] = []
    func record(_ chat: Chat) { chats.append(chat) }
}

@MainActor
@Suite("New chat hardware Return (EnterKeyPlugin, agentChatSendShortcut.ts)")
struct NewChatReturnKeyTests {
    private func creates(_ fixture: NewChatFixture) -> Int {
        fixture.server.calls.count { $0.hasPrefix("create ") }
    }

    @Test func returnSendsWithTheEnterShortcutAndShiftReturnIsANewline() async throws {
        let fixture = try NewChatFixture(preferences: preferences(.enter))
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { fixture.model.sendShortcut == .enter }
        let created = Created()
        fixture.model.text = "Fix the quota endpoint"

        #expect(!fixture.model.handleReturnKey(.shift, onCreated: created.record))
        #expect(fixture.model.handleReturnKey([], onCreated: created.record))
        try await fixture.until { created.chats.count == 1 }
        #expect(creates(fixture) == 1)
    }

    @Test func theModifierShortcutSendsOnlyOnCommandReturn() async throws {
        let fixture = try NewChatFixture(preferences: preferences(.modifierEnter))
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { fixture.cache.hasData(.preferenceSettings) }
        let created = Created()
        fixture.model.text = "Fix the quota endpoint"

        #expect(!fixture.model.handleReturnKey([], onCreated: created.record))
        #expect(fixture.model.handleReturnKey(.command, onCreated: created.record))
        try await fixture.until { created.chats.count == 1 }
    }

    @Test func untilThePreferenceLoadsOnlyCommandReturnSends() async throws {
        let fixture = try NewChatFixture(preferences: {
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        })
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.sendShortcut == .modifierEnter)
        let created = Created()
        fixture.model.text = "Fix the quota endpoint"

        #expect(!fixture.model.handleReturnKey([], onCreated: created.record))
        #expect(fixture.model.handleReturnKey(.command, onCreated: created.record))
        try await fixture.until { created.chats.count == 1 }
    }

    @Test func aSecondReturnWhileTheChatIsBeingCreatedCreatesNothing() async throws {
        let fixture = try NewChatFixture(preferences: preferences(.enter), createDelay: .milliseconds(200))
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { fixture.model.sendShortcut == .enter }
        let created = Created()
        fixture.model.text = "Fix the quota endpoint"

        #expect(fixture.model.handleReturnKey([], onCreated: created.record))
        #expect(fixture.model.handleReturnKey([], onCreated: created.record))
        try await fixture.until { fixture.model.isSubmitting }
        #expect(!fixture.model.canSend)
        try await fixture.until { created.chats.count == 1 }
        #expect(creates(fixture) == 1)
    }

    @Test func returnWithNothingToSendCreatesNothingAndTypesNoNewline() async throws {
        let fixture = try NewChatFixture(preferences: preferences(.enter))
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { fixture.model.sendShortcut == .enter }
        let created = Created()

        #expect(fixture.model.handleReturnKey([], onCreated: created.record))
        try await Task.sleep(for: .milliseconds(50))
        #expect(creates(fixture) == 0)
        #expect(created.chats.isEmpty)
    }
}
