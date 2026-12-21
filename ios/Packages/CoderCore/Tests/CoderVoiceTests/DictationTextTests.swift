import Testing
@testable import CoderVoice

struct AppendingDictationTests {
    @Test(arguments: [
        ("", "hello", "hello"),
        ("Fix", "the tests", "Fix the tests"),
        ("Fix ", "the tests", "Fix the tests"),
        ("Line one\n", "two", "Line one\ntwo"),
        ("Draft", "", "Draft"),
        ("", "", ""),
    ])
    func appends(draft: String, transcript: String, expected: String) {
        #expect(appendingDictation(transcript, to: draft) == expected)
    }
}

struct DictationTranscriptTests {
    @Test func volatileReplacesVolatile() {
        var transcript = DictationTranscript()
        transcript.apply("Open", isFinal: false)
        transcript.apply("Open the", isFinal: false)
        #expect(transcript.text == "Open the")
    }

    @Test func finalKeepsTextAndClearsVolatile() {
        var transcript = DictationTranscript()
        transcript.apply("Open the readme", isFinal: false)
        transcript.apply("Open the readme.", isFinal: true)
        #expect(transcript.finalized == "Open the readme.")
        #expect(transcript.volatile.isEmpty)
        transcript.apply(" Then", isFinal: false)
        #expect(transcript.text == "Open the readme. Then")
    }

    @Test func segmentsWithoutLeadingSpaceAreSeparated() {
        var transcript = DictationTranscript()
        transcript.apply("One.", isFinal: true)
        transcript.apply("Two", isFinal: true)
        transcript.apply("three", isFinal: false)
        #expect(transcript.text == "One. Two three")
    }

    @Test func firstSegmentDropsLeadingSpace() {
        var transcript = DictationTranscript()
        transcript.apply(" Hello", isFinal: false)
        #expect(transcript.text == "Hello")
    }
}

struct ScriptedDictationTests {
    @Test func pausesUseTheSayCommandSyntax() {
        #expect(ScriptedDictationEngine.steps("Hi there. [[slnc 1500]] Next") == [
            .word("Hi"), .word("there."), .pause(.milliseconds(1500)), .word("Next"),
        ])
    }

    @Test func eachRecordingHearsTheNextScript() {
        let queue = PromptQueue(["one", "two"])
        #expect(queue.next() == "one")
        #expect(queue.next() == "two")
        #expect(queue.next() == nil)
        let repeating = PromptQueue(["again"], repeatsLast: true)
        #expect(repeating.next() == "again")
        #expect(repeating.next() == "again")
    }
}
