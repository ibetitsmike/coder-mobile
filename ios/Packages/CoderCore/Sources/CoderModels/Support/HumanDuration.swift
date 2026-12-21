import Foundation

/// `humanDurationShort` (`utils/time.ts:97-105`): humanize-duration with
/// hours, minutes and seconds, the two largest non-zero units, rounded,
/// e.g. "45s", "1m 5s", "2h 7m".
public func humanDurationShort(_ seconds: TimeInterval) -> String {
    var remaining = max(0, seconds)
    var counts = [3600.0, 60.0, 1.0].map { unit -> Double in
        guard unit > 1 else { return remaining }
        let count = (remaining / unit).rounded(.down)
        remaining -= count * unit
        return count
    }
    let firstOccupied = counts.firstIndex { $0 != 0 } ?? 0
    // humanize-duration rounds from the smallest unit up, folding a unit
    // into the next larger one when it fills it or falls past `largest`.
    for index in stride(from: counts.count - 1, through: 1, by: -1) {
        counts[index] = counts[index].rounded()
        if counts[index].truncatingRemainder(dividingBy: 60) == 0 || index - firstOccupied > 1 {
            counts[index - 1] += counts[index] / 60
            counts[index] = 0
        }
    }
    counts[0] = counts[0].rounded()
    let names = ["h", "m", "s"]
    let pieces = zip(counts, names).filter { $0.0 != 0 }.prefix(2).map { "\(Int($0.0))\($0.1)" }
    return pieces.isEmpty ? "0s" : pieces.joined(separator: " ")
}
