import CoderModels
import Foundation

/// `ActionType` (`site/src/modules/workspaces/actions.ts:6-31`).
public enum WorkspaceActionType: String, Sendable, CaseIterable {
    case start
    case starting
    case updateAndStart
    case updateAndStartRequireActiveVersion
    case stop
    case stopping
    case restart
    case restarting
    case updateAndRestart
    case updateAndRestartRequireActiveVersion
    case deleting
    case updating
    case activate
    case activating
    case retry
    case debug
    case canceling
    case deleted
    case pending
}

/// `abilitiesByWorkspaceStatus` (`site/src/modules/workspaces/actions.ts:51-195`).
public struct WorkspaceAbilities: Equatable, Sendable {
    public var actions: [WorkspaceActionType]
    public var canCancel: Bool
    public var canAcceptJobs: Bool

    public init(actions: [WorkspaceActionType], canCancel: Bool, canAcceptJobs: Bool) {
        self.actions = actions
        self.canCancel = canCancel
        self.canAcceptJobs = canAcceptJobs
    }

    /// `isOwner` is the site role named `owner` (`WorkspaceActions.tsx:69`).
    public init(_ workspace: Workspace, canDebug: Bool, isOwner: Bool) {
        let hasPermissionToCancel = workspace.templateAllowUserCancelWorkspaceJobs || isOwner
        if workspace.dormantAt != nil {
            self.init(actions: [.activate], canCancel: false, canAcceptJobs: true)
            return
        }
        if workspace.latestBuild.hasExternalAgent == true {
            self.init(actions: [], canCancel: false, canAcceptJobs: true)
            return
        }
        switch workspace.latestBuild.status {
        case .starting:
            self.init(actions: [.starting], canCancel: hasPermissionToCancel, canAcceptJobs: false)
        case .running:
            var actions: [WorkspaceActionType] = [.stop]
            if workspace.templateRequireActiveVersion && workspace.outdated {
                actions.append(.updateAndRestartRequireActiveVersion)
            } else if workspace.automaticUpdates == .always && workspace.outdated {
                actions.insert(.updateAndRestart, at: 0)
            } else {
                if workspace.outdated { actions.insert(.updateAndRestart, at: 0) }
                actions.append(.restart)
            }
            self.init(actions: actions, canCancel: false, canAcceptJobs: true)
        case .stopping:
            self.init(actions: [.stopping], canCancel: hasPermissionToCancel, canAcceptJobs: false)
        case .stopped:
            var actions: [WorkspaceActionType] = []
            if workspace.templateRequireActiveVersion && workspace.outdated {
                actions.append(.updateAndStartRequireActiveVersion)
            } else if workspace.automaticUpdates == .always && workspace.outdated {
                actions.append(.updateAndStart)
            } else {
                if workspace.outdated { actions.insert(.updateAndStart, at: 0) }
                actions.append(.start)
            }
            self.init(actions: actions, canCancel: false, canAcceptJobs: true)
        case .canceled:
            self.init(actions: [.start, .stop], canCancel: false, canAcceptJobs: true)
        case .failed:
            var actions: [WorkspaceActionType] = []
            // A retry repeats the transition, so it needs one that the app knows.
            if case .unknown = workspace.latestBuild.transition {} else { actions.append(.retry) }
            if canDebug { actions.append(.debug) }
            if workspace.outdated { actions.insert(.updateAndStart, at: 0) }
            self.init(actions: actions, canCancel: false, canAcceptJobs: true)
        case .pending:
            self.init(actions: [.pending], canCancel: true, canAcceptJobs: false)
        case .canceling:
            self.init(actions: [.canceling], canCancel: false, canAcceptJobs: false)
        case .deleting:
            self.init(actions: [.deleting], canCancel: true, canAcceptJobs: false)
        case .deleted:
            self.init(actions: [.deleted], canCancel: false, canAcceptJobs: false)
        case .unknown:
            // The web throws on an unknown status; offer nothing instead.
            self.init(actions: [], canCancel: false, canAcceptJobs: false)
        }
    }
}
