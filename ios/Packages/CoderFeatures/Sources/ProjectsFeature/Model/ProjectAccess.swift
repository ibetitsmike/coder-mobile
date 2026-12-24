import CoderModels
import Foundation

/// One row of a project's access list (`projectAccess.ts`).
public struct ProjectAccessEntry: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The owner has no role: the ACL never lists them and they can
        /// always manage access.
        case owner
        case user(ChatProjectRole)
        case group(ChatProjectRole)
    }

    public let kind: Kind
    public let id: String
    public let name: String
    public let subtitle: String?
    public let picture: String?
    /// The organization's Everyone group, which reaches every member.
    public var isEveryone = false

    public var role: ChatProjectRole? {
        switch kind {
        case .owner: nil
        case .user(let role), .group(let role): role
        }
    }

    public var isGroup: Bool { if case .group = kind { true } else { false } }

    /// `buildAccessEntries`: the owner, then users, then groups, each sorted
    /// by name, because the API returns them in no stable order.
    public static func entries(_ acl: ChatProjectACL) -> [ProjectAccessEntry] {
        let owner = ProjectAccessEntry(
            kind: .owner,
            id: acl.owner.id,
            name: displayName(name: acl.owner.name, username: acl.owner.username),
            subtitle: userSubtitle(name: acl.owner.name, username: acl.owner.username),
            picture: acl.owner.avatarURL
        )
        let users = acl.users.map { user in
            ProjectAccessEntry(
                kind: .user(user.role),
                id: user.id,
                name: displayName(name: user.name, username: user.username),
                subtitle: userSubtitle(name: user.name, username: user.username),
                picture: user.avatarURL
            )
        }
        let groups = acl.groups.map { group in
            ProjectAccessEntry(
                kind: .group(group.role),
                id: group.id,
                name: group.displayName.isEmpty ? group.name : group.displayName,
                subtitle: groupSubtitle(id: group.id, organizationID: group.organizationID, total: group.totalMemberCount),
                picture: group.avatarURL,
                isEveryone: group.id == group.organizationID
            )
        }
        return [owner] + users.sorted(by: compare) + groups.sorted(by: compare)
    }

    /// The members heading (`ProjectDetailsPanelView.tsx:270-276`): the
    /// member count includes the owner.
    public static func heading(_ entries: [ProjectAccessEntry]) -> String {
        let groups = entries.filter(\.isGroup)
        return members(
            memberCount: entries.count - groups.count,
            groupCount: groups.count,
            sharedWithEveryone: groups.contains(where: \.isEveryone)
        )
    }

    /// `formatProjectMembers` (`projectAccess.ts:45-67`), such as "2 members,
    /// 1 group". The Everyone group is named first instead of counted,
    /// because it reaches the whole organization.
    public static func members(memberCount: Int, groupCount: Int, sharedWithEveryone: Bool) -> String {
        var parts = [memberCount == 1 ? L10n.string("access.oneMember") : L10n.format("access.members", memberCount)]
        if sharedWithEveryone { parts.insert(L10n.string("access.everyone"), at: 0) }
        let otherGroups = sharedWithEveryone ? groupCount - 1 : groupCount
        if otherGroups > 0 {
            parts.append(otherGroups == 1 ? L10n.string("access.oneGroup") : L10n.format("access.groups", otherGroups))
        }
        return parts.joined(separator: L10n.string("access.separator"))
    }

    /// `getGroupSubtitle` (`site/src/modules/groups/index.ts:46-59`).
    static func groupSubtitle(id: String, organizationID: String, total: Int) -> String {
        if id == organizationID { return L10n.string("access.group.everyone") }
        return total == 1 ? L10n.string("access.oneMember") : L10n.format("access.members", total)
    }

    static func displayName(name: String?, username: String) -> String {
        if let name, !name.isEmpty { return name }
        return username
    }

    private static func userSubtitle(name: String?, username: String) -> String? {
        if let name, !name.isEmpty { return username }
        return nil
    }

    /// `localeCompare` with base sensitivity and numeric ordering, then the ID.
    private static func compare(_ a: ProjectAccessEntry, _ b: ProjectAccessEntry) -> Bool {
        let order = a.name.compare(b.name, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
        if order != .orderedSame { return order == .orderedAscending }
        return a.id < b.id
    }
}
