import CoderAPI
import CoderModels
import Foundation
import Synchronization
import Testing
@testable import PortsFeature

@MainActor
@Suite("Workspace proxy region")
struct WorkspaceProxyModelTests {
    nonisolated static func region(_ id: String, healthy: Bool = true) -> Region {
        Region(
            id: id, name: id, displayName: id.capitalized, healthy: healthy,
            pathAppURL: "https://\(id).example.com", wildcardHostname: "*.\(id).example.com"
        )
    }

    nonisolated static let all = [region("primary"), region("sydney"), region("paris"), region("frankfurt", healthy: false)]

    final class Deployment: Sendable {
        let regions = LockedValue(WorkspaceProxyModelTests.all)
        let regionCalls = LockedValue(0)
        let latencies = LockedValue<[String: Double]>(["primary": 120, "sydney": 38, "paris": 90])
        let probes = LockedValue<[String]>([])
        let clock = LockedValue(Date(timeIntervalSince1970: 1_000_000))
        /// Regions whose checks are held.
        let held = LockedValue<Set<String>>([])

        var service: WorkspaceProxyService {
            WorkspaceProxyService(
                regions: { [self] in
                    regionCalls.withLock { $0 += 1 }
                    return RegionsResponse(regions: regions.value)
                },
                latency: LatencyProbe { [self] region in
                    probes.withLock { $0.append(region.id) }
                    while held.value.contains(region.id) { try? await Task.sleep(for: .milliseconds(5)) }
                    return latencies.value[region.id].map { ProxyLatency(milliseconds: $0, accurate: true, at: clock.value) }
                }
            )
        }

        func advance(_ seconds: TimeInterval) {
            clock.withLock { $0 += seconds }
        }
    }

    let deployment = Deployment()

    private func model(saved: ProxyChoice? = nil, store: ProxyChoiceStore? = nil) -> WorkspaceProxyModel {
        let clock = deployment.clock
        return WorkspaceProxyModel(service: deployment.service, store: store ?? .inMemory(saved), now: { clock.value })
    }

    @Test func aLongListIsCheckedAFewAtATimeAndOnlyInPart() async throws {
        let ids = (0..<1000).map { "r\($0)" }
        deployment.regions.withLock { $0 = [Self.region("primary")] + ids.map { Self.region($0) } }
        deployment.held.withLock { $0 = Set(ids) }
        let model = model()
        let load = Task { await model.load() }
        while deployment.probes.value.count < WorkspaceProxyModel.checksAtOnce { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        // The primary's check is over, so one more has started.
        #expect(deployment.probes.value.count <= WorkspaceProxyModel.checksAtOnce + 1)
        deployment.held.withLock { $0 = [] }
        await load.value
        #expect(deployment.probes.value.count == WorkspaceProxyModel.checkLimit)
        #expect(model.regions.count == 1001)
    }

    @Test func aRegionOverHTTPIsNoRouteOfAnHTTPSDeployment() async {
        var region = Self.region("sydney")
        region.pathAppURL = "http://sydney.example.com"
        deployment.regions.withLock { [region] in $0 = [Self.region("primary"), region] }
        for allowsHTTP in [false, true] {
            let model = WorkspaceProxyModel(
                service: deployment.service, store: .inMemory(ProxyChoice(id: "sydney", auto: false)), allowsHTTP: allowsHTTP
            )
            await model.load()
            #expect((model.proxyBaseURL() != nil) == allowsHTTP)
        }
    }

    @Test func loadsRegionsOncePerSession() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        async let first: Void = model.load()
        async let second: Void = model.load()
        _ = await (first, second)
        await model.load()

        #expect(deployment.regionCalls.value == 1)
        #expect(model.regionsRequests == 1)
        #expect(model.region?.id == "paris")
    }

    @Test func proxyRowHiddenWithOneRegion() async {
        deployment.regions.value = [Self.region("primary")]
        let model = model()
        await model.load()

        #expect(!model.offersChoice)
        #expect(deployment.probes.value.isEmpty)
        #expect(model.choice == nil)
        #expect(model.region?.id == "primary")
        #expect(model.proxyBaseURL() == nil)
    }

    @Test func autoSelectsOnceAndSaves() async {
        let store = ProxyChoiceStore.inMemory()
        let model = model(store: store)
        await model.load()

        #expect(Set(deployment.probes.value) == ["primary", "sydney", "paris"])
        #expect(model.choice == ProxyChoice(id: "sydney", auto: true))
        #expect(store.read() == ProxyChoice(id: "sydney", auto: true))
        #expect(model.isAutoSelected)
        #expect(model.settingsValue == "Sydney (auto) · 38 ms")
        #expect(model.proxyBaseURL() == URL(string: "https://sydney.example.com"))

        deployment.latencies.value = ["primary": 10, "sydney": 400, "paris": 90]
        deployment.advance(60)
        await model.refetchRegions()
        await model.refreshLatencies()
        #expect(model.choice == ProxyChoice(id: "sydney", auto: true))
    }

    @Test func autoSelectFallsToPrimaryWithoutLatencies() async {
        deployment.latencies.value = [:]
        let model = model()
        await model.load()
        #expect(model.choice == ProxyChoice(id: "primary", auto: true))
        #expect(model.settingsValue == "Primary (auto)")
    }

    @Test func autoSelectNeverOverridesSaved() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()

