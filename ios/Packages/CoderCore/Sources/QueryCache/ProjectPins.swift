import CoderModels
import Foundation
import Observation

/// The project summaries query and the pin mutations of
/// `site/src/api/queries/chatProjects.ts:39-239`. One instance serves the
/// account session, so a server without the pin routes hides every pin
/// control once any of them answers 404.
@MainActor
@Observable
public final class ProjectPins {
    public struct Service: Sendable {
        public var summaries: @Sendable () async throws -> [ChatProjectSummary]
        public var pin: @Sendable (_ organizationID: String, _ projectID: String) async throws -> Void
        public var unpin: @Sendable (_ organizationID: String, _ projectID: String) async throws -> Void
        public var reorder: @Sendable (_ projectIDs: [String]) async throws -> Void

        public init(
            summaries: @escaping @Sendable () async throws -> [ChatProjectSummary],
            pin: @escaping @Sendable (_ organizationID: String, _ projectID: String) async throws -> Void,
            unpin: @escaping @Sendable (_ organizationID: String, _ projectID: String) async throws -> Void,
            reorder: @escaping @Sendable (_ projectIDs: [String]) async throws -> Void
        ) {
            self.summaries = summaries
            self.pin = pin
            self.unpin = unpin
            self.reorder = reorder
        }
    }

    /// What a service throws for a 404 from a pin route: the server
    /// predates the pins (coder/coder#32025).
    public struct RouteMissing: Error {
        public init() {}
    }

    public let cache: QueryCache
    @ObservationIgnored private let service: Service
    /// A pin route answered 404 during this session.
    public private(set) var routesMissing = false
    /// Pin, unpin and reorder in flight, which share the web's
    /// `projectPinsMutationKey`.
    @ObservationIgnored private var pending = 0
    /// Projects whose unpin is in flight: a summaries fetch that lands first
    /// still shows them unpinned (`queries/chatProjects.ts:56-86`).
    @ObservationIgnored private var unpinning: [String: Int] = [:]

    public init(cache: QueryCache, service: Service) {
        self.cache = cache
        self.service = service
    }

    /// `chatProjectSummaries()`, refetched on return to the foreground as
    /// the web refetches on window focus.
    public var query: QueryDefinition<[ChatProjectSummary]> {
        let fetch = service.summaries
        return QueryDefinition(key: .chatProjectSummaries, options: QueryOptions(refetchOnForeground: true)) { [weak self] in
            let summaries = try await fetch()
            return await self?.maskingPendingUnpins(summaries) ?? summaries
        }
    }

    /// Nil until the summaries load, and when they fail.
    public var summaries: [ChatProjectSummary]? {
        cache.data(.chatProjectSummaries, as: [ChatProjectSummary].self)
    }

    /// Pin controls show only once the summaries say what is pinned.
    public var canPin: Bool { !routesMissing && summaries != nil }

    public func isPinned(_ projectID: String) -> Bool {
        summaries?.first { $0.projectID == projectID }?.pinned == true
    }

    /// `getPinnedProjectSummaries`: the pinned project IDs, lowest
    /// `pin_order` first.
    public var pinnedIDs: [String] {
        Self.pinnedIDs(summaries ?? [])
    }

    public nonisolated static func pinnedIDs(_ summaries: [ChatProjectSummary]) -> [String] {
        summaries.filter(\.pinned).sorted { $0.pinOrder < $1.pinOrder }.map(\.projectID)
    }

    // MARK: Mutations

    /// `pinChatProject`. Unlike the web the pin shows at once, last in
    /// the pinned order, as the server places it.
    public func pin(_ project: ChatProject) async throws {
        cache.cancel(.key(.chatProjectSummaries))
        let previous = summaries?.first { $0.projectID == project.id }
        let order = (summaries ?? []).filter(\.pinned).map(\.pinOrder).max().map { $0 == .max ? $0 : $0 + 1 } ?? 1
        cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { summaries in
            guard var summaries else { return nil }
            if let index = summaries.firstIndex(where: { $0.projectID == project.id }) {
                guard !summaries[index].pinned else { return nil }
                summaries[index].pinned = true
                summaries[index].pinOrder = order
            } else {
                summaries.append(ChatProjectSummary(projectID: project.id, pinned: true, pinOrder: order))
            }
            return summaries
        }
        try await run {
            try await service.pin(project.organizationID, project.id)
        } rollBack: {
            restorePin(of: project.id, to: previous)
        }
    }

