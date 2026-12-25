import CoderModels
import Foundation
import QueryCache

/// "Check my agents", the morning summary: the chats that need you, then
/// the recent failed and finished ones, then a count of those still working.
/// Only top-level chats count; sub-agents are nested in their parent, as
/// the list shows them. A chat needs you when its last turn ended with an
/// open question or plan, which leaves it `waiting` like any finished turn.
public struct AgentsDigest: Equatable, Sendable {
    /// Waiting on a question or plan, however old.
    public var needsYou: [Chat]
    /// Unread or updated in the last day, so an old failure is not
    /// reported every morning.
    public var failed: [Chat]
    /// Recent like `failed`, with no question or plan left open.
    public var finished: [Chat]
    /// Running, interrupting or parked on a client tool, as the list's
    /// active group counts them.
    public var working: Int
    /// The chats `working` counts, for the Home Screen widget.
    public var workingChats: [Chat]
    /// Recent waiting chats whose question check failed twice, or that were
    /// past the number checked.
    public var unchecked: Int

    static let activeParams = ChatListParams(statuses: [.running, .requiresAction, .error])
    static let waitingParams = ChatListParams(statuses: [.waiting])
    static let maxPages = 4
    static let recentInterval: TimeInterval = 24 * 60 * 60
    /// Each check reads a page of messages; at 4 at a time with one retry,
    /// 12 checks stay well inside the time Shortcuts gives an intent.
    static let maxChecked = 12
    static let checkConcurrency = 4
    static let namedChats = 3
    static let titleLimit = 40

    public init(needsYou: [Chat] = [], failed: [Chat] = [], finished: [Chat] = [], working: Int = 0, unchecked: Int = 0, workingChats: [Chat] = []) {
        self.needsYou = needsYou
        self.failed = failed
        self.finished = finished
        self.working = working
        self.unchecked = unchecked
        self.workingChats = workingChats
    }

    static func isRecent(_ chat: Chat, now: Date) -> Bool {
        chat.hasUnread || now.timeIntervalSince(chat.updatedAt.date) < recentInterval
    }

    private static func counts(_ chat: Chat) -> Bool {
        chat.parentChatID == nil && !chat.archived
    }

    /// Up to four pages of active and failed chats, then the first page of
    /// waiting chats. The recent waiting chats are checked for a question
    /// first, then the older ones, 4 at a time, each retried once after a
    /// failure or `checkTimeout`.
    public static func fetch(
        service: AgentsListService,
        now: Date = .now,
        checkTimeout: Duration = .seconds(5),
        isWaitingOnUser: @escaping @Sendable (Chat) async throws -> Bool
    ) async throws -> AgentsDigest {
        var active: [Chat] = []
        for page in 0..<maxPages {
            let batch = try await service.chats(activeParams, page * ChatListParams.pageLimit)
            active += batch
            if batch.count < ChatListParams.pageLimit { break }
        }
        active = active.filter(counts)
        let waiting = try await service.chats(waitingParams, 0).filter(counts)
        let recent = waiting.filter { isRecent($0, now: now) }
        let older = waiting.filter { !isRecent($0, now: now) }
        let checked = Array((recent + older).prefix(maxChecked))
        let results = await check(checked, timeout: checkTimeout, isWaitingOnUser: isWaitingOnUser)
        let recentIDs = Set(recent.map(\.id))
        let finishedIDs = Set(zip(checked, results).compactMap { $1 == false ? $0.id : nil })
        let failedChecks = zip(checked, results).count { recentIDs.contains($0.id) && $1 == nil }
        let working = active.filter { $0.status != .error }
        return AgentsDigest(
            needsYou: zip(checked, results).compactMap { $1 == true ? $0 : nil },
            failed: active.filter { $0.status == .error && isRecent($0, now: now) },
            finished: recent.filter { finishedIDs.contains($0.id) },
            working: working.count,
            unchecked: failedChecks + max(0, recent.count - maxChecked),
            workingChats: working
        )
    }

    /// Nil where both attempts failed.
    private static func check(
        _ chats: [Chat],
        timeout: Duration,
        isWaitingOnUser: @escaping @Sendable (Chat) async throws -> Bool
    ) async -> [Bool?] {
        await withTaskGroup(of: (Int, Bool?).self) { group in
            func add(_ index: Int) {
                let chat = chats[index]
                group.addTask {
                    for _ in 0..<2 {
                        if let result = await attempt(chat, timeout: timeout, isWaitingOnUser: isWaitingOnUser) {
                            return (index, result)
                        }
                    }
                    return (index, nil)
                }
            }
            var results = [Bool?](repeating: nil, count: chats.count)
            var next = min(checkConcurrency, chats.count)
            for index in 0..<next { add(index) }
            for await (index, result) in group {
                results[index] = result
                if next < chats.count {
                    add(next)
                    next += 1
                }
            }
            return results
        }
    }

