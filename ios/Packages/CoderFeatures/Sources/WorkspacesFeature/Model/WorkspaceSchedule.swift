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
        public enum Kind: Equatable, Sendable {
            case normal, requiredStopSoon, shuttingDown
        }
        public var message: String
        public var danger: Bool
        public var kind: Kind = .normal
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
                return Autostop(message: L10n.string("schedule.requiredStopSoon"), danger: true, kind: .requiredStopSoon)
            }
            if now > deadline {
                return Autostop(message: L10n.string("schedule.shuttingDown"), danger: false, kind: .shuttingDown)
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

    public static func deadlineReason(_ change: WorkspaceDeadlineChange, template: String, isRequiredStop: Bool, now: Date) -> String? {
        guard let changedAt = change.changedAt?.date else { return nil }
        let since = L10n.format("relative.past", RelativeTime.humanize(seconds: max(0, now.timeIntervalSince(changedAt))))
        let name = L10n.string(isRequiredStop ? "deadline.autostop" : "deadline.this")
        let actor = change.changedBy?.username ?? L10n.string("deadline.someone")
        switch change.reason {
        case "build":
            guard let by = change.changedBy?.username else { return nil }
            return L10n.format("deadline.build", by, since)
        case "activity":
            let names = change.activityNames
            var items = Array(names.prefix(3))
            if names.count > 3 { items.append(L10n.format("deadline.more", String(names.count - 3))) }
            let activity: String
            switch items.count {
            case 0: activity = L10n.string("deadline.activityUnnamed")
            case 1: activity = items[0]
            case 2: activity = L10n.format("deadline.two", items[0], items[1])
            default: activity = L10n.format("deadline.list", items.dropLast().joined(separator: ", "), items[items.count - 1])
            }
            return L10n.format("deadline.activity", activity, name, since)
        case "user_changed":
            return L10n.format("deadline.user", actor, name, since)
        case "autostop_disabled":
            return L10n.format("deadline.autostopOff", actor, since)
        case "template_schedule":
            if let by = change.changedBy?.username {
                return L10n.format("deadline.templateBy", by, template, since)
            }
            return L10n.format("deadline.template", template, since)
        default:
            return L10n.format(isRequiredStop ? "deadline.unknownAutostop" : "deadline.unknown", since)
        }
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
