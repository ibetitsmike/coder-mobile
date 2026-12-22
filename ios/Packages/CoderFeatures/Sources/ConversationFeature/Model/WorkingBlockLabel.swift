import Foundation

struct ReceiptHeader: Equatable {
    var title: String
    var steps: String?
}

extension WorkingBlock {
    func receiptHeader(now: Date, spoken: Bool = false) -> ReceiptHeader {
        var steps: String?
        if stepCount > 0 {
            let count = L10n.format(stepCount == 1 ? "workingBlock.step" : "workingBlock.steps", stepCount)
            steps = isPartial ? L10n.format("workingBlock.orMore", count) : count
        }
        if let start = startedAt, let end = isLive ? now : endedAt,
           let duration = receiptDuration(end.timeIntervalSince(start), spoken: spoken, live: isLive) {
            let span = isPartial ? L10n.format("workingBlock.atLeast", duration) : duration
            return ReceiptHeader(title: L10n.format(isLive ? "workingBlock.workingFor" : "workingBlock.workedFor", span), steps: steps)
        }
        if isLive { return ReceiptHeader(title: L10n.string("workingBlock.working"), steps: steps) }
        return ReceiptHeader(title: steps.map { L10n.format("workingBlock.completedSteps", $0) } ?? L10n.string("workingBlock.completed"))
    }
}

func receiptDuration(_ seconds: TimeInterval?, spoken: Bool = false, live: Bool = false) -> String? {
    guard let seconds, seconds >= 1, let total = Int(exactly: seconds.rounded()) else { return nil }
    if !spoken {
        if total < 60 { return "\(total)s" }
        if total < 3600 { return String(format: "%lldm %02llds", total / 60, total % 60) }
        return String(format: "%lldh %02lldm", total / 3600, (total % 3600) / 60)
    }
    var units: [String] = []
    func append(_ value: Int, _ unit: String) {
        guard value > 0 else { return }
        units.append(L10n.format("receipt.\(unit).\(value == 1 ? "one" : "many")", value))
    }
    append(total / 3600, "hour")
    append(total / 60 % 60, "minute")
    if total < 3600 && (!live || total < 60) { append(total % 60, "second") }
    return units.joined(separator: " ")
}
