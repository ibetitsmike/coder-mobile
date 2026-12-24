import Foundation
import Observation

/// A deployment signed in on this device before (device-only, docs/10 screen 02).
public struct RecentDeployment: Identifiable, Hashable, Sendable, Codable {
    public var address: DeploymentAddress
    public var lastUsedAt: Date
    public var signedOut: Bool

    public var id: String { address.baseURL.absoluteString }

    public init(address: DeploymentAddress, lastUsedAt: Date, signedOut: Bool) {
        self.address = address
        self.lastUsedAt = lastUsedAt
        self.signedOut = signedOut
    }
}

/// The result of a failed capability check, with what the diagnostics line shows.
public struct ConnectFailureReport: Equatable, Sendable {
    public var failure: ConnectFailure
    /// The last request and its result, for example
    /// `GET /.well-known/oauth-authorization-server · ETIMEDOUT`.
    public var lastRequest: String
    /// The block "Copy" puts on the pasteboard (docs/02, Observability).
    public var diagnostics: String

    public init(failure: ConnectFailure, lastRequest: String, diagnostics: String) {
        self.failure = failure
        self.lastRequest = lastRequest
        self.diagnostics = diagnostics
    }
}

/// State of screens 02 and 04: the URL field, the recent list and the check.
@MainActor
@Observable
public final class DeploymentURLModel {
    public enum Phase: Equatable {
        case editing
        case checking
        case failed(ConnectFailureReport)
    }

    public var input: String {
        didSet { if case .failed = phase, input != oldValue { phase = .editing } }
    }
    public private(set) var phase: Phase
    public var recents: [RecentDeployment]
    /// Set after the user tried to continue with input that does not parse.
    public private(set) var showsInvalidInput = false

    /// Runs the capability check. Returns nil on success (the flow moves on)
    /// or the failure to show.
    private let check: @MainActor (DeploymentAddress) async -> ConnectFailureReport?
    /// Enters a deployment that is still signed in. False when it has to
    /// sign in again.
    private let openSaved: @MainActor (RecentDeployment) -> Bool
    private let removeRecent: @MainActor (RecentDeployment) -> Void

    public init(
        input: String = "",
        phase: Phase = .editing,
        recents: [RecentDeployment] = [],
        check: @escaping @MainActor (DeploymentAddress) async -> ConnectFailureReport?,
        openSaved: @escaping @MainActor (RecentDeployment) -> Bool = { _ in false },
        removeRecent: @escaping @MainActor (RecentDeployment) -> Void = { _ in }
    ) {
        self.input = input
        self.phase = phase
        self.recents = recents
        self.check = check
        self.openSaved = openSaved
        self.removeRecent = removeRecent
    }

    public var address: DeploymentAddress? { DeploymentAddress(input) }

    public var canContinue: Bool { address != nil && phase != .checking }

    /// The fixed prefix before a bare host. Text that already carries a
    /// scheme (a pasted URL, or an `http` deployment) shows none, so the
    /// scheme never appears twice.
    public var schemePrefix: String? {
        input.contains("://") ? nil : "https://"
    }

    public func submit() async {
        guard let address else {
            showsInvalidInput = true
            return
        }
        showsInvalidInput = false
        phase = .checking
        if let failure = await check(address) {
            phase = .failed(failure)
        } else {
            phase = .editing
        }
    }

    public func choose(_ recent: RecentDeployment) async {
        if !recent.signedOut, openSaved(recent) { return }
        input = recent.address.fieldText
        await submit()
    }

    public func remove(_ recent: RecentDeployment) {
        recents.removeAll { $0.id == recent.id }
        removeRecent(recent)
    }
}
