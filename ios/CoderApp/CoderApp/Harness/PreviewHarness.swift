#if DEBUG
import CoderAPI
import CoderModels
import CoderRealtime
import ConversationFeature
import DesignKit
import Foundation
import Network
import PanelFeature
import SwiftUI

/// `open_preview` cards (`OpenPreviewTool.tsx`) and the panel's Preview
/// tabs, which frame a page a loopback server serves as a signed-out
/// preview host would.
@MainActor
enum PreviewHarness {
    nonisolated static let screenIDs = [
        "Debug-Tool-OpenPreview",
        "Debug-Tool-OpenPreview-NonOwner",
        "Debug-OpenPreview-Panel",
        "Debug-OpenPreview-PanelTwo",
        "Debug-OpenPreview-PanelError",
        "Debug-OpenPreview-PanelOffline",
        "Debug-OpenPreview-PanelMedium",
        "Debug-OpenPreview-Restore",
        "Debug-OpenPreview-PanelReopen",
        "Debug-OpenPreview-PanelLive",
    ]

    static func screen(_ id: String) -> AnyView? {
        let owner = ToolPreviewAccess(workspaceID: workspaceID, agentName: "main")
        switch id {
        case "Debug-Tool-OpenPreview":
            return AnyView(PreviewHarnessScreen(access: owner))
        case "Debug-Tool-OpenPreview-NonOwner":
            let reader = ToolPreviewAccess(
                workspaceID: workspaceID, agentName: "main", unavailableReason: "Only the workspace owner can open this preview."
            )
            return AnyView(PreviewHarnessScreen(access: reader))
        case "Debug-OpenPreview-Panel":
            return AnyView(PreviewHarnessScreen(access: owner, start: .one))
        case "Debug-OpenPreview-PanelTwo":
            return AnyView(PreviewHarnessScreen(access: owner, start: .two))
        case "Debug-OpenPreview-PanelError":
            return AnyView(PreviewHarnessScreen(access: owner, start: .one, addressFails: true))
        case "Debug-OpenPreview-PanelOffline":
            return AnyView(PreviewHarnessScreen(access: owner, start: .one, agentStatus: "disconnected"))
        case "Debug-OpenPreview-PanelMedium":
            return AnyView(PreviewHarnessScreen(access: owner, start: .fromMediumSheet))
        case "Debug-OpenPreview-Restore":
            return AnyView(PreviewHarnessScreen(access: owner, start: .restore))
        case "Debug-OpenPreview-PanelReopen":
            return AnyView(PreviewHarnessScreen(access: owner, start: .reopen))
        case "Debug-OpenPreview-PanelLive":
            return AnyView(PreviewHarnessScreen(access: owner, start: .live))
        default:
            return nil
        }
    }

    /// The panel fixture's workspace, so its previews belong to the chat.
    static let workspaceID = AgentsHarness.workspaceID

    static let target = AppPreviewTarget(
        id: "pv2", title: "Docs site", workspaceID: workspaceID, agentName: "main", slug: "preview--docs", urlPath: "/guide"
    )

    static let apiTarget = AppPreviewTarget(
        id: "pv4", title: "API reference", workspaceID: workspaceID, agentName: "main", slug: "preview--docs", urlPath: "/api"
    )

