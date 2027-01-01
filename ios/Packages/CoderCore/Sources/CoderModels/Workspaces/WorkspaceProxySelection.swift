import Foundation

/// One latency check of a region (`ProxyLatencyReport`,
/// `site/src/contexts/useProxyLatency.ts:8-22`).
public struct ProxyLatency: Sendable, Hashable {
    public var milliseconds: Double
    /// False when the timing came from the whole request rather than the
    /// time to the first response byte.
    public var accurate: Bool
    public var at: Date

    public init(milliseconds: Double, accurate: Bool, at: Date) {
        self.milliseconds = milliseconds
        self.accurate = accurate
        self.at = at
    }
}

/// `getLatencyLevel` (`site/src/utils/latency.ts`).
public enum ProxyLatencyLevel: Sendable, Equatable {
    case good, warning, critical, unknown

    public init(milliseconds: Double?) {
        guard let milliseconds, milliseconds > 0 else { self = .unknown; return }
        self = milliseconds < 150 ? .good : milliseconds < 300 ? .warning : .critical
    }
}

extension Region {
    /// The deployment itself, which links reach by its own URL.
    public var isPrimary: Bool { name == "primary" }
}

/// Which region the app's proxied URLs go through
/// (`site/src/contexts/ProxyContext.tsx:218-269`).
public enum WorkspaceProxySelection {
    /// The saved region while it is listed and healthy, else the primary.
    /// The saved choice is not cleared, so it applies again once the region
    /// is healthy (`getPreferredProxy` without its latency pick).
    public static func preferred(_ regions: [Region], savedID: String?) -> Region? {
        if let saved = regions.first(where: { $0.id == savedID }), saved.healthy { return saved }
        return regions.first(where: \.isPrimary)
    }

    /// Where the app connects to a region: an `https` address, or `http` when the deployment's own
    /// address is `http`.
    public static func address(of region: Region, allowsHTTP: Bool) -> URL? {
        guard let url = URL(string: region.pathAppURL), url.host() != nil, url.user() == nil, url.password() == nil else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http": return allowsHTTP ? url : nil
        default: return nil
        }
    }

    /// The healthy region with the lowest latency (`selectByLatency`).
    public static func fastest(_ regions: [Region], latencies: [String: ProxyLatency]) -> Region? {
        regions
            .filter { $0.healthy && latencies[$0.id] != nil }
            .min { latencies[$0.id]!.milliseconds < latencies[$1.id]!.milliseconds }
    }

    /// The menu's order: by latency, unmeasured last (`proxyUtils.tsx:3-12`).
    public static func sorted(_ regions: [Region], latencies: [String: ProxyLatency]) -> [Region] {
        regions.enumerated().sorted { lhs, rhs in
            let left = latencies[lhs.element.id]?.milliseconds ?? .infinity
            let right = latencies[rhs.element.id]?.milliseconds ?? .infinity
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }
}