        #expect(deployment.probes.value.isEmpty)
        #expect(model.choice == ProxyChoice(id: "paris", auto: false))
        #expect(!model.isAutoSelected)
    }

    @Test func manualPickEndsAuto() async {
        let model = model()
        await model.load()
        #expect(model.select(Self.region("primary")))

        #expect(model.choice == ProxyChoice(id: "primary", auto: false))
        #expect(!model.isAutoSelected)
        #expect(model.settingsValue == "Primary · 120 ms")
        #expect(model.proxyBaseURL() == nil)
    }

    @Test func unhealthyRegionIsRefused() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        #expect(!model.select(Self.region("frankfurt", healthy: false)))
        #expect(model.choice?.id == "paris")
    }

    @Test func refreshLatenciesRemeasures() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        await model.refreshLatencies()
        #expect(deployment.probes.value.count == 3)

        await model.refreshLatencies(force: true)
        #expect(deployment.probes.value.count == 6)
        #expect(model.hasRefreshedLatencies)
        #expect(!model.isRefreshingLatencies)
    }

    @Test func refreshKeepsOrderUntilResults() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        await model.refreshLatencies()
        let before = model.sortedRegions.map(\.id)
        #expect(before == ["sydney", "paris", "primary", "frankfurt"])

        deployment.latencies.value = ["primary": 10, "sydney": 400, "paris": 90]
        // Primary and Sydney answer at once; Paris is still out.
        deployment.held.value = ["paris"]
        let refresh = Task { await model.refreshLatencies(force: true) }
        for _ in 0..<400 where deployment.probes.value.count < 6 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.isRefreshingLatencies)
        #expect(model.sortedRegions.map(\.id) == before)
        #expect(model.region?.id == "paris")

        deployment.held.value = []
        await refresh.value
        #expect(model.sortedRegions.map(\.id) == ["primary", "paris", "sydney", "frankfurt"])
        #expect(model.region?.id == "paris")
    }

    @Test func latenciesCachedFor30Seconds() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        await model.refreshLatencies()
        deployment.advance(29)
        await model.refreshLatencies()
        #expect(deployment.probes.value.count == 3)
        deployment.advance(1)
        await model.refreshLatencies()
        #expect(deployment.probes.value.count == 6)
    }

    @Test func probeTimeoutIsNotAvailable() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        await model.refreshLatencies()
        #expect(model.latencies["paris"]?.milliseconds == 90)

        deployment.latencies.value = ["primary": 120, "sydney": 38]
        await model.refreshLatencies(force: true)
        #expect(model.latencies["paris"] == nil)
        #expect(model.settingsValue == "Paris")
    }

    @Test func foregroundRefetchesRegions() async {
        let model = model(saved: ProxyChoice(id: "paris", auto: false))
        await model.load()
        await model.refetchRegions()
        #expect(deployment.regionCalls.value == 2)

        await model.refetchRegionsIfStale()
        #expect(deployment.regionCalls.value == 2)
        deployment.advance(15)
        await model.refetchRegionsIfStale()
        #expect(deployment.regionCalls.value == 3)
    }

    @Test func failedProxyHandshakeRefetchesRegions() async {
        let model = model(saved: ProxyChoice(id: "sydney", auto: false))
        await model.load()
        deployment.advance(20)
        deployment.regions.value = [Self.region("primary"), Self.region("sydney", healthy: false)]
        model.proxyHandshakeFailed()

        for _ in 0..<200 where model.proxyBaseURL() != nil { await Task.yield() }
        #expect(deployment.regionCalls.value == 2)
        #expect(model.proxyBaseURL() == nil)
    }

    @Test func unhealthyAfterRefetchFallsBackToPrimary() async {
        let model = model(saved: ProxyChoice(id: "sydney", auto: false))
        await model.load()
        #expect(model.proxyBaseURL() == URL(string: "https://sydney.example.com"))

        deployment.regions.value = [Self.region("primary"), Self.region("sydney", healthy: false)]
        await model.refetchRegions()
        #expect(model.region?.id == "primary")
        #expect(model.choice?.id == "sydney")
        #expect(model.unhealthySavedRegion?.id == "sydney")
        #expect(model.settingsValue == "Primary (Sydney is unhealthy)")
        #expect(model.proxyBaseURL() == nil)

        deployment.regions.value = Self.all
        await model.refetchRegions()
        #expect(model.region?.id == "sydney")
        #expect(model.proxyBaseURL() == URL(string: "https://sydney.example.com"))
    }

    @Test func savedRegionMissingFallsBackToPrimary() async {
        let model = model(saved: ProxyChoice(id: "tokyo", auto: false))
        await model.load()
        #expect(model.region?.id == "primary")
        #expect(model.unhealthySavedRegion == nil)
        #expect(model.settingsValue == "Primary")
    }

    @Test func loadingRegionsUsePrimary() async {
        let model = model(saved: ProxyChoice(id: "sydney", auto: false))
        #expect(model.proxyBaseURL() == nil)
        #expect(model.region == nil)
        await model.load()
        #expect(model.proxyBaseURL() != nil)
    }

    @Test func theStoredChoiceIsReadBack() {
        let stored = Mutex<Data?>(nil)
        let store = ProxyChoiceStore(data: { stored.withLock { $0 } }, write: { data in stored.withLock { $0 = data } })
        #expect(store.read() == nil)
        store.write(ProxyChoice(id: "sydney", auto: true))
        #expect(store.read() == ProxyChoice(id: "sydney", auto: true))
    }
}
