#if canImport(UIKit)
import DesignKit
import Foundation
import RenderingAssets
import UIKit
@preconcurrency import WebKit

/// A rendered diagram: the sanitized SVG, its natural size in points, and an
/// image of it for the transcript.
public struct MermaidDiagram: Sendable, Equatable {
    public var svg: String
    public var size: CGSize
    public var image: UIImage
    /// The diagram's `accTitle` and `accDescr`, which mermaid writes into the
    /// SVG's `<title>` and `<desc>`.
    public var title: String
    public var summary: String
    /// The SVG's `aria-roledescription`, such as "flowchart-v2".
    public var type: String
}

public enum MermaidOutcome: Sendable, Equatable {
    case rendered(MermaidDiagram)
    /// The message the web shows under "Could not render Mermaid diagram".
    case failed(String)
    /// The render timed out or its web content process died twice.
    case stopped
}

/// Renders mermaid diagrams as the web does (`ChatElements/MermaidDiagram.tsx`):
/// mermaid 11.17.2 and DOMPurify 3.4.17 in one offscreen `WKWebView`, which
/// loads only its bundled page and script. The result is drawn into an image,
/// so a transcript cell never holds a web view.
///
/// Renders run one at a time. The web view is released after a minute
/// without work, on a memory warning and when the app enters the background;
/// the next render makes a new one.
@MainActor
public final class MermaidRenderer: NSObject {
    public static let shared = MermaidRenderer()

    /// How long one render may take before it fails.
    var timeout: Duration = .seconds(10)
    var idleRelease: Duration = .seconds(60)
    /// The long side of a diagram image, in pixels.
    static let maxImagePixels: CGFloat = 4096

    private var webView: WKWebView?
    private var pageReady: CheckedContinuation<Void, Error>?
    private var cache: [Key: MermaidOutcome] = [:]
    private var cacheOrder: [Key] = []
    private static let cacheLimit = 32
    /// Bytes of decoded image the cache may hold. One 4096 px square
    /// diagram alone is 64 MB.
    var cacheCostLimit = 48 * 1024 * 1024
    private var cacheCost = 0
    private var inflight: [Key: Task<MermaidOutcome, Never>] = [:]
    private var tail: Task<Void, Never>?
    private var idleTimer: Task<Void, Never>?
    /// Bumped whenever the web view is dropped, so a render that was using
    /// it knows its result is gone.
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    static let resources = RenderingAssets.mermaid

