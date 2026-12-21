import CoderAPI
import CoderModels
import CoderTestSupport
import CoderVoice
import Foundation
import Testing
@testable import ConversationFeature

/// Visits of one chat that share its stored draft, and submissions that
/// lose a race with another one.
@MainActor
@Suite struct ComposerVisitTests {
    /// Another visit: a second composer over the chat's conversation and drafts.
    func visit(_ fixture: ComposerFixture, gates: SendGates? = nil) -> ComposerModel {
        var service = fixture.composer.service
        if let gates {
            service.sendMessage = { _ in
                if !(await gates.wait()) { throw APIError.http(status: 500, response: nil, body: nil) }
                return nil
            }
        }
        return ComposerModel(conversation: fixture.conversation, service: service, cache: fixture.cache, currentUserID: ownerID, drafts: fixture.drafts)
    }

    func stored(_ fixture: ComposerFixture) -> String? {
        fixture.drafts.read(ComposerModel.draftKey(fixture.composer.chatID))
    }

    @Test func aSendThatSucceedsAfterTheVisitEndedIsNotRestoredNextVisit() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let first = visit(fixture, gates: gates)
        first.text = "Ship it"
        let sending = Task { await first.send() }
        try await fixture.until { gates.waiting == 1 }
        first.endVisit()
        gates.open(0, true)
        await sending.value
        #expect(gates.requests == 1)
        #expect(stored(fixture) == nil)
        #expect(visit(fixture).text == "")
    }

    @Test func aLateFailureOfAnEndedVisitKeepsTheNextVisitsDraft() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let first = visit(fixture, gates: gates)
        first.text = "First message"
        let sending = Task { await first.send() }
        try await fixture.until { gates.waiting == 1 }
        first.endVisit()
        let second = visit(fixture)
        second.text = "Typed on the second visit"
        gates.open(0, false)
        await sending.value
        #expect(stored(fixture) == "Typed on the second visit")
        second.endVisit()
        #expect(visit(fixture).text == "Typed on the second visit")
    }

    @Test func aFailedHistoryEditKeepsTheStoredComposeDraft() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("edit", with: APIError.http(status: 409, response: nil, body: nil))
        fixture.composer.text = "My unsent draft"
        fixture.composer.editHistoryMessage(historyMessageID)
        fixture.composer.text = "Edited prompt"
        await fixture.composer.send()
        #expect(fixture.composer.isEditingMessage)
        #expect(fixture.composer.text == "Edited prompt")
        #expect(stored(fixture) == "My unsent draft")
        fixture.composer.cancelEdit()
        #expect(fixture.composer.text == "My unsent draft")
        #expect(visit(fixture).text == "My unsent draft")
    }

    @Test func aFailedQueuedSaveAfterTheRowsEditEndedKeepsTheComposeDraft() async throws {
        let row: [String: Any] = [
            "id": 7, "busy_behavior": "queue", "editing_since": "2026-11-20T10:00:00Z",
            "content": [["type": "text", "text": "Also add a changelog entry"]],
        ]
        let fixture = try ComposerFixture(queued: [row])
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        var service = fixture.composer.service
        // Another device ends the row's edit, then the save fails.
        service.editQueued = { _, _ in
            await MainActor.run {
                var unmarked = store.queuedMessages
                unmarked[0].editingSince = nil
                store.batch { $0.setQueuedMessages(unmarked) }
            }
            throw APIError.http(status: 409, response: nil, body: nil)
        }
        fixture.drafts.write(ComposerModel.draftKey(fixture.composer.chatID), "My unsent draft")
        let composer = ComposerModel(conversation: fixture.conversation, service: service, cache: fixture.cache, currentUserID: ownerID, drafts: fixture.drafts)
        composer.reconcileTarget()
        #expect(composer.loadedTarget == .queued(rowID: 7))
        composer.text = "Also add a release note"
        await composer.send()
        composer.reconcileTarget()
        #expect(!composer.isEditingMessage)
        #expect(composer.text == "My unsent draft")
        #expect(stored(fixture) == "My unsent draft")
    }

    /// The card's Task is created, then voice and the plan sheet check
    /// `canSubmitChatTurn` before that Task starts its request.
    @Test func aSubmissionThatLostTheRaceFails() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = visit(fixture, gates: gates)
        let card = Task { try await composer.submitAnswer("Option A") }
        #expect(composer.canSubmitChatTurn)
        let voice = Task { () -> Bool in
            do { try await composer.sendSpoken("Also run the linter"); return true } catch { return false }
        }
        #expect(await voice.value == false)
        await #expect(throws: SubmissionNotStartedError.self) { try await composer.implementPlan() }
        #expect(gates.requests == 1)
        gates.open(0, true)
        try await card.value
    }

    @Test func voiceModeShowsASpokenMessageThatLostTheRaceAsFailed() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = visit(fixture, gates: gates)
        let voice = VoiceModeModel(
            composer: composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
            speech: RecordingSpeech(),
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: RecordingAudio().audio
        )
        let card = Task { try await composer.submitAnswer("Option A") }
        voice.previewHeard("Also run the linter")
        #expect(voice.machine.phase == .sending)
        try await fixture.until { voice.machine.phase != .sending }
        #expect(voice.machine.sendFailed)
        #expect(gates.requests == 1)
        gates.open(0, true)
        try await card.value
        try await fixture.until { !composer.isSubmissionPending }
        #expect(voice.machine.canRetry)
    }
}
