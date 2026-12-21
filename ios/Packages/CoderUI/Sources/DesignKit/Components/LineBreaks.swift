import SwiftUI

extension String {
    /// For display only: a zero-width space after each dot a character
    /// follows, so a host name wider than its line breaks after a dot
    /// ("coder." over "example.com") instead of inside a label ("coder.ex"
    /// over "ample.com"). Copy, compare and send the original string.
    public var breakingAfterDots: String {
        replacing(#/\.(?=\S)/#, with: ".\u{200B}")
    }

    /// For display only: a zero-width space after each "/", ":" and "="
    /// inside a path or command, so a line breaks there ("PATH=" over
    /// "\"$HOME/") instead of inside a name ("$HO" over "ME/tools"). A
    /// "//" and a "://" stay whole. Copy, compare and send the original
    /// string.
    public var breakingAfterPathSeparators: String {
        replacing(#/([\/:=])(?=[^\/\s])/#) { "\($0.1)\u{200B}" }
    }

    /// For display only: `breakingAfterDots` and `breakingAfterPathSeparators`,
    /// for a URL ("https://coder." over "example.com/").
    public var breakingInURL: String {
        breakingAfterPathSeparators.breakingAfterDots
    }

    /// For display only, in a log line: a zero-width space after each ":" a
    /// digit follows and each "." between letters, so an address wider than
    /// its line breaks before its port ("127.0.0.1:" over "13337/") or
    /// after a dot of its host ("registry.npmjs." over "org") instead of
    /// inside a number or a label ("127.0.0.1:133" over "37/"). Numbers
    /// such as "18.6s" stay whole. Copy, search and read the original string.
    public var breakingInAddresses: String {
        guard contains(":") || contains(".") else { return self }
        return replacing(#/:(?=\d)|\p{L}\.(?=\p{L})/#) { "\($0.0)\u{200B}" }
    }

    /// For display only: a zero-width space after each "." and "_" a
    /// character follows, for a Terraform address ("docker_" over
    /// "volume.home" rather than "docker_vo" over "lume.home").
    public var breakingInIdentifier: String {
        replacing(#/([._])(?=\S)/#) { "\($0.1)\u{200B}" }
    }
}

/// Where `BreakingText` may break a string.
public enum TextBreaks: Sendable {
    /// After its dots, for a host name.
    case dots
    /// After "/", ":" and "=", for a path or a command.
    case pathSeparators
    /// Both, for a URL.
    case url
    /// After its dots and underscores, for a Terraform address.
    case identifier
}

/// Text that may break after its separators while VoiceOver reads the
/// original string.
public struct BreakingText: View {
    let text: String
    let rule: TextBreaks
    let breaks: Bool

    /// - Parameter breaks: false shows `text` as it is.
    public init(_ text: String, at rule: TextBreaks, breaks: Bool = true) {
        self.text = text
        self.rule = rule
        self.breaks = breaks
    }

    public var body: some View {
        Text(verbatim: breaks ? Self.display(text, rule) : text)
            .accessibilityLabel(Text(verbatim: text))
    }

    static func display(_ text: String, _ rule: TextBreaks) -> String {
        switch rule {
        case .dots: text.breakingAfterDots
        case .pathSeparators: text.breakingAfterPathSeparators
        case .url: text.breakingInURL
        case .identifier: text.breakingInIdentifier
        }
    }
}

/// Text that may break after its dots (`breakingAfterDots`) while
/// VoiceOver reads the original string.
public struct DotBreakingText: View {
    let text: String
    let breaks: Bool

    /// - Parameter breaks: false shows `text` as it is.
    public init(_ text: String, breaks: Bool = true) {
        self.text = text
        self.breaks = breaks
    }

    public var body: some View {
        BreakingText(text, at: .dots, breaks: breaks)
    }
}

/// The " · " between a line's parts. A line too wide for its row at the
/// accessibility sizes puts each part on a line of its own instead, where
/// wrapping left a dot at a line's end ("Coder dev ·") or start
/// ("· High"). A line that fits, and the standard sizes, keep the dots.
public struct SeparatedText: View {
    let text: String
    let breaks: TextBreaks?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public static let separator = " \u{00B7} "

    /// - Parameter breaks: where a part may break, as `BreakingText`.
    public init(_ text: String, breaks: TextBreaks? = nil) {
        self.text = text
        self.breaks = breaks
    }

    public var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            let shown = breaks.map { BreakingText.display(text, $0) } ?? text
            Group {
                if shown.contains(Self.separator) {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: shown)
                        Text(verbatim: Self.stacked(shown))
                    }
                } else {
                    Text(verbatim: shown)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
        } else if let breaks {
            BreakingText(text, at: breaks)
        } else {
            Text(verbatim: text)
        }
    }

    /// One part a line.
    static func stacked(_ text: String) -> String {
        text.replacing(separator, with: "\n")
    }
}

extension View {
    /// `limit` lines, and `accessibilityLimit` at accessibility sizes (nil
    /// for as many as the text needs). One line that reads at the default
    /// size keeps a few letters at the accessibility sizes ("Migrate au…"),
    /// too few to tell one title from the next.
    public func lineLimit(_ limit: Int, atAccessibilitySizes accessibilityLimit: Int?) -> some View {
        modifier(AccessibilityLineLimit(limit: limit, accessibilityLimit: accessibilityLimit))
    }
}

private struct AccessibilityLineLimit: ViewModifier {
    let limit: Int
    let accessibilityLimit: Int?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? accessibilityLimit : limit)
    }
}
