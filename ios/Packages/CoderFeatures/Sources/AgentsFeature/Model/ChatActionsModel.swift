import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache
import UIKit

/// Chat actions for every surface (docs/06 section 5, docs/10 screen 08):
/// runs the mutations, shows the web's toasts, and owns the rename, move,
/// share and delete-confirmation presentations.
@MainActor
@Observable
public final class ChatActionsModel {
    public let mutations: ChatMutations
    public let currentUserID: String
    /// The deployment's web origin, for links that open in a browser.
    public let deploymentURL: URL
    @ObservationIgnored let service: ChatActionsService
    /// The project pins, for the move toast's "Pin project".
    @ObservationIgnored public let pins: ProjectPins?
    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isOffline: @MainActor () -> Bool = { false }
    /// The newest move of each chat: only its success offers the pin.
    @ObservationIgnored private var latestMoves: [String: UUID] = [:]

    public var toast: CoderToast?
    public var renaming: RenameChatModel?
    public var moving: Chat?
    public var sharing: ChatSharingModel?
    public var deleteConfirmation: DeleteConfirmation?
    /// The chat the last archive and delete removed, so the shell can leave
    /// a conversation that belongs to it.
    public private(set) var archivedAndDeletedChatID: String?
    @ObservationIgnored public var onArchived: ((String) -> Void)?

    /// `share` authorization per organization for the current user's chats.
    private var shareAuthorization: [String: Bool] = [:]
    @ObservationIgnored private var shareChecksInFlight: Set<String> = []

    public struct DeleteConfirmation: Identifiable {
        public var chat: Chat
        public var workspace: Workspace
        public var id: String { chat.id }
    }

    public init(cache: QueryCache, service: ChatActionsService, currentUserID: String, deploymentURL: URL, pins: ProjectPins? = nil) {
        mutations = ChatMutations(cache: cache, service: service.mutations)
        self.service = service
        self.pins = pins
        self.currentUserID = currentUserID
        self.deploymentURL = deploymentURL
    }

    public var cache: QueryCache { mutations.cache }

    // MARK: Menu

    public func menu(for chat: Chat, surface: ChatMenuSurface, liveStatus: ChatStatus? = nil, children: [Chat]? = nil) -> ChatMenu {
        ChatMenu(
            chat: chat,
            currentUserID: currentUserID,
            surface: surface,
            isArchiving: mutations.isArchiving(chat.id),
            isUpdatingReadState: mutations.isUpdatingReadState(chat.id),
            canShare: shareAuthorization[chat.organizationID] ?? false,
            liveStatus: liveStatus,
            children: children,
            isOffline: isOffline()
        )
    }

    /// Runs the web's `canShareChat` check once per organization. Only the
    /// owner sees Share, so the owner in the check is the current user.
    public func checkShareAuthorization(organizationIDs: [String]) {
        for organizationID in Set(organizationIDs) where shareAuthorization[organizationID] == nil {
            guard shareChecksInFlight.insert(organizationID).inserted else { continue }
            let check = service.canShare
            let userID = currentUserID
            Task {
                let allowed = (try? await check(userID, organizationID)) ?? false
                shareAuthorization[organizationID] = allowed
                shareChecksInFlight.remove(organizationID)
            }
        }
    }

    // MARK: Actions

    public func setPinned(_ chat: Chat, _ pinned: Bool) {
        Task {
            do {
                if pinned { try await mutations.pin(chat.id) } else { try await mutations.unpin(chat.id) }
                cache.invalidateChatSearches()
            } catch {
                showError(error, fallback: L10n.string(pinned ? "actions.error.pin" : "actions.error.unpin"))
            }
        }
    }

    /// Gives a pinned chat the place of another (`ChatsPanel.tsx:244-308`).
    public func movePinned(_ chat: Chat, to targetID: String) {
        Task {
            do {
                try await mutations.reorderPinned(chat.id, to: targetID)
            } catch {
                showError(error, fallback: L10n.string("actions.error.reorder"))
            }
        }
    }

