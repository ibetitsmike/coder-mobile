#if DEBUG
import CoderAuth
import CoderModels
import CoderNotifications
import Foundation
import PortsFeature
import QueryCache
import SettingsFeature
import SkillsKit
import UsageKit
import SwiftUI

/// Screens 17 and 18 with the design's sample settings
/// (`handoff/design/html/Agents-Settings.html`, `Agents-SettingsGeneral.html`).
@MainActor
enum SettingsHarness {
    static let organizationID = AgentsHarness.organizationID
    static let anthropicID = "6f1c2a0e-0000-4000-8000-0000000001a0"
    static let openAIID = "6f1c2a0e-0000-4000-8000-0000000001a1"
    static let modelIDs = (0..<3).map { String(format: "6f1c2a0e-0000-4000-8000-0000000001b%d", $0) }
    static let now = ProjectsHarness.now

    static func stamp(_ date: Date = now) -> String { AgentsHarness.stamp(date) }

    static func organizations() -> [Organization] { ProjectsHarness.organizations() }

    static func models() -> OrganizationChatModelsResponse {
        let rows: [(String, String, String, Bool, Int, Int)] = [
            (modelIDs[0], "claude-sonnet-5-5", "Sonnet 5.5", true, 200_000, 70),
            (modelIDs[1], "claude-opus-5", "Opus 5", false, 200_000, 70),
            (modelIDs[2], "gpt-5.5", "GPT-5.5", false, 400_000, 80),
        ]
        return AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": rows.map { id, model, name, isDefault, context, threshold in
                [
                    "id": id, "organization_id": organizationID,
                    "ai_provider_id": model.hasPrefix("gpt") ? openAIID : anthropicID,
                    "model": model, "display_name": name, "enabled": true, "is_default": isDefault,
                    "context_limit": context, "compression_threshold": threshold,
                    "reasoning_efforts": ["low", "medium", "high"],
                    "created_at": stamp(), "updated_at": stamp(),
                ] as [String: Any]
            },
            "providers": [(anthropicID, "anthropic", "Anthropic"), (openAIID, "openai", "OpenAI")].map { id, type, name in
                [
                    "id": id, "type": type, "display_name": name, "icon": "", "enabled": true, "has_api_key": true,
                    "has_user_api_key": false, "has_effective_api_key": true, "allow_user_api_key": true, "available": true,
                ] as [String: Any]
            },
            "unsupported_providers": [],
        ])
    }

    static func preferences() -> UserPreferenceSettings {
        AgentsHarness.decode(UserPreferenceSettings.self, [
            "thinking_display_mode": "always_collapsed", "shell_tool_display_mode": "auto",
            "code_diff_display_mode": "auto", "collapse_assistant_steps": true, "agent_chat_send_shortcut": "enter",
        ])
    }

    static let customPrompt = """
    Keep changes small and explain the root cause before the fix. Prefer table-driven Go tests. \
    Never push to main; open a draft pull request and wait for review. When a test is flaky, find the \
    race before you add a retry. Use the injected clock in tests, never time.Now(). Write commit \
    messages in the imperative mood and keep the subject under 72 characters.
    """

    static func overrides() -> UserChatPersonalModelOverridesResponse {
        func row(_ context: String, _ mode: String, _ model: String) -> [String: Any] {
            ["context": context, "mode": mode, "model_config_id": model, "is_set": mode != "deployment_default"]
        }
        return AgentsHarness.decode(UserChatPersonalModelOverridesResponse.self, [
            "enabled": true,
            "root": row("root", "model", modelIDs[0]),
            "general": row("general", "deployment_default", ""),
            "explore": row("explore", "deployment_default", ""),
            "deployment_defaults": [
                "general": ["context": "general", "model_config_id": modelIDs[1]],
                "explore": ["context": "explore", "model_config_id": ""],
            ],
        ])
    }

    static func providerKeys() -> [UserAIProviderKeyConfig] {
        func provider(_ id: String, _ type: String, _ name: String, user: Bool, shared: Bool, byok: Bool) -> [String: Any] {
            [
                "provider": ["id": id, "type": type, "name": type, "display_name": name, "icon": "", "enabled": true, "deleted": false],
                "has_user_api_key": user, "has_provider_api_key": shared, "byok_enabled": byok,
            ]
        }
        return AgentsHarness.decode([UserAIProviderKeyConfig].self, [
            provider(anthropicID, "anthropic", "Anthropic", user: true, shared: true, byok: true),
            provider(openAIID, "openai", "OpenAI", user: false, shared: false, byok: true),
        ])
    }

    static func mcpServers() -> [MCPServerConfig] {
        func server(_ n: Int, _ slug: String, _ name: String, icon: String = "", auth: String, connected: Bool) -> [String: Any] {
            [
                "id": String(format: "6f1c2a0e-0000-4000-8000-0000000001c%d", n), "organization_id": organizationID,
                "display_name": name, "slug": slug, "description": "", "icon_url": icon, "transport": "streamable_http",
                "url": "https://mcp.example.com/\(slug)", "auth_type": auth, "availability": "default_off",
                "enabled": true, "model_intent": false, "allow_in_plan_mode": false, "auth_connected": connected,
                "created_at": stamp(), "updated_at": stamp(),
            ]
        }
        return AgentsHarness.decode([MCPServerConfig].self, [
            server(0, "github", "GitHub", icon: "/icon/github.svg", auth: "oauth2", connected: true),
            server(1, "linear", "Linear", auth: "oauth2", connected: false),
            server(2, "docs", "Coder Docs", icon: "/icon/coder.svg", auth: "none", connected: false),
        ])
    }

    /// `manualOnly` skills have `model_invocable` off: agents use them only
    /// when someone invokes them.
    static func skills(_ names: [String], prefix: Int, manualOnly: Set<String> = []) -> [SkillMetadata] {
        names.enumerated().map { index, name in
            AgentsHarness.decode(SkillMetadata.self, [
                "id": String(format: "6f1c2a0e-0000-4000-8000-0000000%05d", prefix + index), "name": name,
                "description": "", "enabled": true, "display_name": "", "action": false,
                "model_invocable": !manualOnly.contains(name),
                "created_at": stamp(), "updated_at": stamp(now.addingTimeInterval(-Double(index) * 86_400)),
            ])
        }
    }

    /// The opened skill: its metadata with a description, and a short body.
    nonisolated static func detail(_ name: String, in skills: [SkillMetadata]) throws -> Skill {
        struct NotFound: Error {}
        guard var metadata = skills.first(where: { $0.name == name }) else { throw NotFound() }
        metadata.description = "Steps for \(name.replacingOccurrences(of: "-", with: " ")), run on request."
        let body = "1. Reproduce the problem and capture the failing output.\n2. Find the root cause before changing code.\n3. Summarize what changed and how it was verified."
        return Skill(metadata: metadata, content: "---\nname: \(name)\ndescription: \(metadata.description)\n---\n\n\(body)\n")
    }

    static func personalSkills() -> [SkillMetadata] {
        skills(["review-go", "flaky-tests", "release-notes", "sql-migrations", "api-docs", "triage"], prefix: 2000,
               manualOnly: ["flaky-tests"])
    }

    static func defaultOrganizationSkills() -> [SkillMetadata] {
        skills(["security-review", "incident-runbook"], prefix: 3000, manualOnly: ["incident-runbook"])
    }

    static let platformOrganizationID = "6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
    static let dataOrganizationID = "6f1c2a0e-0000-4000-8000-0000000001d0"

    /// Three member organizations for the Skills page's picker: Platform
    /// Team has no skill, so it shows the empty list.
    static func skillOrganizations() -> [Organization] {
        let rows: [(String, String, String)] = [
            (organizationID, "example-corp", "Example Corp"),
            (platformOrganizationID, "platform-team", "Platform Team"),
            (dataOrganizationID, "data-science", "Data Science"),
        ]
        return rows.map { id, name, display in
            AgentsHarness.decode(Organization.self, [
                "id": id, "name": name, "display_name": display, "icon": "", "description": "",
                "created_at": stamp(), "updated_at": stamp(),
                "is_default": id == organizationID, "default_org_member_roles": [],
            ])
        }
    }

    static func skillOrganizationService() -> AgentSettingsService {
        service(organizations: skillOrganizations(), organizationSkills: [
            platformOrganizationID: [],
            dataOrganizationID: skills(["notebook-hygiene", "dataset-review"], prefix: 3100),
        ])
    }

    /// `organizationSkills` replaces the default list for those organizations.
    static func service(
        organizations: [Organization] = organizations(),
        organizationSkills: [String: [SkillMetadata]] = [:],
        models: OrganizationChatModelsResponse = models(),
        providerKeys keys: [UserAIProviderKeyConfig] = providerKeys()
    ) -> AgentSettingsService {
        struct Offline: Error {}
        let preferences = preferences()
        let overrides = overrides()
        let servers = mcpServers()
        let personal = personalSkills()
        let organization = defaultOrganizationSkills()
        let organizationLists = organizationSkills
        let thresholds = AgentsHarness.decode(UserChatCompactionThresholds.self, [
            "thresholds": [["model_config_id": modelIDs[2], "threshold_percent": 60]],
        ])
        let prompt = customPrompt
        let disconnected = AgentsHarness.decode(MCPServerOAuth2DisconnectResponse.self, ["token_revoked": true])
        let skillPreferences = AgentsHarness.decode(OrganizationSkillPreferences.self, [
            "members_can_disable_skills": true, "all_skills_disabled": false, "disabled_skill_ids": [],
        ])
        return AgentSettingsService(
            organizations: { organizations },
            memberOrganizationIDs: { organizations.map(\.id) },
            permissions: { AgentSettingsPermissions(editDeploymentConfig: false, anyChatModelConfig: false) },
            preferences: { preferences },
            updatePreferences: { _ in preferences },
            customPrompt: { UserChatCustomPrompt(customPrompt: prompt) },
            updateCustomPrompt: { UserChatCustomPrompt(customPrompt: $0) },
            chatModels: { _ in models },
            personalOverrides: { _ in overrides },
            updatePersonalOverride: { _, _, _ in },
            compactionThresholds: { thresholds },
            updateCompactionThreshold: { _, _ in },
            deleteCompactionThreshold: { _ in },
            organizationModelOverrides: { _ in ChatModelOverridesResponse(overrides: []) },
            providerKeys: { keys },
            saveProviderKey: { _, _ in },
            removeProviderKey: { _ in },
            mcpServers: { _ in servers },
            disconnectMCPServer: { _ in disconnected },
            mcpConnectSession: { _, _ in throw Offline() },
            personalSkills: SkillsScope(
                list: { personal },
                detail: { try detail($0, in: personal) },
                create: { _ in throw Offline() },
                update: { _, _ in throw Offline() },
                remove: { _ in throw Offline() }
            ),
            organizationSkills: { organizationLists[$0] ?? organization },
            organizationSkill: { id, name in try detail(name, in: organizationLists[id] ?? organization) },
            skillPreferences: { _ in skillPreferences },
            updateSkillPreferences: { _, _ in skillPreferences }
        )
    }

    static func model(service: AgentSettingsService = service()) -> AgentSettingsModel {
        AgentSettingsModel(cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!)
    }
}

