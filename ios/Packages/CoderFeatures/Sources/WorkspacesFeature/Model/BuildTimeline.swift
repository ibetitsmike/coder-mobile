import CoderModels
import Foundation

/// A start and end, as the web's `TimeRange` (`WorkspaceTimings/utils.ts:3-6`).
public struct TimeRange: Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// `mergeTimeRanges` (`utils.ts:12-36`): the latest end and the earliest
    /// real start. A zero start (year 1) is skipped, so a range with only
    /// zero starts is an instant at its end. Nil for no ranges.
    public static func merge(_ ranges: [TimeRange]) -> TimeRange? {
        guard let end = ranges.map(\.end).max() else { return nil }
        let start = ranges.map(\.start).filter { !isZero($0) }.min() ?? end
        return TimeRange(start: start, end: end)
    }

    /// Go's zero `time.Time`, `0001-01-01T00:00:00Z`: the web skips any start
    /// in year 1 or before.
    static func isZero(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isNaN || date < startOfYearTwo
    }

    private static let startOfYearTwo = Date(timeIntervalSince1970: -62_104_060_800)

    /// Where `self` sits in `total` as fractions of its width, both kept in
    /// `0...1` so an open stage or an empty total never draws outside the
    /// track or with a negative or NaN width.
    public func bar(in total: TimeRange) -> (offset: Double, width: Double) {
        let span = total.duration
        guard span > 0, span.isFinite else { return (0, 0) }
        let offset = Self.clamp(start.timeIntervalSince(total.start) / span, 0, 1)
        let width = Self.clamp(duration / span, 0, 1 - offset)
        return (offset, width)
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        value.isNaN ? low : min(max(value, low), high)
    }
}

/// `formatTime` (`utils.ts:86-122`): milliseconds in the largest unit under
/// which they fit, with the web's fraction digits per unit.
public func formatTimingDuration(_ milliseconds: Double, locale: Locale = .current) -> String {
    let second = 1000.0, minute = 60 * second, hour = 60 * minute, day = 24 * hour, week = 7 * day, year = 365 * day
    let magnitude = abs(milliseconds)
    let (value, unit, fraction): (Double, String, Int) = switch magnitude {
    case ..<second: (milliseconds, "ms", 2)
    case ..<minute: (milliseconds / second, "s", 2)
    case ..<hour: (milliseconds / minute, "m", 1)
    case ..<day: (milliseconds / hour, "h", 0)
    case ..<week: (milliseconds / day, "d", 0)
    case ..<year: (milliseconds / week, "w", 0)
    default: (milliseconds / year, "y", 0)
    }
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = fraction
    // Intl.NumberFormat rounds half away from zero; NumberFormatter's default is half even.
    formatter.roundingMode = .halfUp
    return (formatter.string(from: NSNumber(value: value)) ?? String(value)) + unit
}

/// The build timeline of `WorkspaceTimings.tsx`: the provisioning stages,
/// then connect and startup scripts per agent, each the union of its
/// timings, with the resources or scripts a stage drills into.
public struct BuildTimeline: Hashable, Sendable {
    public enum Section: Hashable, Sendable {
        case provisioning
        case agent(id: String, name: String)

        /// `provisioning` or `agent (<name>)` (`WorkspaceTimings.tsx:85-92`).
        public var label: String {
            switch self {
            case .provisioning: L10n.string("timeline.section.provisioning")
            case .agent(_, let name): L10n.format("timeline.section.agent", name)
            }
        }
    }

    /// One row of `StagesChart`.
    public struct Stage: Hashable, Sendable, Identifiable {
        public var name: TimingStage
        public var section: Section
        /// The union of the stage's timings; nil when it has none.
        public var range: TimeRange?
        /// Timings worth listing in the drill-down (`WorkspaceTimings.tsx:156-171`).
        public var visibleResources: Int
        /// A startup script exited with a failure.
        public var failed: Bool

        public var id: String {
            switch section {
            case .provisioning: "provisioning:\(name.rawValue)"
            case .agent(let id, _): "agent:\(id):\(name.rawValue)"
            }
        }

        /// `StageLabel`: the web's lowercase label (`StagesChart.tsx:200-265`).
        public var label: String {
            switch name {
            case .initialize: L10n.string("timeline.stage.init")
            case .plan: L10n.string("timeline.stage.plan")
            case .apply: L10n.string("timeline.stage.apply")
            case .graph: L10n.string("timeline.stage.graph")
            case .connect: L10n.string("timeline.stage.connect")
            case .start: L10n.string("timeline.stage.start")
            default: name.rawValue
            }
        }

        /// The stage tooltip's heading and description.
        public var help: (heading: String, description: String) {
            let key = switch name {
            case .initialize: "init"
            case .plan: "plan"
            case .apply: "apply"
            case .graph: "graph"
            case .connect: "connect"
            case .start: "start"
            default: ""
            }
            guard !key.isEmpty else { return (label, "") }
            return (L10n.string("timeline.stage.\(key).heading"), L10n.string("timeline.stage.\(key).description"))
        }

