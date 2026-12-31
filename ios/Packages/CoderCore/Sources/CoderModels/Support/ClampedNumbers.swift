/// Rounds a server number for display, clamping it to the Int range.
extension Int {
    public init(clampingRounded value: Double) {
        if value.isNaN { self = 0 }
        else if let rounded = Int(exactly: value.rounded()) { self = rounded }
        else { self = value < 0 ? .min : .max }
    }
}
