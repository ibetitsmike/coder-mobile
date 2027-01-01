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

/// The address field, the recent list and the check.
@MainActor
@Observable
public final class DeploymentURLModel {
    public enum Phase: Equatable {
        case editing
        case checking
        case found
        case failed(ConnectFailureReport)
    }

    public var input: String {
        didSet {
            guard input != oldValue else { return }
            phase = .editing
            showsInvalidInput = false
            edits += 1
            onEdit()
        }
    }
    public private(set) var phase: Phase
    public var recents: [RecentDeployment]
    /// Set after the user was done with input that does not parse.
    public private(set) var showsInvalidInput = false

    /// Runs the capability check. Returns nil on success (the flow moves on)
    /// or the failure to show.
    private let check: @MainActor (DeploymentAddress) async -> ConnectFailureReport?
    /// The check the user did not ask for.
    private let pauseCheck: @MainActor (DeploymentAddress) async -> ConnectFailureReport?
    /// Enters a deployment that is still signed in. False when it has to
    /// sign in again.
    private let openSaved: @MainActor (DeploymentAddress) -> Bool
    private let removeRecent: @MainActor (RecentDeployment) -> Void
    /// What was found belongs to the address before the edit.
    private let onEdit: @MainActor () -> Void
    @ObservationIgnored private var edits = 0

    public init(
        input: String = "",
        phase: Phase = .editing,
        recents: [RecentDeployment] = [],
        check: @escaping @MainActor (DeploymentAddress) async -> ConnectFailureReport?,
        pauseCheck: (@MainActor (DeploymentAddress) async -> ConnectFailureReport?)? = nil,
        openSaved: @escaping @MainActor (DeploymentAddress) -> Bool = { _ in false },
        removeRecent: @escaping @MainActor (RecentDeployment) -> Void = { _ in },
        onEdit: @escaping @MainActor () -> Void = {}
    ) {
        self.input = input
        self.phase = phase
        self.recents = recents
        self.check = check
        self.pauseCheck = pauseCheck ?? check
        self.openSaved = openSaved
        self.removeRecent = removeRecent
        self.onEdit = onEdit
    }

    public var address: DeploymentAddress? { DeploymentAddress(input) }

    /// The fixed prefix before a bare host. Text that already carries a
    /// scheme (a pasted URL, or an `http` deployment) shows none, so the
    /// scheme never appears twice.
    public var schemePrefix: String? {
        input.contains("://") ? nil : "https://"
    }

    /// A session that is signed in opens also while a check runs.
    public func submit() async {
        guard let address else {
            showsInvalidInput = true
            return
        }
        showsInvalidInput = false
        if openSaved(address) { return }
        await run(check, address)
    }

    /// Checks the address when the user stops typing. A session that is signed in opens
    /// only when the user asks for it.
    public func checkAfterPause() async {
        guard phase == .editing, address != nil else { return }
        do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
        guard phase == .editing, let address else { return }
        // Not a child of the view's task, which ends when the view goes.
        await Task { await run(pauseCheck, address) }.value
    }

    /// The user left the field.
    public func endEditing() {
        if address == nil, !input.isEmpty { showsInvalidInput = true }
    }

    private func run(
        _ check: @MainActor (DeploymentAddress) async -> ConnectFailureReport?, _ address: DeploymentAddress
    ) async {
        guard phase != .checking else { return }
        phase = .checking
        let edit = edits
        let failure = await check(address)
        guard edit == edits else { return }
        phase = failure.map(Phase.failed) ?? .found
    }

    public func choose(_ recent: RecentDeployment) async {
        input = recent.address.fieldText
        await submit()
    }

    public func remove(_ recent: RecentDeployment) {
        recents.removeAll { $0.id == recent.id }
        removeRecent(recent)
    }
}
