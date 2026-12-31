import CoderModels
import DesignKit
import SwiftUI

/// "Chat sharing" (docs/06 section 6.2). The web's popover becomes a sheet;
/// the user-or-group autocomplete becomes a pushed searchable list.
struct ChatSharingSheet: View {
    @Bindable var model: ChatSharingModel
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
                    ShareTargetLink(options: model.options, excluding: model.excludedTargetIDs, selection: $model.selection, title: L10n.string("share.add"))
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
                    entry(PrincipalLabel(group: group)) { model.remove(group) }
                }
                ForEach(model.users) { user in
                    entry(PrincipalLabel(title: user.username, subtitle: user.name, isGroup: false, picture: user.avatarURL)) { model.remove(user) }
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

    private func entry(_ label: PrincipalLabel, remove: @escaping () -> Void) -> some View {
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
