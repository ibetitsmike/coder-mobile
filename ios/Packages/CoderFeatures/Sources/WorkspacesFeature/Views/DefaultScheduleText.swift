import CoderModels
import Foundation

@MainActor
enum DefaultScheduleText {
    static func days(_ days: Set<Weekday>, short: Bool, locale: Locale = .current) -> String {
        if days.count == Weekday.allCases.count { return L10n.string("schedule.default.everyDay") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let symbols = short ? calendar.shortStandaloneWeekdaySymbols : calendar.standaloneWeekdaySymbols
        let names = Weekday.runs(days).map { run -> String in
            let first = symbols[run[0].cronNumber]
            if run.count == 1 { return first }
            return String(format: L10n.string("schedule.default.dayRange"), locale: locale,
                          arguments: [first, symbols[run[1].cronNumber]])
        }
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: names)!
    }

    static func summary(_ form: DefaultSchedule, locale: Locale = .current) -> String {
        let time = start(form.autostart, locale: locale)
        let days = days(form.autostart.days, short: false, locale: locale)
        let stop = form.autostop.ttl.map { WorkspaceScheduleSheet.duration($0) }
        if let time, let stop {
            return String(format: L10n.string("schedule.default.startStop"), locale: locale, arguments: [time, days, stop])
        }
        if let time {
            return String(format: L10n.string("schedule.default.start"), locale: locale, arguments: [time, days])
        }
        if let stop {
            return String(format: L10n.string("schedule.default.stop"), locale: locale, arguments: [stop])
        }
        return L10n.string("schedule.default.none")
    }

    static func rowLabel(_ workspace: Workspace, locale: Locale = .current) -> String {
        let autostart = AutostartForm(schedule: workspace.autostartSchedule)
        let time = start(autostart, locale: locale)
        let days = days(autostart.days, short: true, locale: locale)
        let stop = AutostopForm(ttl: workspace.ttlMs).ttl.map { WorkspaceScheduleSheet.duration($0) }
        if let time, let stop {
            return String(format: L10n.string("schedule.default.row.startStop"), locale: locale, arguments: [time, days, stop])
        }
        if let time {
            return String(format: L10n.string("schedule.default.row.start"), locale: locale, arguments: [time, days])
        }
        if let stop {
            return String(format: L10n.string("schedule.default.row.stop"), locale: locale, arguments: [stop])
        }
        return L10n.string("schedule.default.row.none")
    }

    private static func start(_ form: AutostartForm, locale: Locale = .current) -> String? {
        if !form.isOn { return nil }
        if let time = form.time {
            return WorkspaceScheduleSheet.date(from: time).formatted(
                Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: TimeZone(secondsFromGMT: 0)!)
            )
        }
        return L10n.string("schedule.default.severalTimes")
    }
}
