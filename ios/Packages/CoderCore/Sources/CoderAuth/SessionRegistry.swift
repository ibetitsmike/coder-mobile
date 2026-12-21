import Foundation

/// The one live `SessionCredentials` of each deployment. Two objects that
/// hold one rotating refresh token make the slower one's refresh fail, and
/// its expiry then ends the other's working session.
public final class SessionRegistry: @unchecked Sendable {
    // The lock makes lookup-or-create atomic for `AuthService.restore`.
    private let lock = NSLock()
    private var live: [DeploymentID: SessionCredentials] = [:]

    public init() {}

    public func session(for deployment: DeploymentID) -> SessionCredentials? {
        lock.withLock { live[deployment] }
    }

    func session(for deployment: DeploymentID, orMake make: () -> SessionCredentials?) -> SessionCredentials? {
        lock.withLock {
            if let session = live[deployment] { return session }
            let session = make()
            live[deployment] = session
            return session
        }
    }

    /// Makes `session` the live one and returns the object it replaced.
    func register(_ session: SessionCredentials) -> SessionCredentials? {
        lock.withLock {
            let old = live[session.deployment]
            live[session.deployment] = session
            return old === session ? nil : old
        }
    }

    /// False when `session` was already replaced or removed.
    func unregister(_ session: SessionCredentials) -> Bool {
        lock.withLock {
            guard live[session.deployment] === session else { return false }
            live[session.deployment] = nil
            return true
        }
    }
}
