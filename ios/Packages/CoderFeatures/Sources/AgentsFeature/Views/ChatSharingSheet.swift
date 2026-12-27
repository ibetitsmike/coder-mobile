import CoderModels
import DesignKit
import SwiftUI

/// "Chat sharing" (docs/06 section 6.2). The web's popover becomes a sheet;
/// the user-or-group autocomplete becomes a pushed searchable list.
struct ChatSharingSheet: View {
    let model: ChatSharingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        NavigationStack {
            List {
                if let error = model.errorText {
                    Section {
                        Label {
                            Text(verbatim: error)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(CoderColor.destructive)
                        }
                    }
                }
                Section {
                    NavigationLink {
                        ShareTargetPicker(model: model)
                    } label: {
                        selectionLabel
                    }
                    .disabled(model.isMutating)
                    Button {
                        model.resetCopied()
                        model.addSelection()
                    } label: {
                        HStack {
                            Text(L10n.string("share.add"))
                            if model.isMutating {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!model.canAdd || isOffline)
                }
                content
            }
            .navigationTitle(L10n.string("share.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: model.copyLink) {
                        if model.copiedLink {
                            Label(L10n.string("share.copied"), systemImage: "checkmark")
                        } else {
                            Label(L10n.string("share.copyLink"), systemImage: "link")
                        }
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            .task { await model.load() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var selectionLabel: some View {
        switch model.selection {
        case .group(let group):
            ShareRowLabel(title: group.displayName.isEmpty ? group.name : group.displayName, subtitle: ChatSharingModel.subtitle(for: group), isGroup: true, picture: group.avatarURL)
        case .user(let member):
            ShareRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
        case nil:
            Text(L10n.string("share.placeholder")).foregroundStyle(CoderColor.contentSecondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading {
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L10n.string("share.loading")).foregroundStyle(CoderColor.contentSecondary)
                }
            }
        } else if model.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("share.empty.title")).coderTextStyle(.rowTitle)
                    Text(L10n.string("share.empty.message"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .padding(.vertical, 4)
            }
        } else {
            Section {
                ForEach(model.groups) { group in
                    entry(
                        ShareRowLabel(title: group.displayName.isEmpty ? group.name : group.displayName, subtitle: ChatSharingModel.subtitle(for: group), isGroup: true, picture: group.avatarURL)
                    ) { model.remove(group) }
                }
                ForEach(model.users) { user in
                    entry(ShareRowLabel(title: user.username, subtitle: user.name, isGroup: false, picture: user.avatarURL)) { model.remove(user) }
                }
            } header: {
                HStack {
                    Text(L10n.string("share.column.member"))
                    Spacer()
                    Text(L10n.string("share.column.role"))
                }
            }
        }
    }

    private func entry(_ label: ShareRowLabel, remove: @escaping () -> Void) -> some View {
        HStack {
            label
            Spacer()
            Text(L10n.string("share.role.read"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(CoderColor.surfaceTertiary, in: .capsule)
            Menu {
                Button(L10n.string("share.remove"), role: .destructive) {
                    model.resetCopied()
                    remove()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .accessibilityLabel(L10n.string("share.openMenu"))
            .disabled(model.isMutating || isOffline)
        }
    }
}

struct ShareRowLabel: View {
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

/// `UserOrGroupAutocomplete.tsx` (docs/06 section 6.3).
struct ShareTargetPicker: View {
    let model: ChatSharingModel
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
                Text(L10n.string("share.noResults")).foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(options) { option in
                Button {
                    model.selection = option
                    dismiss()
                } label: {
                    HStack {
                        switch option {
                        case .group(let group):
                            ShareRowLabel(title: group.displayName.isEmpty ? group.name : group.displayName, subtitle: ChatSharingModel.subtitle(for: group), isGroup: true, picture: group.avatarURL)
                        case .user(let member):
                            ShareRowLabel(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
                        }
                        Spacer()
                        if option == model.selection {
                            Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("share.placeholder"))
        .navigationTitle(L10n.string("share.add"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadOptions() }
    }
}
