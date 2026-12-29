import CoderModels
@testable import ConversationFeature
import Foundation
import SwiftUI
import Testing

@Suite("Composer hardware keys (docs/07 sections 3.2, 3.4, 3.15 and 10)")
struct ComposerKeyActionTests {
    typealias Context = ComposerKeyContext

    private func resolve(
        _ key: ComposerKey,
        _ modifiers: ComposerKeyModifiers = [],
        in context: Context = Context(sendShortcut: .enter)
    ) -> ComposerKeyAction {
        ComposerKeyAction.resolve(key, modifiers, in: context)
    }

    @Test("Hardware Return swaps with Shift-Return only in a regular window")
    func hardwareReturn() {
        for preference in [AgentChatSendShortcut.enter, .modifierEnter] {
            let context = Context(sendShortcut: preference)
            func action(_ modifiers: ComposerKeyModifiers, regular: Bool) -> ComposerKeyAction {
                let shortcut = ComposerReturnShortcut(preference: preference, regular: regular)
                guard let flags = shortcut.webModifiers(modifiers) else { return .insertNewline }
                return resolve(.returnKey, flags, in: context)
            }
            #expect(action([], regular: false) == (preference == .enter ? .send : .insertNewline))
            #expect(action(.shift, regular: false) == .insertNewline)
            #expect(action(.command, regular: false) == .send)
            #expect(action([], regular: true) == (preference == .enter ? .send : .insertNewline))
            #expect(action(.shift, regular: true) == (preference == .enter ? .insertNewline : .send))
        }
    }

    @Test("Return sends with the enter preference; Shift-Return is a line break")
    func enterPreference() {
        #expect(resolve(.returnKey) == .send)
        #expect(resolve(.returnKey, .command) == .send)
        #expect(resolve(.returnKey, .shift) == .insertNewline)
        #expect(resolve(.returnKey, [.shift, .command]) == .insertNewline)
    }

    @Test("modifier_enter: Return is a line break and Command-Return sends")
    func modifierPreference() {
        let modifier = Context(sendShortcut: .modifierEnter)
        #expect(resolve(.returnKey, in: modifier) == .insertNewline)
        #expect(resolve(.returnKey, .command, in: modifier) == .send)
        #expect(resolve(.returnKey, .option, in: modifier) == .insertNewline)
    }

    @Test("While busy the other send key is Send after turn")
    func sendAfterTurn() {
        let busy = Context(sendShortcut: .enter, offersSendAfterTurn: true)
        #expect(resolve(.returnKey, in: busy) == .send)
        #expect(resolve(.returnKey, .command, in: busy) == .sendAfterTurn)
        #expect(resolve(.returnKey, [.command, .shift], in: busy) == .insertNewline)
        let busyModifier = Context(sendShortcut: .modifierEnter, offersSendAfterTurn: true)
        #expect(resolve(.returnKey, .option, in: busyModifier) == .sendAfterTurn)
        #expect(resolve(.returnKey, [.option, .command], in: busyModifier) == .send)
        #expect(resolve(.returnKey, .command, in: busyModifier) == .send)
    }

    @Test("Escape restores the cycle draft, else cancels the edit, else interrupts")
    func escape() {
        #expect(resolve(.escape) == .passThrough)
        #expect(resolve(.escape, in: Context(sendShortcut: .enter, isBusy: true)) == .interrupt)
        #expect(resolve(.escape, in: Context(sendShortcut: .enter, isBusy: true, isInterruptPending: true)) == .passThrough)
        #expect(resolve(.escape, in: Context(sendShortcut: .enter, isEditingMessage: true, isBusy: true)) == .cancelEdit)
        #expect(resolve(.escape, in: Context(sendShortcut: .enter, isEditingMessage: true, isBusy: true, isCycling: true)) == .restoreCycleDraft)
    }

    @Test("ArrowUp starts the cycle only on an empty composer with history")
    func arrows() {
        let history = Context(sendShortcut: .enter, hasPromptHistory: true)
        #expect(resolve(.upArrow) == .passThrough)
        #expect(resolve(.upArrow, in: history) == .cycleOlder)
        #expect(resolve(.upArrow, in: Context(sendShortcut: .enter, isEmpty: false, hasPromptHistory: true)) == .passThrough)
        #expect(resolve(.downArrow, in: history) == .passThrough)
        #expect(resolve(.upArrow, in: Context(sendShortcut: .enter, isCyclingSuppressed: true, hasPromptHistory: true)) == .passThrough)
        #expect(resolve(.upArrow, .shift, in: history) == .passThrough)
        let cycling = Context(sendShortcut: .enter, isCycling: true, isEmpty: false)
        #expect(resolve(.upArrow, in: cycling) == .cycleOlder)
        #expect(resolve(.downArrow, in: cycling) == .cycleNewer)
    }

    @Test("Until preferences load, Return does not send")
    func loadingPreference() {
        #expect(effectiveSendShortcut(stored: nil, isLoading: true) == .modifierEnter)
        #expect(effectiveSendShortcut(stored: nil, isLoading: false) == .enter)
        #expect(effectiveSendShortcut(stored: .enter, isLoading: true) == .enter)
    }

    @Test("The cycle walks older, stops at the oldest, and ends below the newest")
    func cycle() throws {
        #expect(PromptCycle(history: [], draft: "") == nil)
        var cycle = try #require(PromptCycle(history: ["newest", "older"], draft: "draft"))
        #expect(cycle.value == "newest")
        cycle.older()
        #expect(cycle.value == "older")
        cycle.older()
        #expect(cycle.value == "older")
        let movedNewer = cycle.newer()
        #expect(movedNewer)
        #expect(cycle.value == "newest")
        let endedCycle = !cycle.newer()
        #expect(endedCycle)
        #expect(cycle.savedDraft == "draft")
    }
}

