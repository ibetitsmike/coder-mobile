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

    /// The values the build ran with. Empty until they load.
    public private(set) var parameters: [Parameter] = []
    public private(set) var parametersFailed = false

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private var parametersTask: Task<Void, Never>?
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
        self.service = service
        log = BuildLogModel(service: service, sleep: sleep)
        timings = BuildTimingsModel(service: service, sleep: sleep)
    }

    isolated deinit {
        task?.cancel()
        parametersTask?.cancel()
        log.stop()
        timings.stop()
    }

    public nonisolated var id: String { buildID }

    public nonisolated static func == (lhs: WorkspaceBuildDetailModel, rhs: WorkspaceBuildDetailModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// The detail's live copy while this is the latest build, else the row's.
    public var build: WorkspaceBuild {
        latest ?? initial
    }

    /// The build from the live workspace, while it is the latest one.
    private var latest: WorkspaceBuild? {
        guard let latest = cache.data(workspaceKey, as: Workspace.self)?.latestBuild, latest.id == buildID else { return nil }
        return latest
    }

    public func start() {
        guard task == nil else { return }
        sync()
        loadParameters()
        task = Task { [weak self] in
            for await _ in Observations({ [weak self] in self?.followed }) {
                guard !Task.isCancelled else { break }
                self?.sync()
            }
        }
    }

    /// What the log and the timeline follow.
    private struct Followed: Sendable {
        var completedAt: Timestamp?
        var timings: ExpectedTimings
    }

    private var followed: Followed {
        let build = build
        return Followed(completedAt: build.job.completedAt, timings: ExpectedTimings(build, isLatest: latest != nil))
    }

    public func stop() {
        task?.cancel()
        task = nil
        parametersTask?.cancel()
        parametersTask = nil
        log.stop()
        timings.stop()
    }

    private func sync() {
        let build = build
        log.show(buildID: build.id, jobFinished: build.job.completedAt != nil)
        timings.follow(build, isLatest: latest != nil)
    }

    // MARK: Parameters

    /// One value, nil when it is not to be shown.
    public struct Parameter: Hashable, Sendable, Identifiable {
        public var name: String
        public var title: String
        public var value: String?
        public var id: String { name }
    }

    public func loadParameters() {
        guard parametersTask == nil, parameters.isEmpty else { return }
        parametersFailed = false
        let build = build
        let service = service
        parametersTask = Task { [weak self] in
            let loaded = try? await Self.parameters(of: build, service: service)
            guard let self, !Task.isCancelled else { return }
            parametersTask = nil
            parameters = loaded ?? []
            parametersFailed = loaded == nil
        }
    }

    /// Only the template version knows which values are secret, so a value
    /// it does not describe, or that it cannot be asked about, stays hidden.
    private nonisolated static func parameters(of build: WorkspaceBuild, service: WorkspacesService) async throws -> [Parameter] {
        let values = try await service.buildParameters(build.id)
        guard !values.isEmpty else { return [] }
        let evaluated = try? await service.evaluateParameters(build.templateVersionID, build.workspaceOwnerID, values)
        let known = await WorkspaceParametersModel.sorted(evaluated?.parameters ?? [])
        var rows: [Parameter] = []
        for parameter in known {
            guard let value = values.first(where: { $0.name == parameter.name })?.value else { continue }
            let shown = await WorkspaceParametersModel.displayValue(value, parameter: parameter)
            rows.append(Parameter(
                name: parameter.name,
                title: parameter.displayName.isEmpty ? parameter.name : parameter.displayName,
                value: parameter.styling.maskInput == true ? nil : shown
            ))
        }
        let names = Set(rows.map(\.name))
        return rows + values.filter { !names.contains($0.name) }.map { Parameter(name: $0.name, title: $0.name, value: nil) }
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
