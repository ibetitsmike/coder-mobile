import CoderModels
import Foundation
import Observation

public enum AutomationChoice<Item: Sendable>: Sendable {
    case loading, failed, loaded([Item])

    public var items: [Item]? {
        switch self {
        case .loaded(let items): return items
        case .loading, .failed: return nil
        }
    }
}

@MainActor
@Observable
public final class AutomationChoices {
    private enum TargetResult: Sendable {
        case models(Result<[ModelSelectorOption], any Error>)
        case projects(Result<[ChatProject], any Error>)
    }

    @ObservationIgnored private let service: AutomationsService
    @ObservationIgnored private let userID: String
    @ObservationIgnored private var organizationsNumber = 0
    @ObservationIgnored private var targetOrganizationID: String?
    @ObservationIgnored private var targetNumber = 0
    @ObservationIgnored private var chatsNumber = 0
    @ObservationIgnored private var chatOrganizationID = ""
    @ObservationIgnored private var chatSearch = ""
    @ObservationIgnored private var nextChatOffset = 0

    public private(set) var organizations: AutomationChoice<Organization> = .loading
    public private(set) var models: AutomationChoice<ModelSelectorOption> = .loading
    public private(set) var projects: AutomationChoice<ChatProject> = .loading
    public private(set) var chats: AutomationChoice<Chat> = .loading
    public private(set) var hasMoreChats = false
    public private(set) var isLoadingMoreChats = false
    public private(set) var moreChatsFailed = false

    public init(service: AutomationsService, userID: String) {
        self.service = service
        self.userID = userID
    }

    public func loadOrganizations() async {
        guard !Task.isCancelled, organizations.items == nil else { return }
        let previous = organizations
        let number = organizationsNumber + 1
        organizationsNumber = number
        organizations = .loading
        var settled = false
        defer {
            if !settled, organizationsNumber == number { organizations = previous }
        }
        do {
            let rows = try await service.organizations()
            guard !Task.isCancelled, organizationsNumber == number else { return }
            let allowed = try await service.canCreate(rows.map(\.id))
            guard !Task.isCancelled, organizationsNumber == number else { return }
            organizations = .loaded(AutomationFeed.sortedOrganizations(rows).filter { allowed.contains($0.id) })
            settled = true
        } catch {
            guard organizationsNumber == number else { return }
            if Task.isCancelled || isAutomationCancellation(error) { return }
            organizations = .failed
            settled = true
        }
    }

    public func loadTarget(organizationID: String) async {
        guard !Task.isCancelled else { return }
        let previous = (targetOrganizationID, targetNumber, models, projects)
        let changed = previous.0 != organizationID
        let number = previous.1 + 1
        let readsModels = changed || models.items == nil
        let readsProjects = changed || projects.items == nil
        targetOrganizationID = organizationID
        targetNumber = number
        if readsModels { models = .loading }
        if readsProjects { projects = .loading }
        var settled = false
        defer {
            if !settled, targetNumber == number {
                targetOrganizationID = previous.0
                models = previous.2
                projects = previous.3
            }
        }
        let service = self.service
        let accepted = await withTaskGroup(of: TargetResult.self) { group -> Bool in
            if readsModels {
                group.addTask {
                    do { return .models(.success(try await service.models(organizationID))) }
                    catch { return .models(.failure(error)) }
                }
            }
            if readsProjects {
                group.addTask {
                    do { return .projects(.success(try await service.projects())) }
                    catch { return .projects(.failure(error)) }
                }
            }
            for await result in group {
                guard !Task.isCancelled, targetNumber == number else { return false }
                switch result {
                case .models(.success(let rows)): models = .loaded(rows)
                case .models(.failure(let error)):
                    if isAutomationCancellation(error) { models = previous.2 } else { models = .failed }
                case .projects(.success(let rows)):
                    projects = .loaded(rows.filter { $0.organizationID == organizationID })
                case .projects(.failure(let error)):
                    if isAutomationCancellation(error) { projects = previous.3 } else { projects = .failed }
                }
            }
            return true
        }
        guard accepted, !Task.isCancelled, targetNumber == number else { return }
        settled = true
    }

    public func loadChats(organizationID: String, search: String) async {
        guard !Task.isCancelled else { return }
        let previous = (chats, hasMoreChats, moreChatsFailed, nextChatOffset, chatOrganizationID, chatSearch)
        let number = chatsNumber + 1
        chatsNumber = number
        chatOrganizationID = organizationID
        chatSearch = search
        nextChatOffset = 0
        chats = .loading
        hasMoreChats = false
        moreChatsFailed = false
        isLoadingMoreChats = false
        var settled = false
        defer {
            if !settled, chatsNumber == number {
                chats = previous.0
                hasMoreChats = previous.1
                moreChatsFailed = previous.2
                nextChatOffset = previous.3
                chatOrganizationID = previous.4
                chatSearch = previous.5
                isLoadingMoreChats = false
            }
        }
        var rows: [Chat] = []
        var offset = 0
        var full = false
        do {
            for _ in 0..<5 {
                let page = try await service.chats(search, offset)
                guard !Task.isCancelled, chatsNumber == number else { return }
                rows.append(contentsOf: page.filter { fits($0, organizationID) })
                full = page.count == 50
                nextChatOffset = offset + page.count
                offset = nextChatOffset
                if !full || !rows.isEmpty { break }
            }
            chats = .loaded(Self.newestFirst(rows))
            hasMoreChats = full
            moreChatsFailed = false
            settled = true
        } catch {
            guard chatsNumber == number else { return }
            if Task.isCancelled || isAutomationCancellation(error) { return }
            chats = .failed
            hasMoreChats = false
            moreChatsFailed = false
            settled = true
        }
    }

    public func loadMoreChats() async {
        guard !Task.isCancelled, !isLoadingMoreChats, hasMoreChats, chats.items != nil else { return }
        let number = chatsNumber
        let organizationID = chatOrganizationID
        let search = chatSearch
        let offset = nextChatOffset
        isLoadingMoreChats = true
        defer {
            if chatsNumber == number { isLoadingMoreChats = false }
        }
        do {
            let page = try await service.chats(search, offset)
            guard !Task.isCancelled, chatsNumber == number else { return }
            var rows = chats.items ?? []
            var ids = Set(rows.map(\.id))
            for chat in page where fits(chat, organizationID) {
                if ids.insert(chat.id).inserted { rows.append(chat) }
            }
            chats = .loaded(Self.newestFirst(rows))
            hasMoreChats = page.count == 50
            nextChatOffset = offset + page.count
            moreChatsFailed = false
        } catch {
            guard chatsNumber == number else { return }
            if Task.isCancelled || isAutomationCancellation(error) { return }
            moreChatsFailed = true
        }
    }

    private func fits(_ chat: Chat, _ organizationID: String) -> Bool {
        chat.ownerID == userID && chat.organizationID == organizationID
            && chat.parentChatID == nil && !chat.archived
    }

    private static func newestFirst(_ rows: [Chat]) -> [Chat] {
        rows.sorted { $0.updatedAt > $1.updatedAt }
    }
}
