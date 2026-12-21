import CoderAPI
import CoderModels
import Foundation
import QueryCache

/// One project in the title menu or the "All projects" sheet.
public struct ScopeProjectRow: Identifiable, Equatable {
    public var project: ChatProject
    public var label: String
    public var activity: ProjectActivity?
    public var id: String { project.id }
}

/// What the title and its menu show (SPEC sections 3 and 4).
public struct ScopeMenu: Equatable {
    public enum Availability: Equatable {
        /// No organization, or a server without the projects route: a plain
        /// "Agents" title and no menu (SPEC row 1).
        case unavailable
        case loading
        /// The project list failed with nothing cached (SPEC row 2).
        case failed
        case loaded
    }

    public var availability: Availability
    public var title: String
    public var scopedProjectID: String?
    public var hasUnreadElsewhere: Bool
    public var allChatsHasUnread: Bool
    public var rows: [ScopeProjectRow]
    public var projectCount: Int
    /// More projects than the capacity: the "All projects" row.
    public var showsAllProjects: Bool
    /// A project left out of the menu has an unread chat.
    public var hiddenHaveUnread: Bool
    public var canCreateProject: Bool
}

/// A group of the "All projects" sheet: one per organization when the
/// deployment shows organizations, else one without a title.
public struct ScopeProjectSection: Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var rows: [ScopeProjectRow]
}

extension AgentsListModel {
    /// Data older than this is refetched when the menu opens (SPEC 5.1).
    static let projectsMenuStaleAge: TimeInterval = 60

    public var projectsAvailability: ScopeMenu.Availability {
        guard let organizations else { return .loading }
        if organizations.isEmpty { return .unavailable }
        if cache.data(.chatProjects, as: [ChatProject].self) != nil { return .loaded }
        let state = cache.state(.chatProjects)
        guard state.status == .error else { return .loading }
        return (state.error as? APIError)?.status == 404 ? .unavailable : .failed
    }

    /// `showOrganizations` (`DashboardProvider.tsx:72-76`).
    public var showsOrganizations: Bool {
        (organizations?.count ?? 0) > 1 || cache.isFeatureVisible(.multipleOrganizations)
    }

    /// The summaries once loaded; nil on a server without them.
    public var projectSummaries: [ChatProjectSummary]? { pins?.summaries }

    /// The pinned project IDs in pin order.
    public var pinnedProjectIDs: [String] { pins?.pinnedIDs ?? [] }

    /// "Pin project" and "Unpin project" show.
    public var canPinProjects: Bool { pins?.canPin == true }

    /// The marks: the summaries', else the loaded chats'.
    func projectActivity(_ loaded: [Chat]) -> [String: ProjectActivity] {
        if let summaries = projectSummaries { return ProjectScopeRules.activity(summaries) }
        return ProjectScopeRules.activity(loaded)
    }

    func projectLabels(_ projects: [ChatProject]) -> [String: String] {
        ProjectScopeRules.labels(projects, organizations: organizations ?? [])
    }

    /// The scoped project's label: the project list's, else the stored one
    /// while the list loads.
    public var scopeLabel: String? {
        guard let projectID else { return nil }
        if let projects, projects.contains(where: { $0.id == projectID }) { return projectLabels(projects)[projectID] }
        return storedScopeLabel
    }

    public func scopeMenu(capacity: Int) -> ScopeMenu {
        let availability = projectsAvailability
        let projects = availability == .loaded ? (projects ?? []) : []
        let loaded = loadedChats
        let labels = projectLabels(projects)
        let summaries = projectSummaries
        let activity = projectActivity(loaded)
        let menu = ProjectScopeRules.menuProjects(
            projects, pinnedIDs: pinnedProjectIDs, scopedProjectID: projectID, recentIDs: recentProjectIDs, capacity: capacity
        )
        let shown = Set(menu.visible.map(\.id))
        let title: String = switch availability {
        case .unavailable: L10n.string("agents.title")
        default: scopeLabel ?? L10n.string("scope.all_chats")
        }
        return ScopeMenu(
            availability: availability,
            title: title,
            scopedProjectID: projectID,
            hasUnreadElsewhere: ProjectScopeRules.hasUnreadElsewhere(scopedProjectID: projectID, chats: loaded, summaries: summaries),
            allChatsHasUnread: loaded.contains(where: \.hasUnread) || summaries?.contains { $0.ownUnreadCount > 0 } == true,
            rows: menu.visible.map { ScopeProjectRow(project: $0, label: labels[$0.id] ?? $0.name, activity: activity[$0.id]) },
            projectCount: projects.count,
            showsAllProjects: menu.hasMore,
            hiddenHaveUnread: menu.hasMore && (loaded.contains { chat in
                chat.hasUnread && chat.projectID.map { !shown.contains($0) && labels[$0] != nil } == true
            } || summaries?.contains { $0.ownUnreadCount > 0 && !shown.contains($0.projectID) && labels[$0.projectID] != nil } == true),
            canCreateProject: availability == .loaded
        )
    }

