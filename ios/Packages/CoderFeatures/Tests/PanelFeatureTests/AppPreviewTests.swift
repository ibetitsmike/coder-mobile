import CoderAPI
import CoderModels
import Foundation
import Network
import Testing
import WebKit
@testable import PanelFeature

private let target = AppPreviewTarget(
    id: "t1", title: "Docs", workspaceID: "ws-1", agentName: "main", slug: "preview--docs", urlPath: "/guide"
)
private let sandbox = "allow-scripts allow-same-origin allow-forms allow-modals allow-downloads"
private let address = AppPreviewSignInResponse(
    url: "https://preview--docs.apps.example.com:8443/guide", origin: "https://preview--docs.apps.example.com:8443", sandbox: sandbox
)
private let signedIn = AppPreviewSignInResponse(
    url: "https://preview--docs.apps.example.com:8443/guide?coder_signin=abc", origin: address.origin, sandbox: sandbox
)

private func failure(_ message: String) -> APIError {
    .http(status: 400, response: APIErrorResponse(message: message), body: nil)
}

/// What the fake endpoints were asked, and what they answer next.
private final class Endpoints: @unchecked Sendable {
    private let lock = NSLock()
    private var addressResults: [Result<AppPreviewSignInResponse, APIError>]
    private var signInResults: [Result<AppPreviewSignInResponse, APIError>]
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var calls: [String] = []
    var holdsSignIn = false

    init(
        address: [Result<AppPreviewSignInResponse, APIError>] = [.success(address)],
        signIn: [Result<AppPreviewSignInResponse, APIError>] = [.success(signedIn)]
    ) {
        addressResults = address
        signInResults = signIn
    }

    var recorded: [String] { lock.withLock { calls } }
    var isHoldingSignIn: Bool { lock.withLock { gate != nil } }

    func release() {
        lock.withLock { gate }?.resume()
        lock.withLock { gate = nil }
    }

    var service: AppPreviewService {
        AppPreviewService(
            address: { workspaceID, request in
                try self.next("address \(workspaceID) \(request.previewSlug) \(request.urlPath ?? "")", \.addressResults).get()
            },
            signIn: { workspaceID, request in
                if self.lock.withLock({ self.holdsSignIn }) {
                    await withCheckedContinuation { continuation in self.lock.withLock { self.gate = continuation } }
                }
                return try self.next("sign-in \(workspaceID) \(request.previewSlug) \(request.urlPath ?? "")", \.signInResults).get()
            }
        )
    }

    private func next(
        _ call: String, _ results: ReferenceWritableKeyPath<Endpoints, [Result<AppPreviewSignInResponse, APIError>]>
    ) -> Result<AppPreviewSignInResponse, APIError> {
        lock.withLock {
            calls.append(call)
            return self[keyPath: results].count > 1 ? self[keyPath: results].removeFirst() : self[keyPath: results][0]
        }
    }
}

@MainActor
@Suite("App preview")
struct AppPreviewTests {
    private func model(_ endpoints: Endpoints) -> AppPreviewModel {
        AppPreviewModel(
            target: target,
            service: endpoints.service,
            deploymentURL: URL(string: "https://coder.example.com")!,
            dataStoreID: UUID()
        )
    }

    @Test("Opening fetches the address and frames it, with the host and port in the header")
    func framesTheAddress() async {
        let endpoints = Endpoints()
        let preview = model(endpoints)
        #expect(preview.phase == .loading)
        #expect(preview.host == nil)
        await preview.load()
        #expect(preview.phase == .frame(address))
        #expect(preview.host == "preview--docs.apps.example.com:8443")
        await preview.load()
        #expect(endpoints.recorded == ["address ws-1 preview--docs /guide"])
    }

