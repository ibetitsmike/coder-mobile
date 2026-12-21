import Foundation

/// A string enum from the wire that tolerates values this build does not know.
///
/// The server adds statuses, tool names, part types and event types over time.
/// Conforming types list their known cases in `knownCases` and add a
/// `case unknown(String)` that `init(rawValue:)` falls back to, so an old app
/// never fails to decode a payload because of a new value.
public protocol WireEnum: RawRepresentable, Codable, Hashable, Sendable where RawValue == String {
    static var knownCases: [Self] { get }
    static func unknown(_ rawValue: String) -> Self
}

extension WireEnum {
    public init(rawValue: String) {
        self = Self.wireValue(rawValue)
    }

    /// The known case with this raw value, else `.unknown(rawValue)`.
    public static func wireValue(_ rawValue: String) -> Self {
        knownCases.first { $0.rawValue == rawValue } ?? unknown(rawValue)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = Self.wireValue(try container.decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
