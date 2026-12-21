import SwiftUI
import Testing
import UIKit
@testable import MarkdownKit

/// A growing code block draws as runs of lines; they must hold the same
/// text and take the same height as the one `Text` of the finished block.
@MainActor
@Suite struct CodeChunksTests {
    nonisolated private static func lines(_ count: Int, trailingNewline: Bool = false) -> String {
        (1...count).map { "\tline \($0) := claim(jobs[\($0)])" }.joined(separator: "\n") + (trailingNewline ? "\n" : "")
    }

    nonisolated private static let run = CodeChunks.linesPerChunk

    nonisolated private static let texts = [
        lines(1),
        lines(run),
        lines(run, trailingNewline: true),
        lines(run + 1),
        lines(5 * run + 5, trailingNewline: true),
        "a\n\n\n" + lines(run - 1) + "\n\n" + lines(3),
        lines(2 * run + 1).replacingOccurrences(of: "\n", with: "\r\n"),
        "😀👩‍👩‍👧\n" + lines(3 * run) + "\n漢字",
        // Empty lines where a run would end.
        lines(run - 1) + "\n\n\n" + lines(2 * run),
        // Breaks other than a line feed, at and away from a run's end.
        lines(run - 1) + "\rlone\u{2028}sep\n" + lines(3 * run),
        lines(run / 2) + "\rlone\u{2028}sep\n" + lines(3 * run),
    ]

    /// The lines TextKit draws: one more than the paragraph breaks.
    nonisolated private static func drawnLines(_ text: String) -> Int {
        var count = 1
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": if previous != "\r" { count += 1 }
            case "\r", "\u{2028}", "\u{2029}", "\u{85}": count += 1
            default: break
            }
            previous = scalar
        }
        return count
    }

    private static func text(of chunks: [AttributedString]) -> [String] {
        chunks.map { String($0.characters) }
    }

    @Test(arguments: texts)
    func chunksHoldTheTextInRunsOfLines(text: String) {
        let chunks = Self.text(of: CodeChunks().appending(plain: Substring(text)).chunks)
        let lineBreak = text.contains("\r\n") ? "\r\n" : "\n"
        #expect(chunks.joined(separator: lineBreak) == text)
        let built = CodeChunks().appending(plain: Substring(text))
        #expect(built.lineCounts == chunks.map(Self.drawnLines))
        for chunk in chunks.dropLast() {
            #expect(Self.drawnLines(chunk) >= CodeChunks.linesPerChunk)
            #expect(chunk.unicodeScalars.last.map { !["\n", "\r", "\u{2028}"].contains($0) } ?? false)
        }
    }

    /// The colors cover a prefix of the text and plain text follows; the
    /// runs must not depend on where the colors end.
    @Test(arguments: texts)
    func highlightedPrefixAndPlainTailMakeTheSameRuns(text: String) {
        let plain = CodeChunks().appending(plain: Substring(text))
        let whole = Self.text(of: plain.chunks)
        let wholeCounts = plain.lineCounts
        var cut = text.startIndex
        while cut < text.endIndex {
            var highlighted = CodeChunks()
            // Lines as the highlighter splits them, at each line feed.
            for line in text[..<cut].unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
                highlighted.appendLine(AttributedString(String(String.UnicodeScalarView(line))))
            }
            let chunks = highlighted.appending(plain: text[cut...])
            let at = text.distance(from: text.startIndex, to: cut)
            #expect(Self.text(of: chunks.chunks) == whole, "cut at \(at)")
            #expect(chunks.lineCounts == wholeCounts, "cut at \(at)")
            cut = text.index(after: cut)
        }
    }

    @Test(arguments: texts)
    func aGrowingBlockIsAsTallAsTheFinishedOne(text: String) {
        func size(isGrowing: Bool) -> CGSize {
            let host = UIHostingController(rootView: CodeBlockView(language: nil, text: text, isGrowing: isGrowing))
            return host.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude))
        }
        // The runs sit on the whole text's line grid; only the rounding of
        // the last run's height to the pixel may differ.
        let growing = size(isGrowing: true)
        let finished = size(isGrowing: false)
        #expect(growing.width == finished.width)
        #expect(abs(growing.height - finished.height) <= 0.5)
    }
}
