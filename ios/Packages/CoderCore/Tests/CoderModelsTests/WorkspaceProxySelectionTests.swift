import CoderModels
import Foundation
import Testing

@Suite("Workspace proxy selection")
struct WorkspaceProxySelectionTests {
    static func region(_ id: String, name: String? = nil, healthy: Bool = true) -> Region {
        Region(
            id: id, name: name ?? id, displayName: id.capitalized, healthy: healthy,
            pathAppURL: "https://\(id).example.com", wildcardHostname: "*.\(id).example.com"
        )
    }

    static let primary = region("primary")
    static let sydney = region("sydney")
    static let paris = region("paris")
    static let frankfurt = region("frankfurt", healthy: false)
    static let all = [primary, sydney, paris, frankfurt]

    static func latency(_ milliseconds: Double) -> ProxyLatency {
        ProxyLatency(milliseconds: milliseconds, accurate: true, at: Date(timeIntervalSince1970: 0))
    }

    @Test func savedHealthyRegionWins() {
        #expect(WorkspaceProxySelection.preferred(Self.all, savedID: "sydney") == Self.sydney)
    }

    @Test func savedUnhealthyFallsBackToPrimary() {
        #expect(WorkspaceProxySelection.preferred(Self.all, savedID: "frankfurt") == Self.primary)
    }

    @Test func savedMissingFallsBackToPrimary() {
        #expect(WorkspaceProxySelection.preferred(Self.all, savedID: "tokyo") == Self.primary)
        #expect(WorkspaceProxySelection.preferred(Self.all, savedID: nil) == Self.primary)
        #expect(WorkspaceProxySelection.preferred([], savedID: "sydney") == nil)
    }

    @Test func fastestPicksLowestHealthy() {
        let latencies = ["primary": Self.latency(120), "sydney": Self.latency(38), "paris": Self.latency(90)]
        #expect(WorkspaceProxySelection.fastest(Self.all, latencies: latencies) == Self.sydney)
    }

    @Test func fastestIgnoresUnhealthyAndUnmeasured() {
        let latencies = ["primary": Self.latency(120), "frankfurt": Self.latency(5)]
        #expect(WorkspaceProxySelection.fastest(Self.all, latencies: latencies) == Self.primary)
        #expect(WorkspaceProxySelection.fastest(Self.all, latencies: [:]) == nil)
    }

    @Test func sortPutsUnmeasuredLast() {
        let latencies = ["paris": Self.latency(410), "sydney": Self.latency(38)]
        #expect(WorkspaceProxySelection.sorted(Self.all, latencies: latencies).map(\.id) == ["sydney", "paris", "primary", "frankfurt"])
    }

    @Test func latencyLevelThresholds() {
        #expect(ProxyLatencyLevel(milliseconds: 149) == .good)
        #expect(ProxyLatencyLevel(milliseconds: 150) == .warning)
        #expect(ProxyLatencyLevel(milliseconds: 299) == .warning)
        #expect(ProxyLatencyLevel(milliseconds: 300) == .critical)
        #expect(ProxyLatencyLevel(milliseconds: nil) == .unknown)
        #expect(ProxyLatencyLevel(milliseconds: 0) == .unknown)
    }
}