    override init() {
        super.init()
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.release() }
            })
        }
    }

    /// Whether the renderer holds a web view right now.
    var isHoldingWebView: Bool { webView != nil }

    private struct Key: Hashable {
        var source: String
        var scale: CGFloat
        var isDark: Bool
    }

    /// The cached outcome of `source`, without rendering it.
    public func cached(_ source: String, scale: CGFloat, isDark: Bool) -> MermaidOutcome? {
        cache[Key(source: source, scale: scale, isDark: isDark)]
    }

    /// Renders `source` into an image at `scale` pixels per point.
    public func render(_ source: String, scale: CGFloat, isDark: Bool) async -> MermaidOutcome {
        let key = Key(source: source, scale: scale, isDark: isDark)
        if let hit = cache[key] { return hit }
        if let running = inflight[key] { return await running.value }
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await self.renderNow(key)
        }
        inflight[key] = task
        tail = Task { _ = await task.value }
        let outcome = await task.value
        inflight[key] = nil
        // A stopped render is tried again the next time it is shown.
        if outcome != .stopped { store(outcome, for: key) }
        return outcome
    }

    /// Drops the web view and the cache.
    public func release() {
        dropWebView()
        cache.removeAll()
        cacheOrder.removeAll()
        cacheCost = 0
    }

    private func store(_ outcome: MermaidOutcome, for key: Key) {
        if let old = cache.updateValue(outcome, forKey: key) { cacheCost -= Self.cost(of: old) }
        cacheCost += Self.cost(of: outcome)
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > Self.cacheLimit || (cacheCost > cacheCostLimit && !cacheOrder.isEmpty) {
            if let evicted = cache.removeValue(forKey: cacheOrder.removeFirst()) {
                cacheCost -= Self.cost(of: evicted)
            }
        }
    }

    private static func cost(of outcome: MermaidOutcome) -> Int {
        guard case .rendered(let diagram) = outcome, let image = diagram.image.cgImage else { return 0 }
        return image.width * image.height * 4
    }

    private func renderNow(_ key: Key) async -> MermaidOutcome {
        idleTimer?.cancel()
        defer { scheduleIdleRelease() }
        // A web content process that died during the render gets one retry
        // in a new web view.
        for attempt in 0..<2 {
            switch await withTimeout({ try await self.attempt(key) }) {
            case .finished(let outcome):
                return outcome
            case .webViewLost where attempt == 0:
                dropWebView()
                continue
            case .webViewLost, .timedOut:
                // A hung page cannot be trusted with the next diagram.
                dropWebView()
                return .stopped
            }
        }
        return .stopped
    }

    private enum AttemptResult: Sendable {
        case finished(MermaidOutcome)
        case webViewLost
        case timedOut
    }

    /// Races `work` against the timeout without waiting for the loser: a
    /// hung page may never answer.
    private func withTimeout(_ work: @escaping @MainActor () async throws -> MermaidOutcome) async -> AttemptResult {
        let timeout = timeout
        let once = ResumeOnce()
        return await withCheckedContinuation { (continuation: CheckedContinuation<AttemptResult, Never>) in
            once.continuation = continuation
            let worker = Task { @MainActor in
                let result: AttemptResult
                do { result = .finished(try await work()) } catch { result = .webViewLost }
                once.resume(result)
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                worker.cancel()
                once.resume(.timedOut)
            }
        }
    }

    @MainActor
    private final class ResumeOnce {
        var continuation: CheckedContinuation<AttemptResult, Never>?
        func resume(_ result: AttemptResult) {
            continuation?.resume(returning: result)
            continuation = nil
        }
    }

    private struct WebViewLost: Error {}

    private func attempt(_ key: Key) async throws -> MermaidOutcome {
        let webView = try await loadedWebView()
        let generation = generation
        let value = try await webView.callAsyncJavaScript(
            "return await coderRenderMermaid(source, isDark)",
            arguments: ["source": key.source, "isDark": key.isDark],
            contentWorld: .page
        )
        guard generation == self.generation, let result = value as? [String: Any] else { throw WebViewLost() }
        if let message = result["error"] as? String { return .failed(message) }
        guard let svg = result["svg"] as? String,
              let width = (result["width"] as? NSNumber)?.doubleValue, width > 0,
              let height = (result["height"] as? NSNumber)?.doubleValue, height > 0
        else { return .failed("Unknown error") }
        let size = CGSize(width: width, height: height)
        let image = try await snapshot(webView, size: size, scale: key.scale)
        guard generation == self.generation else { throw WebViewLost() }
        return .rendered(MermaidDiagram(
            svg: svg,
            size: size,
            image: image,
            title: (result["title"] as? String) ?? "",
            summary: (result["description"] as? String) ?? "",
            type: (result["type"] as? String) ?? ""
        ))
    }

    private func snapshot(_ webView: WKWebView, size: CGSize, scale: CGFloat) async throws -> UIImage {
        let factor = min(1, Self.maxImagePixels / (max(size.width, size.height) * scale))
        webView.frame = CGRect(origin: .zero, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
        // Lays the page out at the new size. A web view outside a window
        // gets no animation frames, so the snapshot itself does the paint.
        _ = try await webView.callAsyncJavaScript("return document.body.getBoundingClientRect().height", contentWorld: .page)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: size)
        configuration.snapshotWidth = NSNumber(value: Double(size.width * factor))
        configuration.afterScreenUpdates = true
        let image = try await webView.takeSnapshot(configuration: configuration)
        // A capped snapshot has fewer pixels; its scale makes it lay out at
        // the diagram's natural size in points all the same.
        guard let cgImage = image.cgImage else { return image }
        return UIImage(cgImage: cgImage, scale: CGFloat(cgImage.width) / size.width, orientation: .up)
    }

    private func loadedWebView() async throws -> WKWebView {
        if let webView, pageReady == nil { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        configuration.userContentController.add(try await Self.ruleList())
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 400), configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.navigationDelegate = self
        self.webView = webView
        let generation = generation
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pageReady = continuation
            webView.loadFileURL(Self.resources.appending(path: "render.html"), allowingReadAccessTo: Self.resources)
        }
        for (face, weight) in [(CoderFonts.Face.uiRegular, "400"), (.uiMedium, "500"), (.uiSemibold, "600")] {
            guard let url = CoderFonts.fileURL(face), let data = try? Data(contentsOf: url) else { continue }
            _ = try await webView.callAsyncJavaScript(
                "await coderLoadFont(family, weight, data)",
                arguments: ["family": "Geist", "weight": weight, "data": data.base64EncodedString()],
                contentWorld: .page
            )
        }
        guard generation == self.generation else { throw WebViewLost() }
        return webView
    }

    private func dropWebView() {
        generation += 1
        idleTimer?.cancel()
        idleTimer = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        pageReady?.resume(throwing: WebViewLost())
        pageReady = nil
    }

    private func scheduleIdleRelease() {
        idleTimer?.cancel()
        let delay = idleRelease
        idleTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.inflight.isEmpty else { return }
            self.dropWebView()
        }
    }

    /// Blocks every load except the bundled page and its script. This is a
    /// second wall behind DOMPurify and the image node check: a diagram can
    /// never reach the network or another file.
    public static func ruleList() async throws -> WKContentRuleList {
        if let compiled = compiledRuleList { return compiled }
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        for file in ["render.html", "mermaid.js"] {
            rules.append([
                "trigger": ["url-filter": "^" + literalPattern(resources.appending(path: file).absoluteString) + "$"],
                "action": ["type": "ignore-previous-rules"],
            ])
        }
        let rulesJSON = String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "com.coder.ios.mermaid", encodedContentRuleList: rulesJSON
        ) else { throw WebViewLost() }
        compiledRuleList = list
        return list
    }

    private static var compiledRuleList: WKContentRuleList?

    /// The lightbox page for a sanitized SVG: no script, nothing to load but
    /// the app's font, the diagram fitted to the screen as the web fits it to
    /// 90vw by 85vh (`MermaidDiagram.tsx:209-223`), and pinch zoom.
    public static func previewPage(svg: String, size: CGSize) -> String {
        let fonts = [(CoderFonts.Face.uiRegular, 400), (.uiMedium, 500), (.uiSemibold, 600)].compactMap { face, weight -> String? in
            guard let url = CoderFonts.fileURL(face), let data = try? Data(contentsOf: url) else { return nil }
            return "@font-face { font-family: Geist; font-weight: \(weight); src: url(data:font/ttf;base64,\(data.base64EncodedString())); }"
        }
        let ratio = size.height > 0 ? size.width / size.height : 1
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=8, user-scalable=yes">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; font-src data:">
        <style>
        \(fonts.joined(separator: "\n"))
        html, body { margin: 0; height: 100%; background: transparent; }
        body { display: flex; align-items: center; justify-content: center; font-family: Geist, sans-serif; font-size: 16px; }
        svg { display: block; box-sizing: border-box; padding: 24px; max-width: none !important; height: auto;
              width: min(100vw, calc((100vh - 48px) * \(ratio) + 48px)); }
        </style>
        </head>
        <body>\(svg)</body>
        </html>
        """
    }

    /// `text` as a content rule `url-filter` that matches only itself.
    static func literalPattern(_ text: String) -> String {
        var pattern = ""
        for character in text {
            if "\\^$.*+?()[]{}|".contains(character) { pattern.append("\\") }
            pattern.append(character)
        }
        return pattern
    }

    /// Runs `script` in the renderer's page, for tests.
    func evaluateForTesting(_ script: String) async throws -> Any? {
        try await loadedWebView().callAsyncJavaScript(script, contentWorld: .page)
    }

    /// Simulates the web content process dying, for tests. Returns the
    /// dropped web view, whose page keeps running.
    func simulateWebContentTermination() -> WKWebView? {
        guard let webView else { return nil }
        webViewWebContentProcessDidTerminate(webView)
        return webView
    }
}

extension MermaidRenderer: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Only the first load of the bundled page; never a link or a redirect.
        guard pageReady != nil, navigationAction.request.url == Self.resources.appending(path: "render.html") else { return .cancel }
        return .allow
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady?.resume()
        pageReady = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageReady?.resume(throwing: error)
        pageReady = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageReady?.resume(throwing: error)
        pageReady = nil
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        dropWebView()
    }
}
#endif