    @Test("The sign-in message signs the mount in once, only from the address's origin")
    func signsInOncePerMount() async {
        let endpoints = Endpoints()
        let preview = model(endpoints)
        await preview.load()
        preview.signInNeeded(origin: "https://evil.example.com", mount: 0)
        preview.signInNeeded(origin: address.origin, mount: 1)
        #expect(preview.phase == .frame(address))
        preview.signInNeeded(origin: address.origin, mount: 0)
        #expect(preview.phase == .loading)
        await until { preview.phase == .frame(signedIn) }
        preview.signInNeeded(origin: address.origin, mount: 0)
        #expect(preview.phase == .frame(signedIn))
        #expect(endpoints.recorded == ["address ws-1 preview--docs /guide", "sign-in ws-1 preview--docs /guide"])
    }

    @Test("Reload frames the address again as a new mount that may sign in again")
    func reloadStartsANewMount() async {
        let endpoints = Endpoints()
        let preview = model(endpoints)
        await preview.load()
        preview.signInNeeded(origin: address.origin, mount: 0)
        await until { preview.phase == .frame(signedIn) }
        preview.reload()
        #expect(preview.mount == 1)
        #expect(preview.phase == .frame(address))
        preview.signInNeeded(origin: address.origin, mount: 0)
        #expect(preview.phase == .frame(address))
        preview.signInNeeded(origin: address.origin, mount: 1)
        await until { preview.phase == .frame(signedIn) }
        #expect(endpoints.recorded.filter { $0.hasPrefix("sign-in") }.count == 2)
        #expect(endpoints.recorded.filter { $0.hasPrefix("address") }.count == 1)
    }

    @Test("A sign-in that answers after a reload does not touch the new mount")
    func staleSignIn() async {
        let endpoints = Endpoints()
        endpoints.holdsSignIn = true
        let preview = model(endpoints)
        await preview.load()
        preview.signInNeeded(origin: address.origin, mount: 0)
        await until { endpoints.isHoldingSignIn }
        preview.reload()
        #expect(preview.phase == .frame(address))
        endpoints.release()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(preview.phase == .frame(address))
    }

    @Test("An address error shows inline, and Reload fetches the address again")
    func addressError() async {
        let endpoints = Endpoints(address: [.failure(failure("Agent unreachable")), .success(address)])
        let preview = model(endpoints)
        await preview.load()
        guard case .failed(let error) = preview.phase else { Issue.record("not failed"); return }
        #expect(error.message == "Agent unreachable")
        preview.reload()
        await until { preview.phase == .frame(address) }
        #expect(endpoints.recorded.count == 2)
    }

    @Test("A sign-in error shows inline until Reload")
    func signInError() async {
        let endpoints = Endpoints(signIn: [.failure(failure("Preview not found"))])
        let preview = model(endpoints)
        await preview.load()
        preview.signInNeeded(origin: address.origin, mount: 0)
        await until { if case .failed = preview.phase { true } else { false } }
        guard case .failed(let error) = preview.phase else { return }
        #expect(error.message == "Preview not found")
        preview.reload()
        #expect(preview.phase == .frame(address))
        #expect(endpoints.recorded.filter { $0.hasPrefix("address") }.count == 1)
    }

