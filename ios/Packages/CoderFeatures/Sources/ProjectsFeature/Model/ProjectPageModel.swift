import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache
import SkillsKit

/// Screen 16, one project (docs/06 sections 7.5 to 7.9). The project is read
/// out of the project list, never fetched alone (`queries/chatProjects.ts:23-33`).
@MainActor
@Observable
public final class ProjectPageModel {
    public enum Content {
        case loading
        case notFound
        case failed(any Error)
        case loaded(ChatProject)
    }

    public let projectID: String
    public let cache: QueryCache
    public let currentUserID: String
    @ObservationIgnored let service: ProjectsService
    @ObservationIgnored let pins: ProjectPins?
    @ObservationIgnored private let drafts: FormDrafts

    /// The project's skills, built once the project is known.
    public private(set) var skills: SkillsListModel?
    public var toast: CoderToast?
    public private(set) var isDeleting = false
    public let search: ProjectChatSearch
    /// Whether the deployment has automations. The page sets it.
    public private(set) var offersAutomations = false

    /// The project chat list sends `q=archived:false` (`queries/chats.ts:1398-1423`).
    public static let chatParams = ChatListParams(archived: false)

    @ObservationIgnored private let queries: QueryObservations

    public init(projectID: String, cache: QueryCache, service: ProjectsService, currentUserID: String, pins: ProjectPins? = nil,
                drafts: FormDrafts = FormDrafts()) {
        self.projectID = projectID
        self.drafts = drafts
        self.pins = pins
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
        self.currentUserID = currentUserID
        search = ProjectChatSearch(projectID: projectID, cache: cache, service: service)
    }

    // MARK: Lifecycle

    public func start() {
        queries.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        queries.observe(QueryDefinition(key: .entitlements, fetch: service.entitlements))
        queries.observe(QueryDefinition(key: .chatProjects, fetch: service.projects))
        if let pins { queries.observe(pins.query) }
        let service = service
        let projectID = projectID
        let params = Self.chatParams
        queries.observe(InfiniteQueryDefinition<[Chat]>(
            key: chatsKey,
            options: QueryOptions(refetchOnForeground: true),
            initialPageParam: 0,
            nextPageParam: { last, pages in ChatListParams.nextPageParam(lastPage: last, pageCount: pages.count) },
            fetchPage: { pageParam in
                try await service.chats(projectID, params.queryString, ChatListParams.offset(forPageParam: pageParam))
            }
        ))
        syncProjectQueries()
        search.search()
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
        search.stop()
    }

    /// The instructions, access list and skills need the project's
    /// organization; call again whenever the project list changes.
    public func syncProjectQueries() {
        guard let project else { return }
        if skills == nil {
            let cache = cache
            let key = QueryKey.chatProjectSkills(projectID: projectID)
            // Edits refresh the composer's cached list (`queries/chatProjectSkills.ts:44-116`).
            let scope = service.skills(project).refreshing(create: .settled, update: .settled, remove: .settled) {
                cache.invalidate(.key(key))
            }
            let skills = SkillsListModel(kind: .project, scope: scope, canEdit: project.permissions.update, drafts: drafts, owner: projectID)
            self.skills = skills
            Task { await skills.load() }
        } else {
            skills?.canEdit = project.permissions.update
        }
        let service = service
        queries.observe(QueryDefinition(
            key: .chatProjectInstructions(projectID: projectID),
            options: QueryOptions(refetchOnForeground: true),
            fetch: { try await service.instructions(project) }
        ))
        queries.observe(QueryDefinition(key: .chatProjectACL(projectID: projectID), fetch: { try await service.acl(project) }))
        if offersAutomations, let automationsKey {
            let organizationID = project.organizationID
            queries.observe(QueryDefinition(
                key: automationsKey,
                options: QueryOptions(refetchOnForeground: true),
                fetch: { try await service.automations(organizationID) }
            ))
        }
    }

    // MARK: Project

    public var project: ChatProject? {
        cache.data(.chatProjects, as: [ChatProject].self)?.first { $0.id == projectID }
    }

    /// `AgentCreatePage.tsx:119-135`.
    public var content: Content {
        if let projects = cache.data(.chatProjects, as: [ChatProject].self) {
            return projects.first { $0.id == projectID }.map(Content.loaded) ?? .notFound
        }
        if let error = cache.state(.chatProjects).error { return .failed(error) }
        return .loading
    }

    public func retryProject() {
        cache.invalidate(.key(.chatProjects))
    }

    // MARK: Pin (`ProjectCard.tsx`)

    /// "Pin project" or "Unpin project" shows.
    public var canPin: Bool { pins?.canPin == true }

    public var isPinned: Bool { pins?.isPinned(projectID) == true }

