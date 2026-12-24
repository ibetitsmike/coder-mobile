#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import WorkspacesFeature

/// coder-dev-jordan's sharing: who may share it, what it is shared
/// with, and whether the page opens the sheet once loaded. Changes apply to
/// an in-memory list, so adding and removing work in the harness.
@MainActor
struct HarnessSharing {
    enum Fixture {
        /// Shared with two groups and two users; the viewer may share.
        case shared
        /// Shared with nobody; the viewer may share.
        case empty
        /// The organization turned sharing off; the viewer may share.
        case disabled
        /// The settings fail to load; the viewer may share.
        case settingsError
        /// The viewer may read the workspace but not share it.
        case readOnly
        /// A reader on an organization with sharing off: no entry at all.
        case readOnlyDisabled
    }

    var fixture: Fixture
    var opens = true

    private static let organizationID = WorkspacesHarness.organizationID
    private static let platformGroupID = "6f1c2a0e-0000-4000-8000-0000000003a1"
    private static let dataGroupID = "6f1c2a0e-0000-4000-8000-0000000003a2"

    func apply(to service: inout WorkspacesService) {
        let fixture = fixture
        let canShare = fixture != .readOnly && fixture != .readOnlyDisabled
        service.permissions = { _ in
            ["updateWorkspace": canShare, "readWorkspace": true, "shareWorkspace": canShare]
        }
        service.sharingSettings = { _ in
            switch fixture {
            case .settingsError:
                throw APIError.http(status: 500, response: APIErrorResponse(message: "Internal error fetching workspace sharing settings."), body: nil)
            case .disabled, .readOnlyDisabled:
                return WorkspaceSharingSettings(sharingDisabled: true, shareableWorkspaceOwners: .none)
            default:
                return WorkspaceSharingSettings(sharingDisabled: false)
            }
        }
        let acl = LockedValue(fixture == .empty ? WorkspaceACL(users: [], groups: []) : Self.sampleACL)
        service.acl = { _ in
            try await Task.sleep(for: .milliseconds(150))
            return acl.value
        }
        let groups = Self.groups
        let members = Self.members
        service.updateACL = { _, request in
            try await Task.sleep(for: .milliseconds(400))
            acl.withLock { acl in
                for (id, role) in request.groupRoles ?? [:] {
                    acl.groups.removeAll { $0.id == id && role == .none }
                    if let index = acl.groups.firstIndex(where: { $0.id == id }) {
                        acl.groups[index].role = role
                    } else if role != .none, let group = groups.first(where: { $0.id == id }) {
                        acl.groups.append(Self.workspaceGroup(group, role: role))
                    }
                }
                for (id, role) in request.userRoles ?? [:] {
                    acl.users.removeAll { $0.id == id && role == .none }
                    if let index = acl.users.firstIndex(where: { $0.id == id }) {
                        acl.users[index].role = role
                    } else if role != .none, let member = members.first(where: { $0.userID == id }) {
                        acl.users.append(WorkspaceUser(id: member.userID, username: member.username, name: member.name, avatarURL: member.avatarURL, role: role))
                    }
                }
            }
        }
        service.members = { _ in members }
        service.groups = { _ in groups }
    }

    nonisolated private static func workspaceGroup(_ group: Group, role: WorkspaceRole) -> WorkspaceGroup {
        WorkspaceGroup(
            id: group.id,
            name: group.name,
            displayName: group.displayName,
            organizationID: group.organizationID,
            members: group.members,
            totalMemberCount: group.totalMemberCount,
            avatarURL: group.avatarURL,
            quotaAllowance: group.quotaAllowance,
            source: group.source,
            organizationName: group.organizationName,
            organizationDisplayName: group.organizationDisplayName,
            role: role
        )
    }

    private static func group(_ id: String, _ name: String, display: String, members: Int) -> Group {
        AgentsHarness.decode(Group.self, [
            "id": id, "name": name, "display_name": display, "organization_id": organizationID,
            "members": [], "total_member_count": members, "avatar_url": name == "platform" ? "/icon/docker.svg" : "", "quota_allowance": 0,
            "source": "user", "organization_name": "example-corp", "organization_display_name": "Example Corp",
        ])
    }

    static let groups: [Group] = [
        group(organizationID, "Everyone", display: "", members: 42),
        group(platformGroupID, "platform", display: "Platform team", members: 6),
        group(dataGroupID, "data-science", display: "Data science", members: 1),
    ]

    private static func member(_ n: Int, _ username: String, _ name: String) -> OrganizationMemberWithUserData {
        AgentsHarness.decode(OrganizationMemberWithUserData.self, [
            "user_id": "6f1c2a0e-0000-4000-8000-00000000030\(n)", "organization_id": organizationID,
            "created_at": "2026-01-05T10:00:00Z", "updated_at": "2026-01-05T10:00:00Z", "roles": [],
            "username": username, "name": name, "avatar_url": username == "alex" ? "https://example.com/portrait.png" : "", "email": "\(username)@example.com",
            "status": "active", "login_type": "password", "user_created_at": "2026-01-05T10:00:00Z",
            "user_updated_at": "2026-01-05T10:00:00Z", "global_roles": [], "has_ai_seat": false,
        ])
    }

    static let members: [OrganizationMemberWithUserData] = [
        member(1, "alex", "Alex Rivera"),
        member(2, "sam", "Sam Okafor"),
        member(3, "priya", "Priya Natarajan"),
        member(4, "morgan", "Morgan Chen"),
    ]

    private static let sampleACL = WorkspaceACL(
        users: [
            WorkspaceUser(id: members[0].userID, username: "alex", name: "Alex Rivera", avatarURL: members[0].avatarURL, role: .admin),
            WorkspaceUser(id: members[1].userID, username: "sam", name: "Sam Okafor", role: .use),
        ],
        groups: [
            workspaceGroup(groups[1], role: .use),
            workspaceGroup(groups[0], role: .use),
        ]
    )
}
#endif
