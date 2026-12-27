import CoderModels
import DesignKit
import SwiftUI

/// "Workspace sharing" (`ShareButton.tsx`, `WorkspaceSharingForm.tsx`).
/// The web's popover becomes a sheet; the user-or-group autocomplete
/// becomes a pushed searchable list.
struct WorkspaceSharingSheet: View {
    @Bindable var model: WorkspaceSharingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        NavigationStack {
            List {
                if let settings = model.settings {
                    if settings.sharingDisabled {
                        Section {
                            message(
                                L10n.string("sharing.disabled.title"),
                                detail: L10n.string("sharing.disabled.message")
                            )
                        }
                    } else {
                        content
                    }
                } else if let error = model.settingsState.error {
                    Section {
                        WorkspaceLoadErrorView(error: error) { Task { await model.retrySettings() } }
                    }
                } else {
                    Section {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(L10n.string("sharing.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .refreshable { await model.retryACL() }
        }
        .presentationDetents([.medium, .large])
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.announcement) { _, announcement in
            if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
        }
    }

    @ViewBuilder
    private var content: some View {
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
        if model.canManage {
            addSection
        }
        if model.hasRemovedMember {
            Section {
                Label {
                    Text(L10n.string("sharing.restartWarning"))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(CoderColor.warning)
                }
            }
        }
        if let acl = model.acl {
            if model.isEmpty {
                Section {
                    message(
                        L10n.string("sharing.empty.title"),
                        detail: model.canManage ? L10n.string("sharing.empty.message") : nil
                    )
                }
            } else {
                Section {
                    ForEach(acl.groups) { group in
                        row(
                            id: group.id,
                            label: SharingRowLabel(
                                title: WorkspaceSharingModel.title(for: group),
                                subtitle: WorkspaceSharingModel.subtitle(for: group),
                                isGroup: true, picture: group.avatarURL
                            ),
                            name: WorkspaceSharingModel.title(for: group),
                            role: group.role,
                            setRole: { role in Task { await model.setRole(role, for: group) } },
                            remove: { Task { await model.remove(group) } }
                        )
                    }
                    ForEach(acl.users) { user in
                        row(
                            id: user.id,
                            label: SharingRowLabel(title: user.username, subtitle: user.name, isGroup: false, picture: user.avatarURL),
                            name: user.username,
                            role: user.role,
                            setRole: { role in Task { await model.setRole(role, for: user) } },
                            remove: { Task { await model.remove(user) } }
                        )
                    }
                } header: {
                    HStack {
                        Text(L10n.string("sharing.column.member"))
                        Spacer()
                        Text(L10n.string("sharing.column.role"))
                    }
                }
            }
        } else if let error = model.aclState.error {
            Section {
                WorkspaceLoadErrorView(error: error) { Task { await model.retryACL() } }
            }
        } else {
            Section {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private var addSection: some View {
        Section {
            NavigationLink {
                SharingTargetPicker(model: model)
            } label: {
                selectionLabel
            }
            .disabled(model.isChangePending)
            Picker(selection: $model.newRole) {
                ForEach(WorkspaceSharingModel.assignableRoles, id: \.self) { option in
                    Text(verbatim: WorkspaceSharingModel.roleLabel(option)).tag(option)
                }
            } label: {
                Text(L10n.string("sharing.column.role"))
            }
            .pickerStyle(.menu)
            .disabled(model.isChangePending)
            Button {
                Task { await model.add() }
            } label: {
                HStack {
                    Label(L10n.string("sharing.add"), systemImage: "person.badge.plus")
                        .foregroundStyle(model.canAdd ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                    if model.isChangePending, model.selection?.id == model.pendingPrincipalID {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(!model.canAdd || isOffline)
        } footer: {
            if let description = WorkspaceSharingModel.roleDescription(model.newRole) {
                Text(description)
            }
        }
    }

    @ViewBuilder
    private var selectionLabel: some View {
        switch model.selection {
        case .group(let group):
            SharingRowLabel(title: WorkspaceSharingModel.title(for: group), subtitle: WorkspaceSharingModel.subtitle(for: group), isGroup: true, picture: group.avatarURL)
        case .user(let member):
            SharingRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
        case nil:
            Text(L10n.string("sharing.placeholder")).foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func message(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            Text(verbatim: title).coderTextStyle(.rowTitle)
            if let detail {
                Text(verbatim: detail)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .padding(.vertical, CoderMetrics.space4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func row(
        id: String,
        label: SharingRowLabel,
        name: String,
        role: WorkspaceRole,
        setRole: @escaping (WorkspaceRole) -> Void,
        remove: @escaping () -> Void
    ) -> some View {
        // At accessibility sizes the role goes under the name: beside it the
        // role read "Ad-" over "min", or "Use" for User.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                label
                HStack {
                    roleControl(id: id, name: name, role: role, setRole: setRole, remove: remove)
                }
            }
        } else {
            HStack {
                label
                Spacer()
                roleControl(id: id, name: name, role: role, setRole: setRole, remove: remove)
            }
        }
    }

    @ViewBuilder
    private func roleControl(
        id: String,
        name: String,
        role: WorkspaceRole,
        setRole: @escaping (WorkspaceRole) -> Void,
        remove: @escaping () -> Void
    ) -> some View {
        if model.pendingPrincipalID == id {
            ProgressView()
        }
        if model.canManage {
            RoleMenu(name: name, role: role, isDisabled: model.isChangePending || isOffline, setRole: setRole, remove: remove)
        } else {
            Text(verbatim: WorkspaceSharingModel.roleLabel(role))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// The row's role select and its Remove action in one native menu, each
/// role with the web's description under it.
private struct RoleMenu: View {
    let name: String
    let role: WorkspaceRole
    let isDisabled: Bool
    let setRole: (WorkspaceRole) -> Void
    let remove: () -> Void

    var body: some View {
        Menu {
            // A toggle per role shows the description as the item's
            // subtitle, which a menu picker drops.
            ForEach(WorkspaceSharingModel.assignableRoles, id: \.self) { option in
                Toggle(isOn: Binding(get: { option == role }, set: { if $0, option != role { setRole(option) } })) {
                    Text(WorkspaceSharingModel.roleLabel(option))
                    if let description = WorkspaceSharingModel.roleDescription(option) {
                        Text(description)
                    }
                }
            }
            Section {
                Button(role: .destructive, action: remove) {
                    Label(L10n.string("sharing.remove"), systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(WorkspaceSharingModel.roleLabel(role))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(CoderColor.contentPrimary)
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .disabled(isDisabled)
        .accessibilityLabel(L10n.format("sharing.roleFor", name, WorkspaceSharingModel.roleLabel(role)))
    }
}

struct SharingRowLabel: View {
    let title: String
    let subtitle: String?
    let isGroup: Bool
    let picture: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).lineLimit(1, atAccessibilitySizes: nil).foregroundStyle(CoderColor.contentPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: nil)
                }
            }
        } icon: {
            AvatarView(name: title, picture: picture, isGroup: isGroup, size: 32)
        }
    }
}

/// `UserOrGroupAutocomplete.tsx` scoped to the workspace's organization.
struct SharingTargetPicker: View {
    let model: WorkspaceSharingModel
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
                Text(L10n.string("sharing.noResults")).foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(options) { option in
                Button {
                    model.selection = option
                    dismiss()
                } label: {
                    HStack {
                        switch option {
                        case .group(let group):
                            SharingRowLabel(title: WorkspaceSharingModel.title(for: group), subtitle: WorkspaceSharingModel.subtitle(for: group), isGroup: true, picture: group.avatarURL)
                        case .user(let member):
                            SharingRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
                        }
                        Spacer()
                        if option == model.selection {
                            Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink)
                        }
                    }
                }
                .accessibilityAddTraits(option == model.selection ? .isSelected : [])
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("sharing.placeholder"))
        .navigationTitle(L10n.string("sharing.add"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadOptions() }
    }
}
