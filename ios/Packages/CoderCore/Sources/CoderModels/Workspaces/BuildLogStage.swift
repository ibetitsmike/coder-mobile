import Foundation

/// A build log's stages, for screen 23 and the chat's workspace tool cards,
/// grouped the way `WorkspaceBuildLogs` groups them
/// (`site/src/modules/workspaces/WorkspaceBuildLogs/WorkspaceBuildLogs.tsx:12-99`):
/// by `stage` in arrival order, each with `{n} second(s)` once it has two lines.
public struct BuildLogStage: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        case done
        case active
        case failed
    }

    public var name: String
    public var logs: [ProvisionerJobLog]
    public var state: State

    public var id: String { name }

    /// `getStageDurationInSeconds`: nil with fewer than two lines.
    public var durationSeconds: Int? {
        guard logs.count >= 2, let first = logs.first, let last = logs.last else { return nil }
        return Int(last.createdAt.date.timeIntervalSince(first.createdAt.date).rounded(.towardZero))
    }

    /// A stage whose lines are all empty shows only its header.
    public var isEmpty: Bool { logs.allSatisfy { $0.output.isEmpty } }

    /// `groupLogsByStage`, with the last stage active while the job runs and
    /// failed when the job failed.
    public static func stages(_ logs: [ProvisionerJobLog], jobStatus: ProvisionerJobStatus) -> [BuildLogStage] {
        var order: [String] = []
        var byStage: [String: [ProvisionerJobLog]] = [:]
        for log in logs {
            if byStage[log.stage] == nil { order.append(log.stage) }
            byStage[log.stage, default: []].append(log)
        }
        return order.enumerated().map { index, name in
            BuildLogStage(name: name, logs: byStage[name] ?? [], state: state(isLast: index == order.count - 1, jobStatus: jobStatus))
        }
    }

    /// Only the last stage follows the job: active while it runs, failed
    /// when it failed; every earlier stage is done.
    public static func state(isLast: Bool, jobStatus: ProvisionerJobStatus) -> State {
        switch (isLast, jobStatus) {
        case (true, .pending), (true, .running), (true, .canceling): .active
        case (true, .failed): .failed
        default: .done
        }
    }
}
