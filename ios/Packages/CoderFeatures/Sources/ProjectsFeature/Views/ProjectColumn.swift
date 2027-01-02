import CoderModels
import DesignKit
import SwiftUI

/// The chats below the projects in the column of the wide layout (DECISIONS P146).
@MainActor
public struct ProjectColumn {
    /// The chat, what only screen readers say, and the chevron of one with subagents.
    public typealias ChatRow = (_ chat: Chat, _ spoken: [String], _ isExpanded: Bool?, _ toggle: @escaping () -> Void) -> AnyView

    let state: ProjectColumnState
    let openItem: OpenProjectItem?
    let isOffline: Bool
    let chatRow: ChatRow
    let chatMenu: (Chat) -> AnyView
    let onOpenChat: (Chat) -> Void

    public init(
        state: ProjectColumnState,
        openItem: OpenProjectItem?,
        isOffline: Bool = false,
        chatRow: @escaping ChatRow,
        chatMenu: @escaping (Chat) -> AnyView,
        onOpenChat: @escaping (Chat) -> Void
    ) {
        self.state = state
        self.openItem = openItem
        self.isOffline = isOffline
        self.chatRow = chatRow
        self.chatMenu = chatMenu
        self.onOpenChat = onOpenChat
    }

    /// A chat that the user chose here, so the column does not scroll to it.
    func open(_ chat: Chat) {
        state.choose(chat.id)
        onOpenChat(chat)
    }
}

/// The rows below an open project.
struct ProjectColumnChats: View {
    let chats: ProjectChats
    let column: ProjectColumn
    /// What the project's line says, for the number of placeholders.
    let chatCount: Int

    /// Puts a chat's title below the project's.
    private static let chatIndent: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = chats.state
        if let rows = chats.rows(expanded: column.state.chatIDs) {
            let filled = column.openItem?.filledChat(shown: rows.map(\.id))
            // One view for each element, so that the list makes only the rows it shows.
            ForEach(rows) { row($0, isFilled: $0.id == filled) }
            if state.hasNextPage || state.fetchStatus == .fetchingNextPage {
                LoadMoreSentinel(
                    hasNextPage: state.hasNextPage,
                    isFetchingNextPage: state.fetchStatus == .fetchingNextPage,
                    lastFetchFailed: state.status == .error,
                    onLoadMore: chats.loadMore
                )
                .note()
            } else if rows.isEmpty {
                Text(L10n.string("chats.empty"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .note()
            }
        } else if column.isOffline {
            RetryNotice(title: L10n.string("offline.list"), retryTitle: L10n.string("error.retry"), onRetry: retry).note()
        } else if let error = state.error {
            ProjectLoadErrorView(error: error, onRetry: retry).note()
        } else {
            ForEach(0..<min(max(chatCount, 1), 3), id: \.self) { _ in
                FlatRowPlaceholder(markSize: 20).padding(.leading, Self.chatIndent)
            }
        }
    }

    private func row(_ row: ProjectColumnRow, isFilled: Bool) -> some View {
        let chat = row.chat
        return Button { column.open(chat) } label: {
            column.chatRow(
                chat, [chats.ownerLabel(for: chat)],
                row.isSubagent || chat.children.isEmpty ? nil : column.state.chatIDs.contains(chat.id)
            ) {
                withAnimation(reduceMotion ? nil : .default) { column.state.toggleSubagents(of: chat.id) }
            }
            .padding(.leading, Self.chatIndent + (row.isSubagent ? 32 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(FlatRowButtonStyle())
        .background { if isFilled { RowInView(id: chat.id, state: column.state) } }
        .flatRow(isSelected: isFilled)
        .contextMenu { column.chatMenu(chat) }
    }

    private func retry() { chats.cache.invalidate(.key(chats.key)) }
}

/// Tells whether all of its row is in view.
private struct RowInView: View {
    let id: String
    let state: ProjectColumnState

    var body: some View {
        Color.clear
            .onGeometryChange(for: Bool.self) { row in
                row.bounds(of: .scrollView)?.contains(CGRect(origin: .zero, size: row.size)) == true
            } action: { isInView in
                if isInView { state.rowInView = id } else { left() }
            }
            .onDisappear(perform: left)
    }

    private func left() {
        if state.rowInView == id { state.rowInView = nil }
    }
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
