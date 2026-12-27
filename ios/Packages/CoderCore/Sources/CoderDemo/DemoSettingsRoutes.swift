import CoderAPI
import CoderModels
import Foundation

/// The settings a member has (docs/04 sections 12 to 15): what they read,
/// and their writes, which last as long as the session.
extension DemoServer {
    func settingsRoutes(_ request: DemoRequest) -> DemoResponse? {
        if request.match("GET", "/api/v2/users/me/preferences") != nil { return .json(state.value.preferences) }
        if request.match("PUT", "/api/v2/users/me/preferences") != nil { return updatePreferences(request) }
        if request.match("GET", "/api/v2/users/me/workspace-schedule") != nil { return .json(state.value.defaultSchedule) }
        if request.match("PUT", "/api/v2/users/me/workspace-schedule") != nil { return updateDefaultSchedule(request) }
        if request.match("GET", "/api/v2/chats/config/user-prompt") != nil { return .json(state.value.customPrompt) }
        if request.match("PUT", "/api/v2/chats/config/user-prompt") != nil {
            guard let prompt = request.decoded(UserChatCustomPrompt.self) else { return .invalidBody }
            state.withLock { $0.customPrompt = prompt }
            return .json(prompt)
        }
        if request.match("GET", "/api/v2/chats/config/user-compaction-thresholds") != nil {
            return .json(UserChatCompactionThresholds(thresholds: state.value.compactionThresholds))
        }
        if let path = request.match("PUT", "/api/v2/chats/config/user-compaction-thresholds/*") {
            return setCompactionThreshold(path[0], request)
        }
        if let path = request.match("DELETE", "/api/v2/chats/config/user-compaction-thresholds/*") {
            state.withLock { $0.compactionThresholds.removeAll { $0.modelConfigID == path[0] } }
            return .noContent
        }
        if request.match("GET", "/api/v2/organizations/*/chats/model-overrides") != nil { return fixture("model-overrides") }
        if let path = request.match("GET", "/api/v2/organizations/*/members/*/chats/model-overrides") {
            return owns(path[1]) ? .json(state.value.personalOverrides) : .resourceNotFound
        }
        if let path = request.match("PUT", "/api/v2/organizations/*/members/*/chats/model-overrides/*") {
            return owns(path[1]) ? setPersonalOverride(path[2], request) : .resourceNotFound
        }
        if let path = request.match("GET", "/api/v2/users/*/ai-provider-keys") {
            return owns(path[0]) ? fixture("provider-keys") : .resourceNotFound
        }
        // The demo's provider takes no key from a user.
        if request.match("PUT", "/api/v2/users/*/ai-provider-keys/*") != nil { return .forbidden }
        if request.match("DELETE", "/api/v2/users/*/ai-provider-keys/*") != nil { return .forbidden }
        // The demo has no MCP server and no organization skill.
        if request.match("GET", "/api/v2/organizations/*/mcp-servers") != nil { return .json([String]()) }
        if request.match("GET", "/api/experimental/organizations/*/skills") != nil { return .json([String]()) }
        if request.match("GET", "/api/experimental/organizations/*/skills/*") != nil { return .resourceNotFound }
        if let path = request.match("GET", "/api/experimental/organizations/*/members/*/skill-preferences") {
            return owns(path[1]) ? .json(state.value.skillPreferences) : .resourceNotFound
        }
        if let path = request.match("PATCH", "/api/experimental/organizations/*/members/*/skill-preferences") {
            return owns(path[1]) ? updateSkillPreferences(request) : .resourceNotFound
        }
        if request.segments.starts(with: ["api", "experimental", "users"]), request.segments.count >= 5,
           request.segments[4] == "skills" {
            guard owns(request.segments[3]) else { return .resourceNotFound }
            let now = now()
            return state.withLock { state in
                DemoState.skillRoute(request, name: request.segments.dropFirst(5).first, project: false, in: &state.skills, now: now)
            }
        }
        return nil
    }

    private func updatePreferences(_ request: DemoRequest) -> DemoResponse {
        guard let update = request.decoded(UpdateUserPreferenceSettingsRequest.self) else { return .invalidBody }
        return state.withLock { state in
            if let mode = update.thinkingDisplayMode { state.preferences.thinkingDisplayMode = mode }
            if let mode = update.shellToolDisplayMode { state.preferences.shellToolDisplayMode = mode }
            if let mode = update.codeDiffDisplayMode { state.preferences.codeDiffDisplayMode = mode }
            if let shortcut = update.agentChatSendShortcut { state.preferences.agentChatSendShortcut = shortcut }
            if let order = update.chatOverviewSectionOrder { state.preferences.chatOverviewSectionOrder = order }
            if let ids = update.favoriteModelIDs { state.preferences.favoriteModelIDs = ids }
            return .json(state.preferences)
        }
    }

    private func updateDefaultSchedule(_ request: DemoRequest) -> DemoResponse {
        guard let body = request.json?.objectValue, let schedule = body["autostart_schedule"]?.stringValue else { return .invalidBody }
        return state.withLock { state in
            state.defaultSchedule = body
            if body["apply_to_existing_workspaces"] == .bool(true) {
                let excluded = Set(body["excluded_workspace_ids"]?.arrayValue?.compactMap { $0.stringValue } ?? [])
                for index in state.workspaces.indices where !excluded.contains(state.workspaces[index]["id"]?.stringValue ?? "") {
                    state.workspaces[index].set("autostart_schedule", schedule.isEmpty ? .null : .string(schedule))
                    state.workspaces[index].set("ttl_ms", body["ttl_ms"] ?? .null)
                    state.publishWorkspace(index)
                }
            }
            return .json(body)
        }
    }

