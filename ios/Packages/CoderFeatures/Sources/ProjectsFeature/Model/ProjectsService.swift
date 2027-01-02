import CoderAPI
import CoderModels
import Foundation
import SkillsKit

/// The requests behind the project screens (docs/06 section 7), as closures
/// so the screen harness and tests run without a network.
public struct ProjectsService: Sendable {
    public var projects: @Sendable () async throws -> [ChatProject]
    public var organizations: @Sendable () async throws -> [Organization]
    public var entitlements: @Sendable () async throws -> Entitlements
    /// One page of a project's chats: `GET /api/v2/chats` with `project_id`,
    /// `limit=50` and the list `q` (`queries/chats.ts:1398-1423`).
    public var chats: @Sendable (_ projectID: String, _ q: String, _ offset: Int) async throws -> [Chat]
    /// The chat search of the chat list, `limit=50` and `q`, with `project_id`.
    public var search: @Sendable (_ projectID: String, _ q: String) async throws -> [Chat]
    /// An organization's automations. Empty where the deployment has none.
    public var automations: @Sendable (_ organizationID: String) async throws -> [Automation]
    /// `getChatCost` for a chat's cost tree.
    public var cost: @Sendable (_ rootChatID: String) async throws -> ChatCost
    public var create: @Sendable (_ organizationID: String, CreateChatProjectRequest) async throws -> ChatProject
    public var update: @Sendable (ChatProject, UpdateChatProjectRequest) async throws -> ChatProject
    public var delete: @Sendable (ChatProject) async throws -> Void
    public var instructions: @Sendable (ChatProject) async throws -> ChatProjectInstructions
    public var updateInstructions: @Sendable (ChatProject, _ instructions: String) async throws -> ChatProjectInstructions
    public var deleteInstructions: @Sendable (ChatProject) async throws -> Void
    public var acl: @Sendable (ChatProject) async throws -> ChatProjectACL
    public var updateACL: @Sendable (ChatProject, UpdateChatProjectACL) async throws -> Void
    public var members: @Sendable (_ organizationID: String) async throws -> [OrganizationMemberWithUserData]
    public var groups: @Sendable (_ organizationID: String) async throws -> [Group]
    /// The skill endpoints under one project (`api.ts:3350-3404`).
    public var skills: @Sendable (ChatProject) -> SkillsScope

    public init(
        projects: @escaping @Sendable () async throws -> [ChatProject],
        organizations: @escaping @Sendable () async throws -> [Organization],
        entitlements: @escaping @Sendable () async throws -> Entitlements = { .unlicensed },
        chats: @escaping @Sendable (String, String, Int) async throws -> [Chat] = { _, _, _ in [] },
        search: @escaping @Sendable (String, String) async throws -> [Chat] = { _, _ in [] },
        automations: @escaping @Sendable (String) async throws -> [Automation] = { _ in [] },
        cost: @escaping @Sendable (String) async throws -> ChatCost = { _ in throw URLError(.unsupportedURL) },
        create: @escaping @Sendable (String, CreateChatProjectRequest) async throws -> ChatProject = { _, _ in throw URLError(.unsupportedURL) },
        update: @escaping @Sendable (ChatProject, UpdateChatProjectRequest) async throws -> ChatProject = { _, _ in throw URLError(.unsupportedURL) },
        delete: @escaping @Sendable (ChatProject) async throws -> Void = { _ in throw URLError(.unsupportedURL) },
        instructions: @escaping @Sendable (ChatProject) async throws -> ChatProjectInstructions = { _ in throw URLError(.unsupportedURL) },
        updateInstructions: @escaping @Sendable (ChatProject, String) async throws -> ChatProjectInstructions = { _, _ in throw URLError(.unsupportedURL) },
        deleteInstructions: @escaping @Sendable (ChatProject) async throws -> Void = { _ in throw URLError(.unsupportedURL) },
        acl: @escaping @Sendable (ChatProject) async throws -> ChatProjectACL = { _ in throw URLError(.unsupportedURL) },
        updateACL: @escaping @Sendable (ChatProject, UpdateChatProjectACL) async throws -> Void = { _, _ in throw URLError(.unsupportedURL) },
        members: @escaping @Sendable (String) async throws -> [OrganizationMemberWithUserData] = { _ in [] },
        groups: @escaping @Sendable (String) async throws -> [Group] = { _ in [] },
        skills: @escaping @Sendable (ChatProject) -> SkillsScope = { _ in
            SkillsScope(
                list: { [] },
                detail: { _ in throw URLError(.unsupportedURL) },
                create: { _ in throw URLError(.unsupportedURL) },
                update: { _, _ in throw URLError(.unsupportedURL) },
                remove: { _ in throw URLError(.unsupportedURL) }
            )
        }
    ) {
        self.projects = projects
        self.organizations = organizations
        self.entitlements = entitlements
        self.chats = chats
        self.search = search
        self.automations = automations
        self.cost = cost
        self.create = create
        self.update = update
        self.delete = delete
        self.instructions = instructions
        self.updateInstructions = updateInstructions
        self.deleteInstructions = deleteInstructions
        self.acl = acl
        self.updateACL = updateACL
        self.members = members
        self.groups = groups
        self.skills = skills
    }

