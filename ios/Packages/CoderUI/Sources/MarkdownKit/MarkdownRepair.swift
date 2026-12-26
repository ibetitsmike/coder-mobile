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
        guard !text.isEmpty, text.utf16.count <= Self.limit, let remend = load() else { return text }
        let result = remend.call(withArguments: finished ? [text, Self.finishedOptions] : [text])
        guard remend.context.exception == nil, let result, result.isString else {
            remend.context.exception = nil
            return text
        }
        return result.toString()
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
