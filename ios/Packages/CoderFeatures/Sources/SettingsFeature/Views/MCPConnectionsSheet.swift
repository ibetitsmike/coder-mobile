import DesignKit
import SwiftUI

/// The MCP connections page over a chat or the new chat page, opened by the
/// MCP menu's "Manage" with the chat's organization selected. The web
/// navigates there and back (`AgentChatInput.tsx:540-550`); closing the
/// sheet returns to the same place. Pushed onto the context sheet's stack,
/// it is that stack's page, and Back returns.
public struct MCPConnectionsSheet: View {
    private let settings: AgentSettingsModel
    private let isPushed: Bool
    @State private var model: MCPConnectionsModel
    @Environment(\.dismiss) private var dismiss

    public init(settings: AgentSettingsModel, organizationID: String, isPushed: Bool = false) {
        self.settings = settings
        self.isPushed = isPushed
        let model = MCPConnectionsModel(cache: settings.cache, service: settings.service)
        model.selectOrganization(organizationID)
        _model = State(initialValue: model)
    }

    public var body: some View {
        Group {
            if isPushed {
                MCPConnectionsView(model: model)
            } else {
                NavigationStack {
                    MCPConnectionsView(model: model)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L10n.string("mcp.close")) { dismiss() }
                            }
                        }
                }
            }
        }
        .onAppear { settings.start() }
        .onDisappear { settings.stop() }
    }
}
