import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import Foundation
import Observation

/// A completed sign-in: the stored account, its session and the user.
public struct OnboardingResult: Sendable {
    public var account: SavedAccount
    public var session: SessionCredentials
    public var client: APIClient
    public var user: User

    public init(account: SavedAccount, session: SessionCredentials, client: APIClient, user: User) {
        self.account = account
        self.session = session
        self.client = client
        self.user = user
    }
}

/// The sign-in: capability check, browser sign-in, the current user
/// request, and the device opt-ins.
@MainActor
@Observable
public final class OnboardingFlowModel {
    public enum Route: Hashable, Sendable {
        case token
        case ready
    }

    public var path: [Route] {
        didSet {
            // Back from a later page finds the final picture.
            if !path.isEmpty { start.finish() }
            if isSigningIn, !path.starts(with: oldValue) { leaveSignIn() }
        }
    }
    /// The address form is open over the start page.
    public private(set) var isConnecting = false
    public let urlModel: DeploymentURLModel
    public let start: StartAnimation
    public private(set) var report: DeploymentCheckReport?
    public private(set) var isSigningIn = false {
        didSet { if isSigningIn { hasLeft = false } }
    }
    /// Shown under the found deployment after a failed sign-in.
    public private(set) var signInError: String?
    /// The checked deployment that a session token can sign in to. Set as
    /// soon as it is a supported Coder, also when its OAuth2 check then fails
    /// (DECISIONS O18).
    public private(set) var tokenAddress: DeploymentAddress?
    /// Shown inline on the token screen.
    public private(set) var tokenError: String?
    public private(set) var result: OnboardingResult?
    public var requireBiometry = false
    /// False when the app lock is on: signing in cannot turn it off, Settings can.
    public let offersLock: Bool
    /// Screen 06's "Notify me when" toggles for the account just signed in.
    /// An account that never chose starts with the design's two on; "Not
    /// Now" turns everything off.
    public var notifications: NotificationSettings
    /// The stack's root is the address form instead of the start page.
    public let startsAtURL: Bool
    /// Set when the flow runs in a sheet (Add Deployment): the form shows Cancel.
    public let onCancel: (@MainActor () -> Void)?
    /// Opens the built-in demo from Welcome. Nil offers none.
    public let onTryDemo: (@MainActor () -> Void)?

    private var capabilities: DeploymentCapabilities?
    @ObservationIgnored private var hasLeft = false
    @ObservationIgnored private var checks = 0
    @ObservationIgnored private var userRequest: Task<Result<User, APIError>, Never>?
    private let auth: AuthService
    private let onForget: @MainActor (SavedAccount) -> Void
    private let onSessionEnded: @MainActor (SavedAccount) -> Void
    private let onOpenSaved: @MainActor (DeploymentID) -> Bool
    private let onSessionExpired: @Sendable (DeploymentID) async -> Void
    private let onFinish: @MainActor (OnboardingResult, _ requireBiometry: Bool) -> Void
    private let defaults: UserDefaults

