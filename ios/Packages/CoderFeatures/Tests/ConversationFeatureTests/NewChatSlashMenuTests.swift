import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

private func skills(_ names: [String]) -> [SkillMetadata] {
    names.map { name in
        try! WireJSON.decoder.decode(SkillMetadata.self, from: JSONSerialization.data(withJSONObject: [
            "id": "skill-\(name)", "name": name, "description": "\(name) description", "enabled": true,
            "action": false, "display_name": "", "model_invocable": true,
            "created_at": "2026-11-14T10:00:00Z", "updated_at": "2026-11-14T10:00:00Z",
        ]))
    }
}

private func capturedProjects() throws -> [ChatProject] {
    let capture = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
    return try WireJSON.decoder.decode([ChatProject].self, from: JSONSerialization.data(withJSONObject: capture["body"]!))
}

/// The new chat page's "/" menu: the skills of the conversation's menu
/// from the page's organization and project, and no commands.
@MainActor
@Suite struct NewChatSlashMenuTests {
    @MainActor
    private final class Page {
        let fixture: NewChatFixture
        let skillLists: Task<Void, Never>
        var model: NewChatModel { fixture.model }

        init(fixture: NewChatFixture, skillLists: Task<Void, Never>) {
            self.fixture = fixture
            self.skillLists = skillLists
        }

        func stop() {
            skillLists.cancel()
            fixture.stop()
        }
    }

    /// The page with the first captured project picked and its skill lists
    /// observed, as the view's task does. Personal `deploy` and `reviewer`,
    /// organization `deploy` and `release-notes`, project `triage`.
    private func started(organizations: [[String: Any]] = []) async throws -> Page {
        let projects = try capturedProjects()
        let preferences = OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        let fixture = try NewChatFixture(organizations: organizations, projects: true, skills: ComposerSlashService(
            userSkills: { skills(["deploy", "reviewer"]) },
            organizationSkills: { _ in skills(["deploy", "release-notes"]) },
            skillPreferences: { _ in preferences },
            projectSkills: { _, _ in skills(["triage"]) },
            projects: { projects }
        ))
        try await fixture.start()
        let model = fixture.model
        model.selectProject(projects[0])
        model.reconcileSkillChipScope()
        let lists = Task { await model.observeSlashQueries() }
        let page = Page(fixture: fixture, skillLists: lists)
        type("/", in: model)
        try await fixture.until { model.slashMenu?.statusRows.isEmpty == true && model.slashMenu?.groups.count == 3 }
        return page
    }

    private func type(_ text: String, in model: NewChatModel) {
        model.refreshSlashTrigger(caret: model.caretRequest?.offset ?? model.text.count)
        model.text = text
        model.refreshSlashTrigger(caret: text.count)
    }

    private func triggers(_ model: NewChatModel) -> [String] {
        model.slashMenu?.groups.flatMap(\.items).map(\.triggerText) ?? []
    }

    private func item(_ trigger: String, in model: NewChatModel) -> SlashMenuItem? {
        model.slashMenu?.groups.flatMap(\.items).first { $0.triggerText == trigger }
    }

    private func createContent(_ fixture: NewChatFixture) throws -> [[String: Any]] {
        let body = try #require(fixture.createBody)
        let object = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        return try #require(object?["content"] as? [[String: Any]])
    }

    private func wireObject(_ part: ChatInputPart) throws -> NSDictionary {
        let object = try JSONSerialization.jsonObject(with: Data(wireBody(part).utf8)) as? NSDictionary
        return try #require(object)
    }

    @Test func slashOffersEachSkillSourceAndNoCommands() async throws {
        let page = try await started()
        defer { page.stop() }
        let menu = try #require(page.model.slashMenu)
        #expect(menu.groups.map(\.heading) == ["Personal skills", "Organization skills", "Project skills"])
        #expect(triggers(page.model) == ["/personal/deploy", "/reviewer", "/org/deploy", "/release-notes", "/triage"])
        #expect(menu.selectedIndex == 0)
    }

