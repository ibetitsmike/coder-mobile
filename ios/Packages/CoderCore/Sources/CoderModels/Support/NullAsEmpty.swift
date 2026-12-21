import Foundation

/// A collection the server may send as `null`. Go encodes a nil slice or map
/// as `null`, and some paths send the chat's `mcp_server_ids` and `labels`
/// that way though `db2sdk.Chat` normally fills them in; decoding `null` as
/// empty keeps those events instead of dropping them.
@propertyWrapper
public struct NullAsEmpty<Value: Codable & Hashable & Sendable & EmptyInitializable>: Codable, Hashable, Sendable {
    public var wrappedValue: Value

    public init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? Value() : try container.decode(Value.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

public protocol EmptyInitializable {
    init()
}

extension Array: EmptyInitializable {}
extension Dictionary: EmptyInitializable {}
