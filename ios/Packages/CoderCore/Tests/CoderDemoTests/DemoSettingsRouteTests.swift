import CoderAPI
import CoderDemo
import CoderModels
import Foundation
import Testing

@Suite struct DemoSettingsRouteTests {
    private let server: DemoServer
    private let client: APIClient

    init() throws {
        server = try DemoServer(pacing: .immediate)
        client = server.makeClient()
    }

    private func organizationID() async throws -> String {
        try #require(try await client.send(API.getAuthenticatedUser()).organizationIDs.first)
    }

    @Test func clearingFavoritesPreservesOverviewOrder() async throws {
        let initial = try await client.send(API.getUserPreferenceSettings())
        #expect(initial.favoriteModelIDs == [])
        #expect(initial.chatOverviewSectionOrder == [])
        let order = ["pull_requests", "repositories"]
        _ = try await client.send(API.updateUserPreferenceSettings(request: .init(chatOverviewSectionOrder: order)))
        let starred = try await client.send(API.updateUserPreferenceSettings(request: .init(favoriteModelIDs: ["abc"])))
        #expect(starred.favoriteModelIDs == ["abc"])
        #expect(starred.chatOverviewSectionOrder == order)
        _ = try await client.send(API.updateUserPreferenceSettings(request: .init(favoriteModelIDs: [])))
        let saved = try await client.send(API.getUserPreferenceSettings())
        #expect(saved.favoriteModelIDs == [])
        #expect(saved.chatOverviewSectionOrder == order)
    }

    @Test func aMembersSettingsReadsDecode() async throws {
        let organization = try await organizationID()
        let spend = try await client.send(API.getUserAISpend())
        #expect(spend.currentSpendMicros < (spend.effectiveBudget?.spendLimitMicros ?? 0))
        #expect(spend.periodStart.date < Date() && Date() < spend.periodEnd.date)
        let byOrganization = try await client.send(API.getUserOrganizationsAISpend())
        #expect(byOrganization.organizations.map(\.organization.id) == [organization])
        #expect(byOrganization.organizationID == organization)
        #expect(byOrganization.periodEnd == spend.periodEnd)
        let models = try await client.send(API.getChatModels(organizationID: organization))
        #expect(try await client.send(API.getChatModel(organizationID: organization, modelID: models.models[0].id)) == models.models[0])
        #expect(try await client.send(API.getAIProviders()).map(\.id) == models.providers.map(\.id))
        #expect(try await client.send(API.getUserAIProviderKeyConfigs()).map(\.byokEnabled) == [false])
        #expect(try await client.send(API.getOrganizationChatModelOverrides(organizationID: organization)).overrides.isEmpty)
        #expect(try await client.send(API.getMCPServerConfigs(organizationID: organization)).isEmpty)
        #expect(try await client.send(API.getOrganizationSkills(organizationID: organization)).isEmpty)
        #expect(try await client.send(API.getInboxNotifications()).notifications.count == 5)
        #expect(server.unservedRoutes.isEmpty)
    }

    /// `Notifier.inboxTemplates`.
    private static let alertTemplates = [
        "381df2a9-c0c0-4749-420f-80a9280c66f9", "2faeee0f-26cb-4e96-821c-85ccb9f71513", "39b1e189-c857-4b0c-877a-511144c18516",
    ]

    @Test func inboxListReturnsFixtures() async throws {
        let page = try await client.send(API.getInboxNotifications())
        #expect(page.unreadCount == 3)
        #expect(page.notifications.map(\.isRead) == [false, false, false, true, true])
        #expect(page.notifications.map(\.createdAt) == page.notifications.map(\.createdAt).sorted(by: >))
        #expect(page.notifications.allSatisfy { !$0.actions.isEmpty })
        let older = try await client.send(API.getInboxNotifications(startingBefore: page.notifications[2].id))
        #expect(older.notifications.map(\.id) == page.notifications.suffix(2).map(\.id))
        let alerts = try await client.send(API.getInboxNotifications(templates: Self.alertTemplates, readStatus: "unread"))
        #expect(alerts.notifications.map(\.id) == page.notifications.prefix(2).map(\.id))
    }