@MainActor
@Suite struct ComposerKeyModelTests {
    private func setPrompts(_ fixture: ComposerFixture, _ texts: [String]) throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "prompts": texts.enumerated().map { ["id": $0.offset + 1, "text": $0.element] },
        ])
        let prompts = try WireJSON.decoder.decode(ChatPromptsResponse.self, from: json)
        fixture.cache.setData(.chatPrompts(chatID: fixture.composer.chatID), as: ChatPromptsResponse.self) { _ in prompts }
    }

    private func press(_ fixture: ComposerFixture, _ key: ComposerKey, _ modifiers: ComposerKeyModifiers = []) -> Bool {
        fixture.composer.handleKey(key, modifiers: modifiers, insertNewline: { fixture.composer.text += "\n" })
    }

    @Test func arrowsCycleThePromptHistoryAndEscapeRestoresTheDraft() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try setPrompts(fixture, ["Run it again", "Fix the test"])
        #expect(press(fixture, .upArrow))
        #expect(fixture.composer.text == "Run it again")
        #expect(press(fixture, .upArrow))
        #expect(fixture.composer.text == "Fix the test")
        #expect(press(fixture, .downArrow))
        #expect(fixture.composer.text == "Run it again")
        #expect(press(fixture, .escape))
        #expect(fixture.composer.text == "")
        #expect(!press(fixture, .downArrow))
    }

    @Test func aRecalledPromptReachesTheKeyboard() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try setPrompts(fixture, ["Run it again"])
        let composer = fixture.composer
        let editor = KeyboardedEditor(text: Binding(get: { composer.text }, set: { composer.text = $0 }), caretRequest: { composer.caretRequest })
        #expect(press(fixture, .upArrow))
        editor.render()
        #expect(editor.keyboardSawText("Run it again"))
    }

    @Test func aStreamedUserMessageRefreshesThePromptHistory() async throws {
        let served = PromptsServer(["Fix the test"])
        let fixture = try ComposerFixture(prompts: { try served.response() })
        try await fixture.start()
        let observing = Task { await fixture.composer.observeKeyboardQueries() }
        let history = Task { await fixture.composer.observePromptHistory() }
        defer {
            observing.cancel()
            history.cancel()
            fixture.stop()
        }
        try await fixture.until { fixture.composer.keyContext.hasPromptHistory }
        // A queued prompt is promoted after the send settled.
        served.texts = ["Run it again", "Fix the test"]
        fixture.conversation.durableMessagesArrived(chatID: fixture.composer.chatID, messages: [WorkingFixture().user("Run it again")])
        try await fixture.until {
            fixture.cache.data(.chatPrompts(chatID: fixture.composer.chatID), as: ChatPromptsResponse.self)?.prompts.count == 2
        }
        #expect(press(fixture, .upArrow))
        #expect(fixture.composer.text == "Run it again")
        #expect(press(fixture, .upArrow))
        #expect(fixture.composer.text == "Fix the test")
    }

    @Test func promptHistoryIsObservedOnlyWhenRequested() async throws {
        let served = PromptsServer(["Fix the test"])
        let fixture = try ComposerFixture(prompts: { try served.response() })
        try await fixture.start()
        defer { fixture.stop() }
        fixture.cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in
            UserPreferenceSettings(
                thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
                agentChatSendShortcut: .enter
            )
        }
        try await fixture.until { fixture.composer.sendShortcut == .enter }
        let keyboard = Task { await fixture.composer.observeKeyboardQueries() }
        defer { keyboard.cancel() }
        for _ in 0..<50 { await Task.yield() }
        #expect(served.requestCount == 0)
        let history = Task { await fixture.composer.observePromptHistory() }
        defer { history.cancel() }
        try await fixture.until { fixture.composer.keyContext.hasPromptHistory }
        #expect(served.requestCount == 1)
    }

    @Test func typingLeavesTheCycle() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        try setPrompts(fixture, ["Run it again"])
        #expect(press(fixture, .upArrow))
        fixture.composer.text = "Run it again now"
        #expect(!press(fixture, .downArrow))
        #expect(fixture.composer.text == "Run it again now")
    }

    @Test func returnSendsOnceThePreferenceIsKnown() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Hi"
        // Preferences have not loaded: Return is a line break.
        #expect(press(fixture, .returnKey))
        #expect(fixture.composer.text == "Hi\n")
        #expect(fixture.server.calls.isEmpty)
        let preferences = UserPreferenceSettings(
            thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
            agentChatSendShortcut: .enter
        )
        fixture.cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in preferences }
        #expect(press(fixture, .returnKey))
        try await fixture.until { !fixture.server.calls.isEmpty }
        #expect(fixture.composer.text == "")
    }
}

/// Serves `GET /chats/{chat}/prompts`, newest first.
private final class PromptsServer: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String]
    private var requests = 0

    init(_ texts: [String]) { stored = texts }

    var requestCount: Int { lock.withLock { requests } }

    var texts: [String] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func response() throws -> ChatPromptsResponse {
        lock.withLock { requests += 1 }
        let json = try JSONSerialization.data(withJSONObject: [
            "prompts": texts.enumerated().map { ["id": $0.offset + 1, "text": $0.element] },
        ])
        return try WireJSON.decoder.decode(ChatPromptsResponse.self, from: json)
    }
}
