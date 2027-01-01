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
        removePreviews([previewStore(account)], defaults: defaults)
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
                // Everything else puts the account first.
                key.hasPrefix("http") && key.contains("://") && !scopes.contains { key.hasPrefix($0 + ".") }
            }
            if isLeft { defaults.removeObject(forKey: key) }
        }
    }

    static func signedIn(_ account: SavedAccount, defaults: UserDefaults) {
        keepPreview(previewStore(account), defaults: defaults)
        guard let removed = defaults.stringArray(forKey: removedKey), removed.contains(account.notificationScope) else { return }
        defaults.set(removed.filter { $0 != account.notificationScope }, forKey: removedKey)
    }

    // MARK: Keys without an account

    /// When the first start of a version that names the account in every key was.
    private static let assignedKey = "accountData.assigned"
    private static let oldKeysStay: TimeInterval = 7 * 24 * 60 * 60
    /// These name neither an account nor anything that belongs to one.
    private static let oldKeysWithoutID = ["agents.empty-input", "agents.selected-organization-id", "agents.selected-workspace-id"]
    /// The rest names a chat, project, workspace, organization or model, so the account that
    /// reads it is the one it belongs to.
    private nonisolated static let oldKeysWithID = [
        "agents.draft-input.", "agents.empty-input:", "agents.selected-mcp-server-ids.", "agents.reasoning-effort.",
        PortProtocolPreference.keyPrefix, RecentModels.key(userID: nil),
    ]

    nonisolated static func movesWhenRead(_ key: String) -> Bool { oldKeysWithID.contains { key.hasPrefix($0) } }

    private static func oldKeys(_ defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { key in
            movesWhenRead(key) || (key.hasPrefix("agents.") && !keysByScope.contains { key.hasPrefix($0) })
        }
    }

    static func removeOldKeys(defaults: UserDefaults) {
        for key in oldKeys(defaults) { defaults.removeObject(forKey: key) }
    }

    /// Earlier versions kept drafts and the choices of New chat without the account. At the first
    /// start they move to the only account. With several, the open one gets what has no ID, and
    /// `SessionDefaults` moves the others when an account reads them. What no account read goes
    /// after a week.
    static func assignOldKeys(accounts: [SavedAccount], current: SavedAccount?, defaults: UserDefaults, now: Date = .now) {
        let signedIn = accounts.filter { !$0.signedOut }
        guard let owner = signedIn.first(where: { $0.deployment == current?.deployment }) ?? signedIn.first else {
            return removeOldKeys(defaults: defaults)
        }
        if let assigned = defaults.object(forKey: assignedKey) as? Date {
            if now.timeIntervalSince(assigned) > oldKeysStay { removeOldKeys(defaults: defaults) }
            return
        }
        for key in oldKeys(defaults) where oldKeysWithoutID.contains(key) || (accounts.count == 1 && movesWhenRead(key)) {
            move(key, to: "\(owner.notificationScope).\(key)", defaults: defaults)
        }
        defaults.set(now, forKey: assignedKey)
    }

    nonisolated static func move(_ old: String, to new: String, defaults: UserDefaults) {
        if defaults.object(forKey: new) == nil { defaults.set(defaults.object(forKey: old), forKey: new) }
        defaults.removeObject(forKey: old)
    }

    // MARK: Previews

    /// The web storages that have to go. They stay listed until WebKit has deleted them.
    private static let previewsKey = "accountData.previews"

    private static func previewStore(_ account: SavedAccount) -> UUID {
        AppPreviewDataStore.identifier(deployment: account.deployment.rawValue, userID: account.userID)
    }

    private static func listedPreviews(_ defaults: UserDefaults) -> [UUID] {
        (defaults.stringArray(forKey: previewsKey) ?? []).compactMap(UUID.init)
    }

    private static func listPreviews(_ ids: [UUID], _ defaults: UserDefaults) {
        defaults.set(ids.isEmpty ? nil : ids.map(\.uuidString), forKey: previewsKey)
    }

    private static func keepPreview(_ id: UUID, defaults: UserDefaults) {
        let listed = listedPreviews(defaults)
        if listed.contains(id) { listPreviews(listed.filter { $0 != id }, defaults) }
    }

    private static func removePreviews(_ ids: [UUID], defaults: UserDefaults) {
        let listed = listedPreviews(defaults)
        listPreviews(listed + ids.filter { !listed.contains($0) }, defaults)
        Task { await removeListedPreviews(defaults: defaults) }
    }

    /// Tries again for a while, because a closing preview can still hold its storage. The next
    /// start goes on with what is left.
    static func removeListedPreviews(
        defaults: UserDefaults, waits: [Duration] = [.zero, .seconds(1), .seconds(5), .seconds(30)],
        remove: (UUID) async -> Bool = { await AppPreviewDataStore.remove($0) }
    ) async {
        for wait in waits {
            guard !listedPreviews(defaults).isEmpty else { return }
            try? await Task.sleep(for: wait)
            // A new sign-in takes its storage off the list.
            for id in listedPreviews(defaults) where listedPreviews(defaults).contains(id) {
                if await remove(id) { keepPreview(id, defaults: defaults) }
            }
        }
    }

    /// At a start: storages that an earlier version could not delete or no longer knows.
    static func removeLeftPreviews(accounts: AccountDirectory, defaults: UserDefaults) async {
        let checkedKey = "accountData.previewsChecked"
        if !defaults.bool(forKey: checkedKey) {
            let found = await AppPreviewDataStore.identifiers()
            let kept = Set(accounts.accounts.filter { !$0.signedOut }.map(previewStore))
            defaults.set(true, forKey: checkedKey)
            removePreviews(found.subtracting(kept).sorted { $0.uuidString < $1.uuidString }, defaults: defaults)
        } else {
            await removeListedPreviews(defaults: defaults)
        }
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

    /// An earlier version kept `key` without the account.
    private func read(_ key: String, scope: String) -> String? {
        let own = "\(scope).\(key)"
        if AccountData.movesWhenRead(key) {
            lock.withLock {
                if !ended, defaults.object(forKey: key) != nil { AccountData.move(key, to: own, defaults: defaults) }
            }
        }
        return defaults.string(forKey: own)
    }

    private func write(_ value: String?, _ key: String, scope: String) {
        write(value, "\(scope).\(key)")
        if AccountData.movesWhenRead(key) { write(nil, key) }
    }

    func drafts(_ scope: String) -> DraftStorage {
        DraftStorage(read: { self.read($0, scope: scope) }, write: { self.write($1, $0, scope: scope) })
    }

    @MainActor
    func ports(_ scope: String) -> PortProtocolPreference {
        PortProtocolPreference(read: { self.read($0, scope: scope) }, write: { self.write($1, $0, scope: scope) })
    }

    /// The names of unfinished uploads, whose key has the account at its end.
    var uploads: DraftStorage {
        DraftStorage(read: { self.defaults.string(forKey: $0) }, write: { self.write($1, $0) })
    }

    func panel(_ scope: String) -> PanelPreferences {
        PanelPreferences(read: { self.defaults.string(forKey: $0) }, write: { self.write($1, $0) }).scoped(to: scope)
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
