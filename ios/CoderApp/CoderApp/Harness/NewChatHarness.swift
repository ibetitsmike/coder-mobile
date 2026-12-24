#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Screen 09 with the design's sample content
/// (`handoff/design/html/Agents-NewChat.html`): Platform API, no workspace,
/// the quota prompt, coderd-500.log, Plan first on, Sonnet 5.5 and two MCP
/// servers on.
@MainActor
enum NewChatHarness {
    /// Which organizations let the user create chats.
    enum Access {
        case granted
        case multiple
        /// None: the product denial.
        case none
        /// Only Data Science, not the project's Coder.
        case otherOrganization
        /// Only Data Science, with the project's organization not listed.
        case unlistedOrganization
    }

    /// "Debug with Coder Agents" on legacy-auth's failed build.
    enum DebugBuild {
        /// The build never answers: the spinner.
        case loading
        case ready
        /// A succeeded build: "Nothing to debug".
        case notFailed
        case loadFailed
    }

    /// `prompt` replaces the sample prompt and attachment, for the "/" menu
    /// screens.
    /// `inProject` composes on Platform API's page; it and `projectActions`
    /// give Platform API its action skills. `personalSkills` replaces the
    /// personal skills.
    static func model(
        prompt: String? = nil, inProject: Bool = false, projectActions: Bool = false, personalSkills: [SkillMetadata]? = nil,
        models catalog: OrganizationChatModelsResponse? = nil, setup: AgentSetupService = .member, access: Access = .granted,
        debug: DebugBuild? = nil, link: String? = nil, attachesWorkspace: Bool = false,
        startsWithMCPs: Bool = true, cache shared: QueryCache? = nil, createChat: (@Sendable (CreateChatRequest) async throws -> Chat)? = nil
    ) -> NewChatModel {
        let now = Date()
        func organization(_ id: String, _ name: String, _ displayName: String, icon: String = "", isDefault: Bool) -> Organization {
            AgentsHarness.decode(Organization.self, [
                "id": id, "name": name, "display_name": displayName, "icon": icon, "description": "",
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now), "is_default": isDefault,
                "default_org_member_roles": [],
            ])
        }
        let coder = organization(AgentsHarness.organizationID, "coder", "Coder", icon: "/icon/coder.svg", isDefault: true)
        let dataScience = organization("4d1e6a52-0000-4000-8000-0000000000d5", "data-science", "Data Science", icon: "/icon/jupyter.svg", isDefault: false)
        let research = organization("4d1e6a52-0000-4000-8000-0000000000e6", "research", "Research", isDefault: false)
        let organizations: [Organization] = switch access {
        case .granted: [coder]
        case .multiple: [coder, dataScience, research]
        case .none, .otherOrganization: [coder, dataScience]
        case .unlistedOrganization: [dataScience, research]
        }
        let permitted: [Organization] = switch access {
        case .granted, .multiple: organizations
        case .none: []
        case .otherOrganization, .unlistedOrganization: [dataScience]
        }
        let projects = AgentsHarness.sampleProjects()
        let models = catalog ?? ConversationHarness.modelCatalog(now: now)
        let servers = [mcpServer(1, "GitHub", now: now), mcpServer(2, "Linear", now: now)]
        let overrides = AgentsHarness.decode(UserChatPersonalModelOverridesResponse.self, [
            "enabled": false,
            "root": override("root"), "general": override("general"), "explore": override("explore"),
            "deployment_defaults": [
                "general": ["context": "general", "model_config_id": ""],
                "explore": ["context": "explore", "model_config_id": ""],
            ],
        ])
        let uploaded = AgentsHarness.decode(UploadChatFileResponse.self, ["id": UUID().uuidString])
        let workspaces = WorkspacesHarness.service(now: now)
        let service = NewChatService(
            organizations: { organizations },
            permittedOrganizations: { _ in
                // Long enough to see Refresh's progress.
                if access != .granted { try await Task.sleep(for: .seconds(2)) }
                return permitted
            },
            projects: { projects },
            workspaces: {
                guard attachesWorkspace else { return WorkspacesResponse(workspaces: [], count: 0) }
                return try await workspaces.workspaces("owner:me", 0, 0)
            },
            mcpServers: { $0 == coder.id ? servers : [] },
            models: { organizationID in
                var catalog = models
                for index in catalog.models.indices { catalog.models[index].organizationID = organizationID }
                return catalog
            },
            modelOverrides: { _ in overrides },
            uploadFile: { _, _, _, _ in uploaded },
            createChat: createChat ?? { _ in throw CancellationError() },
            uploadWorkspaceFile: { _, _, _, _, _ in throw CancellationError() },
            sendMessage: { _, _ in },
            archiveChat: { _ in },
            skills: skillService(
                projects: projects, now: now, personalSkills: personalSkills,
                projectSkills: inProject || projectActions ? ConversationHarness.projectActionSkills(now: now) : nil
            ),
            setup: setup,
            workspaceBuild: { _ in
                switch debug {
                case .loading?:
                    try await Task.sleep(for: .seconds(3600))
                    throw CancellationError()
                case .loadFailed?, nil:
                    throw URLError(.cannotConnectToHost)
                case .notFailed?:
                    return try await workspaces.workspace("jordan", "coder-dev-jordan").latestBuild
                case .ready?:
                    return try await workspaces.workspace("jordan", "legacy-auth").latestBuild
                }
            },
            workspaceBuildLogs: { try await workspaces.buildLogs($0) }
        )
        let cache = shared ?? QueryCache()
        cache.setData(.organizations, as: [Organization].self) { _ in organizations }
        if access != .granted {
            cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in permitted }
        }
        cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
        let storage = DraftStorage.inMemory()
        if !startsWithMCPs { storage.write("agents.selected-mcp-server-ids.\(coder.id)", "[]") }
        if attachesWorkspace { storage.write("agents.selected-workspace-id", WorkspacesHarness.coderDevWorkspaceID) }
        let model = NewChatModel(
            service: service, cache: cache, storage: storage, entryProject: inProject ? projects.first : nil,
            debugBuildID: debug == nil ? nil : "harness-debug-build",
            linkPrompt: link,
            dictationEngine: HarnessDictationEngine()
        )
        // Opened from a workspace or a link, not a project.
        if debug != nil || link != nil { return model }
        model.selectProject(projects.first)
        if let prompt {
            model.text = prompt
            return model
        }
        model.text = "The quota endpoint returns 500 when a user belongs to no groups. Reproduce it from the attached log, fix it, and add a regression test."
        model.isPlanFirst = true
        let logText = "level=error msg=\"quota: no groups\" status=500\n"
        let log = Data(logText.utf8)
        model.attach(name: "coderd-500.log", mediaType: "text/plain", size: log.count, textContent: logText) { _ in AttachmentBytes(data: log) }
        return model
    }

    static let linkPrompt = "Summarize my open pull requests and flag any with failing checks."
    static let linkPromptInvisible = "Summarize my open pull requests\u{200B} and flag any with failing checks."
    static let linkPromptLong = """
        Review the deployment's failing workspace builds from the last week.

        For each failure, find the template version, the provisioner stage that failed and the first error line. Group the failures by cause, then propose one fix per group with the files to change.

        Finish with a table of workspace, owner, cause and proposed fix.
        """

    /// The conversation sample's personal and organization skills, plus a
    /// project skill for Platform API.
    private static func skillService(projects: [ChatProject], now: Date, personalSkills: [SkillMetadata]?, projectSkills: [SkillMetadata]?) -> ComposerSlashService {
        func skills(_ rows: [(String, String)]) -> [SkillMetadata] {
            rows.enumerated().map { index, row in
                AgentsHarness.decode(SkillMetadata.self, [
                    "id": "skill-\(row.0)-\(index)", "name": row.0, "description": row.1, "enabled": true,
                    "action": false, "display_name": "", "model_invocable": true,
                    "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                ])
            }
        }
        let personal = personalSkills ?? skills([
            ("reviewer", "Review changed files for bugs, style issues and missing tests"),
            ("deploy", "Ship reviewed changes to the staging cluster"),
        ])
        let organization = skills([
            ("deploy", "Deploy with the organization release checklist"),
            ("release-notes", "Draft release notes from merged pull requests"),
        ])
        let project = projectSkills ?? skills([("migrate-db", "Write and check a database migration for this service")])
        let preferences = OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        return ComposerSlashService(
            userSkills: { personal },
            organizationSkills: { _ in organization },
            skillPreferences: { _ in preferences },
            projectSkills: { _, _ in project },
            projects: { projects }
        )
    }

    private static func mcpServer(_ n: Int, _ name: String, now: Date) -> MCPServerConfig {
        AgentsHarness.decode(MCPServerConfig.self, [
            "id": String(format: "6f1c2a0e-0000-4000-8000-0000000000e%d", n), "organization_id": AgentsHarness.organizationID,
            "display_name": name, "slug": name.lowercased(), "description": "", "icon_url": "",
            "transport": "streamable_http", "url": "https://mcp.example.com/\(name.lowercased())", "auth_type": "none",
            "availability": "default_on", "enabled": true, "model_intent": false, "allow_in_plan_mode": true,
            "auth_connected": true, "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
        ])
    }

    private static func override(_ context: String) -> [String: Any] {
        ["context": context, "mode": "chat_default", "model_config_id": "", "is_set": false]
    }
}

struct HarnessNewChat: View {
    @State private var model: NewChatModel

    init(
        prompt: String? = nil, inProject: Bool = false, projectActions: Bool = false, models: OrganizationChatModelsResponse? = nil,
        access: NewChatHarness.Access = .granted, debug: NewChatHarness.DebugBuild? = nil, attachesWorkspace: Bool = false
    ) {
        _model = State(initialValue: NewChatHarness.model(
            prompt: prompt, inProject: inProject, projectActions: projectActions, models: models, access: access, debug: debug, attachesWorkspace: attachesWorkspace
        ))
    }

    /// A prompt link's page; `edit` is typed after it opens.
    init(link: String, edit: String? = nil) {
        let model = NewChatHarness.model(link: link)
        if let edit { model.text += edit }
        _model = State(initialValue: model)
    }

    init(model: NewChatModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NewChatView(model: model, onClose: {}, onCreated: { _ in })
    }
}
#endif
