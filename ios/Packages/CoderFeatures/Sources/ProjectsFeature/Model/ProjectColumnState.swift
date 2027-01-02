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

/// The projects whose chats the column shows, for one window and as long as the app runs.
@MainActor
@Observable
public final class ExpandedProjects {
    public private(set) var ids: Set<String> = []
    /// The chats whose subagents show.
    private(set) var chatIDs: Set<String> = []
    @ObservationIgnored private var followed: OpenProjectItem?

    public init() {}

    /// Opens the project of another page or chat. One closed by hand stays closed while the same one is open.
    public func follow(_ item: OpenProjectItem?) {
        guard let item, item != followed else { return }
        followed = item
        ids.insert(item.projectID)
    }

    func open(_ projectID: String) { ids.insert(projectID) }

    func toggle(_ projectID: String) {
        if ids.remove(projectID) == nil { ids.insert(projectID) }
    }

    func toggleSubagents(of chatID: String) {
        if chatIDs.remove(chatID) == nil { chatIDs.insert(chatID) }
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
