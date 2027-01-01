import CoderModels
import DesignKit
import SwiftUI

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
            MCPConnectSheet(session: session, onCallback: model.connectReached) { model.connectSession = nil }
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
