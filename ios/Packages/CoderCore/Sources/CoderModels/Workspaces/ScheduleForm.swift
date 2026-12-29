import Foundation

private let hourMillis: Int64 = 3_600_000
private let maxAutostopMillis: Int64 = 30 * 24 * hourMillis
private let dayNames = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]

public enum Weekday: String, CaseIterable, Codable, Hashable, Sendable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday
    public var cronNumber: Int {
        switch self {
        case .sunday: return 0
        case .monday: return 1
        case .tuesday: return 2
        case .wednesday: return 3
        case .thursday: return 4
        case .friday: return 5
        case .saturday: return 6
        }
    }
    public static let workweek: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
}

public struct ClockTime: Codable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }
}

public enum ScheduleProblem: Hashable, Sendable {
    case time, days, hours, tooManyHours
}

public struct AutostartForm: Hashable, Sendable {
    public var isOn = false
    public var days: Set<Weekday> = []
    public var time: ClockTime?
    public var timeZone = ""
    public init(isOn: Bool = false, days: Set<Weekday> = [], time: ClockTime? = nil, timeZone: String = "") {
        self.isOn = isOn
        self.days = days
        self.time = time
        self.timeZone = timeZone
    }
    public init(schedule: String?) {
        guard let schedule, !schedule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { self.init(); return }
        var zone = "UTC"
        var remainder: Substring = schedule[...]
        if schedule.hasPrefix("CRON_TZ=") {
            let rest = schedule.dropFirst(8)
            if let split = rest.firstIndex(where: \.isWhitespace), split > rest.startIndex {
                zone = String(rest[..<split])
                remainder = rest[split...]
            }
        }
        let fields = remainder.split(whereSeparator: \.isWhitespace).map { String($0) }
        let minute = fields.count > 0 ? Int(fields[0]) : nil
        let hour = fields.count > 1 ? Int(fields[1]) : nil
        let time: ClockTime?
        if let minute, let hour, (0...59).contains(minute), (0...23).contains(hour) {
            time = ClockTime(hour: hour, minute: minute)
        } else { time = nil }
        self.init(isOn: true, days: Self.cronDays(fields.count > 4 ? fields[4] : ""), time: time, timeZone: zone)
    }
    public var schedule: String {
        guard isOn, let time else { return "" }
        return String(format: "CRON_TZ=%@ %02d %02d * * %@", timeZone, time.minute, time.hour, Self.dayField(days))
    }
    static func dayField(_ days: Set<Weekday>) -> String {
        let cronDays = days.map(\.cronNumber).sorted()
        if cronDays == Array(0...6) { return "*" }
        if cronDays == Array(1...5) { return "1-5" }
        return cronDays.map(String.init).joined(separator: ",")
    }
    public static func suggested(days allowed: Set<Weekday>, timeZone: String) -> AutostartForm {
        AutostartForm(isOn: true, days: Weekday.workweek.intersection(allowed), time: ClockTime(hour: 9, minute: 30), timeZone: timeZone)
    }
    public var problem: ScheduleProblem? {
        if !isOn { return nil }
        if time == nil { return .time }
        if days.isEmpty { return .days }
        return nil
    }
    static func cronDays(_ field: String) -> Set<Weekday> {
        var result: Set<Weekday> = []
        let ordered = Weekday.allCases.sorted { $0.cronNumber < $1.cronNumber }
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard let range = pieces.first, let step = Int(pieces.count > 1 ? String(pieces[1]) : "1"), step >= 1 else { return [] }
            var ends: [Int] = []
            if range == "*" || range == "?" {
                ends = [0, 6]
            } else {
                for bound in range.split(separator: "-", omittingEmptySubsequences: false) {
                    guard let day = cronDay(bound) else { return [] }
                    ends.append(day)
                }
            }
            guard let first = ends.first, let end = ends.last else { return [] }
            let last = ends.count == 1 && pieces.count > 1 ? 6 : end
            guard first <= last else { return [] }
            for day in stride(from: first, through: last, by: step) { result.insert(ordered[day]) }
        }
        return result
    }

    private static func cronDay(_ text: Substring) -> Int? {
        if let number = Int(text), (0...6).contains(number) { return number }
        return dayNames.firstIndex(of: text.uppercased())
    }
}

public struct AutostopForm: Hashable, Sendable {
    public var isOn = false
    public var hours = ""
    public init(isOn: Bool = false, hours: String = "") {
        self.isOn = isOn
        self.hours = hours
    }
    public init(ttl: Int64?) {
        guard let ttl, ttl > 0 else { self.init(); return }
        var value = Decimal(ttl) / Decimal(hourMillis)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .plain)
        var text = rounded.description
        while text.contains(".") && text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        self.init(isOn: true, hours: text)
    }
    public var ttl: Int64? {
        guard isOn else { return nil }
        let text = hours.replacingOccurrences(of: ",", with: ".")
        guard text.wholeMatch(of: /^\d+(\.\d*)?$|^\.\d+$/) != nil,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var result = value * Decimal(hourMillis)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &result, 0, .plain)
        if rounded > Decimal(Int64.max) { return Int64.max }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public var problem: ScheduleProblem? {
        guard isOn else { return nil }
        guard let ttl else { return .hours }
        if ttl < 60_000 { return .hours }
        if ttl > maxAutostopMillis { return .tooManyHours }
        return nil
    }
}
