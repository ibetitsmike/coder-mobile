import Foundation

/// When each finished turn ended (`getTurnPillsByRow`, coder/coder#32972).
struct TurnTimes: Hashable, Sendable {
    /// Keyed by the row that shows the turn's pills.
    var byRow: [String: Date] = [:]
    /// Keyed by the user row that started the turn.
    var byPrompt: [String: Date] = [:]
    /// The newest finished turn's pill row, the only one that always shows its time.
    var newestRow: String?

    /// The time to show under a row.
    func shown(under rowID: String) -> Date? { rowID == newestRow ? byRow[rowID] : nil }
}

/// `formatTurnTimestamp` (`MessageActions.tsx`): the time for today, the
/// weekday for the past six days, then the date, with the year when it
/// differs. The device's region and 24-hour setting apply, where the web is
/// always en-US.
func turnTimeLabel(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
    var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    let daysAgo = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if daysAgo <= 0 {
        style = style.hour().minute()
    } else if daysAgo < 7 {
        style = style.weekday(.abbreviated)
    } else {
        style = style.month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
    }
    return date.formatted(style)
}

/// The full date and time, the web's tooltip.
func turnTimeDetail(_ date: Date) -> String {
    date.formatted(date: .complete, time: .shortened)
}