    /// `unpinChatProject`. A failure restores only this project's pin.
    public func unpin(_ project: ChatProject) async throws {
        cache.cancel(.key(.chatProjectSummaries))
        let previous = summaries?.first { $0.projectID == project.id }
        unpinning[project.id, default: 0] += 1
        defer {
            unpinning[project.id, default: 1] -= 1
            if unpinning[project.id] == 0 { unpinning[project.id] = nil }
        }
        setPin(of: project.id, pinned: false, order: 0)
        try await run(refetchAfterFailure: false) {
            try await service.unpin(project.organizationID, project.id)
        } rollBack: {
            cache.cancel(.key(.chatProjectSummaries))
            restorePin(of: project.id, to: previous)
        }
    }

    /// `reorderChatProjectPins`: the listed pins take 1, 2, ... in that
    /// order and the others follow in their current order.
    public func reorder(_ projectIDs: [String]) async throws {
        cache.cancel(.key(.chatProjectSummaries))
        let previous = summaries
        let place = Dictionary(projectIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let orders = Dictionary(uniqueKeysWithValues: pinnedIDs
            .enumerated()
            .sorted { (place[$0.element] ?? projectIDs.count, $0.offset) < (place[$1.element] ?? projectIDs.count, $1.offset) }
            .enumerated()
            .map { ($1.element, $0 + 1) })
        cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { summaries in
            summaries?.map { summary in
                guard let order = orders[summary.projectID] else { return summary }
                var summary = summary
                summary.pinOrder = order
                return summary
            }
        }
        try await run {
            try await service.reorder(projectIDs)
        } rollBack: {
            if let previous { cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { _ in previous } }
        }
    }

    /// Moves a pinned project `offset` places in the pinned order, for
    /// "Move up" and "Move down".
    public func movePinned(_ projectID: String, by offset: Int) async throws {
        var order = pinnedIDs
        guard let index = order.firstIndex(of: projectID) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        try await reorder(order)
    }

    // MARK: Internals

    /// Runs a pin request. On failure it rolls back when no other pin change
    /// is pending; a 404 marks the routes missing and is not rethrown, so
    /// no toast shows. The last change to settle refetches the summaries.
    private func run(
        refetchAfterFailure: Bool = true,
        _ request: () async throws -> Void,
        rollBack: () -> Void
    ) async throws {
        pending += 1
        var failed = false
        defer {
            if pending <= 1, !failed || refetchAfterFailure { cache.invalidate(.key(.chatProjectSummaries)) }
            pending -= 1
        }
        do {
            try await request()
        } catch {
            failed = true
            if pending <= 1 { rollBack() }
            if error is RouteMissing {
                routesMissing = true
                return
            }
            throw error
        }
    }

    private func setPin(of projectID: String, pinned: Bool, order: Int) {
        cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { summaries in
            summaries?.map { summary in
                guard summary.projectID == projectID else { return summary }
                var summary = summary
                summary.pinned = pinned
                summary.pinOrder = order
                return summary
            }
        }
    }

    private func restorePin(of projectID: String, to previous: ChatProjectSummary?) {
        guard let previous else {
            cache.setData(.chatProjectSummaries, as: [ChatProjectSummary].self) { $0?.filter { $0.projectID != projectID } }
            return
        }
        setPin(of: projectID, pinned: previous.pinned, order: previous.pinOrder)
    }

    private func maskingPendingUnpins(_ summaries: [ChatProjectSummary]) -> [ChatProjectSummary] {
        guard !unpinning.isEmpty else { return summaries }
        return summaries.map { summary in
            guard unpinning[summary.projectID] != nil else { return summary }
            var summary = summary
            summary.pinned = false
            summary.pinOrder = 0
            return summary
        }
    }
}
