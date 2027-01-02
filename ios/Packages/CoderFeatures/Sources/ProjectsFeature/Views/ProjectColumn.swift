import CoderModels
import DesignKit
import SwiftUI

/// The chats below the projects in the column of the wide layout (DECISIONS P146).
public struct ProjectColumn {
    /// The chat, what only screen readers say, and the chevron of one with subagents.
    public typealias ChatRow = (_ chat: Chat, _ spoken: [String], _ isExpanded: Bool?, _ toggle: @escaping () -> Void) -> AnyView

    let expanded: ExpandedProjects
    let openItem: OpenProjectItem?
    let isOffline: Bool
    let chatRow: ChatRow
    let chatMenu: (Chat) -> AnyView
    let onOpenChat: (Chat) -> Void

    public init(
        expanded: ExpandedProjects,
        openItem: OpenProjectItem?,
        isOffline: Bool = false,
        chatRow: @escaping ChatRow,
        chatMenu: @escaping (Chat) -> AnyView,
        onOpenChat: @escaping (Chat) -> Void
    ) {
        self.expanded = expanded
        self.openItem = openItem
        self.isOffline = isOffline
        self.chatRow = chatRow
        self.chatMenu = chatMenu
        self.onOpenChat = onOpenChat
    }
}

/// The rows below an open project.
struct ProjectColumnChats: View {
    let chats: ProjectChats
    let column: ProjectColumn
    /// What the project's line says, for the number of placeholders.
    let chatCount: Int
    let showAll: () -> Void

    /// Puts a chat's title below the project's.
    private static let chatIndent: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let shown = chats.inColumn {
            let filled = column.openItem?.filledChat(shown: chats.columnIDs(expanded: column.expanded.chatIDs))
            ForEach(shown) { chat in
                let isExpanded = column.expanded.chatIDs.contains(chat.id)
                row(chat, isFilled: chat.id == filled, isExpanded: chat.children.isEmpty ? nil : isExpanded)
                if isExpanded {
                    ForEach(chat.children) { row($0, isFilled: $0.id == filled, indent: Self.chatIndent + 32) }
                }
            }
            if chats.hasMoreThanColumn {
                Button(action: showAll) {
                    Text(L10n.string("column.showAll"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
                        .padding(.leading, titleIndent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .flatListItem()
            } else if shown.isEmpty {
                Text(L10n.string("chats.empty"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .note()
            }
        } else if column.isOffline {
            RetryNotice(title: L10n.string("offline.list"), retryTitle: L10n.string("error.retry"), onRetry: retry).note()
        } else if let error = chats.state.error {
            ProjectLoadErrorView(error: error, onRetry: retry).note()
        } else {
            ForEach(0..<min(max(chatCount, 1), 3), id: \.self) { _ in
                FlatRowPlaceholder(markSize: 20).padding(.leading, Self.chatIndent)
            }
        }
    }

    private func row(_ chat: Chat, isFilled: Bool, isExpanded: Bool? = nil, indent: CGFloat = chatIndent) -> some View {
        Button { column.onOpenChat(chat) } label: {
            column.chatRow(chat, [chats.ownerLabel(for: chat)], isExpanded) {
                withAnimation(reduceMotion ? nil : .default) { column.expanded.toggleSubagents(of: chat.id) }
            }
            .padding(.leading, indent)
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatRowButtonStyle())
        .flatRow(isSelected: isFilled)
        .contextMenu { column.chatMenu(chat) }
    }

    private func retry() { chats.cache.invalidate(.key(chats.key)) }
}

/// Where a project's name starts.
@MainActor private let titleIndent = RowTile.size + CoderMetrics.space12

extension View {
    fileprivate func note() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, titleIndent)
            .padding(.vertical, CoderMetrics.space8)
            .flatListItem()
    }
}
