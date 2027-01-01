import CoderModels
import CoreGraphics
import Foundation

/// A project's mark in the title menu (DECISIONS.md O8): from the
/// server's project summaries, else from the loaded chats. Needs
/// attention wins over working, and working over unread.
public enum ProjectActivity: Sendable, Equatable {
    case needsAttention
    case working
    case unread
}

/// The rules behind the Agents list's project scope (DECISIONS.md O8).
public enum ProjectScopeRules {
    /// Rows the title menu's project section holds, "All projects" included,
    /// so the system menu does not scroll at the default text size. From
    /// iOS 26 simulator measurements (DECISIONS.md O8): rows are 42 pt, the
    /// two dividers and the padding 56 pt, and the menu is at most 518 pt
    /// tall and ends at least 65 pt above the window's bottom. The other
    /// rows are "All chats", "New project" and "Manage projects", plus
    /// "Project settings" where the menu carries it. Accessibility sizes
    /// take two more rows and may still scroll. Never fewer than two: one
    /// project and "All projects".
    public static func menuCapacity(
        windowHeight: CGFloat, isAccessibilitySize: Bool, showsProjectSettings: Bool
    ) -> Int {
        let menuHeight = min(518, windowHeight - 65)
        let rows = Int(((menuHeight - 56) / 42).rounded(.down))
        let capacity = rows - (showsProjectSettings ? 4 : 3) - (isAccessibilitySize ? 2 : 0)
        return max(2, capacity)
    }

    /// The menu's projects: the pinned ones in pin order, then the rest in
    /// server order (`ProjectFolders.tsx:157`). When they do not all fit,
    /// "All projects" takes the last row, and the pinned projects are kept
    /// first, then the scoped one, then the recently chosen ones, then
    /// server order fills the rest.
    public static func menuProjects(
        _ projects: [ChatProject], pinnedIDs: [String] = [], scopedProjectID: String?, recentIDs: [String], capacity: Int
    ) -> (visible: [ChatProject], hasMore: Bool) {
        let ordered = pinnedFirst(projects, pinnedIDs: pinnedIDs)
        guard projects.count > capacity else { return (ordered, false) }
        let capacity = capacity - 1
        let known = Set(projects.map(\.id))
        var chosen: [String] = []
        for id in pinnedIDs + [scopedProjectID].compactMap(\.self) + recentIDs + projects.map(\.id)
        where chosen.count < capacity && known.contains(id) && !chosen.contains(id) {
            chosen.append(id)
        }
        let picked = Set(chosen)
        return (ordered.filter { picked.contains($0.id) }, true)
    }

    /// The pinned projects in `pinnedIDs` order, then the others in their order.
    public static func pinnedFirst(_ projects: [ChatProject], pinnedIDs: [String]) -> [ChatProject] {
        guard !pinnedIDs.isEmpty else { return projects }
        let byID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pinned = Set(pinnedIDs)
        return pinnedIDs.compactMap { byID[$0] } + projects.filter { !pinned.contains($0.id) }
    }

    /// "{name} ({organization})" for a name another organization also
    /// uses, compared case-insensitively (`projectGrouping.ts:118-149`,
    /// `ProjectFolders.tsx:211-213`).
    public static func labels(_ projects: [ChatProject], organizations: [Organization]) -> [String: String] {
        var organizationsByName: [String: Set<String>] = [:]
        for project in projects {
            organizationsByName[project.name.lowercased(), default: []].insert(project.organizationID)
        }
        var labels: [String: String] = [:]
        for project in projects {
            labels[project.id] = project.name
            guard (organizationsByName[project.name.lowercased()]?.count ?? 0) > 1,
                  let organization = organizations.first(where: { $0.id == project.organizationID })
            else { continue }
            let name = organization.displayName.isEmpty ? organization.name : organization.displayName
            labels[project.id] = "\(project.name) (\(name))"
        }
        return labels
    }