    @Test func theQueryFiltersTheSkills() async throws {
        let page = try await started()
        defer { page.stop() }
        type("Before the release /dep", in: page.model)
        #expect(triggers(page.model) == ["/personal/deploy", "/org/deploy"])
        type("Before the release /rev", in: page.model)
        #expect(triggers(page.model) == ["/reviewer"])
        type("Before the release /nothing", in: page.model)
        #expect(triggers(page.model).isEmpty)
        #expect(page.model.slashMenu?.emptyMessage != nil)
    }

    @Test func commandsAreNeverOfferedAndTheirTextIsSentAsIs() async throws {
        let page = try await started()
        defer { page.stop() }
        type("/comp", in: page.model)
        #expect(triggers(page.model).isEmpty)
        type("/clear", in: page.model)
        #expect(triggers(page.model).isEmpty)

        type("/compact", in: page.model)
        page.model.dismissSlashMenu()
        _ = await page.model.send()
        let content = try createContent(page.fixture)
        #expect(content.count == 1)
        #expect(try wireObject(.text("/compact")) == content[0] as NSDictionary)
    }

    @Test func aPickedSkillIsSentAheadOfTheTextAsInAChat() async throws {
        let page = try await started()
        defer { page.stop() }
        type("Review the quota fix /rev", in: page.model)
        let item = try #require(page.model.slashMenu?.groups.first?.items.first)
        page.model.selectSlashItem(item)
        #expect(page.model.chips == [.skill(source: .personal, name: "reviewer")])
        #expect(page.model.text == "Review the quota fix ")
        #expect(page.model.slashMenu == nil)

        let chat = await page.model.send()
        #expect(chat != nil)
        let content = try createContent(page.fixture)
        #expect(content.count == 2)
        #expect(try wireObject(.skillInvocation(source: .personal, name: "reviewer")) == content[0] as NSDictionary)
        #expect(try wireObject(.text("Review the quota fix")) == content[1] as NSDictionary)
    }

    @Test func aSkillAloneCanBeSent() async throws {
        let page = try await started()
        defer { page.stop() }
        let item = try #require(page.model.slashMenu?.groups.last?.items.first)
        page.model.selectSlashItem(item)
        #expect(page.model.text.isEmpty)
        #expect(page.model.canSend)
        _ = await page.model.send()
        let content = try createContent(page.fixture)
        #expect(content.count == 1)
        #expect(try wireObject(.skillInvocation(source: .project, name: "triage")) == content[0] as NSDictionary)
    }

    @Test func aProjectChangeDropsProjectSkills() async throws {
        let page = try await started()
        defer { page.stop() }
        page.model.selectSlashItem(try #require(item("/triage", in: page.model)))
        type("/", in: page.model)
        page.model.selectSlashItem(try #require(page.model.slashMenu?.groups.first?.items.last))
        #expect(page.model.chips == [.skill(source: .project, name: "triage"), .skill(source: .personal, name: "reviewer")])

        page.model.selectProject(nil)
        page.model.reconcileSkillChipScope()
        #expect(page.model.chips == [.skill(source: .personal, name: "reviewer")])
    }

    @Test func anOrganizationChangeDropsOrganizationAndProjectSkills() async throws {
        let other = "5b7c1d2e-0000-4000-8000-0000000000b2"
        let page = try await started(organizations: [["id": other, "name": "other", "display_name": "Other"]])
        defer { page.stop() }
        for trigger in ["/reviewer", "/org/deploy", "/triage"] {
            type("/", in: page.model)
            page.model.selectSlashItem(try #require(item(trigger, in: page.model)))
        }
        #expect(page.model.chips.count == 3)

        let organization = try #require(page.model.permittedOrganizations.first { $0.id == other })
        page.model.requestOrganization(organization)
        page.model.reconcileSkillChipScope()
        #expect(page.model.chips == [.skill(source: .personal, name: "reviewer")])
    }
}
