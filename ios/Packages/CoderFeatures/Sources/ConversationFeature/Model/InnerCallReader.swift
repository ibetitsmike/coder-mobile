import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Observation
import QueryCache

/// Reads the inner calls of a message when one of its `bash` cards is opened, and keeps them for the visit.
/// One watch of the chat follows the cards that are open while their command or one of its calls runs.
@MainActor
@Observable
final class InnerCallReader {
    /// The inner calls of one message, which its `bash` calls share.
    struct Journal: Equatable {
        fileprivate(set) var calls: [ChatNestedCall] = []
        fileprivate(set) var isLoading = false
        fileprivate(set) var hasFailed = false
        /// The watch can go on from here without a gap. Nil before a read and after a watch.
        fileprivate var cursor: Int64?
        /// The `bash` calls that had ended when the last read began.
        fileprivate var covered: Set<String> = []
        fileprivate var asked: Set<String> = []

        func runs(_ bashID: String) -> Bool {
            calls.contains { $0.key.providerCallID == bashID && $0.isRunning }
        }

        fileprivate func needs(_ bashID: String) -> Bool {
            hasFailed || !covered.contains(bashID) || runs(bashID)
        }
    }

    @MainActor
    @Observable
    fileprivate final class Watch {
        enum Link: Equatable {
            case down, open
            /// Without a status the session has ended.
            case refused(Int?)
        }

        var link = Link.down
        var arrived: [ChatNestedCall] = []
        @ObservationIgnored var cursor: Int64
        @ObservationIgnored var hasOpened = false

        init(cursor: Int64) { self.cursor = cursor }

        var isRefused: Bool { if case .refused = link { true } else { false } }
    }

    // As the web. The server looks for new events once a second.
    private static let linger = Duration.seconds(5)
    private static let redraw = Duration.milliseconds(250)

    private(set) var messages: [Int64: Journal] = [:]
    private(set) var visit = 0
    var isInFront = true
    var isLocked = false
    private var watch: Watch?
    /// The open cards that need the changes, counted for each message.
    private var followers: [Int64: Int] = [:]
    private var isUnavailable = false
    /// The server has the journal and no watch for it.
    private var isWatchRefused = false
    @ObservationIgnored private var reads = 0
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let entries: @MainActor () -> [ParsedMessageEntry]
    @ObservationIgnored private let fetch: ChatNestedCallsFetch
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    init(
        entries: @escaping @MainActor () -> [ParsedMessageEntry],
        fetch: @escaping ChatNestedCallsFetch,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.entries = entries
        self.fetch = fetch
        self.sleep = sleep
    }

    /// Keeps the calls on screen until the new visit has read them again.
    func nextVisit() {
        visit += 1
        isUnavailable = false
        isWatchRefused = false
        watch = nil
        messages = messages.mapValues { Journal(calls: $0.calls) }
    }

