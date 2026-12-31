import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// "Manage access" and "View access" (`ProjectAccessDialog.tsx`, docs/06
/// section 7.9). Rebuilt on every open; opening refetches the access list
/// (`ProjectDetailsPanel.tsx:141-149`).
@MainActor
@Observable
public final class ProjectAccessModel: Identifiable {
    /// The roles a principal can be given; `""` only removes.
    public static let assignableRoles: [ChatProjectRole] = [.use, .admin]

    public nonisolated let id = UUID()
    public let project: ChatProject
    public let currentUserID: String
    public var selection: ShareTarget?
    public var newRole: ChatProjectRole = .use
    /// The principal whose change is saving, including one being added.
    public private(set) var pendingPrincipalID: String?
    public private(set) var mutationError: (any Error)?

    @ObservationIgnored let options: ShareTargetOptions
    @ObservationIgnored private let service: ProjectsService
    @ObservationIgnored private let cache: QueryCache

    init(project: ChatProject, service: ProjectsService, cache: QueryCache, currentUserID: String) {
        self.project = project
        self.service = service
        self.cache = cache
        self.currentUserID = currentUserID
        options = ShareTargetOptions(
            members: { [organizationID = project.organizationID] in try await service.members(organizationID) },
            groups: { [organizationID = project.organizationID] in try await service.groups(organizationID) },
            describe: { errorMessage($0, fallback: L10n.string("error.generic")) }
        )
    }

    private var aclKey: QueryKey { .chatProjectACL(projectID: project.id) }

    /// The live project, whose permissions a change can revoke.
    private var liveProject: ChatProject {
        cache.data(.chatProjects, as: [ChatProject].self)?.first { $0.id == project.id } ?? project
    }

    public var canManage: Bool { liveProject.permissions.share }
    public var title: String { L10n.string(canManage ? "access.manage" : "access.view") }

    public var entries: [ProjectAccessEntry]? {
        cache.data(aclKey, as: ChatProjectACL.self).map(ProjectAccessEntry.entries)
    }

    public var loadState: QueryState { cache.state(aclKey) }

    public func open() {
        cache.invalidate(.key(aclKey))
    }

    public func retry() async {
        await cache.refetch(aclKey)
    }

    public var isChangePending: Bool { pendingPrincipalID != nil }

    /// Whether a row has a role control and a Remove action: managers only,
    /// never for the owner or the viewer's own row (`:376-377`).
    public func isEditable(_ entry: ProjectAccessEntry) -> Bool {
        guard canManage else { return false }
        switch entry.kind {
        case .owner: return false
        case .user: return entry.id != currentUserID
        case .group: return true
        }
    }

    // MARK: Picker (`UserOrGroupAutocomplete.tsx`)

    /// The picker leaves out everyone already listed and the current user.
    var excludedTargetIDs: Set<String> { Set((entries ?? []).map(\.id) + [currentUserID]) }

    // MARK: Changes

    public var canAdd: Bool { canManage && selection != nil && !isChangePending }

    public func add() async {
        guard let selection, canAdd else { return }
        let request = selection.isGroup
            ? UpdateChatProjectACL(groupRoles: [selection.id: newRole])
            : UpdateChatProjectACL(userRoles: [selection.id: newRole])
        if await change(principalID: selection.id, request), self.selection?.id == selection.id {
            // Keep a selection the user changed while this add saved.
            self.selection = nil
            newRole = .use
        }
    }

    public func setRole(_ role: ChatProjectRole, for entry: ProjectAccessEntry) async {
        guard isEditable(entry), entry.role != role else { return }
        await change(principalID: entry.id, request(for: entry, role: role))
    }

    public func remove(_ entry: ProjectAccessEntry) async {
        guard isEditable(entry) else { return }
        await change(principalID: entry.id, request(for: entry, role: ChatProjectRole.none))
    }

    private func request(for entry: ProjectAccessEntry, role: ChatProjectRole) -> UpdateChatProjectACL {
        entry.isGroup ? UpdateChatProjectACL(groupRoles: [entry.id: role]) : UpdateChatProjectACL(userRoles: [entry.id: role])
    }

    /// One change at a time. Settled either way, the project list and the
    /// access list are refetched, because a change can revoke the viewer's
    /// own admin (`queries/chatProjects.ts:133-144`).
    @discardableResult
    private func change(principalID: String, _ request: UpdateChatProjectACL) async -> Bool {
        guard !isChangePending else { return false }
        pendingPrincipalID = principalID
        mutationError = nil
        defer { pendingPrincipalID = nil }
        let succeeded: Bool
        do {
            try await service.updateACL(liveProject, request)
            succeeded = true
        } catch {
            mutationError = error
            succeeded = false
        }
        cache.invalidate(.key(.chatProjects))
        await cache.refetch(aclKey)
        return succeeded
    }

    /// The alert title and body (`:140-152`). A 403's generic detail is
    /// about viewing, so it gets its own body.
    public var mutationErrorText: (title: String, detail: String?)? {
        guard let mutationError else { return nil }
        let title = errorMessage(mutationError, fallback: L10n.string("access.changeFailed"))
        let detail = isForbidden(mutationError) ? L10n.string("access.forbidden") : errorDetail(mutationError)
        return (title, detail)
    }

    public static func roleLabel(_ role: ChatProjectRole) -> String {
        switch role {
        case .admin: L10n.string("access.role.admin")
        case .use: L10n.string("access.role.member")
        case .none: ""
        case .unknown(let value): value
        }
    }

    public static func roleDescription(_ role: ChatProjectRole) -> String {
        L10n.string(role == .admin ? "access.role.admin.description" : "access.role.member.description")
    }
}
