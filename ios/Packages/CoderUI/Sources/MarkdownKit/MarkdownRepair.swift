import Foundation
import JavaScriptCore
import RenderingAssets
#if canImport(UIKit)
import UIKit
#endif

/// Closes the Markdown that the end of a streamed text leaves open, with the
/// web's own remend 1.3.1 (`tools/shiki/remend.mjs`) in JavaScriptCore. It
/// runs on the main actor, as the parser that calls it does for each frame of
/// a reply. A memory warning drops the context; the next call rebuilds it.
@MainActor
final class MarkdownRepair {
    static let shared = MarkdownRepair()

    /// Longer texts stay as they are, as on Android. Only one block that is
    /// still growing gets this long.
    static let limit = 16 * 1024

    /// About 10 ms of `cost`. A text above it shows its open markup as written.
    static let maxCost = 1_000_000

    /// The steps of remend that read the end of the text as unfinished. A
    /// finished block keeps only the escapes, so that it does not change when
    /// the next one starts.
    private static let finishedOptions = Dictionary(uniqueKeysWithValues: [
        "htmlTags", "setextHeadings", "links", "images", "boldItalic", "bold", "italic",
        "inlineCode", "strikethrough", "katex", "inlineKatex",
    ].map { ($0, false) })

    private var remend: JSValue?

    private init() {
        #if canImport(UIKit)
        // The shared repair lives as long as the app, so the observer is never removed.
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { MarkdownRepair.shared.remend = nil }
        }
        #endif
    }

    /// `text` with its open markup closed, or only with remend's escapes when
    /// the block it holds is `finished`.
    func callAsFunction(_ text: String, finished: Bool) -> String {
        guard !text.isEmpty, text.utf16.count <= Self.limit, Self.cost(text, finished: finished) <= Self.maxCost, let remend = load() else { return text }
        let result = remend.call(withArguments: finished ? [text, Self.finishedOptions] : [text])
        guard remend.context.exception == nil, let result, result.isString else {
            remend.context.exception = nil
            return text
        }
        return result.toString()
    }

    /// An estimate of remend's work in units of 10 ns without a JIT. remend
    /// reads the text again for each marker that may not close anything, and
    /// for each of a run of blank lines.
    static func cost(_ text: String, finished: Bool) -> Int {
        var text = text
        return text.withUTF8 { bytes in
            func isSpace(_ index: Int) -> Bool {
                !bytes.indices.contains(index) || bytes[index] == UInt8(ascii: " ") || bytes[index] == UInt8(ascii: "\n")
            }
            func isWord(_ index: Int) -> Bool {
                guard bytes.indices.contains(index) else { return false }
                return switch bytes[index] {
                case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                     UInt8(ascii: "a")...UInt8(ascii: "z"), 0x80...: true
                default: false
                }
            }
            func isStar(_ index: Int) -> Bool { bytes.indices.contains(index) && bytes[index] == UInt8(ascii: "*") }
            // Before a "$" or "\\(", each marker may be inside a formula.
            let hasMath = bytes.contains(UInt8(ascii: "$")) || bytes.contains(UInt8(ascii: "\\"))
            // remend looks for the first star that opens something.
            var hasOpeningStar = false
            var underscores = 0, stars = 0, tags = 0, blankRun = 0, longestBlankRun = 0
            for (index, byte) in bytes.enumerated() {
                if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\r") {
                    blankRun += 1
                    longestBlankRun = max(longestBlankRun, blankRun)
                    continue
                }
                blankRun = 0
                switch byte {
                case UInt8(ascii: "_"): underscores += 1
                case UInt8(ascii: "*") where hasMath: stars += 1
                case UInt8(ascii: "*") where !hasOpeningStar && !isStar(index - 1) && !isStar(index + 1):
                    if isSpace(index + 1) || isWord(index - 1) && isWord(index + 1) { stars += 1 } else { hasOpeningStar = true }
                case UInt8(ascii: "<"): tags += 1
                default: break
                }
            }
            let blanks = longestBlankRun * longestBlankRun * 3 / 5
            return finished ? blanks : blanks + bytes.count * (3 * underscores + 2 * stars + tags / 6)
        }
    }

    private func load() -> JSValue? {
        if let remend { return remend }
        guard let source = try? String(contentsOf: RenderingAssets.remend.appending(path: "remend.js"), encoding: .utf8),
              let context = JSContext()
        else { return nil }
        context.name = "CoderRemend"
        context.evaluateScript(source)
        guard context.exception == nil else { return nil }
        remend = context.objectForKeyedSubscript("CoderRemend")
        return remend
    }
}
