import CoderModels
import DesignKit
import SwiftUI

struct AutomationChatList: View {
    @Bindable var choices: AutomationChoices
    let organizationID: String
    let selectedID: String?
    let onSelect: (String, String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            switch choices.chats {
            case .loading:
                ProgressView().frame(maxWidth: .infinity).surfaceListRow()
            case .failed:
                AutomationFailureRow(text: L10n.string("form.loadFailed")) {
                    Task { await load() }
                }
            case .loaded(let chats):
                if chats.isEmpty {
                    Text(L10n.string(query.isEmpty ? "form.noChats" : "form.noChatResults"))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .surfaceListRow()
                }
                ForEach(chats) { chat in
                    chatRow(chat)
                }
                if choices.moreChatsFailed {
                    AutomationFailureRow(text: L10n.string("form.loadFailed")) {
                        Task { await choices.loadMoreChats() }
                    }
                }
                if choices.hasMoreChats {
                    Button {
                        Task { await choices.loadMoreChats() }
                    } label: {
                        HStack {
                            if choices.isLoadingMoreChats {
                                ProgressView()
                            } else {
                                Text(L10n.string("form.more"))
                            }
                        }
                    }
                    .disabled(choices.isLoadingMoreChats)
                    .foregroundStyle(CoderColor.contentLink)
                    .buttonStyle(.plain)
                    .surfaceListRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("form.chooseChat"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: L10n.string("form.searchChats")
        )
        .task(id: query) {
            let search = query
            if !search.isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            await choices.loadChats(organizationID: organizationID, search: search)
        }
    }

    private func load() async {
        await choices.loadChats(organizationID: organizationID, search: query)
    }

    private func chatRow(_ chat: Chat) -> some View {
        let title = chat.title.isEmpty ? L10n.string("form.untitledChat") : chat.title
        let selected = chat.id == selectedID
        return Button {
            onSelect(chat.id, chat.title)
            dismiss()
        } label: {
            HStack {
                Text(verbatim: title)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(CoderColor.contentLink)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .surfaceListRow()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
