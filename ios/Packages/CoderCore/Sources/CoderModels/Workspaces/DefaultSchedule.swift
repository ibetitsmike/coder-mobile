import Foundation

public struct DefaultSchedule: Hashable, Sendable {
    public var autostart: AutostartForm
    public var autostop: AutostopForm
    public var appliesToExisting: Bool
    public var excludedWorkspaceIDs: [String]

    public init(autostart: AutostartForm, autostop: AutostopForm, appliesToExisting: Bool, excludedWorkspaceIDs: [String]) {
        self.autostart = autostart
        self.autostop = autostop
        self.appliesToExisting = appliesToExisting
        self.excludedWorkspaceIDs = excludedWorkspaceIDs
    }
}

public struct SavedDefaultSchedule: Hashable, Sendable {
    public let body: [String: JSONValue]
    public let form: DefaultSchedule

    /// A save sends the whole body back, so one that was cut is unreadable.
    public init(body: [String: JSONValue], timeZone: String) throws {
        guard body.values.allSatisfy(\.isComplete) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "The schedule is nested too deeply."))
        }
        self.body = body
        let schedule = body["autostart_schedule"]?.stringValue ?? ""
        let parsedStart = AutostartForm(schedule: schedule)
        let ttl = body["ttl_ms"]?.doubleValue.flatMap { Int64(exactly: $0) }
        let parsedStop = AutostopForm(ttl: ttl)
        let appliesToExisting: Bool
        if case .bool(let value)? = body["apply_to_existing_workspaces"] {
            appliesToExisting = value
        } else {
            appliesToExisting = false
        }
        form = DefaultSchedule(
            autostart: parsedStart.isOn ? parsedStart : AutostartForm(isOn: false, days: Weekday.workweek, time: ClockTime(hour: 9, minute: 0), timeZone: timeZone),
            autostop: parsedStop.isOn ? parsedStop : AutostopForm(isOn: false, hours: "8"),
            appliesToExisting: appliesToExisting,
            excludedWorkspaceIDs: (body["excluded_workspace_ids"]?.arrayValue ?? []).compactMap { $0.stringValue }
        )
    }

    public func request(for next: DefaultSchedule) -> [String: JSONValue] {
        var result = body
        if next.autostart == form.autostart {
            result["autostart_schedule"] = .string(body["autostart_schedule"]?.stringValue ?? "")
        } else {
            result["autostart_schedule"] = .string(next.autostart.schedule)
        }
        let ttl: Int64?
        if next.autostop == form.autostop {
            ttl = body["ttl_ms"]?.doubleValue.flatMap { Int64(exactly: $0) }
        } else {
            ttl = next.autostop.ttl
        }
        if let ttl, ttl > 0 {
            result["ttl_ms"] = .number(Double(ttl))
        } else {
            result.removeValue(forKey: "ttl_ms")
        }
        if next.appliesToExisting {
            result["apply_to_existing_workspaces"] = .bool(true)
        } else {
            result.removeValue(forKey: "apply_to_existing_workspaces")
        }
        if next.excludedWorkspaceIDs.isEmpty {
            result.removeValue(forKey: "excluded_workspace_ids")
        } else {
            result["excluded_workspace_ids"] = .array(next.excludedWorkspaceIDs.map { .string($0) })
        }
        return result
    }
}

extension AutostopForm {
    public static func stopAfterOptions(current: String) -> [String] {
        let base = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "12", "16", "24"]
        let options = base.contains(current) ? base : base + [current]
        let locale = Locale(identifier: "en_US_POSIX")
        return options.sorted { Decimal(string: $0, locale: locale)! < Decimal(string: $1, locale: locale)! }
    }
}

extension Weekday {
    public static func runs(_ days: Set<Weekday>) -> [[Weekday]] {
        var runs: [[Weekday]] = []
        var previous: Int?
        for (index, day) in allCases.enumerated() where days.contains(day) {
            if let previous, index == previous + 1 {
                runs[runs.count - 1].append(day)
            } else {
                runs.append([day])
            }
            previous = index
        }
        return runs.flatMap { run in
            run.count >= 3 ? [[run[0], run[run.count - 1]]] : run.map { [$0] }
        }
    }
}
