import CoderModels
import DesignKit
import SkillsKit
import SwiftUI

/// The Skills section: personal skills, then "From your organizations"
/// (docs/06 section 9.3).
struct SkillsSettingsView: View {
    let personal: SkillsListModel
    @Bindable var organizations: OrganizationSkillsModel
    @State private var editor: SkillEditorModel?

    var body: some View {
        let organizationList = organizations.selectedOrganization.map(organizations.list(for:))
        SkillsListScreen(model: personal) {
            if let selected = organizations.selectedOrganization, let organizationList {
                OrganizationSkillsSections(model: organizations, selected: selected, list: organizationList) { editor = $0 }
            }
        }
        .onAppear { organizations.start() }
        .onDisappear { organizations.stop() }
        .task(id: organizations.selectedOrganization?.id) { await organizationList?.load() }
        .sheet(item: $editor) { SkillEditorView(model: $0) }
        .modifier(OptionalSkillsPresentations(list: organizationList))
        .overlay(alignment: .top) { CoderToastOverlay(toast: $organizations.toast) }
    }
}

private struct OptionalSkillsPresentations: ViewModifier {
    let list: SkillsListModel?

    func body(content: Content) -> some View {
        if let list { content.skillsListPresentations(list) } else { content }
    }
}

private struct OrganizationSkillsSections: View {
    let model: OrganizationSkillsModel
    let selected: Organization
    let list: SkillsListModel
    let onOpen: (SkillEditorModel) -> Void

    var body: some View {
        let optionTitle = { (id: String) -> String in
            guard let organization = model.memberOrganizations.first(where: { $0.id == id }) else { return "" }
            return model.label(organization)
        }
        Section {
            if model.showsOrganizationPicker {
                Picker(
                    selection: Binding(get: { selected.id }, set: model.selectOrganization)
                ) {
                    ForEach(model.pickerOrganizations.map(\.id), id: \.self) { id in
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
        } header: {
            SectionLabel(L10n.string("skills.org.title")).padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("skills.org.description"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        if let error = model.skillsError {
            Section {
                SettingsLoadErrorView(error: error, onRetry: model.retrySkills)
                    .accessibilityHint(L10n.format("skills.org.retrySkills", model.organizationName))
                    .surfaceListRow()
            } header: {
                SectionLabel(model.organizationName).padding(.horizontal, -16)
            }
        } else {
            Section {
                if let error = model.preferencesError {
                    SettingsLoadErrorView(error: error, onRetry: model.retryPreferences)
                        .accessibilityHint(L10n.format("skills.org.retryPreferences", model.organizationName))
                        .surfaceListRow()
                } else if model.editablePreferences != nil {
                    SettingsToggleRow(
                        title: L10n.string("skills.org.master.title"),
                        help: L10n.string("skills.org.master.description"),
                        isOn: Binding(get: { model.usesOrganizationSkills }, set: model.setUsesOrganizationSkills)
                    )
                    .disabled(model.isMasterSwitchDisabled)
                }
                if !list.skills.isEmpty {
                    Button {
                        Task { await list.exportAll() }
                    } label: {
                        Label(L10n.string("skills.org.exportAll"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(list.isExporting)
                    .surfaceListRow()
                }
            } header: {
                SectionLabel(model.organizationName).padding(.horizontal, -16)
            } footer: {
                Text(model.tableDescription)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if model.editablePreferences != nil {
                SkillsListSection(model: list, onOpen: onOpen) { skill in
                    Toggle(L10n.format("skills.org.useSkill", skill.name), isOn: Binding(
                        get: { model.isSkillOn(skill) },
                        set: { model.setSkillOn(skill, $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.coderSwitch)
                    .disabled(model.isSkillLocked(skill))
                }
            } else {
                SkillsListSection(model: list, onOpen: onOpen)
            }
        }
    }
}
