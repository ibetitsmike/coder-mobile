import AgentsFeature
import CoderModels
import ConversationFeature
import UIKit
import WidgetKit

/// The app icon's quick actions: New chat, Workspaces and, while a chat
/// waits on the user, Needs you. Without a signed-in account there are none.
@MainActor
final class QuickActions {
    static let shared = QuickActions()

    enum Kind: String {
        case newChat = "com.coder.ios.new-chat"
        case workspaces = "com.coder.ios.workspaces"
        case needsYou = "com.coder.ios.needs-you"
    }

    private static let chatKey = "chat"
    private static let accountKey = "account"
    private var update: Task<Void, Never>?
    private let widget = Bundle.main.bundleIdentifier.flatMap(AgentsWidgetStore.init(appID:))
    /// Whether a chat waits on the user, by its last change, so leaving the
    /// app again reads only the chats that moved.
    private var checked: [String: (updatedAt: Timestamp, waits: Bool)] = [:]

    func clear() {
        update?.cancel()
        UIApplication.shared.shortcutItems = []
        showInWidget(nil)
    }

    /// The menu and the Home Screen widget show only outside the app, so they
    /// are brought up to date as the app leaves the screen.
    func refresh(_ app: AppModel) {
        update?.cancel()
        guard let session = app.accountSession else { return clear() }
        func publish(_ needsYou: [Chat]) {
            UIApplication.shared.shortcutItems = Self.items(
                canUseAgents: session.canUseAgents != false, needsYou: needsYou, accountID: session.notificationID
            )
        }
        publish([])
        if session.canUseAgents == false {
            showInWidget(nil)
        } else if app.requireBiometry {
            showInWidget(AgentsWidgetSnapshot(accountID: session.notificationID, host: nil, chats: [], checkedAt: .now))
        } else if let shown = widget?.load(), shown.accountID != session.notificationID || shown.host == nil {
            showInWidget(nil)
        }
        // The app lock covers what the chats say, and that they wait.
        guard session.canUseAgents != false, !app.requireBiometry else { return }
        let end = SignedInSession.beginBackgroundTask("Quick actions")
        update = Task {
            defer { end() }
            let client = session.client
            let digest = try? await AgentsDigest.fetch(service: .live(client: client)) { chat in
                if chat.forkActivity?.waitsForAnswer == true { return true }
                if let known = await self.checked[chat.id], known.updatedAt == chat.updatedAt { return known.waits }
                let waits = try await ConversationService.live(client: client, chatID: chat.id).fetchPendingInput() != nil
                await self.record(chat, waits: waits)
                return waits
            }
            guard let digest, !Task.isCancelled, app.accountSession === session, !app.requireBiometry else { return }
            publish(digest.needsYou)
            self.showInWidget(AgentsWidgetSnapshot(
                accountID: session.notificationID, host: session.account.deployment.displayHost, digest: digest, checkedAt: .now
            ))
        }
    }

    /// After a background check. A launch that has no session yet leaves
    /// everything as it is.
    func refreshInBackground(_ app: AppModel) async {
        guard app.accountSession != nil else { return }
        refresh(app)
        await update?.value
    }

    private func showInWidget(_ snapshot: AgentsWidgetSnapshot?) {
        guard let widget else { return }
        if let snapshot { widget.save(snapshot) } else { widget.clear() }
        WidgetCenter.shared.reloadTimelines(ofKind: AgentsWidgetSnapshot.kind)
    }

    private func record(_ chat: Chat, waits: Bool) {
        checked[chat.id] = (chat.updatedAt, waits)
    }

    static func items(canUseAgents: Bool, needsYou: [Chat], accountID: String) -> [UIApplicationShortcutItem] {
        var items: [UIApplicationShortcutItem] = []
        if canUseAgents {
            items.append(item(.newChat, title: String(localized: "New chat"), symbol: "square.and.pencil"))
        }
        items.append(item(.workspaces, title: String(localized: "Workspaces"), symbol: "display"))
        if canUseAgents, let first = needsYou.first {
            items.append(item(
                .needsYou, title: String(localized: "Needs you"),
                // The count only: a title would show on the Home Screen.
                subtitle: needsYou.count == 1 ? String(localized: "1 chat") : String(localized: "\(needsYou.count) chats"),
                symbol: "questionmark.bubble", userInfo: [chatKey: first.id, accountKey: accountID]
            ))
        }
        return items
    }

    private static func item(
        _ kind: Kind, title: String, subtitle: String? = nil, symbol: String, userInfo: [String: String] = [:]
    ) -> UIApplicationShortcutItem {
        UIApplicationShortcutItem(
            type: kind.rawValue, localizedTitle: title, localizedSubtitle: subtitle,
            icon: UIApplicationShortcutIcon(systemImageName: symbol), userInfo: userInfo.mapValues { $0 as NSString }
        )
    }

    @discardableResult
    static func perform(_ item: UIApplicationShortcutItem, in app: AppModel) -> Bool {
        switch Kind(rawValue: item.type) {
        case .newChat: app.open(.newChat(voiceMode: false))
        case .workspaces: app.open(.workspaces)
        case .needsYou:
            guard let chatID = item.userInfo?[chatKey] as? String,
                  let accountID = item.userInfo?[accountKey] as? String else { return false }
            app.openNotification(.chat(id: chatID, voiceMode: false), accountID: accountID)
        case nil: return false
        }
        return true
    }
}

extension AgentsWidgetSnapshot {
    /// What needs the user first, then what failed, then what still works.
    init(accountID: String, host: String, digest: AgentsDigest, checkedAt: Date) {
        // As in a Live Activity, a chat parked on a client tool needs you.
        let parked = digest.workingChats.filter { $0.status == .requiresAction }
        let working = digest.workingChats.filter { $0.status != .requiresAction }
        func entries(_ chats: [CoderModels.Chat], _ phase: Phase) -> [Chat] {
            chats.map { Chat(id: $0.id, title: $0.title, phase: phase) }
        }
        // A chat that changed between the digest's two reads is in both.
        var seen: Set<String> = []
        let all = (entries(digest.needsYou + parked, .needsYou) + entries(digest.failed, .failed) + entries(working, .working))
            .filter { seen.insert($0.id).inserted }
        self.init(accountID: accountID, host: host, chats: Array(all.prefix(Self.maxChats)), checkedAt: checkedAt)
    }
}

/// Receives the quick actions, which UIKit hands to the scene only.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem { QuickActions.perform(item, in: .shared) }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem) async -> Bool {
        QuickActions.perform(shortcutItem, in: .shared)
    }
}
