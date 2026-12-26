import CoderModels
import Foundation
import Observation

/// What a build says about its agents, and so which timings its timeline
/// should have (coder/coder#33086).
struct ExpectedTimings: Hashable, Sendable {
    /// Only the latest build's agents can still be starting.
    var isStarting: Bool
    /// Agents that connected once.
    var connections: Int
    /// Scripts with a status, whatever started them.
    var scripts: Int

    init(_ build: WorkspaceBuild, isLatest: Bool) {
        self.init(agents: build.resources.flatMap { $0.agents ?? [] }, isLatest: isLatest)
    }

    init(agents: [WorkspaceAgent], isLatest: Bool) {
        isStarting = isLatest && agents.contains { $0.lifecycleState == .starting }
        connections = agents.count { $0.firstConnectedAt != nil }
        scripts = agents.flatMap(\.scripts).count { $0.status != nil }
    }

    func isMissing(connections: Int, scripts: Int) -> Bool {
        connections < self.connections || scripts < self.scripts
    }

    func isMissing(in timeline: BuildTimeline?) -> Bool {
        guard let timeline else { return true }
        return isMissing(connections: timeline.connectionCount, scripts: timeline.scriptCount)
    }
}

/// One build's timeline: read once the job completed, then each second while
/// an agent is starting, and then until the timeline has every timing that
/// the build reports, since the agent saves them late (DECISIONS P75).
@MainActor
@Observable
public final class BuildTimingsModel {
    public private(set) var buildID: String?
    /// Nil until the first read answers.
    public private(set) var timeline: BuildTimeline?
    public private(set) var failed = false
    /// The reads ended: every timing is there, a read failed or the polls
    /// ran out.
    public var settled: Bool { settledExpected != nil }
    /// The web's collapsible starts closed.
    public var isExpanded = false
    /// The stage whose resources or scripts are open.
    public var selectedStage: BuildTimeline.Stage?

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var expected: ExpectedTimings?
    /// What the build reported when the reads ended.
    private var settledExpected: ExpectedTimings?

    /// A stop or delete has no agent to connect, so the web's skeleton
    /// would spin for good; once the reads settle without stages to draw,
    /// the section hides (DECISIONS P25).
    public var hasNoTimeline: Bool { settled && timeline?.isLoading == true }

    /// The web refetches without end. A timing that the server lost never
    /// comes, so the reads stop after a minute.
    static let maxPolls = 60

    public init(service: WorkspacesService, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.service = service
        self.sleep = sleep
    }

    isolated deinit {
        task?.cancel()
    }

    /// Follows `build`: a new build drops the old timeline, a job that has
    /// not completed is not read, and the same build is read until its
    /// reads settle, so a screen that left mid-poll resumes on return. When
    /// the build reports more later, it is read again.
    func follow(_ build: WorkspaceBuild, isLatest: Bool) {
        if build.id != buildID {
            stop()
            buildID = build.id
            timeline = nil
            failed = false
            settledExpected = nil
            isExpanded = false
            selectedStage = nil
        }
        let expected = ExpectedTimings(build, isLatest: isLatest)
        self.expected = expected
        guard task == nil, !failed, settledExpected != expected, build.job.completedAt != nil else { return }
        if settled, !expected.isStarting, !expected.isMissing(in: timeline) {
            settledExpected = expected
            return
        }
        load(build.id)
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    public func retry() {
        guard let buildID, failed else { return }
        failed = false
        settledExpected = nil
        load(buildID)
    }

    private func load(_ buildID: String) {
        let fetch = service.timings
        task = Task { [weak self] in
            var polls = 0
            while true {
                do {
                    let timings = try await fetch(buildID)
                    guard let self, !Task.isCancelled else { return }
                    let next = BuildTimeline(timings)
                    if next != self.timeline { self.timeline = next }
                    // The build can report more while this reads.
                    if self.expected?.isStarting != true {
                        polls += 1
                        if self.expected?.isMissing(in: next) != true || polls == Self.maxPolls { break }
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if self.timeline == nil { self.failed = true }
                    break
                }
                guard let sleep = self?.sleep else { return }
                do { try await sleep(.seconds(1)) } catch { return }
            }
            self?.task = nil
            self?.settledExpected = self?.expected
        }
    }
}
