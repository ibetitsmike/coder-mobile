import Foundation

public enum AutomationSchedule: Hashable, Sendable {
    case days(Set<Weekday>, ClockTime)
    case everyMinutes(Int)
    case everyHour(minute: Int)
    case monthDay(Int, ClockTime)

    public init?(cron: String) {
        let fields = cron.split(whereSeparator: \.isWhitespace).map { String($0) }
        guard fields.count == 5 else { return nil }

        let minuteField = fields[0]
        let hourField = fields[1]
        let dayField = fields[2]
        let monthField = fields[3]
        let dayOfWeekField = fields[4]
        let every = hourField == "*" && dayField == "*" && monthField == "*" && dayOfWeekField == "*"

        if minuteField.hasPrefix("*/") {
            let step = String(minuteField.dropFirst(2))
            guard every, let interval = number(step, in: 1...60), 60 % interval == 0 else { return nil }
            self = .everyMinutes(interval)
            return
        }

        guard let minute = number(minuteField, in: 0...59) else { return nil }
        if every {
            self = .everyHour(minute: minute)
            return
        }

        guard let hour = number(hourField, in: 0...23) else { return nil }
        let time = ClockTime(hour: hour, minute: minute)

        if dayField == "*", monthField == "*" {
            let days = AutostartForm.cronDays(dayOfWeekField)
            guard !days.isEmpty else { return nil }
            self = .days(days, time)
            return
        }

        guard monthField == "*", dayOfWeekField == "*",
              let day = number(dayField, in: 1...31) else { return nil }
        self = .monthDay(day, time)
    }
}

private func number(_ text: String, in range: ClosedRange<Int>) -> Int? {
    guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
          let value = Int(text), range.contains(value) else { return nil }
    return value
}