    /// One mark per project from the server's summaries of the user's own
    /// chats, which count chats no page has loaded (`ProjectCard.tsx`).
    public static func activity(_ summaries: [ChatProjectSummary]) -> [String: ProjectActivity] {
        var marks: [String: ProjectActivity] = [:]
        for summary in summaries {
            if summary.ownNeedsAttention {
                marks[summary.projectID] = .needsAttention
            } else if summary.ownRunning {
                marks[summary.projectID] = .working
            } else if summary.ownUnreadCount > 0 {
                marks[summary.projectID] = .unread
            }
        }
        return marks
    }

    /// One mark per project from the loaded, unarchived chats, for a server
    /// without summaries.
    public static func activity(_ chats: [Chat]) -> [String: ProjectActivity] {
        var marks: [String: ProjectActivity] = [:]
        for chat in chats where !chat.archived {
            guard let projectID = chat.projectID else { continue }
            if chat.status == .running {
                marks[projectID] = .working
            } else if chat.hasUnread, marks[projectID] == nil {
                marks[projectID] = .unread
            }
        }
        return marks
    }

    /// The title's dot: scoped, and an unread chat outside the project is
    /// loaded or another project's summary counts one. Summaries leave out
    /// chats in no project, so the loaded chats still count.
    public static func hasUnreadElsewhere(
        scopedProjectID: String?, chats: [Chat], summaries: [ChatProjectSummary]? = nil
    ) -> Bool {
        guard let scopedProjectID else { return false }
        if summaries?.contains(where: { $0.projectID != scopedProjectID && $0.ownUnreadCount > 0 }) == true { return true }
        return chats.contains { !$0.archived && $0.hasUnread && $0.projectID != scopedProjectID }
    }

    /// The project a stored scope names once a fresh project list arrives:
    /// nil when it is gone (SPEC rows 14 and 15).
    public static func reconcile(scopedProjectID: String?, projects: [ChatProject]) -> String? {
        guard let scopedProjectID, projects.contains(where: { $0.id == scopedProjectID }) else { return nil }
        return scopedProjectID
    }
}

/// The scope and the recently chosen projects, kept on the device per
/// deployment and user. Nothing is written to the server.
public struct ProjectScopeStore {
    public struct Scope: Codable, Equatable, Sendable {
        public var projectID: String
        /// Shown as the title until the project list loads (SPEC row 27).
        public var label: String

        public init(projectID: String, label: String) {
            self.projectID = projectID
            self.label = label
        }
    }

    static let recentLimit = 8

    private let defaults: UserDefaults
    private let namespace: String
    private let canWrite: () -> Bool

    /// `namespace` names the deployment and the user, as
    /// `NotificationSettings.scope(deployment:userID:)` does.
    public init(defaults: UserDefaults = .standard, namespace: String, canWrite: @escaping () -> Bool = { true }) {
        self.defaults = defaults
        self.namespace = namespace
        self.canWrite = canWrite
    }

    private var scopeKey: String { "\(namespace).agents.project-scope" }
    private var recentKey: String { "\(namespace).agents.recent-project-ids" }

    public var scope: Scope? {
        guard let data = defaults.data(forKey: scopeKey) else { return nil }
        return try? JSONDecoder().decode(Scope.self, from: data)
    }

    public func setScope(_ scope: Scope?) {
        guard canWrite() else { return }
        if let scope, let data = try? JSONEncoder().encode(scope) {
            defaults.set(data, forKey: scopeKey)
        } else {
            defaults.removeObject(forKey: scopeKey)
        }
    }

    public var recentIDs: [String] { defaults.stringArray(forKey: recentKey) ?? [] }

    public func recordChosen(_ projectID: String) {
        guard canWrite() else { return }
        let ids = [projectID] + recentIDs.filter { $0 != projectID }
        defaults.set(Array(ids.prefix(Self.recentLimit)), forKey: recentKey)
    }

    /// Drops the IDs of projects that no longer exist.
    public func keepRecent(_ projectIDs: Set<String>) {
        guard canWrite() else { return }
        let ids = recentIDs
        let kept = ids.filter(projectIDs.contains)
        if kept != ids { defaults.set(kept, forKey: recentKey) }
    }
}
