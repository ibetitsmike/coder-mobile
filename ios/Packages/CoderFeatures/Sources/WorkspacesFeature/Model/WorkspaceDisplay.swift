import CoderModels
import DesignKit
import Foundation

/// `ACTIVE_BUILD_STATUSES` (`site/src/modules/workspaces/status.ts:8-14`):
/// statuses in the middle of a transition.
public let activeBuildStatuses: [WorkspaceStatus] = [.canceling, .deleting, .pending, .starting, .stopping]

/// `getDisplayWorkspaceStatus` (`site/src/utils/workspace.tsx:194-266`) with
/// `WorkspaceStatusIndicator`'s health override (`WorkspaceStatusIndicator.tsx:43-45`).
public struct WorkspaceStatusDisplay: Equatable, Sendable {
    public var label: String
    public var variant: WorkspaceStatusVariant
    public var mark: WorkspaceStatusMark

    public init(label: String, variant: WorkspaceStatusVariant, mark: WorkspaceStatusMark) {
        self.label = label
        self.variant = variant
        self.mark = mark
    }

    public init(_ workspace: Workspace) {
        self.init(status: workspace.latestBuild.status, job: workspace.latestBuild.job)
        if !workspace.health.healthy {
            variant = .warning
            if mark == .dot || mark == .none { mark = .warning }
        }
    }

    public init(status: WorkspaceStatus, job: ProvisionerJob?) {
        let transitional = activeBuildStatuses.contains(status)
        switch status {
        case .running: self.init(label: L10n.string("status.running"), variant: .success, mark: .dot)
        case .starting: self.init(label: L10n.string("status.starting"), variant: .pending, mark: .spinner)
        case .stopping: self.init(label: L10n.string("status.stopping"), variant: .inactive, mark: .spinner)
        case .stopped: self.init(label: L10n.string("status.stopped"), variant: .inactive, mark: .none)
        case .deleting: self.init(label: L10n.string("status.deleting"), variant: .warning, mark: .spinner)
        case .deleted: self.init(label: L10n.string("status.deleted"), variant: .warning, mark: .warning)
        case .canceling: self.init(label: L10n.string("status.canceling"), variant: .inactive, mark: .spinner)
        case .canceled: self.init(label: L10n.string("status.canceled"), variant: .inactive, mark: .none)
        case .failed: self.init(label: L10n.string("status.failed"), variant: .failed, mark: .warning)
        case .pending: self.init(label: Self.pendingLabel(job), variant: .pending, mark: .spinner)
        case .unknown: self.init(label: L10n.string("status.loading"), variant: .pending, mark: transitional ? .spinner : .none)
        }
    }

    /// `getPendingStatusLabel` (`site/src/utils/provisionerJob.ts:3-10`).
    static func pendingLabel(_ job: ProvisionerJob?) -> String {
        guard let job, job.queueSize != 0 else { return L10n.string("status.pending") }
        return L10n.format("status.pending.queue", job.queuePosition)
    }
}

/// `getDisplayWorkspaceTemplateName` (`site/src/utils/workspace.tsx:172-178`).
public func templateDisplayName(_ workspace: Workspace) -> String {
    workspace.templateDisplayName.isEmpty ? workspace.templateName : workspace.templateDisplayName
}

/// `lastUsedMessage` (`site/src/utils/workspace.tsx:336-354`): "now" within
/// the last hour, a relative time within 100 years, otherwise never.
public func lastUsedText(_ lastUsedAt: Date, now: Date) -> String {
    if lastUsedAt > now.addingTimeInterval(-3600) { return L10n.string("lastUsed.now") }
    if lastUsedAt > now.addingTimeInterval(-100 * 31_556_952) { return RelativeTime.fromNow(lastUsedAt, now: now) }
    return L10n.string("lastUsed.never")
}

/// `isWorkspaceOn` (`site/src/utils/workspace.tsx:155-159`).
public func isWorkspaceOn(_ workspace: Workspace) -> Bool {
    workspace.latestBuild.transition == .start && workspace.latestBuild.job.status == .succeeded
}

/// The dormancy badge (`WorkspaceDormantBadge.tsx:21-48`): shown when
/// `dormant_at` is set; "Deletion pending" once `deleting_at` is set too.
public enum DormancyBadge: Equatable, Sendable {
    case dormant
    case deletionPending(Date)

    public init?(_ workspace: Workspace) {
        guard workspace.dormantAt != nil else { return nil }
        if let deletingAt = workspace.deletingAt {
            self = .deletionPending(deletingAt.date)
        } else {
            self = .dormant
        }
    }

    public var label: String {
        switch self {
        case .dormant: L10n.string("badge.dormant")
        case .deletionPending: L10n.string("badge.deletionPending")
        }
    }
}

/// `AgentStatus` (`site/src/modules/resources/AgentStatus.tsx:179-261`): the
/// label and tone of an agent's connection and lifecycle state (docs/08 section 4.5).
public struct AgentStatusDisplay: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case ready
        case pulsing
        case off
        case warning
    }

    public var label: String
    public var tone: Tone

    public init(_ agent: WorkspaceAgent) {
        switch agent.status {
        case .connecting:
            self.init(label: L10n.string("agent.connecting"), tone: .pulsing)
        case .disconnected:
            self.init(label: L10n.string("agent.disconnected"), tone: .off)
        case .timeout:
            self.init(label: L10n.string("agent.timeout"), tone: .warning)
        case .connected:
            if agent.scripts.isEmpty {
                self.init(label: L10n.string("agent.ready"), tone: .ready)
                return
            }
            switch agent.lifecycleState {
            case .created, .starting:
                self.init(label: L10n.string("agent.starting"), tone: .pulsing)
            case .shuttingDown:
                self.init(label: L10n.string("agent.stopping"), tone: .pulsing)
            case .shutdownTimeout:
                self.init(label: L10n.string("agent.shutdownTimeout"), tone: .warning)
            case .shutdownError:
                self.init(label: L10n.string("agent.shutdownError"), tone: .warning)
            case .off:
                self.init(label: L10n.string("agent.stopped"), tone: .off)
            default:
                self.init(label: L10n.string("agent.ready"), tone: .ready)
            }
        case .unknown:
            self.init(label: L10n.string("agent.disconnected"), tone: .off)
        }
    }

    init(label: String, tone: Tone) {
        self.label = label
        self.tone = tone
    }
}

/// The last use in the row of a workspace that does not run.
func workspaceRowAge(_ workspace: Workspace, now: Date) -> String? {
    guard workspace.latestBuild.status != .running, !activeBuildStatuses.contains(workspace.latestBuild.status) else { return nil }
    let used = workspace.lastUsedAt.date
    // The server has the year 1 for a workspace that nobody used.
    if used < now.addingTimeInterval(-100 * 31_556_952) { return L10n.string("lastUsed.never") }
    return rowAge(used, now: now)
}

/// What a workspace's row says after the status.
enum WorkspaceRowNote: Equatable {
    case dormancy(DormancyBadge)
    case outdated

    init?(_ workspace: Workspace) {
        if let badge = DormancyBadge(workspace) {
            self = .dormancy(badge)
        } else if workspace.outdated {
            self = .outdated
        } else {
            return nil
        }
    }
}
