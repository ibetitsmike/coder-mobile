import CoderModels
import Foundation
import Observation
import QueryCache

/// "Build #N" (`WorkspaceBuildPageView.tsx:117-237`): the build's stats,
/// its log and its timeline. The workspace's latest build follows the
/// detail's live copy, so a running build streams and then reads its log
/// once it finished.
@MainActor
@Observable
public final class WorkspaceBuildDetailModel: Identifiable, Hashable {
    public nonisolated let buildID: String
    public let log: BuildLogModel
    public let timings: BuildTimingsModel

    @ObservationIgnored private let initial: WorkspaceBuild
    @ObservationIgnored private let workspaceKey: QueryKey
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(
        build: WorkspaceBuild,
        workspaceKey: QueryKey,
        cache: QueryCache,
        service: WorkspacesService,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        buildID = build.id
        initial = build
        self.workspaceKey = workspaceKey
        self.cache = cache
        log = BuildLogModel(service: service, sleep: sleep)
        timings = BuildTimingsModel(service: service, sleep: sleep)
    }

    isolated deinit {
        task?.cancel()
        log.stop()
        timings.stop()
    }

    public nonisolated var id: String { buildID }

    public nonisolated static func == (lhs: WorkspaceBuildDetailModel, rhs: WorkspaceBuildDetailModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// The detail's live copy while this is the latest build, else the row's.
    public var build: WorkspaceBuild {
        if let latest = cache.data(workspaceKey, as: Workspace.self)?.latestBuild, latest.id == buildID { return latest }
        return initial
    }

    public func start() {
        guard task == nil else { return }
        sync()
        task = Task { [weak self] in
            for await _ in Observations({ [weak self] in self?.build.job.completedAt }) {
                guard !Task.isCancelled else { break }
                self?.sync()
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        log.stop()
        timings.stop()
    }

    private func sync() {
        let build = build
        log.show(buildID: build.id, jobFinished: build.job.completedAt != nil)
        timings.follow(build)
    }

    // MARK: Stats (`WorkspaceBuildPageView.tsx:131-150`)

    public struct Stat: Hashable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }
    }

    public func stats(locale: Locale = .current, timeZone: TimeZone = .current) -> [Stat] {
        let build = build
        var started = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        started.timeZone = timeZone
        return [
            Stat(label: L10n.string("buildDetail.workspace"), value: build.workspaceName),
            Stat(label: L10n.string("buildDetail.templateVersion"), value: build.templateVersionName),
            Stat(label: L10n.string("buildDetail.duration"), value: Self.duration(build)),
            Stat(label: L10n.string("buildDetail.startedAt"), value: build.createdAt.date.formatted(started)),
            Stat(label: L10n.string("buildDetail.action"), value: BuildHistoryRow.transitionLabel(build.transition)),
        ]
    }

    /// `displayWorkspaceBuildDuration` (`utils/workspace.tsx:97-118`): whole
    /// seconds between the job's start and end, or "In progress".
    static func duration(_ build: WorkspaceBuild) -> String {
        guard let started = build.job.startedAt, let completed = build.job.completedAt else {
            return L10n.string("buildDetail.inProgress")
        }
        let seconds = Int(completed.date.timeIntervalSince(started.date))
        return seconds == 1 ? L10n.string("buildDetail.oneSecond") : L10n.format("buildDetail.seconds", String(seconds))
    }

    /// A failed delete suggests deleting without destroying resources
    /// (`WorkspaceBuildPageView.tsx:210-226`).
    public var orphanCommand: String? {
        let build = build
        guard build.transition == .delete, build.job.status == .failed else { return nil }
        return "coder rm \(build.workspaceOwnerName)/\(build.workspaceName) --orphan"
    }

    /// The provisioner stopped writing logs past 1 MB.
    public var logsOverflowed: Bool { build.job.logsOverflowed }

    public var title: String { L10n.format("buildDetail.title", String(build.buildNumber)) }
}
