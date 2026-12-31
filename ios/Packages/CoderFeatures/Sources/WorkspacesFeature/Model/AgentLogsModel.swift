import CoderAPI
import CoderModels
import CoderRealtime
import DesignKit
import Foundation
import Observation

/// One agent's startup logs (#6, the web's `AgentRow` logs panel): streamed
/// from the start like `useAgentLogs.ts`, kept until the screen closes, and
/// shown by source tab and search.
@MainActor
@Observable
public final class AgentLogsModel: Identifiable, Hashable {
    public nonisolated let agentID: String
    public private(set) var entries: [AgentLogEntry] = []
    public private(set) var isLoading = true
    /// The stream ended without the screen closing it.
    public private(set) var failed = false
    /// The watch is open and has sent no line. A failed watch does not tell
    /// whether the agent has logs, so it shows only its notice.
    public var hasNoLogs: Bool { entries.isEmpty && !isLoading && !failed }
    /// Keeps the newest line in view; scrolling up turns it off.
    public var follows = true
    /// Nil until the reader picks a tab: then the default tab follows the logs.
    public var chosenTab: String?
    public var search = ""

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private let lastID = LockedValue<Int64?>(nil)

    public init(agentID: String, service: WorkspacesService) {
        self.agentID = agentID
        self.service = service
    }

    public nonisolated var id: String { agentID }

    public nonisolated static func == (lhs: AgentLogsModel, rhs: AgentLogsModel) -> Bool { lhs === rhs }

    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    isolated deinit {
        streamTask?.cancel()
    }

