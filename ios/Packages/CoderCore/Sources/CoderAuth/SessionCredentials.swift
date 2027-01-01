import CoderAPI
import Foundation
import os
import Synchronization

/// The token pair of one signed-in deployment, with single-flight refresh.
///
/// The server rotates the refresh token on every use and kills the previous
/// access token at once; of two concurrent refreshes only one succeeds
/// (docs/03 section 2.7). So every 401 waits on one refresh, and the new pair
/// is persisted before any caller gets it. A pasted token has no endpoint to
/// refresh it: its first 401 ends the session.
public actor SessionCredentials: CredentialProvider {
    public nonisolated let deployment: DeploymentID
    private var tokens: TokenSet
    private let endpoint: TokenEndpoint?
    private let vault: CredentialVault
    private let registry: SessionRegistry?
    private let onExpired: @Sendable () async -> Void
    private var refreshTask: Task<TokenSet, any Error>?
    private nonisolated let ended = Mutex(false)
    private var expired: Bool {
        get { ended.withLock { $0 } }
        set { ended.withLock { $0 = newValue } }
    }

    private static let log = Logger(subsystem: "com.coder.ios", category: "CoderAuth")

    public init(
        deployment: DeploymentID,
        tokens: TokenSet,
        endpoint: TokenEndpoint?,
        vault: CredentialVault,
        registry: SessionRegistry? = nil,
        onExpired: @escaping @Sendable () async -> Void = {}
    ) {
        self.deployment = deployment
        self.tokens = tokens
        self.endpoint = endpoint
        self.vault = vault
        self.registry = registry
        self.onExpired = onExpired
    }

    public func accessToken() throws -> String {
        if expired { throw AuthFailure.sessionExpired }
        return tokens.accessToken
    }

    public func refreshedToken(after failedToken: String) async throws -> String {
        if expired { throw AuthFailure.sessionExpired }
        // Another caller already rotated the pair while this request was in flight.
        if tokens.accessToken != failedToken { return tokens.accessToken }
        return try await refresh().accessToken
    }

    /// Refreshes now, joining a refresh already in flight.
    @discardableResult
    public func refresh() async throws -> TokenSet {
        if expired { throw AuthFailure.sessionExpired }
        if let refreshTask { return try await refreshTask.value }

        let current = tokens
        guard let endpoint else {
            await expire(sent: current)
            throw AuthFailure.sessionExpired
        }
        let task = Task { [vault, deployment] () async throws -> TokenSet in
            let next = try await endpoint.refresh(current)
            do {
                // After a sign-out or another sign-in the stored pair is no
                // longer the one this refresh replaces.
                try vault.replaceTokens(current, with: next, for: deployment)
            } catch {
                // The old pair is already dead on the server, so keep using
                // the new one in memory rather than dropping the session.
                Self.log.error("Could not persist refreshed tokens: \(String(describing: error), privacy: .public)")
            }
            return next
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let next = try await task.value
            // Signed out or replaced while the reply was on its way.
            if expired { throw AuthFailure.sessionExpired }
            tokens = next
            return next
        } catch AuthFailure.sessionExpired {
            await expire(sent: current)
            throw AuthFailure.sessionExpired
        }
    }

    /// Stops this object after another sign-in to its deployment replaced
    /// it. The new sign-in owns the Keychain pair; the old grant is not
    /// revoked.
    nonisolated func retire() {
        ended.withLock { $0 = true }
    }

    /// Ends the session for a sign-out: no refresh starts after this, and
    /// the pair returned is the newest one, after a refresh in flight landed.
    func end() async -> TokenSet {
        expired = true
        if let refreshTask, let next = try? await refreshTask.value { tokens = next }
        return tokens
    }

    /// A replaced object ends quietly: the stored pair and the expiry
    /// callback belong to the session that replaced it.
    private func expire(sent: TokenSet) async {
        guard !expired else { return }
        expired = true
        guard registry?.unregister(self) ?? true else { return }
        _ = try? vault.replaceTokens(sent, with: nil, for: deployment)
        await onExpired()
    }
}
