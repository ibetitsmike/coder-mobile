import AgentsFeature
import CoderModels
import ConversationFeature
import DesignKit
import SwiftUI

struct ChatStartPage: View {
    let session: SignedInSession
    /// Nil in the demo and while a new chat page covers this one.
    let sharesFrom: AppModel?
    let openChat: (String) -> Void
    let openSearch: () -> Void
    let showFirstMessage: (CreatedFirstMessage) -> Void
    @State private var model: NewChatModel

    init(
        session: SignedInSession,
        sharesFrom: AppModel?,
        openChat: @escaping (String) -> Void,
        openSearch: @escaping () -> Void,
        showFirstMessage: @escaping (CreatedFirstMessage) -> Void
    ) {
        self.session = session
        self.sharesFrom = sharesFrom
        self.openChat = openChat
        self.openSearch = openSearch
        self.showFirstMessage = showFirstMessage
        _model = State(initialValue: session.makeNewChat(project: session.agentsList.scopedProject))
    }

    var body: some View {
        let chats = session.agentsList.chats ?? []
        let waiting = chats.filter { $0.status == .requiresAction }
        let choices = (waiting.isEmpty ? chats : waiting).sorted { $0.updatedAt > $1.updatedAt }.prefix(2)
        DetailChooser(
            symbol: nil,
            title: "New chat",
            description: "Use + to attach files, choose a workspace, or plan first."
        ) {
            NewChatView(inline: model) { chat in
                if let message = model.createdFirstMessage, message.chatID == chat.id {
                    showFirstMessage(message)
                }
                openChat(chat.id)
            }
            if !choices.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(waiting.isEmpty ? "Recent chats" : "Waiting for you")
                        .coderTextStyle(.label)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(choices) { chat in
                        chatChoice(chat)
                    }
                }
            }
            shortcuts
        }
        .takesShares(from: sharesFrom, into: model)
    }

    private func chatChoice(_ chat: Chat) -> some View {
        let summary = chat.lastTurnSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isStale = session.agentsList.isOffline || session.agentsList.isListSaved
        let row = ChatRowContent(
            chat: chat, isActive: false, displayedTurnSummary: summary.isEmpty ? nil : summary,
            modelName: nil, isStale: isStale
        )
        let subtitle = row.subtitle ?? ChatStatusAppearance(row.status).label
        let age = shortRelativeTime(chat.updatedAt.date, now: session.agentsList.clock())
        return DetailChoice(action: { openChat(chat.id) }) {
            ChatStatusGlyph(chat.status)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: chat.title).coderTextStyle(.rowTitle)
                Text(verbatim: "\(subtitle) · \(age)")
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let stat = row.diffStat {
                DiffStatText(additions: stat.additions, deletions: stat.deletions)
            }
        }
        .contextMenu {
            ChatActionsMenuContent(
                chat: chat, surface: .list(isActive: false, subagentCount: 0, isExpanded: false), actions: session.chatActions
            )
        }
    }

    private var shortcuts: some View {
        VStack(spacing: 10) {
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 24)], spacing: 0) {
                Button(action: model.requestFocus) { shortcut("New chat", "⌘N") }
                    .hoverEffect(.highlight)
                Button(action: openSearch) { shortcut("Search or jump to anything", "⌘K") }
                    .hoverEffect(.highlight)
                shortcut("Move through the chat list", "↑ ↓")
                shortcut("Open the selected chat", "↩︎")
            }
            .buttonStyle(.plain)
            .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func shortcut(_ title: LocalizedStringKey, _ keys: String) -> some View {
        HStack {
            Text(title).coderTextStyle(.callout)
            Spacer(minLength: 4)
            Text(verbatim: keys)
                .coderTextStyle(.meta)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(CoderColor.borderSecondary))
        }
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Adds what other apps share to `model`'s draft once the page has
    /// loaded and takes files.
    func takesShares(from app: AppModel?, into model: NewChatModel) -> some View {
        onChange(of: app?.canTakeShares == true && model.canTakeShare, initial: true) { _, takes in
            if takes { app?.takeShares(into: model) }
        }
    }
}
