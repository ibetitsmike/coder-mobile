import Foundation
import UIKit
@preconcurrency import WebKit

/// Draws icons the system image decoders cannot: an SVG, or an image with
/// one of the web's dark-theme CSS filters (`theme/externalImages.ts`).
@MainActor
public protocol IconRasterizing: AnyObject {
    /// A `RemoteIconStore.maxPixelSize` square image of `data`.
    func rasterize(_ data: Data, mimeType: String, filter: String?) async -> IconRaster
}

public enum IconRaster: Equatable, Sendable {
    case image(UIImage)
    /// The data does not decode or is too big.
    case invalid
    /// The render ran out of time or lost its page; the data may be fine.
    case retry
}

/// Draws an icon the way a browser's `<img>` does, in one offscreen
/// `WKWebView`. The image goes in as a data URL, so an SVG's scripts never
/// run and its links never load; the page's Content-Security-Policy and a
/// block-everything content rule list stop any other request.
///
/// Icons render one at a time, in the order asked. The web view is
/// released after a minute without work, on a memory warning and when the
/// app enters the background; the next icon makes a new one.
@MainActor
public final class SVGRasterizer: NSObject, IconRasterizing {
    public static let shared = SVGRasterizer()

    /// The largest icon file drawn; bigger ones keep the letter tile.
    public nonisolated static let maxBytes = 512 * 1024
    /// Per icon, once the page is up.
    var timeout: Duration = .seconds(5)
    /// For starting the web content process and loading the page, which a
    /// cold start or a busy device can stretch well past `timeout`.
    var warmUpTimeout: Duration = .seconds(20)
    var idleRelease: Duration = .seconds(60)
    /// Holds a new page back from ready, for tests.
    var pageLoadDelay: Duration?
    /// The page's side in points. Snapshots are redrawn at
    /// `RemoteIconStore.maxPixelSize`, so this only needs enough pixels at
    /// 2x.
    private static let side: CGFloat = 80

    private var webView: WKWebView?
    private var pageReady: CheckedContinuation<Void, Error>?
    private var tail: Task<Void, Never>?
    private var pending = 0
    private var idleTimer: Task<Void, Never>?
    /// Bumped whenever the web view is dropped, so a render that was using
    /// it knows its result is gone.
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.release() }
            })
        }
    }

    var isHoldingWebView: Bool { webView != nil }

    public func rasterize(_ data: Data, mimeType: String, filter: String?) async -> IconRaster {
        guard data.count <= Self.maxBytes else { return .invalid }
        let previous = tail
        pending += 1
        let task = Task { @MainActor in
            await previous?.value
            let source = await Task.detached(priority: .utility) {
                "data:\(mimeType);base64,\(data.base64EncodedString())"
            }.value
            return await self.renderNow(source: source, filter: filter ?? "")
        }
        tail = Task { _ = await task.value }
        let result = await task.value
        pending -= 1
        return result
    }

    /// Drops the web view; the next icon loads a new one.
    public func release() {
        dropWebView()
    }

    private func renderNow(source: String, filter: String) async -> IconRaster {
        idleTimer?.cancel()
        defer { scheduleIdleRelease() }
        guard case .finished = await withTimeout(warmUpTimeout, { _ = try await self.loadedWebView() }),
              case .finished(let image) = await withTimeout(timeout, { try await self.attempt(source: source, filter: filter) })
        else {
            // A hung or dead page cannot be trusted with the next icon.
            dropWebView()
            return .retry
        }
        return image.map(IconRaster.image) ?? .invalid
    }

    private enum AttemptResult<Value: Sendable> {
        case finished(Value)
        case failed
    }

    /// Races `work` against `timeout` without waiting for the loser: a
    /// hung page may never answer.
    private func withTimeout<Value: Sendable>(
        _ timeout: Duration,
        _ work: @escaping @MainActor () async throws -> Value
    ) async -> AttemptResult<Value> {
        let once = ResumeOnce<Value>()
        return await withCheckedContinuation { (continuation: CheckedContinuation<AttemptResult<Value>, Never>) in
            once.continuation = continuation
            let worker = Task { @MainActor in
                let result: AttemptResult<Value>
                do { result = .finished(try await work()) } catch { result = .failed }
                once.resume(result)
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                worker.cancel()
                once.resume(.failed)
            }
        }
    }

    @MainActor
    private final class ResumeOnce<Value: Sendable> {
        var continuation: CheckedContinuation<AttemptResult<Value>, Never>?
        func resume(_ result: AttemptResult<Value>) {
            continuation?.resume(returning: result)
            continuation = nil
        }
    }

    private struct WebViewLost: Error {}

    private func attempt(source: String, filter: String) async throws -> UIImage? {
        let webView = try await loadedWebView()
        let generation = generation
        let decoded = try await webView.callAsyncJavaScript(
            "return await coderRasterize(source, filter)",
            arguments: ["source": source, "filter": filter],
            contentWorld: .page
        )
        guard generation == self.generation else { throw WebViewLost() }
        guard (decoded as? Bool) == true else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        configuration.afterScreenUpdates = true
        let snapshot = try await webView.takeSnapshot(configuration: configuration)
        guard generation == self.generation else { throw WebViewLost() }
        let pixels = CGFloat(RemoteIconStore.maxPixelSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).image { _ in
            snapshot.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        }
    }

    private func loadedWebView() async throws -> WKWebView {
        if let webView, pageReady == nil { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        configuration.userContentController.add(try await Self.ruleList())
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side), configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.navigationDelegate = self
        self.webView = webView
        let generation = generation
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pageReady = continuation
            webView.loadHTMLString(Self.page, baseURL: nil)
        }
        // Script from the app, which the page's policy does not cover.
        _ = try await webView.callAsyncJavaScript("""
            globalThis.coderRasterize = async (source, filter) => {
                const image = document.getElementById("icon");
                image.style.filter = filter;
                image.src = source;
                try { await image.decode(); } catch { return false; }
                document.body.getBoundingClientRect();
                return true;
            };
            """, contentWorld: .page)
        if let pageLoadDelay { try await Task.sleep(for: pageLoadDelay) }
        guard generation == self.generation else { throw WebViewLost() }
        return webView
    }

    static let page = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>
        html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; background: transparent; }
        img { display: block; width: 100vw; height: 100vh; object-fit: contain; }
        </style>
        </head>
        <body><img id="icon" alt=""></body>
        </html>
        """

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
            guard !Task.isCancelled, let self, self.pending == 0 else { return }
            self.dropWebView()
        }
    }

    /// Blocks every load but the page itself and the icon's data URL: a
    /// second wall behind the Content-Security-Policy.
    static func ruleList() async throws -> WKContentRuleList {
        if let compiled = compiledRuleList { return compiled }
        let rules: [[String: Any]] = [
            ["trigger": ["url-filter": ".*"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^data:image/"], "action": ["type": "ignore-previous-rules"]],
        ]
        let rulesJSON = String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "com.coder.ios.icons", encodedContentRuleList: rulesJSON
        ) else { throw WebViewLost() }
        compiledRuleList = list
        return list
    }

    private static var compiledRuleList: WKContentRuleList?

    /// Runs `script` in the rasterizer's page, for tests.
    func evaluateForTesting(_ script: String) async throws -> Any? {
        try await loadedWebView().callAsyncJavaScript(script, contentWorld: .page)
    }
}

extension SVGRasterizer: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Only the first load of the page; never a link or a redirect.
        guard pageReady != nil, navigationAction.request.url?.absoluteString == "about:blank" else { return .cancel }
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
