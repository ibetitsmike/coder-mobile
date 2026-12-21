import CoderModels
import Foundation

/// One of `WorkspaceTerminalAlerts` (`site/src/modules/terminal/WorkspaceTerminalAlerts.tsx`).
enum TerminalAlert: Hashable {
    case exited(code: Int?), disconnected, startError, starting, loaded

    /// `severityIcons` (`components/Alert/Alert.tsx:54-71`).
    enum Severity: Equatable {
        case info, success, warning, error
    }

    enum Action: Equatable {
        case restart, refresh
    }

    /// A dropped connection first, then the agent's startup script state
    /// (`WorkspaceTerminalAlerts.tsx:53-67`). "Loaded" shows only right
    /// after the scripts went from starting to ready.
    static func current(status: TerminalConnectionStatus, lifecycle: WorkspaceAgentLifecycle?, showsLoaded: Bool) -> TerminalAlert? {
        if case .exited(let code) = status { return .exited(code: code) }
        if status == .disconnected { return .disconnected }
        switch lifecycle {
        case .startError: return .startError
        case .starting: return .starting
        case .ready where showsLoaded: return .loaded
        default: return nil
        }
    }

    /// "Loaded" follows the agent's own move from starting to ready, and goes
    /// on its next change (`WorkspaceTerminalAlerts.tsx:28-36`).
    static func showsLoaded(from old: WorkspaceAgentLifecycle?, to new: WorkspaceAgentLifecycle?) -> Bool {
        old == .starting && new == .ready
    }

    var severity: Severity {
        switch self {
        case .exited(nil), .disconnected, .starting: .info
        case .exited(0), .loaded: .success
        case .exited: .error
        case .startError: .warning
        }
    }

    var action: Action {
        if case .exited = self { return .restart }
        return .refresh
    }

    /// The web's exited and disconnected alerts have no dismiss button.
    var isDismissible: Bool {
        switch self {
        case .exited, .disconnected: false
        case .startError, .starting, .loaded: true
        }
    }

    /// Markdown: the web's links are inline.
    var message: String {
        switch self {
        case .exited(let code?): L10n.format("alert.exitedCode", code)
        case .exited(nil): L10n.string("alert.exited")
        case .disconnected: L10n.string("alert.disconnected")
        case .startError: L10n.string("alert.startError")
        case .starting: L10n.string("alert.starting")
        case .loaded: L10n.string("alert.loaded")
        }
    }
}