        /// A bar opens the stage's resources or scripts only with more than
        /// one to show, and only provisioning and startup scripts have a
        /// detail view (`StagesChart.tsx:167-188`, `WorkspaceTimings.tsx:189-229`).
        public var drillsDown: Bool {
            visibleResources > 1 && (section == .provisioning || name == .start)
        }

        /// The bar's duration; nil reads "Invalid" as the web's does when
        /// it is not positive (`StagesChart.tsx:163-197`).
        public var durationText: String? {
            guard let range, range.duration > 0 else { return nil }
            return formatTimingDuration(range.duration * 1000)
        }

        /// "init, 1.2s", and ", failed" when a script failed. A stage with
        /// no timings draws no bar, so it reads its label alone.
        public var accessibilityLabel: String {
            var parts = [label]
            if range != nil { parts.append(durationText ?? L10n.string("timeline.invalid")) }
            if failed { parts.append(L10n.string("timeline.failed")) }
            return parts.joined(separator: ", ")
        }
    }

    /// The color a drill-down bar takes, from the web's chart legends.
    public enum Tone: Hashable, Sendable {
        case neutral, success, failure, warning, inactive, notice, active
    }

    /// One `ResourcesChart` row.
    public struct ResourceRow: Hashable, Sendable, Identifiable {
        public var id: Int
        public var name: String
        public var source: String
        public var action: String
        public var range: TimeRange
        public var isStageBoundary: Bool

        /// The stage boundary reads "total stage duration" (`ResourcesChart.tsx:88-90`).
        public var label: String { isStageBoundary ? L10n.string("timeline.totalStageDuration") : name }
        public var durationText: String { formatTimingDuration(range.duration * 1000) }

        /// `legendsByAction` (`ResourcesChart.tsx:147-170`).
        public var tone: Tone {
            switch action {
            case "create": .success
            case "delete": .warning
            case "read": .active
            default: .neutral
            }
        }
    }

    /// One `ScriptsChart` row.
    public struct ScriptRow: Hashable, Sendable, Identifiable {
        public var id: Int
        public var name: String
        public var status: WorkspaceAgentScriptStatus
        public var exitCode: Int
        public var range: TimeRange

        public var durationText: String { formatTimingDuration(range.duration * 1000) }

        /// `legendsByStatus` (`ScriptsChart.tsx:142-168`).
        public var statusLabel: String {
            switch status {
            case .ok: L10n.string("timeline.script.ok")
            case .exitFailure: L10n.string("timeline.script.exitFailure")
            case .timedOut: L10n.string("timeline.script.timedOut")
            case .pipesLeftOpen: L10n.string("timeline.script.pipesLeftOpen")
            case .skipped: L10n.string("timeline.script.skipped")
            case .canceled: L10n.string("timeline.script.canceled")
            case .unknown(let value): value
            }
        }

        public var tone: Tone {
            switch status {
            case .ok: .success
            case .exitFailure: .failure
            case .timedOut, .pipesLeftOpen: .warning
            case .skipped: .inactive
            case .canceled: .notice
            case .unknown: .neutral
            }
        }

        /// `tooltipContent` (`ScriptsChart.tsx:119-138`): the runner reports
        /// 255 without an exit code, so these statuses do not show it.
        public var detail: String {
            switch status {
            case .timedOut: L10n.string("timeline.script.timedOut.detail")
            case .pipesLeftOpen: L10n.string("timeline.script.pipesLeftOpen.detail")
            case .skipped: L10n.string("timeline.script.skipped.detail")
            case .canceled: L10n.string("timeline.script.canceled.detail")
            default: L10n.format("timeline.script.exitCode", String(exitCode))
            }
        }
    }

    public var stages: [Stage]
    /// The header's total: every timing at once (`WorkspaceTimings.tsx:94-99`).
    public var total: TimeRange?
    /// The bars' scale: the union of the stage ranges (`StagesChart.tsx:79-81`).
    public var chartRange: TimeRange?
    /// Provisioner and connection timings arrive separately; until both
    /// have one the timeline cannot open (`WorkspaceTimings.tsx:60-68`).
    public var isLoading: Bool

    /// How many timings of each kind the answer had, whatever started the
    /// script. They say whether it is complete.
    var connectionCount: Int
    var scriptCount: Int

    private var provisionerTimings: [ProvisionerTiming]
    private var scriptTimings: [AgentScriptTiming]