    public func togglePin() {
        guard let pins, let project else { return }
        let pinning = !isPinned
        Task {
            do {
                if pinning { try await pins.pin(project) } else { try await pins.unpin(project) }
                // The page itself does not show the pin.
                toast = CoderToast(style: .success, text: L10n.string(pinning ? "pin.done" : "pin.unpinDone"))
            } catch {
                toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string(pinning ? "pin.failed" : "pin.unpinFailed")))
            }
        }
    }

    public var organizations: [Organization] { cache.data(.organizations, as: [Organization].self) ?? [] }

    // MARK: Chat costs (`ProjectChatRow.tsx:51-76`)

    /// `useFeatureVisibility().aibridge` (`ProjectChatsList.tsx:19`).
    public var showsCost: Bool { cache.isFeatureVisible(.aibridge) }

    public enum CostBadge: Equatable {
        case loading
        case value(String, note: ChatCostNote)
    }

    /// `ProjectChatCost`: a placeholder while the first fetch runs, nothing
    /// without data.
    public func costBadge(for chat: Chat) -> CostBadge? {
        guard showsCost else { return nil }
        let key = QueryKey.chatCostTree(rootChatID: chat.costTreeID)
        if let cost = cache.data(key, as: ChatCost.self) {
            return .value(formatCostMicros(cost.totalCostMicros), note: ChatCostNote(unpricedRequestCount: cost.unpricedRequestCount))
        }
        return cache.state(key).isFetching ? .loading : nil
    }

    /// The row does not show the cost; screen readers say it (DECISIONS O19).
    func spokenCost(for chat: Chat) -> [String] {
        guard case .value(let total, let note) = costBadge(for: chat) else { return [] }
        return ["\(total), \(note.accessibilityLabel)", note.message]
    }

    /// Observes a row's cost while the calling task runs.
    public func observeCost(of chat: Chat) async {
        guard showsCost else { return }
        let id = chat.costTreeID
        let cost = service.cost
        await cache.observeUntilCancelled(QueryDefinition.chatCost(rootChatID: id) { try await cost(id) })
    }

    /// `showOrganizations` (`DashboardProvider.tsx:72-76`).
    public var showsOrganization: Bool {
        organizations.count > 1 || cache.isFeatureVisible(.multipleOrganizations)
    }

    /// "Organization": the display name, or "Unknown" when the user's
    /// list does not have it.
    public var organizationLabel: String {
        guard let project, let organization = organizations.first(where: { $0.id == project.organizationID }) else {
            return L10n.string("details.unknown")
        }
        return ProjectsListModel.displayName(organization)
    }

    public var canEdit: Bool { project?.permissions.update ?? false }
    public var canDelete: Bool { project?.permissions.delete ?? false }

    public func makeEditForm() -> ProjectFormModel? {
        guard let project, project.permissions.update else { return nil }
        return drafts.form("project/\(projectID)") {
            ProjectFormModel(mode: .edit(project), service: service, cache: cache)
        }
    }

    // MARK: Chats

    public var chatsKey: QueryKey { .chatProjectList(projectID: projectID, params: Self.chatParams) }
    public var chatsState: QueryState { cache.state(chatsKey) }

    /// Loaded rows minus those archived or moved away since
    /// (`ProjectChatsList.tsx:24-29`). Nil while the first page loads.
    public var chats: [Chat]? {
        cache.data(chatsKey, as: ChatPages.self).map { data in
            data.pages.flatMap { $0 }.filter { Self.shows($0, in: projectID) }
        }
    }

    static func shows(_ chat: Chat, in projectID: String) -> Bool { !chat.archived && chat.projectID == projectID }

    /// The viewer's own pinned chats by `pin_order`; another member's pinned
    /// chat stays under "Chats" (`ProjectChatsListView.tsx:77-96`).
    public var pinnedChats: [Chat] {
        (chats ?? []).filter { $0.pinOrder > 0 && $0.ownerID == currentUserID }.sorted { $0.pinOrder < $1.pinOrder }
    }

    public var unpinnedChats: [Chat] {
        let pinned = Set(pinnedChats.map(\.id))
        return (chats ?? []).filter { !pinned.contains($0.id) }
    }

    public func loadMoreChats() { cache.fetchNextPage(chatsKey) }
    public func retryChats() { cache.invalidate(.key(chatsKey)) }

    public func refresh() async {
        async let projects: Void = cache.refetch(.chatProjects)
        async let chats: Void = cache.refetch(chatsKey)
        async let instructions: Void = cache.refetch(.chatProjectInstructions(projectID: projectID))
        async let acl: Void = cache.refetch(.chatProjectACL(projectID: projectID))
        async let automations: Void = refreshAutomations()
        async let results: Void = search.refresh()
        _ = await (projects, chats, instructions, acl, automations, results)
        await skills?.load()
    }

    /// "Owned by you" or "Owned by {name}" (`ProjectChatRow.tsx:92-95`).
    public func ownerLabel(for chat: Chat) -> String {
        if chat.ownerID == currentUserID { return L10n.string("chat.ownedByYou") }
        let name = [chat.ownerName, chat.ownerUsername].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        return L10n.format("chat.ownedBy", name)
    }

    // MARK: Automations

    private var automationsKey: QueryKey? { project.map { .automations(organizationID: $0.organizationID) } }

    public func setOffersAutomations(_ offers: Bool) {
        guard offers != offersAutomations else { return }
        offersAutomations = offers
        if offers {
            syncProjectQueries()
        } else if let automationsKey {
            queries.release(automationsKey)
        }
    }

    /// Those that start their chats in this project (`project_id`). The
    /// server lists them for the organization and cannot filter by project.
    public var automations: [Automation] {
        guard offersAutomations, let automationsKey else { return [] }
        return (cache.data(automationsKey, as: [Automation].self) ?? []).filter {
            if case .newChat(_, let id) = $0.target { id == projectID } else { false }
        }
    }

    public var automationsError: (any Error)? {
        offersAutomations ? automationsKey.flatMap { cache.state($0).error } : nil
    }

    public func retryAutomations() {
        if let automationsKey { cache.invalidate(.key(automationsKey)) }
    }

    private func refreshAutomations() async {
        if offersAutomations, let automationsKey { await cache.refetch(automationsKey) }
    }

    // MARK: Instructions

    public var instructions: ChatProjectInstructions? {
        cache.data(.chatProjectInstructions(projectID: projectID), as: ChatProjectInstructions.self)
    }

    public var instructionsState: QueryState { cache.state(.chatProjectInstructions(projectID: projectID)) }

    public func retryInstructions() {
        cache.invalidate(.key(.chatProjectInstructions(projectID: projectID)))
    }

    public func makeInstructionsEditor() -> ProjectInstructionsModel? {
        guard let project, project.permissions.update else { return nil }
        return drafts.form("instructions/\(projectID)") {
            ProjectInstructionsModel(project: project, service: service, cache: cache)
        }
    }

    // MARK: Access

    public var acl: ChatProjectACL? { cache.data(.chatProjectACL(projectID: projectID), as: ChatProjectACL.self) }
    public var aclState: QueryState { cache.state(.chatProjectACL(projectID: projectID)) }

    /// The ACL routes return 403 when project sharing is off; the whole
    /// Members block is hidden then (`ProjectDetailsPanel.tsx:78-79`).
    public var isSharingDisabled: Bool { isForbidden(aclState.error) }

    public var accessEntries: [ProjectAccessEntry]? { acl.map(ProjectAccessEntry.entries) }

    /// "Project owner": "You", the owner's name from the access list, or
    /// "Unknown" when that failed. Nil while it loads.
    public var ownerLabel: String? {
        guard let project else { return nil }
        if project.ownerID == currentUserID { return L10n.string("details.you") }
        if let owner = acl?.owner { return ProjectAccessEntry.displayName(name: owner.name, username: owner.username) }
        return aclState.error != nil ? L10n.string("details.unknown") : nil
    }

    public func makeAccessModel() -> ProjectAccessModel? {
        guard let project else { return nil }
        return ProjectAccessModel(project: project, service: service, cache: cache, currentUserID: currentUserID)
    }

    // MARK: Skills

    /// "None", "1 skill" or "{n} skills", plus ", {k} disabled"; "Unknown"
    /// when the list failed (`ProjectDetailsPanelView.tsx:98-108`). Nil
    /// while it loads.
    public var skillsSummary: String? {
        guard let skills else { return nil }
        switch skills.state {
        case .loading: return nil
        case .failed: return L10n.string("details.unknown")
        case .loaded:
            let count = skills.skills.count
            let base = switch count {
            case 0: L10n.string("skills.none")
            case 1: L10n.string("skills.one")
            default: L10n.format("skills.many", count)
            }
            let disabled = skills.disabledCount
            return disabled > 0 ? L10n.format("skills.withDisabled", base, disabled) : base
        }
    }

    // MARK: Delete

    /// Deletes the project. Settled either way, the project list, chat
    /// lists, searches and loaded chats are invalidated, because deleting a
    /// project clears `project_id` on its chats (`queries/chatProjects.ts:66-85`).
    public func delete() async -> Bool {
        guard let project, !isDeleting else { return false }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await service.delete(project)
            Self.invalidateAfterDelete(cache)
            return true
        } catch {
            Self.invalidateAfterDelete(cache)
            toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string("delete.failed")))
            return false
        }
    }

    /// The toast the next screen shows after a delete (`ProjectHeaderSection.tsx:52-60`).
    public static var deletedToast: CoderToast { CoderToast(style: .success, text: L10n.string("delete.done")) }

    static func invalidateAfterDelete(_ cache: QueryCache) {
        cache.invalidate(.chatProjectFamily)
        cache.invalidateChatListQueries()
        cache.invalidateChatSearches()
        cache.invalidate(QueryFilter { if case .chatEntity = $0 { true } else { false } })
    }
}
