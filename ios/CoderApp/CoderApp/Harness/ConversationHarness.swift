#if DEBUG
import AgentsFeature
import CoderModels
import CoderRealtime
import CoderVoice
import ConversationFeature
import DesignKit
import Foundation
import QueryCache
import SwiftUI

/// Screen 10 with the design's sample turn (`handoff/design/html/Agents-Conversation.html`).
@MainActor
enum ConversationHarness {
    static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 2)

    /// `queued` adds the design's after-turn message (screen 10); screens
    /// 29 and 30 show none. `idle` ends the turn: the chat waits and nothing
    /// streams.
    /// A cache whose preferences fold the agent's steps (docs/07 section 4.4).
    /// Its display modes are the harness `context`'s, so the screens match
    /// the design.
    static func collapsedStepsCache() -> QueryCache {
        let cache = QueryCache()
        cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in
            UserPreferenceSettings(
                thinkingDisplayMode: .auto, shellToolDisplayMode: .auto, codeDiffDisplayMode: .alwaysCollapsed,
                collapseAssistantSteps: true, agentChatSendShortcut: .enter
            )
        }
        return cache
    }

    /// `collapsesSteps` folds the running turn into a live working block.
    /// `skills` puts a skill and a file reference in the first prompt and a
    /// skill in the queued message.
    /// `entitlements` holds the stream while they report the AI Gateway off.
    /// `undecodableStream` replays an update that never decodes until the
    /// stream stops.
    static func model(
        queued: Bool = true, idle: Bool = false, collapsesSteps: Bool = false, skills: Bool = false, inProject: Bool = false,
        context: [String: Any]? = nil, contextRefresh: HarnessContextRefresh? = nil, estimated: Bool = false,
        entitlements: (@Sendable () async throws -> Entitlements)? = nil, cache shared: QueryCache? = nil,
        capacity: HarnessCapacityQueue? = nil, chatExtra: [String: Any] = [:], usage: [String: Any]? = nil,
        undecodableStream: Bool = false, title: String = "Fix flaky provisioner test", parent: Chat? = nil
    ) -> ConversationModel {
        let now = Date()
        var extra: [String: Any] = inProject ? ["project_id": AgentsHarness.projectIDs[0]] : [:]
        extra.merge(chatExtra) { $1 }
        if let context { extra["context"] = context }
        if capacity != nil { extra["queued_for_capacity"] = true }
        let chat = AgentsHarness.chat(
            2, title, status: idle ? "waiting" : "running", ago: 10, now: now,
            extra: extra
        )
        extra["context"] = ["dirty": false]
        let refreshedChat = AgentsHarness.chat(
            2, title, status: idle ? "waiting" : "running", ago: 10, now: now,
            extra: extra
        )
        var queuedContent: [[String: Any]] = [["type": "text", "text": "Also add a changelog entry"]]
        if skills {
            queuedContent.insert(["type": "skill-invocation", "skill_name": "release-notes", "skill_source": "org"], at: 0)
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(messages(now: now, skills: skills, estimated: estimated, usage: usage).reversed()),
            "queued_messages": queued ? [[
                "id": 7, "chat_id": chatID, "busy_behavior": "queue", "created_at": AgentsHarness.stamp(now),
                "content": queuedContent,
            ]] : [],
            "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let frame = runningToolFrame(chatID: chatID)
        var service = ConversationService(
            getChat: { contextRefresh?.isDone == true ? refreshedChat : chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    if undecodableStream {
                        for _ in 0..<3 {
                            continuation.yield(.open)
                            continuation.yield(.frame(.text("{not json")))
                        }
                        return
                    }
                    continuation.yield(.open)
                    // A chat queued for capacity has not started its turn.
                    if !idle, capacity == nil { continuation.yield(.frame(.text(frame))) }
                }
            },
            entitlements: capacity.map { capacity in { @Sendable in capacity.entitlements } } ?? entitlements,
            canViewAllLicenses: capacity.map { capacity in { @Sendable in capacity.canManageLicenses } },
            deploymentURL: URL(string: "https://coder.example.com")
        )
        if let parent { service.getChatByID = { _ in parent } }
        let cache = shared ?? (collapsesSteps ? collapsedStepsCache() : QueryCache())
        return ConversationModel(chatID: chatID, service: service, cache: cache, registry: ChatStoreRegistry())
    }

    /// A sub-agent with a loaded parent and `prCount` numbered PRs, the
    /// last two in another repository, the third with a long title.
    static func subagentModel(longTitle: Bool = false, prCount: Int = 1) -> ConversationModel {
        let now = Date()
        let parent = AgentsHarness.chat(4, "Bump Terraform provider to 2.4", status: "waiting", ago: 3 * 3_600, now: now, extra: [:])
        let states = ["open", "merged", "closed"]
        let pullRequests: [[String: Any]] = (0..<prCount).map { index in
            let repo = index == 0 ? "coder/coder" : "coder/terraform-provider-coder"
            let number = 18_402 + index
            return AgentsHarness.pullRequest(state: states[index % states.count], additions: 12, deletions: 3, now: now)
                .merging([
                    "url": "https://github.com/\(repo)/pull/\(number)", "pr_number": number,
                    "pull_request_title": ["Bump provider to 2.4", "Regenerate docs", "Pin the provider lockfile so the nightly upgrade job stops failing"][index % 3],
                    "remote_origin": "https://github.com/\(repo).git", "git_branch": "bump-provider-\(index)",
                ]) { $1 }
        }
        return model(
            queued: false, idle: true,
            chatExtra: ["parent_chat_id": parent.id, "diff_statuses": pullRequests],
            title: longTitle ? "Update the Terraform provider lockfile and regenerate the docs" : "Update the provider lockfile",
            parent: parent
        )
    }

    /// Pinned resources from the web's `MockChatContextResources` and the
    /// `MultipleContextRoots`, `MultipleMcpConfigs` and `ACPHarnesses` stories,
    /// plus a server that failed to connect.
    static var contextResources: [[String: Any]] { [
        ["source": "/home/coder/AGENTS.md", "kind": "instruction_file", "size_bytes": 248, "status": "ok"],
        ["source": "/home/coder/site/AGENTS.md", "kind": "instruction_file", "size_bytes": 512, "status": "ok"],
        ["source": "/home/coder/.coder/skills/deploy", "kind": "skill", "size_bytes": 96, "status": "ok",
         "skill_name": "deploy", "skill_description": "Deploy the app to staging."],
        ["source": "/home/coder/.coder/skills/migrate", "kind": "skill", "size_bytes": 120, "status": "ok",
         "skill_name": "migrate", "skill_description": "Run database migrations."],
        ["source": "/home/coder/.agents/skills/review", "kind": "skill", "size_bytes": 140, "status": "ok",
         "skill_name": "review", "skill_description": "Review a pull request."],
        ["source": "/home/coder/.mcp.json", "kind": "mcp_config", "size_bytes": 184, "status": "ok"],
        ["source": "/home/coder/project/.mcp.json", "kind": "mcp_config", "size_bytes": 256, "status": "ok"],
        ["source": "github", "kind": "mcp_server", "size_bytes": 512, "status": "ok", "tools": [
            ["name": "search_issues", "description": "Search issues and pull requests."],
            ["name": "create_issue", "description": "Open a new issue."],
        ]],
        ["source": "storybook", "kind": "mcp_server", "size_bytes": 0, "status": "unreadable",
         "error": "Failed to connect to MCP server."],
        ["source": "/home/coder/test/.agents/skills/moo", "kind": "skill", "size_bytes": 356, "status": "invalid",
         "error": "front-matter name \"coder-review\" does not match directory \"moo\""],
        ["source": "claude-code", "source_path": "/home/coder/.coder/acp", "kind": "acp_harness", "size_bytes": 120, "status": "ok"],
        ["source": "codex", "source_path": "/home/coder/.coder/acp", "kind": "acp_harness", "size_bytes": 96, "status": "ok"],
    ] }

    /// The web's `MockChatContextResourceFailures`: every resource failed.
    static var contextResourceFailures: [[String: Any]] { [
        ["source": "/home/coder/AGENTS.md", "kind": "instruction_file", "status": "unreadable", "size_bytes": 0,
         "error": "Permission denied reading AGENTS.md."],
        ["source": "/home/coder/skills/review", "kind": "skill", "status": "invalid", "size_bytes": 0,
         "error": "Skill is missing a description."],
        ["source": "/home/coder/.mcp.json", "kind": "mcp_config", "status": "invalid", "size_bytes": 0,
         "error": "Invalid MCP configuration."],
        ["source": "storybook", "kind": "mcp_server", "status": "unreadable", "size_bytes": 0,
         "error": "Failed to connect to MCP server."],
        ["source": "codex", "kind": "acp_harness", "status": "unreadable", "size_bytes": 0,
         "error": "Unable to start coding agent."],
    ] }

    /// The conversation with pinned context state; the composer shares its
    /// cache, as in the app, so "Refresh context" clears the panel.
    static func contextScreen(
        _ context: [String: Any],
        modelName: String = "Sonnet 5.5",
        estimated: Bool = false,
        models catalog: OrganizationChatModelsResponse? = nil,
        compactionThresholds: UserChatCompactionThresholds = UserChatCompactionThresholds(thresholds: []),
        modelOverrides: ChatModelOverridesResponse = ChatModelOverridesResponse(overrides: []),
        inProject: Bool = false,
        idle: Bool = false,
        chatExtra: [String: Any] = [:]
    ) -> AnyView {
        let cache = QueryCache()
        let refresh = HarnessContextRefresh()
        var slash = ComposerSlashService()
        // The context sheet's Compact and Clear context settle after a moment.
        let compacted = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "waiting", ago: 10, now: Date(), extra: [:])
        slash.compact = {
            try await Task.sleep(for: .seconds(1))
            return compacted
        }
        slash.clear = {
            try await Task.sleep(for: .seconds(1))
            return compacted
        }
        if inProject {
            // The context sheet's subtitle names the chat's project.
            let projects = AgentsHarness.sampleProjects()
            cache.setData(.chatProjects, as: [ChatProject].self) { _ in projects }
            slash.projects = { projects }
        }
        return AnyView(HarnessConversation(
            // An idle chat has sent its queue.
            model: model(
                queued: !idle, idle: idle, inProject: inProject, context: context, contextRefresh: refresh, estimated: estimated, cache: cache,
                chatExtra: chatExtra
            ),
            composer: {
                composer(
                    for: $0, modelName: modelName, slash: slash, models: catalog, contextRefresh: refresh, cache: cache,
                    compactionThresholds: compactionThresholds, modelOverrides: modelOverrides
                )
            }
        ))
    }

    /// The chat's Sonnet 5.5 (200K, compacts at 75%) and Haiku 5 (128K),
    /// the organization's compaction override model: 80% of 128K is 51.2%
    /// of the chat's window, so the override binds.
    static func compactionOverrideScreen() -> AnyView {
        let now = Date()
        var catalog = modelCatalog(now: now)
        catalog.models.append(AgentsHarness.decode(ChatModel.self, [
            "id": compactionModelID, "organization_id": AgentsHarness.organizationID,
            "ai_provider_id": providerID, "model": "claude-haiku-5", "display_name": "Haiku 5",
            "enabled": true, "is_default": false, "context_limit": 128_000, "compression_threshold": 70,
            "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
        ]))
        let overrides = AgentsHarness.decode(ChatModelOverridesResponse.self, [
            "overrides": [["context": "compaction", "model_config_id": compactionModelID]],
        ])
        return contextScreen(["dirty": false], models: catalog, modelOverrides: overrides, idle: true)
    }

    /// A user threshold for the chat's model.
    static func userCompactionThreshold(_ percent: Int) -> UserChatCompactionThresholds {
        UserChatCompactionThresholds(thresholds: [
            UserChatCompactionThreshold(modelConfigID: AgentsHarness.sonnetID, thresholdPercent: percent),
        ])
    }

    private static let compactionModelID = "6f1c2a0e-0000-4000-8000-0000000000e1"

    /// A composer whose requests answer at once and reach no server.
    static func composer(
        for conversation: ConversationModel,
        chat: Chat? = nil,
        modelName: String = "Sonnet 5.5",
        dictation: HarnessDictationEngine = HarnessDictationEngine(),
        voiceModeEngine: (any DictationEngine)? = nil,
        sendMessage: (@Sendable (CreateChatMessageRequest) async throws -> Void)? = nil,
        slash: ComposerSlashService = ComposerSlashService(),
        models catalog: OrganizationChatModelsResponse? = nil,
        modelsError: (any Error)? = nil,
        modelsNeverLoad: Bool = false,
        setup: AgentSetupService = .member,
        contextRefresh: HarnessContextRefresh? = nil,
        cache: QueryCache = QueryCache(),
        compactionThresholds: UserChatCompactionThresholds = UserChatCompactionThresholds(thresholds: []),
        modelOverrides: ChatModelOverridesResponse = ChatModelOverridesResponse(overrides: []),
        canUpdateChat: @escaping @Sendable (AuthorizationRequest) async throws -> Bool = { _ in true },
        drafts: DraftStorage = .inMemory()
    ) -> ComposerModel {
        let now = Date()
        let chat = chat ?? AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: now, extra: [:])
        let models = catalog ?? modelCatalog(now: now, modelName: modelName)
        let uploaded = AgentsHarness.decode(UploadChatFileResponse.self, ["id": UUID().uuidString])
        let prompts = AgentsHarness.decode(ChatPromptsResponse.self, ["prompts": [
            ["id": 2, "text": "Run the provisioner tests again with -race."],
            ["id": 1, "text": "Fix the flaky provisioner test."],
        ]])
        let refreshed = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: now, extra: ["context": ["dirty": false]])
        let thresholds = HarnessCompactionThresholds(compactionThresholds)
        let service = ComposerService(
            sendMessage: { request in
                try await sendMessage?(request)
                return nil
            },
            editMessage: { _, _ in throw CancellationError() },
            interrupt: { chat },
            deleteQueued: { _ in },
            promoteQueued: { _ in },
            editQueued: { _, _ in },
            updateChat: { _ in },
            getModels: { _ in
                if modelsNeverLoad { try await Task.sleep(for: .seconds(3600)) }
                if let modelsError { throw modelsError }
                return models
            },
            uploadFile: { _, _, _, _ in uploaded },
            uploadWorkspaceFile: { _, _, _ in throw CancellationError() },
            fetchFileText: { _ in throw CancellationError() },
            getPreferences: { throw CancellationError() },
            getPrompts: { prompts },
            slash: slash,
            plusMenu: plusMenuService(now: now),
            setup: setup,
            refreshContext: {
                try await Task.sleep(for: .seconds(3))
                contextRefresh?.isDone = true
                return refreshed
            },
            getCompactionThresholds: { thresholds.value },
            getModelOverrides: { _ in modelOverrides },
            updateCompactionThreshold: { thresholds.save($0, $1) },
            deleteCompactionThreshold: { thresholds.delete($0) },
            canUpdateChat: canUpdateChat
        )
        return ComposerModel(
            conversation: conversation,
            service: service,
            cache: cache,
            currentUserID: AgentsHarness.userID,
            drafts: drafts,
            dictationEngine: dictation,
            voiceModeEngine: voiceModeEngine ?? dictation
        )
    }

    /// The plus menu's lists: the settings sample's MCP servers and the
    /// workspaces sample, all but the last in the chat's organization.
    static func plusMenuService(now: Date) -> ComposerPlusMenuService {
        let servers = SettingsHarness.mcpServers()
        let workspaces = WorkspacesHarness.service(now: now)
        let organizationID = AgentsHarness.organizationID
        let linkedID = AgentsHarness.workspaceID
        return ComposerPlusMenuService(
            mcpServers: { _ in servers },
            workspaces: {
                var response = try await workspaces.workspaces("owner:me", 0, 0)
                for index in response.workspaces.indices.dropLast() { response.workspaces[index].organizationID = organizationID }
                if let index = response.workspaces.firstIndex(where: { $0.name == "coder-dev-jordan" }) {
                    response.workspaces[index].id = linkedID
                }
                return response
            }
        )
    }

    /// A composer with "/" typed: personal and organization skills, one
    /// name in both, and the built-in commands. `personalSkills` replaces
    /// the personal ones.
    static func slashComposer(for conversation: ConversationModel, text: String, personalSkills: [SkillMetadata]? = nil) -> ComposerModel {
        let now = AgentsHarness.stamp(Date())
        func skills(_ rows: [(String, String)]) -> [SkillMetadata] {
            rows.enumerated().map { index, row in
                AgentsHarness.decode(SkillMetadata.self, [
                    "id": "skill-\(row.0)-\(index)", "name": row.0, "description": row.1, "enabled": true,
                    "action": false, "display_name": "", "model_invocable": true, "created_at": now, "updated_at": now,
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
        let preferences = OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        let composer = composer(for: conversation, slash: ComposerSlashService(
            userSkills: { personal },
            organizationSkills: { _ in organization },
            skillPreferences: { _ in preferences },
            projectSkills: { _, _ in [] },
            projects: { [] }
        ))
        composer.text = text
        composer.requestCaret(at: text.count)
        return composer
    }

    /// Platform API's skills: five actions, two under More, whose display
    /// names reorder them, and one skill that is not an action.
    static func projectActionSkills(now: Date) -> [SkillMetadata] {
        let rows: [(name: String, label: String, description: String, action: Bool)] = [
            ("triage", "Assess issue", "Reproduce a new issue and label it", true),
            ("wrap-up", "Wrap up", "Summarize the chat and open a pull request", true),
            ("deploy-staging", "", "Ship reviewed changes to the staging cluster", true),
            ("migrate-db", "", "Write and check a database migration for this service", false),
            ("release-notes", "Draft release notes", "Draft release notes from merged pull requests", true),
            ("lint", "", "Run the linters and fix what they report", true),
        ]
        return rows.map { row in
            AgentsHarness.decode(SkillMetadata.self, [
                "id": "skill-\(row.name)", "name": row.name, "description": row.description, "enabled": true,
                "action": row.action, "display_name": row.label, "model_invocable": true,
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
            ])
        }
    }

    /// A composer in Platform API, whose action skills show above it.
    static func projectActionsComposer(for conversation: ConversationModel) -> ComposerModel {
        let skills = projectActionSkills(now: Date())
        let projects = AgentsHarness.sampleProjects()
        return composer(for: conversation, slash: ComposerSlashService(
            userSkills: { [] },
            organizationSkills: { _ in [] },
            skillPreferences: { _ in OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: []) },
            projectSkills: { _, _ in skills },
            projects: { projects }
        ))
    }

    /// Sonnet 5.5, the design's model, as the organization default, with
    /// the efforts and default of the `:3000` capture.
    /// `unavailableReason` turns the provider off, so the catalog has a model
    /// but no usable option.
    static func modelCatalog(now: Date, modelName: String = "Sonnet 5.5", unavailableReason: String? = nil) -> OrganizationChatModelsResponse {
        var provider: [String: Any] = [
            "id": providerID, "type": "anthropic", "display_name": "Anthropic", "icon": "", "enabled": true,
            "has_api_key": true, "has_user_api_key": false, "has_effective_api_key": true,
            "allow_user_api_key": false, "available": true,
        ]
        if let unavailableReason {
            provider.merge(["available": false, "unavailable_reason": unavailableReason, "has_effective_api_key": false, "allow_user_api_key": true]) { $1 }
        }
        return AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": [[
                "id": AgentsHarness.sonnetID, "organization_id": AgentsHarness.organizationID,
                "ai_provider_id": providerID, "model": "claude-sonnet-5-5", "display_name": modelName,
                "enabled": true, "is_default": true, "context_limit": 200_000, "compression_threshold": 75,
                "model_config": ["reasoning_effort": ["default": "high", "max": "max"]],
                "reasoning_efforts": ["none", "minimal", "low", "medium", "high", "xhigh", "max"],
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
            ]] + extraModels(now: now),
            "providers": [provider] + extraProviders,
            "unsupported_providers": [],
        ])
    }

    /// `-CoderManyModels`: a long list across providers, with the selected
    /// Sonnet in the middle, for the model select.
    private static var manyModels: Bool { ProcessInfo.processInfo.arguments.contains("-CoderManyModels") }

    private static let extraCatalog: [(id: String, type: String, name: String, models: [String])] = [
        ("6f1c2a0e-0000-4000-8000-0000000000d1", "bedrock", "Amazon Bedrock", ["Claude Haiku 5.5", "Claude Opus 5.5", "Claude Sonnet 5.5", "Llama 5 70B", "Llama 5 405B", "Nova Pro 2", "Nova Lite 2"]),
        ("6f1c2a0e-0000-4000-8000-0000000000d2", "openai", "OpenAI", ["GPT-6", "GPT-6 mini", "GPT-6 nano", "o5", "o5 pro"]),
        ("6f1c2a0e-0000-4000-8000-0000000000d3", "openai-compat", "AI Gateway", ["DeepSeek V5", "GLM-5.3", "GLM-5.3 Flash", "Kimi K3", "Mistral Large 4", "Muse 2", "Qwen 4 Coder", "Qwen 4 Max"]),
    ]

    private static var extraProviders: [[String: Any]] {
        guard manyModels else { return [] }
        return extraCatalog.map { entry in
            [
                "id": entry.id, "type": entry.type, "display_name": entry.name, "icon": "", "enabled": true,
                "has_api_key": true, "has_user_api_key": false, "has_effective_api_key": true,
                "allow_user_api_key": false, "available": true,
            ]
        }
    }

    private static func extraModels(now: Date) -> [[String: Any]] {
        guard manyModels else { return [] }
        var models: [[String: Any]] = [[
            "id": "6f1c2a0e-0000-4000-8000-00000000a0a0", "organization_id": AgentsHarness.organizationID,
            "ai_provider_id": providerID, "model": "claude-opus-5-5", "display_name": "Opus 5.5",
            "enabled": true, "is_default": false, "context_limit": 1_000_000, "compression_threshold": 75,
            "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
        ]]
        for (providerIndex, entry) in extraCatalog.enumerated() {
            for (index, name) in entry.models.enumerated() {
                models.append([
                    "id": String(format: "6f1c2a0e-0000-4000-8000-0000000%02d%03d", providerIndex, index),
                    "organization_id": AgentsHarness.organizationID, "ai_provider_id": entry.id,
                    "model": name.lowercased().replacingOccurrences(of: " ", with: "-"), "display_name": name,
                    "enabled": true, "is_default": false, "context_limit": 128_000, "compression_threshold": 75,
                    "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                ])
            }
        }
        return models
    }

    private static let providerID = "6f1c2a0e-0000-4000-8000-0000000000d0"

    /// The design shows the shell output inline and the edit as a row that
    /// opens the diff, as with "always collapsed" code diffs.
    static var context: ToolPresentationContext {
        var context = ToolPresentationContext()
        context.shellDisplayMode = .auto
        context.codeDiffDisplayMode = .alwaysCollapsed
        return context
    }

    static func runningToolFrame(chatID: String) -> String {
        let events: [[String: Any]] = [
            ["type": "status", "chat_id": chatID, "status": ["status": "running"]],
            ["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant",
                "part": [
                    "type": "tool-call", "tool_call_id": "toolu_harness_run", "tool_name": "execute",
                    "args": ["command": "go test -count=200"],
                ],
            ]],
        ]
        let data = try! JSONSerialization.data(withJSONObject: events)
        return String(decoding: data, as: UTF8.self)
    }

    private static func messages(now: Date, skills: Bool = false, estimated: Bool = false, usage: [String: Any]? = nil) -> [[String: Any]] {
        let start = now.addingTimeInterval(-120)
        func at(_ seconds: TimeInterval) -> String { AgentsHarness.stamp(start.addingTimeInterval(seconds)) }
        func message(_ id: Int64, _ role: String, _ seconds: TimeInterval, _ content: [[String: Any]]) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": at(seconds), "role": role, "content": content]
        }
        let test = "go test ./provisionerd -run Timeout -count=50"
        // `-CoderLongSteps`: a numbered prompt and long thinking, to watch a
        // disclosure open and close under a message; `-CoderLongReply` adds
        // a reply that makes the chat taller than the screen.
        let long = ProcessInfo.processInfo.arguments.contains("-CoderLongSteps")
        let longReply = ProcessInfo.processInfo.arguments.contains("-CoderLongReply")
        let prompt = long ? """
            TestProvisionerJob_Timeout fails about 1 in 20 runs on CI. Find the race and fix it.
            1. Reproduce it locally first.
            2. Find the race.
            3. Fix it without a sleep.
            4. Run it 200 times.
            """ : "TestProvisionerJob_Timeout fails about 1 in 20 runs on CI. Find the race and fix it."
        let thinking = long ? Array(repeating: """
            The status check races the heartbeat flush. The runner updates the job status from the heartbeat \
            goroutine, and the test reads it right after the timeout fires, so a slow flush leaves it running.
            """, count: 5).joined(separator: "\n\n") : "The status check races the heartbeat flush."
        let reply = longReply ? Array(repeating: """
            Replaced the sleep with a trap on the heartbeat ticker, so the test waits for the flush. Running it \
            200 times now.
            """, count: 4).joined(separator: "\n\n")
            : "Replaced the sleep with a trap on the heartbeat ticker, so the test waits for the flush. Running it 200 times now."
        return [
            message(1, "user", 0, (skills ? [
                ["type": "skill-invocation", "skill_name": "reviewer", "skill_source": "personal"],
                [
                    "type": "file-reference", "file_name": "provisionerd/runner_test.go",
                    "start_line": 400, "end_line": 415, "content": "",
                ],
            ] : []) + [[
                "type": "text",
                "text": prompt,
            ]]),
            message(2, "assistant", 14, [
                [
                    "type": "reasoning",
                    "text": thinking,
                    "created_at": at(1), "completed_at": at(13),
                ],
                [
                    "type": "text",
                    "text": "The test asserts on job status before the heartbeat goroutine has flushed. Reproducing it first.",
                ],
                [
                    "type": "tool-call", "tool_call_id": "toolu_harness_test", "tool_name": "execute",
                    "args": ["command": test],
                ],
            ]),
            message(3, "tool", 20, [[
                "type": "tool-result", "tool_call_id": "toolu_harness_test", "tool_name": "execute",
                "result": [
                    "output": "--- FAIL: TestProvisionerJob_Timeout (0.31s)\n    runner_test.go:412: want \"failed\", got \"running\"",
                    "exit_code": 1,
                ],
            ]]),
            message(4, "assistant", 30, [[
                "type": "tool-call", "tool_call_id": "toolu_harness_edit", "tool_name": "edit_files",
                "args": ["files": [[
                    "path": "provisionerd/runner.go",
                    "edits": [["search": "time.Sleep(heartbeatInterval)", "replace": "<-heartbeatFlushed"]],
                ]]],
            ]]),
            message(5, "tool", 31, [[
                "type": "tool-result", "tool_call_id": "toolu_harness_edit", "tool_name": "edit_files",
                "result": ["files": [["path": "provisionerd/runner.go", "diff": runnerDiff]]],
            ]]),
            message(6, "assistant", 40, [[
                "type": "text",
                "text": reply,
            ]]).merging(["usage": usage ?? ["input_tokens": 70_000, "output_tokens": 6_000, "context_limit": 200_000]]) { $1 },
        ] + (estimated ? compactionMessages(at: at) : [])
    }

    /// A compaction after the last reply: its summary estimates 52K tokens.
    private static func compactionMessages(at: (TimeInterval) -> String) -> [[String: Any]] {
        [
            ["id": Int64(7), "chat_id": chatID, "created_at": at(50), "role": "assistant", "content": [[
                "type": "tool-call", "tool_call_id": "toolu_harness_summary", "tool_name": "chat_summarized", "args": [:],
            ]]],
            ["id": Int64(8), "chat_id": chatID, "created_at": at(51), "role": "tool", "content": [[
                "type": "tool-result", "tool_call_id": "toolu_harness_summary", "tool_name": "chat_summarized",
                "result": ["estimated_context_tokens": 52_000, "context_limit_tokens": 200_000],
            ]]],
        ]
    }

    /// Eighteen lines added and five removed, the design's diff stat.
    private static var runnerDiff: String {
        let removed = [
            "\tfor {",
            "\t\ttime.Sleep(heartbeatInterval)",
            "\t\tr.sendHeartbeat(ctx)",
            "\t\tr.updateStatus(ctx)",
            "\t}",
        ]
        let added = [
            "\tticker := r.clock.NewTicker(heartbeatInterval)",
            "\tdefer ticker.Stop()",
            "\tfor {",
            "\t\tselect {",
            "\t\tcase <-ctx.Done():",
            "\t\t\treturn",
            "\t\tcase <-ticker.C:",
            "\t\t}",
            "\t\tif err := r.sendHeartbeat(ctx); err != nil {",
            "\t\t\tr.logger.Warn(ctx, \"send heartbeat\", slog.Error(err))",
            "\t\t\tcontinue",
            "\t\t}",
            "\t\tr.updateStatus(ctx)",
            "\t\tselect {",
            "\t\tcase r.heartbeatFlushed <- struct{}{}:",
            "\t\tdefault:",
            "\t\t}",
            "\t}",
        ]
        let lines = ["--- a/provisionerd/runner.go", "+++ b/provisionerd/runner.go", "@@ -210,8 +210,21 @@ func (r *Runner) heartbeat(ctx context.Context) {",
                     " \tdefer r.wg.Done()"]
            + removed.map { "-" + $0 } + added.map { "+" + $0 } + [" }", " "]
        return lines.joined(separator: "\n") + "\n"
    }
}

