import CoderModels
import Foundation

/// The cache keys. Each case is one react-query key family of the web
/// (docs/04 section 1.8) and keeps its name so both codebases grep alike.
public enum QueryKey: Hashable, Sendable {
    /// `["chats","collections","list", params]`, `chatListKey` (`queries/chats.ts:1323`).
    case chatList(ChatListParams)
    /// `["chats","collections","search", {q}]` (`queries/chats.ts:1425`).
    /// `projectID` limits the search to a project, which the web does not offer.
    case chatSearch(q: String, projectID: String? = nil)
    /// `["chats","collections","project-list", projectId, params]` (`queries/chats.ts:1376-1383`).
    case chatProjectList(projectID: String, params: ChatListParams)
    /// `["chats","collections","by-workspace", ids]` (`queries/chats.ts:111`).
    case chatsByWorkspace(workspaceIDs: [String])
    /// `["chats","entities", chatId]`, `chatEntityKey` (`queries/chats.ts:43-46`).
    case chatEntity(chatID: String)
    /// `["chats","config","models", organizationId]`, `organizationChatModelsKey` (`queries/chats.ts:2903-2904`).
    case organizationChatModels(organizationID: String)
    /// `[..., organizationId, "model", modelId]`, `chatModelKey` (`queries/chats.ts:2906-2907`).
    case chatModel(organizationID: String, modelID: String)
    /// `["chat-projects"]`, `chatProjectsKey` (`queries/chatProjects.ts:10`).
    case chatProjects
    /// `["chat-projects", "summaries"]`, `chatProjectSummariesKey`
    /// (`queries/chatProjects.ts:39-42`), nested so project invalidations reach it.
    case chatProjectSummaries
    /// `["chat-projects", projectId, "instructions"]`, `chatProjectInstructionsKey` (`queries/chatProjects.ts:87-88`).
    case chatProjectInstructions(projectID: String)
    /// `["chat-projects", projectId, "acl"]`, `chatProjectACLKey` (`queries/chatProjects.ts:103-104`).
    case chatProjectACL(projectID: String)
    /// The automations of an organization without a filter (DECISIONS P85).
    case automations(organizationID: String)
    /// `["chats","entities", chatId, "diff-contents", origin, branch]`,
    /// `chatDiffContentsKey` (`queries/chats.ts:1096-1097`, `queries/chats.ts:2585-2589`). A missing ref is
    /// two empty strings.
    case chatDiffContents(chatID: String, remoteOrigin: String, gitBranch: String)
    /// `["chats","entities", chatId, "prompts"]`, `chatPromptsKey` (`queries/chats.ts:1540-1541`).
    case chatPrompts(chatID: String)
    /// `["chats","analytics","cost","tree", rootChatId]`, `chatCostTreeKey` (`queries/chats.ts:3163-3164`).
    case chatCostTree(rootChatID: String)
    /// `["organizations"]`, `organizationsKey` (`queries/organizations.ts:162`).
    case organizations
    /// `["organizations","permitted", check]`, `permittedOrganizationsKey`
    /// (`queries/organizations.ts:297-301`).
    case permittedOrganizations(AuthorizationCheck)
    /// `["entitlements"]`, `entitlementsQueryKey` (`queries/entitlements.ts:7`).
    case entitlements
    /// `["me","preferences"]`, `preferenceSettingsKey` (`queries/users.ts:415`).
    case preferenceSettings
    /// `["me","aiSpend"]`, `meAISpendKey` (`queries/users.ts:164`).
    case meAISpend
    /// `["me","aiSpend","organizations"]`, `meOrganizationsAISpendKey`
    /// (`queries/users.ts:176-179`).
    case meOrganizationsAISpend
    /// `["workspaceQuota", organizationName, username]`,
    /// `getWorkspaceQuotaQueryKey` (`queries/workspaceQuota.ts:5-10`).
    case workspaceQuota(organizationName: String, username: String)
    /// `["chats","config","prompt","me"]`, `chatUserCustomPromptKey` (`queries/chats.ts:2795`).
    case chatUserCustomPrompt
    /// `["chats","config","personal-model-overrides", organizationId, "me"]`,
    /// `userChatPersonalModelOverridesKey` (`queries/chats.ts:2812-2815`).
    case userChatPersonalModelOverrides(organizationID: String)
    /// `["chats","config","compaction-thresholds","me"]`, `userCompactionThresholdsKey` (`queries/chats.ts:2867-2871`).
    case userCompactionThresholds
    /// `["chats","config","model-overrides", organizationId]`, `organizationChatModelOverridesKey` (`queries/chats.ts:3173-3174`).
    case organizationChatModelOverrides(organizationID: String)
    /// `["ai","providers"]`, `aiProvidersListKey` (`queries/aiProviders.ts:11`).
    case aiProviders
    /// `["ai","provider-keys","me"]`, `userChatProviderConfigsKey` (`queries/chats.ts:2926-2930`).
    case userChatProviderConfigs
    /// `["mcp","servers", organization]`, `mcpServerConfigsKey` (`queries/chats.ts:3227-3229`).
    case mcpServerConfigs(organizationID: String)
    /// `["organization-skills", organizationId]`, `organizationSkillsKey` (`queries/organizationSkills.ts:5-6`).
    case organizationSkills(organizationID: String)
    /// `["organization-skill-preferences", organizationId]`,
    /// `organizationSkillPreferencesKey` (`queries/organizationSkills.ts:144-145`).
    case organizationSkillPreferences(organizationID: String)
    /// `["user-skills", "me"]`, `userSkillsKey` (`queries/userSkills.ts:5`).
    case userSkills
    /// `["chat-project-skills", projectId]`, `chatProjectSkillsKey` (`queries/chatProjectSkills.ts:11-12`).
    case chatProjectSkills(projectID: String)
    /// `["workspaces", req]`, `workspacesKey` (`queries/workspaces.ts:226-228`).
    /// The web keys each page by `{limit, offset, q}` behind a page widget; the
    /// app scrolls instead, so one infinite key per `q` holds the pages of 25.
    case workspaces(q: String)
    /// `["workspaces", {q, limit: 0}]`, `workspacesKey` (`queries/workspaces.ts:226-235`):
    /// one unpaged `WorkspacesResponse`, apart from the Workspaces tab's pages
    /// of the same `q`.
    case workspacesAll(q: String)
    /// `["workspace", owner, name, "settings"]`, `workspaceByOwnerAndNameKey` (`queries/workspaces.ts:42-45`).
    case workspaceByOwnerAndName(owner: String, name: String)
    /// `["workspaces", id, "permissions"]`, `workspacePermissions` (`queries/workspaces.ts:579-588`).
    case workspacePermissions(workspaceID: String)
    /// `["workspaceAcl", workspaceId]`, `workspaceACLKey` (`queries/workspaces.ts:67-70`).
    case workspaceACL(workspaceID: String)
    /// `getWorkspaceSharingSettingsKey(organization)` (`queries/organizations.ts:261-266`).
    case workspaceSharingSettings(organizationID: String)
    /// `["sharedPorts", workspaceId]`, `workspacePortShares` (`queries/workspaceportsharing.ts:7-12`).
    case workspacePortShares(workspaceID: String)
    /// `["workspaceBuilds", workspaceId]`, `workspaceBuildsKey` (`queries/workspaceBuilds.ts:59-62`).
    case workspaceBuilds(workspaceID: String)
    /// `["template", templateId]`, `templateKey` (`queries/templates.ts:26`).
    case template(templateID: String)
    /// `["templates", "list", undefined]`, `getTemplatesQueryKey()` (`queries/templates.ts:49-51`).
    case templates
    /// `["templateVersion", versionId]`, `templateVersion` (`queries/templates.ts:154-159`).
    case templateVersion(versionID: String)
    /// `[workspaceId, "workspaceResolveAutostart"]` (`queries/workspaceQuota.ts:19-22`).
    case workspaceResolveAutostart(workspaceID: String)
    /// `["workspaceBuilds", buildId, "parameters"]` (`WorkspaceParametersPage.tsx:74-77`).
    case workspaceBuildParameters(buildID: String)
}

