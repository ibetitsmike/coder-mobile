/// The two themes of the web's Markdown code blocks
/// (`ChatElements/Response.tsx:136-139`), picked by the color scheme
/// (`:374-376`).
public enum CodeTheme: String, Sendable, CaseIterable {
    case light = "github-light"
    case dark = "github-dark-high-contrast"

    /// The theme's default text color, which shiki reports as `fg` and uses
    /// for unscoped text. Plain blocks use it too, so a block keeps its color
    /// when the highlighted version replaces it.
    public var foreground: CodeColor {
        switch self {
        case .light: CodeColor(red: 0x24, green: 0x29, blue: 0x2E)
        case .dark: CodeColor(red: 0xF0, green: 0xF3, blue: 0xF6)
        }
    }
}

/// An sRGB color from a theme.
public struct CodeColor: Sendable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 0xFF) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Parses `#rgb`, `#rrggbb` or `#rrggbbaa`, the forms shiki themes use.
    public init?(hex: String) {
        guard hex.first == "#" else { return nil }
        var digits = String(hex.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        let rgba = digits.count == 6 ? value << 8 | 0xFF : value
        self.init(red: UInt8(rgba >> 24 & 0xFF), green: UInt8(rgba >> 16 & 0xFF), blue: UInt8(rgba >> 8 & 0xFF), alpha: UInt8(rgba & 0xFF))
    }
}

/// shiki's `FontStyle` bits.
public struct CodeFontStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let italic = CodeFontStyle(rawValue: 1)
    public static let bold = CodeFontStyle(rawValue: 2)
    public static let underline = CodeFontStyle(rawValue: 4)
    public static let strikethrough = CodeFontStyle(rawValue: 8)
}

/// Code split into lines of colored tokens, as shiki's `codeToTokens`
/// returns it.
public struct HighlightedCode: Sendable, Equatable {
    public struct Token: Sendable, Equatable {
        public var text: String
        /// nil for the theme's foreground.
        public var color: CodeColor?
        public var fontStyle: CodeFontStyle

        public init(text: String, color: CodeColor?, fontStyle: CodeFontStyle = []) {
            self.text = text
            self.color = color
            self.fontStyle = fontStyle
        }
    }

    public var lines: [[Token]]

    public init(lines: [[Token]]) {
        self.lines = lines
    }
}