/// A conversation pushed onto the Agents stack inside the real tab bar.
struct HarnessConversation: View {
    @State private var model: ConversationModel
    @State private var composer: ComposerModel
    @State private var path = [0]
    private let context: ToolPresentationContext
    private let workspaceName: String
    private let attachments: AttachmentLoader?
    @State private var actions: ChatActionsModel
    @State private var voiceMode: VoiceModeModel?
    /// Built here, not in `body`: its init reads the composer, so building
    /// it in `body` rebuilt it on every dictation level change.
    private let regular: HarnessRegular
    @Environment(\.shellLayout) private var layout

    init(
        model: ConversationModel = ConversationHarness.model(),
        composer: ((ConversationModel) -> ComposerModel)? = nil,
        attachments: AttachmentLoader? = nil,
        context: ToolPresentationContext = ConversationHarness.context,
        workspaceName: String = "coder-dev-jordan",
        voiceMode: ((ConversationModel, ComposerModel) -> VoiceModeModel)? = nil,
        actions: ChatActionsModel? = nil
    ) {
        _model = State(initialValue: model)
        _actions = State(initialValue: actions ?? AgentsHarness.actions(cache: QueryCache()))
        let composer = composer?(model) ?? ConversationHarness.composer(for: model)
        _composer = State(initialValue: composer)
        _voiceMode = State(initialValue: voiceMode?(model, composer))
        self.context = context
        self.workspaceName = workspaceName
        self.attachments = attachments
        regular = HarnessRegular(
            variant: .chats, conversation: model, composer: composer, attachments: attachments,
            context: context, workspaceName: workspaceName
        )
    }