    public init(_ timings: WorkspaceBuildTimings) {
        provisionerTimings = timings.provisionerTimings
        isLoading = timings.provisionerTimings.isEmpty || timings.agentConnectionTimings.isEmpty
        connectionCount = timings.agentConnectionTimings.count
        scriptCount = timings.agentScriptTimings.count
        // Scripts that run at stop or on a schedule are not part of the build
        // (DECISIONS P75). The server can return one script more than once
        // (coder/coder#15413): keep the latest run of each, in start order.
        var seen = Set<String>()
        scriptTimings = timings.agentScriptTimings
            .filter { $0.stage == .start }
            .sorted { $0.startedAt > $1.startedAt }
            .filter { seen.insert("\($0.workspaceAgentID):\($0.displayName)").inserted }
            .sorted { $0.startedAt < $1.startedAt }

        var agents: [AgentConnectionTiming] = []
        var agentIDs = Set<String>()
        for timing in timings.agentConnectionTimings where agentIDs.insert(timing.workspaceAgentID).inserted {
            agents.append(timing)
        }

        let provisioner = timings.provisionerTimings
        let scripts = scriptTimings
        let connections = timings.agentConnectionTimings
        var stages: [Stage] = [TimingStage.initialize, .plan, .apply, .graph].map { name in
            let stageTimings = provisioner.filter { $0.stage == name }
            return Stage(
                name: name,
                section: .provisioning,
                range: TimeRange.merge(stageTimings.map(Self.range)),
                visibleResources: stageTimings.filter { !Self.isCoderResource($0.resource) && !Self.isStageBoundary($0.resource) }.count,
                failed: false
            )
        }
        for agent in agents {
            let section = Section.agent(id: agent.workspaceAgentID, name: agent.workspaceAgentName)
            for name in [TimingStage.connect, .start] {
                let connect = connections.filter { $0.stage == name && $0.workspaceAgentID == agent.workspaceAgentID }
                let script = scripts.filter { $0.stage == name && $0.workspaceAgentID == agent.workspaceAgentID }
                stages.append(Stage(
                    name: name,
                    section: section,
                    range: TimeRange.merge(connect.map(Self.range) + script.map(Self.range)),
                    visibleResources: connect.count + script.count,
                    failed: script.contains { $0.status == .exitFailure }
                ))
            }
        }
        self.stages = stages
        chartRange = TimeRange.merge(stages.compactMap(\.range))
        total = TimeRange.merge(provisioner.map(Self.range) + connections.map(Self.range) + scripts.map(Self.range))
    }

    /// The header's duration.
    public var totalText: String? {
        total.map { formatTimingDuration($0.duration * 1000) }
    }

    /// The stages grouped by section, in order.
    public var sections: [(section: Section, stages: [Stage])] {
        var result: [(section: Section, stages: [Stage])] = []
        for stage in stages {
            if let last = result.indices.last, result[last].section == stage.section {
                result[last].stages.append(stage)
            } else {
                result.append((stage.section, [stage]))
            }
        }
        return result
    }

    /// The provisioning stage's resources, internal Coder resources hidden
    /// but its boundary kept, against the union of all its timings
    /// (`ResourcesChart.tsx:52-62`).
    public func resources(_ stage: Stage) -> (range: TimeRange?, rows: [ResourceRow]) {
        guard stage.section == .provisioning else { return (nil, []) }
        let timings = provisionerTimings.filter { $0.stage == stage.name }
        let rows = timings.enumerated().compactMap { index, timing -> ResourceRow? in
            let boundary = Self.isStageBoundary(timing.resource)
            guard !Self.isCoderResource(timing.resource) || boundary else { return nil }
            return ResourceRow(
                id: index, name: timing.resource, source: timing.source, action: timing.action,
                range: Self.range(timing), isStageBoundary: boundary
            )
        }
        return (TimeRange.merge(timings.map(Self.range)), rows)
    }

    /// The agent's startup scripts (`WorkspaceTimings.tsx:207-226`).
    public func scripts(_ stage: Stage) -> (range: TimeRange?, rows: [ScriptRow]) {
        guard case .agent(let agentID, _) = stage.section, stage.name == .start else { return (nil, []) }
        let rows = scriptTimings.filter { $0.workspaceAgentID == agentID }.enumerated().map { index, timing in
            ScriptRow(id: index, name: timing.displayName, status: timing.status, exitCode: timing.exitCode, range: Self.range(timing))
        }
        return (TimeRange.merge(rows.map(\.range)), rows)
    }

    /// `isStageBoundary` (`ResourcesChart.tsx:126-128`).
    static func isStageBoundary(_ resource: String) -> Bool {
        resource.hasPrefix("coder_stage_")
    }

    /// `isCoderResource` (`ResourcesChart.tsx:130-136`).
    static func isCoderResource(_ resource: String) -> Bool {
        resource.hasPrefix("data.coder") || resource.hasPrefix("module.coder") || resource.hasPrefix("coder_")
    }

    private static func range(_ timing: ProvisionerTiming) -> TimeRange {
        TimeRange(start: timing.startedAt.date, end: timing.endedAt.date)
    }

    private static func range(_ timing: AgentConnectionTiming) -> TimeRange {
        TimeRange(start: timing.startedAt.date, end: timing.endedAt.date)
    }

    private static func range(_ timing: AgentScriptTiming) -> TimeRange {
        TimeRange(start: timing.startedAt.date, end: timing.endedAt.date)
    }
}
