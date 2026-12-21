import CoderModels
import Foundation

/// `WorkspaceBuildProgress` (`site/src/pages/WorkspacePage/WorkspaceBuildProgress.tsx`),
/// shown while starting, stopping or deleting (docs/08 section 4.3).
public struct BuildProgress: Equatable, Sendable {
    /// Elapsed over P50, nil when past it (indeterminate).
    public var fraction: Double?
    /// "Starting workspace..." and so on.
    public var label: String
    /// "Up to {n} seconds remaining..." or "Any moment now...", nil while the
    /// job is not running.
    public var eta: String?

    public init?(workspace: Workspace, template: Template?, now: Date) {
        let transition: WorkspaceTransition
        switch workspace.latestBuild.status {
        case .starting: transition = .start
        case .stopping: transition = .stop
        case .deleting: transition = .delete
        default: return nil
        }
        guard let stats = template?.buildTimeStats(for: transition), let p50 = stats.p50 else { return nil }
        label = L10n.string("progress.\(transition.rawValue)")
        let job = workspace.latestBuild.job
        guard job.status == .running, let startedAt = job.startedAt?.date, let p95 = stats.p95 else {
            fraction = nil
            eta = nil
            return
        }
        // `estimateFinish`: seconds left against P95, the bar against P50.
        let sinceStartMs = now.timeIntervalSince(startedAt) * 1000
        let secondsLeft = max(Int(((Double(p95) - sinceStartMs) / 1000).rounded(.up)), 0)
        if secondsLeft <= 0 {
            fraction = nil
            eta = L10n.string("progress.anyMoment")
        } else {
            let percent = sinceStartMs * 100 / Double(max(p50, 1))
            fraction = percent < 100 ? percent / 100 : nil
            eta = L10n.format("progress.remaining", secondsLeft)
        }
    }
}

/// A row of screen 23's stages: what `BuildLogStage` shows without its lines.
public struct BuildStageSummary: Equatable, Sendable, Identifiable {
    public var name: String
    public var state: BuildLogStage.State
    public var durationSeconds: Int?

    public var id: String { name }

    public init(name: String, state: BuildLogStage.State, durationSeconds: Int?) {
        self.name = name
        self.state = state
        self.durationSeconds = durationSeconds
    }

    /// The stage's time, as the row shows it.
    public var durationText: String? {
        durationSeconds.map { L10n.format("build.seconds", $0) }
    }
}
