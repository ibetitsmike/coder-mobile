import AgentsFeature
import CoderModels
import DesignKit
import Foundation
import QueryCache
import Testing

@Suite("Chat menu rules (docs/06 section 5.1, docs/10)")
struct ChatMenuTests {
    let updated = "2026-06-15T11:00:00Z"

    /// One `diff_statuses` entry with the fields the menu's PR rules read.
    private func pr(
        state: String? = "open",
        url: String? = "https://github.com/acme/repo/pull/7",
        title: String = "Add tests",
        prNumber: Int? = 7,
        remoteOrigin: String? = nil,
        headBranch: String? = nil
    ) -> [String: Any] {
        var object: [String: Any] = [
            "chat_id": "",
            "pull_request_title": title,
            "pull_request_draft": false,
            "changes_requested": false,
            "additions": 0,
            "deletions": 0,
            "changed_files": 0,
        ]
        if let state { object["pull_request_state"] = state }
        if let url { object["url"] = url }
        if let prNumber { object["pr_number"] = prNumber }
        if let remoteOrigin { object["remote_origin"] = remoteOrigin }
        if let headBranch { object["head_branch"] = headBranch }
        return object
    }

    private func menu(
        chat: Chat,
        currentUserID: String = "me",
        surface: ChatMenuSurface = .topBar,
        isArchiving: Bool = false,
        isUpdatingReadState: Bool = false,
        canShare: Bool = true,
        liveStatus: ChatStatus? = nil,
        children: [Chat]? = nil,
        isOffline: Bool = false
    ) -> ChatMenu {
        ChatMenu(
            chat: chat,
            currentUserID: currentUserID,
            surface: surface,
            isArchiving: isArchiving,
            isUpdatingReadState: isUpdatingReadState,
            canShare: canShare,
            liveStatus: liveStatus,
            children: children,
            isOffline: isOffline
        )
    }

    // MARK: Ownership

    @Test("A non-owner sees only the sub-agent toggle and the shared items")
    func nonOwner() {
        let chat = makeChat(id: "c1", ownerID: "them", updatedAt: updated)
        let topBar = menu(chat: chat)
        #expect(topBar.subagentToggle == nil)
        #expect(topBar.readToggle == nil)
        #expect(topBar.pinToggle == nil)
        #expect(!topBar.showsRename)
        #expect(!topBar.showsMove)
        #expect(!topBar.showsShare)
        #expect(!topBar.showsArchive)
        #expect(!topBar.showsArchiveAndDelete)
        #expect(!topBar.showsUnarchive)

        // The list surface still offers the sub-agent toggle and PR links.
        let listed = makeChat(id: "c2", ownerID: "them", updatedAt: updated, extra: [
            "diff_statuses": [pr()],
        ])
        let listMenu = menu(chat: listed, surface: .list(isActive: false, subagentCount: 2, isExpanded: false))
        #expect(listMenu.subagentToggle == .show(2))
        #expect(listMenu.prLinks.count == 1)
    }

    // MARK: Archived and child chats