/// Screen 17 inside the real tab bar; with `section`, that section pushed.
struct HarnessSettings: View {
    var section: AgentSettingsSection?
    var route: SettingsView.Route? = nil
    var notifications = HarnessFixtures.notificationSettings
    var usage: UsageIndicatorModel? = nil
    var unlockMethod: UnlockMethod = .biometry(.faceID)
    var proxies: WorkspaceProxyModel? = nil
    var inbox: InboxModel? = nil
    var workspaceSchedule: (() -> AnyView)? = nil
    var automations: (() -> AnyView)? = nil
    @State private var requireBiometry = true
    @State private var keepsChats = true
    @State private var agents: AgentSettingsModel
    @State private var path: [SettingsView.Route] = []

    init(
        section: AgentSettingsSection? = nil,
        route: SettingsView.Route? = nil,
        notifications: NotificationSettingsModel = HarnessFixtures.notificationSettings,
        usage: UsageIndicatorModel? = nil,
        unlockMethod: UnlockMethod = .biometry(.faceID),
        proxies: WorkspaceProxyModel? = nil,
        inbox: InboxModel? = nil,
        workspaceSchedule: (() -> AnyView)? = nil,
        automations: (() -> AnyView)? = nil,
        service: AgentSettingsService = SettingsHarness.service()
    ) {
        self.proxies = proxies
        self.inbox = inbox
        self.workspaceSchedule = workspaceSchedule
        self.automations = automations
        self.section = section
        self.route = route
        self.notifications = notifications
        self.usage = usage
        self.unlockMethod = unlockMethod
        _agents = State(initialValue: SettingsHarness.model(service: service))
    }

