import CoderModels
import DesignKit
import SwiftUI

/// The workspace actions menu (docs/10 screen 21), for `.contextMenu` on a
/// row and the detail screen's actions menu.
public struct WorkspaceActionsMenuContent: View {
    let workspace: Workspace
    let surface: WorkspaceActionSurface
    let actions: WorkspaceActionsModel
    /// Nil hides "Attach to a new chat" (the user may not use Agents).
    let onAttachToChat: (() -> Void)?
    private let excluded: Set<WorkspaceCommand>

    @Environment(\.openURL) private var openURL
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks

    public init(
        workspace: Workspace, surface: WorkspaceActionSurface, actions: WorkspaceActionsModel,
        onAttachToChat: (() -> Void)?, excluding: Set<WorkspaceCommand> = []
    ) {
        self.workspace = workspace
        self.surface = surface
        self.actions = actions
        self.onAttachToChat = onAttachToChat
        excluded = excluding
    }

    public var body: some View {
        if actions.isOffline {
            Section {
                Text(L10n.string("offline.action"))
            }
        }
        let items = actions.items(for: workspace, surface: surface, excluding: excluded)
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    Button(role: item.destructive ? .destructive : nil) {
                        if let command = item.command { actions.perform(command, on: workspace, surface: surface) }
                    } label: {
                        Label(item.label, systemImage: item.command?.systemImage ?? "hourglass")
                    }
                    .disabled(item.disabled)
                    // Menus drop the subtitles of disabled items.
                    if let subtitle = item.subtitle { Text(subtitle) }
                }
            }
        }
        Section {
            if let onAttachToChat {
                Button(action: onAttachToChat) {
                    Label(L10n.string("menu.attachToChat"), systemImage: "bubble.left")
                }
                .disabled(actions.isOffline)
            }
            if actions.terminalService != nil {
                Button { actions.openTerminal(workspace) } label: {
                    Label(L10n.string("menu.openTerminal"), systemImage: "apple.terminal")
                }
                .disabled(actions.isOffline || !WorkspaceTerminalRequest.canOpen(workspace))
            }
            Button { actions.downloadLogs(workspace) } label: {
                Label(L10n.string("menu.downloadLogs"), systemImage: "arrow.down.to.line")
            }
            .disabled(actions.isOffline || actions.downloadingLogs.contains(workspace.id))
        }
        if actions.canDelete(workspace) {
            Section {
                Button(role: .destructive) { actions.perform(.delete, on: workspace, surface: surface) } label: {
                    Label(L10n.string("batch.action.delete"), systemImage: WorkspaceCommand.delete.systemImage)
                }
            }
        }
        if showsDeploymentLinks {
            Section {
                Button { openURL(actions.dashboardURL(workspace)) } label: {
                    Text(L10n.string("menu.openInDashboard"))
                    Text(L10n.string("menu.openInDashboard.subtitle"))
                    Image(systemName: "arrow.up.right.square")
                }
            }
        }
    }
}

extension WorkspaceCommand {
    var systemImage: String {
        switch self {
        case .start: "play"
        case .stop: "stop"
        case .restart: "arrow.clockwise"
        case .update: "arrow.up.to.line"
        case .cancel: "xmark.circle"
        case .retry: "arrow.counterclockwise"
        case .activate: "sun.max"
        case .delete: "trash"
        }
    }
}

/// The swipe actions of a workspace row (docs/10 screen 19): the row's
/// enabled actions, the first at the trailing edge.
struct WorkspaceSwipeActions: ViewModifier {
    let workspace: Workspace
    let actions: WorkspaceActionsModel

    func body(content: Content) -> some View {
        let items = actions.items(for: workspace, surface: .list).filter { $0.command != nil }
        content.swipeActions(edge: .trailing, allowsFullSwipe: false) {
            ForEach(items) { item in
                Button {
                    if let command = item.command { actions.perform(command, on: workspace, surface: .list) }
                } label: {
                    Label(item.swipeLabel, systemImage: item.command?.systemImage ?? "hourglass")
                }
                .tint(item.command == .stop || item.command == .cancel ? CoderColor.destructive : CoderColor.surfaceQuaternary)
            }
        }
    }
}

extension WorkspaceActionItem {
    /// Swipe buttons are narrow, so they take the short detail labels.
    var swipeLabel: String {
        switch command {
        case .start: L10n.string("swipe.start")
        case .stop: L10n.string("swipe.stop")
        case .restart: L10n.string("swipe.restart")
        case .update: L10n.string("swipe.update")
        case .cancel: L10n.string("swipe.cancel")
        case .retry: L10n.string("swipe.retry")
        case .activate: L10n.string("swipe.activate")
        case .delete, nil: label
        }
    }
}
