import CoderAPI
import CoderModels
import CoderRealtime
import DiffKit
import Foundation

/// Opens the chat's git watch socket (`watchChatGit`, docs/05 section 4).
public struct GitWatchService: Sendable {
    public var events: @Sendable (SocketOutbox) -> AsyncStream<RealtimeEvent>

    public init(events: @escaping @Sendable (SocketOutbox) -> AsyncStream<RealtimeEvent>) {
        self.events = events
    }

    /// The 30 second cap instead of the shared 10 seconds, because the git
    /// endpoint can be slow after a workspace wakes (`useGitWatcher.ts:176-178`).
    public static func live(client: APIClient, chatID: String) -> GitWatchService {
        GitWatchService { outbox in
            ReconnectingSocket(
                client: client,
                makeRequest: { API.watchChatGit(chatID: chatID) },
                outbox: outbox,
                backoff: ReconnectBackoff(maxMilliseconds: 30_000)
            ).events()
        }
    }
}

/// `useGitWatcher` (`AP/hooks/useGitWatcher.ts:46-193`): the repositories
/// the workspace agent reports for one chat.
@MainActor
@Observable
public final class GitWatcher {
    public private(set) var repositories: [String: WorkspaceAgentRepoChanges] = [:]
    /// Roots that had a diff at some point for this chat, so a reverted
    /// repo does not vanish from the switcher. Survives reconnects.
    public private(set) var everDirty: Set<String> = []
    public private(set) var isConnected = false
    public private(set) var hasReceivedChanges = false
    /// Each repo's counts and files, worked out off the main actor when its
    /// diff arrived. Keyed like `repositories`.
    private(set) var prepared: [String: PreparedDiff] = [:]
    /// The roots from before the agent went away. The next snapshot replaces
    /// them, even an empty one.
    private var previousRoots: [String]?
    /// Set while the agent or its socket is away and until the next snapshot
    /// (`staleRepoRoots`, coder/coder#33951).
    public var lastKnownRoots: [String]? {
        !hasReceivedChanges && !repositories.isEmpty ? Array(repositories.keys) : previousRoots
    }

    struct PreparedDiff: Sendable {
        var stats: DiffStats
        var files: [GitFileDiff]

        init(_ diff: String?) {
            stats = GitViews.countChanges(diff)
            files = parseGitDiff(diff)
        }
    }

    @ObservationIgnored private let service: GitWatchService
    @ObservationIgnored private let outbox = SocketOutbox()
    /// Runs after a frame with changes was applied.
    @ObservationIgnored var onChanges: (() -> Void)?

    public init(service: GitWatchService) {
        self.service = service
    }

    /// Sends `{"type":"refresh"}`. False when the socket is not open.
    @discardableResult
    public func refresh() -> Bool {
        guard let data = try? JSONEncoder().encode(WorkspaceAgentGitClientMessage(type: .refresh)) else { return false }
        return outbox.send(String(decoding: data, as: UTF8.self))
    }

    /// Watches while the task runs. The web connects only while the agent
    /// is `connected`, so the caller runs this under that condition.
    public func run() async {
        var isFirstChanges = true
        for await event in service.events(outbox) {
            switch event {
            case .open:
                isConnected = true
                isFirstChanges = true
            case .frame(let frame):
                guard let (message, ready) = await Self.decode(frame) else { continue }
                handle(message, prepared: ready, isFirstChanges: &isFirstChanges)
            case .disconnected, .unauthorized, .closed:
                isConnected = false
                hasReceivedChanges = false
            }
        }
        isConnected = false
        hasReceivedChanges = false
        if !repositories.isEmpty { previousRoots = Array(repositories.keys) }
        repositories = [:]
        prepared = [:]
    }

    /// A multi-megabyte diff takes seconds to decode, count and parse on a
    /// phone, so none of it runs on the main actor.
    @concurrent
    private static func decode(_ frame: SocketFrame) async -> (WorkspaceAgentGitServerMessage, [String: PreparedDiff])? {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("git.decode", span) }
        StreamPerfSpans.count("git.frameKB", frame.data.count / 1024)
        #endif
        guard let message = try? JSONDecoder().decode(WorkspaceAgentGitServerMessage.self, from: frame.data),
              message.type == .changes else { return nil }
        var prepared: [String: PreparedDiff] = [:]
        for repo in message.repositories ?? [] where repo.removed != true {
            prepared[repo.repoRoot] = PreparedDiff(repo.unifiedDiff)
        }
        return (message, prepared)
    }

    private func handle(
        _ message: WorkspaceAgentGitServerMessage,
        prepared ready: [String: PreparedDiff],
        isFirstChanges: inout Bool
    ) {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("git.apply", span) }
        #endif
        hasReceivedChanges = true
        if isFirstChanges {
            // The first message of a connection is the full state.
            isFirstChanges = false
            previousRoots = nil
            if !repositories.isEmpty {
                repositories = [:]
                prepared = [:]
            }
        }
        guard let changes = message.repositories else { return }
        var next = repositories
        var nextPrepared = prepared
        var dirty = everDirty
        for repo in changes {
            if repo.removed == true {
                next[repo.repoRoot] = nil
                nextPrepared[repo.repoRoot] = nil
                dirty.remove(repo.repoRoot)
            } else {
                let existing = next[repo.repoRoot]
                if existing == nil || existing?.unifiedDiff != repo.unifiedDiff {
                    nextPrepared[repo.repoRoot] = ready[repo.repoRoot] ?? PreparedDiff(repo.unifiedDiff)
                }
                if existing?.branch != repo.branch || existing?.remoteOrigin != repo.remoteOrigin
                    || existing?.unifiedDiff != repo.unifiedDiff {
                    next[repo.repoRoot] = repo
                }
                if !(repo.unifiedDiff ?? "").isEmpty { dirty.insert(repo.repoRoot) }
            }
        }
        if next != repositories {
            #if DEBUG
            StreamPerfSpans.count("git.repositoriesSet")
            #endif
            repositories = next
            prepared = nextPrepared
        }
        if dirty != everDirty { everDirty = dirty }
        onChanges?()
    }
}