    @Test func readStatusMutatesState() async throws {
        let first = try #require(try await client.send(API.getInboxNotifications()).notifications.first)
        let read = try await client.send(API.updateInboxNotificationReadStatus(id: first.id, isRead: true))
        #expect(read.notification.isRead)
        #expect(read.unreadCount == 2)
        let unread = try await client.send(API.updateInboxNotificationReadStatus(id: first.id, isRead: false))
        #expect(!unread.notification.isRead)
        #expect(unread.unreadCount == 3)
        #expect(try await client.send(API.getInboxNotifications()).notifications.first == unread.notification)
        await #expect(throws: APIError.self) {
            try await client.send(API.updateInboxNotificationReadStatus(id: "00000000-0000-0000-0000-000000000000", isRead: true))
        }
    }

    @Test func markAllMutatesState() async throws {
        _ = try await client.send(API.markAllInboxNotificationsAsRead())
        let page = try await client.send(API.getInboxNotifications())
        #expect(page.unreadCount == 0)
        #expect(page.notifications.allSatisfy { $0.isRead })
        #expect(server.unservedRoutes.isEmpty)
    }

    @Test func preferencesAndThePromptRoundTrip() async throws {
        var update = UpdateUserPreferenceSettingsRequest()
        update.thinkingDisplayMode = .preview
        let updated = try await client.send(API.updateUserPreferenceSettings(request: update))
        #expect(updated.thinkingDisplayMode == .preview)
        #expect(updated.agentChatSendShortcut == .enter)
        #expect(try await client.send(API.getUserPreferenceSettings()) == updated)

        #expect(try await client.send(API.getUserChatCustomPrompt()).customPrompt.isEmpty)
        let prompt = UserChatCustomPrompt(customPrompt: "Answer in short sentences.")
        #expect(try await client.send(API.updateUserChatCustomPrompt(request: prompt)) == prompt)
        #expect(try await client.send(API.getUserChatCustomPrompt()) == prompt)
    }

    @Test func aDefaultScheduleIsKept() async throws {
        #expect(try await client.send(API.getUserDefaultWorkspaceSchedule()) == ["autostart_schedule": .string("")])
        let before = try await client.send(API.getWorkspaces(q: "", limit: 0, offset: 0))
        let body: [String: JSONValue] = [
            "autostart_schedule": .string("CRON_TZ=UTC 30 9 * * 1-5"),
            "ttl_ms": .number(28_800_000),
            "later": .bool(true)
        ]
        #expect(try await client.send(API.updateUserDefaultWorkspaceSchedule(body)) == body)
        #expect(try await client.send(API.getUserDefaultWorkspaceSchedule()) == body)
        let after = try await client.send(API.getWorkspaces(q: "", limit: 0, offset: 0))
        #expect(after.workspaces == before.workspaces)
    }

    @Test func aDefaultScheduleAppliesToTheWorkspaces() async throws {
        let before = try await client.send(API.getWorkspaces(q: "", limit: 0, offset: 0))
        let first = before.workspaces[0]
        let schedule = "CRON_TZ=UTC 30 9 * * 1-5"
        let body: [String: JSONValue] = [
            "autostart_schedule": .string(schedule),
            "ttl_ms": .number(28_800_000),
            "apply_to_existing_workspaces": .bool(true),
            "excluded_workspace_ids": .array([.string(first.id)])
        ]
        _ = try await client.send(API.updateUserDefaultWorkspaceSchedule(body))
        let after = try await client.send(API.getWorkspaces(q: "", limit: 0, offset: 0))
        #expect(after.workspaces.count > 1)
        #expect(after.workspaces[0] == first)
        for workspace in after.workspaces.dropFirst() {
            #expect(workspace.autostartSchedule == schedule)
            #expect(workspace.ttlMs == 28_800_000)
        }
    }

    @Test func compactionThresholdsAndOverridesRoundTrip() async throws {
        let organization = try await organizationID()
        let model = try await client.send(API.getChatModels(organizationID: organization)).models[1].id
        #expect(try await client.send(API.getUserChatCompactionThresholds()).thresholds.isEmpty)
        let set = try await client.send(API.updateUserChatCompactionThreshold(
            modelID: model, request: UpdateUserChatCompactionThresholdRequest(thresholdPercent: 60)
        ))
        #expect(try await client.send(API.getUserChatCompactionThresholds()).thresholds == [set])
        _ = try await client.send(API.deleteUserChatCompactionThreshold(modelID: model))
        #expect(try await client.send(API.getUserChatCompactionThresholds()).thresholds.isEmpty)

        let before = try await client.send(API.getUserChatPersonalModelOverrides(organizationID: organization))
        #expect(before.root.mode == .chatDefault && !before.root.isSet)
        #expect(before.general.mode == .deploymentDefault)
        _ = try await client.send(API.updateUserChatPersonalModelOverride(
            organizationID: organization, context: .general,
            request: UpdateUserChatPersonalModelOverrideRequest(mode: .model, modelConfigID: model, reasoningEffort: "high")
        ))
        let after = try await client.send(API.getUserChatPersonalModelOverrides(organizationID: organization))
        #expect(after.general == ChatPersonalModelOverride(
            context: .general, mode: .model, modelConfigID: model, reasoningEffort: "high", isSet: true
        ))
        #expect(after.root == before.root)
        let refused = APIErrorResponse(message: "deployment_default is not supported for root personal model overrides.")
        await #expect(throws: APIError.http(status: 400, response: refused, body: nil)) {
            try await client.send(API.updateUserChatPersonalModelOverride(
                organizationID: organization, context: .root,
                request: UpdateUserChatPersonalModelOverrideRequest(mode: .deploymentDefault, modelConfigID: "", reasoningEffort: nil)
            ))
        }
    }

    @Test func personalSkillsRoundTrip() async throws {
        let organization = try await organizationID()
        let listed = try await client.send(API.getUserSkills(user: "me"))
        #expect(listed.map(\.name) == ["release-notes"])
        let skill = try await client.send(API.getUserSkillByName(user: "me", name: "release-notes"))
        #expect(try SkillMarkdown.parse(skill.content).name == "release-notes")

        let content = SkillMarkdown.build(SkillFormValues(name: "triage", description: "Sort new issues.", body: "Label each issue."))
        let created = try await client.send(API.createUserSkill(user: "me", request: CreateSkillRequest(content: content)))
        #expect(created.metadata.name == "triage")
        #expect(created.metadata.description == "Sort new issues.")
        let exists = APIErrorResponse(message: "A skill with that name already exists.")
        await #expect(throws: APIError.http(status: 409, response: exists, body: nil)) {
            try await client.send(API.createUserSkill(user: "me", request: CreateSkillRequest(content: content)))
        }
        var update = UpdateSkillRequest()
        update.enabled = false
        #expect(try await client.send(API.updateUserSkill(user: "me", name: "triage", request: update)).metadata.enabled == false)
        _ = try await client.send(API.deleteUserSkill(user: "me", name: "triage"))
        #expect(try await client.send(API.getUserSkills(user: "me")).map(\.name) == ["release-notes"])

        var preferences = UpdateOrganizationSkillPreferencesRequest()
        preferences.skills = [skill.id: false]
        let disabled = try await client.send(API.updateOrganizationSkillPreferences(organizationID: organization, request: preferences))
        #expect(disabled.disabledSkillIDs == [skill.id])
        #expect(try await client.send(API.getOrganizationSkillPreferences(organizationID: organization)) == disabled)
    }

    @Test func projectsRoundTrip() async throws {
        let organization = try await organizationID()
        let projects = try await client.send(API.getChatProjects())
        #expect(projects.map(\.name) == ["Storefront", "Mobile app", "Design system"])
        let user = try await client.send(API.getAuthenticatedUser())
        #expect(projects.map { $0.ownerID == user.id } == [true, true, false])
        #expect(projects.map(\.permissions.update) == [true, true, false])
        #expect(projects.allSatisfy { !$0.permissions.share })
        // Each project's icon is bundled, and fetched without leaving the process.
        for project in projects where !project.icon.isEmpty {
            let url = try #require(IconURL.resolve(project.icon, deployment: DemoServer.baseURL))
            let icon = try await ImageFetcher.live(client: client).fetchSameOrigin(url)
            #expect(icon.starts(with: [0x89, 0x50, 0x4E, 0x47]) || icon.starts(with: Data("<svg".utf8)))
        }
        let storefront = projects[0]
        let instructions = try await client.send(API.getChatProjectInstructions(organizationID: organization, projectID: storefront.id))
        #expect(instructions.instructions.contains("go test"))
        let storefrontACL = try await client.send(API.getChatProjectACL(organizationID: organization, projectID: storefront.id))
        #expect(storefrontACL.users.isEmpty && storefrontACL.groups.map(\.id) == [organization])
        #expect((storefront.memberCount, storefront.groupCount, storefront.sharedWithEveryone) == (1, 1, true))
        let shared = projects[2]
        let sharedACL = try await client.send(API.getChatProjectACL(organizationID: organization, projectID: shared.id))
        #expect(sharedACL.owner.id == shared.ownerID && sharedACL.users.map(\.id) == [user.id])
        #expect(shared.memberCount == 1 + sharedACL.users.count)
        do {
            _ = try await client.send(API.deleteChatProject(organizationID: organization, projectID: shared.id))
            Issue.record("Deleting another user's project succeeded.")
        } catch let error as APIError {
            #expect(error.status == 403)
        }
        #expect(try await client.send(API.getChatProjectSkills(organizationID: organization, projectID: storefront.id)).isEmpty)

        let created = try await client.send(API.createChatProject(
            organizationID: organization, request: CreateChatProjectRequest(name: "Docs", description: "The documentation site.")
        ))
        #expect(created.name == "Docs")
        var rename = UpdateChatProjectRequest()
        rename.name = "Docs site"
        #expect(try await client.send(API.updateChatProject(organizationID: organization, projectID: created.id, request: rename)).name == "Docs site")
        let written = try await client.send(API.updateChatProjectInstructions(
            organizationID: organization, projectID: created.id, request: UpdateChatProjectInstructionsRequest(instructions: "Use plain words.")
        ))
        #expect(written.updatedBy?.username == "demo")
        let content = SkillMarkdown.build(SkillFormValues(name: "publish", description: "Publish the site.", body: "Run the build."))
        let skill = try await client.send(API.createChatProjectSkill(
            organizationID: organization, projectID: created.id, request: CreateSkillRequest(content: content)
        ))
        #expect(try await client.send(API.getChatProjectSkills(organizationID: organization, projectID: created.id)) == [skill.metadata])

        // Deleting a project leaves its chats in no project.
        let inProject = try await client.send(API.getChats(limit: 50, offset: 0, q: "archived:false", projectID: storefront.id))
        #expect(inProject.isEmpty == false)
        _ = try await client.send(API.deleteChatProject(organizationID: organization, projectID: storefront.id))
        #expect(try await client.send(API.getChatProjects()).map(\.name) == ["Mobile app", "Design system", "Docs site"])
        #expect(try await client.send(API.getChat(chatID: inProject[0].id)).projectID == nil)
        #expect(server.unservedRoutes.isEmpty)
    }

    @Test func projectSummariesAndPins() async throws {
        let organization = try await organizationID()
        let projects = try await client.send(API.getChatProjects())
        let storefront = projects[0].id, mobile = projects[1].id
        var summaries = try await client.send(API.getChatProjectSummaries())
        #expect(summaries.map(\.projectID) == projects.map(\.id))
        #expect(summaries[2].ownChatCount == 0 && summaries[2].lastActivityAt == nil)
        #expect(summaries[0].ownChatCount == 2)
        #expect(summaries[0].ownUnreadCount == 1)
        #expect(!summaries[0].pinned)
        #expect(summaries[1].pinned && summaries[1].pinOrder == 1)

        _ = try await client.send(API.pinChatProject(organizationID: organization, projectID: storefront))
        summaries = try await client.send(API.getChatProjectSummaries())
        #expect(summaries.map(\.pinOrder) == [2, 1, 0])
        _ = try await client.send(API.reorderChatProjectPins(ReorderChatProjectPinsRequest(projectIDs: [storefront])))
        summaries = try await client.send(API.getChatProjectSummaries())
        #expect(summaries.map(\.pinOrder) == [1, 2, 0])
        _ = try await client.send(API.unpinChatProject(organizationID: organization, projectID: mobile))
        summaries = try await client.send(API.getChatProjectSummaries())
        #expect(summaries.map(\.pinned) == [true, false, false])
        #expect(summaries[1].pinOrder == 0)
        #expect(server.unservedRoutes.isEmpty)
    }
}
