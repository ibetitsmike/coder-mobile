import CoderModels
import DesignKit
import os
import SwiftUI
import WebKit

/// "MCP connections" (docs/06 section 9.4).
struct MCPConnectionsView: View {
    @Bindable var model: MCPConnectionsModel

    var body: some View {
        let optionTitle = { (id: String) -> String in
            guard let organization = model.organizations.first(where: { $0.id == id }) else { return "" }
            return model.label(organization)
        }
        return List {
            Section {
                if let selected = model.selectedOrganization, model.organizations.count > 1 {
                    Picker(
                        selection: Binding(get: { selected.id }, set: model.selectOrganization)
                    ) {
                        ForEach(model.organizations.map(\.id), id: \.self) { id in
                            Text(verbatim: optionTitle(id)).tag(id)
                        }
                    } label: {
                        Text(L10n.string("agents.organization"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                    }
                    .pickerStyle(.menu)
                    .surfaceListRow()
                }
            } footer: {
                Text(L10n.string("mcp.description"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if let error = model.error {
                Section {
                    SettingsLoadErrorView(error: error, onRetry: model.retry)
                        .disabled(model.isRetrying)
                        .accessibilityHint(L10n.format("mcp.retry.label", model.organizationName))
                        .surfaceListRow()
                }
            }
            if !model.failedFirstLoad {
                addedSection
            }
            if !model.isLoading, !model.availableServers.isEmpty {
                availableSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("section.mcp"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.selectedOrganization?.id) { model.start() }
        .refreshable { model.retry() }
        .sheet(item: $model.connectSession, onDismiss: { Task { await model.connectFinished() } }) { session in
            MCPConnectSheet(session: session) { model.connectSession = nil }
        }
        .alert(
            L10n.format("mcp.disconnect.title", model.disconnectTarget?.displayName ?? ""),
            isPresented: Binding(get: { model.disconnectTarget != nil }, set: { if !$0 { model.disconnectTarget = nil } }),
            presenting: model.disconnectTarget
        ) { server in
            Button(L10n.string("mcp.disconnect"), role: .destructive) {
                Task { await model.confirmDisconnect(server) }
            }
            Button(L10n.string("mcp.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L10n.string("mcp.disconnect.message"))
        }
        .overlay(alignment: .top) { CoderToastOverlay(toast: $model.toast) }
    }

    private var addedSection: some View {
        Section {
            if model.isLoading {
                HStack {
                    Spacer()
                    ProgressView().accessibilityLabel(L10n.string("mcp.loading"))
                    Spacer()
                }
                .surfaceListRow()
            } else if model.addedServers.isEmpty {
                Text(model.emptyMessage)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity)
                    .surfaceListRow()
            } else {
                ForEach(model.addedServers) { server in
                    MCPServerRow(server: server) {
                        if server.authType == "oauth2" {
                            Button(L10n.string("mcp.disconnect")) { model.disconnectTarget = server }
                                .secondaryActionStyle()
                                .controlSize(.small)
                                .accessibilityLabel(L10n.format("mcp.disconnect.label", server.displayName))
                        } else {
                            Text(L10n.string("mcp.noAuth"))
                                .coderTextStyle(.caption)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
            }
        } header: {
            SectionLabelRow(L10n.string("mcp.added.title")) {
                if let badge = model.addedBadge { CapsuleBadge(badge) }
            }
            .padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("mcp.added.description"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private var availableSection: some View {
        Section {
            ForEach(model.availableServers) { server in
                let isConnecting = model.connectingServerID == server.id
                MCPServerRow(server: server) {
                    Button {
                        Task { await model.connect(server) }
                    } label: {
                        HStack(spacing: 6) {
                            if isConnecting { ProgressView().controlSize(.mini) }
                            Text(L10n.string(isConnecting ? "mcp.connecting" : "mcp.connect"))
                        }
                    }
                    .secondaryActionStyle()
                    .controlSize(.small)
                    .disabled(model.connectingServerID != nil)
                    .accessibilityLabel(L10n.format(isConnecting ? "mcp.connecting.label" : "mcp.connect.label", server.displayName))
                }
            }
        } header: {
            SectionLabelRow(L10n.string("mcp.available.title")) {
                CapsuleBadge("\(model.availableServers.count)")
            }
            .padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("mcp.available.description"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// At accessibility sizes the name wraps and the action goes under the
/// row at its full width: beside the description the name shrank to
/// "GitH…", and under it, still inset by the tile, "Disconnect" broke
/// inside its word.
private struct MCPServerRow<Action: View>: View {
    let server: MCPServerConfig
    @ViewBuilder let action: () -> Action
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            HStack(alignment: stacks ? .top : .center, spacing: CoderMetrics.space12) {
                ProjectIcon(name: server.displayName, icon: server.iconURL)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: server.displayName)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(stacks ? nil : 1)
                    Text(server.description.isEmpty ? L10n.string("mcp.noDescription") : server.description)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(stacks ? nil : 2)
                }
                Spacer(minLength: 0)
                if !stacks { action() }
            }
            if stacks { action() }
        }
        .surfaceListRow()
    }
}

/// The sign-in page in a web view with its own cookie store holding the
/// session cookies: the connect and callback steps keep state in HttpOnly
/// cookies (docs/05 note 13). It closes itself once the callback answers.
private struct MCPConnectSheet: View {
    let session: MCPConnectSession
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            MCPConnectWebView(session: session, onComplete: onClose)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(Text(verbatim: session.server.displayName))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("mcp.close"), action: onClose)
                    }
                }
        }
    }
}

private struct MCPConnectWebView: UIViewRepresentable {
    let session: MCPConnectSession
    let onComplete: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(session: session, onComplete: onComplete) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        let store = configuration.websiteDataStore.httpCookieStore
        Task {
            for cookie in session.cookies { await store.setCookie(cookie) }
            webView.load(URLRequest(url: session.url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let session: MCPConnectSession
        let onComplete: () -> Void
        private var completed = false

        init(session: MCPConnectSession, onComplete: @escaping () -> Void) {
            self.session = session
            self.onComplete = onComplete
        }

        /// The callback route (`coderd/coderd.go:1421`) answers 200 once the
        /// token is stored.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            let response = navigationResponse.response as? HTTPURLResponse
            Logger.mcp.debug("MCP sign-in response \(response?.statusCode ?? 0) for \(navigationResponse.response.url?.path ?? "", privacy: .public)")
            if navigationResponse.isForMainFrame, session.isCallback(navigationResponse.response.url), response?.statusCode == 200 {
                complete()
                return .cancel
            }
            return .allow
        }

        /// A fallback for a callback page that loads without a readable
        /// response: the refetch afterwards says whether sign-in worked.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Logger.mcp.debug("MCP sign-in finished at \(webView.url?.path ?? "", privacy: .public)")
            if session.isCallback(webView.url) { complete() }
        }

        private func complete() {
            guard !completed else { return }
            completed = true
            onComplete()
        }
    }
}

extension Logger {
    static let mcp = Logger(subsystem: "com.coder.ios", category: "mcp")
}
