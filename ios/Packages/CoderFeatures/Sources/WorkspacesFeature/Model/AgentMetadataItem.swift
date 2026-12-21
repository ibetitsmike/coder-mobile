import CoderModels
import Foundation

/// One metadata tile (docs/08 section 4.6, `AgentMetadata.tsx:155-209`).
public struct AgentMetadataItem: Equatable, Sendable, Identifiable {
    /// `ItemStatus`.
    public enum Status: Equatable, Sendable {
        case loading
        case valid
        case stale
        case error
    }

    public var id: String
    public var label: String
    public var value: String
    public var status: Status
    /// A bar fill in 0...1, only when the value reads as a percentage or a
    /// ratio (docs/10 screen 22).
    public var meter: Double?

    public init(_ metadata: WorkspaceAgentMetadata) {
        id = metadata.description.key
        label = metadata.description.displayName
        value = metadata.result.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let staleThreshold = max(metadata.description.interval + metadata.description.timeout * 2, 5)
        let year = Calendar(identifier: .gregorian).component(.year, from: metadata.result.collectedAt.date)
        if year <= 1970 {
            status = .loading
        } else if metadata.result.age > staleThreshold && metadata.description.interval > 0 {
            status = .stale
        } else if !metadata.result.error.isEmpty {
            status = .error
        } else {
            status = .valid
        }
        meter = status == .valid ? Self.meter(value) : nil
    }

    /// "34%", "34.5 %", "5.1 / 16 GB", "5.1/16GiB": the leading numbers of a
    /// percentage or of a ratio that share one trailing unit.
    static func meter(_ value: String) -> Double? {
        if let match = value.wholeMatch(of: /\s*(\d+(?:\.\d+)?)\s*%\s*/), let percent = Double(match.output.1) {
            return min(max(percent / 100, 0), 1)
        }
        if let match = value.wholeMatch(of: /\s*(\d+(?:\.\d+)?)\s*\/\s*(\d+(?:\.\d+)?)\s*([A-Za-z]*)\s*/),
           let used = Double(match.output.1), let total = Double(match.output.2), total > 0 {
            return min(max(used / total, 0), 1)
        }
        return nil
    }
}
