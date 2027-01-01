import CoderModels
import Foundation
import Testing

@Suite("Nested JSON values")
struct JSONValueDepthTests {
    private static func nested(_ levels: Int, _ open: String, _ close: String) -> Data {
        Data((String(repeating: open, count: levels) + "1" + String(repeating: close, count: levels)).utf8)
    }

    /// Runs as a background task does.
    private func inBackground<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: body()) }
            thread.stackSize = 512 * 1024
            thread.start()
        }
    }

    private func innermost(_ value: JSONValue) -> (depth: Int, value: JSONValue) {
        var depth = 0
        var value = value
        while let next = value.arrayValue?.first ?? value["a"] { (depth, value) = (depth + 1, next) }
        return (depth, value)
    }

    @Test("A value keeps 64 levels, and a deeper one stays usable", arguments: [("[", "]"), (#"{"a":"#, "}")])
    func depth(open: String, close: String) async throws {
        for levels in [1, 63, 64, 65, 400, 511] {
            let data = Self.nested(levels, open, close)
            let value = await inBackground {
                let value = try? WireJSON.decoder.decode(JSONValue.self, from: data)
                let twin = try? WireJSON.decoder.decode(JSONValue.self, from: data)
                #expect(value == twin && value.hashValue == twin.hashValue)
                #expect((try? WireJSON.encoder.encode(value)) != nil)
                return value
            }
            let end = innermost(try #require(value))
            #expect(end.depth == min(levels, 64))
            #expect(end.value == (levels > 64 ? .string("[nested too deeply]") : .number(1)))
        }
    }

    @Test("Foundation refuses what is nested deeper", arguments: [("[", "]"), (#"{"a":"#, "}")])
    func refused(open: String, close: String) async {
        for levels in [513, 600, 100_000] {
            let data = Self.nested(levels, open, close)
            #expect(await inBackground { try? WireJSON.decoder.decode(JSONValue.self, from: data) } == nil)
        }
    }

    @Test("A deep tool result leaves its stream message readable")
    func streamMessage() async throws {
        let result = String(decoding: Self.nested(400, "[", "]"), as: UTF8.self)
        let data = Data(#"[{"type":"message_part","chat_id":"c","message_part":{"role":"tool","part":{"type":"tool-result","tool_call_id":"t","tool_name":"execute","result":\#(result)}}}]"#.utf8)
        let events = await inBackground { try? WireJSON.decoder.decode([ChatStreamEvent].self, from: data) }
        #expect(events?.count == 1)
    }
}
