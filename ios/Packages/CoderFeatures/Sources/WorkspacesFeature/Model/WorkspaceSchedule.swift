import CoderModels
import Foundation

/// `WorkspaceActivityStatus` (`site/src/modules/workspaces/activity.ts:4-45`).
public enum WorkspaceActivityStatus: Equatable, Sendable {
    case ready
    case connected
    case inactive
    case notRunning

    public init(_ workspace: Workspace, now: Date) {
        guard workspace.latestBuild.status == .running else {
            self = .notRunning
            return
        }
        let builtAt = workspace.latestBuild.createdAt.date
        let usedAt = workspace.lastUsedAt.date
        let isBuiltRecently = builtAt > usedAt.addingTimeInterval(-1)
        let isUsedRecently = usedAt > now.addingTimeInterval(-120)
        if isUsedRecently && isBuiltRecently && workspace.health.healthy {
            self = .ready
        } else if isUsedRecently {
            self = .connected
        } else {
            self = .inactive
        }
    }
}

/// The schedule row (docs/08 section 5, docs/10 screen 22).
public struct WorkspaceSchedule: Equatable, Sendable {
    /// `autostopDisplay` (`site/src/utils/schedule.tsx:81-175`), without the tooltip.
    public struct Autostop: Equatable, Sendable {
        public var message: String
        public var danger: Bool
    }

    /// `deadlineExtensionMin` and `deadlineExtensionMax` (`schedule.tsx:189-190`).
    public static let extensionMin: TimeInterval = 30 * 60
    public static let extensionMax: TimeInterval = 24 * 3600

    public static func autostop(_ workspace: Workspace, activity: WorkspaceActivityStatus, now: Date) -> Autostop {
        if isWorkspaceOn(workspace), let deadline = workspace.latestBuild.deadline?.date {
            if activity == .connected, let maxDeadline = workspace.latestBuild.maxDeadline?.date,
               // The web compares against the deadline plus two hours, not now
               // (`schedule.tsx:100-106`).
               maxDeadline < deadline.addingTimeInterval(2 * 3600) {
                return Autostop(message: L10n.string("schedule.requiredStopSoon"), danger: true)
            }
            if now > deadline {
                return Autostop(message: L10n.string("schedule.shuttingDown"), danger: false)
            }
            return Autostop(
                message: L10n.format("schedule.stopRelative", RelativeTime.fromNow(deadline, now: now)),
                danger: deadline.timeIntervalSince(now) < 3600
            )
        }
        guard let ttl = workspace.ttlMs, ttl >= 1 else {
            return Autostop(message: L10n.string("schedule.manual"), danger: false)
        }
        return Autostop(
            message: L10n.format("schedule.stopAfterStart", RelativeTime.humanize(seconds: Double(ttl) / 1000)),
            danger: false
        )
    }

    /// The deadline the row shows: only while the workspace is on and has one
    /// (`WorkspaceScheduleControls.tsx:292-308`).
    public static func deadline(_ workspace: Workspace) -> Date? {
        guard isWorkspaceOn(workspace) else { return nil }
        return workspace.latestBuild.deadline?.date
    }

    /// `getMaxDeadline` (`schedule.tsx:197-207`): the build's `updated_at` plus 24 hours.
    public static func maxDeadline(_ workspace: Workspace) -> Date {
        workspace.latestBuild.updatedAt.date.addingTimeInterval(extensionMax)
    }

    /// `getMinDeadline` (`schedule.tsx:213-215`).
    public static func minDeadline(now: Date) -> Date {
        now.addingTimeInterval(extensionMin)
    }

    /// `getMaxDeadlineChange` (`schedule.tsx:223-226`): whole hours between two deadlines.
    public static func maxDeadlineChange(_ deadline: Date, _ extreme: Date) -> Int {
        Int(abs(deadline.timeIntervalSince(extreme) / 3600).rounded(.towardZero))
    }

    /// The plus button is enabled while at least one whole hour fits before
    /// the maximum (`WorkspaceScheduleControls.tsx:124-130`).
    public static func canAddHour(deadline: Date, workspace: Workspace) -> Bool {
        maxDeadlineChange(deadline, maxDeadline(workspace)) >= 1
    }

    /// The minus button, the same way against the minimum, half an hour
    /// from now (`WorkspaceScheduleControls.tsx:124-130`).
    public static func canSubtractHour(deadline: Date, now: Date) -> Bool {
        maxDeadlineChange(deadline, minDeadline(now: now)) >= 1
    }
}
