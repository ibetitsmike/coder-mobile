import CoderModels
import DesignKit
import Foundation

/// What one chat row shows, from `ChatTreeNode.tsx` (docs/06 section 3).
/// Pure, so the precedence rules are unit tested without a view.
public struct ChatRowContent: Equatable, Sendable {
    public var title: String
    public var status: ChatStatus
    public var showsQuestion: Bool
    public var subtitle: String?
    /// An error subtitle clamps to one line instead of truncating.
    public var subtitleIsError: Bool
    public var pullRequest: PullRequestIndicator?
    public var diffStat: DiffStat?
    public var showsUnreadDot: Bool
    public var isShared: Bool

    public struct DiffStat: Equatable, Sendable {
        public var additions: Int
        public var deletions: Int
        public var changedFiles: Int
    }

    /// - Parameters:
    ///   - displayedTurnSummary: `last_turn_summary` after the stale rule
    ///     (`TurnSummaryGate`).
    ///   - modelName: `ChatModelNames.name(for:)`.
    ///   - isStale: the server has not confirmed the row, so nothing in it may look live
    ///   - missingText: the chat has no copy, and the server cannot be reached
    public init(
        chat: Chat,
        isActive: Bool,
        displayedTurnSummary: String?,
        modelName: String?,
        isStale: Bool = false,
        missingText: String? = nil
    ) {
        title = chat.title
        status = isStale && chat.status == .running ? .waiting : chat.shownStatus
        showsQuestion = !isStale && chat.asksWhileWorking
        let errorReason = chat.status == .error ? chat.lastError?.message.nilIfEmpty : nil
        let streamingSubtitle = chat.status == .running
            ? modelName.map { L10n.format("row.subtitle.streaming", $0) }
            : nil
        let staleSubtitle = isStale && chat.status == .running ? L10n.string("row.wasWorking") : nil
        subtitle = missingText ?? staleSubtitle ?? errorReason ?? streamingSubtitle ?? displayedTurnSummary ?? modelName
        subtitleIsError = missingText == nil && errorReason != nil

        // `statusConfig.ts:105-107`, `ChatNodePRIcon.tsx:15-49`.
        let pullRequests = (chat.diffStatuses ?? []).filter { !($0.pullRequestState ?? "").isEmpty }
        switch pullRequests.count {
        case 0:
            pullRequest = nil
        case 1:
            pullRequest = PullRequestIndicator(diffStatus: pullRequests[0])
        default:
            pullRequest = .count(pullRequests.count)
        }
        // `ChatDiffStats.tsx:28-35`: the sole PR's counts, never `diff_status`.
        if pullRequests.count == 1, let entry = pullRequests.first, entry.url?.isEmpty == false,
           entry.additions > 0 || entry.deletions > 0 || entry.changedFiles > 0 {
            diffStat = DiffStat(additions: entry.additions, deletions: entry.deletions, changedFiles: entry.changedFiles)
        } else {
            diffStat = nil
        }
        showsUnreadDot = chat.hasUnread && !isActive
        isShared = chat.shared
    }

    public enum UnreadDot: Equatable, Sendable {
        case replacesSymbol, corner
    }

    /// Where the row shows that it is unread. Work, a failure and a pause
    /// keep their symbol.
    public var unreadDot: UnreadDot? {
        guard showsUnreadDot else { return nil }
        return switch status {
        case .waiting, .requiresAction, .unknown: .replacesSymbol
        case .running, .interrupting, .error, .paused: .corner
        }
    }

    /// The line starts with "Needs you", unless its text is the question, as
    /// the server writes it ("Asked: Frankfurt or Dublin?").
    public var saysNeedsYou: Bool {
        status == .requiresAction && subtitle?.hasPrefix("Asked:") != true
    }
}

/// Row model names from one lookup of every organization's models
/// (`getModelDisplayName`, `tree/modelDisplayName.ts:5-29`).
public struct ChatModelNames: Sendable {
    private let byID: [String: ChatModel]
    private let isLoading: Bool

    public init(models: [ChatModel], isLoading: Bool) {
        byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.isLoading = isLoading
    }

    public func name(for modelConfigID: String) -> String? {
        let id = modelConfigID.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty || id == nilUUID { return L10n.string("row.model.default") }
        guard let model = byID[id] else {
            return isLoading ? nil : L10n.string("row.model.unavailable")
        }
        return model.displayName.nonEmpty ?? model.model.nonEmpty ?? L10n.string("row.model.default")
    }
}

/// The stale-summary rule (`ChatTreeNode.tsx:95-134`): a turn summary that was
/// already present while the chat was running stays hidden after the run
/// ends until a different summary arrives or `releaseInterval` passes.
public struct TurnSummaryGate: Equatable, Sendable {
    public static let releaseInterval: Duration = .seconds(10)

    private var streamingSummary: String?
    private var suppressionExpired = false

    public init(isStreaming: Bool, summary: String?) {
        streamingSummary = isStreaming ? summary?.nonEmpty : nil
    }

    /// Feed the latest chat values; call on every change.
    public mutating func update(isStreaming: Bool, summary: String?) {
        let summary = summary?.nonEmpty
        if isStreaming {
            streamingSummary = summary
            suppressionExpired = false
        } else if streamingSummary != nil, summary != streamingSummary {
            streamingSummary = nil
            suppressionExpired = false
        }
    }

    /// True while the summary is held back; start a `releaseInterval` timer
    /// that calls `expire()` when this turns true.
    public func isStale(isStreaming: Bool, summary: String?) -> Bool {
        let summary = summary?.nonEmpty
        return !isStreaming && summary != nil && !suppressionExpired && streamingSummary == summary
    }

    public mutating func expire() {
        suppressionExpired = true
    }

    public func displayed(isStreaming: Bool, summary: String?) -> String? {
        isStale(isStreaming: isStreaming, summary: summary) ? nil : summary?.nonEmpty
    }
}

extension String {
    /// `asNonEmptyString`: trimmed, or nil when blank.
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var nilIfEmpty: String? { isEmpty ? nil : self }
}
