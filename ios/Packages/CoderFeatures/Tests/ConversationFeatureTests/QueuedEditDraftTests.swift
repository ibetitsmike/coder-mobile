import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func row(_ id: Int64, _ text: String, marked: Bool = false) -> [String: Any] {
    var row: [String: Any] = ["id": id, "busy_behavior": "queue", "content": [["type": "text", "text": text]]]
    if marked { row["editing_since"] = "2026-11-20T10:00:00Z" }
    return row
}

private let rowText = "Also add a changelog entry"
private let typed = "Also add a release note"

@MainActor
@Suite("Queued edit text survives the visit (useConversationEditingState.ts SavedQueuedEdit)")
struct QueuedEditDraftTests {
    private func key(_ fixture: ComposerFixture) -> String {
        ComposerModel.queuedEditKey(fixture.composer.chatID, rowID: 7)
    }

    /// A visit that typed `typed` into row 7's edit and left without ending it.
    private func leftEdit() async throws -> DraftStorage {
        let fixture = try ComposerFixture(queued: [row(7, rowText)])
        try await fixture.start()
        fixture.composer.editQueued(7)
        fixture.composer.text = typed
        fixture.stop()
        return fixture.drafts
    }

    @Test func typingSavesTheEditAgainstTheRowAndUndoingItRemovesIt() async throws {
        let fixture = try ComposerFixture(queued: [row(7, rowText)])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.editQueued(7)
        #expect(fixture.drafts.read(key(fixture)) == nil)

        fixture.composer.text = typed
        let saved = try #require(SavedQueuedEdit(stored: fixture.drafts.read(key(fixture))))
        #expect(saved.base == SavedQueuedEdit.base(fixture.composer.queuedMessages.first { $0.id == 7 }?.content))
        #expect(EditorContent(storedDraft: saved.state) == EditorContent(text: typed, chips: []))

        fixture.composer.text = rowText
        #expect(fixture.drafts.read(key(fixture)) == nil)
        fixture.composer.text = typed
        fixture.composer.text = " "
        #expect(fixture.drafts.read(key(fixture)) == nil)
    }

    @Test func aReturnWhileTheRowIsUnchangedLoadsTheSavedText() async throws {
        let drafts = try await leftEdit()
        let next = try ComposerFixture(queued: [row(7, rowText, marked: true)], drafts: drafts)
        try await next.start()
        defer { next.stop() }
        next.composer.reconcileTarget()
        #expect(next.composer.loadedTarget == .queued(rowID: 7))
        #expect(next.composer.text == typed)
        #expect(next.drafts.read(key(next)) != nil)

        next.composer.cancelEdit()
        #expect(next.drafts.read(key(next)) == nil)
    }

    @Test func aChangedRowDropsTheSavedText() async throws {
        let drafts = try await leftEdit()
        let next = try ComposerFixture(queued: [row(7, "Changed in another tab", marked: true)], drafts: drafts)
        try await next.start()
        defer { next.stop() }
        next.composer.reconcileTarget()
        #expect(next.composer.text == "Changed in another tab")
        #expect(next.drafts.read(key(next)) == nil)
    }

    @Test func anUnreadableSavedEditIsRemoved() async throws {
        for stored in ["{oops", #"{"base":"[]"}"#, "plain text"] {
            let next = try ComposerFixture(queued: [row(7, rowText, marked: true)])
            next.drafts.write(key(next), stored)
            try await next.start()
            next.composer.reconcileTarget()
            #expect(next.composer.text == rowText)
            #expect(next.drafts.read(key(next)) == nil)
            next.stop()
        }
    }

    @Test func aSavedEditEndsWithTheEdit() async throws {
        let fixture = try ComposerFixture(queued: [row(7, rowText)])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.editQueued(7)
        fixture.composer.text = typed
        await fixture.composer.send()
        #expect(fixture.drafts.read(key(fixture)) == nil)
    }

    @Test func aHistoryEditSavesNoQueuedEdit() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.editHistoryMessage(historyMessageID)
        fixture.composer.text = typed
        #expect(fixture.drafts.read(ComposerModel.queuedEditKey(fixture.composer.chatID, rowID: historyMessageID)) == nil)
    }
}
