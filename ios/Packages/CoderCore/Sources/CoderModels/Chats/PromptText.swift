import Foundation

/// Prompt text normalization (`site/src/utils/invisibleUnicode.ts`), which
/// mirrors the server's `SanitizePromptText` (`coderd/x/chatd/sanitize.go`).
public enum PromptText {
    /// `isVisible`: false for the invisible code points the server strips.
    /// Every listed code point is in the Basic Multilingual Plane. U+200C
    /// (ZWNJ) stays visible: Persian, Urdu and Kurdish need it.
    static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00AD, 0x034F, 0x061C, 0x180E, 0xFEFF: false
        case 0x200B, 0x200D...0x200F: false
        case 0x202A...0x202E: false
        case 0x2060...0x2064: false
        case 0x2066...0x2069: false
        case 0x206A...0x206F: false
        case 0xFFF9...0xFFFB: false
        default: true
        }
    }

    /// `countInvisibleCharacters`.
    public static func countInvisibleCharacters(_ text: String) -> Int {
        text.unicodeScalars.filter { !isVisible($0) }.count
    }

    /// `sanitizePromptText`: unify line endings, strip invisible characters,
    /// trim trailing whitespace per line, collapse three or more newlines to
    /// two, and trim.
    public static func sanitize(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\r" {
                scalars.append("\n")
                previousWasCR = true
                continue
            }
            defer { previousWasCR = false }
            if scalar == "\n", previousWasCR { continue }
            if isVisible(scalar) { scalars.append(scalar) }
        }
        let lines = String(scalars).split(separator: "\n", omittingEmptySubsequences: false).map { trimTrailingSpace(Substring($0)) }
        var joined = lines.joined(separator: "\n")
        while joined.contains("\n\n\n") {
            joined = joined.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return trimLeadingSpace(trimTrailingSpace(Substring(joined)))
    }

    /// Go's `unicode.IsSpace`, as JavaScript's `\s` plus U+0085.
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    private static func trimTrailingSpace(_ text: Substring) -> String {
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func trimLeadingSpace(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.drop(while: isSpace)))
    }
}