    /// The watch brings every change of these calls, so their card does not read them.
    func isLive(_ messageID: Int64) -> Bool {
        watch != nil && messages[messageID]?.cursor != nil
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

    /// `observe` reads a followed message again once it has not failed.
    func retry(_ messageID: Int64) {
        messages[messageID]?.hasFailed = false
    }

    /// Runs as long as a card needs the changes of its calls.
    func follow(_ messageID: Int64) async {
        followers[messageID, default: 0] += 1
        await waitUntilCancelled()
        let others = followers[messageID, default: 1] - 1
        followers[messageID] = others > 0 ? others : nil
    }

    func observe(_ connect: @escaping ChatNestedCallsWatch) async {
        async let followedReads: Void = readFollowed()
        var refusals = 0
        while !Task.isCancelled {
            await waitUntil { self.start != nil }
            guard !Task.isCancelled, let start else { continue }
            let watch = Watch(cursor: start)
            await run(watch, connect)
            if watch.hasOpened { refusals = 0 }
            guard !Task.isCancelled, case .refused(let status) = watch.link else { continue }
            // A cursor that the server does not take gets one new read. Anything else is a server without the watch.
            refusals += 1
            if status != 400 || refusals > 1 { isWatchRefused = true }
        }
        await followedReads
    }

    /// What stopped the processes of the chat. One command can stop what another one started.
    func signals(slugs: [String: String]) -> [String: MergedTool.Signal] {
        let inner = messages.values.flatMap(\.calls).filter { $0.toolID == "builtin:process_signal" }
            .map { $0.innerTool(bash: MergedTool(id: "", name: "bash", status: .completed), slugs: slugs).tool }
        return processSignals(entries().flatMap(\.parsed.tools) + inner)
    }

    // MARK: Watch

    var isPaused: Bool { !isInFront || isLocked }

    private var unread: [Int64] {
        guard !isUnavailable, !isWatchRefused, !isPaused else { return [] }
        return followers.keys.filter { id in
            guard let journal = messages[id] else { return true }
            return journal.cursor == nil && !journal.isLoading && !journal.hasFailed
        }
    }

    /// Waits for every read on its way, because its cursor can be older than the others.
    private var start: Int64? {
        guard !isUnavailable, !isWatchRefused, !isPaused, unread.isEmpty,
              !messages.values.contains(where: \.isLoading) else { return nil }
        return followers.keys.compactMap { messages[$0]?.cursor }.min()
    }

    private func readFollowed() async {
        while !Task.isCancelled {
            await waitUntil { !self.unread.isEmpty }
            guard !Task.isCancelled else { return }
            for id in unread {
                messages[id, default: Journal()].isLoading = true
                Task { await read(id, visit: visit) }
            }
        }
    }

    private func run(_ watch: Watch, _ connect: @escaping ChatNestedCallsWatch) async {
        self.watch = watch
        for (id, journal) in messages where (journal.cursor ?? watch.cursor) < watch.cursor {
            // A read from before the start has a gap.
            messages[id]?.cursor = nil
        }
        let ended = await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.receive(watch, connect) }
            group.addTask { await self.mergeArrived(watch) }
            let ended = await self.untilUnused(watch)
            group.cancelAll()
            return ended
        }
        // A new visit has begun.
        guard self.watch === watch else { return }
        merge(watch)
        self.watch = nil
        messages = messages.reduce(into: [:]) { result, entry in
            var journal = entry.value
            if journal.cursor != nil { journal.covered.formUnion(ended[entry.key] ?? []) }
            journal.cursor = nil
            result[entry.key] = journal
        }
    }

    /// Gives the `bash` calls of each message whose calls the watch has shown to their end.
    private func untilUnused(_ watch: Watch) async -> [Int64: [String]] {
        while !Task.isCancelled {
            await waitUntil { self.followers.isEmpty || watch.isRefused || self.isPaused }
            if watch.isRefused || isPaused { break }
            let ended = Dictionary(uniqueKeysWithValues: messages.keys.map { ($0, endedBashCalls($0)) })
            let isQuiet = await withTaskGroup(of: Bool.self) { [sleep] group in
                group.addTask {
                    await waitUntil { !self.followers.isEmpty || watch.link != .open || self.isPaused }
                    return false
                }
                group.addTask { (try? await sleep(Self.linger)) != nil }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if Task.isCancelled { break }
            if isQuiet { return ended }
            // After a lost connection an open card reads once more, or its calls would run forever.
            if followers.isEmpty { break }
        }
        return [:]
    }

    private func receive(_ watch: Watch, _ connect: ChatNestedCallsWatch) async {
        for await event in connect({ await watch.cursor }) {
            switch event {
            case .open:
                watch.hasOpened = true
                watch.link = .open
            case .frame(let frame):
                guard let event = await Self.decode(frame) else { continue }
                if let call = event.call {
                    // A slow screen holds the socket back instead of collecting calls.
                    await waitUntil { watch.arrived.count < 64 }
                    watch.arrived.append(call)
                }
                watch.cursor = event.cursor
            case .disconnected: watch.link = .down
            case .unauthorized: watch.link = .refused(nil)
            case .closed(let closed): watch.link = .refused(closed.httpStatus)
            }
        }
    }

    @concurrent
    private static func decode(_ frame: SocketFrame) async -> ChatNestedCallEvent? {
        try? WireJSON.decoder.decode(ChatNestedCallEvent.self, from: frame.data)
    }

    private func mergeArrived(_ watch: Watch) async {
        while !Task.isCancelled {
            await waitUntil { !watch.arrived.isEmpty }
            guard !Task.isCancelled, self.watch === watch else { return }
            merge(watch)
            try? await sleep(Self.redraw)
        }
    }

    private func merge(_ watch: Watch) {
        guard !watch.arrived.isEmpty else { return }
        // A message without an entry has no card that was open.
        for (id, calls) in Dictionary(grouping: watch.arrived, by: \.key.assistantMessageID) {
            guard let journal = messages[id] else { continue }
            messages[id]?.calls = newestCalls(calls + journal.calls)
        }
        watch.arrived = []
    }

    // MARK: Read

    private func read(_ messageID: Int64, visit: Int) async {
        // Goes on when a card of a command that ended during the read was opened.
        while visit == self.visit, let journal = messages[messageID], journal.isLoading {
            let wanted = journal.asked.union(endedBashCalls(messageID))
            await takeSlot()
            let result: Result<ChatNestedCallSnapshot, any Error>
            do { result = .success(try await fetch(messageID)) } catch { result = .failure(error) }
            freeSlot()
            guard visit == self.visit, var journal = messages[messageID] else { return }
            switch result {
            case .success(let snapshot):
                // The watch can have brought newer copies during the read.
                journal.calls = newestCalls(snapshot.calls + journal.calls)
                journal.cursor = snapshot.cursor ?? 0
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
