import CoderModels
import Foundation
import Observation
import os
import Synchronization

/// The network side of the region choice.
public struct WorkspaceProxyService: Sendable {
    public var regions: @Sendable () async throws -> RegionsResponse
    public var latency: LatencyProbe

    public init(
        regions: @escaping @Sendable () async throws -> RegionsResponse,
        latency: LatencyProbe = LatencyProbe { _ in nil }
    ) {
        self.regions = regions
        self.latency = latency
    }
}

/// The saved region, and whether the app picked it rather than the user.
public struct ProxyChoice: Codable, Hashable, Sendable {
    public var id: String
    public var auto: Bool

    public init(id: String, auto: Bool) {
        self.id = id
        self.auto = auto
    }
}

/// Where an account's region choice is kept: the web's
/// `user-selected-proxy` (`ProxyContext.tsx:296-313`), one per deployment.
public struct ProxyChoiceStore: Sendable {
    public var read: @Sendable () -> ProxyChoice?
    public var write: @Sendable (ProxyChoice) -> Void

    public init(read: @escaping @Sendable () -> ProxyChoice?, write: @escaping @Sendable (ProxyChoice) -> Void) {
        self.read = read
        self.write = write
    }

    public static func key(deployment: String) -> String {
        "user-selected-proxy.\(deployment)"
    }

    /// Keeps the choice as JSON.
    public init(data: @escaping @Sendable () -> Data?, write: @escaping @Sendable (Data?) -> Void) {
        self.init(
            read: { data().flatMap { try? JSONDecoder().decode(ProxyChoice.self, from: $0) } },
            write: { write(try? JSONEncoder().encode($0)) }
        )
    }

    public static func inMemory(_ initial: ProxyChoice? = nil) -> ProxyChoiceStore {
        let value = Mutex(initial)
        return ProxyChoiceStore(read: { value.withLock { $0 } }, write: { choice in value.withLock { $0 = choice } })
    }
}

/// The workspace proxy region one signed-in session's app links, port links
/// and terminals go through (`site/src/contexts/ProxyContext.tsx`). It owns
/// the session's `/regions` request: one when first asked, then again on
/// return to the foreground, and at most every 15 seconds when the list
/// opens or a terminal could not reach the proxy.
@MainActor
@Observable
public final class WorkspaceProxyModel {
    public private(set) var regions: [Region] = []
    public private(set) var hasLoadedRegions = false
    /// The last check of each healthy region; missing when it timed out or
    /// was never measured.
    public private(set) var latencies: [String: ProxyLatency] = [:]
    public private(set) var isRefreshingLatencies = false
    public private(set) var hasRefreshedLatencies = false
    public private(set) var choice: ProxyChoice?
    /// `/regions` requests this session, for the harness logs and tests.
    @ObservationIgnored public private(set) var regionsRequests = 0

    @ObservationIgnored private let service: WorkspaceProxyService
    @ObservationIgnored private let store: ProxyChoiceStore
    @ObservationIgnored private let allowsHTTP: Bool
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var lastRegionsRequest: Date?
    @ObservationIgnored private let route = ProxyRoute()

    static let latencyLifetime: TimeInterval = 30
    static let refetchInterval: TimeInterval = 15
    /// More regions than any real deployment has; the rest stay unmeasured.
    static let checkLimit = 64
    static let checksAtOnce = 6

    public init(service: WorkspaceProxyService, store: ProxyChoiceStore = .inMemory(), allowsHTTP: Bool = false, now: @escaping @Sendable () -> Date = Date.init) {
        self.service = service
        self.store = store
        self.allowsHTTP = allowsHTTP
        self.now = now
        choice = store.read()
    }

    /// The region in use: the saved one while it is listed and healthy,
    /// else the primary. Nil until the regions load or when they fail.
    public var region: Region? {
        WorkspaceProxySelection.preferred(regions, savedID: choice?.id)
    }

    /// The choice shows only on a deployment with workspace proxies.
    public var offersChoice: Bool { regions.count > 1 }

    /// The app picked the region in use and the user has not picked since.
    public var isAutoSelected: Bool {
        guard let choice, choice.auto else { return false }
        return region?.id == choice.id
    }

    /// The saved region while it is listed but unhealthy, so the primary
    /// stands in.
    public var unhealthySavedRegion: Region? {
        regions.first { $0.id == choice?.id && !$0.healthy }
    }

