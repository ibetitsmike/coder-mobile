import AgentsFeature
import CoderModels
import Intents
import os
import UIKit

/// The chats the share sheet offers beside the apps. iOS learns them from
/// the ones the user opens and ranks them itself.
enum ShareSuggestions {
    private static let log = Logger(subsystem: "com.coder.ios", category: "ShareSuggestions")

    static func donate(chatID: String, title: String, accountID: String) {
        let interaction = interaction(for: .init(accountID: accountID, chatID: chatID), title: title)
        interaction.donate { error in
            if let error { log.error("Donating a chat failed: \(String(describing: error), privacy: .public)") }
        }
    }

    static func interaction(for target: ShareInbox.Target, title: String) -> INInteraction {
        let intent = INSendMessageIntent(
            recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil,
            speakableGroupName: INSpeakableString(spokenPhrase: title), conversationIdentifier: target.conversationID,
            serviceName: nil, sender: nil, attachments: nil
        )
        if let image { intent.setImage(INImage(imageData: image), forParameterNamed: \.speakableGroupName) }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.identifier = target.conversationID
        interaction.groupIdentifier = target.accountID
        return interaction
    }

    static func forget(chatID: String, accountID: String) {
        let target = ShareInbox.Target(accountID: accountID, chatID: chatID)
        INInteraction.delete(with: [target.conversationID])
        recentChats?.remove(target)
    }

    /// Lists the chats for the "Add to a Coder chat" action. It opens only
    /// outside the app, so this runs as the app leaves the screen.
    @MainActor
    static func publish(_ app: AppModel) {
        if app.accountSession != nil, app.sharedSession == nil {
            recentChats?.clear()
            return
        }
        // A sign-out removes the list first and keeps the session until the end.
        // Rows from the encrypted copies stay in the app (DECISIONS.md P82).
        guard let session = app.accountSession, !session.isDemo, !app.requireBiometry, !app.isSigningOut,
              !session.agentsList.showsSavedRows, session.agentsList.chats != nil else { return }
        let entries = entries(session.agentsList.loadedChats, userID: session.account.userID, accountID: session.notificationID)
        // A filter that matches nothing does not mean that there are no chats.
        if !entries.isEmpty || session.agentsList.params == AgentsListModel.defaultParams { recentChats?.save(entries) }
    }

    static func entries(_ chats: [Chat], userID: String, accountID: String) -> [RecentChats.Entry] {
        chats.filter { $0.ownerID == userID && $0.parentChatID == nil && !$0.archived && !$0.title.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(20)
            .map { .init(target: .init(accountID: accountID, chatID: $0.id), title: $0.title) }
    }

    static var recentChats: RecentChats? { Bundle.main.bundleIdentifier.flatMap(RecentChats.init(appID:)) }

    static func forget(accountID: String) {
        recentChats?.clear()
        INInteraction.delete(with: accountID)
    }

    /// The app lock covers the chats' titles.
    static func forgetAll() {
        INInteraction.deleteAll()
        recentChats?.clear()
    }

    private static let image: Data? = {
        let size = CGSize(width: 120, height: 120)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor(white: 0.04, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let symbol = UIImage(named: "coder.agents")?
                .applyingSymbolConfiguration(.init(pointSize: 52))?.withTintColor(.white, renderingMode: .alwaysOriginal)
            guard let symbol else { return }
            symbol.draw(at: CGPoint(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2))
        }
    }()
}
