import CoderModels
import CoderRealtime
import Foundation

struct DemoStoredMessage: Sendable {
    var message: ChatMessage
    /// The chat's snapshot version when the message was written.
    var version: Int64
}

struct DemoChat: Sendable {
    var chat: Chat
    /// Oldest first.
    var messages: [DemoStoredMessage]
    /// Messages sent during a turn, delivered when it ends.
    var queue: [ChatQueuedMessage] = []
    /// Rises by one with every change to the messages, the queue or the
    /// status (docs/05 section 2.4). A chat starts at 1.
    var snapshotVersion: Int64 = 1
    /// The snapshot version of the last queue change.
    var queueVersion: Int64 = 0
    /// The `message_part` events of the message being written, which a new
    /// stream connection gets again from the first one (section 2.5).
    var preview: [ChatStreamEvent] = []
    var turn: Task<Void, Never>?
    /// Counts the chat's turns. A turn that was interrupted has an older
    /// number and writes nothing more.
    var turnNumber = 0
    /// Each edit of a message: the first message it deleted and the
    /// snapshot version it was made at.
    var resets: [DemoHistoryReset] = []
}

struct DemoHistoryReset: Sendable {
    var fromMessageID: Int64
    var version: Int64
}

/// A file the user attached during the session.
struct DemoFile: Sendable {
    var name: String
    var mediaType: String
    var data: Data
}

/// What an open socket listens to.
enum DemoChannel: Hashable, Sendable {
    case chatWatch
    case chatStream(chatID: String)
    case workspace(id: String)
    /// Open, with nothing more to say after its first frame.
    case quiet
}

struct DemoSocket: Sendable {
    var channel: DemoChannel
    var continuation: AsyncThrowingStream<SocketSignal, any Error>.Continuation
}

/// Everything the demo deployment holds. It lives as long as its server
/// and is never written anywhere.
struct DemoState: Sendable {
    /// The fixtures the routes answer from, by name.
    var json: [String: JSONValue] = [:]
    var user: User
    /// The workspaces as the demo began, which a new workspace copies whatever
    /// the user did to them since.
    let originalWorkspaces: [JSONValue]
    var workspaces: [JSONValue]
    var chats: [DemoChat]
    /// What a chat created in the demo starts from.
    var newChat: Chat
    var nextMessageID: Int64
    var replies: [DemoReply]
    var nextReply = 0
    var files: [String: DemoFile] = [:]
    /// The build each workspace is running, by workspace ID.
    var runningBuilds: [String: Task<Void, Never>] = [:]
    /// Each build's parameter values, by build ID.
    var buildParameters: [String: [WorkspaceBuildParameter]] = [:]
    /// The agents of each stopped workspace, which a start brings back.
    var parkedAgents: [String: [JSONValue]]
    /// The workspace whose logs a new workspace's first build repeats.
    var firstBuildSource: [String: String] = [:]
    var projects: [JSONValue]
    /// The demo user's pinned projects and their `pin_order`.
    var projectPins: [String: Int] = [:]
    var projectInstructions: [String: ChatProjectInstructions]
    /// The shared projects' access lists; any other project is its owner's alone.
    var projectACLs: [String: ChatProjectACL]
    var projectSkills: [String: [Skill]] = [:]
    var preferences: UserPreferenceSettings
    var defaultSchedule: [String: JSONValue] = ["autostart_schedule": .string("")]
    var customPrompt = UserChatCustomPrompt(customPrompt: "")
    var compactionThresholds: [UserChatCompactionThreshold] = []
    var personalOverrides: UserChatPersonalModelOverridesResponse
    var skills: [Skill]
    var skillPreferences: OrganizationSkillPreferences
    /// Newest first, as the server lists them.
    var inbox: [InboxNotification]
    var sockets: [UUID: DemoSocket] = [:]
    /// "METHOD /path" of each route asked for and not served, once each.
    var unserved: [String] = []

    static let fixtureNames = [
        "buildinfo", "user", "experiments", "entitlements", "organizations", "chat-models", "ai-spend", "ai-spend-organizations", "ai-providers",
        "chat-costs", "chat-diffs", "git", "model-overrides", "provider-keys", "regions", "deployment-ssh",
        "workspace-quota", "templates", "template-versions", "workspace-builds", "build-logs", "build-timings",
        "agent-logs", "listening-ports",
    ]

