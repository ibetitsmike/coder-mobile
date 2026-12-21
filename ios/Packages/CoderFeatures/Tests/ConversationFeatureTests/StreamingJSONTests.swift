import CoderModels
import ConversationFeature
import Testing

@Suite("Tolerant streaming JSON parser (streamingJson.ts)")
struct StreamingJSONTests {
    // MARK: parseStreamingJSON (streamingJson.test.ts)

    @Test("Parses complete JSON objects")
    func parsesCompleteObjects() {
        #expect(parseStreamingJSON(#"{"ok":true,"count":2}"#) == .object([
            "ok": .bool(true),
            "count": .number(2),
        ]))
    }

    @Test("Parses partial objects with an in-progress string value")
    func partialInProgressString() {
        #expect(parseStreamingJSON(#"{"command":"git che"#) == .object([
            "command": .string("git che"),
        ]))
    }

    @Test("Returns parsed fields for partial objects with a trailing incomplete field")
    func trailingIncompleteField() {
        #expect(parseStreamingJSON(#"{"a":1,"b":"#) == .object(["a": .number(1)]))
    }

    @Test("Returns nil when content is not JSON-like")
    func notJSONLike() {
        #expect(parseStreamingJSON("hello world") == nil)
    }

    @Test("Decodes escapes in complete strings but keeps partial unicode escapes literal")
    func stringEscapes() {
        #expect(parseStreamingJSON(#"{"s":"caf\u00e9"}"#) == .object(["s": .string("caf\u{00e9}")]))
        #expect(parseStreamingJSON(#"{"s":"cafe\u0"#) == .object(["s": .string(#"cafe\u0"#)]))
    }

    @Test("Whitespace between a colon and a truncated string defeats recovery, as on the web")
    func spaceBeforeTruncatedString() {
        #expect(parseStreamingJSON(#"{"a": "b"#) == nil)
        #expect(parseStreamingJSON(#"{"a":"b c"#) == .object(["a": .string("b c")]))
    }

    // MARK: mergeStreamPayload (streamingJson.test.ts)

    @Test("Prefers explicit non-string values")
    func prefersExplicitValues() {
        #expect(
            mergeStreamPayload(
                existingValue: nil,
                existingRawText: nil,
                value: .object(["done": .bool(true)]),
                delta: nil
            ) == StreamPayload(raw: nil, parsed: .object(["done": .bool(true)]))
        )
    }

    @Test("Parses explicit string values and preserves raw text")
    func parsesExplicitStrings() {
        #expect(
            mergeStreamPayload(
                existingValue: nil,
                existingRawText: nil,
                value: .string(#"{"output":"ok"}"#),
                delta: nil
            ) == StreamPayload(raw: #"{"output":"ok"}"#, parsed: .object(["output": .string("ok")]))
        )
    }

    @Test("Merges incoming deltas into parsed partial JSON")
    func mergesDeltas() {
        let first = mergeStreamPayload(
            existingValue: nil,
            existingRawText: nil,
            value: nil,
            delta: .string(#"{"command":"git "#)
        )
        #expect(first == StreamPayload(raw: #"{"command":"git "#, parsed: .object(["command": .string("git")])))

        let second = mergeStreamPayload(
            existingValue: first.parsed,
            existingRawText: first.raw,
            value: nil,
            delta: .string(#"status"}"#)
        )
        #expect(second == StreamPayload(raw: #"{"command":"git status"}"#, parsed: .object(["command": .string("git status")])))
    }

    @Test("Keeps structured existing values when only deltas arrive")
    func keepsStructuredValues() {
        #expect(
            mergeStreamPayload(
                existingValue: .object(["a": .number(1)]),
                existingRawText: nil,
                value: nil,
                delta: .string("ignored")
            ) == StreamPayload(raw: nil, parsed: .object(["a": .number(1)]))
        )
    }

    @Test("Returns existing payload when delta is empty")
    func emptyDeltaKeepsExisting() {
        #expect(
            mergeStreamPayload(
                existingValue: .string("abc"),
                existingRawText: "abc",
                value: nil,
                delta: nil
            ) == StreamPayload(raw: "abc", parsed: .string("abc"))
        )
    }

    // MARK: args_delta sequences

    @Test("An args_delta sequence parses each fragment as it arrives")
    func argsDeltaSequence() {
        var payload = mergeStreamPayload(
            existingValue: nil,
            existingRawText: nil,
            value: nil,
            delta: .string(#"{"comm"#)
        )
        // Nothing usable yet, so the raw text itself is the value.
        #expect(payload.raw == #"{"comm"#)
        #expect(payload.parsed == .string(#"{"comm"#))

        payload = mergeStreamPayload(
            existingValue: payload.parsed,
            existingRawText: payload.raw,
            value: nil,
            delta: .string(#"and": "ls -l"#)
        )
        #expect(payload.raw == #"{"command": "ls -l"#)
        // TS quirk: the space after the colon defeats the partial string
        // recovery, so the raw text itself is the value here.
        #expect(payload.parsed == .string(#"{"command": "ls -l"#))

        payload = mergeStreamPayload(
            existingValue: payload.parsed,
            existingRawText: payload.raw,
            value: nil,
            delta: .string(#"a"}"#)
        )
        #expect(payload.raw == #"{"command": "ls -la"}"#)
        #expect(payload.parsed == .object(["command": .string("ls -la")]))
    }

    @Test("A full args value replaces the held raw text")
    func fullValueReplacesRawText() {
        let payload = mergeStreamPayload(
            existingValue: .string(#"{"command":"git"#),
            existingRawText: #"{"command":"git"#,
            value: .string(#"{"command":"git status"}"#),
            delta: nil
        )
        #expect(payload.raw == #"{"command":"git status"}"#)
        #expect(payload.parsed == .object(["command": .string("git status")]))
    }
}