/// A set of keys, the way react-query filters queries by a key prefix.
public struct QueryFilter: Sendable {
    public let matches: @Sendable (QueryKey) -> Bool

    public init(_ matches: @escaping @Sendable (QueryKey) -> Bool) {
        self.matches = matches
    }

    public static func key(_ key: QueryKey) -> QueryFilter {
        QueryFilter { $0 == key }
    }

    /// `chatListFamilyKey`.
    public static let chatLists = QueryFilter { if case .chatList = $0 { true } else { false } }
    /// `chatProjectListFamilyKey`.
    public static let chatProjectLists = QueryFilter { if case .chatProjectList = $0 { true } else { false } }
    /// `chatProjectsKey` as a prefix: the list, the summaries and every
    /// project's instructions and access list.
    public static let chatProjectFamily = QueryFilter {
        switch $0 {
        case .chatProjects, .chatProjectSummaries, .chatProjectInstructions, .chatProjectACL: true
        default: false
        }
    }
    /// `chatSearchFamilyKey`.
    public static let chatSearches = QueryFilter { if case .chatSearch = $0 { true } else { false } }
    /// `chatDiffContentsFamilyKey(chatId)`.
    public static func chatDiffContents(chatID: String) -> QueryFilter {
        QueryFilter { if case .chatDiffContents(chatID, _, _) = $0 { true } else { false } }
    }
    /// `chatsByWorkspaceFamilyKey`.
    public static let chatsByWorkspace = QueryFilter { if case .chatsByWorkspace = $0 { true } else { false } }
    /// `invalidateWorkspaceListQueries` (`queries/workspaces.ts:253-258`): every list query.
    public static let workspaceLists = QueryFilter {
        switch $0 {
        case .workspaces, .workspacesAll: true
        default: false
        }
    }
    /// `workspaceQuotaKey` (`queries/workspaceQuota.ts:3`) as a prefix.
    public static let workspaceQuotas = QueryFilter { if case .workspaceQuota = $0 { true } else { false } }
    /// `workspaceBuildsKey(workspaceId)` as a prefix.
    public static func workspaceBuilds(workspaceID: String) -> QueryFilter {
        QueryFilter { if case .workspaceBuilds(workspaceID) = $0 { true } else { false } }
    }
}

