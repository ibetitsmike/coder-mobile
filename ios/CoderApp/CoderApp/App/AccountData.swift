import CoderAuth
import CoderNotifications
import ConversationFeature
import DesignKit
import Foundation
import PanelFeature
import PortsFeature
import WorkspacesFeature

/// What the app keeps on the phone for one account, and the one place that deletes it
/// (DECISIONS P124). A new key with an account in it belongs in these lists.
@MainActor
enum AccountData {
    nonisolated static let pendingStarts = "workspaces.pendingSequences."
    private static let keysByScope = [
        "agents.running-uploads.", "workspaces.canCreate.", "automations.offered.", "automation.draft.",
    ]
    private static let keysByDeployment = [pendingStarts, ProxyChoiceStore.key(deployment: "")]
    private static let keysByUser = [RecentModels.key(userID: nil)]
    private static let notifications = "notifications."
    private static let copiesOff = "copies.off."
    /// The accounts whose data is known to be gone.
    private static let removedKey = "accountData.removed"

    static func copiesFolder(_ account: SavedAccount) -> String {
        SavedCopiesLibrary.folder(deployment: account.deployment.rawValue, userID: account.userID)
    }

    static func copiesOffKey(_ account: SavedAccount) -> String { copiesOff + copiesFolder(account) }

    /// Everything of a session that ended, whatever ended it. The account's settings stay for its
    /// next sign-in. The saved copies have their own store, `CopyAccess`.
    static func removeSession(_ account: SavedAccount, defaults: UserDefaults) {
        let scope = account.notificationScope
        AttachmentCache.purge(deployment: account.deployment.rawValue, userID: account.userID)
        AppPreviewDataStore.purge(deployment: account.deployment.rawValue, userID: account.userID)
        NotificationSchedule(scope: scope, defaults: defaults).remove()
        let keys = keysByScope.map { $0 + scope } + keysByDeployment.map { $0 + account.deployment.rawValue }
            + keysByUser.map { $0 + account.userID }
        for key in keys { defaults.removeObject(forKey: key) }
        let kept = settings(account)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(scope + ".") && !kept.contains(key) {
            defaults.removeObject(forKey: key)
        }
    }

    /// The rest, for an account that leaves the phone.
    static func removeSettings(_ account: SavedAccount, defaults: UserDefaults) {
        NotificationSettings.remove(from: defaults, scope: account.notificationScope)
        for key in settings(account) { defaults.removeObject(forKey: key) }
    }

    private static func settings(_ account: SavedAccount) -> [String] {
        [copiesOffKey(account), "\(account.notificationScope).\(PanelPreferences.diffStyleKey)"]
    }

    /// At a start: what an earlier version, or a run that ended in the middle, left of accounts
    /// that are signed out or gone.
    static func removeLeftovers(accounts: [SavedAccount], defaults: UserDefaults) {
        let removed = Set(defaults.stringArray(forKey: removedKey) ?? [])
        for account in accounts where account.signedOut && !removed.contains(account.notificationScope) {
            removeSession(account, defaults: defaults)
        }
        let signedOut = accounts.filter(\.signedOut).map(\.notificationScope)
        if Set(signedOut) != removed { defaults.set(signedOut, forKey: removedKey) }

        let scopes = accounts.map(\.notificationScope)
        let owners = keysByScope.map { ($0, scopes) }
            + keysByDeployment.map { ($0, accounts.map(\.deployment.rawValue)) }
            + keysByUser.map { ($0, accounts.map(\.userID)) }
            + [(copiesOff, accounts.map(copiesFolder))]
        for key in defaults.dictionaryRepresentation().keys {
            let isLeft = if let (prefix, known) = owners.first(where: { key.hasPrefix($0.0) }) {
                !known.contains(String(key.dropFirst(prefix.count)))
            } else if key.hasPrefix(notifications) {
                !scopes.contains { key.hasPrefix("\(notifications)\($0).") }
            } else {
                // The project scope and the panel put the account first.
                key.hasPrefix("http") && key.contains(".agents.") && !scopes.contains { key.hasPrefix($0 + ".") }
            }
            if isLeft { defaults.removeObject(forKey: key) }
        }
    }

    static func signedIn(_ account: SavedAccount, defaults: UserDefaults) {
        guard let removed = defaults.stringArray(forKey: removedKey), removed.contains(account.notificationScope) else { return }
        defaults.set(removed.filter { $0 != account.notificationScope }, forKey: removedKey)
    }

    /// Texts and files made for a preview or the share sheet.
    static func removeSharedFiles() {
        FileExport.removeAll()
        ComposerTextPreview.removeAll()
    }
}

/// The preferences of one sign-in. Nothing is written once it ended, so a delayed save or a second
/// window cannot bring back what `AccountData` deleted. A new sign-in gets a new one.
final class SessionDefaults: @unchecked Sendable {
    // UserDefaults is thread safe. The lock lets `end` wait for a write, and a write can lead to
    // another one on the same thread.
    private let defaults: UserDefaults
    private let lock = NSRecursiveLock()
    private var ended = false

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isEnded: Bool { lock.withLock { ended } }

    func end() {
        lock.withLock { ended = true }
    }

    private func write(_ value: Any?, _ key: String) {
        lock.withLock {
            guard !ended else { return }
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }

    var drafts: DraftStorage {
        DraftStorage(read: { self.defaults.string(forKey: $0) }, write: { self.write($1, $0) })
    }

    var panel: PanelPreferences {
        PanelPreferences(read: { self.defaults.string(forKey: $0) }, write: { self.write($1, $0) })
    }

    func proxyChoice(_ deployment: DeploymentID) -> ProxyChoiceStore {
        let key = ProxyChoiceStore.key(deployment: deployment.rawValue)
        return ProxyChoiceStore(data: { self.defaults.data(forKey: key) }, write: { self.write($0, key) })
    }

    func pendingStarts(_ deployment: DeploymentID) -> WorkspaceSequenceStore {
        let key = AccountData.pendingStarts + deployment.rawValue
        return WorkspaceSequenceStore(data: { self.defaults.data(forKey: key) }, write: { self.write($0, key) })
    }
}
