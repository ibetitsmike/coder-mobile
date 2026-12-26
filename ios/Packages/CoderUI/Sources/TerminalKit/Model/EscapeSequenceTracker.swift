/// Whether terminal output stopped inside an escape sequence or a UTF-8
/// character, whose rest comes with the next frame. Anything the app itself
/// feeds to the emulator then would break it. The states are the ones of a
/// VT500 parser that matter for where a sequence ends.
struct EscapeSequenceTracker {
    private enum State {
        case ground, escape, control, string, stringEscape
        /// The bytes a UTF-8 character still needs.
        case character(Int)
    }

    private var state = State.ground

    var isInsideSequence: Bool {
        if case .ground = state { false } else { true }
    }

    mutating func consume(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { consume(byte) }
    }

    private mutating func consume(_ byte: UInt8) {
        switch (state, byte) {
        // CAN and SUB cancel a sequence.
        case (_, 0x18), (_, 0x1A):
            state = .ground
        case (.string, 0x07):
            state = .ground
        case (.string, 0x1B):
            state = .stringEscape
        case (.string, _):
            break
        case (_, 0x1B):
            state = .escape
        case (.escape, UInt8(ascii: "[")), (.stringEscape, UInt8(ascii: "[")):
            state = .control
        case (.escape, _) where "]PX^_".utf8.contains(byte), (.stringEscape, _) where "]PX^_".utf8.contains(byte):
            state = .string
        case (.escape, 0x30...0x7E), (.stringEscape, 0x30...0x7E), (.control, 0x40...0x7E):
            state = .ground
        case (.escape, _), (.stringEscape, _), (.control, _):
            break
        case (.character(let left), 0x80...0xBF):
            state = left > 1 ? .character(left - 1) : .ground
        case (_, 0xC2...0xDF):
            state = .character(1)
        case (_, 0xE0...0xEF):
            state = .character(2)
        case (_, 0xF0...0xF4):
            state = .character(3)
        default:
            state = .ground
        }
    }
}