/// `ChatListParams` (`queries/chats.ts:94-100`), the sidebar list's key and
/// the source of its `q` string. Build it with `init(input:)`, which
/// canonicalizes like `toChatListParams`, so equal filters give equal keys.
public struct ChatListParams: Hashable, Sendable {
    public var archived: Bool
    public var prStatuses: [ChatListPRStatusFilter]
    public var status: ChatListReadFilter
    public var statuses: [ChatStatus]
    public var sources: [ChatListSource]

    /// `toChatListParams` (`queries/chats.ts:1279-1285`).
    public init(
        archived: Bool = false,
        prStatuses: [ChatListPRStatusFilter] = [],
        chatStatus: ChatListReadFilter? = nil,
        statuses: [ChatStatus] = [],
        sources: [ChatListSource] = []
    ) {
        self.archived = archived
        self.prStatuses = ChatListPRStatusFilter.allCases.filter(prStatuses.contains)
        self.status = chatStatus ?? .all
        self.statuses = ChatStatus.filterOrder.filter(statuses.contains)
        self.sources = ChatListSource.allCases.filter(sources.contains)
    }

    /// `getChatListQueryString` (`queries/chats.ts:1287-1321`).
    public var queryString: String {
        var parts = ["archived:\(archived)"]
        if !prStatuses.isEmpty {
            parts.append("pr_status:" + prStatuses.map(\.rawValue).joined(separator: ","))
        }
        if status != .all {
            parts.append("has_unread:\(status == .unread)")
        }
        if !statuses.isEmpty, statuses.count < ChatStatus.filterOrder.count {
            let expanded = statuses.flatMap { $0 == .running ? [ChatStatus.running, .interrupting] : [$0] }
            parts.append("status:" + expanded.map(\.rawValue).joined(separator: ","))
        }
        if !sources.isEmpty {
            parts.append("source:" + sources.map(\.rawValue).joined(separator: ","))
        }
        return parts.joined(separator: " ")
    }

    /// The page size of every sidebar list (`DEFAULT_CHAT_PAGE_LIMIT`, `queries/chats.ts:1234`).
    public static let pageLimit = 50

    /// The `offset` for a page parameter: 0 for the first page, then
    /// `(pageParam - 1) * 50` (`queries/chats.ts:1343-1352`).
    public static func offset(forPageParam pageParam: Int) -> Int {
        pageParam <= 0 ? 0 : (pageParam - 1) * pageLimit
    }

    /// `getNextPageParam` (`queries/chats.ts:1336-1341`): another page only
    /// while the last one was full.
    public static func nextPageParam(lastPage: [Chat], pageCount: Int) -> Int? {
        lastPage.count < pageLimit ? nil : pageCount + 1
    }

    /// The `select` of the sidebar list (`queries/chats.ts:1353-1365`): a read
    /// filter also filters rows on the client by `has_unread`.
    public func select(_ page: [Chat]) -> [Chat] {
        switch status {
        case .all: page
        case .read: page.filter { !$0.hasUnread }
        case .unread: page.filter(\.hasUnread)
        }
    }
}
