import CoderModels

extension WireEnum {
    /// True for a case this app knows, false for `unknown`.
    var isKnown: Bool { Self.knownCases.contains(self) }
}
