import CoderModels
import CoderRealtime
import Foundation
import Observation

/// The build log of screen 23 (docs/08 section 4.4): streamed with
/// `follow=true` while the job runs, read once when it has finished.
@MainActor
@Observable
public final class BuildLogModel {
    public private(set) var buildID: String?
    public private(set) var logs: [ProvisionerJobLog] = []
    public private(set) var isLoading = false
    public private(set) var failed = false
    /// `logs` in runs of `BuildLogChunk.size`, so however long the log grows
    /// the lazy log view diffs and places a short list of views.
    public private(set) var chunks: [BuildLogChunk] = []
    /// Set only when it changes, for views that need no more than this.
    public private(set) var hasLogs = false
    /// "Follow" keeps the view pinned to the newest line (docs/10 screen 23).
    public var follows = true
    /// Each stage's name and duration, set only when one of them changes,
    /// so a line that leaves them as they were does not redraw the stages.
    private(set) var stageParts: [StagePart] = []

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var streaming = false
    @ObservationIgnored private let lastID = LockedID()
    @ObservationIgnored private var tally = StageTally()
    /// Streamed lines waiting for the next flush.
    @ObservationIgnored private var pending: [ProvisionerJobLog] = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    /// A connection replays the whole log at once, so streamed lines are
    /// applied once per display frame rather than once per line.
    private static let flushInterval: Duration = .milliseconds(16)

    public init(service: WorkspacesService, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.service = service
        self.sleep = sleep
    }

    /// `WorkspaceBuildLogs`' stage headers, the last one following the job.
    public func stages(jobStatus: ProvisionerJobStatus) -> [BuildStageSummary] {
#if DEBUG
        StreamPerfSpans.measure("buildLog.stages") { summaries(jobStatus: jobStatus) }
#else
        summaries(jobStatus: jobStatus)
#endif
    }

    private func summaries(jobStatus: ProvisionerJobStatus) -> [BuildStageSummary] {
        stageParts.enumerated().map { index, part in
            BuildStageSummary(
                name: part.name,
                state: BuildLogStage.state(isLast: index == stageParts.count - 1, jobStatus: jobStatus),
                durationSeconds: part.durationSeconds
            )
        }
    }

    /// Shows a build's log. A running job streams; a finished one is read
    /// with the plain `GET` (`api.ts:1877-1885`). Calling again for the same
    /// build only switches from streaming to the final read when the job ended.
    public func show(buildID: String, jobFinished: Bool) {
        if buildID == self.buildID {
            if jobFinished && streaming { finish() }
            return
        }
        stop()
        self.buildID = buildID
        logs = []
        chunks = []
        hasLogs = false
        tally = StageTally()
        stageParts = []
        lastID.set(nil)
        failed = false
        if jobFinished { read() } else { stream() }
    }

    public func stop() {
        flush()
        streamTask?.cancel()
        streamTask = nil
        streaming = false
    }

    /// The job finished while streaming: the server closes the socket, so
    /// read the whole log once to fill anything the stream missed.
    private func finish() {
        stop()
        read()
    }