    public static func live(client: APIClient) -> ProjectsService {
        ProjectsService(
            projects: { try await client.send(API.getChatProjects()) },
            organizations: { try await client.send(API.getOrganizations()) },
            entitlements: { try await client.getEntitlements() },
            chats: { projectID, q, offset in
                try await client.send(API.getChats(limit: ChatProjectPageLimit, offset: offset, q: q, projectID: projectID))
            },
            search: { projectID, q in
                try await client.send(API.getChats(limit: ProjectChatSearch.limit, q: q, projectID: projectID))
            },
            automations: { organizationID in
                do {
                    return try await client.send(API.getAutomations(organizationID: organizationID, filter: AutomationFilter())).automations
                } catch let error as APIError where error.status == 404 {
                    // The server is older or has turned the experiment off (DECISIONS P85).
                    return []
                }
            },
            cost: { try await client.send(API.getChatCost(chatID: $0)) },
            create: { organizationID, request in
                try await client.send(API.createChatProject(organizationID: organizationID, request: request))
            },
            update: { project, request in
                try await client.send(API.updateChatProject(organizationID: project.organizationID, projectID: project.id, request: request))
            },
            delete: { project in
                _ = try await client.send(API.deleteChatProject(organizationID: project.organizationID, projectID: project.id))
            },
            instructions: { project in
                try await client.send(API.getChatProjectInstructions(organizationID: project.organizationID, projectID: project.id))
            },
            updateInstructions: { project, instructions in
                try await client.send(API.updateChatProjectInstructions(
                    organizationID: project.organizationID,
                    projectID: project.id,
                    request: UpdateChatProjectInstructionsRequest(instructions: instructions)
                ))
            },
            deleteInstructions: { project in
                _ = try await client.send(API.deleteChatProjectInstructions(organizationID: project.organizationID, projectID: project.id))
            },
            acl: { project in
                try await client.send(API.getChatProjectACL(organizationID: project.organizationID, projectID: project.id))
            },
            updateACL: { project, request in
                _ = try await client.send(API.updateChatProjectACL(
                    organizationID: project.organizationID, projectID: project.id, request: request
                ))
            },
            members: { try await client.send(API.getOrganizationPaginatedMembers(organization: $0, limit: 0)).members },
            groups: { try await client.send(API.getGroupsByOrganization(organization: $0)) },
            skills: { project in
                let organizationID = project.organizationID
                let projectID = project.id
                return SkillsScope(
                    list: { try await client.send(API.getChatProjectSkills(organizationID: organizationID, projectID: projectID)) },
                    detail: { name in
                        try await client.send(API.getChatProjectSkill(organizationID: organizationID, projectID: projectID, name: name))
                    },
                    create: { request in
                        try await client.send(API.createChatProjectSkill(
                            organizationID: organizationID, projectID: projectID, request: request
                        ))
                    },
                    update: { name, request in
                        try await client.send(API.updateChatProjectSkill(
                            organizationID: organizationID, projectID: projectID, name: name, request: request
                        ))
                    },
                    remove: { name in
                        _ = try await client.send(API.deleteChatProjectSkill(organizationID: organizationID, projectID: projectID, name: name))
                    }
                )
            }
        )
    }
}

/// The project chat page size (`queries/chats.ts:1398-1423`).
let ChatProjectPageLimit = 50

/// A 403 response.
func isForbidden(_ error: (any Error)?) -> Bool {
    (error as? APIError)?.status == 403
}
