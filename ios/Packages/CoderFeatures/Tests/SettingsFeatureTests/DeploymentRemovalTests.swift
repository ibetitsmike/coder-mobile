import CoderAuth
import Foundation
import Testing
@testable import SettingsFeature

@Suite("Removing a saved deployment from the switcher")
struct DeploymentRemovalTests {
    func account(_ host: String, signedOut: Bool = false) -> SavedAccount {
        SavedAccount(
            deployment: DeploymentID(baseURL: URL(string: "https://\(host)")!)!,
            userID: host, username: "jordan", name: "Jordan Lee",
            avatarURL: nil, lastUsedAt: .now, signedOut: signedOut
        )
    }

    @Test("The current deployment is never removable; the others are")
    func currentGuard() {
        let accounts = [account("coder.example.com"), account("staging.example.com", signedOut: true), account("dev.example.com")]
        let current = accounts[0].deployment
        #expect(!DeploymentRemoval.isRemovable(accounts[0], current: current))
        #expect(DeploymentRemoval.removable(accounts, current: current).map(\.deployment) == [accounts[1].deployment, accounts[2].deployment])
        #expect(DeploymentRemoval.removable(accounts, at: [0], current: current).isEmpty)
        #expect(DeploymentRemoval.removable(accounts, at: [0, 2], current: current).map(\.deployment) == [accounts[2].deployment])
        #expect(DeploymentRemoval.removable(Array(accounts.prefix(1)), current: current).isEmpty)
    }

    @Test("A signed-in deployment's confirmation says it signs out; a signed-out one's does not")
    func confirmationMessage() {
        #expect(DeploymentRemoval.messageKey(account("dev.example.com")) == "switcher.remove.confirm.message")
        #expect(DeploymentRemoval.messageKey(account("staging.example.com", signedOut: true)) == "switcher.remove.confirm.message.signed_out")
        let signedIn = L10n.string("switcher.remove.confirm.message")
        let signedOut = L10n.string("switcher.remove.confirm.message.signed_out")
        #expect(signedIn.contains("signs out of %@"))
        #expect(signedOut.contains("%@"))
        #expect(!signedOut.contains("signs out"))
    }
}
