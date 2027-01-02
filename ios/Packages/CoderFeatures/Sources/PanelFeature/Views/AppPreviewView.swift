import CoderModels
import DesignKit
import SwiftUI
import WebKit

/// `PreviewPanel` (`RightPanel/PreviewPanel.tsx`): the frame while the
/// agent is connected, else a notice.
struct AppPreviewPane: View {
    let model: AppPreviewModel
    let isAgentConnected: Bool
    var showsHeader = true

    var body: some View {
        Group {
            if isAgentConnected {
                AppPreviewFrameView(model: model, showsHeader: showsHeader)
            } else {
                Text(L10n.string("preview.agentDisconnected"))
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CoderColor.surfacePrimary)
    }
}

/// `PreviewFrame`: the preview's host and Reload over the framed preview,
/// its loading state or its error.
struct AppPreviewFrameView: View {
    let model: AppPreviewModel
    /// Wide windows have the address bar under the page instead.
    var showsHeader = true

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
                Rectangle().fill(CoderColor.border).frame(height: 1)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: ObjectIdentifier(model)) { await model.load() }
        .onChange(of: model.autoRefresh.changes) { model.reload() }
    }

    /// The switch moves under the host where both do not fit in one row.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                host
                Spacer(minLength: 0)
                autoRefreshSwitch
                reloadButton
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    host
                    Spacer(minLength: 0)
                    reloadButton
                }
                autoRefreshSwitch
                    .padding(.trailing, CoderMetrics.space12)
            }
        }
        .padding(.leading, CoderMetrics.space12)
        .padding(.trailing, 4)
        .background(CoderColor.surfacePrimary)
    }

    @ViewBuilder
    private var host: some View {
        if let host = model.host {
            Text(verbatim: host)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private var autoRefreshSwitch: some View {
        @Bindable var autoRefresh = model.autoRefresh
        if autoRefresh.isOffered {
            Toggle(isOn: $autoRefresh.isOn) {
                Text(autoRefresh.label)
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .toggleStyle(.coderSwitch)
            .frame(minHeight: CoderMetrics.touchTarget)
            .help(autoRefresh.help ?? "")
        }
    }

    private var reloadButton: some View {
        Button {
            model.reload()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 15))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string("preview.reload"))
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .accessibilityLabel(L10n.string("preview.loading"))
        case .failed(let error):
            ErrorAlertBox(message: error.message, detail: error.detail, showsWorkspacesLink: error.showsWorkspacesLink)
                .padding(16)
                .frame(maxHeight: .infinity, alignment: .top)
        case .frame(let address):
            AppPreviewWebView(
                address: address,
                title: model.target.title,
                mount: model.mount,
                baseURL: model.deploymentURL,
                dataStoreID: model.dataStoreID,
                slot: model.webViewSlot,
                // Weak: a kept coordinator holds these, and the model holds it.
                onContentProcessTerminated: { [weak model] in model?.reload() }
            ) { [weak model] origin, mount in
                model?.signInNeeded(origin: origin, mount: mount)
            }
        }
    }
}

/// The wrapper page around the preview, as the web's wrapper frame: the
/// deployment's origin, so the preview host's sign-in message reaches it,
/// with the preview in a sandboxed iframe its CSP keeps on the preview's
/// origin.
struct AppPreviewWebView: UIViewRepresentable {
    let address: AppPreviewSignInResponse
    let title: String
    let mount: Int
    let baseURL: URL
    let dataStoreID: UUID
    var slot: AppPreviewWebViewSlot?
    var onContentProcessTerminated: @MainActor () -> Void = {}
    let onSignInNeeded: @MainActor (_ origin: String, _ mount: Int) -> Void

    static let messageName = "coderPreview"

    func makeCoordinator() -> Coordinator { slot?.coordinator ?? Coordinator() }

    /// During a fold SwiftUI has several of these for one kept web view, also some that it never
    /// shows. The last one to enter a window has it.
    final class Container: UIView {
        let webView: WKWebView

        init(_ webView: WKWebView) {
            self.webView = webView
            super.init(frame: webView.bounds)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, webView.superview !== self else { return }
            addSubview(webView)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if webView.superview === self { webView.frame = bounds }
        }
    }

    func makeUIView(context: Context) -> Container {
        Container(webView(context: context))
    }

    private func webView(context: Context) -> WKWebView {
        if let webView = slot?.webView { return webView }
        let webView = Self.makeWebView(dataStore: WKWebsiteDataStore(forIdentifier: dataStoreID), coordinator: context.coordinator)
        if let slot {
            slot.webView = webView
            slot.coordinator = context.coordinator
            context.coordinator.isKept = true
        }
        return webView
    }

    func updateUIView(_ container: Container, context: Context) {
        Self.update(
            container.webView,
            coordinator: context.coordinator,
            address: address,
            title: title,
            mount: mount,
            baseURL: baseURL,
            onSignInNeeded: onSignInNeeded
        )
        context.coordinator.onContentProcessTerminated = onContentProcessTerminated
    }

    static func makeWebView(dataStore: WKWebsiteDataStore, coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        // Without it, iPhone refuses the muted inline autoplay that desktop
        // browsers allow and plays every other video full screen.
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.addUserScript(listenerScript)
        configuration.userContentController.addUserScript(mediaRetryScript)
        configuration.userContentController.add(
            WeakMessageHandler(coordinator), contentWorld: .defaultClient, name: messageName
        )
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.navigationDelegate = coordinator
        return webView
    }

