import Foundation

/// `shortRelativeTime` (`site/src/utils/time.ts:133-163`): truncated whole
/// differences. Days and weeks are elapsed time, months and years are
/// calendar differences, as dayjs computes them.
public func shortRelativeTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
    let seconds = Int(now.timeIntervalSince(date).rounded(.towardZero))
    if seconds < 60 { return DK.string("time.short.now") }
    if seconds < 3_600 { return DK.format("time.short.minutes", seconds / 60) }
    if seconds < 86_400 { return DK.format("time.short.hours", seconds / 3_600) }
    if seconds < 7 * 86_400 { return DK.format("time.short.days", seconds / 86_400) }
    if seconds < 5 * 7 * 86_400 { return DK.format("time.short.weeks", seconds / (7 * 86_400)) }
    let months = calendar.dateComponents([.month], from: date, to: now).month ?? 0
    if months < 12 { return DK.format("time.short.months", months) }
    return DK.format("time.short.years", months / 12)
}

/// How long ago, for the rows of the lists: "59m", "5hr", days up to "30d", then the date.
public func rowAge(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
    let seconds = Int(now.timeIntervalSince(date))
    if seconds < 3_600 { return shortRelativeTime(date, now: now) }
    if seconds < 86_400 { return DK.format("time.row.hours", seconds / 3_600) }
    if seconds < 31 * 86_400 { return DK.format("time.short.days", seconds / 86_400) }
    var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    if calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year(.omitted) }
    return date.formatted(style)
}
