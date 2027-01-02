import CoderModels
import DesignKit
import Foundation

/// The English and localized texts for automation rows and details.
public struct AutomationTexts: Sendable {
    public var locale: Locale
    public var deviceTimeZone: TimeZone

    public init(locale: Locale = .current, deviceTimeZone: TimeZone = .current) {
        self.locale = locale
        self.deviceTimeZone = deviceTimeZone
    }

    public func schedule(_ automation: Automation) -> String {
        guard let cron = automation.cron,
              !cron.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return L10n.string("schedule.unavailable")
        }
        guard let parsed = AutomationSchedule(cron: cron) else { return cron }

        switch parsed {
        case .days(let days, let time):
            let dayText: String
            if days == Set(Weekday.allCases) {
                dayText = L10n.string("schedule.everyDay")
            } else if days == Weekday.workweek {
                dayText = L10n.string("schedule.weekdays")
            } else {
                var calendar = Calendar(identifier: .gregorian)
                calendar.locale = locale
                let symbols = calendar.shortStandaloneWeekdaySymbols
                dayText = Weekday.allCases.filter { days.contains($0) }
                    .map { symbols[$0.cronNumber] }.joined(separator: ", ")
            }
            return L10n.format("schedule.at", locale: locale, dayText, clockText(time))
        case .everyMinutes(let minutes) where minutes == 1:
            return L10n.string("schedule.everyMinute")
        case .everyMinutes(let minutes):
            return L10n.format("schedule.everyMinutes", locale: locale, Int64(minutes))
        case .everyHour(let minute) where minute == 0:
            return L10n.string("schedule.everyHour")
        case .everyHour(let minute):
            let value = String(format: "%02d", minute)
            return L10n.format("schedule.everyHourAt", locale: locale, value)
        case .monthDay(let day, let time):
            return L10n.format("schedule.monthDay", locale: locale, Int64(day), clockText(time))
        }
    }

    /// `hidesOwnZone` leaves out the time zone of this device.
    public func scheduleLine(_ automation: Automation, hidesOwnZone: Bool = false) -> String {
        switch automation.kind {
        case .schedule:
            let text = schedule(automation)
            guard let zone = automation.timeZone,
                  !zone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !(hidesOwnZone && zone == deviceTimeZone.identifier) else { return text }
            return L10n.format("schedule.withZone", locale: locale, text, zone)
        case .event:
            guard let name = automation.eventName,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return L10n.string("kind.event")
            }
            return name
        case .unknown:
            return L10n.string("kind.unknown")
        }
    }

    public func date(_ at: Timestamp, of automation: Automation, now: Date, weekday: Bool = false) -> String {
        let zone: TimeZone?
        if automation.kind == .event {
            zone = deviceTimeZone
        } else if let identifier = automation.timeZone,
                  !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            zone = TimeZone(identifier: identifier)
        } else {
            zone = deviceTimeZone
        }
        guard let zone else { return L10n.string("date.unavailable") }

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = zone
        var dayStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: zone)
        if calendar.component(.year, from: at.date) == calendar.component(.year, from: now) {
            dayStyle = dayStyle.year(.omitted)
        }
        if weekday { dayStyle = dayStyle.weekday(.wide) }
        let day = at.date.formatted(dayStyle)
        let time = at.date.formatted(Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, timeZone: zone
        ))
        return day + ", " + time
    }

    public func detail(_ automation: Automation, now: Date) -> String? {
        guard let detail = automation.detail else { return nil }
        switch detail {
        case .nextRun(let at):
            return L10n.format("detail.next", locale: locale, date(at, of: automation, now: now))
        case .firstRun(let at):
            return L10n.format("detail.first", locale: locale, date(at, of: automation, now: now))
        case .noUpcomingRun:
            return L10n.string("detail.none")
        case .paused:
            return L10n.string("detail.paused")
        case .ended:
            return L10n.string("detail.ended")
        }
    }

    public func outcome(_ run: AutomationRun?) -> String {
        guard let run else { return L10n.string("run.none") }
        switch run.outcome {
        case .accepted:
            return L10n.string("run.accepted")
        case .skipped:
            return L10n.string("run.skipped")
        case .refused:
            return L10n.string("run.failed")
        case .unknown(let value):
            return value.replacingOccurrences(of: "_", with: " ")
        }
    }

    public func run(_ run: AutomationRun?, of automation: Automation, now: Date) -> String {
        let text = outcome(run)
        guard let at = run?.at else { return text }
        return L10n.format("run.at", locale: locale, text, date(at, of: automation, now: now))
    }

    /// "Accepted · 6d".
    public func shortRun(_ run: AutomationRun?, now: Date) -> String {
        let text = outcome(run)
        guard let at = run?.at else { return text }
        return L10n.format("run.at", locale: locale, text, rowAge(at.date, now: now, locale: locale))
    }

    public func reason(_ run: AutomationRun?) -> String? {
        guard let reason = run?.reason, !reason.isEmpty else { return nil }
        let key = "reason." + reason
        let text = L10n.string(key)
        return text == key ? reason.replacingOccurrences(of: "_", with: " ") : text
    }

    private func clockText(_ value: ClockTime) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(value.hour * 3600 + value.minute * 60))
        return date.formatted(Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, timeZone: TimeZone(secondsFromGMT: 0)!
        ))
    }
}