    static func update(
        _ webView: WKWebView,
        coordinator: Coordinator,
        address: AppPreviewSignInResponse,
        title: String,
        mount: Int,
        baseURL: URL,
        onSignInNeeded: @escaping @MainActor (String, Int) -> Void
    ) {
        coordinator.onSignInNeeded = onSignInNeeded
        coordinator.baseURL = baseURL
        let load = Coordinator.Load(address: address, mount: mount)
        guard coordinator.loaded != load else { return }
        coordinator.loaded = load
        webView.loadHTMLString(wrapperHTML(address, title: title), baseURL: baseURL)
    }

    static func dismantleUIView(_ container: Container, coordinator: Coordinator) {
        // A kept web view is shown again later; its model's end frees it.
        guard !coordinator.isKept else { return }
        container.webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    /// `wrapperHTML` (`PreviewFrame.tsx`). The preview's own CSP cannot stop
    /// it navigating to another app, so `frame-src` keeps it on its origin;
    /// `style-src` allows only the inline style that sizes the frame. The
    /// wrapper is the top document here, so the sandbox goes on the preview's
    /// frame itself.
    static func wrapperHTML(_ address: AppPreviewSignInResponse, title: String) -> String {
        let policy = "default-src 'none'; style-src 'unsafe-inline'; frame-src \(address.origin)"
        return [
            "<!doctype html>",
            "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">",
            "<meta http-equiv=\"Content-Security-Policy\" content=\"\(escapeHTML(policy))\">",
            "<iframe src=\"\(escapeHTML(address.url))\" title=\"\(escapeHTML(title))\"",
            " sandbox=\"\(escapeHTML(address.sandbox))\"",
            " referrerpolicy=\"no-referrer\"",
            " style=\"position:fixed;inset:0;width:100%;height:100%;border:0\">",
            "</iframe>",
        ].joined()
    }

    /// The web's `message` listener, in the app's own script world so the
    /// wrapper's CSP needs no `script-src`. Swift checks the origin.
    static let listenerScript = WKUserScript(
        source: """
        addEventListener("message", (event) => {
          if (event.data === "coder-preview-sign-in-needed" && event.source === frames[0]) {
            webkit.messageHandlers.\(messageName).postMessage(event.origin);
          }
        });
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: .defaultClient
    )

    /// Dev servers often send an MP4 as `application/octet-stream`, or
    /// without a length. Chromium plays both; WebKit gives up on them with
    /// its crossed-out play glyph. This loads such a file again as a blob
    /// with the type its first bytes show, which the preview host's CSP
    /// allows (`previewhost.go`).
    static let mediaRetryScript = WKUserScript(
        source: """
        (() => {
          const tried = new WeakMap();
          addEventListener("error", async (event) => {
            const source = event.target;
            const media = source instanceof HTMLSourceElement ? source.parentNode : source;
            if (!(media instanceof HTMLMediaElement) || !source.src) return;
            const address = source.src;
            // Its own blobs share the page's origin and must not be retried.
            const { origin, protocol } = new URL(address);
            if (origin !== location.origin || protocol === "blob:" || tried.get(media) === address) return;
            // The page can choose another file while this one downloads.
            const hasFailed = () => media.networkState === HTMLMediaElement.NETWORK_NO_SOURCE
              && source.src === address && (source === media || (source.parentNode === media && !media.hasAttribute("src")));
            if (!hasFailed()) return;
            tried.set(media, address);
            try {
              const response = await fetch(address);
              if (!response.ok) return;
              const body = await response.blob();
              const head = new Uint8Array(await body.slice(0, 8).arrayBuffer());
              const isMP4 = String.fromCharCode(...head.slice(4)) === "ftyp";
              const isWebM = [0x1a, 0x45, 0xdf, 0xa3].every((byte, index) => head[index] === byte);
              if ((!isMP4 && !isWebM) || !hasFailed()) return;
              const plays = !media.paused;
              media.src = URL.createObjectURL(body.slice(0, body.size, isMP4 ? "video/mp4" : "video/webm"));
              if (plays) media.play().catch(() => {});
            } catch {}
          }, true);
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: .defaultClient
    )

    /// lodash `escape`.
    static func escapeHTML(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(character)
            }
        }
        return out
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        struct Load: Equatable {
            let address: AppPreviewSignInResponse
            let mount: Int
        }

        var loaded: Load?
        var baseURL: URL?
        var isKept = false
        var onSignInNeeded: (@MainActor (String, Int) -> Void)?
        var onContentProcessTerminated: (@MainActor () -> Void)?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let origin = message.body as? String, let loaded else { return }
            onSignInNeeded?(origin, loaded.mount)
        }

        /// The wrapper never leaves its own page; the preview navigates only
        /// inside its frame.
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true else { return .allow }
            guard let url = action.request.url, let baseURL else { return .cancel }
            let isWrapper = url.scheme == baseURL.scheme && url.host() == baseURL.host() && url.port == baseURL.port
            return isWrapper ? .allow : .cancel
        }

        /// WebKit ended the page's process, which leaves a blank view: load
        /// the preview again.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onContentProcessTerminated?()
        }
    }

    /// The content controller keeps its handlers alive.
    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?

        init(_ target: Coordinator) { self.target = target }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated {
                target?.userContentController(controller, didReceive: message)
            }
        }
    }
}
