import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import SwiftUI
import Testing
@testable import ConversationFeature

/// The "/" menu and built-in commands (docs/07 section 3.13), over the
/// captured `no-children` chat. Its project is the first captured project.
@MainActor
@Suite struct ComposerSlashMenuTests {
    private func skills(_ rows: [String], enabled: Bool = true) -> [SkillMetadata] {
        rows.map { name in
            try! WireJSON.decoder.decode(SkillMetadata.self, from: JSONSerialization.data(withJSONObject: [
                "id": "skill-\(name)", "name": name, "description": "\(name) description", "enabled": enabled,
                "action": false, "display_name": "", "model_invocable": true,
                "created_at": "2026-11-14T10:00:00Z", "updated_at": "2026-11-14T10:00:00Z",
            ]))
        }
    }

    private func projects() throws -> [ChatProject] {
        let capture = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
        return try WireJSON.decoder.decode([ChatProject].self, from: JSONSerialization.data(withJSONObject: capture["body"]!))
    }

    /// Loads every list the menu reads.
    private func load(
        _ fixture: ComposerFixture,
        personal: [String] = [],
        organization: [String] = [],
        project: [String] = []
    ) throws {
        let chat = try #require(fixture.conversation.chat)
        let projectID = try #require(chat.projectID)
        fixture.cache.setData(.userSkills, as: [SkillMetadata].self) { _ in skills(personal) }
        fixture.cache.setData(.organizationSkills(organizationID: chat.organizationID), as: [SkillMetadata].self) { _ in skills(organization) }
        fixture.cache.setData(.organizationSkillPreferences(organizationID: chat.organizationID), as: OrganizationSkillPreferences.self) { _ in
            OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        }
        fixture.cache.setData(.chatProjectSkills(projectID: projectID), as: [SkillMetadata].self) { _ in skills(project) }
        let projects = try projects()
        fixture.cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
    }

    /// Types `text` with the caret after it, once the view has read the
    /// caret the last model edit asked for.
    private func type(_ text: String, in composer: ComposerModel) {
        composer.refreshSlashTrigger(caret: composer.caretRequest?.offset ?? composer.text.count)
        composer.text = text
        composer.refreshSlashTrigger(caret: text.count)
    }

    private func triggers(_ composer: ComposerModel) -> [String] {
        composer.slashMenu?.groups.flatMap(\.items).map(\.triggerText) ?? []
    }