    private func stream() {
        guard let buildID else { return }
        streaming = true
        isLoading = logs.isEmpty
        let lastID = lastID
        // `after: -1` retrieves all the logs (`useWorkspaceBuildLogs.ts:23-25`);
        // a reconnect resumes after the last line received.
        let events = service.watchBuildLogs(buildID) { lastID.get() ?? -1 }
        streamTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .frame(let frame):
                    guard let log = try? WireJSON.decoder.decode(ProvisionerJobLog.self, from: frame.data) else { continue }
                    self.enqueue(log)
                case .open, .disconnected:
                    self.isLoading = false
                case .unauthorized, .closed:
                    return
                }
            }
            if !Task.isCancelled { self?.flush() }
        }
    }

    private func enqueue(_ line: ProvisionerJobLog) {
        pending.append(line)
        lastID.set(max(lastID.get() ?? line.id, line.id))
        guard flushTask == nil else { return }
        let sleep = sleep
        flushTask = Task { [weak self] in
            try? await sleep(Self.flushInterval)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    private func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard !pending.isEmpty else { return }
        let lines = pending
        pending = []
        append(lines)
    }

    private func read() {
        guard let buildID else { return }
        isLoading = logs.isEmpty
        let fetch = service.buildLogs
        Task { [weak self] in
            do {
                let all = try await fetch(buildID)
                guard let self, self.buildID == buildID else { return }
                self.append(all)
                self.isLoading = false
            } catch {
                guard let self, self.buildID == buildID else { return }
                self.isLoading = false
                self.failed = self.logs.isEmpty
            }
        }
    }

    private func append(_ incoming: [ProvisionerJobLog]) {
#if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("buildLog.append", span) }
#endif
        guard !incoming.isEmpty else { return }
        if Self.extends(logs.last?.id, with: incoming) {
            // The stream's usual case: each line is newer than the one before.
            logs.append(contentsOf: incoming)
            var chunks = chunks
            for line in incoming {
                tally.add(line)
                BuildLogChunk.append(line, to: &chunks)
            }
            self.chunks = chunks
        } else {
            // A reconnect's replay, lines out of order or the final read.
            var known = Set(logs.map(\.id))
            let fresh = incoming.filter { known.insert($0.id).inserted }
            guard !fresh.isEmpty else { return }
            logs = (logs + fresh).sorted { $0.id < $1.id }
            tally = StageTally(logs)
            var chunks: [BuildLogChunk] = []
            for line in logs { BuildLogChunk.append(line, to: &chunks) }
            self.chunks = chunks
        }
        lastID.set(logs.last?.id)
        let parts = tally.parts
        if parts != stageParts { stageParts = parts }
        if !hasLogs { hasLogs = true }
        if isLoading { isLoading = false }
    }

    private static func extends(_ last: Int64?, with lines: [ProvisionerJobLog]) -> Bool {
        var previous = last ?? .min
        for line in lines {
            guard line.id > previous else { return false }
            previous = line.id
        }
        return true
    }
}

/// A run of consecutive log lines, drawn as one view.
public struct BuildLogChunk: Equatable, Identifiable, Sendable {
    static let size = 5

    public let id: Int
    public private(set) var lines: [ProvisionerJobLog]

    static func append(_ line: ProvisionerJobLog, to chunks: inout [BuildLogChunk]) {
        if let last = chunks.indices.last, chunks[last].lines.count < size {
            chunks[last].lines.append(line)
        } else {
            chunks.append(BuildLogChunk(id: chunks.count, lines: [line]))
        }
    }
}

/// A stage's name and `getStageDurationInSeconds`.
struct StagePart: Equatable {
    var name: String
    var durationSeconds: Int?
}

/// `groupLogsByStage` kept as lines arrive in id order: stages in order of
/// their first line, each timed from its first line to its last.
struct StageTally {
    private struct Stage {
        var name: String
        var first: Date
        var last: Date
        var count: Int
    }

    private var stages: [Stage] = []
    private var index: [String: Int] = [:]

    init() {}

    init(_ logs: [ProvisionerJobLog]) {
        for line in logs { add(line) }
    }

    mutating func add(_ line: ProvisionerJobLog) {
        let date = line.createdAt.date
        if let i = index[line.stage] {
            stages[i].last = date
            stages[i].count += 1
        } else {
            index[line.stage] = stages.count
            stages.append(Stage(name: line.stage, first: date, last: date, count: 1))
        }
    }

    var parts: [StagePart] {
        stages.map { stage in
            StagePart(
                name: stage.name,
                durationSeconds: stage.count >= 2 ? Int(stage.last.timeIntervalSince(stage.first).rounded(.towardZero)) : nil
            )
        }
    }
}

/// The last log ID, read by the reconnect request off the main actor.
final class LockedID: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64?

    func get() -> Int64? { lock.withLock { value } }
    func set(_ newValue: Int64?) { lock.withLock { value = newValue } }
}
