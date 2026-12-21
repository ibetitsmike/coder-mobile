import CoderModels
import Foundation
import Observation

/// The listening ports' protocol, kept per workspace under the web's key
/// (`portForward.ts:125-140`). It applies to every listening port of the
/// workspace, in the Ports sheet, the detail screen and the chat pill.
@MainActor
@Observable
public final class PortProtocolPreference {
    public static let shared = PortProtocolPreference()

    /// Values set while the app runs, so the screens that read one update.
    private var values: [String: WorkspaceAgentPortShareProtocol] = [:]
    @ObservationIgnored private let read: (String) -> String?
    @ObservationIgnored private let write: (String, String) -> Void

    public init(
        read: @escaping (String) -> String? = { UserDefaults.standard.string(forKey: $0) },
        write: @escaping (String, String) -> Void = { UserDefaults.standard.set($1, forKey: $0) }
    ) {
        self.read = read
        self.write = write
    }

    public static func key(workspaceID: String) -> String {
        "listening-ports-protocol-workspace-\(workspaceID)"
    }

    public func value(workspaceID: String) -> WorkspaceAgentPortShareProtocol {
        if let value = values[workspaceID] { return value }
        return read(Self.key(workspaceID: workspaceID)) == WorkspaceAgentPortShareProtocol.https.rawValue ? .https : .http
    }

    public func set(_ value: WorkspaceAgentPortShareProtocol, workspaceID: String) {
        values[workspaceID] = value
        write(Self.key(workspaceID: workspaceID), value.rawValue)
    }
}
