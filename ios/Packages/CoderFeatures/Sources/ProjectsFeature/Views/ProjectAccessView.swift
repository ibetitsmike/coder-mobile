import CoderModels
import DesignKit
import SwiftUI

/// "Manage access" or "View access" (docs/06 section 7.9), pushed from the
/// project page. The web's user-or-group autocomplete is a pushed
/// searchable list.
struct ProjectAccessView: View {
    @Bindable var model: ProjectAccessModel

    var body: some View {
        List {
            if model.canManage, model.entries != nil {
                Section {
                    NavigationLink {
                        AccessTargetPicker(model: model)
                    } label: {
                        selectionLabel
                    }
                    .disabled(model.isChangePending)
                    Picker(selection: $model.newRole) {
                        ForEach(ProjectAccessModel.assignableRoles, id: \.self) { option in
                            Text(verbatim: ProjectAccessModel.roleLabel(option)).tag(option)
                        }
                    } label: {
                        Text(L10n.string("access.column.role"))
                    }
                    .pickerStyle(.menu)
                    .disabled(model.isChangePending)
                    Button {
                        Task { await model.add() }
                    } label: {
                        HStack {
                            Text(L10n.string("access.add"))
                            if model.isChangePending, model.selection?.id == model.pendingPrincipalID {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!model.canAdd)
                } footer: {
                    Text(ProjectAccessModel.roleDescription(model.newRole))
                }
            }
            if let error = model.mutationErrorText {
                Section {
                    VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                        Text(verbatim: error.title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.destructive)
                        if let detail = error.detail {
                            Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
            }
            if let entries = model.entries {
                Section {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                } header: {
                    HStack {
                        Text(L10n.string("access.column.principal"))
                        Spacer()
                        Text(L10n.string("access.column.role"))
                    }
                } footer: {
                    Text(L10n.string("access.footer"))
                }
            } else if let error = model.loadState.error {
                Section {
                    ProjectLoadErrorView(error: error) { Task { await model.retry() } }
                }
            } else {
                Section {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.retry() }
    }

    @ViewBuilder private var selectionLabel: some View {
        switch model.selection {
        case .group(let group):
            AccessRowLabel(
                title: group.displayName.isEmpty ? group.name : group.displayName,
                subtitle: ProjectAccessModel.subtitle(for: group),
                isGroup: true, picture: group.avatarURL
            )
        case .user(let member):
            AccessRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
        case nil:
            Text(L10n.string("access.placeholder")).foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func row(_ entry: ProjectAccessEntry) -> some View {
        HStack {
            AccessRowLabel(title: entry.name, subtitle: entry.subtitle, isGroup: entry.isGroup, picture: entry.picture)
            Spacer()
            if model.isChangePending, model.pendingPrincipalID == entry.id {
                ProgressView()
            }
            if case .owner = entry.kind {
                AccessBadge(text: L10n.string("access.owner"))
            } else if model.isEditable(entry), let role = entry.role {
                let roles = ProjectAccessModel.assignableRoles
                SelectPopover(
                    sections: [SelectSection(id: "roles", options: roles.map { SelectOption(id: $0.rawValue, title: ProjectAccessModel.roleLabel($0)) })],
                    selectedID: role.rawValue,
                    isDisabled: model.isChangePending,
                    onSelect: { id in
                        guard let newRole = roles.first(where: { $0.rawValue == id }), newRole != role else { return }
                        Task { await model.setRole(newRole, for: entry) }
                    }
                ) {
                    HStack(spacing: 4) {
                        Text(ProjectAccessModel.roleLabel(role))
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(minHeight: 32)
                    .contentShape(.rect)
                } footer: {
                    AccessRemoveButton { Task { await model.remove(entry) } }
                }
                .accessibilityLabel(L10n.format("access.openMenu", entry.name))
            } else if let role = entry.role {
                AccessBadge(text: ProjectAccessModel.roleLabel(role))
            }
        }
    }
}

/// The role popover's destructive action, below the roles.
private struct AccessRemoveButton: View {
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button(role: .destructive) {
            dismiss()
            action()
        } label: {
            Text(L10n.string("access.remove"))
                .coderTextStyle(.callout)
                .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
                .padding(.horizontal, CoderMetrics.space12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(CoderColor.destructive)
        .overlay(alignment: .top) { Divider().overlay(CoderColor.border) }
    }
}

struct AccessBadge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(CoderColor.surfaceTertiary, in: .capsule)
    }
}

struct AccessRowLabel: View {
    let title: String
    let subtitle: String?
    let isGroup: Bool
    let picture: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).lineLimit(1).foregroundStyle(CoderColor.contentPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            AvatarView(name: title, picture: picture, isGroup: isGroup, size: 32)
        }
    }
}

/// `UserOrGroupAutocomplete.tsx` scoped to the project's organization.
struct AccessTargetPicker: View {
    let model: ProjectAccessModel
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let options = model.options(matching: query)
        List {
            if let error = model.optionsError {
                Text(verbatim: error).foregroundStyle(CoderColor.destructive)
            } else if model.memberOptions == nil || model.groupOptions == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else if options.isEmpty {
                Text(L10n.string("access.noResults")).foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(options) { option in
                Button {
                    model.selection = option
                    dismiss()
                } label: {
                    HStack {
                        switch option {
                        case .group(let group):
                            AccessRowLabel(
                                title: group.displayName.isEmpty ? group.name : group.displayName,
                                subtitle: ProjectAccessModel.subtitle(for: group),
                                isGroup: true, picture: group.avatarURL
                            )
                        case .user(let member):
                            AccessRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
                        }
                        Spacer()
                        if option == model.selection {
                            Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("access.placeholder"))
        .navigationTitle(L10n.string("access.column.principal"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadOptions() }
    }
}
