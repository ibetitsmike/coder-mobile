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
        .loadsMCPIcons(mcp?.rows ?? [])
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
    /// The servers that are on.
    let active: [MCPServerConfig]
    var activeCount: Int { active.count }

    init?(model: some MCPMenuHost, manageTarget: Binding<MCPManageTarget?>?) {
        guard model.offersMCPServers else { return nil }
        rows = model.mcpMenuRows
        active = activeMCPServers(rows)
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
                        MCPMenuLabel(server: row.server)
                        Text(L10n.string("mcp.notConnected"))
                    }
                    .disabled(true)
                } else if row.server.availability == "force_on" {
                    Toggle(isOn: .constant(true)) {
                        MCPMenuLabel(server: row.server)
                        Text(L10n.string("mcp.alwaysOn.detail"))
                    }
                    .disabled(true)
                    .accessibilityLabel(L10n.format("mcp.alwaysOn", row.server.displayName))
                } else {
                    Toggle(isOn: Binding(
                        get: { row.isSelected },
                        set: { onToggle(row.server.id, $0) }
                    )) {
                        MCPMenuLabel(server: row.server)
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
            ForEach((1...max(min(activeCount, MCPChipLabel.maximumIcons), 1)).reversed(), id: \.self) { icons in
                Menu {
                    content(showsTitle: true)
                } label: {
                    MCPChipLabel(active: active, icons: icons)
                        .composerChip()
                        .fixedSize()
                }
                .accessibilityLabel(badgeText)
                .menuActionDismissBehavior(.disabled)
                .disabled(isDisabled)
            }
            Color.clear.frame(width: 0, height: 0)
        }
        .loadsMCPIcons(rows)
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

/// A server's tile and name. A system menu row draws one image and no
/// custom views, so the tile is rendered once.
private struct MCPMenuLabel: View {
    let server: MCPServerConfig
    @Environment(\.remoteIcons) private var icons
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Label {
            Text(verbatim: server.displayName)
        } icon: {
            MenuImage.tile(name: server.displayName, image: icons?.image(for: server.iconURL), colorScheme: colorScheme, scale: displayScale)
        }
    }
}

/// The icons of the servers that are on, as the web's badge has them
/// (`MCPServerIconStack.tsx`), without its count (DECISIONS P47). With none
/// on it offers to add some.
struct MCPChipLabel: View {
    static let maximumIcons = 3
    let active: [MCPServerConfig]
    /// How many icons show before "+N".
    var icons = maximumIcons
    @Environment(\.remoteIcons) private var store
    @ScaledMetric(relativeTo: .subheadline) private var scaledSize: CGFloat = 18

    var body: some View {
        if active.isEmpty {
            Label(L10n.string("mcp.badge.none"), systemImage: "point.3.connected.trianglepath.dotted")
                .labelStyle(ChipLabelStyle())
        } else {
            let size = min(scaledSize, 18 * ComposerMetrics.maxGlyphScale)
            HStack(spacing: 6) {
                ForEach(active.prefix(icons)) { server in
                    if let image = store?.image(for: server.iconURL) {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: size, height: size)
                    } else {
                        LetterTile(server.displayName, size: size)
                    }
                }
                if active.count > icons {
                    Text(verbatim: "+\(active.count - icons)")
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
        }
    }
}

/// Loads the icons before the menu opens.
private struct MCPIconLoading: ViewModifier {
    let rows: [MCPMenuRow]
    @Environment(\.remoteIcons) private var icons

    func body(content: Content) -> some View {
        content.task(id: rows.map(\.server.iconURL)) {
            for row in rows { icons?.load(row.server.iconURL) }
        }
    }
}

/// An MCP server's icon beside its tool call, in its own colors as the ACP
/// harness logos are; `fallback` until it loads, or without one.
struct MCPToolIcon<Fallback: View>: View {
    let icon: String?
    let size: CGFloat
    @ViewBuilder let fallback: Fallback
    @Environment(\.remoteIcons) private var icons

    var body: some View {
        Group {
            if let icon, let image = icons?.image(for: icon) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                fallback
            }
        }
        .task(id: icon) {
            if let icon { icons?.load(icon) }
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
    fileprivate func loadsMCPIcons(_ rows: [MCPMenuRow]) -> some View {
        modifier(MCPIconLoading(rows: rows))
    }

    /// Shows the injected MCP connections page for the target's
    /// organization.
    func mcpConnectionsSheet(_ target: Binding<MCPManageTarget?>, page: MCPConnectionsPage?, onDismiss: (() -> Void)? = nil) -> some View {
        sheet(item: target, onDismiss: onDismiss) { target in
            page?.make(target.id, false)
        }
    }
}