    /// `startAtURL` makes 02 the root, for adding a deployment or signing in
    /// again, so Welcome is not reachable. `onOpenSaved` enters a deployment
    /// that is still signed in, or returns false: no sign-in replaces a live session.
    /// `playsStart` plays the animation of the start page.
    public init(
        auth: AuthService,
        startAtURL: Bool,
        playsStart: Bool = false,
        prefill: String = "",
        offersLock: Bool = true,
        onCancel: (@MainActor () -> Void)? = nil,
        onTryDemo: (@MainActor () -> Void)? = nil,
        onForget: @escaping @MainActor (SavedAccount) -> Void = { _ in },
        onSessionEnded: @escaping @MainActor (SavedAccount) -> Void = { _ in },
        onOpenSaved: @escaping @MainActor (DeploymentID) -> Bool = { _ in false },
        onSessionExpired: @escaping @Sendable (DeploymentID) async -> Void,
        defaults: UserDefaults = .standard,
        onFinish: @escaping @MainActor (OnboardingResult, _ requireBiometry: Bool) -> Void
    ) {
        self.auth = auth
        start = StartAnimation(plays: playsStart)
        self.offersLock = offersLock
        self.defaults = defaults
        notifications = NotificationSettings()
        self.onForget = onForget
        self.onSessionEnded = onSessionEnded
        self.onOpenSaved = onOpenSaved
        self.onSessionExpired = onSessionExpired
        self.onFinish = onFinish
        startsAtURL = startAtURL
        self.onCancel = onCancel
        self.onTryDemo = onTryDemo
        path = []
        let owner = WeakOwner()
        urlModel = DeploymentURLModel(
            input: DeploymentAddress(prefill)?.fieldText ?? prefill,
            recents: Self.recents(auth.accounts),
            check: { address in await owner.model?.check(address) },
            pauseCheck: { address in await owner.model?.checkAfterPause(address) },
            openSaved: { address in DeploymentID(baseURL: address.baseURL).map(onOpenSaved) ?? false },
            removeRecent: { recent in owner.model?.removeRecent(recent) },
            onEdit: { owner.model?.forgetCheck() }
        )
        owner.model = self
    }

    public var identity: SignedInIdentity? {
        guard let result else { return nil }
        return SignedInIdentity(
            name: result.account.name,
            username: result.account.username,
            avatarURL: result.account.avatarURL,
            host: DeploymentAddress(result.account.deployment.rawValue)?.displayHost ?? result.account.deployment.rawValue
        )
    }

    public func connect() {
        start.finish()
        isConnecting = true
    }

    /// The user closed the sheet. The address and what was found stay.
    public func closeConnect() {
        guard result == nil else { return }
        isConnecting = false
        path = []
        leaveSignIn()
    }

    /// The form beside the start page moves into the sheet when the window gets narrow.
    func keepConnectingInSheet() {
        if !startsAtURL, result == nil, !urlModel.input.isEmpty || !path.isEmpty { connect() }
    }

    public func showToken() {
        guard tokenAddress != nil else { return }
        tokenError = nil
        path.append(.token)
    }

    /// The page on the deployment that creates and shows a session token.
    public var tokenPageURL: URL? {
        tokenAddress.flatMap { DeploymentID(baseURL: $0.baseURL) }.map(SessionToken.pageURL)
    }

    /// Signs in with a pasted session token. Nothing changes on the device
    /// until the server accepted it. True when the page does not need the token any more.
    @discardableResult
    public func signIn(token text: String) async -> Bool {
        guard let tokenAddress, let deployment = DeploymentID(baseURL: tokenAddress.baseURL), !isSigningIn else { return false }
        if onOpenSaved(deployment) { return true }
        let host = tokenAddress.displayHost
        guard let token = SessionToken.parse(text) else {
            tokenError = L10n.string("token.error.invalid")
            return false
        }
        isSigningIn = true
        tokenError = nil
        defer { isSigningIn = false }

        switch await start(NewSignIn(pastedToken: token, on: deployment)) {
        case .started: return true
        case .left: return false
        case .refused(let error):
            tokenError = switch error {
            case .unauthenticated, .http(status: 401, _, _): L10n.format("token.error.rejected", host)
            default: Self.message(for: error, host: host)
            }
        case .notStored(let error): tokenError = SignInFailureMessage.message(for: error, host: host)
        }
        return false
    }

    /// Opens the authentication sheet, exchanges the code, then loads the
    /// user (docs/03 sections 2.3 to 2.6 and 5).
    public func signIn(present: @escaping WebAuthenticationPresenter) async {
        guard let report, !isSigningIn else { return }
        if let deployment = DeploymentID(baseURL: report.address.baseURL), onOpenSaved(deployment) { return }
        // The session that the check after a pause left alone does not open.
        if capabilities == nil { await urlModel.submit() }
        guard let capabilities, !isSigningIn else { return }
        let host = report.address.displayHost
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }

        let new: NewSignIn
        do {
            new = try await auth.signIn(capabilities, present: present)
        } catch {
            signInError = SignInFailureMessage.message(for: error, host: host)
            return
        }
        switch await start(new) {
        case .started, .left: break
        case .refused(let error): signInError = Self.message(for: error, host: host)
        case .notStored(let error): signInError = SignInFailureMessage.message(for: error, host: host)
        }
    }

    private enum Outcome {
        case started
        /// The user left the page before the sign-in was complete.
        case left
        case refused(APIError)
        case notStored(AuthFailure)
    }

    /// Nothing changes on the phone before the server has said who signed in. A sign-in that
    /// does not get there is given back to the server.
    private func start(_ new: NewSignIn) async -> Outcome {
        let outcome = await tryStart(new)
        if case .started = outcome { return outcome }
        // The server can be out of reach, so nobody waits for it.
        Task { [auth] in await auth.discard(new) }
        return outcome
    }

    private func tryStart(_ new: NewSignIn) async -> Outcome {
        guard !hasLeft else { return .left }
        let request = Task { [auth] () -> Result<User, APIError> in
            do throws(APIError) { return .success(try await auth.user(of: new)) } catch { return .failure(error) }
        }
        userRequest = request
        let answer = await request.value
        userRequest = nil
        guard !hasLeft else { return .left }
        let user: User
        switch answer {
        case .success(let loaded): user = loaded
        case .failure(let error): return .refused(error)
        }
        let session: SessionCredentials
        do {
            session = try auth.start(new, onExpired: { [onSessionExpired] in await onSessionExpired(new.deployment) })
        } catch {
            return .notStored(error)
        }
        let previous = endPreviousSession(on: new.deployment)
        complete(session, client: auth.apiClient(for: session), user: user, previous: previous)
        return .started
    }

    /// The page closed, or the user went back from it.
    public func leaveSignIn() {
        guard isSigningIn else { return }
        hasLeft = true
        userRequest?.cancel()
    }

    /// New credentials must never be used with the previous user's preferences.
    private func endPreviousSession(on deployment: DeploymentID) -> SavedAccount? {
        guard let previous = auth.accounts.account(for: deployment) else { return nil }
        auth.accounts.markSignedOut(deployment)
        onSessionEnded(previous)
        return previous
    }

    private func complete(_ session: SessionCredentials, client: APIClient, user: User, previous: SavedAccount?) {
        let account = SavedAccount(
            deployment: session.deployment,
            userID: user.id,
            username: user.username,
            name: user.name ?? "",
            avatarURL: user.avatarURL.flatMap { URL(string: $0) },
            lastUsedAt: .now,
            signedOut: false
        )
        if let previous, previous.userID != account.userID { onForget(previous) }
        auth.accounts.upsert(account)
        auth.accounts.setCurrent(account.deployment)
        result = OnboardingResult(account: account, session: session, client: client, user: user)
        notifications = NotificationSettings.load(from: defaults, scope: Self.notificationScope(account))
        if !notifications.notifiesAboutAnything {
            notifications.questions = true
            notifications.finishedTurns = true
        }
        isConnecting = false
        path.append(.ready)
    }

    /// The signed-in session reads these choices at startup and requests
    /// notification permission without blocking entry to the app.
    public func finish() {
        guard let result else { return }
        notifications.save(to: defaults, scope: Self.notificationScope(result.account))
        onFinish(result, requireBiometry)
    }

    private static func notificationScope(_ account: SavedAccount) -> String {
        NotificationSettings.scope(deployment: account.deployment.rawValue, userID: account.userID)
    }

    /// "Not Now": enters the app with everything off.
    public func finishWithDefaults() {
        guard let result else { return }
        let scope = Self.notificationScope(result.account)
        var off = NotificationSettings.load(from: defaults, scope: scope)
        off.questions = false
        off.finishedTurns = false
        off.buildFailures = false
        off.save(to: defaults, scope: scope)
        onFinish(result, false)
    }

    /// The client of a deployment with a session belongs to its tokens, so typing the
    /// address does not touch it. "Continue in browser" opens the session.
    private func checkAfterPause(_ address: DeploymentAddress) async -> ConnectFailureReport? {
        let account = DeploymentID(baseURL: address.baseURL).flatMap { auth.accounts.account(for: $0) }
        return await check(address, identifiesOnly: account?.signedOut == false)
    }

    func check(_ address: DeploymentAddress, identifiesOnly: Bool = false) async -> ConnectFailureReport? {
        let probe = auth.makeProbe()
        forgetCheck()
        let check = checks
        do {
            let identified = try await probe.identify(baseURL: address.baseURL)
            guard check == checks else { return nil }
            tokenAddress = address
            if identifiesOnly {
                report = DeploymentCheckReport(address: address, version: identified.buildInfo.version)
                return nil
            }
            let capabilities = try await probe.capabilities(of: identified)
            guard check == checks else { return nil }
            self.capabilities = capabilities
            report = DeploymentCheckReport(address: address, version: capabilities.buildInfo.version)
            return nil
        } catch {
            return Self.report(error, address: address, lastRequest: probe.lastRequest)
        }
    }

    /// What is known belongs to one address. Nobody signs in to another one than the field shows.
    private func forgetCheck() {
        checks += 1
        capabilities = nil
        report = nil
        tokenAddress = nil
        signInError = nil
    }

    func removeRecent(_ recent: RecentDeployment) {
        guard let deployment = DeploymentID(baseURL: recent.address.baseURL) else { return }
        if let account = auth.accounts.account(for: deployment) { onForget(account) }
        auth.remove(deployment)
    }

    static func recents(_ accounts: AccountDirectory) -> [RecentDeployment] {
        accounts.accounts.compactMap { account in
            DeploymentAddress(account.deployment.rawValue).map {
                RecentDeployment(address: $0, lastUsedAt: account.lastUsedAt, signedOut: account.signedOut)
            }
        }
    }

    /// The failed state with the diagnostics block from docs/02,
    /// Observability.
    static func report(_ failure: AuthFailure, address: DeploymentAddress, lastRequest: AuthRequestRecord?) -> ConnectFailureReport {
        var serverVersion = "unknown"
        if case .versionUnsupported(let version, _) = failure { serverVersion = version }
        let lines = [
            "Deployment: \(address.baseURL.absoluteString)",
            "App: \(APIClient.defaultUserAgent)",
            "Server: \(serverVersion)",
            "Last request: \(lastRequest.map { "\($0.method) \($0.path)" } ?? "none")",
            "Result: \(lastRequest.map { [$0.status.map(String.init), $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "none")",
            "Error: \(String(describing: failure))",
        ]
        return ConnectFailureReport(
            failure: ConnectFailure(failure, host: address.displayHost),
            lastRequest: lastRequest?.summary ?? "",
            diagnostics: lines.joined(separator: "\n")
        )
    }

    static func message(for error: APIError, host: String) -> String {
        switch error {
        case .transport(_, let description):
            ConnectFailure.network(host: host, reason: description).message
        case .http(let status, let response, _):
            ConnectFailure.unexpected(host: host, detail: response?.message ?? "HTTP \(status)").message
        case .decoding(let description):
            ConnectFailure.unexpected(host: host, detail: description).message
        case .unauthenticated:
            ConnectFailure.unexpected(host: host, detail: "HTTP 401").message
        }
    }
}

/// Lets the URL model's closures reach the flow model without a retain cycle.
@MainActor
private final class WeakOwner {
    weak var model: OnboardingFlowModel?
}
