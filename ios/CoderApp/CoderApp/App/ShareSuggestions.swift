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
        INInteraction.delete(with: [ShareInbox.Target(accountID: accountID, chatID: chatID).conversationID])
    }

    static func forget(accountID: String) {
        INInteraction.delete(with: accountID)
    }

    /// The app lock covers the chats' titles.
    static func forgetAll() {
        INInteraction.deleteAll()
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
