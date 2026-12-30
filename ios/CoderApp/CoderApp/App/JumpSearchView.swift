import AgentsFeature
import CoderModels
import DesignKit
import SwiftUI
import UIKit
import WorkspacesFeature

struct JumpSearchView: View {
    let session: SignedInSession
    let openChat: (String) -> Void
    let openWorkspace: (Workspace) -> Void
    let newChat: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search: ChatSearchModel
    @State private var text = ""
    @State private var selection: String?
    @State private var workspaceResults: [Workspace] = []
    @State private var workspaceQuery: String?
    @State private var workspaceError = false

    init(
        session: SignedInSession,
        openChat: @escaping (String) -> Void,
        openWorkspace: @escaping (Workspace) -> Void,
        newChat: @escaping () -> Void
    ) {
        self.session = session
        self.openChat = openChat
        self.openWorkspace = openWorkspace
        self.newChat = newChat
        let search = ChatSearchModel(list: session.agentsList)
        search.searchesAllChats = true
        _search = State(initialValue: search)
    }

    private struct Result: Identifiable {
        let id: String
        let icon: String
        let title: String
        var subtitle: String?
        let open: () -> Void
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canUseAgents: Bool { session.canUseAgents != false }
    private var currentSearch: Bool {
        search.freeText == query && search.currentQuery == search.debouncedQuery && !search.isRefreshing
    }

    private var results: [Result] {
        let query = self.query
        var matches: [Result] = []
        var secondary: [Result] = []
        if canUseAgents {
            let newTitle = String(localized: "New chat")
            if newTitle.lowercased().hasPrefix(query.lowercased()) {
                matches.append(Result(id: "new", icon: "square.and.pencil", title: newTitle, open: newChat))
            }
            var chats: [(chat: Chat, titleMatch: Bool)] = session.agentsList.loadedChats.compactMap { chat in
                let titleMatch = query.isEmpty || chat.title.localizedCaseInsensitiveContains(query)
                guard titleMatch || chat.lastTurnSummary?.localizedCaseInsensitiveContains(query) == true else { return nil }
                return (chat, titleMatch)
            }
            chats.sort {
                $0.chat.updatedAt == $1.chat.updatedAt ? $0.chat.id > $1.chat.id : $0.chat.updatedAt > $1.chat.updatedAt
            }
            if !query.isEmpty, currentSearch, let remote = search.results {
                var ids = Set(chats.map { $0.chat.id })
                for chat in remote where ids.insert(chat.id).inserted {
                    chats.append((chat, chat.title.localizedCaseInsensitiveContains(query)))
                }
            }
            for (chat, titleMatch) in chats.prefix(query.isEmpty ? 6 : chats.count) {
                let result = Result(
                    id: "chat:\(chat.id)", icon: "message", title: chat.title,
                    subtitle: chat.lastTurnSummary ?? ChatStatusAppearance(chat.shownStatus).label,
                    open: { openChat(chat.id) }
                )
                if titleMatch { matches.append(result) } else { secondary.append(result) }
            }
        }
        let local = session.workspacesList.workspaces ?? []
        var workspaces = local.filter {
            query.isEmpty || "\($0.ownerName)/\($0.name) \($0.templateName)".localizedCaseInsensitiveContains(query)
        }
        if workspaceQuery == query {
            let ids = Set(workspaces.map(\.id))
            workspaces += workspaceResults.filter { !ids.contains($0.id) }
        }
        for workspace in workspaces {
            let result = Result(
                id: "workspace:\(workspace.id)", icon: "desktopcomputer", title: workspace.name,
                subtitle: "\(workspace.ownerName) · \(workspace.templateName) · \(WorkspaceStatusDisplay(workspace).label)",
                open: { openWorkspace(workspace) }
            )
            if query.isEmpty || workspace.name.localizedCaseInsensitiveContains(query) {
                matches.append(result)
            } else {
                secondary.append(result)
            }
        }
        return matches + secondary
    }

    var body: some View {
        let items = results
        let index = selection.flatMap { id in items.firstIndex { $0.id == id } } ?? items.startIndex
        let selected = items.isEmpty ? nil : items[index]
        let loading = workspaceQuery != query || (canUseAgents && (!currentSearch || search.isLoading))
        VStack(spacing: 0) {
            HStack {
                JumpSearchField(text: $text, move: { offset in
                    guard !items.isEmpty else { return }
                    selection = items[(index + items.count + offset) % items.count].id
                }, submit: { selected?.open() })
                .frame(maxWidth: .infinity)
                .frame(height: CoderMetrics.touchTarget)
                if loading { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            if canUseAgents, currentSearch, search.error != nil {
                Text("Failed to search chats").coderTextStyle(.callout)
            }
            if workspaceQuery == query, workspaceError {
                Text("Failed to load workspaces").coderTextStyle(.callout)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            row(item, selected: item.id == selected?.id)
                                .id(item.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: selected?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .overlay {
                    if items.isEmpty, !loading { ContentUnavailableView.search(text: query) }
                }
            }
        }
        .background(CoderColor.surfacePrimary)
        .foregroundStyle(CoderColor.contentPrimary)
        .tint(CoderColor.contentPrimary)
        .onChange(of: query) { _, query in
            selection = nil
            if canUseAgents { search.setText(query) }
        }
        .task(id: query) { await searchWorkspaces(query) }
        .onDisappear { search.stop() }
    }

    private func row(_ item: Result, selected: Bool) -> some View {
        Button(action: item.open) {
            HStack(spacing: 12) {
                Image(systemName: item.icon).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.title).coderTextStyle(.rowTitle).lineLimit(2)
                    if let subtitle = item.subtitle {
                        Text(verbatim: subtitle)
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if selected { Image(systemName: "return").accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(selected ? CoderColor.surfaceTertiary : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func searchWorkspaces(_ query: String) async {
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(300)) }
            // A search also finds the workspaces shared with the user.
            var filter = WorkspaceFilterQuery("user:me")
            filter.freeText = query
            let page = try await session.workspacesService.workspaces(filter.query, WorkspacesListModel.pageSize, 0)
            guard !Task.isCancelled else { return }
            workspaceResults = page.workspaces
            workspaceError = false
        } catch {
            guard !Task.isCancelled else { return }
            workspaceResults = []
            workspaceError = true
        }
        workspaceQuery = query
    }
}

// The search field normally uses the arrow keys to move its insertion point.
private struct JumpSearchField: UIViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.placeholder = String(localized: "Search or jump to")
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .go
        field.clearButtonMode = .whileEditing
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.tintColor = .label
        field.delegate = field
        field.addAction(UIAction { [weak field] _ in text = field?.text ?? "" }, for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.markedTextRange == nil, field.text != text { field.text = text }
        field.move = move
        field.submit = submit
    }

    final class Field: UISearchTextField, UITextFieldDelegate {
        var move: ((Int) -> Void)?
        var submit: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }

        override var keyCommands: [UIKeyCommand]? {
            guard markedTextRange == nil else { return super.keyCommands }
            let arrows = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].map { input in
                let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(step(_:)))
                command.title = input == UIKeyCommand.inputUpArrow ? String(localized: "Previous result") : String(localized: "Next result")
                command.discoverabilityTitle = command.title
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
            return arrows + (super.keyCommands ?? [])
        }

        @objc private func step(_ command: UIKeyCommand) {
            move?(command.input == UIKeyCommand.inputUpArrow ? -1 : 1)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            submit?()
            return false
        }
    }
}
