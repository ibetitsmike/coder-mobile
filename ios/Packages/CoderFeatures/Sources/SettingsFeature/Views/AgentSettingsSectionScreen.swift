import SkillsKit
import SwiftUI

/// One pushed Agents settings section, with its model built once per push.
struct AgentSettingsSectionScreen: View {
    let section: AgentSettingsSection
    let settings: AgentSettingsModel

    var body: some View {
        switch section {
        case .general:
            GeneralSettingsScreen(settings: settings)
        case .compaction:
            CompactionSettingsScreen(settings: settings)
        case .secrets:
            SecretsSettingsScreen(settings: settings)
        case .agents:
            ModelOverridesScreen(settings: settings)
        case .skills:
            SkillsSettingsScreen(settings: settings)
        case .mcpConnections:
            MCPConnectionsScreen(settings: settings)
        }
    }
}

private struct GeneralSettingsScreen: View {
    @State private var model: GeneralSettingsModel

    init(settings: AgentSettingsModel) {
        _model = State(initialValue: GeneralSettingsModel(cache: settings.cache, service: settings.service, drafts: settings.drafts))
    }

    var body: some View { GeneralSettingsView(model: model) }
}

private struct ModelOverridesScreen: View {
    @State private var model: ModelOverridesModel

    init(settings: AgentSettingsModel) {
        _model = State(initialValue: ModelOverridesModel(cache: settings.cache, service: settings.service))
    }

    var body: some View { ModelOverridesView(model: model) }
}

private struct SkillsSettingsScreen: View {
    @State private var personal: SkillsListModel
    @State private var organizations: OrganizationSkillsModel

    init(settings: AgentSettingsModel) {
        _personal = State(initialValue: SkillsListModel(kind: .personal, scope: settings.personalSkills, canEdit: true, drafts: settings.drafts))
        _organizations = State(initialValue: OrganizationSkillsModel(cache: settings.cache, service: settings.service))
    }

    var body: some View { SkillsSettingsView(personal: personal, organizations: organizations) }
}

private struct MCPConnectionsScreen: View {
    @State private var model: MCPConnectionsModel

    init(settings: AgentSettingsModel) {
        _model = State(initialValue: MCPConnectionsModel(cache: settings.cache, service: settings.service))
    }

    var body: some View { MCPConnectionsView(model: model) }
}
