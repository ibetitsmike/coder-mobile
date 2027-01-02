import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// Screen 15, the project list (docs/10 screen 15, docs/06 section 7.2), as
/// the web's projects page (`ProjectsPage.tsx`): "Your projects" and
/// "Shared with you", each with the pinned projects first in pin order and
/// the others by last activity. Activity comes from the server's project
/// summaries; a server without them (404) gets the loaded chats' activity
/// and the projects by name.
@MainActor
@Observable
public final class ProjectsListModel {
    public enum Tab: Hashable, CaseIterable, Sendable {
        case yours
        case shared
    }

    public struct Section: Identifiable, Equatable {
        public enum Kind: Hashable {
            case pinned
            case projects
            case yours
            case shared
        }

        public let kind: Kind
        /// Empty for the section after "Pinned", which has no header.
        public let title: String
        public internal(set) var rows: [Row]
        public var id: Kind { kind }
    }

    /// `getActivity` (`ProjectCard.tsx`): the user's own chats in the project.
    public enum Activity: Equatable, Sendable {
        case needsAttention
        case thinking
        case unread(Int)
        case read(Int)
        case noChats
    }

    public struct Row: Identifiable, Equatable {
        public let project: ChatProject
        public let activity: Activity
        public let lastActivityAt: Date?
        public var isPinned = false
        /// The user's own chats in the project.
        public var chatCount = 0
        public var unreadCount = 0
        public var id: String { project.id }
    }

    public let cache: QueryCache
    public let currentUserID: String
    @ObservationIgnored let service: ProjectsService
    /// The chats loaded elsewhere in the app (the Agents list).
    @ObservationIgnored let knownChats: @MainActor () -> [Chat]
    @ObservationIgnored let pins: ProjectPins?
    public var toast: CoderToast?

    @ObservationIgnored private let queries: QueryObservations

