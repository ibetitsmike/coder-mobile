#if canImport(UIKit)
import Foundation
import Network
import Testing
import WebKit
@testable import DiagramKit

/// A loopback HTTP server that counts the connections it gets.
final class CountingServer: @unchecked Sendable {
    private final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var value = 0
    }

    private let listener: NWListener
    private let counter = Counter()
    let port: UInt16

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let counter = counter
        listener.newConnectionHandler = { connection in
            counter.lock.withLock { counter.value += 1 }
            connection.start(queue: .global())
            let response = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port?.rawValue { continuation.yield(port); continuation.finish() }
            }
        }
        listener.start(queue: .global())
        var iterator = ready.makeAsyncIterator()
        port = await iterator.next() ?? 0
        self.listener = listener
    }

    var count: Int { counter.lock.withLock { counter.value } }

    deinit { listener.cancel() }
}

@MainActor
@Suite(.serialized)
struct MermaidNetworkTests {
    /// The control: an ordinary web view does reach the server, so a zero
    /// below means the renderer blocked the load.
    @Test func anOrdinaryWebViewReachesTheServer() async throws {
        let server = try await CountingServer()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        webView.loadHTMLString("<img src=\"http://127.0.0.1:\(server.port)/control.png\">", baseURL: nil)
        try await waitUntil { server.count > 0 }
        #expect(server.count > 0)
    }

    /// The rule list on its own, without the page's Content-Security-Policy.
    @Test func theRuleListAloneBlocksLoads() async throws {
        let server = try await CountingServer()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(try await MermaidRenderer.ruleList())
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100), configuration: configuration)
        let base = "http://127.0.0.1:\(server.port)"
        webView.loadHTMLString("<img src=\"\(base)/img.png\"><link rel=stylesheet href=\"\(base)/x.css\"><script>fetch('\(base)/fetch')</script>", baseURL: nil)
        try await Task.sleep(for: .seconds(2))
        #expect(server.count == 0)
    }

    /// The preview's page, with the SVG naming the server everywhere a load
    /// could start, in a web view set up as the preview sets up its own.
    @Test func thePreviewPageMakesNoRequests() async throws {
        let server = try await CountingServer()
        let base = "http://127.0.0.1:\(server.port)"
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.userContentController.add(try await MermaidRenderer.ruleList())
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: configuration)
        let svg = "<svg viewBox=\"0 0 10 10\"><style>rect { fill: url(\(base)/fill) }</style><image href=\"\(base)/image.png\"/><use href=\"\(base)/use.svg#a\"/></svg>"
        webView.loadHTMLString(MermaidRenderer.previewPage(svg: svg, size: CGSize(width: 10, height: 10)), baseURL: nil)
        try await Task.sleep(for: .seconds(2))
        #expect(server.count == 0)
    }

    @Test func diagramsMakeNoRequests() async throws {
        let server = try await CountingServer()
        let base = "http://127.0.0.1:\(server.port)"
        let sources = [
            "flowchart LR\n  A --> B\n  click A href \"\(base)/click\"\n  click B call fetch(\"\(base)/call\")",
            "flowchart LR\n  A[\"<img src='\(base)/label.png'>\"] --> B[\"<a href='\(base)/a'>link</a>\"]",
            "flowchart LR\n  A@{ img: \"\(base)/node.png\", label: \"x\" }",
            "%%{init: {\"securityLevel\": \"loose\", \"themeCSS\": \"svg { background: url(\(base)/css.png) }\", \"fontFamily\": \"x; src: url(\(base)/font)\"}}%%\nflowchart LR\n  A[\"<img src='\(base)/loose.png'>\"] --> B",
            "flowchart LR\n  A[\"`![x](\(base)/markdown.png)`\"] --> B",
            "sequenceDiagram\n  link Alice: Site @ \(base)/link\n  Alice->>Bob: hi",
        ]
        // A render that stopped would prove nothing about its loads.
        let renderer = patientRenderer()
        for source in sources {
            #expect(await renderer.render(source, scale: 2, isDark: true) != .stopped)
        }
        // The page itself cannot fetch either.
        _ = try? await renderer.evaluateForTesting("await fetch('\(base)/fetch'); return 1")
        _ = try? await renderer.evaluateForTesting("const i = new Image(); i.src = '\(base)/image'; await new Promise((r) => setTimeout(r, 500)); return 1")
        try await Task.sleep(for: .seconds(1))
        #expect(server.count == 0)
    }
}
#endif
