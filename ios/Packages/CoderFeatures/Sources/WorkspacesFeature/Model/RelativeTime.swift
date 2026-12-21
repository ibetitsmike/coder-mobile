import Foundation

/// dayjs `fromNow` and `duration.humanize` with the default `relativeTime`
/// thresholds, so relative times read like the web's (`site/src/utils/workspace.tsx:336-354`,
/// `site/src/utils/schedule.tsx`).
public enum RelativeTime {
    /// "3 hours ago" or "in 3 hours" (`dayjs(date).fromNow()`).
    public static func fromNow(_ date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        let phrase = humanize(seconds: abs(seconds))
        return seconds < 0 ? L10n.format("relative.past", phrase) : L10n.format("relative.future", phrase)
    }

    /// "3 hours" (`dayjs.duration(ms).humanize()`).
    public static func humanize(seconds: TimeInterval) -> String {
        let s = seconds.rounded()
        let minutes = (s / 60).rounded()
        let hours = (s / 3600).rounded()
        let days = (s / 86_400).rounded()
        let months = (s / 2_629_746).rounded()
        let years = (s / 31_556_952).rounded()
        if s < 45 { return L10n.string("relative.seconds") }
        if s < 90 { return L10n.string("relative.minute") }
        if minutes < 45 { return L10n.format("relative.minutes", Int(minutes)) }
        if minutes < 90 { return L10n.string("relative.hour") }
        if hours < 22 { return L10n.format("relative.hours", Int(hours)) }
        if hours < 36 { return L10n.string("relative.day") }
        if days < 26 { return L10n.format("relative.days", Int(days)) }
        if days < 45 { return L10n.string("relative.month") }
        if months < 11 { return L10n.format("relative.months", Int(months)) }
        if months < 18 { return L10n.string("relative.year") }
        return L10n.format("relative.years", Int(max(years, 2)))
    }
}
