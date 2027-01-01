import Foundation

/// Characters nobody sees on the screen (DECISIONS P100). One rule for both
/// apps, with the cases in `shared/fixtures/hidden-characters`.
/// `PromptText` keeps the list of the server instead, because it mirrors what
/// the server removes.
public enum HiddenCharacters {
    /// The UTF-16 ranges of the hidden characters in `text`. A byte order mark
    /// at the start of a line is ordinary in a file and hidden elsewhere.
    public static func ranges(in text: String, isFile: Bool = true) -> [Range<Int>] {
        // All of them are at or above U+00AD, so ASCII text has none.
        guard text.utf8.contains(where: { $0 >= 0x80 }) else { return [] }
        return scan(Array(text.unicodeScalars), isFile: isFile)
    }

    public static func count(in text: String, isFile: Bool = true) -> Int {
        ranges(in: text, isFile: isFile).count
    }

    /// `text` with a replacement character for each UTF-16 unit of a hidden
    /// one, so offsets into it stay valid.
    public static func shown(_ text: String, isFile: Bool = true) -> String {
        replacing(text, isFile: isFile) { repeatElement(0xFFFD, count: $0.count) }
    }

    /// A prompt without its hidden characters.
    public static func removed(from text: String) -> String {
        replacing(text, isFile: false) { _ in repeatElement(0, count: 0) }
    }

    private static func replacing(_ text: String, isFile: Bool, _ units: (Range<Int>) -> Repeated<UInt16>) -> String {
        let hidden = ranges(in: text, isFile: isFile)
        guard !hidden.isEmpty else { return text }
        let source = Array(text.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(source.count)
        var copied = 0
        for range in hidden {
            out += source[copied..<range.lowerBound]
            out += units(range)
            copied = range.upperBound
        }
        out += source[copied...]
        return String(decoding: out, as: UTF16.self)
    }

    private static func scan(_ scalars: [Unicode.Scalar], isFile: Bool) -> [Range<Int>] {
        var hidden: [Range<Int>] = []
        var offset = 0
        var flagEnd = 0
        var previousHidden = false
        for (index, scalar) in scalars.enumerated() {
            let value = scalar.value
            let previous = index > 0 ? scalars[index - 1] : nil
            if value == 0x1F3F4, let end = flagEndIndex(scalars, after: index) { flagEnd = end }
            let isHidden: Bool
            if value < 0xAD || (index < flagEnd && isTag(value)) {
                isHidden = false
            } else if value == 0xFEFF {
                isHidden = !isFile || !(previous == nil || previous == "\n")
            } else if isTag(value) {
                isHidden = true
            } else if isVariationSelector(value) {
                isHidden = previousHidden || !(previous.map { allowsSelector(value, after: $0) } ?? false)
            } else if value == 0x200C {
                isHidden = previousHidden || !(previous.map(allowsJoiner) ?? false)
            } else if value == 0x200D {
                isHidden = !joinsEmoji(scalars, at: index) && (previousHidden || !(previous.map(allowsJoiner) ?? false))
            } else {
                isHidden = isAlwaysHidden(value)
            }
            let end = offset + UTF16.width(scalar)
            if isHidden { hidden.append(offset..<end) }
            offset = end
            previousHidden = isHidden
        }
        return hidden
    }

    private static func isAlwaysHidden(_ value: UInt32) -> Bool {
        switch value {
        case 0x00AD, 0x034F, 0x061C, 0x180E, 0x200B, 0x200E...0x200F, 0x202A...0x202E, 0x2060...0x2064,
             0x2066...0x206F, 0x3164, 0xFFA0, 0xFFF9...0xFFFB: true
        default: false
        }
    }

    private static func isTag(_ value: UInt32) -> Bool { (0xE0000...0xE007F).contains(value) }

    /// The index after the tags of a flag such as Scotland's: three to six
    /// letters or digits and the end tag.
    private static func flagEndIndex(_ scalars: [Unicode.Scalar], after flag: Int) -> Int? {
        var index = flag + 1
        while index < scalars.count, index - flag <= 7 {
            switch scalars[index].value {
            case 0xE0030...0xE0039, 0xE0061...0xE007A: index += 1
            case 0xE007F: return (3...6).contains(index - flag - 1) ? index + 1 : nil
            default: return nil
            }
        }
        return nil
    }

    private static func isVariationSelector(_ value: UInt32) -> Bool {
        (0xFE00...0xFE0F).contains(value) || (0xE0100...0xE01EF).contains(value)
    }

    private static func allowsSelector(_ selector: UInt32, after previous: Unicode.Scalar) -> Bool {
        if previous.value > 0x7F {
            return !previous.properties.isWhitespace && previous.value != 0xFEFF && !isVariationSelector(previous.value)
        }
        // A keycap such as 1️⃣.
        return "0123456789#*".unicodeScalars.contains(previous) && (selector == 0xFE0E || selector == 0xFE0F)
    }

    private static func joinsEmoji(_ scalars: [Unicode.Scalar], at index: Int) -> Bool {
        guard index > 0, index + 1 < scalars.count, isEmoji(scalars[index + 1].value) else { return false }
        let previous = scalars[index - 1].value
        return isEmoji(previous) || ((0xFE00...0xFE0F).contains(previous) && index > 1 && isEmoji(scalars[index - 2].value))
    }

    private static func isEmoji(_ value: UInt32) -> Bool {
        switch value {
        case 0x1F000...0x1FAFF, 0x2190...0x21FF, 0x2600...0x27BF, 0x2B00...0x2BFF: true
        default: false
        }
    }

    /// A letter of a script whose spelling needs joiners and non joiners.
    private static func allowsJoiner(after previous: Unicode.Scalar) -> Bool {
        switch previous.value {
        case 0x0600...0x0DFF, 0x1000...0x109F, 0x1780...0x18AF, 0xFB50...0xFDFF, 0xFE70...0xFEFC: break
        default: return false
        }
        switch previous.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }
}
