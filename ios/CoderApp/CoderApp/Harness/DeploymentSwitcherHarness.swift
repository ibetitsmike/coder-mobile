#if DEBUG
import CoderAuth
import DesignKit
import SettingsFeature
import SwiftUI

/// `Debug-DeploymentSwitcher`: the switcher as the account pill presents
/// it, with a second signed-in deployment so both removal confirmations
/// show. Removing one drops it from the list; Close dismisses the sheet.
struct HarnessDeploymentSwitcher: View {
    @State private var accounts = HarnessFixtures.accounts + [
        SavedAccount(
            deployment: DeploymentID(baseURL: URL(string: "https://dev.coder.example.com")!)!,
            userID: "00000000-0000-0000-0000-000000000003", username: "jordan", name: "Jordan Lee",
            avatarURL: nil, lastUsedAt: Date(timeIntervalSinceNow: -2 * 86_400), signedOut: false
        ),
    ]
    @State private var isPresented = true

    var body: some View {
        CoderColor.surfacePrimary.ignoresSafeArea()
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    AccountSwitcherView(
                        current: HarnessFixtures.accounts[0].deployment,
                        accounts: accounts,
                        onSelect: { _ in isPresented = false },
                        onAdd: { isPresented = false },
                        onRemove: { account in accounts.removeAll { $0.id == account.id } },
                        onClose: { isPresented = false }
                    )
                }
            }
    }
}
#endif
