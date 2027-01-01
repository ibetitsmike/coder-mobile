import CoderModels
@testable import ConversationFeature
import Testing

/// A partial object parse that resumes from the previous text's
/// checkpoint gives what a parse from the first character gives, for
/// every prefix a stream can deliver.
@Suite("Streaming JSON resumes from its checkpoint")
struct StreamingJSONResumeTests {
    private static let fixtures: [String] = [
        #"{"path":"provisionerd/queue.go","content":"package provisionerd\n\nfunc claimAll() error {\n\tif err := q.claim(ctx, \"r1\"); err != nil { return fmt.Errorf(\"claim: %w\", err) }\n\treturn nil\n}\n"}"#,
        #"{"n": -12.5e3, "ok":true,"none":null, "obj":{"k":[1,2,{"z":"}"}]},"s":"x\\y\u00e9 \ud83d\ude00","last":"tail"}"#,
        "{  \"a\" :  \"spaced\" ,\"emoji\":\"👨‍👩‍👧 ok 🇺🇸\",\"comb\":\"e\u{301}\",\"crlf\":\"one\\r\\ntwo\",\"esc\":\"\\\\\\\"\\/\\b\"}",
        // Combining marks after a closing quote, a comma and an opening quote.
        "{\"a\":\"b\"\u{301},\"c\":\"d\"}",
        "{\"a\":\"b\",\u{301}\"c\":1}",
        "{\"a\":\"\u{301}b\",\"c\":\"\\\"\"}",
        // Raw control characters and a bad escape make the token invalid.
        "{\"a\":1,\"b\":\"raw\r\nline\",\"c\":2}",
        "{\"a\":\"bad \\x escape\",\"b\":true}",
        #"{"files":[{"path":"a[1].go","edits":[{"search":"if a { \"}]\" }\\","replace":"é 👨‍👩‍👧 {"}]}, [], {}], "n":{"a":{}} , "s":"}","e":[ ],"t":true}"#,
        // The same key twice, text after the end, and containers that are not valid.
        #"{"a":1,"a":[2,3],"a":{"b":4}} ,"c":[5]}"#,
        #"{"a":[1,2}],"b":[3]}"#,
        #"{"a":[1 2],"b":[3]}"#,
        "{\"a\":[1]\u{301},\"b\":{\"c\":\"\u{301}]\"}\u{301}}",
    ]

    private func prefixes(_ text: String, step: Int) -> [String] {
        var result: [String] = []
        var prefix = ""
        for (index, scalar) in text.unicodeScalars.enumerated() {
            prefix.unicodeScalars.append(scalar)
            if (index + 1) % step == 0 { result.append(prefix) }
        }
        result.append(text)
        return result
    }

    @Test("every prefix parses as a fresh parse does", arguments: [1, 3, 7])
    func everyPrefix(step: Int) {
        var mismatches: [String] = []
        for fixture in Self.fixtures {
            let checkpoints = PartialObjectCheckpoints()
            for prefix in prefixes(fixture, step: step) {
                let resumed = parseStreamingJSON(prefix, checkpoints: checkpoints)
                let fresh = parseStreamingJSON(prefix, checkpoints: PartialObjectCheckpoints())
                if resumed != fresh { mismatches.append(prefix.debugDescription) }
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) prefixes differ: \(mismatches.prefix(3))")
    }

    @Test("calls streaming at once keep their own checkpoints")
    func interleavedStreams() {
        let checkpoints = PartialObjectCheckpoints()
        let first = prefixes(Self.fixtures[0], step: 1)
        let second = prefixes(Self.fixtures[2], step: 1)
        var mismatches = 0
        for index in 0..<max(first.count, second.count) {
            for stream in [first, second] where index < stream.count {
                let prefix = stream[index]
                if parseStreamingJSON(prefix, checkpoints: checkpoints) != parseStreamingJSON(prefix, checkpoints: PartialObjectCheckpoints()) {
                    mismatches += 1
                }
            }
        }
        #expect(mismatches == 0)
    }

    @Test("a text that does not continue the last one parses from the start")
    func replacedText() {
        let checkpoints = PartialObjectCheckpoints()
        #expect(parseStreamingJSON(#"{"a":"one","b":"tw"#, checkpoints: checkpoints) == .object(["a": .string("one"), "b": .string("tw")]))
        #expect(parseStreamingJSON(#"{"a":"two","b":"th"#, checkpoints: checkpoints) == .object(["a": .string("two"), "b": .string("th")]))
        #expect(parseStreamingJSON(#"{"a":"two","b":"three"#, checkpoints: checkpoints) == .object(["a": .string("two"), "b": .string("three")]))
    }

    @Test("a streaming string leaves a checkpoint to resume from")
    func leavesACheckpoint() {
        let checkpoints = PartialObjectCheckpoints()
        let text = #"{"path":"a.go","content":"package a\nfunc"#
        _ = parseStreamingJSON(text, checkpoints: checkpoints)
        #expect(checkpoints.take(continuing: text + " main") != nil)
    }

    @Test("an open array or object is not read again from its start", arguments: [
        #"{"path":"a","files":[{"edits":[{"search":"a}","replace":"b"#, #"{"options":{"a":[1,2],"b":{"c":"]"#,
    ])
    func containerResumesAtItsEnd(text: String) throws {
        let checkpoints = PartialObjectCheckpoints()
        var text = text
        for delta in ["", " more }", "]", "\","] {
            text += delta
            _ = parseStreamingJSON(text, checkpoints: checkpoints)
            let checkpoint = try #require(checkpoints.take(continuing: text))
            #expect(checkpoint.offset == text.utf8.count)
            #expect(checkpoint.isInsideValue(text))
            checkpoints.store(checkpoint)
        }
    }

    @Test("a string that is still open is not tried as a complete document")
    func openStringIsInsideItsValue() throws {
        let checkpoints = PartialObjectCheckpoints()
        let text = #"{"content":"func a() {"#
        _ = parseStreamingJSON(text, checkpoints: checkpoints)
        let checkpoint = try #require(checkpoints.take(continuing: text))
        #expect(checkpoint.isInsideValue(text + " }"))
        #expect(!checkpoint.isInsideValue(text + #" }"}"#))
    }
}
