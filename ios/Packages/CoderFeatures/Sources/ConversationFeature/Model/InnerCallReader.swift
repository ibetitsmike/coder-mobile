import CoderAPI
import CoderModels
import Foundation
import Observation

/// Reads the inner calls of a message when one of its `bash` cards is opened, and keeps them for the visit.
@MainActor
@Observable
final class InnerCallReader {
    /// The inner calls of one message, which its `bash` calls share.
    struct Journal: Equatable {
        fileprivate(set) var calls: [ChatNestedCall] = []
        fileprivate(set) var isLoading = false
        fileprivate(set) var hasFailed = false
        /// The `bash` calls that had ended when the last read began.
        fileprivate var covered: Set<String> = []
        fileprivate var asked: Set<String> = []

        fileprivate func needs(_ bashID: String) -> Bool {
            hasFailed || !covered.contains(bashID) || calls.contains { $0.key.providerCallID == bashID && $0.isRunning }
        }
    }

    private(set) var messages: [Int64: Journal] = [:]
    private(set) var visit = 0
    @ObservationIgnored private var isUnavailable = false
    @ObservationIgnored private var reads = 0
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let entries: @MainActor () -> [ParsedMessageEntry]
    @ObservationIgnored private let fetch: @Sendable (Int64) async throws -> [ChatNestedCall]

    init(
        entries: @escaping @MainActor () -> [ParsedMessageEntry],
        fetch: @escaping @Sendable (Int64) async throws -> [ChatNestedCall]
    ) {
        self.entries = entries
        self.fetch = fetch
    }

    /// Keeps the calls on screen until the new visit has read them again.
    func nextVisit() {
        visit += 1
        isUnavailable = false
        messages = messages.mapValues { Journal(calls: $0.calls) }
    }

    func open(_ messageID: Int64, bashID: String) {
        var journal = messages[messageID] ?? Journal()
        guard !isUnavailable, journal.needs(bashID) else { return }
        let isReading = journal.isLoading
        journal.isLoading = true
        journal.hasFailed = false
        journal.asked.insert(bashID)
        messages[messageID] = journal
        if !isReading { Task { await read(messageID, visit: visit) } }
    }

    /// What stopped the processes of the chat. One command can stop what another one started.
    func signals(slugs: [String: String]) -> [String: MergedTool.Signal] {
        let inner = messages.values.flatMap(\.calls).filter { $0.toolID == "builtin:process_signal" }
            .map { $0.innerTool(bash: MergedTool(id: "", name: "bash", status: .completed), slugs: slugs).tool }
        return processSignals(entries().flatMap(\.parsed.tools) + inner)
    }

    private func read(_ messageID: Int64, visit: Int) async {
        // Goes on when a card of a command that ended during the read was opened.
        while visit == self.visit, let journal = messages[messageID], journal.isLoading {
            let wanted = journal.asked.union(endedBashCalls(messageID))
            await takeSlot()
            let result: Result<[ChatNestedCall], any Error>
            do { result = .success(try await fetch(messageID)) } catch { result = .failure(error) }
            freeSlot()
            guard visit == self.visit, var journal = messages[messageID] else { return }
            switch result {
            case .success(let calls):
                journal.calls = calls
                journal.covered = wanted
                journal.isLoading = !journal.asked.isSubset(of: wanted)
            case .failure(let error):
                if let status = (error as? APIError)?.status, status == 403 || status == 404 {
                    isUnavailable = true
                    messages = [:]
                    return
                }
                journal.isLoading = false
                journal.hasFailed = true
            }
            messages[messageID] = journal
        }
    }

    private func endedBashCalls(_ messageID: Int64) -> [String] {
        (entries().last { $0.message.id == messageID }?.parsed.tools ?? [])
            .filter { $0.isShellCall && $0.status != .running && $0.result != nil }.map(\.id)
    }

    private func takeSlot() async {
        if reads < 2 { reads += 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }

    private func freeSlot() {
        if waiting.isEmpty { reads -= 1 } else { waiting.removeFirst().resume() }
    }
}
