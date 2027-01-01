import DesignKit
import SwiftUI
import WebKit

/// The provider's sign-in page for an MCP server, in a web view that keeps nothing.
struct MCPConnectSheet: View {
    let session: MCPConnectSession
    let onCallback: (URL) -> Void
    let onClose: () -> Void
    @State private var address: MCPPageAddress?

    var body: some View {
        NavigationStack {
            MCPConnectWebView(session: session, address: $address, onCallback: onCallback)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(Text(verbatim: session.server.displayName))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("mcp.close"), action: onClose)
                    }
                    ToolbarItem(placement: .principal) { title }
                }
        }
    }

    private var title: some View {
        VStack(spacing: 1) {
            Text(verbatim: session.server.displayName).font(.headline)
            if let address {
                HStack(spacing: 3) {
                    if address.isSecure { Image(systemName: "lock.fill").imageScale(.small).accessibilityHidden(true) }
                    // The end of a host says whose it is.
                    Text(verbatim: address.text).truncationMode(.head)
                }
                .font(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Where the open page is from. The server's name alone would say nothing about that.
struct MCPPageAddress: Equatable {
    let text: String
    let isSecure: Bool

    init?(_ url: URL?) {
        // Foreign letters in their "xn--" form, so that one host cannot look like another.
        guard let url, let host = URLComponents(url: url, resolvingAgainstBaseURL: true)?.encodedHost, !host.isEmpty else { return nil }
        isSecure = url.scheme == "https"
        text = (isSecure ? "" : "\(url.scheme ?? "")://") + host + (url.port.map { ":\($0)" } ?? "")
    }
}

private struct MCPConnectWebView: UIViewRepresentable {
    let session: MCPConnectSession
    @Binding var address: MCPPageAddress?
    let onCallback: (URL) -> Void

    func makeCoordinator() -> MCPConnectCoordinator {
        MCPConnectCoordinator(session: session, onPage: { address = MCPPageAddress($0) }, onCallback: onCallback)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.open(in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

@MainActor
final class MCPConnectCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let session: MCPConnectSession
    private let onPage: (URL?) -> Void
    private let onCallback: (URL) -> Void

    init(session: MCPConnectSession, onPage: @escaping (URL?) -> Void, onCallback: @escaping (URL) -> Void) {
        self.session = session
        self.onPage = onPage
        self.onCallback = onCallback
    }

    func open(in webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.load(URLRequest(url: session.url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame?.isMainFrame == true else { return .allow }
        guard let url = navigationAction.request.url, MCPConnectSession.isWebPage(url) else { return .cancel }
        guard session.isCallback(url) else { return .allow }
        onCallback(url)
        return .cancel
    }

    // Once the page is there, so that the address never belongs to one that is still on its way.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        onPage(webView.url)
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }
}