    /// The sheet's groups, filtered by a case-insensitive substring of the
    /// label (SPEC 7): the pinned projects first, in pin order across
    /// organizations, then the others.
    public func allProjectsSections(search: String) -> [ScopeProjectSection] {
        let projects = projects ?? []
        let labels = projectLabels(projects)
        let activity = projectActivity(loadedChats)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinnedIDs = pinnedProjectIDs
        let pinnedSet = Set(pinnedIDs)
        let matching = ProjectScopeRules.pinnedFirst(projects, pinnedIDs: pinnedIDs).compactMap { project -> ScopeProjectRow? in
            let label = labels[project.id] ?? project.name
            guard query.isEmpty || label.localizedCaseInsensitiveContains(query) else { return nil }
            return ScopeProjectRow(project: project, label: label, activity: activity[project.id])
        }
        let pinned = matching.filter { pinnedSet.contains($0.id) }
        let rows = matching.filter { !pinnedSet.contains($0.id) }
        var sections = pinned.isEmpty ? [] : [ScopeProjectSection(id: "pinned", title: L10n.string("scope.pinned"), rows: pinned)]
        guard showsOrganizations else {
            return sections + (rows.isEmpty ? [] : [ScopeProjectSection(id: "all", title: nil, rows: rows)])
        }
        var order: [String] = []
        var grouped: [String: [ScopeProjectRow]] = [:]
        for row in rows {
            if grouped[row.project.organizationID] == nil { order.append(row.project.organizationID) }
            grouped[row.project.organizationID, default: []].append(row)
        }
        sections += order.map { organizationID in
            let organization = organizations?.first { $0.id == organizationID }
            let name = organization.map { $0.displayName.isEmpty ? $0.name : $0.displayName }
            return ScopeProjectSection(id: organizationID, title: name, rows: grouped[organizationID] ?? [])
        }
        return sections
    }

    /// The menu opened: refetch projects older than a minute. A refetch in
    /// flight or a fresh result keeps the menu from asking again.
    public func refreshProjectsIfStale() {
        guard showsProjects else { return }
        let state = cache.state(.chatProjects)
        guard !state.isFetching else { return }
        refreshSummariesIfStale()
        if let updatedAt = state.dataUpdatedAt, clock().timeIntervalSince(updatedAt) < Self.projectsMenuStaleAge { return }
        cache.invalidate(.key(.chatProjects))
    }

    private func refreshSummariesIfStale() {
        guard pins != nil else { return }
        let state = cache.state(.chatProjectSummaries)
        guard !state.isFetching else { return }
        if let updatedAt = state.dataUpdatedAt, clock().timeIntervalSince(updatedAt) < Self.projectsMenuStaleAge { return }
        cache.invalidate(.key(.chatProjectSummaries))
    }

    /// The menu's "Retry" after the project list failed.
    public func retryProjects() {
        cache.invalidate(.key(.chatProjects))
        if pins != nil { cache.invalidate(.key(.chatProjectSummaries)) }
    }

    /// "Pin project" and "Unpin project" in the "All projects" sheet. A
    /// failure shows the web's toast through `onError`.
    public func setPinned(_ project: ChatProject, _ pinned: Bool, onError: @escaping @MainActor (String) -> Void) {
        guard let pins else { return }
        Task {
            do {
                if pinned { try await pins.pin(project) } else { try await pins.unpin(project) }
            } catch {
                onError(errorMessage(error, fallback: L10n.string(pinned ? "scope.pin_failed" : "scope.unpin_failed")))
            }
        }
    }
}
