import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// What the viewer may do with a workspace's sharing (DECISIONS P23).
public enum WorkspaceSharingAccess: Sendable {
    case manage
    case view
}

/// "Workspace sharing" (`ShareButton.tsx`, `WorkspaceSharingForm.tsx`,
/// `useWorkspaceSharing.ts`). The web's popover becomes a sheet; the
/// user-or-group autocomplete becomes a pushed searchable list.
@MainActor
@Observable
public final class WorkspaceSharingModel: Identifiable {
    /// A success message for VoiceOver, in the web's toast wording; the ID
    /// makes a repeated message post again.
    public struct Announcement: Equatable, Sendable {
        public let id = UUID()
        public let text: String
    }

    public static let assignableRoles: [WorkspaceRole] = [.use, .admin]

    public nonisolated let id = UUID()
    public let workspaceID: String
    public let organizationID: String
    public let canManage: Bool
    public var selection: ShareTarget?
    public var newRole: WorkspaceRole = .use
    /// The principal whose change is saving, including one being added.
    public private(set) var pendingPrincipalID: String?
    public private(set) var mutationError: (any Error)?
    /// `hasRemovedMember`: a removal keeps its access until the workspace
    /// restarts. Any later add clears it (DECISIONS P23).
    public private(set) var hasRemovedMember = false
    public private(set) var announcement: Announcement?

    @ObservationIgnored let options: ShareTargetOptions
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let queries: QueryObservations

    public init(workspace: Workspace, access: WorkspaceSharingAccess, service: WorkspacesService, cache: QueryCache) {
        workspaceID = workspace.id
        organizationID = workspace.organizationID
        canManage = access == .manage
        self.service = service
        self.cache = cache
        queries = QueryObservations(cache: cache)
        options = ShareTargetOptions(
            members: { [organizationID = workspace.organizationID] in try await service.members(organizationID) },
            groups: { [organizationID = workspace.organizationID] in try await service.groups(organizationID) },
            describe: { errorMessage($0, fallback: L10n.string("error.fallback")) }
        )
    }

    private var aclKey: QueryKey { .workspaceACL(workspaceID: workspaceID) }
    private var settingsKey: QueryKey { .workspaceSharingSettings(organizationID: organizationID) }

    // MARK: Loading

    public func start() {
        let service = service
        let organizationID = organizationID
        let workspaceID = workspaceID
        queries.observe(QueryDefinition(key: settingsKey) { try await service.sharingSettings(organizationID) })
        queries.observe(QueryDefinition(key: aclKey) { try await service.acl(workspaceID) })
    }

    public func stop() { queries.releaseAll() }

    public var settings: WorkspaceSharingSettings? { cache.data(settingsKey, as: WorkspaceSharingSettings.self) }
    public var settingsState: QueryState { cache.state(settingsKey) }
    public var acl: WorkspaceACL? { cache.data(aclKey, as: WorkspaceACL.self) }
    public var aclState: QueryState { cache.state(aclKey) }

    public var isEmpty: Bool { acl.map { $0.users.isEmpty && $0.groups.isEmpty } ?? false }

    public func retrySettings() async {
        await cache.refetch(settingsKey)
    }

    public func retryACL() async {
        await cache.refetch(aclKey)
    }

    // MARK: Picker (`UserOrGroupAutocomplete.tsx`)

    /// The picker leaves out everyone already shared with, but offers the
    /// current user (`AddWorkspaceUserOrGroup.tsx:35-37`).
    var excludedTargetIDs: Set<String> { Set((acl?.groups.map(\.id) ?? []) + (acl?.users.map(\.id) ?? [])) }

    // MARK: Changes

    public var isChangePending: Bool { pendingPrincipalID != nil }
    public var canAdd: Bool { canManage && selection != nil && !isChangePending }

    public func add() async {
        guard let selection, canAdd else { return }
        let request: UpdateWorkspaceACL
        let message: String
        switch selection {
        case .group(let group):
            request = UpdateWorkspaceACL(groupRoles: [group.id: newRole])
            message = L10n.format("sharing.added.group", group.name)
        case .user(let member):
            request = UpdateWorkspaceACL(userRoles: [member.userID: newRole])
            message = L10n.format("sharing.added.user", member.username)
        }
        guard await change(principalID: selection.id, request, announcing: message) else { return }
        hasRemovedMember = false
        if self.selection?.id == selection.id {
            // Keep a selection the user changed while this add saved.
            self.selection = nil
            newRole = .use
        }
    }

    public func setRole(_ role: WorkspaceRole, for user: WorkspaceUser) async {
        guard canManage, user.role != role else { return }
        await change(
            principalID: user.id,
            UpdateWorkspaceACL(userRoles: [user.id: role]),
            announcing: L10n.format("sharing.updated.user", user.username)
        )
    }

    public func setRole(_ role: WorkspaceRole, for group: WorkspaceGroup) async {
        guard canManage, group.role != role else { return }
        await change(
            principalID: group.id,
            UpdateWorkspaceACL(groupRoles: [group.id: role]),
            announcing: L10n.format("sharing.updated.group", role.rawValue)
        )
    }

    public func remove(_ user: WorkspaceUser) async {
        guard canManage else { return }
        let request = UpdateWorkspaceACL(userRoles: [user.id: WorkspaceRole.none])
        if await change(principalID: user.id, request, announcing: L10n.format("sharing.removed.user", user.username)) {
            hasRemovedMember = true
        }
    }

    public func remove(_ group: WorkspaceGroup) async {
        guard canManage else { return }
        let request = UpdateWorkspaceACL(groupRoles: [group.id: WorkspaceRole.none])
        if await change(principalID: group.id, request, announcing: L10n.format("sharing.removed.group", group.name)) {
            hasRemovedMember = true
        }
    }

    /// One change at a time. A success refetches the list before it is
    /// announced (`queries/workspaces.ts:97-101`); a failure shows above it.
    @discardableResult
    private func change(principalID: String, _ request: UpdateWorkspaceACL, announcing message: String) async -> Bool {
        guard !isChangePending else { return false }
        pendingPrincipalID = principalID
        mutationError = nil
        defer { pendingPrincipalID = nil }
        do {
            try await service.updateACL(workspaceID, request)
        } catch {
            mutationError = error
            return false
        }
        await cache.refetch(aclKey)
        announcement = Announcement(text: message)
        return true
    }

    public var mutationErrorText: (title: String, detail: String?)? {
        guard let mutationError else { return nil }
        return (errorMessage(mutationError, fallback: L10n.string("error.fallback")), errorDetail(mutationError))
    }

    // MARK: Labels

    public static func roleLabel(_ role: WorkspaceRole) -> String {
        switch role {
        case .use: L10n.string("sharing.role.use")
        case .admin: L10n.string("sharing.role.admin")
        case .none: ""
        case .unknown(let value): value
        }
    }

    public static func roleDescription(_ role: WorkspaceRole) -> String? {
        switch role {
        case .use: L10n.string("sharing.role.use.description")
        case .admin: L10n.string("sharing.role.admin.description")
        case .none, .unknown: nil
        }
    }
}