    var body: some View {
        // At regular width a conversation only appears inside the split
        // shell, as in the app (screen 29).
        if layout == .regular {
            regular
        } else {
            compact
        }
    }

    private var compact: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack(path: $path) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in
                            ConversationView(
                                model: model, composer: composer, attachments: attachments, context: context, workspaceName: workspaceName,
                                chatActions: { [actions] chat, status in
                                    AnyView(ChatActionsMenuContent(chat: chat, surface: .topBar, actions: actions, liveStatus: status))
                                },
                                onOpenParent: { _ in },
                                unarchive: .actions(actions),
                                voiceMode: voiceMode
                            )
                            .task(id: model.chat?.organizationID) {
                                if let organizationID = model.chat?.organizationID {
                                    actions.checkShareAuthorization(organizationIDs: [organizationID])
                                }
                            }
                        }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
    }
}

/// Whether the harness server has re-pinned the context, so a later chat
/// refetch returns the clean record as the server would.
/// The user's thresholds, which the context sheet's slider and Reset change.
final class HarnessCompactionThresholds: @unchecked Sendable {
    private let lock = NSLock()
    private var thresholds: UserChatCompactionThresholds

    init(_ thresholds: UserChatCompactionThresholds) { self.thresholds = thresholds }

    var value: UserChatCompactionThresholds { lock.withLock { thresholds } }

    func save(_ modelID: String, _ percent: Int) {
        lock.withLock {
            thresholds.thresholds.removeAll { $0.modelConfigID == modelID }
            thresholds.thresholds.append(UserChatCompactionThreshold(modelConfigID: modelID, thresholdPercent: percent))
        }
    }

    func delete(_ modelID: String) {
        lock.withLock { thresholds.thresholds.removeAll { $0.modelConfigID == modelID } }
    }
}

final class HarnessContextRefresh: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    var isDone: Bool {
        get { lock.withLock { done } }
        set { lock.withLock { done = newValue } }
    }
}
#endif
