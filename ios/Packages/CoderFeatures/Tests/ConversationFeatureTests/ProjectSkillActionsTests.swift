import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// A project's skills where `action` marks the ones offered as actions.
private func projectSkills(_ rows: [(name: String, action: Bool)]) -> [SkillMetadata] {
    rows.map { row in
        try! WireJSON.decoder.decode(SkillMetadata.self, from: JSONSerialization.data(withJSONObject: [
            "id": "skill-\(row.name)", "name": row.name, "description": "", "enabled": true,
            "action": row.action, "display_name": "", "model_invocable": true,
            "created_at": "2026-11-14T10:00:00Z", "updated_at": "2026-11-14T10:00:00Z",
        ]))
    }
}

private func capturedProjects() throws -> [ChatProject] {
    let capture = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
    return try WireJSON.decoder.decode([ChatProject].self, from: JSONSerialization.data(withJSONObject: capture["body"]!))
}

/// The project actions above the composers (`ProjectSkillActions.tsx`).
/// The captured `no-children` chat is in the first captured project.
@MainActor
@Suite struct ProjectSkillActionsTests {
    private let skills = projectSkills([("triage", true), ("audit", false), ("deploy", true)])

    private func conversation(chat: [String: Any] = [:]) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(chat: chat)
        try await fixture.start()
        if let projectID = fixture.conversation.chat?.projectID {
            fixture.cache.setData(.chatProjectSkills(projectID: projectID), as: [SkillMetadata].self) { _ in skills }
        }
        return fixture
    }

    @Test func aTapAddsTheProjectSkillChipOnceAndFocusesTheComposer() async throws {
        let fixture = try await conversation()
        defer { fixture.stop() }
        let composer = fixture.composer
        #expect(composer.projectActions.map(\.name) == ["deploy", "triage"])
        let focus = composer.focusRequest
        composer.invokeProjectAction("deploy")
        composer.invokeProjectAction("deploy")
        #expect(composer.chips == [.skill(source: .project, name: "deploy")])
        #expect(composer.focusRequest == focus + 2)
    }

    @Test func anActionPastTheSkillLimitWarns() async throws {
        let fixture = try await conversation()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.chips = (1...8).map { .skill(source: .personal, name: "skill-\($0)") }
        composer.invokeProjectAction("deploy")
        #expect(composer.chips.count == 8)
        #expect(composer.notice?.text == "A message can include up to 8 skills.")
    }

    @Test func aComposerThatCannotSendOffersNoActions() async throws {
        let archived = try await conversation(chat: ["archived": true])
        defer { archived.stop() }
        #expect(archived.composer.projectActions.isEmpty)
    }

    @Test func aChatWithoutAProjectOffersNoActions() async throws {
        let fixture = try await conversation(chat: ["project_id": NSNull()])
        defer { fixture.stop() }
        #expect(fixture.composer.projectActions.isEmpty)
    }

    /// `chatProjectSkills` retries (`queries/chatProjectSkills.ts:26-29`).
    @Test func theProjectSkillListRetriesThreeTimesExceptOnAccessErrors() {
        func http(_ status: Int) -> APIError { .http(status: status, response: nil, body: nil) }
        #expect(retriesProjectSkills(0, http(500)))
        #expect(retriesProjectSkills(2, URLError(.timedOut)))
        #expect(!retriesProjectSkills(3, http(500)))
        #expect(!retriesProjectSkills(0, http(403)))
        #expect(!retriesProjectSkills(0, http(404)))
    }

    /// The selected project's actions, whether the page opened from All chats
    /// or from a project.
    @Test func newChatOffersTheSelectedProjectsActions() async throws {
        let projects = try capturedProjects()
        let other = projectSkills([("ship", true)])
        let service = ComposerSlashService(projectSkills: { _, _ in skills })

        let allChats = try NewChatFixture(projects: true, skills: service)
        try await allChats.start()
        defer { allChats.stop() }
        allChats.cache.setData(.chatProjectSkills(projectID: projects[0].id), as: [SkillMetadata].self) { _ in skills }
        #expect(allChats.model.projectActions.isEmpty)
        allChats.model.selectProject(projects[0])
        #expect(allChats.model.projectActions.map(\.name) == ["deploy", "triage"])
        allChats.model.invokeProjectAction("triage")
        #expect(allChats.model.chips == [.skill(source: .project, name: "triage")])

        let entry = try NewChatFixture(projects: true, skills: service, entryProject: projects[0])
        try await entry.start()
        defer { entry.stop() }
        entry.cache.setData(.chatProjectSkills(projectID: projects[0].id), as: [SkillMetadata].self) { _ in skills }
        entry.cache.setData(.chatProjectSkills(projectID: projects[1].id), as: [SkillMetadata].self) { _ in other }
        #expect(entry.model.projectActions.map(\.name) == ["deploy", "triage"])
        entry.model.selectProject(projects[1])
        #expect(entry.model.projectActions.map(\.name) == ["ship"])
        entry.model.selectProject(nil)
        #expect(entry.model.projectActions.isEmpty)
        entry.model.selectProject(projects[0])
        #expect(entry.model.projectActions.map(\.name) == ["deploy", "triage"])
    }

    /// The view observes the selected project's skills, restarting on a new
    /// pick; the earlier project's late answer shows nothing.
    @Test func aLateLoadForAnUnselectedProjectShowsNoActions() async throws {
        let projects = try capturedProjects()
        let first = projects[0].id
        let other = projectSkills([("ship", true)])
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (answered, answer) = AsyncStream<Void>.makeStream()
        defer {
            open.finish()
            answer.finish()
        }
        let fixture = try NewChatFixture(projects: true, skills: ComposerSlashService(
            projectSkills: { _, projectID in
                guard projectID == first else { return other }
                for await _ in gate { break }
                answer.yield()
                return skills
            },
            projects: { projects }
        ))
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.selectProject(projects[0])
        let firstLists = Task { await model.observeSlashQueries() }
        try await fixture.until { fixture.cache.state(.chatProjectSkills(projectID: first)).isFetching }
        model.selectProject(projects[1])
        firstLists.cancel()
        let lists = Task { await model.observeSlashQueries() }
        defer { lists.cancel() }
        try await fixture.until { model.projectActions.map(\.name) == ["ship"] }
        open.yield()
        for await _ in answered { break }
        await Task.yield()
        #expect(model.projectActions.map(\.name) == ["ship"])
    }
}