    var body: some View {
        TabView(selection: .constant(2)) {
            Tab("Agents", image: "coder.agents", value: 0) { Color.clear }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) {
                NavigationStack(path: $path) {
                    SettingsView(
                        account: HarnessFixtures.accounts[0],
                        accounts: HarnessFixtures.accounts,
                        agents: agents,
                        notifications: notifications,
                        usage: usage,
                        proxies: proxies,
                        inbox: inbox,
                        workspaceSchedule: workspaceSchedule,
                        automations: automations,
                        onOpenInboxLink: { InboxHarness.log.info("open \(String(describing: $0), privacy: .public)") },
                        onOpenNotificationSettings: { path.append(.notifications) },
                        isConnected: true,
                        unlockMethod: unlockMethod,
                        requireBiometry: $requireBiometry,
                        keepsChats: $keepsChats,
                        onSelectAccount: { _ in }, onAddDeployment: {}, onRemoveAccount: { _ in }, onSignOut: {}
                    )
                }
            }
            .badge(inbox?.badgeLabel.map { Text(verbatim: $0) })
        }
        .onAppear {
            if path.isEmpty, let push = route ?? section.map({ SettingsView.Route.agents($0) }) {
                path = [push]
            }
        }
    }
}

/// The Skills page with one skill's editor open: a personal skill to edit,
/// or an organization skill to view.
struct HarnessSkillEditor: View {
    enum Kind { case personal, organization }

    let kind: Kind
    @State private var editor: SkillEditorModel?

    var body: some View {
        HarnessSettings(section: .skills)
            .sheet(item: $editor) { SkillEditorView(model: $0) }
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                editor = makeEditor()
            }
    }

    private func makeEditor() -> SkillEditorModel {
        let service = SettingsHarness.service()
        switch kind {
        case .personal:
            let list = SkillsListModel(kind: .personal, scope: service.personalSkills, canEdit: true)
            return list.makeEditor(for: SettingsHarness.personalSkills()[1])
        case .organization:
            let organization = OrganizationSkillsModel(cache: QueryCache(), service: service)
            let skill = SettingsHarness.defaultOrganizationSkills()[1]
            return organization.list(for: SettingsHarness.organizations()[0]).makeEditor(for: skill)
        }
    }
}
#endif