    public var sortedRegions: [Region] {
        WorkspaceProxySelection.sorted(regions, latencies: latencies)
    }

    /// The proxy's URL for a connection made off the main actor, nil for
    /// the primary and while the regions load.
    public nonisolated func proxyBaseURL() -> URL? {
        route.value
    }

    /// The session's first `/regions` request; later calls wait for it or
    /// return at once.
    public func load() async {
        if hasLoadedRegions { return }
        if let loading { return await loading.value }
        let task = Task { await fetchRegions() }
        loading = task
        await task.value
    }

    /// On return to the foreground.
    public func refetchRegions() async {
        guard hasLoadedRegions else { return await load() }
        await fetchRegions()
    }

    /// When the list opens or a terminal could not reach the proxy: at
    /// most once per `refetchInterval`.
    public func refetchRegionsIfStale() async {
        guard hasLoadedRegions else { return await load() }
        if let last = lastRegionsRequest, now().timeIntervalSince(last) < Self.refetchInterval { return }
        await fetchRegions()
    }

    /// For the terminal's router, from any thread.
    public nonisolated func proxyHandshakeFailed() {
        Task { @MainActor [weak self] in await self?.refetchRegionsIfStale() }
    }

    /// Checks every healthy region whose last check is older than 30
    /// seconds, or all of them with `force` ("Refresh latencies"). The
    /// results land together, so the list keeps its order while it waits.
    public func refreshLatencies(force: Bool = false) async {
        guard !isRefreshingLatencies else { return }
        let current = now()
        let due = regions.filter { region in
            guard region.healthy else { return false }
            guard !force, let last = latencies[region.id] else { return true }
            return current.timeIntervalSince(last.at) >= Self.latencyLifetime
        }.prefix(Self.checkLimit)
        guard !due.isEmpty else { return }
        isRefreshingLatencies = true
        let probe = service.latency
        let results = await withTaskGroup(of: (String, ProxyLatency?).self) { group in
            var waiting = due.makeIterator()
            func checkNext() {
                guard let region = waiting.next() else { return }
                group.addTask { (region.id, await probe.measure(region)) }
            }
            for _ in 0..<Self.checksAtOnce { checkNext() }
            var results: [(String, ProxyLatency?)] = []
            while let result = await group.next() {
                results.append(result)
                checkNext()
            }
            return results
        }
        for (id, latency) in results {
            latencies[id] = latency
        }
        isRefreshingLatencies = false
        hasRefreshedLatencies = true
    }

    /// The user's pick; an unhealthy region is refused
    /// (`ProxyMenu.tsx:150-157`).
    @discardableResult
    public func select(_ region: Region) -> Bool {
        guard region.healthy, regions.contains(where: { $0.id == region.id }) else { return false }
        save(ProxyChoice(id: region.id, auto: false))
        return true
    }

    private func fetchRegions() async {
        lastRegionsRequest = now()
        regionsRequests += 1
        Logger.proxy.info("GET /api/v2/regions, request \(self.regionsRequests, privacy: .public) of this session")
        if let response = try? await service.regions() {
            regions = response.regions
        }
        hasLoadedRegions = true
        publishRoute()
        if choice == nil, offersChoice {
            await refreshLatencies()
            autoSelect()
        }
    }

    /// Once, with nothing saved and every healthy region checked: the
    /// fastest healthy region, else the primary, saved as the app's pick
    /// (`ProxyContext.tsx:148-167`).
    private func autoSelect() {
        guard choice == nil,
              let pick = WorkspaceProxySelection.fastest(regions, latencies: latencies) ?? regions.first(where: \.isPrimary)
        else { return }
        save(ProxyChoice(id: pick.id, auto: true))
    }

    private func save(_ choice: ProxyChoice) {
        self.choice = choice
        store.write(choice)
        publishRoute()
    }

    private func publishRoute() {
        let base = region.flatMap { $0.isPrimary ? nil : WorkspaceProxySelection.address(of: $0, allowsHTTP: allowsHTTP) }
        route.set(base)
    }
}

/// The proxy URL the terminal reads before each connect attempt.
private final class ProxyRoute: Sendable {
    private let base = Mutex<URL?>(nil)

    var value: URL? { base.withLock { $0 } }

    func set(_ url: URL?) {
        base.withLock { $0 = url }
    }
}

extension Logger {
    static let proxy = Logger(subsystem: "com.coder.ios", category: "proxy")
}
