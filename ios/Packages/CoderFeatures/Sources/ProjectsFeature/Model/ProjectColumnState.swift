import CoderModels
import Observation
import QueryCache

/// What the right side of the wide layout shows of a project: its page, or a chat.
public struct OpenProjectItem: Equatable, Sendable {
    public let projectID: String
    /// The open chat, and after an open subagent the chat it belongs to.
    public let chatIDs: [String]

    public init(projectID: String, chatIDs: [String] = []) {
        self.projectID = projectID
        self.chatIDs = chatIDs
    }

    /// The chat with the fill among those `shown`. Nil gives it to the project.
    func filledChat(shown: [String]) -> String? { chatIDs.first(where: shown.contains) }
}

/// The projects whose chats the column shows, for one window and as long as the app runs. It also
/// brings the row of an open chat into view.
@MainActor
@Observable
public final class ProjectColumnState {
    /// What brings the row into view next.
    enum Step: Equatable {
        case wait
        case loadPage(Int)
        case scroll(to: String)
        case stop
    }

    /// The further pages that are loaded to find one open chat.
    static let searchedPages = 5

    public private(set) var ids: Set<String> = []
    /// The chats whose subagents show.
    private(set) var chatIDs: Set<String> = []
    /// The open chat whose row has to come into view.
    private(set) var revealing: OpenProjectItem?
    private var pagesSearched = 0
    @ObservationIgnored private var followed: OpenProjectItem?
    /// The chat that was chosen in the column, where the user sees its row.
    @ObservationIgnored private var chosen: String?
    /// The row with the fill, while all of it is in view.
    @ObservationIgnored var rowInView: String?

    public init() {}

    /// Opens the project of another page or chat. One closed by hand stays closed while the same one is open.
    public func follow(_ item: OpenProjectItem?) {
        guard let item, item != followed else { return }
        followed = item
        ids.insert(item.projectID)
        pagesSearched = 0
        revealing = item.chatIDs.isEmpty || item.chatIDs.first == chosen ? nil : item
        chosen = nil
    }

    func open(_ projectID: String) { ids.insert(projectID) }

    func toggle(_ projectID: String) {
        if ids.remove(projectID) == nil { ids.insert(projectID) }
        if revealing?.projectID == projectID { revealing = nil }
    }

    func toggleSubagents(of chatID: String) {
        if chatIDs.remove(chatID) == nil { chatIDs.insert(chatID) }
    }

    // MARK: The row of the open chat

    func choose(_ chatID: String) { chosen = chatID }

    func columnAppears(with item: OpenProjectItem?) {
        revealing = item?.chatIDs.isEmpty == false ? item : nil
    }

    /// The row is in view, or the user scrolled or left.
    func stopRevealing() { revealing = nil }

    func step(in chats: ProjectChats) -> Step {
        guard let revealing, revealing.projectID == chats.projectID, ids.contains(chats.projectID) else { return .stop }
        let state = chats.state
        guard let rows = chats.rows(expanded: chatIDs) else { return state.error == nil ? .wait : .stop }
        if let id = revealing.filledChat(shown: rows.map(\.id)) { return .scroll(to: id) }
        if state.fetchStatus != .idle { return .wait }
        guard state.error == nil, state.hasNextPage, pagesSearched < Self.searchedPages else { return .stop }
        return .loadPage(pagesSearched + 1)
    }

    func loadPage(of chats: ProjectChats) {
        chats.loadMore()
        // Before the list is observed nothing loads. Its first load then brings the next step.
        if chats.state.fetchStatus == .fetchingNextPage { pagesSearched += 1 }
    }
}

extension QueryCache {
    /// Nil for a chat outside projects, and while its project is not known.
    public func openProjectItem(ofChat chatID: String) -> OpenProjectItem? {
        func known(_ id: String) -> Chat? { data(.chatEntity(chatID: id), as: Chat.self) ?? findChatOrChildInListCaches(id) }
        guard let chat = known(chatID) else { return nil }
        let rootID = chat.costTreeID
        let projectID = chat.projectID ?? (rootID == chatID ? nil : known(rootID)?.projectID)
        return projectID.map { OpenProjectItem(projectID: $0, chatIDs: rootID == chatID ? [chatID] : [chatID, rootID]) }
    }
}
