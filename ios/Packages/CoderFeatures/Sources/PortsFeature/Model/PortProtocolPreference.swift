import CoderModels
import Foundation
import Observation

/// The listening ports' protocol, kept per workspace under the web's key
/// (`portForward.ts:125-140`). It applies to every listening port of the
/// workspace, in the Ports sheet, the detail screen and the chat pill.
@MainActor
@Observable
public final class PortProtocolPreference {
    /// Values set while the app runs, so the screens that read one update.
    private var values: [String: WorkspaceAgentPortShareProtocol] = [:]
    @ObservationIgnored private let read: (String) -> String?
    @ObservationIgnored private let write: (String, String) -> Void

    public init(read: @escaping (String) -> String?, write: @escaping (String, String) -> Void) {
        self.read = read
        self.write = write
    }

    /// For the demo, tests and the harness: nothing outlives the app.
    public static func inMemory() -> PortProtocolPreference {
        PortProtocolPreference(read: { _ in nil }, write: { _, _ in })
    }

    public nonisolated static let keyPrefix = "listening-ports-protocol-workspace-"

    public static func key(workspaceID: String) -> String { keyPrefix + workspaceID }

    public func value(workspaceID: String) -> WorkspaceAgentPortShareProtocol {
        if let value = values[workspaceID] { return value }
        return read(Self.key(workspaceID: workspaceID)) == WorkspaceAgentPortShareProtocol.https.rawValue ? .https : .http
    }

    public func set(_ value: WorkspaceAgentPortShareProtocol, workspaceID: String) {
        values[workspaceID] = value
        write(Self.key(workspaceID: workspaceID), value.rawValue)
    }
}
