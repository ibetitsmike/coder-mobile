import CoderAuth
import Foundation

/// A window's SceneStorage state cannot be deleted from outside, so signing out
/// from the lock screen, removing another account and an ended session leave an
/// unanswered Create draft behind. All of them call purgeAccountData, and each
/// stored draft carries an account mark that purge removes.
enum AutomationDraftStore {
    private static func key(for account: SavedAccount) -> String {
        "automation.draft.\(account.deployment.rawValue).\(account.userID)"
    }

    static func seal(_ text: String, for account: SavedAccount, defaults: UserDefaults) -> String {
        let storageKey = key(for: account)
        if let mark = defaults.string(forKey: storageKey) {
            return mark + "\n" + text
        }
        let mark = UUID().uuidString
        defaults.set(mark, forKey: storageKey)
        return mark + "\n" + text
    }

    static func open(_ stored: String, for account: SavedAccount, defaults: UserDefaults) -> String? {
        guard let mark = defaults.string(forKey: key(for: account)),
              let lineBreak = stored.firstIndex(of: "\n"),
              String(stored[..<lineBreak]) == mark
        else { return nil }
        return String(stored[stored.index(after: lineBreak)...])
    }

    static func purge(_ account: SavedAccount, defaults: UserDefaults) {
        defaults.removeObject(forKey: key(for: account))
    }
}