    private func setCompactionThreshold(_ model: String, _ request: DemoRequest) -> DemoResponse {
        guard let update = request.decoded(UpdateUserChatCompactionThresholdRequest.self) else { return .invalidBody }
        return state.withLock { state in
            guard state.hasModel(model) else { return .resourceNotFound }
            let threshold = UserChatCompactionThreshold(modelConfigID: model, thresholdPercent: update.thresholdPercent)
            state.compactionThresholds.removeAll { $0.modelConfigID == model }
            state.compactionThresholds.append(threshold)
            return .json(threshold)
        }
    }

    /// `putUserChatPersonalModelOverride`, with its rules for each mode.
    private func setPersonalOverride(_ context: String, _ request: DemoRequest) -> DemoResponse {
        guard let update = request.decoded(UpdateUserChatPersonalModelOverrideRequest.self) else { return .invalidBody }
        let model = update.modelConfigID.trimmingCharacters(in: .whitespaces)
        switch update.mode {
        case .model:
            guard !model.isEmpty else { return .error(400, "model_config_id is required when mode is model.") }
        case .deploymentDefault where context == ChatPersonalModelOverrideContext.root.rawValue:
            return .error(400, "deployment_default is not supported for root personal model overrides.")
        default:
            guard model.isEmpty else { return .error(400, "model_config_id must be empty unless mode is model.") }
            guard update.reasoningEffort == nil else { return .error(400, "reasoning_effort requires mode model.") }
        }
        return state.withLock { state in
            if update.mode == .model, !state.hasModel(model) { return .error(400, "Invalid model_config_id.") }
            let keyPath: WritableKeyPath<UserChatPersonalModelOverridesResponse, ChatPersonalModelOverride>
            switch context {
            case ChatPersonalModelOverrideContext.root.rawValue: keyPath = \.root
            case ChatPersonalModelOverrideContext.general.rawValue: keyPath = \.general
            case ChatPersonalModelOverrideContext.explore.rawValue: keyPath = \.explore
            default: return .resourceNotFound
            }
            state.personalOverrides[keyPath: keyPath].mode = update.mode
            state.personalOverrides[keyPath: keyPath].modelConfigID = model
            state.personalOverrides[keyPath: keyPath].reasoningEffort = update.reasoningEffort
            state.personalOverrides[keyPath: keyPath].isSet = true
            return .noContent
        }
    }

    private func updateSkillPreferences(_ request: DemoRequest) -> DemoResponse {
        guard let update = request.decoded(UpdateOrganizationSkillPreferencesRequest.self) else { return .invalidBody }
        return state.withLock { state in
            if let all = update.allSkillsDisabled { state.skillPreferences.allSkillsDisabled = all }
            for (id, enabled) in update.skills ?? [:] {
                state.skillPreferences.disabledSkillIDs.removeAll { $0 == id }
                if !enabled { state.skillPreferences.disabledSkillIDs.append(id) }
            }
            return .json(state.skillPreferences)
        }
    }
}

extension DemoState {
    /// The five routes of a skill list (docs/04 section 15), for the
    /// user's skills and for a project's. `name` is the `{skillName}`
    /// segment, nil on the list itself.
    static func skillRoute(
        _ request: DemoRequest, name: String?, project: Bool, in skills: inout [Skill], now: Date
    ) -> DemoResponse {
        let stamp = Timestamp(date: now)
        guard let name else {
            switch request.method {
            case "GET":
                return .json(skills.map(\.metadata))
            case "POST":
                guard let create = request.decoded(CreateSkillRequest.self) else { return .invalidBody }
                guard let values = try? SkillMarkdown.parse(create.content) else { return .error(400, "Invalid skill content.") }
                guard project || create.action == nil else { return .error(400, "Only project skills can be actions.") }
                guard !skills.contains(where: { $0.metadata.name == values.name }) else {
                    return .error(409, "A skill with that name already exists.")
                }
                let skill = Skill(metadata: SkillMetadata(
                    id: DemoState.newID(), name: values.name, description: values.description, enabled: true,
                    displayName: create.displayName ?? "", action: create.action ?? false,
                    modelInvocable: create.modelInvocable ?? true, createdAt: stamp, updatedAt: stamp
                ), content: create.content)
                skills.append(skill)
                return .json(skill, status: 201)
            default:
                return .routeNotFound
            }
        }
        guard let index = skills.firstIndex(where: { $0.metadata.name == name }) else { return .resourceNotFound }
        switch request.method {
        case "GET":
            return .json(skills[index])
        case "PATCH":
            guard let update = request.decoded(UpdateSkillRequest.self) else { return .invalidBody }
            if let content = update.content {
                guard let values = try? SkillMarkdown.parse(content) else { return .error(400, "Invalid skill content.") }
                guard values.name == name else { return .error(400, "Skill name in path does not match frontmatter name.") }
                skills[index].content = content
                skills[index].metadata.description = values.description
            }
            if let enabled = update.enabled { skills[index].metadata.enabled = enabled }
            if let action = update.action { skills[index].metadata.action = action }
            if let invocable = update.modelInvocable { skills[index].metadata.modelInvocable = invocable }
            if let displayName = update.displayName { skills[index].metadata.displayName = displayName }
            skills[index].metadata.updatedAt = stamp
            return .json(skills[index])
        case "DELETE":
            skills.remove(at: index)
            return .noContent
        default:
            return .routeNotFound
        }
    }
}
