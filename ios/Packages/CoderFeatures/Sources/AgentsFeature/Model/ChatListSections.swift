import CoderModels
import Foundation

/// "Grouped by" (docs/06 section 2.5, `AgentSidebarGroupBy`).
public enum ChatListGroupBy: String, Sendable, Hashable {
    case date
    case chatStatus = "chat_status"
}

/// `TIME_GROUPS` (`AP/utils/timeGroups.ts:9-14`).
public enum ChatTimeGroup: CaseIterable, Sendable, Hashable {
    case today
    case yesterday
    case past7Days
    case older

    /// `getTimeGroup` (`AP/utils/timeGroups.ts:17-30`): local midnights, and a
    /// rolling seven days rather than the calendar week.
    public static func of(_ date: Date, now: Date, calendar: Calendar) -> ChatTimeGroup {
        Boundaries(now: now, calendar: calendar).group(of: date)
    }

    /// The local midnights a date is compared with, worked out once per list.
    struct Boundaries {
        let today: Date
        let yesterday: Date
        let weekAgo: Date

        init(now: Date, calendar: Calendar) {
            today = calendar.startOfDay(for: now)
            yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
            weekAgo = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        }

        func group(of date: Date) -> ChatTimeGroup {
            if date >= today { return .today }
            if date >= yesterday { return .yesterday }
            if date >= weekAgo { return .past7Days }
            return .older
        }
    }
}

/// One section of the chat list.
public struct ChatListSection: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case pinned
        case sharedWithYou
        case time(ChatTimeGroup)
        case status(ChatStatus)
    }

    public var kind: Kind
    /// Root chats in display order. Children come from `ChatTree`.
    public var chats: [Chat]

    public var id: Kind { kind }
}

/// `buildChatTree` (`AP/components/ChatsSidebar/tree/chatTree.ts:20-63`):
/// children embedded in `children`, plus any chat in the flat list whose
/// `parent_chat_id` names another loaded chat. Depth stays at one level.
public struct ChatTree: Sendable {
    public private(set) var rootIDs: [String] = []
    public private(set) var chatByID: [String: Chat] = [:]
    public private(set) var childrenByID: [String: [String]] = [:]
    public private(set) var parentByID: [String: String] = [:]

    public init(_ chats: [Chat]) {
        for chat in chats {
            chatByID[chat.id] = chat
            childrenByID[chat.id] = []
            for child in chat.children {
                chatByID[child.id] = child
                parentByID[child.id] = chat.id
                childrenByID[chat.id, default: []].append(child.id)
                childrenByID[child.id] = []
            }
        }
        for chat in chats {
            guard let parentID = chat.parentChatID, !parentID.isEmpty, parentID != chat.id,
                  chatByID[parentID] != nil, parentByID[chat.id] == nil else { continue }
            parentByID[chat.id] = parentID
            childrenByID[parentID, default: []].append(chat.id)
        }
        rootIDs = chats.map(\.id).filter { parentByID[$0] == nil }
    }

    public func children(of chatID: String) -> [Chat] {
        (childrenByID[chatID] ?? []).compactMap { chatByID[$0] }
    }
}

/// What the list renders: the sections of `ChatsPanel.tsx:209-447`, with
/// project chats inline and tagged instead of filed in folders
/// (DECISIONS.md O7).
public struct ChatListContent: Sendable {
    public var tree: ChatTree
    public var pinned: [Chat]
    public var sharedWithYou: [Chat]
    public var sections: [ChatListSection]
    /// The loaded projects by ID, for the rows' project tags.
    public var projectsByID: [String: ChatProject]

    /// The sections in render order: Pinned, Shared with you, then the
    /// non-empty date or status sections.
    public var allSections: [ChatListSection] {
        var result: [ChatListSection] = []
        if !pinned.isEmpty { result.append(ChatListSection(kind: .pinned, chats: pinned)) }
        if !sharedWithYou.isEmpty { result.append(ChatListSection(kind: .sharedWithYou, chats: sharedWithYou)) }
        return result + sections
    }

    func visibleRows(collapsed: Set<ChatListSection.Kind>, expanded: Set<String>) -> [Chat] {
        var rows: [Chat] = []
        for section in allSections where !collapsed.contains(section.kind) {
            for chat in section.chats {
                rows.append(chat)
                if expanded.contains(chat.id) { rows += tree.children(of: chat.id) }
            }
        }
        return rows
    }

    public var isEmpty: Bool {
        pinned.isEmpty && sharedWithYou.isEmpty && sections.isEmpty
    }

    /// The project a row is tagged with; none until the project list has it.
    public func project(of chat: Chat) -> ChatProject? {
        chat.projectID.flatMap { projectsByID[$0] }
    }

    /// - Parameters:
    ///   - chats: the loaded pages, flattened, in server order.
    ///   - projects: the projects rows are tagged with; nil while they load.
    public init(
        chats: [Chat],
        currentUserID: String,
        projects: [ChatProject]?,
        groupBy: ChatListGroupBy,
        now: Date,
        calendar: Calendar = .current
    ) {
        let tree = ChatTree(chats)
        self.tree = tree
        let roots = tree.rootIDs.compactMap { tree.chatByID[$0] }
        // `canManageChat`: owned means `owner_id` is the current user.
        let owned = roots.filter { $0.ownerID == currentUserID }
        pinned = owned.filter { $0.pinOrder > 0 }.sorted { $0.pinOrder < $1.pinOrder }
        sharedWithYou = roots.filter { $0.ownerID != currentUserID }
        let unpinned = owned.filter { $0.pinOrder == 0 }
        projectsByID = Dictionary((projects ?? []).map { ($0.id, $0) }) { first, _ in first }

        switch groupBy {
        case .chatStatus:
            sections = ChatStatus.groupOrder.map { status in
                ChatListSection(kind: .status(status), chats: unpinned.filter { $0.shownStatus == status })
            }
        case .date:
            let boundaries = ChatTimeGroup.Boundaries(now: now, calendar: calendar)
            var byGroup: [ChatTimeGroup: [Chat]] = [:]
            for chat in unpinned {
                byGroup[boundaries.group(of: chat.updatedAt.date), default: []].append(chat)
            }
            sections = ChatTimeGroup.allCases.map { group in
                ChatListSection(kind: .time(group), chats: byGroup[group] ?? [])
            }
        }
        sections.removeAll { $0.chats.isEmpty }
    }
}
