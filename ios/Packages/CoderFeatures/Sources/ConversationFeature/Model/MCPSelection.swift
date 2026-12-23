import CoderModels
import Foundation

// The MCP server menu's rules, shared by the new chat page and the
// conversation composer (docs/07 section 3.8): `mcpMenuServers.ts`,
// `mcpSelection.ts` and `getActiveMCPServers`.

/// One row of the MCP server menu.
public struct MCPMenuRow: Identifiable, Hashable, Sendable {
    public var server: MCPServerConfig
    public var isSelected: Bool
    public var isDisconnected: Bool
    public var id: String { server.id }
}

/// `needsSignIn` (`mcpMenuServers.ts:3-5`).
func mcpServerNeedsSignIn(_ server: MCPServerConfig) -> Bool {
    server.authType == "oauth2" && !server.authConnected
}

/// `getMCPMenuServers` (`mcpMenuServers.ts:12-28`): usable servers, plus
/// selected or forced ones that need sign-in again.
func mcpMenuRows(servers: [MCPServerConfig], selectedIDs: [String]) -> [MCPMenuRow] {
    servers.compactMap { server in
        let isDisconnected = mcpServerNeedsSignIn(server)
        let isSelected = server.availability == "force_on" || selectedIDs.contains(server.id)
        return !isDisconnected || isSelected ? MCPMenuRow(server: server, isSelected: isSelected, isDisconnected: isDisconnected) : nil
    }
}

/// `getActiveMCPServers`: selected and connected.
func activeMCPServers(_ rows: [MCPMenuRow]) -> [MCPServerConfig] {
    rows.filter { $0.isSelected && !$0.isDisconnected }.map(\.server)
}

/// `agents.selected-mcp-server-ids.{organizationId}` (`mcpSelection.ts:26-27`).
func mcpSelectionKey(_ organizationID: String) -> String { "agents.selected-mcp-server-ids.\(organizationID)" }

/// `saveMCPSelection` (`mcpSelection.ts:93-101`).
func saveMCPSelection(_ ids: [String], organizationID: String, storage: DraftStorage) {
    guard let data = try? JSONEncoder().encode(ids) else { return }
    storage.write(mcpSelectionKey(organizationID), String(decoding: data, as: UTF8.self))
}

/// `handleMcpToggle` (`AgentChatInput.tsx:501-510`).
func toggledMCPSelection(_ ids: [String], serverID: String, enabled: Bool) -> [String] {
    let others = ids.filter { $0 != serverID }
    return enabled ? others + [serverID] : others
}
