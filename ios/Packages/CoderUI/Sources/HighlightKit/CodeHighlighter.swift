import Foundation
import RenderingAssets
import JavaScriptCore
#if canImport(UIKit)
import UIKit
#endif

/// Highlights code with the web's highlighter: shiki 4.4.3 with its
/// JavaScript regex engine, which @pierre/diffs uses by default
/// (`preferredHighlighter = "shiki-js"`), run in JavaScriptCore. iOS
/// JavaScriptCore has no WebAssembly, so shiki's Oniguruma engine is out.
///
/// The context lives on its own serial queue: a large block takes seconds
/// to tokenize without a JIT, which must block neither the main actor nor a
/// cooperative pool thread. Grammars load on first use, with the languages
/// they embed. A memory warning or the app entering the background drops the
/// context, since jetsam ranks background apps by footprint; the next call
/// rebuilds it.
public actor CodeHighlighter {
    public static let shared = CodeHighlighter()

    private let queue = DispatchSerialQueue(label: "com.coder.ios.highlight", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let resources: URL
    private var manifest: Manifest?
    private var context: JSContext?
    private var loaded: Set<String> = []
    /// Languages whose grammar threw while loading; they stay plain.
    private var failed: Set<String> = []

    init(resources: URL) {
        self.resources = resources
    }

    /// `.copy("Resources/shiki")` ships the folder as is.
    static let bundledResources = RenderingAssets.shiki

    private init() {
        resources = Self.bundledResources
        #if canImport(UIKit)
        // The shared highlighter lives as long as the app, so the observers are never removed.
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { await self?.dropContext() }
            }
        }
        #endif
    }

    /// The tokens of `code`, or nil when it stays plain: an empty block, a
    /// language shiki does not know (looked up by its exact name or alias, as
    /// @pierre/diffs does), an excluded grammar, a JavaScript error, or a
    /// caller cancelled before the work started.
    public func highlight(_ code: String, language: String, theme: CodeTheme) -> HighlightedCode? {
        guard !Task.isCancelled, !code.isEmpty, let manifest = loadManifest(),
              let id = manifest.aliases[language], let order = manifest.languages[id],
              !failed.contains(id), let shiki = loadContext()
        else { return nil }
        for name in order where !loaded.contains(name) {
            guard let grammar = try? String(contentsOf: resources.appending(path: "grammars/\(name).json"), encoding: .utf8),
                  call(shiki, "loadLanguage", [grammar]) != nil
            else {
                failed.insert(id)
                return nil
            }
            loaded.insert(name)
        }
        guard let json = call(shiki, "tokens", [code, id, theme.rawValue])?.toString() else { return nil }
        // Each run leaves the token arrays and their JSON behind; collecting
        // now keeps them from piling up between runs.
        JSGarbageCollect(shiki.context.jsGlobalContextRef)
        return Self.decode(json)
    }

    /// Frees the context and its grammars.
    public func dropContext() {
        context = nil
        loaded = []
    }

    var hasContext: Bool { context != nil }

    private func loadManifest() -> Manifest? {
        if manifest == nil, let data = try? Data(contentsOf: resources.appending(path: "languages.json")) {
            manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        }
        return manifest
    }

    private func loadContext() -> JSValue? {
        if let context { return context.objectForKeyedSubscript("CoderShiki") }
        guard let source = try? String(contentsOf: resources.appending(path: "shiki.js"), encoding: .utf8),
              let created = JSContext()
        else { return nil }
        created.name = "CoderShiki"
        created.evaluateScript(source)
        let shiki = created.objectForKeyedSubscript("CoderShiki")
        guard created.exception == nil, let shiki, call(shiki, "reset", []) != nil else { return nil }
        context = created
        return shiki
    }

    /// Calls a `CoderShiki` method; nil when it throws.
    private func call(_ shiki: JSValue, _ method: String, _ arguments: [Any]) -> JSValue? {
        let result = shiki.invokeMethod(method, withArguments: arguments)
        if shiki.context.exception != nil {
            shiki.context.exception = nil
            return nil
        }
        return result
    }

    /// `{"lines": [[[content, color, fontStyle], ...], ...]}` from core.mjs.
    private static func decode(_ json: String) -> HighlightedCode? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let lines = object["lines"] as? [[[Any]]]
        else { return nil }
        var colors: [String: CodeColor] = [:]
        return HighlightedCode(lines: lines.map { line in
            line.map { token in
                let hex = token.count > 1 ? token[1] as? String : nil
                var color: CodeColor?
                if let hex {
                    color = colors[hex] ?? CodeColor(hex: hex)
                    colors[hex] = color
                }
                return HighlightedCode.Token(
                    text: token.first as? String ?? "",
                    color: color,
                    fontStyle: CodeFontStyle(rawValue: token.count > 2 ? token[2] as? Int ?? 0 : 0)
                )
            }
        })
    }

    /// `languages.json`, written by `tools/shiki/build.mjs`: every name and
    /// alias to its language, and each language's grammars in load order.
    private struct Manifest: Decodable {
        var aliases: [String: String]
        var languages: [String: [String]]
    }
}