    private func started(chat: [String: Any] = [:]) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(chat: chat)
        try await fixture.start()
        return fixture
    }

    @Test func slashOpensCommandsThenEachSourceWithCollisionsQualified() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["deploy", "reviewer"], organization: ["deploy"], project: ["triage"])
        type("fix /", in: fixture.composer)
        let menu = try #require(fixture.composer.slashMenu)
        #expect(menu.groups.map(\.heading) == ["Commands", "Personal skills", "Organization skills", "Project skills"])
        #expect(triggers(fixture.composer) == ["/clear", "/compact", "/personal/deploy", "/reviewer", "/org/deploy", "/triage"])
        #expect(menu.selectedIndex == 0)
        type("fix /rev", in: fixture.composer)
        #expect(triggers(fixture.composer) == ["/reviewer"])
    }

    @Test func aSlashInsideAWordIsText() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        type("see https://", in: fixture.composer)
        #expect(fixture.composer.slashMenu == nil)
    }

    @Test func commandsWaitForEveryListAndYieldToASkillOfTheSameName() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        type("/", in: fixture.composer)
        // Nothing loaded: no commands, and the open menu waits.
        #expect(fixture.composer.isSlashMenuOpen)
        #expect(triggers(fixture.composer).isEmpty)
        try load(fixture, organization: ["compact"])
        #expect(triggers(fixture.composer) == ["/clear", "/compact"])
        #expect(fixture.composer.slashMenu?.groups.map(\.heading) == ["Commands", "Organization skills"])
    }

    @Test func aProjectTheCallerLostLeavesNoProjectSkillsAndKeepsCommands() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, project: ["triage"])
        fixture.cache.setData(.chatProjects, as: [ChatProject].self) { _ in [] }
        type("/", in: fixture.composer)
        #expect(triggers(fixture.composer) == ["/clear", "/compact"])
    }

    @Test func editingOffersNoCommandsAndEmptyListsLeaveSlashAsText() async throws {
        let fixture = try await started(chat: ["workspace_id": NSNull()])
        defer { fixture.stop() }
        try load(fixture)
        fixture.composer.editHistoryMessage(historyMessageID)
        try await fixture.until { fixture.composer.isEditingMessage }
        type("/", in: fixture.composer)
        #expect(!fixture.composer.isSlashMenuOpen)
    }

    @Test func noMatchShowsTheEmptyText() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        type("/zzz", in: fixture.composer)
        #expect(fixture.composer.slashMenu?.emptyMessage == "No skills match that query.")
    }

    @Test func pickingASkillTurnsTheTokenIntoAChipOnce() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        type("please /rev", in: fixture.composer)
        let item = try #require(fixture.composer.slashMenu?.groups.last?.items.first)
        fixture.composer.selectSlashItem(item)
        #expect(fixture.composer.text == "please ")
        #expect(fixture.composer.chips == [.skill(source: .personal, name: "reviewer")])
        #expect(fixture.composer.caretRequest?.offset == 7)
        type("please /rev", in: fixture.composer)
        fixture.composer.selectSlashItem(item)
        #expect(fixture.composer.text == "please ")
        #expect(fixture.composer.chips.count == 1)
    }

    @Test func aChipAndACaretRequestReachTheKeyboard() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        let composer = fixture.composer
        let editor = KeyboardedEditor(text: Binding(get: { composer.text }, set: { composer.text = $0 }), caretRequest: { composer.caretRequest })
        type("please /rev", in: composer)
        editor.render()
        let item = try #require(composer.slashMenu?.groups.last?.items.first)
        composer.selectSlashItem(item)
        editor.render()
        #expect(editor.keyboardSawText("please "))
        #expect(editor.keyboardSawCaret(at: 7))
        composer.requestCaret(at: 3)
        editor.render()
        #expect(editor.keyboardSawCaret(at: 3))
    }

    @Test func oneUndoTakesBackAPickedChipAndItsToken() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        let composer = fixture.composer
        let editor = KeyboardedEditor(
            text: Binding(get: { composer.text }, set: { composer.text = $0 }),
            caretRequest: { composer.caretRequest },
            undoableEdit: { composer.undoableEdit },
            onUndoChips: { composer.chips = $0 }
        )
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 300))
        window.addSubview(editor.view)
        window.makeKeyAndVisible()
        #expect(editor.view.becomeFirstResponder())
        type("please /rev", in: composer)
        editor.render()
        let item = try #require(composer.slashMenu?.groups.last?.items.first)
        composer.selectSlashItem(item)
        editor.render()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        let undoManager = try #require(editor.view.undoManager)

        undoManager.undo()
        #expect(composer.text == "please /rev")
        #expect(composer.chips.isEmpty)
        undoManager.redo()
        #expect(composer.text == "please ")
        #expect(composer.chips == [.skill(source: .personal, name: "reviewer")])
    }

    @Test func aTranscriptTapClosesTheOpenMenuAndBlursThenHidesTheKeyboard() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        let composer = fixture.composer
        type("/rev", in: composer)
        #expect(composer.isSlashMenuOpen)
        let blurs = composer.blurRequest
        let dismissals = composer.keyboardDismissRequest
        composer.transcriptTapped()
        #expect(!composer.isSlashMenuOpen)
        #expect(composer.blurRequest == blurs + 1)
        #expect(composer.keyboardDismissRequest == dismissals)
        composer.transcriptTapped()
        #expect(composer.blurRequest == blurs + 1)
        #expect(composer.keyboardDismissRequest == dismissals + 1)
        #expect(composer.text == "/rev")
    }

    @Test func aMessageHoldsAtMostEightSkills() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        let names = (1...9).map { "skill-\($0)" }
        try load(fixture, personal: names)
        for name in names {
            type("/\(name)", in: fixture.composer)
            let item = try #require(fixture.composer.slashMenu?.groups.flatMap(\.items).first { $0.name == name })
            fixture.composer.selectSlashItem(item)
        }
        #expect(fixture.composer.chips.count == 8)
        #expect(fixture.composer.text == "")
        #expect(fixture.composer.notice?.text == "A message can include up to 8 skills.")
    }

    @Test func pickingACommandWritesItsTextAndTheMenuStaysClosed() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture)
        type("/comp", in: fixture.composer)
        let item = try #require(fixture.composer.slashMenu?.groups.first?.items.first)
        #expect(item.triggerText == "/compact")
        fixture.composer.selectSlashItem(item)
        fixture.composer.refreshSlashTrigger(caret: 8)
        #expect(fixture.composer.text == "/compact")
        #expect(fixture.composer.slashMenu == nil)
    }

    @Test func typingAFullAliasAndASpaceMakesAChip() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"], organization: ["deploy"])
        type("ask /org/deploy", in: fixture.composer)
        fixture.composer.text = "ask /org/deploy "
        fixture.composer.refreshSlashTrigger(caret: 16)
        #expect(fixture.composer.chips == [.skill(source: .org, name: "deploy")])
        #expect(fixture.composer.text == "ask ")
        // A space that was already there is no conversion.
        fixture.composer.text = "/reviewer now"
        fixture.composer.refreshSlashTrigger(caret: 9)
        fixture.composer.refreshSlashTrigger(caret: 10)
        #expect(fixture.composer.chips.count == 1)
    }

    @Test func keysMoveWrapPickAndDismiss() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        let composer = fixture.composer
        type("/", in: composer)
        let noNewline: () -> Void = {}
        #expect(composer.handleKey(.upArrow, modifiers: [], insertNewline: noNewline))
        #expect(composer.slashMenu?.selectedIndex == 2)
        #expect(composer.handleKey(.downArrow, modifiers: [], insertNewline: noNewline))
        #expect(composer.slashMenu?.selectedIndex == 0)
        #expect(composer.handleKey(.escape, modifiers: [], insertNewline: noNewline))
        #expect(composer.slashMenu == nil)
        // A dismissed trigger stays closed while the caret stays in it.
        type("/r", in: composer)
        #expect(composer.slashMenu == nil)
        type("x /rev", in: composer)
        #expect(composer.handleKey(.tab, modifiers: [], insertNewline: noNewline))
        #expect(composer.chips == [.skill(source: .personal, name: "reviewer")])
        #expect(fixture.server.calls.isEmpty)
    }

    @Test func returnWithNothingToPickSendsTheText() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        type("/tmp/x", in: fixture.composer)
        #expect(fixture.composer.slashMenu?.selectedIndex == -1)
        #expect(fixture.composer.handleKey(.returnKey, modifiers: [.command], insertNewline: {}))
        try await fixture.until { !fixture.server.calls.isEmpty }
        #expect(fixture.server.calls == [.send(textBody("/tmp/x"))])
    }

    @Test func sendingCompactCompactsInsteadOfSending() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture)
        fixture.composer.text = "/compact "
        await fixture.composer.send()
        #expect(fixture.server.calls == [.compact])
        #expect(fixture.composer.text == "")
    }

    @Test func sendWithTheMenuOpenRunsTheCommandAndClosesTheMenu() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["reviewer"])
        let composer = fixture.composer
        type("/compact", in: composer)
        #expect(triggers(composer) == ["/compact"])
        composer.submit(busyBehavior: nil)
        try await fixture.until { !fixture.server.calls.isEmpty }
        #expect(fixture.server.calls == [.compact])
        #expect(composer.text == "")
        composer.refreshSlashTrigger(caret: 0)
        #expect(composer.slashMenu == nil)
    }

    @Test func sendingClearClears() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture)
        fixture.composer.text = "/clear"
        await fixture.composer.send()
        #expect(fixture.server.calls == [.clear])
    }

    @Test(arguments: ["/clear", "/compact"])
    func anAnswerNamedLikeACommandIsSentAsText(command: String) async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture)
        try await fixture.composer.submitAnswer(command)
        try await fixture.composer.sendSpoken(command)
        #expect(fixture.server.calls.count == 2)
        #expect(fixture.server.calls.allSatisfy { if case .send(let body) = $0 { body.contains(command.dropFirst()) } else { false } })
    }

    @Test func aFailedCompactPutsTheTextBack() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture)
        fixture.server.fail("compact", with: APIError.http(status: 500, response: nil, body: nil))
        fixture.composer.text = "/compact"
        await fixture.composer.send()
        #expect(fixture.server.calls == [.compact])
        #expect(fixture.composer.text == "/compact")
        #expect(fixture.composer.notice?.text == "Failed to compact chat.")
    }

    @Test func aCommandBeforeTheListsLoadWaits() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        fixture.composer.text = "/compact"
        await fixture.composer.send()
        #expect(fixture.server.calls.isEmpty)
        #expect(fixture.composer.text == "/compact")
        #expect(fixture.composer.notice?.text == "Checking whether /compact is available. Try again in a moment.")
    }

    @Test func aSkillNamedLikeACommandIsSentAsText() async throws {
        let fixture = try await started()
        defer { fixture.stop() }
        try load(fixture, personal: ["compact"])
        fixture.composer.text = "/compact"
        await fixture.composer.send()
        #expect(fixture.server.calls == [.send(textBody("/compact"))])
    }
}
