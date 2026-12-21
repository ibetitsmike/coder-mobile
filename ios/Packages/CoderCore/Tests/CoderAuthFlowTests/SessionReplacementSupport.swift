import CoderAPI
@testable import CoderAuth
import CoderTestSupport
import Foundation

/// `AuthService.signIn` after the browser step.
func signIn(_ auth: AuthService, _ tokens: TokenSet, transport: StubTransport) async throws -> SessionCredentials {
    try await auth.startSession(tokens, deployment: localDeployment, registration: sampleRegistration, onExpired: {})
}

/// True until sign-out has taken the session out of use.
func signOutPending(_ auth: AuthService, _ session: SessionCredentials) -> Bool {
    auth.sessions.session(for: localDeployment) === session
}

/// `SignedInSession.bootstrap`'s profile write.
func updateProfile(_ accounts: AccountDirectory, username: String) {
    let account = accounts.account(for: localDeployment)!
    accounts.updateProfile(of: localDeployment, username: username, name: account.name, avatarURL: account.avatarURL)
}
