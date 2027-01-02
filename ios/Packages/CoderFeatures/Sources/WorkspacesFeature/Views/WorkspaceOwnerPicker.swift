import CoderModels
import DesignKit
import SwiftUI

/// The web's owner filter (`UserFilter.tsx`): a search over the
/// deployment's users, 25 at a time.
public struct WorkspaceOwnerPicker: View {
    let model: WorkspacesListModel
    @State private var text = ""
    @State private var users: [MinimalUser]?
    @State private var error: (any Error)?
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss

    private struct Load: Equatable {
        let text: String
        let attempt: Int
    }

    public init(model: WorkspacesListModel) { self.model = model }

    public var body: some View {
        List {
            if let error, users == nil {
                WorkspaceLoadErrorView(error: error) { attempt += 1 }.listRowBackground(Color.clear)
            } else if let users {
                if users.isEmpty {
                    Text(L10n.string("filter.owner.none"))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(users, id: \.id, content: row)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(CoderColor.surfaceSecondary)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("filter.owner.search"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle(L10n.string("filter.owner"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Load(text: text, attempt: attempt)) { await load() }
    }

    private func load() async {
        if users != nil {
            do { try await Task.sleep(for: WorkspacesListModel.searchDebounce) } catch { return }
        }
        do {
            let found = try await model.searchOwners(text)
            guard !Task.isCancelled else { return }
            (users, error) = (found, nil)
        } catch {
            guard !Task.isCancelled else { return }
            (users, self.error) = (nil, error)
        }
    }

    private func row(_ user: MinimalUser) -> some View {
        let isChosen = user.username == model.chosenOwner
        return Button {
            model.chooseOwner(user.username)
            dismiss()
        } label: {
            HStack(spacing: CoderMetrics.space12) {
                AvatarView(name: user.name?.isEmpty == false ? user.name! : user.username, picture: user.avatarURL)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: user.username).coderTextStyle(.rowTitle, size: 15).foregroundStyle(CoderColor.contentPrimary)
                    if let name = user.name, !name.isEmpty {
                        Text(verbatim: name).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                Spacer(minLength: 0)
                if isChosen { Image(systemName: "checkmark").foregroundStyle(CoderColor.contentPrimary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