    init(now: Date) throws {
        for name in Self.fixtureNames {
            json[name] = try DemoFixtures.value(name, now: now)
        }
        user = try DemoFixtures.decode(User.self, "user", now: now)
        // `user.json` is shared with Android, which has no picture for it.
        user.avatarURL = DemoServer.avatarPath
        if case .object(var me) = json["user"] {
            me["avatar_url"] = .string(DemoServer.avatarPath)
            json["user"] = .object(me)
        }
        workspaces = try DemoFixtures.decode([JSONValue].self, "workspaces", now: now)
        originalWorkspaces = workspaces
        for workspace in workspaces {
            let id = workspace["id"]?.stringValue ?? ""
            let nodeValues = DemoParameters.nodeValues[workspace["name"]?.stringValue ?? ""]
            for build in json["workspace-builds"]?[id]?.arrayValue ?? [] {
                guard let buildID = build["id"]?.stringValue else { continue }
                let versionID = build["template_version_id"]?.stringValue
                buildParameters[buildID] = versionID == DemoParameters.templateVersionID ? DemoParameters.defaults : nodeValues
            }
        }
        let messages = try DemoFixtures.decode([String: [ChatMessage]].self, "messages", now: now)
        chats = try DemoFixtures.decode([Chat].self, "chats", now: now).map { chat in
            // Version 0 is older than any `snapshot_version` a stream can
            // ask for, so the history is never replayed on a stream.
            DemoChat(chat: chat, messages: (messages[chat.id] ?? []).map { DemoStoredMessage(message: $0, version: 0) })
        }
        parkedAgents = try DemoFixtures.decode([String: [JSONValue]].self, "stopped-agents", now: now)
        newChat = try DemoFixtures.decode(Chat.self, "new-chat", now: now)
        nextMessageID = (messages.values.joined().map(\.id).max() ?? 0) + 1
        replies = try DemoFixtures.decode([DemoReply].self, "replies", now: now)
        projects = try DemoFixtures.decode([JSONValue].self, "projects", now: now)
        // "Mobile app" is pinned, "Storefront" is not.
        projectPins = ["f128273b-8938-5be4-bff5-8de3855b0d66": 1]
        projectInstructions = try DemoFixtures.decode([String: ChatProjectInstructions].self, "project-instructions", now: now)
        projectACLs = try DemoFixtures.decode([String: ChatProjectACL].self, "project-acls", now: now)
        preferences = try DemoFixtures.decode(UserPreferenceSettings.self, "preferences", now: now)
        personalOverrides = try DemoFixtures.decode(UserChatPersonalModelOverridesResponse.self, "personal-model-overrides", now: now)
        skills = try DemoFixtures.decode([Skill].self, "skills", now: now)
        skillPreferences = try DemoFixtures.decode(OrganizationSkillPreferences.self, "skill-preferences", now: now)
        inbox = try DemoFixtures.decode(ListInboxNotificationsResponse.self, "inbox", now: now).notifications
    }

    /// The start of every ID the demo gives to what is made during a
    /// session (a chat, a project, a build). A preference saved under such
    /// an ID can be found by it later, when the session that made it is gone.
    static let createdIDPrefix = "d3e0c0de-d3e0-"

    /// A UUID that starts with `createdIDPrefix`.
    static func newID() -> String {
        createdIDPrefix + UUID().uuidString.lowercased().dropFirst(createdIDPrefix.count)
    }

    func workspaceIndex(_ id: String) -> Int? {
        workspaces.firstIndex { $0["id"]?.stringValue == id }
    }

    func chatIndex(_ id: String) -> Int? {
        chats.firstIndex { $0.chat.id == id }
    }

    /// `GET /api/v2/chats`: the chats the `q` terms keep, newest first.
    func chatList(q: String, projectID: String? = nil, offset: Int, limit: Int) -> [Chat] {
        let filter = DemoChatFilter(q)
        let matches = chats.filter { chat in
            (projectID.map { chat.chat.projectID == $0 } ?? true) && filter.keeps(chat.chat)
                && (filter.search.isEmpty || chat.contains(filter.search))
        }.map(\.chat).sorted { $0.updatedAt > $1.updatedAt }
        return Array(matches.dropFirst(offset).prefix(limit))
    }

    /// `GET /api/v2/chats/{chat}/messages` (docs/04 section 3.1).
    func messagesPage(_ index: Int, beforeID: Int64?, afterID: Int64?, limit: Int) -> ChatMessagesResponse {
        let chat = chats[index]
        let all = chat.messages.map(\.message)
        let inRange = all.filter { message in
            (beforeID.map { message.id < $0 } ?? true) && (afterID.map { message.id > $0 } ?? true)
        }
        // Only an `after_id` poll reads forward; every other page is the
        // newest messages of its range, newest first.
        let ascending = afterID != nil && beforeID == nil
        let page = ascending ? Array(inRange.prefix(limit)) : Array(inRange.suffix(limit).reversed())
        let oldest = page.map(\.id).min()
        let turnStart = ascending ? nil : oldest.flatMap { oldest in
            all.last { $0.role == .user && $0.id <= oldest }?.id
        }
        let isNewest = beforeID == nil && afterID == nil
        return ChatMessagesResponse(
            messages: page,
            queuedMessages: isNewest ? chat.queue : [],
            hasMore: ascending ? inRange.count > page.count : oldest.map { oldest in all.contains { $0.id < oldest } } ?? false,
            turnStartID: turnStart,
            snapshotVersion: isNewest ? Int(chat.snapshotVersion) : nil
        )
    }

