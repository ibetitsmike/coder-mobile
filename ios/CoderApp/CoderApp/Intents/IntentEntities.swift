import AgentsFeature
import AppIntents
import CoderAPI
import CoderModels
import ConversationFeature
import QueryCache

/// What any intent can fail with, in the words Siri reads.
enum CoderIntentError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case agentsUnavailable
    case locked
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Sign in to Coder first."
        case .agentsUnavailable: "This account cannot use Coder Agents."
        case .locked: "App lock is on. Open Coder to do this."
        case .failed(let message): "\(message)"
        }
    }
}

extension AppModel {
    /// - Parameter behindLock: True for what only opens a page, which the lock then covers.
    func intentSession(behindLock: Bool = false) throws(CoderIntentError) -> SignedInSession {
        guard let session = accountSession else { throw .signedOut }
        if session.canUseAgents == false { throw .agentsUnavailable }
        if requireBiometry, !behindLock { throw .locked }
        return session
    }
}

extension SignedInSession {
    /// The signed-in deployment an intent acts on, which the demo is not.
    static func forIntent(behindLock: Bool = false) throws(CoderIntentError) -> SignedInSession {
        try AppModel.shared.intentSession(behindLock: behindLock)
    }

    /// The workspaces, projects and models the new chat page offers now.
    func newChatOptions() async throws -> QuickChat.Options {
        do {
            return try await QuickChat.options(service: .live(client: client), cache: cache, storage: drafts)
        } catch {
            throw CoderIntentError.failed(error.message)
        }
    }
}

// MARK: Chat

struct ChatEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Chat"
    static let defaultQuery = ChatEntityQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ chat: Chat) {
        id = chat.id
        title = chat.title
    }

    /// A saved shortcut still opens its chat, behind the lock and without its title.
    init(lockedID: String) {
        id = lockedID
        title = String(localized: "Chat")
    }
}

/// The Agents list's chats, then the server for any it has not loaded.
struct ChatEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ChatEntity] {
        let session = try SignedInSession.forIntent(behindLock: true)
        if AppModel.shared.requireBiometry { return identifiers.map(ChatEntity.init(lockedID:)) }
        var found: [ChatEntity] = []
        for id in identifiers {
            if !session.agentsList.showsSavedRows, let chat = session.agentsList.chats?.first(where: { $0.id == id }) {
                found.append(ChatEntity(chat))
            } else if let chat = try? await session.client.send(API.getChat(chatID: id)) {
                found.append(ChatEntity(chat))
            }
        }
        return found
    }

    @MainActor
    func suggestedEntities() async throws -> [ChatEntity] {
        let session = try SignedInSession.forIntent()
        let chats = try await AgentsListService.live(client: session.client).chats(ChatListParams(), 0)
        return chats.filter { $0.parentChatID == nil }.map(ChatEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ChatEntity] {
        let session = try SignedInSession.forIntent()
        let chats = try await AgentsListService.live(client: session.client).search(string, nil)
        return chats.filter { $0.parentChatID == nil }.map(ChatEntity.init)
    }
}

// MARK: Workspace

struct WorkspaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workspace"
    static let defaultQuery = WorkspaceEntityQuery()

    let id: String
    let name: String
    let ownerName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(ownerName)")
    }

    init(_ workspace: Workspace) {
        id = workspace.id
        name = workspace.name
        ownerName = workspace.ownerName
    }
}

/// The workspaces the new chat page offers.
struct WorkspaceEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [WorkspaceEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [WorkspaceEntity] {
        try await SignedInSession.forIntent().newChatOptions().workspaces.map(WorkspaceEntity.init)
    }
}

// MARK: Project

struct ProjectEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = ProjectEntityQuery()

    let project: ChatProject
    var id: String { project.id }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(project.name)") }
}

/// The projects the new chat page offers.
struct ProjectEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ProjectEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ProjectEntity] {
        try await SignedInSession.forIntent().newChatOptions().projects.map(ProjectEntity.init)
    }
}

// MARK: Model

struct ModelEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Model"
    static let defaultQuery = ModelEntityQuery()

    let id: String
    let displayName: String
    let provider: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", subtitle: "\(provider)")
    }

    init(_ option: ModelSelectorOption) {
        id = option.id
        displayName = option.displayName
        provider = option.providerLabel ?? option.provider
    }
}

/// The models the new chat page offers.
struct ModelEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ModelEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ModelEntity] {
        try await SignedInSession.forIntent().newChatOptions().models.map(ModelEntity.init)
    }
}
