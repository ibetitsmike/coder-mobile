import CoderModels
import DesignKit
import Foundation

/// Why archive and move are refused (`ChatActionsMenuItems.tsx:61-93`).
public enum ArchiveBlockedReason: Sendable, Equatable {
    /// The family is `running`, `requires_action` or `interrupting`.
    case active
    /// A queued message is being edited.
    case paused

    /// `getArchiveBlockedReason`: the chat and its embedded children.
    public static func of(status: ChatStatus, children: [Chat]) -> ArchiveBlockedReason? {
        let statuses = [status] + children.map(\.status)
        if statuses.contains(where: { [.running, .requiresAction, .interrupting].contains($0) }) { return .active }
        if statuses.contains(.paused) { return .paused }
        return nil
    }
}

/// Where the menu opens; each passes different handlers on the web
/// (docs/06 section 5.1).
public enum ChatMenuSurface: Sendable, Equatable {
    /// The list row's context menu. `isActive` hides the read toggle for
    /// the open chat (`ChatTreeNode.tsx:225-236`).
    case list(isActive: Bool, subagentCount: Int, isExpanded: Bool, pinMoves: PinMoves = .none)
    /// A project page row: no sub-agent toggle, read toggle or PR links
    /// (`ProjectChatRow.tsx:140-153`).
    case projectRow
    /// The conversation's "Open agent actions" menu (`ChatTopBar.tsx:294-334`).
    case topBar
}

/// The pinned chats whose places Move up and Move down take
/// (`SortableChatTreeNode.tsx`, `ChatsPanel.tsx` `movePinnedChat`).
public struct PinMoves: Equatable, Sendable {
    public var up: String?
    public var down: String?

    public static let none = PinMoves()

    public init(up: String? = nil, down: String? = nil) {
        self.up = up
        self.down = down
    }

    /// A row among the pinned chats on screen. The web hides both while
    /// result filters narrow the list (`disablePinnedReordering`), and each
    /// at its limit rather than disabling it.
    public static func pinned(_ id: String, in ids: [String], hasResultFilters: Bool) -> PinMoves {
        guard !hasResultFilters, let index = ids.firstIndex(of: id) else { return .none }
        return PinMoves(up: index > 0 ? ids[index - 1] : nil, down: index < ids.count - 1 ? ids[index + 1] : nil)
    }
}

/// One pull request link (`PRMenuLinks.tsx:18-58`).
public struct ChatPRLink: Equatable, Sendable, Identifiable {
    public var id: String
    /// "PR #{n}" or "Pull request".
    public var name: String
    /// The repository, named only when PRs span repositories.
    public var repo: String?
    public var title: String
    public var url: URL
    /// The row's state glyph (`getPRIconConfig`).
    public var indicator: PullRequestIndicator?
    /// The name, after "{repo} · " when the repository is named.
    public var label: String {
        repo.map { "\($0) \u{00B7} \(name)" } ?? name
    }
}

/// The items `ChatActionsMenuItems` renders for one chat, in the order
/// screen 08 draws them (docs/10), with the web's show and disable rules.
public struct ChatMenu: Equatable, Sendable {
    public enum ReadToggle: Equatable, Sendable { case markRead, markUnread }
    public enum PinToggle: Equatable, Sendable { case pin, unpin }
    public enum SubagentToggle: Equatable, Sendable { case show(Int), hide }

    public var isOffline: Bool
    public var readToggle: ReadToggle?
    public var readToggleDisabled = false
    public var pinToggle: PinToggle?
    public var pinMoves = PinMoves.none
    public var showsRename = false
    public var showsMove = false
    public var moveBlocked = false
    public var showsShare = false
    public var subagentToggle: SubagentToggle?
    public var prLinks: [ChatPRLink] = []
    public var branch: String?
    public var showsArchive = false
    public var showsArchiveAndDelete = false
    public var showsUnarchive = false
    public var archiveDisabled = false
    public var archiveBlockedReason: ArchiveBlockedReason?

