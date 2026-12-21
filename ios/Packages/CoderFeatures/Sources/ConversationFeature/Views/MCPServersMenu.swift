import CoderModels
import DesignKit
import SwiftUI

/// Builds the MCP connections page for an organization: a sheet of its
/// own, or pushed onto the context sheet's stack. The app injects it
/// because settings live in another module.
public struct MCPConnectionsPage: Sendable {
    let make: @MainActor @Sendable (_ organizationID: String, _ isPushed: Bool) -> AnyView

    public init(_ make: @escaping @MainActor @Sendable (_ organizationID: String, _ isPushed: Bool) -> AnyView) {
        self.make = make
    }
}

extension EnvironmentValues {
    @Entry public var mcpConnectionsPage: MCPConnectionsPage?
}

/// The organization whose MCP connections sheet shows.
struct MCPManageTarget: Identifiable, Hashable {
    let id: String
}

struct ComposerPlusMenu<Actions: View>: View {
    let mcp: ComposerMCPMenu?
    @ViewBuilder let actions: Actions

    var body: some View {
        Menu {
            actions
            if let mcp { mcp.submenu }
        } label: {
            Image(systemName: "plus").composerRoundButton()
        }
        .hoverEffect(.highlight)
        .help(L10n.string("composer.moreOptions"))
        .accessibilityLabel(L10n.string("composer.moreOptions"))
    }
}

@MainActor
protocol MCPMenuHost: AnyObject {
    var offersMCPServers: Bool { get }
    var mcpMenuRows: [MCPMenuRow] { get }
    var disconnectedMCPServerCount: Int { get }
    var organizationID: String? { get }
    var isInputDisabled: Bool { get }
    func setMCPServer(_ id: String, enabled: Bool)
}

extension ComposerModel: MCPMenuHost {}

extension NewChatModel: MCPMenuHost {
    var offersMCPServers: Bool { mcpServers?.isEmpty == false }
}

/// `MCPServersMenuContent` as native menu content (docs/07 section 3.8,
/// `MCPServersMenuContent.tsx:33-143`).
@MainActor
struct ComposerMCPMenu {
    let rows: [MCPMenuRow]
    let disconnectedCount: Int
    let isDisabled: Bool
    let onToggle: (_ serverID: String, _ enabled: Bool) -> Void
    /// Nil hides "Manage", as the web does without `onManageConnections`.
    let onManage: (() -> Void)?
    let activeCount: Int

    init?(model: some MCPMenuHost, manageTarget: Binding<MCPManageTarget?>?) {
        guard model.offersMCPServers else { return nil }
        rows = model.mcpMenuRows
        activeCount = activeMCPServerCount(rows)
        disconnectedCount = model.disconnectedMCPServerCount
        isDisabled = model.isInputDisabled
        onToggle = model.setMCPServer
        if let manageTarget, let organizationID = model.organizationID {
            onManage = { manageTarget.wrappedValue = MCPManageTarget(id: organizationID) }
        } else {
            onManage = nil
        }
    }

    @ViewBuilder private func content(showsTitle: Bool) -> some View {
        Section {
            if rows.isEmpty {
                Text(L10n.string("mcp.empty"))
            }
            ForEach(rows) { row in
                if row.isDisconnected {
                    Button {} label: {
                        Label(row.server.displayName, systemImage: "exclamationmark.circle")
                        Text(L10n.string("mcp.notConnected"))
                    }
                    .disabled(true)
                } else if row.server.availability == "force_on" {
                    Toggle(isOn: .constant(true)) {
                        Label(row.server.displayName, systemImage: "lock")
                    }
                    .disabled(true)
                    .accessibilityLabel(L10n.format("mcp.alwaysOn", row.server.displayName))
                } else {
                    Toggle(isOn: Binding(
                        get: { row.isSelected },
                        set: { onToggle(row.server.id, $0) }
                    )) {
                        Text(verbatim: row.server.displayName)
                    }
                    .disabled(isDisabled)
                    .accessibilityLabel(L10n.format(row.isSelected ? "mcp.disable" : "mcp.enable", row.server.displayName))
                }
            }
        } header: {
            if showsTitle { Text(L10n.string("mcp.menu.title")) }
        }
        // A menu drops section footers, so the web's footer is its own
        // section.
        Section {
            Text(disconnectedCount == 0 ? L10n.string("mcp.allConnected") : L10n.format("mcp.someNotConnected", disconnectedCount))
            if let onManage {
                Button(L10n.string("mcp.manage"), systemImage: "gearshape") { onManage() }
                    .menuActionDismissBehavior(.enabled)
                    .accessibilityLabel(L10n.string("mcp.manage.accessibility"))
            }
        }
    }

    var submenu: some View {
        Section {
            Menu {
                content(showsTitle: false)
            } label: {
                Label(L10n.string("mcp.menu.title"), systemImage: "point.3.connected.trianglepath.dotted")
                Text(L10n.format("composer.mcp.on", activeCount))
            }
            .menuActionDismissBehavior(.disabled)
        }
    }

    var chip: some View {
        ViewThatFits(in: .horizontal) {
            Menu {
                content(showsTitle: true)
            } label: {
                Label(badgeText, systemImage: "point.3.connected.trianglepath.dotted")
                    .labelStyle(ChipLabelStyle())
                    .composerChip()
                    .fixedSize()
            }
            .menuActionDismissBehavior(.disabled)
            .disabled(isDisabled)
            Color.clear.frame(width: 0, height: 0)
        }
    }

    /// `ChatToolBadges.tsx:230-234`.
    private var badgeText: String {
        switch activeCount {
        case 0: L10n.string("mcp.badge.none")
        case 1: L10n.string("mcp.badge.one")
        default: L10n.format("mcp.badge.many", activeCount)
        }
    }
}

/// Icon and title 6 pt apart, as the composer's chips space them.
struct ChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

extension View {
    /// Shows the injected MCP connections page for the target's
    /// organization.
    func mcpConnectionsSheet(_ target: Binding<MCPManageTarget?>, page: MCPConnectionsPage?, onDismiss: (() -> Void)? = nil) -> some View {
        sheet(item: target, onDismiss: onDismiss) { target in
            page?.make(target.id, false)
        }
    }
}
