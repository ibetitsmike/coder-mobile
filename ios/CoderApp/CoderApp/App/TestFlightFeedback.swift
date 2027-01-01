import StoreKit
import UIKit

/// The way to TestFlight's own feedback form. Apple documents no link to the form
/// itself, so this opens the app's page in TestFlight, where "Send Beta Feedback" is.
enum TestFlightFeedback {
    private static let pages = ["itms-beta", "https"].compactMap {
        URL(string: "\($0)://beta.itunes.apple.com/v1/app/6841071591")
    }

    /// TestFlight and development builds both use the sandbox. Only a development
    /// build carries a provisioning profile.
    static func isOffered(environment: AppStore.Environment, hasProfile: Bool) -> Bool {
        environment == .sandbox && !hasProfile
    }

    static func isOffered() async -> Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "CoderShowTestFlightFeedback")
        #else
        let hasProfile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
        guard !hasProfile, let transaction = try? await AppTransaction.shared else { return false }
        // It only decides whether a link shows, so an unverified answer will do.
        return isOffered(environment: transaction.unsafePayloadValue.environment, hasProfile: hasProfile)
        #endif
    }

    @MainActor
    static func open(with opener: (URL) async -> Bool = { await UIApplication.shared.open($0) }) async {
        for page in pages where await opener(page) { return }
    }
}