    public func setRead(_ chat: Chat, _ read: Bool) {
        guard !mutations.isUpdatingReadState(chat.id) else { return }
        Task {
            do {
                try await mutations.setRead(chat.id, read: read)
            } catch {
                showError(error, fallback: L10n.string(read ? "actions.error.markRead" : "actions.error.markUnread"))
            }
        }
    }

    /// `read: true` for a chat whose visit started its stream
    /// (`AgentsListModel.chatScreenStopped`). No toast, as the user asked
    /// for nothing: a failure puts the row back and the lists refetch.
    public func markReadAfterVisit(_ chatID: String) {
        Task { try? await mutations.setRead(chatID, read: true) }
    }

    public func archive(_ chat: Chat) {
        guard !chat.archived else { return }
        Task {
            do {
                try await mutations.archive(chat.id)
                onArchived?(chat.id)
            } catch {
                showError(error, fallback: L10n.string("actions.error.archive"))
            }
        }
    }

    public func unarchive(_ chat: Chat) {
        Task { await settleUnarchive(chat) }
    }

    /// Unarchives and returns once the request settles.
    public func settleUnarchive(_ chat: Chat) async {
        guard chat.archived else { return }
        do {
            try await mutations.unarchive(chat.id)
        } catch {
            showError(error, fallback: L10n.string("actions.error.unarchive"))
        }
    }

    public func move(_ chat: Chat, toProject projectID: String?) {
        moving = nil
        let move = UUID()
        latestMoves[chat.id] = move
        let wasChatPinned = (cache.findChatInListCaches(chat.id) ?? chat).pinOrder > 0
        let previousProjectID = chat.projectID
        Task {
            defer { if latestMoves[chat.id] == move { latestMoves[chat.id] = nil } }
            do {
                try await mutations.moveToProject(chat.id, projectID: projectID)
            } catch {
                showError(error, fallback: L10n.string("actions.error.move"))
                return
            }
            guard let projectID, !wasChatPinned, latestMoves[chat.id] == move else { return }
            offerPin(projectID, previousProjectID: previousProjectID)
        }
    }

    /// `useMoveChatToProject` (`MoveToProjectMenuItems.tsx:44-104`): a chat
    /// moved into an unpinned project offers to pin it, unless it came from
    /// another unpinned project.
    private func offerPin(_ projectID: String, previousProjectID: String?) {
        guard let pins, pins.canPin, let summaries = pins.summaries,
              let project = cache.data(.chatProjects, as: [ChatProject].self)?.first(where: { $0.id == projectID })
        else { return }
        func isUnpinned(_ id: String) -> Bool { summaries.first { $0.projectID == id }?.pinned == false }
        guard isUnpinned(projectID), !(previousProjectID.map(isUnpinned) ?? false) else { return }
        show(
            .info,
            L10n.format("actions.moved", project.name),
            description: L10n.string("actions.moved.description"),
            action: CoderToast.Action(title: L10n.string("actions.pinProject")) { [weak self] in self?.pinProject(project) }
        )
    }

    /// The move toast's "Pin project".
    public func pinProject(_ project: ChatProject) {
        guard let pins else { return }
        Task {
            do {
                try await pins.pin(project)
            } catch {
                showError(error, fallback: L10n.string("actions.error.pinProject"))
            }
        }
    }

    func copyLink(_ chat: Chat) {
        UIPasteboard.general.string = ChatSharingModel.link(for: chat, deploymentURL: deploymentURL).absoluteString
        show(.success, L10n.string("share.copied"))
    }

    public func copyID(_ chat: Chat) {
        UIPasteboard.general.string = chat.id
        show(.success, L10n.string("actions.copied.id"))
    }

    public func copyBranch(_ branch: String) {
        UIPasteboard.general.string = branch
        show(.success, L10n.string("actions.copied.branch"))
    }

    public func startRename(_ chat: Chat) {
        renaming = RenameChatModel(chat: chat, actions: self)
    }

    public func startShare(_ chat: Chat) {
        sharing = ChatSharingModel(chat: chat, service: service, currentUserID: currentUserID, deploymentURL: deploymentURL, actions: self)
    }

    /// The projects of the chat's own organization (`MoveToProjectMenuItems.tsx:75-83`).
    public func projects(for chat: Chat) -> [ChatProject]? {
        cache.data(.chatProjects, as: [ChatProject].self)?.filter { $0.organizationID == chat.organizationID }
    }

