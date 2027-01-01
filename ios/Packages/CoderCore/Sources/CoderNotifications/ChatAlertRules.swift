import CoderModels
import CryptoKit
import Foundation

/// What the app last knew of a chat. It is kept between launches so a
/// background refresh can tell what changed while the app was suspended.
public struct SeenChat: Codable, Hashable, Sendable {
    public var status: ChatStatus
    public var hasUnread: Bool
    /// The turn's label is only compared, so its text is not stored.
    public var summaryDigest: Data?

    enum CodingKeys: String, CodingKey {
        case status, hasUnread, summaryDigest
    }

    /// The label as text, in records of earlier versions.
    enum OldKeys: String, CodingKey {
        case lastTurnSummary
    }

    public init(status: ChatStatus, hasUnread: Bool, summaryDigest: Data?) {
        self.status = status
        self.hasUnread = hasUnread
        self.summaryDigest = summaryDigest
    }

    public init(_ chat: Chat) {
        self.init(status: chat.status, hasUnread: chat.hasUnread, summaryDigest: Self.digest(chat.lastTurnSummary))
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(ChatStatus.self, forKey: .status)
        hasUnread = try values.decode(Bool.self, forKey: .hasUnread)
        summaryDigest = try values.decodeIfPresent(Data.self, forKey: .summaryDigest)
            ?? Self.digest(try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(String.self, forKey: .lastTurnSummary))
    }

    /// Nil for no label and for an empty one.
    static func digest(_ summary: String?) -> Data? {
        let text = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : Data(SHA256.hash(data: Data(text.utf8)))
    }
}

/// How a turn ended, in the two kinds the server pushes
/// (`coderd/x/chatd/chatd.go:2151-2190`).
public enum TurnOutcome: Hashable, Sendable {
    case finished
    case failed
}

/// When a chat's change is worth a notification. Like the web's chime and
/// the server's push, only root chats the user owns count
/// (docs/07 section 9.1, `chatd.go:2161-2169`).
public enum ChatAlertRules {
    /// The server's push bodies when there is no label or error
    /// (`fallbackTurnStatusLabel`, `coderd/x/chatd/quickgen.go:1568-1579`).
    static let finishedFallback = "Finished latest turn"
    static let failedFallback = "Hit an error"

    public static func counts(_ chat: Chat, userID: String) -> Bool {
        chat.parentChatID == nil && chat.ownerID == userID && !chat.archived
    }

    static func outcome(of status: ChatStatus) -> TurnOutcome? {
        switch status {
        case .waiting, .paused: .finished
        case .error: .failed
        default: nil
        }
    }

    static func isBusy(_ status: ChatStatus) -> Bool {
        status == .running || status == .interrupting || status == .requiresAction
    }

    /// A `status_change` from the watch stream. A finished turn needs the
    /// chime's transition from `running` (`chime.ts:120-136`); any change
    /// to `error` is a failed turn.
    public static func liveOutcome(previous: ChatStatus?, chat: Chat, userID: String) -> TurnOutcome? {
        guard counts(chat, userID: userID), let previous, previous != chat.status else { return nil }
        switch outcome(of: chat.status) {
        case .finished: return previous == .running ? .finished : nil
        case .failed: return .failed
        case nil: return nil
        }
    }

    /// A list page read after a gap, such as a background refresh. The
    /// server's `has_unread` says the turn's answer is unread; a chat that
    /// was busy, or read, when last seen has ended a turn since. A chat the
    /// app never saw counts when it was created after the last snapshot.
    public static func snapshotOutcome(previous: SeenChat?, chat: Chat, userID: String, since: Timestamp?) -> TurnOutcome? {
        guard counts(chat, userID: userID), chat.hasUnread, let outcome = outcome(of: chat.status) else { return nil }
        if let previous {
            return isBusy(previous.status) || !previous.hasUnread ? outcome : nil
        }
        guard let since, chat.createdAt > since else { return nil }
        return outcome
    }

    /// The alert body: the turn's label or the error. A label the
    /// app already saw before the turn ended belongs to an earlier turn.
    public static func body(for outcome: TurnOutcome, chat: Chat, previousDigest: Data?) -> String {
        switch outcome {
        case .failed:
            let message = chat.lastError?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return message.isEmpty ? failedFallback : message
        case .finished:
            let summary = chat.lastTurnSummary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return summary.isEmpty || SeenChat.digest(summary) == previousDigest ? finishedFallback : summary
        }
    }
}
