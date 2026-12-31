/// `ServerSentEvent` (`codersdk/serversentevents.go`) as the watch sockets
/// send it. Only a "data" event has a payload of this type.
public struct ServerSentEvent<Payload: Decodable & Sendable>: Decodable, Sendable {
    public var data: Payload?

    enum CodingKeys: CodingKey { case type, data }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        data = type == "data" ? try container.decodeIfPresent(Payload.self, forKey: .data) : nil
    }
}
