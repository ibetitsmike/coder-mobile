/// The draft as it was when recording started with the transcript appended,
/// after a space unless the draft is empty or already ends in whitespace
/// (`restoreEditorState`, `ChatMessageInput.tsx:1246-1272`).
public func appendingDictation(_ transcript: String, to draft: String) -> String {
    guard !transcript.isEmpty else { return draft }
    let needsSpace = draft.last.map { !$0.isWhitespace } ?? false
    return needsSpace ? draft + " " + transcript : draft + transcript
}

/// What a recording has heard so far: the finalized text plus the current
/// volatile (interim) text (`useSpeechRecognition.ts:109-125`).
public struct DictationTranscript: Hashable, Sendable {
    public private(set) var finalized = ""
    public private(set) var volatile = ""

    public init() {}

    public var text: String { Self.join(finalized, volatile) }

    /// A volatile result replaces the previous one; a final result is kept
    /// and clears it.
    public mutating func apply(_ segment: String, isFinal: Bool) {
        if isFinal {
            finalized = Self.join(finalized, segment)
            volatile = ""
        } else {
            volatile = segment
        }
    }

    /// A later segment usually starts with a space, but not always.
    static func join(_ head: String, _ tail: String) -> String {
        let tail = head.isEmpty ? String(tail.drop { $0.isWhitespace }) : tail
        guard let last = head.last, let first = tail.first, !last.isWhitespace, !first.isWhitespace else {
            return head + tail
        }
        return head + " " + tail
    }
}