    private static func attempt(
        _ chat: Chat,
        timeout: Duration,
        isWaitingOnUser: @escaping @Sendable (Chat) async throws -> Bool
    ) async -> Bool? {
        await withTaskGroup(of: Bool?.self) { group in
            group.addTask { try? await isWaitingOnUser(chat) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    enum Detail: Sendable {
        /// Up to three names per group, for the Shortcut's result and for
        /// Siri to read with no screen.
        case full
        /// Counts in one sentence, above the snippet that names the chats.
        case short
        /// No names, for a locked device.
        case countsOnly
    }

    public struct Output: Equatable, Sendable {
        /// The Shortcut's result, and what Siri reads with no screen.
        public var text: String
        /// What the screen shows, and Siri reads, with the snippet: the
        /// counts when the snippet names the chats, else `text`.
        public var supporting: String
        public var showsNames: Bool
    }

    /// Names stay off a locked device.
    public func output(deviceLocked: Bool) -> Output {
        let showsNames = !deviceLocked
        let text = text(showsNames ? .full : .countsOnly)
        let snippetNamesChats = showsNames && (!needsYou.isEmpty || !failed.isEmpty || !finished.isEmpty)
        return Output(text: text, supporting: snippetNamesChats ? self.text(.short) : text, showsNames: showsNames)
    }

    func text(_ detail: Detail) -> String {
        guard !needsYou.isEmpty || !failed.isEmpty || !finished.isEmpty || working > 0 || unchecked > 0 else {
            return L10n.format("agents.digest.prefix", L10n.string("agents.digest.quiet"))
        }
        if detail == .short { return shortText() }
        var sentences: [String] = []
        func group(_ label: String, _ chats: [Chat]) {
            guard !chats.isEmpty else { return }
            let named = detail == .full ? Self.namedChats : 0
            guard named > 0 else {
                sentences.append(L10n.format("agents.digest.sentence", label))
                return
            }
            var names = chats.prefix(named).map { Self.shortened($0.title) }
            if chats.count > named { names.append(L10n.format("agents.digest.more", chats.count - named)) }
            let sentence = L10n.format("agents.digest.named", label, ListFormatter.localizedString(byJoining: names))
            // A title often ends in its own punctuation, or in the cut's ellipsis.
            sentences.append(sentence.last.map(".?!\u{2026}".contains) == true ? sentence : L10n.format("agents.digest.sentence", sentence))
        }
        if needsYou.isEmpty {
            sentences.append(L10n.format("agents.digest.sentence", L10n.string("agents.digest.nothingNeedsYou")))
        } else {
            group(L10n.format(needsYou.count == 1 ? "agents.digest.needsYou.one" : "agents.digest.needsYou.other", needsYou.count), needsYou)
        }
        group(L10n.format("agents.digest.failed", failed.count), failed)
        group(L10n.format("agents.digest.finished", finished.count), finished)
        if working > 0 {
            let label = L10n.format(working == 1 ? "agents.digest.working.one" : "agents.digest.working.other", working)
            sentences.append(L10n.format("agents.digest.sentence", label))
        }
        if unchecked > 0 {
            sentences.append(L10n.format(unchecked == 1 ? "agents.digest.unchecked.one" : "agents.digest.unchecked.other", unchecked))
        }
        if detail == .countsOnly, !needsYou.isEmpty || !failed.isEmpty || !finished.isEmpty {
            sentences.append(L10n.string("agents.digest.unlock"))
        }
        return L10n.format("agents.digest.prefix", sentences.joined(separator: " "))
    }

    /// "Coder: 2 chats need you, 1 failed, 2 finished, and 3 still working."
    private func shortText() -> String {
        var parts: [String] = []
        if needsYou.isEmpty {
            parts.append(L10n.string("agents.digest.nothingNeedsYou"))
        } else {
            parts.append(L10n.format(needsYou.count == 1 ? "agents.digest.needsYou.one" : "agents.digest.needsYou.other", needsYou.count))
        }
        if !failed.isEmpty { parts.append(L10n.format("agents.digest.failed", failed.count)) }
        if !finished.isEmpty { parts.append(L10n.format("agents.digest.finished", finished.count)) }
        if working > 0 { parts.append(L10n.format("agents.digest.short.working", working)) }
        var sentences = [L10n.format("agents.digest.sentence", ListFormatter.localizedString(byJoining: parts))]
        if unchecked > 0 {
            sentences.append(L10n.format(unchecked == 1 ? "agents.digest.unchecked.one" : "agents.digest.unchecked.other", unchecked))
        }
        return L10n.format("agents.digest.prefix", sentences.joined(separator: " "))
    }

    static func shortened(_ title: String) -> String {
        guard title.count > titleLimit else { return title }
        return title.prefix(titleLimit - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}
