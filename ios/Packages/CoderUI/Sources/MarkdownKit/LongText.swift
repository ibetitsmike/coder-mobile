import DesignKit
import SwiftUI

/// The start of a very long text (DECISIONS P97). Layout runs on the main thread, and above these
/// lengths one text can freeze the screen.
public struct LongText: Equatable, Sendable {
    public enum Limit: Int, Sendable {
        case message = 100_000
        /// A code block, or the output of a tool.
        case code = 64_000
    }

    private static let longestLastLine = 2_000
    private static let lineLimit = 10_000

    public let shown: String
    /// Whether `shown` leaves out more than white space.
    public let isCut: Bool

    /// Ends at the end of the line that reaches the limit, unless that line is very long, or after
    /// 10,000 lines. The place does not move when more text arrives.
    public init(_ text: String, limit: Limit) {
        let end = text.utf8.count < Self.lineLimit ? nil : Self.end(of: text, limit: limit.rawValue)
        shown = end.map { String(text[..<$0]) } ?? text
        isCut = end.map { text.unicodeScalars[$0...].contains { !$0.properties.isWhitespace } } ?? false
    }

    private static func end(of text: String, limit: Int) -> String.Index? {
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        var length = 0, lines = 0
        while index < scalars.endIndex {
            let scalar = scalars[index]
            var width = UTF16.width(scalar)
            if length + width > limit + longestLastLine { return index }
            var next = scalars.index(after: index)
            if scalar == "\n" || scalar == "\r" {
                lines += 1
                if lines == lineLimit || length >= limit { return index }
                if scalar == "\r", next < scalars.endIndex, scalars[next] == "\n" {
                    next = scalars.index(after: next)
                    width += 1
                }
            }
            length += width
            index = next
        }
        return nil
    }
}

/// The line below the start of a very long text.
public struct RestTooLong: View {
    private let copiesAll: Bool

    /// `copiesAll`: a copy button next to this line copies the whole text.
    public init(copiesAll: Bool) {
        self.copiesAll = copiesAll
    }

    public var body: some View {
        Text(copiesAll ? "markdown.long.copy" : "markdown.long", bundle: .module)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension EnvironmentValues {
    /// The message that holds a code block is cut, so the block's text may be as well.
    @Entry var isMessageCut = false
}