    /// `GET /api/v2/workspaces`: the `owner:` term and the bare name words
    /// of `q`. Other terms are ignored.
    func workspaceList(q: String, offset: Int, limit: Int) -> [JSONValue] {
        var matches = workspaces.filter { $0["latest_build"]?["status"]?.stringValue != "deleted" }
        for term in q.split(separator: " ") {
            if let colon = term.firstIndex(of: ":") {
                let key = term[..<colon], value = term[term.index(after: colon)...]
                if key == "owner", value != "me", value != user.username { matches = [] }
            } else {
                matches = matches.filter { $0["name"]?.stringValue?.localizedCaseInsensitiveContains(term) ?? false }
            }
        }
        let page = matches.dropFirst(offset)
        return Array(limit > 0 ? page.prefix(limit) : page)
    }
}

/// The chat list's `q` terms this server reads, with the server's defaults
/// (`searchquery.Chats`): archived chats are hidden and only the caller's
/// own chats are listed. Other terms are ignored.
struct DemoChatFilter {
    private var archived: Bool? = false
    private var hasUnread: Bool?
    private var statuses: [String] = []
    private var pullRequests: [String] = []
    private var sources: [String] = []
    private var title = ""
    private var diffURL = ""
    /// The `search:` term: text to find in a chat's title or messages.
    private(set) var search = ""

    /// The terms of `q`: split at spaces outside double quotes.
    private static func terms(_ q: String) -> [String] {
        var terms: [String] = [], term = "", quoted = false
        for character in q {
            if character == "\"" {
                quoted.toggle()
            } else if character == " ", !quoted {
                if !term.isEmpty { terms.append(term) }
                term = ""
            } else {
                term.append(character)
            }
        }
        return term.isEmpty ? terms : terms + [term]
    }

    init(_ q: String) {
        for term in Self.terms(q) {
            guard let colon = term.firstIndex(of: ":") else { continue }
            let value = String(term[term.index(after: colon)...])
            let values = value.split(separator: ",").map(String.init)
            switch term[..<colon].lowercased() {
            case "archived": archived = Bool(value)
            case "has_unread": hasUnread = Bool(value)
            case "status": statuses = values
            case "pr_status": pullRequests = values
            case "source": sources = values
            case "title": title = value
            case "diff_url": diffURL = value
            case "search": search = value.trimmingCharacters(in: .whitespaces)
            default: break
            }
        }
    }

    func keeps(_ chat: Chat) -> Bool {
        if let archived, chat.archived != archived { return false }
        if let hasUnread, chat.hasUnread != hasUnread { return false }
        if !statuses.isEmpty, !statuses.contains(chat.status.rawValue) { return false }
        // Every demo chat belongs to the demo user and none is shared.
        if !sources.isEmpty, !sources.contains(ChatListSource.createdByMe.rawValue), !sources.contains("all") { return false }
        if !pullRequests.isEmpty {
            // `chats.sql`: an open draft counts as "draft", and "none" means
            // no ref with a pull request state.
            let states = (chat.diffStatuses ?? []).compactMap { status -> String? in
                guard let state = status.pullRequestState, !state.isEmpty else { return nil }
                return state == "open" && status.pullRequestDraft ? "draft" : state
            }
            let none = pullRequests.contains("none") && states.isEmpty
            guard none || states.contains(where: pullRequests.contains) else { return false }
        }
        if !diffURL.isEmpty, !(chat.diffStatuses ?? []).contains(where: { $0.url == diffURL }) { return false }
        return title.isEmpty || chat.title.localizedCaseInsensitiveContains(title)
    }
}

extension DemoChat {
    /// Whether the chat's title or the text of a message has `text`.
    func contains(_ text: String) -> Bool {
        chat.title.localizedCaseInsensitiveContains(text) || messages.contains { stored in
            DemoState.text(of: stored.message.content ?? []).localizedCaseInsensitiveContains(text)
        }
    }
}

extension JSONValue {
    var boolValue: Bool? {
        if case .bool(let value) = self { value } else { nil }
    }

    /// Sets a key of an object. Any other value is left as it is.
    mutating func set(_ key: String, _ value: JSONValue) {
        guard case .object(var object) = self else { return }
        object[key] = value
        self = .object(object)
    }
}