    /// - Parameters:
    ///   - canShare: the `share` authorization for this chat (`ChatTopBar.tsx:132-149`).
    ///   - liveStatus: the conversation stream's status, which the top bar
    ///     prefers over the chat record (`ChatTopBar.tsx:209-212`).
    public init(
        chat: Chat,
        currentUserID: String,
        surface: ChatMenuSurface,
        isArchiving: Bool,
        isUpdatingReadState: Bool,
        canShare: Bool,
        liveStatus: ChatStatus? = nil,
        children: [Chat]? = nil,
        isOffline: Bool = false
    ) {
        self.isOffline = isOffline
        readToggleDisabled = isOffline
        archiveDisabled = isOffline
        moveBlocked = isOffline

        // Ownership, not authorization, decides (`ChatActionsMenuItems.tsx:107-117`).
        let canManage = chat.ownerID == currentUserID
        let isChild = chat.parentChatID != nil
        let archived = chat.archived

        if case .list(_, let count, let expanded, _) = surface, count > 0 {
            subagentToggle = expanded ? .hide : .show(count)
        }
        if let branch = chat.diffStatus?.headBranch, !branch.isEmpty { self.branch = branch }
        if surface != .projectRow { prLinks = Self.prLinks(chat.diffStatuses ?? []) }

        guard canManage else { return }

        if case .list(let isActive, _, _, _) = surface, !isActive {
            readToggle = chat.hasUnread ? .markRead : .markUnread
            readToggleDisabled = isUpdatingReadState || isOffline
        }
        if !archived, !isChild { pinToggle = chat.pinOrder > 0 ? .unpin : .pin }
        if case .list(_, _, _, let moves) = surface, !archived, !isChild, chat.pinOrder > 0 {
            pinMoves = isOffline ? .none : moves
        }
        showsRename = !archived
        showsShare = canShare && !isChild
        let blocked = ArchiveBlockedReason.of(status: liveStatus ?? chat.status, children: children ?? chat.children)
        if !archived, !isChild {
            showsMove = true
            // SetProject refuses only a busy family (`ChatActionsMenuItems.tsx:370-371`).
            moveBlocked = isOffline || blocked == .active
            showsArchive = true
            showsArchiveAndDelete = chat.workspaceID != nil
            archiveBlockedReason = blocked
            archiveDisabled = isOffline || isArchiving || blocked != nil
        }
        if archived, !isChild {
            showsUnarchive = true
            archiveDisabled = isOffline || isArchiving
        }
    }

    /// The hint under the archive items (`ChatActionsMenuItems.tsx:543-552`).
    public var archiveBlockedHint: String? {
        guard !isOffline else { return nil }
        return switch archiveBlockedReason {
        case .paused: L10n.string("actions.archiveBlocked.paused")
        case .active: L10n.string("actions.archiveBlocked.active")
        case nil: nil
        }
    }

    public var offlineHint: String? {
        isOffline ? L10n.string("offline.action") : nil
    }

    /// PR rows with a state and a URL (`ChatTreeNode.tsx:243`, `statusConfig.ts:105-107`).
    static func prLinks(_ statuses: [ChatDiffStatus]) -> [ChatPRLink] {
        let links = statuses.filter { !($0.pullRequestState ?? "").isEmpty && !($0.url ?? "").isEmpty }
        let origins = Set(links.compactMap { $0.remoteOrigin?.nilIfEmpty })
        return links.compactMap { status in
            guard let urlString = status.url, let url = URL(string: urlString) else { return nil }
            let number = status.prNumber.map(String.init) ?? PullRequestURL(urlString)?.number
            let name = number.map { L10n.format("actions.pr.number", $0) } ?? L10n.string("actions.pr.generic")
            let repo = origins.count > 1 ? status.remoteOrigin?.nilIfEmpty.map(originRepoLabel) : nil
            return ChatPRLink(
                id: "\(status.remoteOrigin ?? "")/\(status.gitBranch ?? "")",
                name: name,
                repo: repo,
                title: status.pullRequestTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                url: url,
                indicator: PullRequestIndicator(diffStatus: status)
            )
        }
    }
}