    @Test("An archived chat shows Unarchive and hides the archive items")
    func archivedChat() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: ["archived": true])
        let archivedMenu = menu(chat: chat)
        #expect(archivedMenu.showsUnarchive)
        #expect(!archivedMenu.showsArchive)
        #expect(!archivedMenu.showsArchiveAndDelete)
        #expect(!archivedMenu.showsRename)
        #expect(archivedMenu.pinToggle == nil)
        #expect(!archivedMenu.archiveDisabled)
    }

    @Test("A child chat hides the family management items")
    func childChat() {
        let chat = makeChat(id: "child", updatedAt: updated, extra: ["parent_chat_id": "parent"])
        #expect(chat.parentChatID == "parent")
        let childMenu = menu(chat: chat)
        #expect(childMenu.pinToggle == nil)
        #expect(!childMenu.showsMove)
        #expect(!childMenu.showsArchive)
        #expect(!childMenu.showsArchiveAndDelete)
        #expect(!childMenu.showsUnarchive)
        #expect(!childMenu.showsShare)
    }

    // MARK: Blocked reasons (docs/10 archive hint)

    @Test("Running, requires_action and interrupting block as active, paused as paused")
    func blockedReasons() {
        #expect(ArchiveBlockedReason.of(status: .running, children: []) == .active)
        #expect(ArchiveBlockedReason.of(status: .requiresAction, children: []) == .active)
        #expect(ArchiveBlockedReason.of(status: .interrupting, children: []) == .active)
        #expect(ArchiveBlockedReason.of(status: .paused, children: []) == .paused)
        #expect(ArchiveBlockedReason.of(status: .waiting, children: []) == nil)
        #expect(ArchiveBlockedReason.of(status: .error, children: []) == nil)
    }

    @Test("A running child blocks its parent")
    func runningChildBlocksParent() {
        let child = makeChat(id: "child", status: "running", updatedAt: updated)
        #expect(ArchiveBlockedReason.of(status: .waiting, children: [child]) == .active)
        #expect(ArchiveBlockedReason.of(status: .paused, children: [child]) == .active)

        let parent = makeChat(id: "parent", updatedAt: updated)
        let parentMenu = menu(chat: parent, children: [child])
        #expect(parentMenu.archiveBlockedReason == .active)
        #expect(parentMenu.archiveDisabled)
        #expect(parentMenu.moveBlocked)
    }

    @Test("Move is blocked only by active, archive by any reason")
    func moveBlockedOnlyByActive() {
        let running = makeChat(id: "c1", status: "running", updatedAt: updated)
        let runningMenu = menu(chat: running)
        #expect(runningMenu.moveBlocked)
        #expect(runningMenu.archiveDisabled)

        let paused = makeChat(id: "c2", status: "paused", updatedAt: updated)
        let pausedMenu = menu(chat: paused)
        #expect(!pausedMenu.moveBlocked)
        #expect(pausedMenu.archiveDisabled)
        #expect(pausedMenu.archiveBlockedReason == .paused)
    }

    // MARK: Live status (ChatTopBar.tsx:209-212)

    @Test("The live status overrides chat.status for the top bar surface")
    func liveStatusOverrides() {
        let waiting = makeChat(id: "c1", status: "waiting", updatedAt: updated)
        let streaming = menu(chat: waiting, liveStatus: .running)
        #expect(streaming.archiveBlockedReason == .active)
        #expect(streaming.moveBlocked)

        let calmed = makeChat(id: "c2", status: "running", updatedAt: updated)
        #expect(menu(chat: calmed, liveStatus: .waiting).archiveBlockedReason == nil)
    }

    // MARK: Read toggle (ChatTreeNode.tsx:225-236)

    @Test("The list surface hides the read toggle for the active chat")
    func listReadToggle() {
        let unread = makeChat(id: "c1", updatedAt: updated, extra: ["has_unread": true])
        #expect(menu(chat: unread).readToggle == nil)
        #expect(menu(chat: unread, surface: .list(isActive: true, subagentCount: 0, isExpanded: false)).readToggle == nil)
        #expect(menu(chat: unread, surface: .list(isActive: false, subagentCount: 0, isExpanded: false)).readToggle == .markRead)

        let read = makeChat(id: "c2", updatedAt: updated)
        #expect(menu(chat: read, surface: .list(isActive: false, subagentCount: 0, isExpanded: false)).readToggle == .markUnread)

        let updating = menu(
            chat: read,
            surface: .list(isActive: false, subagentCount: 0, isExpanded: false),
            isUpdatingReadState: true
        )
        #expect(updating.readToggleDisabled)
    }

    // MARK: Sub-agent toggle

    @Test("The sub-agent toggle comes from the list surface only")
    func subagentToggle() {
        let chat = makeChat(id: "c1", updatedAt: updated)
        #expect(menu(chat: chat, surface: .list(isActive: false, subagentCount: 3, isExpanded: false)).subagentToggle == .show(3))
        #expect(menu(chat: chat, surface: .list(isActive: false, subagentCount: 3, isExpanded: true)).subagentToggle == .hide)
        #expect(menu(chat: chat, surface: .list(isActive: false, subagentCount: 0, isExpanded: false)).subagentToggle == nil)
        #expect(menu(chat: chat).subagentToggle == nil)
    }

    // MARK: Share

    @Test("Share shows only for a non-child chat with the share authorization")
    func shareRules() {
        let chat = makeChat(id: "c1", updatedAt: updated)
        #expect(menu(chat: chat).showsShare)
        #expect(!menu(chat: chat, canShare: false).showsShare)

        let child = makeChat(id: "c2", updatedAt: updated, extra: ["parent_chat_id": "parent"])
        #expect(!menu(chat: child).showsShare)
    }

    // MARK: Workspace-backed archive and delete

    @Test("Archive and delete shows only when the chat has a workspace")
    func archiveAndDeleteNeedsWorkspace() {
        let withWorkspace = makeChat(id: "c1", updatedAt: updated, extra: ["workspace_id": "ws-1"])
        #expect(menu(chat: withWorkspace).showsArchiveAndDelete)

        let withoutWorkspace = makeChat(id: "c2", updatedAt: updated)
        let bareMenu = menu(chat: withoutWorkspace)
        #expect(bareMenu.showsArchive)
        #expect(!bareMenu.showsArchiveAndDelete)
    }

    // MARK: Branch

    @Test("The branch comes from diff_status.head_branch when non-empty")
    func branch() {
        let branched = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_status": pr(headBranch: "feat/logs"),
        ])
        #expect(menu(chat: branched).branch == "feat/logs")

        let empty = makeChat(id: "c2", updatedAt: updated, extra: [
            "diff_status": pr(headBranch: ""),
        ])
        #expect(menu(chat: empty).branch == nil)
        #expect(menu(chat: makeChat(id: "c3", updatedAt: updated)).branch == nil)
    }

    // MARK: PR links (PRMenuLinks.tsx:18-58)

    @Test("PR links come from diff_statuses with a state and a url")
    func prLinks() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr(title: "  Add tests  ", remoteOrigin: "https://github.com/acme/repo")],
        ])
        let links = menu(chat: chat).prLinks
        #expect(links.count == 1)
        #expect(links.first?.label == "PR #7")
        #expect(links.first?.repo == nil)
        #expect(links.first?.title == "Add tests")
        #expect(links.first?.url == URL(string: "https://github.com/acme/repo/pull/7"))
    }

    @Test("A project page row has no read toggle, sub-agent toggle or PR links (ProjectChatRow.tsx:140-153)")
    func projectRowSubset() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr()],
            "diff_status": pr(headBranch: "feat/logs"),
        ])
        let row = menu(chat: chat, surface: .projectRow)
        #expect(row.readToggle == nil)
        #expect(row.subagentToggle == nil)
        #expect(row.prLinks.isEmpty)
        #expect(row.branch == "feat/logs")
        #expect(row.pinToggle == .pin)
        #expect(row.showsRename && row.showsMove && row.showsArchive)
    }

    @Test("The PR number falls back to the url, and missing state or url drops the entry")
    func prLinkFallbacks() {
        let parsed = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [pr(prNumber: nil)],
        ])
        #expect(menu(chat: parsed).prLinks.first?.label == "PR #7")

        let generic = makeChat(id: "c2", updatedAt: updated, extra: [
            "diff_statuses": [pr(url: "https://example.com/pr/1", prNumber: nil)],
        ])
        #expect(menu(chat: generic).prLinks.first?.label == "Pull request")

        let filtered = makeChat(id: "c3", updatedAt: updated, extra: [
            "diff_statuses": [pr(state: nil), pr(state: ""), pr(url: ""), pr(state: "open", url: nil), pr(url: "ssh://github.com/acme/repo/pull/7")],
        ])
        #expect(menu(chat: filtered).prLinks.isEmpty)
    }

    @Test("PRs across repositories prefix the label with the repo")
    func prLinksAcrossOrigins() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [
                pr(remoteOrigin: "https://github.com/acme/repo"),
                pr(prNumber: 9, remoteOrigin: "https://gitlab.com/acme/other"),
            ],
        ])
        let links = menu(chat: chat).prLinks
        #expect(links.count == 2)
        #expect(links[0].label == "acme/repo · PR #7")
        #expect(links[1].label == "acme/other · PR #9")
        #expect(links.map(\.name) == ["PR #7", "PR #9"])
        #expect(links.map(\.repo) == ["acme/repo", "acme/other"])
    }

    @Test("The actions menu keeps PR links and their state glyphs")
    func prLinkIndicators() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "diff_statuses": [
                pr(state: "open"),
                pr(state: "merged", url: "https://github.com/acme/repo/pull/8", prNumber: 8),
                pr(state: "closed", url: "https://github.com/acme/repo/pull/9", prNumber: 9),
            ],
        ])
        let links = menu(chat: chat).prLinks
        #expect(links.map(\.name) == ["PR #7", "PR #8", "PR #9"])
        #expect(links.map(\.indicator) == [.open, .merged, .closed])

        var draft = pr()
        draft["pull_request_draft"] = true
        #expect(menu(chat: makeChat(id: "c2", updatedAt: updated, extra: ["diff_statuses": [draft]])).prLinks.first?.indicator == .draft)
    }

    // MARK: Pinned order

    @Test("Move up hides on the first pin and Move down on the last (SortableChatTreeNode.tsx)", arguments: [
        ("a", ["a", "b", "c"], nil, "b"), ("b", ["a", "b", "c"], "a", "c"), ("c", ["a", "b", "c"], "b", nil), ("a", ["a"], nil, nil),
    ] as [(String, [String], String?, String?)])
    func pinMoves(id: String, ids: [String], up: String?, down: String?) {
        let moves = PinMoves.pinned(id, in: ids, hasResultFilters: false)
        #expect(moves.up == up)
        #expect(moves.down == down)
    }

    @Test("Result filters hide both moves (ChatsPanel.tsx disablePinnedReordering)")
    func pinMovesFiltered() {
        #expect(PinMoves.pinned("b", in: ["a", "b", "c"], hasResultFilters: true) == .none)
    }

    @Test("Moves show on the list surface for the owner's pinned, unarchived, top-level chat")
    func moveItemsVisibility() {
        let moves = PinMoves(up: "a", down: "b")
        let pinned = makeChat(id: "c1", updatedAt: updated, extra: ["pin_order": 2])
        let listed = menu(chat: pinned, surface: .list(isActive: false, subagentCount: 0, isExpanded: true, pinMoves: moves))
        #expect(listed.pinMoves == moves)

        #expect(menu(chat: pinned).pinMoves == .none)
        #expect(menu(chat: pinned, surface: .projectRow).pinMoves == .none)

        let surface = ChatMenuSurface.list(isActive: false, subagentCount: 0, isExpanded: false, pinMoves: moves)
        let others = [
            makeChat(id: "c2", ownerID: "them", updatedAt: updated, extra: ["pin_order": 2]),
            makeChat(id: "c3", updatedAt: updated, extra: ["pin_order": 2, "archived": true]),
            makeChat(id: "c4", updatedAt: updated, extra: ["pin_order": 2, "parent_chat_id": "c1"]),
            makeChat(id: "c5", updatedAt: updated),
        ]
        for chat in others {
            let hidden = menu(chat: chat, surface: surface)
            #expect(hidden.pinMoves == .none, "\(chat.id)")
        }
    }

    // MARK: Offline

    @Test("Offline disables server actions and keeps local items")
    func offlineActions() {
        let moves = PinMoves(up: "a", down: "b")
        let chat = makeChat(id: "c1", updatedAt: updated, extra: [
            "pin_order": 2,
            "diff_statuses": [pr()],
        ])
        let surface = ChatMenuSurface.list(
            isActive: false, subagentCount: 0, isExpanded: false, pinMoves: moves
        )
        let offline = menu(chat: chat, surface: surface, isOffline: true)
        #expect(offline.readToggleDisabled)
        #expect(offline.archiveDisabled)
        #expect(offline.moveBlocked)
        #expect(offline.pinMoves == .none)
        #expect(offline.offlineHint == "You're offline")
        #expect(offline.archiveBlockedHint == nil)
        #expect(offline.prLinks.count == 1)

        let online = menu(chat: chat, surface: surface)
        #expect(online.offlineHint == nil)
        #expect(!online.readToggleDisabled)
        #expect(!online.archiveDisabled)
        #expect(!online.moveBlocked)
    }

    @MainActor
    @Test("ChatActionsModel.menu follows isOffline")
    func actionsMenuFollowsOffline() {
        let service = ChatActionsService(
            mutations: ChatMutations.Service(updateChat: { _, _ in }, deleteWorkspace: { _ in nil }),
            proposeTitle: { _ in "" },
            workspace: { _ in throw CancellationError() },
            workspaceBuilds: { _ in [] },
            canShare: { _, _ in true },
            chatACL: { _ in ChatACL(users: [], groups: []) },
            updateChatACL: { _, _ in },
            members: { _ in [] },
            groups: { _ in [] }
        )
        let actions = ChatActionsModel(
            cache: QueryCache(),
            service: service,
            currentUserID: "me",
            deploymentURL: URL(string: "https://coder.example.com")!
        )
        let chat = makeChat(id: "c1", updatedAt: updated)
        #expect(!actions.menu(for: chat, surface: .topBar).isOffline)
        actions.isOffline = { true }
        let offline = actions.menu(for: chat, surface: .topBar)
        #expect(offline.isOffline)
        #expect(offline.archiveDisabled)
    }

    // MARK: Archiving in flight

    @Test("An in-flight archive disables the archive items")
    func archivingDisables() {
        let chat = makeChat(id: "c1", updatedAt: updated, extra: ["workspace_id": "ws-1"])
        let busyMenu = menu(chat: chat, isArchiving: true)
        #expect(busyMenu.archiveDisabled)
        #expect(busyMenu.showsArchive)
    }
}