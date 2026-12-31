import CoderModels
import Foundation
import Observation

/// A user or group that something can be shared with.
public enum ShareTarget: Identifiable, Hashable, Sendable {
    case group(Group)
    case user(OrganizationMemberWithUserData)

    public var id: String {
        switch self {
        case .group(let group): group.id
        case .user(let member): member.userID
        }
    }

    public var isGroup: Bool { if case .group = self { true } else { false } }
}

/// The members and groups of one organization, which load when the picker
/// opens (`UserOrGroupAutocomplete.tsx`).
@MainActor
@Observable
public final class ShareTargetOptions {
    public private(set) var error: String?
    private var members: [OrganizationMemberWithUserData]?
    private var groups: [Group]?

    @ObservationIgnored private let fetchMembers: @Sendable () async throws -> [OrganizationMemberWithUserData]
    @ObservationIgnored private let fetchGroups: @Sendable () async throws -> [Group]
    @ObservationIgnored private let describe: (any Error) -> String

    public init(
        members: @escaping @Sendable () async throws -> [OrganizationMemberWithUserData],
        groups: @escaping @Sendable () async throws -> [Group],
        describe: @escaping (any Error) -> String
    ) {
        fetchMembers = members
        fetchGroups = groups
        self.describe = describe
    }

    public var isLoaded: Bool { members != nil && groups != nil }

    public func load() async {
        guard !isLoaded else { return }
        async let members = fetchMembers()
        async let groups = fetchGroups()
        do {
            self.members = try await members
            self.groups = try await groups
            error = nil
        } catch {
            self.error = describe(error)
        }
    }

    /// Groups first, then members, by case-insensitive substring, without
    /// the `excluded` IDs (`UserOrGroupAutocomplete.tsx:80-115`).
    public func matching(_ query: String, excluding excluded: Set<String>) -> [ShareTarget] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let groups = (groups ?? []).filter { group in
            filter.isEmpty || "\(group.displayName) \(group.name)".trimmingCharacters(in: .whitespaces).lowercased().contains(filter)
        }
        let members = (members ?? []).filter { member in
            filter.isEmpty || "\(member.name ?? "") \(member.username) \(member.email)".lowercased().contains(filter)
        }
        return (groups.map(ShareTarget.group) + members.map(ShareTarget.user)).filter { !excluded.contains($0.id) }
    }
}

extension SharedGroup {
    /// `getGroupSubtitle` (`site/src/modules/groups/index.ts:46-59`).
    public var subtitle: String {
        if isEveryone { return DK.string("share.group.everyone") }
        return totalMemberCount == 1 ? DK.string("share.group.oneMember") : DK.format("share.group.members", totalMemberCount)
    }
}