    /// Preparing, ready, failed, and a preview another workspace published.
    static func model() -> ConversationModel {
        let now = Date()
        let n = 63
        let chat = AgentsHarness.chat(n, "Preview the docs site", status: "running", ago: 10, now: now, extra: ["workspace_id": workspaceID])
        func result(_ id: String, workspace: String) -> [String: Any] {
            [
                "type": "tool-result", "tool_call_id": id, "tool_name": "open_preview",
                "result": [
                    "title": "Docs site", "workspace_id": workspace, "agent_name": "main",
                    "preview_slug": "preview--docs", "url_path": "/guide",
                ],
            ]
        }
        func call(_ id: String, _ title: String) -> [String: Any] {
            ["type": "tool-call", "tool_call_id": id, "tool_name": "open_preview", "args": ["port": 3000, "title": title]]
        }
        let history: [[String: Any]] = [
            ToolMediaHarness.message(n, 1, "user", now, -300, [["type": "text", "text": "Start the docs site and show it to me."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -290, [
                ["type": "text", "text": "The dev server is up on port 3000."],
                call("pv1", "Storybook"),
            ]),
            ToolMediaHarness.message(n, 3, "tool", now, -288, [[
                "type": "tool-result", "tool_call_id": "pv1", "tool_name": "open_preview", "is_error": true,
                "result": ["error": "Nothing is listening on port 6006."],
            ]]),
            ToolMediaHarness.message(n, 4, "assistant", now, -280, [call("pv2", "Docs site")]),
            ToolMediaHarness.message(n, 5, "tool", now, -278, [result("pv2", workspace: workspaceID)]),
            ToolMediaHarness.message(n, 6, "assistant", now, -270, [call("pv3", "Docs site")]),
            ToolMediaHarness.message(n, 7, "tool", now, -268, [result("pv3", workspace: "6f1c2a0e-0000-4000-8000-00000000c099")]),
            ToolMediaHarness.message(n, 8, "assistant", now, -20, [
                ["type": "text", "text": "Opening the API reference too."],
                call("pv4", "API reference"),
            ]),
        ]
        return ToolMediaHarness.model(n, chat, history)
    }

    /// Every state of the auto-refresh switch, 5 s each, then a last reload.
    nonisolated private static func watch() -> AsyncStream<RealtimeEvent> {
        AsyncStream { continuation in
            let task = Task {
                func send(_ revision: String, truncated: Bool = false) {
                    continuation.yield(.frame(.text(#"{"revision":"\#(revision)","truncated":\#(truncated)}"#)))
                }
                continuation.yield(.open)
                send("a")
                try await Task.sleep(for: .seconds(5))
                send("b", truncated: true)
                try await Task.sleep(for: .seconds(5))
                continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 5000, retryingAt: Date() + 5)))
                try await Task.sleep(for: .seconds(5))
                continuation.yield(.open)
                send("c")
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func preview(_ target: AppPreviewTarget, addressFails: Bool, isWatched: Bool) -> AppPreviewModel {
        let service = AppPreviewService(
            address: { _, request in
                if addressFails {
                    throw APIError.http(status: 404, response: APIErrorResponse(
                        message: "Preview not found.",
                        detail: "No preview named \"\(request.previewSlug)\" is listening on agent \"\(request.agentName)\"."
                    ), body: nil)
                }
                let port = try await HarnessPreviewHost.port()
                return address(port: port, path: request.urlPath ?? "/", query: nil)
            },
            signIn: { _, request in
                print("DBG preview sign-in \(request.previewSlug)")
                fflush(stdout)
                let port = try await HarnessPreviewHost.port()
                return address(port: port, path: request.urlPath ?? "/", query: "coder_signin=demo")
            },
            watch: { _, _ in isWatched ? watch() : AsyncStream { $0.finish() } }
        )
        return AppPreviewModel(
            target: target,
            service: service,
            deploymentURL: URL(string: "http://127.0.0.1:\(HarnessPreviewHost.preferredPort)")!,
            dataStoreID: AppPreviewDataStore.identifier(deployment: "harness", userID: "harness"),
            keepsWebView: true
        )
    }

    /// The panel fixture with previews on. `restores` keeps its tabs in
    /// `UserDefaults`, so a relaunch shows them again.
    static func panel(addressFails: Bool, agentStatus: String, restores: Bool, isWatched: Bool) -> ChatPanelModel {
        let panel = PanelHarness.panel(agentStatus: agentStatus, preferences: restores ? .userDefaults : nil)
        panel.previewSupport = PanelPreviewSupport(isEnabled: { true }) { target in
            print("DBG preview tab \(target.title)")
            fflush(stdout)
            return preview(target, addressFails: addressFails, isWatched: isWatched)
        }
        return panel
    }

    /// The preview on `localhost`, a different origin from the wrapper's
    /// `127.0.0.1` as a preview host is from the dashboard.
    nonisolated private static func address(port: UInt16, path: String, query: String?) -> AppPreviewSignInResponse {
        let origin = "http://localhost:\(port)"
        return AppPreviewSignInResponse(
            url: origin + path + (query.map { "?\($0)" } ?? ""),
            origin: origin,
            sandbox: "allow-scripts allow-same-origin allow-forms allow-modals allow-downloads"
        )
    }
}

/// The transcript with its panel, in the regular shell or the compact
/// tab bar. "Open preview" opens the panel on the preview's tab.
private struct PreviewHarnessScreen: View {
    enum Start {
        case none, one, two
        /// The compact sheet open at medium on Summary, then a preview
        /// opens.
        case fromMediumSheet
        /// Opens two previews unless the saved tabs bring them back.
        case restore
        /// The agent publishes a preview, which opens by itself beside the
        /// chat. On a phone it does not, so the user opens it.
        case live
        /// Opens the docs, then the same call again 12 s later, time to
        /// change the page by hand.
        case reopen
    }

    let access: ToolPreviewAccess
    let start: Start
    @State private var conversation: ConversationModel
    @State private var composer: ComposerModel
    @State private var bridge: ComposerPanelBridge
    @State private var panel: ChatPanelModel
    @State private var path = [0]
    private let regular: HarnessRegular
    @Environment(\.shellLayout) private var layout

    init(access: ToolPreviewAccess, start: Start = .none, addressFails: Bool = false, agentStatus: String = "connected") {
        self.access = access
        self.start = start
        var context = ConversationHarness.context
        context.previewAccess = access
        let conversation = PreviewHarness.model()
        let composer = ConversationHarness.composer(for: conversation)
        let panel = PreviewHarness.panel(addressFails: addressFails, agentStatus: agentStatus, restores: start == .restore, isWatched: start == .live)
        _conversation = State(initialValue: conversation)
        _composer = State(initialValue: composer)
        _bridge = State(initialValue: ComposerPanelBridge(composer: composer))
        _panel = State(initialValue: panel)
        regular = HarnessRegular(
            variant: .chats, conversation: conversation, composer: composer, context: context, workspaceName: "coder-dev-jordan", panel: panel
        )
        UserDefaults.standard.set(start == .fromMediumSheet, forKey: PanelPreference.openKey)
    }

    var body: some View {
        Group {
            if layout == .regular {
                regular
            } else {
                compact
            }
        }
        .environment(\.openToolPreview, OpenToolPreviewAction { [panel] target in
            print("DBG open preview \(target.slug)")
            fflush(stdout)
            panel.openPreview(target)
        })
        .task { await open() }
    }

    private var compact: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack(path: $path) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in
                            ConversationWithPanel(
                                panel: panel,
                                bridge: bridge,
                                opensSheet: start == .fromMediumSheet,
                                detent: start == .fromMediumSheet ? .medium : .large
                            ) { isPanelOpen in
                                ConversationView(
                                    model: conversation, composer: composer, attachments: nil, context: context,
                                    workspaceName: panel.workspaceName,
                                    workspaceMenu: conversationWorkspaceMenu(panel: panel, isPanelOpen: isPanelOpen) { _ in },
                                    isPanelOpen: isPanelOpen
                                )
                            }
                        }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
    }

    private var context: ToolPresentationContext {
        var context = ConversationHarness.context
        context.previewAccess = access
        return context
    }

    private func open() async {
        // After the pushed conversation, whose panel host opens the panel.
        try? await Task.sleep(for: .seconds(1))
        switch start {
        case .none:
            break
        case .one:
            panel.openPreview(PreviewHarness.target)
        case .two:
            panel.openPreview(PreviewHarness.target)
            panel.openPreview(PreviewHarness.apiTarget)
            try? await Task.sleep(for: .milliseconds(300))
            panel.selectPreview(panel.previews.first?.id ?? "")
        case .fromMediumSheet:
            panel.tab = .summary
            try? await Task.sleep(for: .seconds(3))
            panel.openPreview(PreviewHarness.target)
        case .live:
            panel.openLivePreviews([PreviewHarness.target])
            print("DBG opened by itself: \(!panel.previews.isEmpty)")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(2))
            if layout == .regular { panel.tab = .preview } else { panel.openPreview(PreviewHarness.target) }
        case .reopen:
            panel.openPreview(PreviewHarness.target)
            try? await Task.sleep(for: .seconds(12))
            print("DBG reopen \(PreviewHarness.target.title)")
            fflush(stdout)
            panel.openPreview(PreviewHarness.target)
        case .restore:
            let saved = UserDefaults.standard.string(forKey: "agents.right-panel-tabs.\(panel.chatID)") ?? ""
            if saved.contains(#""kind":"preview""#) {
                print("DBG restored \(saved)")
                fflush(stdout)
                UserDefaults.standard.set(true, forKey: PanelPreference.openKey)
            } else {
                panel.openPreview(PreviewHarness.target)
                panel.openPreview(PreviewHarness.apiTarget)
            }
        }
    }
}

/// A preview host on loopback: without a sign-in token its page asks the
/// wrapper to sign in, as coderd's signed-out page does; with one it serves
/// the docs page.
private final class HarnessPreviewHost: @unchecked Sendable {
    nonisolated static let preferredPort: UInt16 = 47613
    private static let shared = HarnessPreviewHost()
    private let lock = NSLock()
    private var listener: NWListener?
    private var waiters: [CheckedContinuation<UInt16, any Error>] = []
    private var readyPort: UInt16?
    /// The session cookie of a real host, which a reload keeps.
    private var isSignedIn = false

    static func port() async throws -> UInt16 {
        try await shared.start()
    }

    private func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let ready: UInt16? = lock.withLock {
                if let readyPort { return readyPort }
                waiters.append(continuation)
                return nil
            }
            if let ready { return continuation.resume(returning: ready) }
            lock.withLock {
                guard listener == nil else { return }
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.preferredPort)!)
                guard let listener = try? NWListener(using: parameters) else { return }
                self.listener = listener
                listener.stateUpdateHandler = { [weak self] state in self?.update(state) }
                listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
                listener.start(queue: .global())
            }
        }
    }

    private func update(_ state: NWListener.State) {
        let resumed: ([CheckedContinuation<UInt16, any Error>], Result<UInt16, any Error>)? = lock.withLock {
            switch state {
            case .ready:
                guard let port = listener?.port?.rawValue else { return nil }
                readyPort = port
                defer { waiters = [] }
                return (waiters, .success(port))
            case .failed(let error):
                listener = nil
                defer { waiters = [] }
                return (waiters, .failure(error))
            default:
                return nil
            }
        }
        guard let (waiters, result) = resumed else { return }
        for waiter in waiters { waiter.resume(with: result) }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
            let head = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let isSignedIn = self.lock.withLock {
                if target.contains("coder_signin=") { self.isSignedIn = true }
                return self.isSignedIn
            }
            let body = isSignedIn ? Self.docsPage : Self.signedOutPage
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static let signedOutPage = """
    <!doctype html><script>window.top.postMessage("coder-preview-sign-in-needed", "http://127.0.0.1:\(preferredPort)")</script>
    """

    private static let docsPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>
    body{margin:0;font:16px -apple-system,system-ui,sans-serif;color:#1d2433;background:#fff}
    header{display:flex;align-items:center;gap:10px;padding:14px 20px;border-bottom:1px solid #e3e6ec}
    header b{font-size:17px} header span{margin-left:auto;color:#6b7385;font-size:14px}
    main{max-width:720px;margin:0 auto;padding:24px 20px}
    h1{font-size:28px;margin:0 0 8px} p{line-height:1.55;color:#3a4254}
    code{background:#f2f4f7;padding:2px 6px;border-radius:4px;font-size:14px}
    .card{border:1px solid #e3e6ec;border-radius:10px;padding:14px 16px;margin-top:16px}
    .card b{display:block;margin-bottom:4px}
    </style></head><body>
    <header><b>Acme Docs</b><span>v2.4</span></header>
    <main><h1>Getting started</h1>
    <p>Install the CLI, sign in, and deploy your first service in a few minutes.</p>
    <div class="card"><b>Install</b><code>brew install acme</code></div>
    <div class="card"><b>Sign in</b><code>acme login</code></div>
    <div class="card"><b>Deploy</b><code>acme deploy --env staging</code></div>
    <details class="card"><summary><b style="display:inline">Troubleshooting</b></summary>
    <p>Run <code>acme doctor</code> and send its report to support.</p></details>
    </main></body></html>
    """
}
#endif
