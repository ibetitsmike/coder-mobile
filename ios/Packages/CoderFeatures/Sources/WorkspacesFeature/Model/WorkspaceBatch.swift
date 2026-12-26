import CoderAPI
import CoderModels
import Foundation

/// The actions of the Workspaces list's Select mode (`batchActions.ts`).
public enum WorkspaceBatchAction: String, CaseIterable, Sendable {
    case start, stop, update, favorite, unfavorite, delete

    public var systemImage: String {
        switch self {
        case .start: WorkspaceCommand.start.systemImage
        case .stop: WorkspaceCommand.stop.systemImage
        case .update: WorkspaceCommand.update.systemImage
        case .delete: "trash"
        case .favorite: "star"
        case .unfavorite: "star.slash"
        }
    }
}

/// How one workspace of a batch ended.
public enum WorkspaceBatchOutcome: Equatable, Sendable {
    case succeeded
    case failed(message: String, detail: String?)
    /// Never sent: the user canceled the rest, or the app ran out of
    /// background time.
    case notStarted
    /// An update kept for the next resume, which finishes it.
    case resumes
}

/// Which selected workspaces an action applies to, and which rows can be
/// checked (`batchActions.ts:32-130`, `WorkspacesPageView.tsx:134-158`,
/// `WorkspacesTable.tsx:404-406`).
public enum WorkspaceBatchEligibility {
    /// Deleting and pending workspaces cannot be checked, nor one whose
    /// template is unavailable.
    public static func canCheck(_ workspace: Workspace) -> Bool {
        workspace.isTemplateAvailable && workspace.latestBuild.status != .deleting && workspace.latestBuild.status != .pending
    }

    /// `busy` are workspaces with a request or a restart or update
    /// sequence running; nothing more is sent to them.
    public static func eligible(
        _ action: WorkspaceBatchAction,
        in workspaces: [Workspace],
        isOwner: Bool,
        currentUserID: String,
        busy: Set<String>
    ) -> [Workspace] {
        workspaces.filter { workspace in
            switch action {
            case .start:
                // Stopped and not one that must update first
                // (`mustUpdateWorkspace`, `utils/workspace.tsx:294-302`).
                !busy.contains(workspace.id) && workspace.latestBuild.status == .stopped
                    && WorkspaceAbilities(workspace, canDebug: false, isOwner: isOwner).actions.contains(.start)
            case .stop:
                !busy.contains(workspace.id) && workspace.latestBuild.status == .running
            case .update:
                !busy.contains(workspace.id) && workspace.outdated && workspace.dormantAt == nil
            case .delete:
                canCheck(workspace) && workspace.latestBuild.status != .deleted && !busy.contains(workspace.id)
            case .favorite:
                workspace.ownerID == currentUserID && !workspace.favorite
            case .unfavorite:
                workspace.ownerID == currentUserID && workspace.favorite
            }
        }
    }
}

/// `separateWorkspacesByUpdateType` (`BatchUpdateModalForm.tsx:56-86`).
public struct WorkspaceBatchUpdateReview: Equatable, Sendable {
    public var ready: [Workspace]
    public var upToDate: [Workspace]
    public var dormant: [Workspace]

    public init(_ workspaces: [Workspace]) {
        ready = []
        upToDate = []
        dormant = []
        for workspace in workspaces {
            if !workspace.outdated {
                upToDate.append(workspace)
            } else if workspace.dormantAt != nil {
                dormant.append(workspace)
            } else {
                ready.append(workspace)
            }
        }
    }

    /// The running-workspaces warning and its acknowledgement
    /// (`BatchUpdateModalForm.tsx:163-198`).
    public var hasRunning: Bool { ready.contains { $0.latestBuild.status == .running } }

    /// Submitting waits for every ready workspace to settle
    /// (`BatchUpdateModalForm.tsx:407-423`).
    public var transitioning: [Workspace] { ready.filter { Self.isTransitioning($0) } }

    static func isTransitioning(_ workspace: Workspace) -> Bool {
        switch workspace.latestBuild.status {
        case .pending, .starting, .stopping, .canceling, .deleting: true
        default: false
        }
    }
}

extension WorkspaceBatchAction {
    /// "Start", or "Start (3)" when fewer than the selection qualify.
    func label(eligible: Int, selected: Int) -> String {
        let name = L10n.string("batch.action.\(rawValue)")
        guard let count = shownCount(eligible: eligible, selected: selected) else { return name }
        return L10n.format("batch.action.counted", name, count)
    }

    /// The count the label shows: only when some of the selection, not all
    /// or none, is eligible.
    func shownCount(eligible: Int, selected: Int) -> Int? {
        eligible > 0 && eligible < selected ? eligible : nil
    }

    /// "Stop 3 workspaces", or why there is nothing to do.
    func accessibilityLabel(eligible: Int) -> String {
        eligible == 0 ? L10n.string("batch.a11y.\(rawValue).none") : L10n.plural("batch.a11y.\(rawValue)", eligible)
    }

    func progress(_ index: Int, of total: Int) -> String {
        L10n.format("batch.progress.\(rawValue)", index, total)
    }

    func finished(_ count: Int) -> String {
        L10n.plural("batch.done.\(rawValue)", count)
    }

    func summary(succeeded: Int, of total: Int) -> String {
        L10n.format("batch.summary.\(rawValue)", succeeded, total)
    }
}