    public func start() {
        guard streamTask == nil else { return }
        failed = false
        isLoading = entries.isEmpty
        let lastID = lastID
        // The first connection reads from the start (`useAgentLogs.ts:36-38`);
        // a reconnect or a retry resumes after the last line.
        let events = service.watchAgentLogs(agentID) { lastID.value ?? 0 }
        streamTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .frame(let frame):
                    guard let logs = try? WireJSON.decoder.decode([WorkspaceAgentLog].self, from: frame.data) else { continue }
                    self.append(logs)
                case .open, .disconnected:
                    self.isLoading = false
                case .unauthorized, .closed:
                    break
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.streamTask = nil
            self.isLoading = false
            self.failed = true
        }
    }

    public func stop() {
        streamTask?.cancel()
        streamTask = nil
    }

    public func retry() {
        stop()
        start()
    }

    func append(_ incoming: [WorkspaceAgentLog]) {
        guard !incoming.isEmpty else { return }
        let fresh = incoming.map(AgentLogEntry.init)
        if let last = entries.last, fresh.allSatisfy({ Self.precedes(last.log, $0.log) }), Self.isSorted(fresh) {
            entries.append(contentsOf: fresh)
        } else {
            var known = Set(entries.map(\.id))
            let unseen = fresh.filter { known.insert($0.id).inserted }
            guard !unseen.isEmpty else { return }
            entries = (entries + unseen).sorted { Self.precedes($0.log, $1.log) }
        }
        lastID.value = entries.map(\.id).max()
        if isLoading { isLoading = false }
    }

    /// `useAgentLogs.ts` orders by `created_at`; the id breaks ties.
    private static func precedes(_ a: WorkspaceAgentLog, _ b: WorkspaceAgentLog) -> Bool {
        (a.createdAt, a.id) < (b.createdAt, b.id)
    }

    private static func isSorted(_ entries: [AgentLogEntry]) -> Bool {
        zip(entries, entries.dropFirst()).allSatisfy { precedes($0.log, $1.log) }
    }

    // MARK: Display

    /// The tabs for the agent as it is now: "All logs", then each source
    /// that has output (`AgentRow.tsx:237-294`).
    public func tabs(_ agent: WorkspaceAgent) -> [AgentLogTab] {
        let withOutput = Set(entries.filter { !$0.log.output.isEmpty }.map(\.log.sourceID))
        let sources = agent.logSources
            .filter { withOutput.contains($0.id) }
            .map { source in
                AgentLogTab(
                    id: source.id,
                    title: source.displayName,
                    isFailed: Self.isScriptFailed(agent.scripts.first { $0.logSourceID == source.id }),
                    isStartupScript: source.displayName == AgentLogTab.startupScriptName
                )
            }
            .sorted { a, b in
                if a.isFailed != b.isFailed { return a.isFailed }
                if a.isStartupScript != b.isStartupScript { return a.isStartupScript }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        return [AgentLogTab.all] + sources
    }

    /// The reader's tab while it exists, else the first failed source with
    /// output, else "All logs" (`AgentRow.tsx:224-235`).
    public func selectedTab(_ agent: WorkspaceAgent) -> AgentLogTab {
        let tabs = tabs(agent)
        if let chosenTab, let tab = tabs.first(where: { $0.id == chosenTab }) { return tab }
        let failed = agent.logSources.first { source in
            tabs.contains { $0.id == source.id && $0.isFailed }
        }
        return tabs.first { $0.id == failed?.id } ?? .all
    }

    /// The selected tab's lines matching the search. In "All logs" a line
    /// whose source differs from the line above shows that source.
    public func lines(_ agent: WorkspaceAgent) -> [AgentLogLine] {
        let tab = selectedTab(agent)
        let query = search.trimmingCharacters(in: .whitespaces)
        let sources = Dictionary(agent.logSources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var lines: [AgentLogLine] = []
        for entry in entries where tab.id == AgentLogTab.all.id || entry.log.sourceID == tab.id {
            guard query.isEmpty || entry.plain.localizedCaseInsensitiveContains(query) else { continue }
            let startsRun = lines.last?.entry.log.sourceID != entry.log.sourceID
            let marker = tab.id == AgentLogTab.all.id && startsRun
                ? AgentLogSourceMarker(displayName: sources[entry.log.sourceID]?.displayName ?? AgentLogSourceMarker.fallbackName)
                : nil
            lines.append(AgentLogLine(entry: entry, marker: marker))
        }
        return lines
    }

    /// What Copy and Share hand over: the shown lines as plain text.
    public nonisolated static func text(_ lines: [AgentLogLine]) -> String {
        lines.map(\.entry.plain).joined(separator: "\n")
    }

    /// `DownloadSelectedAgentLogsButton`'s `{agent}-{suffix}.txt`.
    public nonisolated static func fileName(agentName: String, tab: AgentLogTab) -> String {
        guard tab.id != AgentLogTab.all.id else { return "\(agentName)-all-logs.txt" }
        let slug = tab.title.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(agentName)-\(slug.isEmpty ? tab.id : slug).txt"
    }

    /// `isScriptFailed` (`AgentRow.tsx:133-138`).
    nonisolated static func isScriptFailed(_ script: WorkspaceAgentScript?) -> Bool {
        guard let script else { return false }
        if let code = script.exitCode, code != 0 { return true }
        if let status = script.status, status != .ok { return true }
        return false
    }
}

/// The badge on an agent's "Startup logs" row.
public enum AgentLogsBadge: Equatable, Sendable {
    case none
    /// Scripts still running while the agent starts (`AgentRow.tsx:165-166`).
    case running(Int)
    /// The agent failed or timed out starting, or a script failed.
    case warning

    public init(_ agent: WorkspaceAgent) {
        if agent.lifecycleState == .startError || agent.lifecycleState == .startTimeout
            || agent.scripts.contains(where: AgentLogsModel.isScriptFailed) {
            self = .warning
            return
        }
        let running = agent.scripts.filter { $0.runOnStart && $0.status == nil }.count
        self = agent.lifecycleState == .starting && running > 0 ? .running(running) : .none
    }
}

public struct AgentLogTab: Identifiable, Equatable, Sendable {
    /// The display name coderd gives startup scripts' log source.
    static let startupScriptName = "Startup Script"
    public static let all = AgentLogTab(id: "all", title: L10n.string("agentLogs.all"), isFailed: false, isStartupScript: false)

    public let id: String
    public let title: String
    public let isFailed: Bool
    public let isStartupScript: Bool
}

/// A log line with its output as drawn: after its last carriage return,
/// which progress bars redraw from (`AgentLogLine.tsx:16-26`).
public struct AgentLogEntry: Identifiable, Equatable, Sendable {
    public let log: WorkspaceAgentLog
    public let output: String
    /// `output` without ANSI codes, for search, Copy and Share.
    public let plain: String

    public var id: Int64 { log.id }

    init(_ log: WorkspaceAgentLog) {
        self.log = log
        let output = log.output.split(separator: "\r", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        self.output = output
        plain = Ansi.spans(output).map(\.text).joined()
    }
}

public struct AgentLogLine: Identifiable, Equatable, Sendable {
    public let entry: AgentLogEntry
    public let marker: AgentLogSourceMarker?

    public var id: Int64 { entry.id }
}

/// The source drawn on the first line of its run in "All logs": the play
/// glyph for the startup script, else the web's colored dot
/// (`AgentLogs.tsx:383-399`).
public struct AgentLogSourceMarker: Equatable, Sendable {
    static let fallbackName = "Logs"

    public let displayName: String

    public var isStartupScript: Bool { displayName == AgentLogTab.startupScriptName }

    /// `determineScriptDisplayColor`'s index: JavaScript's 32-bit shift over
    /// the UTF-16 units, so a source keeps the web's color.
    public var colorIndex: Int {
        var hash: Int64 = 0
        for unit in displayName.utf16 {
            let shifted = Int64(Int32(truncatingIfNeeded: hash) << 5)
            hash = shifted + hash + Int64(unit)
        }
        return Int(abs(hash) % 10)
    }
}