    public init(
        cache: QueryCache,
        service: ProjectsService,
        currentUserID: String,
        knownChats: @escaping @MainActor () -> [Chat] = { [] },
        pins: ProjectPins? = nil
    ) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
        self.currentUserID = currentUserID
        self.knownChats = knownChats
        self.pins = pins
    }

    public func start() {
        queries.observe(QueryDefinition(key: .organizations, fetch: service.organizations))
        queries.observe(QueryDefinition(key: .chatProjects, fetch: service.projects))
        if let pins { queries.observe(pins.query) }
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    public var organizations: [Organization]? { cache.data(.organizations, as: [Organization].self) }
    public var projects: [ChatProject]? { cache.data(.chatProjects, as: [ChatProject].self) }
    public var state: QueryState { cache.state(.chatProjects) }

    /// The summaries, or nil while they load and on a server without them.
    var summaries: [ChatProjectSummary]? { pins?.summaries }

    /// The server has no summaries route, or this screen has no pins.
    var summariesUnavailable: Bool {
        guard let pins, !pins.routesMissing else { return true }
        return pins.summaries == nil && (cache.state(.chatProjectSummaries).error as? APIError)?.status == 404
    }

    /// The load error when nothing is cached: the projects', else the
    /// summaries' unless the server has none (`ProjectsPage.tsx`).
    public var loadError: (any Error)? {
        if projects == nil, let error = state.error { return error }
        if !summariesUnavailable, summaries == nil, let error = cache.state(.chatProjectSummaries).error { return error }
        return nil
    }

    /// The rows wait for the projects and, when the server has them, the
    /// summaries.
    public var isLoading: Bool {
        loadError == nil && (projects == nil || (!summariesUnavailable && summaries == nil))
    }


    /// The phone's page has both tabs as groups (DECISIONS O19), the pinned
    /// projects first in each.
    public var groups: [Section] {
        Tab.allCases.compactMap { tab in
            let rows = sections(for: tab).flatMap(\.rows)
            guard !rows.isEmpty else { return nil }
            return Section(
                kind: tab == .yours ? .yours : .shared,
                title: L10n.string(tab == .yours ? "list.group.yours" : "list.group.shared"), rows: rows
            )
        }
    }

    /// The tab that lists the project, nil while it is not loaded. The
    /// tabs split by owner, so a project is in one of them only.
    public func tab(of projectID: String) -> Tab? {
        guard let project = projects?.first(where: { $0.id == projectID }) else { return nil }
        return project.ownerID == currentUserID ? .yours : .shared
    }

    /// "Pinned" in pin order, then the others: by last activity, then name,
    /// with summaries (`compareSummaries`); by name without them.
    public func sections(for tab: Tab) -> [Section] {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("derive.projectSections", span) }
        #endif
        guard let projects, !isLoading, loadError == nil else { return [] }
        let inTab = projects.filter { ($0.ownerID == currentUserID) == (tab == .yours) }
        var pinned: [(row: Row, order: Int)] = []
        var others: [Row] = []
        if !summariesUnavailable, let summaries {
            let byID = Dictionary(summaries.map { ($0.projectID, $0) }, uniquingKeysWith: { first, _ in first })
            for project in inTab {
                let summary = byID[project.id]
                var row = Row(
                    project: project,
                    activity: summary.map(Self.activity) ?? .noChats,
                    lastActivityAt: summary?.lastActivityAt?.date
                )
                row.chatCount = summary?.ownChatCount ?? 0
                row.unreadCount = summary?.ownUnreadCount ?? 0
                if let summary, summary.pinned {
                    row.isPinned = true
                    pinned.append((row, summary.pinOrder))
                } else {
                    others.append(row)
                }
            }
            others.sort { a, b in
                let (timeA, timeB) = (a.lastActivityAt ?? .distantPast, b.lastActivityAt ?? .distantPast)
                return timeA != timeB ? timeA > timeB : Self.precedes(a, b)
            }
        } else {
            let chats = loadedChats()
            others = inTab
                .map { project in
                    let own = chats[project.id] ?? []
                    return Row(
                        project: project, activity: Self.activity(of: own), lastActivityAt: nil,
                        chatCount: own.count, unreadCount: own.filter(\.hasUnread).count
                    )
                }
                .sorted(by: Self.precedes)
        }
        pinned.sort { $0.order != $1.order ? $0.order < $1.order : Self.precedes($0.row, $1.row) }
        var sections: [Section] = []
        if !pinned.isEmpty {
            sections.append(Section(kind: .pinned, title: L10n.string("list.pinned"), rows: pinned.map(\.row)))
        }
        if !others.isEmpty {
            sections.append(Section(kind: .projects, title: "", rows: others))
        }
        return sections
    }

    static func activity(_ summary: ChatProjectSummary) -> Activity {
        if summary.ownNeedsAttention { return .needsAttention }
        if summary.ownRunning { return .thinking }
        if summary.ownUnreadCount > 0 { return .unread(summary.ownUnreadCount) }
        if summary.ownChatCount > 0 { return .read(summary.ownChatCount) }
        return .noChats
    }

    // MARK: Row text (`ProjectCard.tsx`)

    /// The activity label beside the row's icon.
    static func label(_ activity: Activity) -> String {
        switch activity {
        case .needsAttention: L10n.string("list.activity.needsAttention")
        case .thinking: L10n.string("list.activity.thinking")
        case .unread(let count): L10n.format("list.activity.unread", count)
        case .read(let count): L10n.format("list.activity.read", count)
        case .noChats: L10n.string("list.activity.none")
        }
    }

    /// The activity as the row's accessibility value says it.
    static func spokenLabel(_ activity: Activity) -> String {
        switch activity {
        case .unread(let count): count == 1 ? L10n.string("list.a11y.unread.one") : L10n.format("list.a11y.unread", count)
        case .read(let count): count == 1 ? L10n.string("list.a11y.read.one") : L10n.format("list.a11y.read", count)
        default: label(activity)
        }
    }

    /// "Only you" (`isOwnerOnly`), else `formatProjectMembers`. Nil from a
    /// server older than the counts, which sends none (coder/coder#32025).
    static func members(_ project: ChatProject) -> String? {
        guard project.memberCount > 0 else { return nil }
        if isOwnerOnly(project) { return L10n.string("list.onlyYou") }
        return ProjectAccessEntry.members(
            memberCount: project.memberCount,
            groupCount: project.groupCount,
            sharedWithEveryone: project.sharedWithEveryone
        )
    }

    static func isOwnerOnly(_ project: ChatProject) -> Bool {
        project.memberCount == 1 && project.groupCount == 0
    }

    /// `describeProject`: "Pinned. 2 unread chats. Only you. Last activity
    /// 5 minutes ago."
    static func describe(_ row: Row, now: Date) -> String {
        var parts = [spokenLabel(row.activity)]
        if let members = members(row.project) { parts.append(members) }
        if row.isPinned { parts.insert(L10n.string("list.pinned"), at: 0) }
        if let last = row.lastActivityAt {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            parts.append(L10n.format("list.a11y.lastActivity", formatter.localizedString(for: last, relativeTo: now)))
        }
        return parts.joined(separator: ". ") + "."
    }

    /// The user's loaded top-level chats by project.
    private func loadedChats() -> [String: [Chat]] {
        let chats = knownChats().filter { !$0.archived && $0.parentChatID == nil && $0.ownerID == currentUserID }
        return Dictionary(grouping: chats.filter { $0.projectID != nil }, by: { $0.projectID ?? "" })
    }

    /// The summaries' rules.
    private static func activity(of chats: [Chat]) -> Activity {
        if chats.isEmpty { return .noChats }
        if chats.contains(where: { [.requiresAction, .error, .paused].contains($0.shownStatus) }) { return .needsAttention }
        if chats.contains(where: { $0.status == .running || $0.status == .interrupting }) { return .thinking }
        let unread = chats.filter(\.hasUnread).count
        return unread > 0 ? .unread(unread) : .read(chats.count)
    }

    /// "7 chats · 1 automation" in the regular layout.
    static func counts(_ row: Row, automations: Int) -> String {
        var parts = [count(row.chatCount, one: "list.count.chat", many: "list.count.chats", none: "list.activity.none")]
        if automations > 0 { parts.append(count(automations, one: "list.count.automation", many: "list.count.automations", none: "")) }
        return parts.joined(separator: " · ")
    }

    private static func count(_ count: Int, one: String, many: String, none: String) -> String {
        switch count {
        case 0: L10n.string(none)
        case 1: L10n.string(one)
        default: L10n.format(many, count)
        }
    }

    /// `compareNames`: `localeCompare("en-US", { sensitivity: "accent" })`.
    static func precedes(_ a: Row, _ b: Row) -> Bool {
        a.project.name.compare(b.project.name, options: .caseInsensitive, locale: Locale(identifier: "en_US")) == .orderedAscending
    }

    public func refresh() async {
        let hasSummaries = !summariesUnavailable
        async let projects: Void = cache.refetch(.chatProjects)
        if hasSummaries { await cache.refetch(.chatProjectSummaries) }
        await projects
    }

    public func retry() {
        cache.invalidate(.key(.chatProjects))
        cache.invalidate(.key(.chatProjectSummaries))
    }

    // MARK: Pins

    /// "Pin project" and "Unpin project" show.
    public var canPin: Bool { pins?.canPin == true }

    public func setPinned(_ project: ChatProject, _ pinned: Bool) {
        guard let pins else { return }
        Task {
            do {
                if pinned { try await pins.pin(project) } else { try await pins.unpin(project) }
            } catch {
                toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string(pinned ? "pin.failed" : "pin.unpinFailed")))
            }
        }
    }

    /// "Move up" (-1) and "Move down" (1) on a pinned row
    /// (`ProjectFolders.tsx:125-129`). The row swaps with its neighbour in
    /// the tab, so a pin in the other tab cannot make the move a no-op.
    public func movePinned(_ projectID: String, by offset: Int) {
        guard let pins else { return }
        let shown = sections(for: self.tab(of: projectID) ?? .yours).first { $0.kind == .pinned }?.rows.map(\.id) ?? []
        guard let index = shown.firstIndex(of: projectID), shown.indices.contains(index + offset) else { return }
        var order = pins.pinnedIDs
        guard let from = order.firstIndex(of: projectID), let to = order.firstIndex(of: shown[index + offset]) else { return }
        order.swapAt(from, to)
        Task {
            do {
                try await pins.reorder(order)
            } catch {
                toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string("pin.reorderFailed")))
            }
        }
    }

    // MARK: Edit and delete

    public func presentEditForm(_ project: ChatProject) {
        guard project.permissions.update else { return }
        form = ProjectFormModel(mode: .edit(project), service: service, cache: cache)
    }

    /// The project whose delete confirmation shows.
    public var deleting: ChatProject?
    public private(set) var isDeleting = false

    /// Deletes the project as the project page does, with the same
    /// invalidations and toasts.
    public func delete(_ project: ChatProject) async -> Bool {
        guard !isDeleting else { return false }
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await service.delete(project)
            ProjectPageModel.invalidateAfterDelete(cache)
            toast = ProjectPageModel.deletedToast
            return true
        } catch {
            ProjectPageModel.invalidateAfterDelete(cache)
            toast = CoderToast(style: .error, text: errorMessage(error, fallback: L10n.string("delete.failed")))
            return false
        }
    }

    // MARK: Create

    /// The open create or edit form; the add button of the regular layout's column
    /// presents it too.
    public var form: ProjectFormModel?

    public var canCreate: Bool { organizations != nil }

    public func presentCreateForm() {
        form = makeCreateForm()
    }

    public func makeCreateForm() -> ProjectFormModel {
        ProjectFormModel(
            mode: .create(organizations: organizations ?? [], defaultOrganizationID: defaultOrganizationID),
            service: service,
            cache: cache
        )
    }

    /// The organizations the create form offers. Nil while they load.
    public var defaultOrganizationID: String? {
        Self.defaultOrganizationID(organizations ?? [])
    }

    /// `displayName || name`.
    static func displayName(_ organization: Organization) -> String {
        organization.displayName.isEmpty ? organization.name : organization.displayName
    }

    /// The user's default organization, else the first one
    /// (`ChatsSidebar.tsx:108-109`).
    static func defaultOrganizationID(_ organizations: [Organization]) -> String? {
        (organizations.first(where: \.isDefault) ?? organizations.first)?.id
    }
}
