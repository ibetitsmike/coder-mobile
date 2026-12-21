import CoderModels
import Foundation
import Observation

/// One build's timeline (`WorkspaceReadyPage.tsx:203-226`): read once the
/// job completed, then every second while fewer script timings came back
/// than the build has startup scripts, since the agent saves them later.
@MainActor
@Observable
public final class BuildTimingsModel {
    public private(set) var buildID: String?
    /// Nil until the first read answers.
    public private(set) var timeline: BuildTimeline?
    public private(set) var failed = false
    /// The reads ended: the scripts all reported, a read failed or the
    /// polls ran out.
    public private(set) var settled = false
    /// The web's collapsible starts closed.
    public var isExpanded = false
    /// The stage whose resources or scripts are open.
    public var selectedStage: BuildTimeline.Stage?

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var expectedScripts = 0

    /// A stop or delete has no agent to connect, so the web's skeleton
    /// would spin for good; once the reads settle without stages to draw,
    /// the section hides (DECISIONS P25).
    public var hasNoTimeline: Bool { settled && timeline?.isLoading == true }

    /// The web refetches without end; a build whose scripts never report
    /// stops after a minute.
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
    /// reads settle, so a screen that left mid-poll resumes on return.
    public func follow(_ build: WorkspaceBuild) {
        if build.id != buildID {
            stop()
            buildID = build.id
            timeline = nil
            failed = false
            settled = false
            isExpanded = false
            selectedStage = nil
        }
        guard task == nil, !settled, !failed, build.job.completedAt != nil else { return }
        expectedScripts = build.resources.flatMap { $0.agents ?? [] }.flatMap(\.scripts).filter(\.runOnStart).count
        load(build.id)
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    public func retry() {
        guard let buildID, failed else { return }
        failed = false
        settled = false
        load(buildID)
    }

    private func load(_ buildID: String) {
        let fetch = service.timings
        let expected = expectedScripts
        task = Task { [weak self] in
            for poll in 0..<Self.maxPolls {
                do {
                    let timings = try await fetch(buildID)
                    guard let self, !Task.isCancelled else { return }
                    let next = BuildTimeline(timings)
                    if next != self.timeline { self.timeline = next }
                    if timings.agentScriptTimings.count == expected { break }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if self.timeline == nil { self.failed = true }
                    break
                }
                guard poll < Self.maxPolls - 1, let sleep = self?.sleep else { break }
                do { try await sleep(.seconds(1)) } catch { return }
            }
            self?.task = nil
            self?.settled = true
        }
    }
}
