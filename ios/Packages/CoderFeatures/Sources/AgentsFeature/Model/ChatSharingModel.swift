import CoderAPI
import CoderModels
import Foundation
import Observation
import UIKit

/// The "Chat sharing" sheet (`ChatSharingPopover.tsx`, docs/06 section 6).
/// Rebuilt on every open, so selections and errors never carry over.
@MainActor
@Observable
public final class ChatSharingModel: Identifiable {
    public enum Option: Identifiable, Hashable, Sendable {
        case group(Group)
        case user(OrganizationMemberWithUserData)

        public var id: String {
            switch self {
            case .group(let group): group.id
            case .user(let member): member.userID
            }
        }
    }

    public let chat: Chat
    public private(set) var acl: ChatACL?
    public private(set) var isLoading = true
    /// The load error or the last change's error, shown at the top.
    public private(set) var errorText: String?
    public private(set) var isMutating = false
    public var selection: Option?
    public private(set) var copiedLink = false

    public private(set) var memberOptions: [OrganizationMemberWithUserData]?
    public private(set) var groupOptions: [Group]?
    public private(set) var optionsError: String?

    @ObservationIgnored private let service: ChatActionsService
    @ObservationIgnored private let currentUserID: String
    @ObservationIgnored private let deploymentURL: URL
    @ObservationIgnored private weak var actions: ChatActionsModel?

    public nonisolated var id: String { chat.id }

    init(chat: Chat, service: ChatActionsService, currentUserID: String, deploymentURL: URL, actions: ChatActionsModel) {
        self.chat = chat
        self.service = service
        self.currentUserID = currentUserID
        self.deploymentURL = deploymentURL
        self.actions = actions
    }

    /// Groups first, then users without the current user (`:239-241`).
    public var groups: [ChatGroup] { acl?.groups ?? [] }
    public var users: [ChatUser] { (acl?.users ?? []).filter { $0.id != currentUserID } }
    public var isEmpty: Bool { groups.isEmpty && users.isEmpty }

    /// `{origin}/agents/{chatId}` (`:167-181`).
    public var chatLink: URL { Self.link(for: chat, deploymentURL: deploymentURL) }

    static func link(for chat: Chat, deploymentURL: URL) -> URL {
        deploymentURL.appending(path: "agents/\(chat.id)")
    }

    public func load() async {
        do {
            acl = try await service.chatACL(chat.id)
            if errorText != nil, !isMutating { errorText = nil }
        } catch {
            errorText = errorMessage(error, fallback: L10n.string("error.generic"))
        }
        isLoading = false
    }

    public func copyLink() {
        UIPasteboard.general.string = chatLink.absoluteString
        copiedLink = true
    }

    public func resetCopied() { copiedLink = false }

    // MARK: Picker (`UserOrGroupAutocomplete.tsx`)

    /// Members and groups load when the picker opens.
    public func loadOptions() async {
        guard memberOptions == nil || groupOptions == nil else { return }
        async let members = service.members(chat.organizationID)
        async let groups = service.groups(chat.organizationID)
        do {
            memberOptions = try await members
            groupOptions = try await groups
            optionsError = nil
        } catch {
            optionsError = errorMessage(error, fallback: L10n.string("error.generic"))
        }
    }

    /// Client-side, case-insensitive substring search, groups first, minus
    /// the ACL entries and the current user (`:80-115`).
    public func options(matching query: String) -> [Option] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let excluded = Set(users.map(\.id) + groups.map(\.id) + [currentUserID])
        let groups = (groupOptions ?? []).filter { group in
            filter.isEmpty || "\(group.displayName) \(group.name)".trimmingCharacters(in: .whitespaces).lowercased().contains(filter)
        }
        let members = (memberOptions ?? []).filter { member in
            filter.isEmpty || "\(member.name ?? "") \(member.username) \(member.email)".lowercased().contains(filter)
        }
        return (groups.map(Option.group) + members.map(Option.user)).filter { !excluded.contains($0.id) }
    }

    // MARK: Changes

    public var canAdd: Bool { selection != nil && !isMutating }

    public func addSelection() {
        guard let selection, !isMutating else { return }
        switch selection {
        case .group(let group):
            change(UpdateChatACL(groupRoles: [group.id: .read]), success: "share.added.group") { [weak self] in self?.selection = nil }
        case .user(let member):
            guard member.userID != currentUserID else { return }
            change(UpdateChatACL(userRoles: [member.userID: .read]), success: "share.added.member") { [weak self] in self?.selection = nil }
        }
    }

    public func remove(_ user: ChatUser) {
        change(UpdateChatACL(userRoles: [user.id: ChatRole.none]), success: "share.removed.member")
    }

    public func remove(_ group: ChatGroup) {
        change(UpdateChatACL(groupRoles: [group.id: ChatRole.none]), success: "share.removed.group")
    }

    /// One change at a time; the list changes only after the refetch that
    /// follows a successful change (`Q/chats.ts:3384-3402`).
    private func change(_ request: UpdateChatACL, success: String, onSuccess: (() -> Void)? = nil) {
        guard !isMutating else { return }
        isMutating = true
        errorText = nil
        let chatID = chat.id
        let update = service.updateChatACL
        Task {
            do {
                try await update(chatID, request)
                await load()
                isMutating = false
                onSuccess?()
                actions?.show(.success, L10n.string(success))
            } catch {
                isMutating = false
                errorText = errorMessage(error, fallback: L10n.string("error.generic"))
            }
        }
    }

    /// `getGroupSubtitle` (`site/src/modules/groups/index.ts:46-59`).
    public static func subtitle(for group: Group) -> String {
        subtitle(id: group.id, organizationID: group.organizationID, total: group.totalMemberCount)
    }

    public static func subtitle(for group: ChatGroup) -> String {
        subtitle(id: group.id, organizationID: group.organizationID, total: group.totalMemberCount)
    }

    private static func subtitle(id: String, organizationID: String, total: Int) -> String {
        if id == organizationID { return L10n.string("share.group.everyone") }
        return total == 1 ? L10n.string("share.group.oneMember") : L10n.format("share.group.members", total)
    }
}
