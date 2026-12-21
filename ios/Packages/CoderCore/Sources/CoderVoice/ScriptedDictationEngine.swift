import Foundation

/// Hears a script instead of audio: each word arrives at a speaking pace as
/// interim text, each sentence is finalized, then silence until the recording
/// ends. `[[slnc 2000]]`, the `say` command's pause, waits 2 seconds. The
/// simulator has no on-device speech model, so debug builds drive voice
/// there with a text file; tests use it too.
public struct ScriptedDictationEngine: DictationEngine {
    public var scripts: PromptQueue<String>
    public var wordInterval: Duration
    public var failure: DictationFailure?

    /// Every recording hears `script`.
    public init(script: String, wordInterval: Duration = .milliseconds(250), failure: DictationFailure? = nil) {
        self.init(scripts: PromptQueue([script], repeatsLast: true), wordInterval: wordInterval, failure: failure)
    }

    /// Each recording hears the next script, then silence once they run out.
    public init(scripts: PromptQueue<String>, wordInterval: Duration = .milliseconds(250), failure: DictationFailure? = nil) {
        self.scripts = scripts
        self.wordInterval = wordInterval
        self.failure = failure
    }

    public func isSupported() async -> Bool { true }

    public var usesMicrophone: Bool { false }

    public func record() -> AsyncThrowingStream<DictationEvent, any Error> {
        let steps = Self.steps(scripts.next() ?? "")
        let wordInterval = wordInterval, failure = failure
        return AsyncThrowingStream { events in
            if let failure {
                events.finish(throwing: failure)
                return
            }
            let task = Task {
                events.yield(.recording)
                var transcript = DictationTranscript()
                var sentence: [Substring] = []
                for step in steps {
                    switch step {
                    case .pause(let duration):
                        try? await Task.sleep(for: duration)
                    case .word(let word):
                        try? await Task.sleep(for: wordInterval)
                        if Task.isCancelled { return }
                        sentence.append(word)
                        let isFinal = word.last.map { ".?!".contains($0) } ?? false
                        transcript.apply(sentence.joined(separator: " "), isFinal: isFinal)
                        if isFinal { sentence = [] }
                        events.yield(.level(0.3 + Double(word.count % 6) / 10))
                        events.yield(.transcript(transcript.text))
                    }
                }
                while !Task.isCancelled {
                    events.yield(.level(0))
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            events.onTermination = { _ in task.cancel() }
        }
    }

    enum Step: Hashable {
        case word(Substring)
        case pause(Duration)
    }

    static func steps(_ script: String) -> [Step] {
        func words(_ text: Substring) -> [Step] {
            text.split(whereSeparator: \.isWhitespace).map(Step.word)
        }
        var steps: [Step] = []
        var rest = script[...]
        while let match = rest.firstMatch(of: /\[\[slnc (\d+)\]\]/) {
            steps += words(rest[..<match.range.lowerBound])
            steps.append(.pause(.milliseconds(Int(match.1) ?? 0)))
            rest = rest[match.range.upperBound...]
        }
        return steps + words(rest)
    }
}
