import Foundation
import Testing
@testable import ConversationFeature

private let skill = ComposerChip.skill(source: .personal, name: "reviewer")
private let file = ComposerChip.fileReference(
    fileName: "provisionerd/runner.go", startLine: 212, endLine: 215, content: "ticker := r.clock.NewTicker("
)
private let comment = ComposerChip.lineComment(ComposerLineComment(
    fileName: "provisionerd/runner.go", startLine: 213, endLine: 213, content: "time.Second,", text: "Use the injected clock here."
))

@MainActor
@Suite("Drafts keep their chips (draftStorage.ts)")
struct ComposerDraftTests {
    @Test func everyChipKindSurvivesTheStoredFormat() {
        let content = EditorContent(text: "Fix the race", chips: [skill, file, comment])
        #expect(EditorContent(storedDraft: content.storedDraft) == content)
    }

    @Test func aDraftIsKeptWhenItHasTextOrAChip() {
        #expect(EditorContent(text: "Fix the race", chips: []).storedDraft == "Fix the race")
        #expect(EditorContent(text: " \n", chips: []).storedDraft == nil)
        let chipOnly = EditorContent(text: "", chips: [skill])
        #expect(EditorContent(storedDraft: chipOnly.storedDraft) == chipOnly)
    }

    @Test func aTextDraftFromAnEarlierVersionLoadsAsText() {
        #expect(EditorContent(storedDraft: "Plain old draft") == EditorContent(text: "Plain old draft", chips: []))
        #expect(EditorContent(storedDraft: "{not json") == EditorContent(text: "{not json", chips: []))
        let otherJSON = #"{"root":{"type":"root"}}"#
        #expect(EditorContent(storedDraft: otherJSON) == EditorContent(text: otherJSON, chips: []))
    }

    @Test func aChipThatCannotBeReadIsDroppedAndAGoneSkillStays() {
        let raw = #"""
        {"version":1,"text":"Go","chips":[
          {"type":"skill","source":"personal","name":"reviewer"},
          {"type":"mention","user":"jordan"},
          {"type":"file-reference","file_name":"a.go"},
          42,
          {"type":"skill","source":"marketplace","name":"gone"}
        ]}
        """#
        #expect(EditorContent(storedDraft: raw) == EditorContent(
            text: "Go", chips: [skill, .skill(source: .unknown("marketplace"), name: "gone")]
        ))
    }

    @Test func aConversationDraftKeepsItsChipsForTheNextVisit() async throws {
        let first = try ComposerFixture()
        try await first.start()
        first.composer.text = "Fix this"
        if case .lineComment(let lineComment) = comment { first.composer.addLineComment(lineComment) }
        // A chip added without a text change is kept too.
        first.composer.invokeProjectAction("triage")
        first.stop()

        let next = try ComposerFixture(drafts: first.drafts)
        #expect(next.composer.text == "Fix this")
        #expect(next.composer.chips == [comment, .skill(source: .project, name: "triage")])

        next.composer.text = ""
        next.composer.removeChip(at: 0)
        #expect(next.drafts.read(ComposerModel.draftKey(next.composer.chatID)) != nil)
        next.composer.removeChip(at: 0)
        #expect(next.drafts.read(ComposerModel.draftKey(next.composer.chatID)) == nil)
    }

    @Test func aSentDraftLeavesNoChipsBehind() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Run it"
        fixture.composer.invokeProjectAction("triage")
        await fixture.composer.send()
        #expect(fixture.composer.chips.isEmpty)
        #expect(fixture.drafts.read(ComposerModel.draftKey(fixture.composer.chatID)) == nil)
    }

    @Test func theNewChatDraftKeepsItsSkillChips() throws {
        let first = try NewChatFixture()
        first.model.text = "Review this"
        first.model.chips.append(skill)
        let stored = try #require(first.storage.read(NewChatModel.draftKey))

        let next = try NewChatFixture(storage: [NewChatModel.draftKey: stored])
        #expect(next.model.text == "Review this")
        #expect(next.model.chips == [skill])
        next.model.chips = []
        #expect(next.storage.read(NewChatModel.draftKey) == "Review this")
    }

    @Test func askCoderSendsItsPromptWithoutTheStoredChips() async throws {
        let stored = try #require(EditorContent(text: "keep me", chips: [skill]).storedDraft)
        let fixture = try NewChatFixture(storage: [NewChatModel.draftKey: stored])
        _ = try await QuickChat.create(prompt: "Fix the quota endpoint", service: fixture.service, cache: fixture.cache, storage: fixture.storage)
        #expect(fixture.createBody?.contains("skill") == false)
        #expect(fixture.storage.read(NewChatModel.draftKey) == stored)
    }
}