    public var projectsState: QueryState { cache.state(.chatProjects) }

    // MARK: Archive and delete (`ChatActionsMenuItems.tsx:220-254`)

    public func requestArchiveAndDelete(_ chat: Chat) {
        guard !chat.archived, let workspaceID = chat.workspaceID, !mutations.isArchiving(chat.id) else { return }
        let service = service
        Task {
            let resolved: (action: ArchiveAndDeleteAction, workspace: Workspace?)
            do {
                resolved = try await ArchiveAndDeleteAction.resolve(
                    workspace: { try await service.workspace(workspaceID) },
                    builds: { try await service.workspaceBuilds(workspaceID) },
                    chatCreatedAt: chat.createdAt
                )
            } catch {
                showError(error, fallback: L10n.string("actions.error.workspaceLookup"))
                return
            }
            guard !mutations.isArchiving(chat.id) else { return }
            switch resolved.action {
            case .confirm:
                if let workspace = resolved.workspace {
                    deleteConfirmation = DeleteConfirmation(chat: chat, workspace: workspace)
                }
            case .proceed:
                archiveAndDelete(chat, workspace: resolved.workspace)
            case .archiveOnly:
                archiveAndDelete(chat, workspace: nil)
            }
        }
    }

    public func confirmArchiveAndDelete(_ confirmation: DeleteConfirmation) {
        deleteConfirmation = nil
        guard !mutations.isArchiving(confirmation.chat.id) else { return }
        archiveAndDelete(confirmation.chat, workspace: confirmation.workspace)
    }

    private func archiveAndDelete(_ chat: Chat, workspace: Workspace?) {
        Task {
            do throws(ArchiveAndDeleteError) {
                let build = try await mutations.archiveAndDelete(chat.id, workspaceID: workspace?.id)
                // `notifyDeleteQueueState` (`agentWorkspaceUtils.ts:188-201`).
                if let workspace, let matched = build?.matchedProvisioners, matched.count == 0 {
                    show(.warning, L10n.format("actions.delete.queued", workspace.name))
                } else if let workspace, build != nil {
                    // Nothing on the page says that the workspace goes too.
                    show(.success, L10n.string("actions.delete.done"), description: L10n.format("actions.delete.doneDescription", workspace.name))
                }
                onArchived?(chat.id)
                archivedAndDeletedChatID = chat.id
            } catch {
                notifyArchiveAndDeleteFailed(workspace: workspace, error: error)
            }
        }
    }

    /// `notifyArchiveAndDeleteFailed` (`agentWorkspaceUtils.ts:203-240`).
    private func notifyArchiveAndDeleteFailed(workspace: Workspace?, error: ArchiveAndDeleteError) {
        if error.step == .archive {
            let prefix = workspace.map { L10n.format("actions.delete.archiveFailed", $0.name) }
                ?? L10n.string("actions.delete.archiveFailedNoWorkspace")
            let detail = errorMessage(error.cause, fallback: "")
            show(.error, detail.isEmpty ? prefix : "\(prefix) \(detail)")
            return
        }
        let description = L10n.string("actions.delete.failedDescription")
        guard let workspace else {
            show(.error, errorMessage(error.cause, fallback: L10n.string("actions.delete.failedNoWorkspace")), description: description)
            return
        }
        let path = "/@\(workspace.ownerName)/\(workspace.name)"
        let action = URL(string: path, relativeTo: deploymentURL).map {
            CoderToast.Action(title: L10n.string("actions.delete.openWorkspace"), url: $0.absoluteURL)
        }
        show(
            .error,
            errorMessage(error.cause, fallback: L10n.format("actions.delete.failed", workspace.name)),
            description: description,
            action: action
        )
    }

    // MARK: Toasts

    func show(_ style: CoderToast.Style, _ text: String, description: String? = nil, action: CoderToast.Action? = nil) {
        toast = CoderToast(style: style, text: text, description: description, action: action)
    }

    func showError(_ error: any Error, fallback: String) {
        show(.error, errorMessage(error, fallback: fallback))
    }
}
