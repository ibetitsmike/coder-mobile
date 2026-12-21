import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The composer's invisible Unicode warning (`AgentChatInput.tsx:720-741`,
/// `:1136-1146`).
@MainActor
@Suite("Invisible Unicode warning")
struct InvisibleUnicodeTests {
    @Test("The count follows the text: none, one, many, ZWNJ kept")
    func countFollowsTheText() throws {
        let composer = try ComposerFixture().composer
        #expect(composer.invisibleCharacterCount == 0)
        composer.text = "Ship it\u{200B}"
        #expect(composer.invisibleCharacterCount == 1)
        composer.text = "\u{202E}Ship\u{2060} it\u{FEFF}"
        #expect(composer.invisibleCharacterCount == 3)
        // U+200C is needed for Persian, Urdu and Kurdish (`invisibleUnicode.ts:21-23`).
        composer.text = "می\u{200C}خواهم"
        #expect(composer.invisibleCharacterCount == 0)
        composer.text = ""
        #expect(composer.invisibleCharacterCount == 0)
    }

    @Test("A ZWJ inside an emoji sequence counts, as on the web")
    func emojiJoinerCounts() throws {
        let composer = try ComposerFixture().composer
        composer.text = "👨‍👩‍👧"
        #expect(composer.invisibleCharacterCount == 2)
    }

    @Test("A restored draft warns at once")
    func restoredDraft() throws {
        let drafts = DraftStorage(read: { $0.hasPrefix("agents.draft-input.") && !$0.contains(".queued.") ? "Run\u{200B} it" : nil }, write: { _, _ in })
        #expect(try ComposerFixture(drafts: drafts).composer.invisibleCharacterCount == 1)

        let newChat = try NewChatFixture(storage: [NewChatModel.draftKey: "\u{200B}\u{200D}Build"])
        #expect(newChat.model.invisibleCharacterCount == 2)
        newChat.model.text = "Build"
        #expect(newChat.model.invisibleCharacterCount == 0)
    }

    @Test("Editing a queued message counts its text; leaving the edit recounts the draft")
    func editingAQueuedMessage() async throws {
        let fixture = try ComposerFixture(queued: [queuedRow(7, "Also add\u{200B} a changelog entry")])
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.text = "my draft"
        composer.editQueued(7)
        #expect(composer.invisibleCharacterCount == 1)
        composer.cancelEdit()
        #expect(composer.text == "my draft")
        #expect(composer.invisibleCharacterCount == 0)
    }

    @Test("Editing a sent message counts the edited text")
    func editingASentMessage() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.editHistoryMessage(historyMessageID)
        #expect(composer.isEditingMessage)
        #expect(composer.invisibleCharacterCount == 0)
        composer.text += "\u{2066}"
        #expect(composer.invisibleCharacterCount == 1)
    }

    @Test("A 20k-character draft is counted once per change, quickly")
    func largeDraft() throws {
        let composer = try ComposerFixture().composer
        let draft = String(repeating: "Refactor the parser\u{200B} ", count: 1_000)
        #expect(draft.count >= 20_000)
        let clock = ContinuousClock()
        let elapsed = clock.measure { composer.text = draft }
        #expect(composer.invisibleCharacterCount == 1_000)
        // Reading the count does not recount.
        let reads = clock.measure { for _ in 0..<1_000 { _ = composer.invisibleCharacterCount } }
        print("invisible count: set \(elapsed), 1000 reads \(reads)")
        #expect(elapsed < .milliseconds(100))
        #expect(reads < .milliseconds(10))
    }
}
