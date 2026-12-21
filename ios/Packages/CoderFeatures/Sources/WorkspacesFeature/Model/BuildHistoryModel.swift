import CoderModels
import Foundation
import Observation
import QueryCache

/// A workspace's builds, newest first, 25 at a time behind "Show more
/// builds" (`HistorySidebar.tsx:22-66`, `queries/workspaceBuilds.ts:64-89`).
/// The detail invalidates the same key when the latest build changes, so
/// a new build appears at the top.
@MainActor
@Observable
public final class BuildHistoryModel: Identifiable, Hashable {
    public nonisolated let workspaceID: String
    /// The build pushed from a row.
    public var openBuild: WorkspaceBuildDetailModel?

    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let workspaceKey: QueryKey
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var observing = false

    static let pageSize = 25

    public init(
        workspaceID: String,
        workspaceKey: QueryKey,
        cache: QueryCache,
        service: WorkspacesService,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.workspaceID = workspaceID
        self.workspaceKey = workspaceKey
        self.cache = cache
        self.service = service
        self.sleep = sleep
    }

    isolated deinit {
        if observing { cache.release(key) }
    }

    public nonisolated var id: String { workspaceID }

    public nonisolated static func == (lhs: BuildHistoryModel, rhs: BuildHistoryModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    public var key: QueryKey { .workspaceBuilds(workspaceID: workspaceID) }
    public var state: QueryState { cache.state(key) }

    /// The loaded builds without repeats: a build that arrived while paging
    /// shifts the offsets, so a later page can repeat the last row.
    public var builds: [WorkspaceBuild]? {
        cache.data(key, as: InfiniteData<[WorkspaceBuild]>.self).map { data in
            var seen = Set<String>()
            return data.pages.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        }
    }

    public var hasMore: Bool { state.hasNextPage }
    public var isLoadingMore: Bool { state.fetchStatus == .fetchingNextPage }
    /// A later page failed: the rows stay, with a retry under them.
    public var loadMoreFailed: Bool { state.status == .error && builds != nil }

    public func start() {
        guard !observing else { return }
        observing = true
        let fetch = service.builds
        let workspaceID = workspaceID
        let limit = Self.pageSize
        cache.observe(InfiniteQueryDefinition<[WorkspaceBuild]>(
            key: key,
            initialPageParam: 0,
            nextPageParam: { last, pages in last.count < limit ? nil : pages.count + 1 },
            fetchPage: { page in try await fetch(workspaceID, limit, Self.offset(page: page, limit: limit)) }
        ))
    }

    public func stop() {
        guard observing else { return }
        observing = false
        cache.release(key)
    }

    public func showMore() {
        cache.fetchNextPage(key)
    }

    /// The first page failed: read it again; a later page failed: read that one.
    public func retry() {
        if builds != nil, hasMore {
            cache.fetchNextPage(key)
        } else {
            cache.invalidate(.key(key))
        }
    }

    public func open(_ build: WorkspaceBuild) {
        openBuild = WorkspaceBuildDetailModel(build: build, workspaceKey: workspaceKey, cache: cache, service: service, sleep: sleep)
    }

    /// Page 0 and 1 both read from the start (`workspaceBuilds.ts:82-85`).
    nonisolated static func offset(page: Int, limit: Int) -> Int {
        page <= 0 ? 0 : (page - 1) * limit
    }
}

/// One history row (`WorkspaceBuildData.tsx:21-65`).
public struct BuildHistoryRow: Hashable, Sendable {
    public var build: WorkspaceBuild

    public init(_ build: WorkspaceBuild) {
        self.build = build
    }

    /// "Start by alice", or the transition alone when the reason names nobody.
    public var title: String {
        let transition = BuildHistoryRow.transitionLabel(build.transition)
        guard let initiator = initiatedBy else { return transition }
        return L10n.format("history.row.title", transition, initiator)
    }

    /// `getDisplayWorkspaceBuildInitiatedBy` (`utils/workspace.tsx:24-48`):
    /// the user for a user reason, "Coder" for a system one.
    public var initiatedBy: String? {
        switch build.reason {
        case .initiator, .dashboard, .cli, .sshConnection, .vscodeConnection, .jetbrainsConnection:
            return build.initiatorName
        case .autostart, .autostop, .dormancy, .autodelete:
            return L10n.string("history.initiator.coder")
        case .unknown(let value):
            if value == "task_auto_pause" { return L10n.string("history.initiator.coder") }
            if value == "task_manual_pause" || value == "task_resume" { return build.initiatorName }
            return nil
        }
    }

    /// Shown only for a start that a user asked for (`WorkspaceBuildData.tsx:24-28`).
    public var reason: String? {
        guard build.transition == .start else { return nil }
        return switch build.reason {
        case .initiator: L10n.string("history.reason.initiator")
        case .dashboard: L10n.string("history.reason.dashboard")
        case .cli: L10n.string("history.reason.cli")
        case .sshConnection: L10n.string("history.reason.sshConnection")
        case .vscodeConnection: L10n.string("history.reason.vscodeConnection")
        case .jetbrainsConnection: L10n.string("history.reason.jetbrainsConnection")
        case .unknown("task_resume"): L10n.string("history.reason.taskResume")
        default: nil
        }
    }

    var result: String {
        switch build.job.status {
        case .pending: L10n.string("status.pending")
        case .running: L10n.string("status.running")
        case .succeeded: L10n.string("history.result.succeeded")
        case .canceling: L10n.string("status.canceling")
        case .canceled: L10n.string("status.canceled")
        case .failed: L10n.string("status.failed")
        case .unknownStatus, .unknown: L10n.string("history.result.unknown")
        }
    }

    public func time(now: Date) -> String {
        RelativeTime.fromNow(build.createdAt.date, now: now)
    }

    public func accessibilityLabel(now: Date) -> String {
        [title, result, reason.map { L10n.format("history.row.reason", $0) }, time(now: now)].compactMap { $0 }.joined(separator: ", ")
    }

    /// The web capitalizes the transition with CSS.
    public static func transitionLabel(_ transition: WorkspaceTransition) -> String {
        switch transition {
        case .start: L10n.string("history.transition.start")
        case .stop: L10n.string("history.transition.stop")
        case .delete: L10n.string("history.transition.delete")
        case .unknown(let value): value.prefix(1).uppercased() + value.dropFirst()
        }
    }
}
