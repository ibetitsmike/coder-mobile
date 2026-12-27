import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The templates the user can create a workspace from
/// (`WorkspacesPage.tsx:73-95`): those of the organizations where they may
/// create one of their own, the most used first.
@MainActor
@Observable
public final class WorkspaceTemplatesModel {
    /// Nil until the first load ends.
    public private(set) var templates: [Template]?
    /// Templates exist, but the user may create a workspace from none.
    public private(set) var isDenied = false
    public private(set) var error: (any Error)?

    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isServerUnreachable: @MainActor () -> Bool = { false }
    public var isOffline: Bool { isServerUnreachable() }

    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let userID: String
    @ObservationIgnored private let deploymentURL: URL
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let remembersCreate: Bool
    @ObservationIgnored private let onAnswer: @MainActor (Bool) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(
        service: WorkspacesService, userID: String, deploymentURL: URL, cache: QueryCache,
        remembersCreate: Bool = false, onAnswer: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.service = service
        self.userID = userID
        self.deploymentURL = deploymentURL
        self.cache = cache
        self.remembersCreate = remembersCreate
        self.onAnswer = onAnswer
    }

    /// The entry points show only once it is known that creating works.
    /// Until the first load ends, the answer of the last start counts.
    public var canCreate: Bool {
        guard templates != nil else { return remembersCreate }
        return canCreate(in: nil)
    }

    /// The templates in an organization, or all of them when the organization
    /// is nil. Nil while the first load has not ended.
    public func templates(in organizationID: String?) -> [Template]? {
        guard let templates else { return nil }
        guard let organizationID else { return templates }
        return templates.filter { $0.organizationID == organizationID }
    }

    /// Whether the loaded templates include one in the organization.
    public func canCreate(in organizationID: String?) -> Bool {
        templates(in: organizationID)?.isEmpty == false
    }

    /// Reads both again; callers at the same time share one read.
    public func refresh() async {
        if let task { return await task.value }
        let task = Task { [service, userID] in
            do {
                let all = try await service.templates()
                let allowed = try await service.creatableOrganizations(Set(all.map(\.organizationID)), userID)
                templates = Self.sorted(all.filter { allowed.contains($0.organizationID) })
                isDenied = !all.isEmpty && allowed.isEmpty
                error = nil
                onAnswer(canCreate)
            } catch is CancellationError {
            } catch {
                self.error = error
            }
        }
        self.task = task
        await task.value
        self.task = nil
    }

    func makeForm(_ template: Template) -> CreateWorkspaceModel {
        CreateWorkspaceModel(template: template, userID: userID, deploymentURL: deploymentURL, service: service, cache: cache)
    }

    /// `activeDeveloperLabel` (`WorkspacesButton.tsx:131-138`).
    static func developers(_ template: Template) -> String {
        let count = template.activeUserCount ?? 0
        return count <= 0 ? L10n.string("create.developers.none") : L10n.plural("create.developers", count)
    }

    /// `sortTemplatesByUsersDesc`; equal counts keep the server's order.
    static func sorted(_ templates: [Template]) -> [Template] {
        templates.enumerated()
            .sorted { ($1.element.activeUserCount ?? 0, $0.offset) < ($0.element.activeUserCount ?? 0, $1.offset) }
            .map(\.element)
    }

    /// The picker's search, by either name.
    static func matches(_ template: Template, _ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || [template.displayName, template.name].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