    @Test("The wrapper keeps the web's CSP and sandboxes the preview's frame")
    func wrapperHTML() {
        let html = AppPreviewWebView.wrapperHTML(
            AppPreviewSignInResponse(url: "https://p.example.com/a?x=1&y=\"2\"", origin: "https://p.example.com", sandbox: sandbox),
            title: "<Docs>"
        )
        #expect(html.contains(
            "content=\"default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; frame-src https://p.example.com\""
        ))
        #expect(html.contains("<iframe src=\"https://p.example.com/a?x=1&amp;y=&quot;2&quot;\" title=\"&lt;Docs&gt;\""))
        #expect(html.contains(" sandbox=\"\(sandbox)\""))
        #expect(!html.contains("<script"))
    }

    // The retry itself needs WebKit's media process, which does not finish
    // a load in a test bundle without an app.
    @Test("The web view plays media inline and retries it in the preview's frame")
    func mediaConfiguration() {
        let webView = AppPreviewWebView.makeWebView(dataStore: .nonPersistent(), coordinator: AppPreviewWebView.Coordinator())
        #expect(webView.configuration.allowsInlineMediaPlayback)
        let script = webView.configuration.userContentController.userScripts.first { $0.source == AppPreviewWebView.mediaRetryScript.source }
        #expect(script?.isForMainFrameOnly == false)
    }

    @Test("Each account has its own preview storage")
    func dataStoreIdentifier() {
        let first = AppPreviewDataStore.identifier(deployment: "https://coder.example.com", userID: "u1")
        #expect(first == AppPreviewDataStore.identifier(deployment: "https://coder.example.com", userID: "u1"))
        #expect(first != AppPreviewDataStore.identifier(deployment: "https://coder.example.com", userID: "u2"))
        #expect(first != AppPreviewDataStore.identifier(deployment: "https://other.example.com", userID: "u1"))
        #expect(first.uuidString.dropFirst(14).first == "8")
    }

    #if canImport(UIKit)
    /// It waits for the message itself, not a fixed time. The first web
    /// view of a run also starts WebKit's processes, about 2 to 3 s here,
    /// and in a test process WebKit cannot raise their priority; on a busy
    /// host the page had not even asked the server after 5 s. The time limit
    /// only ends a run that would never finish.
    @Test("In a web view, the framed preview's sign-in message reaches the app with the preview's origin", .timeLimit(.minutes(1)))
    func hostedSignInMessage() async throws {
        let server = try await PreviewServer.start()
        let coordinator = AppPreviewWebView.Coordinator()
        let webView = AppPreviewWebView.makeWebView(dataStore: .nonPersistent(), coordinator: coordinator)
        webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        let origin = "http://localhost:\(server.port)"
        let (messages, continuation) = AsyncStream.makeStream(of: (origin: String, mount: Int).self)
        AppPreviewWebView.update(
            webView,
            coordinator: coordinator,
            address: AppPreviewSignInResponse(url: "\(origin)/preview", origin: origin, sandbox: sandbox),
            title: "Docs",
            mount: 3,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)/")!
        ) { origin, mount in
            continuation.yield((origin, mount))
        }
        var iterator = messages.makeAsyncIterator()
        let message = await iterator.next()
        #expect(message?.origin == origin)
        #expect(message?.mount == 3)
        #expect(server.paths == ["/preview"])
        withExtendedLifetime(webView) {}
    }
    #endif
}

/// A preview host on loopback whose page asks the wrapper to sign in, as
/// coderd's signed-out preview page does.
private final class PreviewServer: @unchecked Sendable {
    private let lock = NSLock()
    private var requested: [String] = []
    private let listener: NWListener
    private(set) var port: UInt16 = 0

    var paths: [String] { lock.withLock { requested } }

    private init(listener: NWListener) {
        self.listener = listener
    }

    deinit { listener.cancel() }

    static func start() async throws -> PreviewServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try PreviewServer(listener: NWListener(using: parameters))
        let ready = AsyncStream<UInt16> { continuation in
            server.listener.stateUpdateHandler = { [listener = server.listener] state in
                if case .ready = state, let port = listener.port?.rawValue {
                    continuation.yield(port)
                    continuation.finish()
                }
            }
        }
        server.listener.newConnectionHandler = { [weak server] connection in server?.serve(connection) }
        server.listener.start(queue: .global())
        var iterator = ready.makeAsyncIterator()
        server.port = await iterator.next() ?? 0
        return server
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        receiveHead(connection, Data())
    }

    /// Reads until the request's blank line: a read can return part of it.
    private func receiveHead(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let head = received + (data ?? Data())
            guard head.range(of: Data("\r\n\r\n".utf8)) != nil || isComplete || error != nil else {
                return self.receiveHead(connection, head)
            }
            self.respond(connection, head: String(decoding: head, as: UTF8.self))
        }
    }

    private func respond(_ connection: NWConnection, head: String) {
        let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        self.lock.withLock { self.requested.append(path) }
        let body = """
        <p>Signed out</p><script>window.top.postMessage("coder-preview-sign-in-needed", "http://127.0.0.1:\(self.port)")</script>
        """
        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
