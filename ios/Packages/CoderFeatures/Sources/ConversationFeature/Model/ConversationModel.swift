import CoderAPI
import CoderAuth
import CoderModels
import CoderRealtime
import Foundation
import MarkdownKit
import Observation
import QueryCache

/// The network edges of the open conversation, as closures so tests and the
/// screen harness can script them.
public struct ConversationService: Sendable {
    public var getChat: @Sendable () async throws -> Chat
    public var fetchMessages: ChatMessagesFetch
    /// Nil reads no calls inside bash commands.
    public var fetchNestedCalls: ChatNestedCallsFetch?
    /// Nil shows the calls of a command only after it ended.
    public var watchNestedCalls: ChatNestedCallsWatch?
    /// Opens the chat stream. `snapshotVersion` is read before every attempt
    /// so a reconnect resumes from the last applied version.
    public var streamEvents: @Sendable (
        _ snapshotVersion: @escaping @Sendable () async -> Int64,
        _ trigger: ReconnectTrigger
    ) -> AsyncStream<RealtimeEvent>
    /// The attachments of messages before an ID (docs/04 section 9.3).
    public var fetchAttachments: @Sendable (_ beforeID: Int64) async throws -> ChatAttachmentsResponse
    public var buildLogs: WorkspaceBuildLogService
    /// Nil opens the stream without waiting for the AI Gateway's state.
    public var entitlements: (@Sendable () async throws -> Entitlements)?
    /// `permissions.viewAllLicenses`, asked once a chat is queued for
    /// capacity. Nil reads as false.
    public var canViewAllLicenses: (@Sendable () async throws -> Bool)?
    /// The deployment, for the queued-for-capacity callout's trial link
    /// and for telling the deployment's images from others.
    public var deploymentURL: URL?
    /// Fetches Markdown images; nil shows them as text.
    public var fetchImage: (@Sendable (MarkdownImageFetch) async throws -> Data)?
    /// One model config, for the model a spawn row names; nil names none.
    public var getChatModel: (@Sendable (_ organizationID: String, _ modelID: String) async throws -> ChatModel)?
    /// Any chat by ID, for a sub-agent's parent (`chatById`); nil shows no
    /// parent link.
    public var getChatByID: (@Sendable (_ chatID: String) async throws -> Chat)?

    public init(
        getChat: @escaping @Sendable () async throws -> Chat,
        fetchMessages: @escaping ChatMessagesFetch,
        streamEvents: @escaping @Sendable (
            _ snapshotVersion: @escaping @Sendable () async -> Int64,
            _ trigger: ReconnectTrigger
        ) -> AsyncStream<RealtimeEvent>,
        fetchAttachments: @escaping @Sendable (Int64) async throws -> ChatAttachmentsResponse = { _ in
            ChatAttachmentsResponse(attachments: [])
        },
        buildLogs: WorkspaceBuildLogService = .unavailable,
        entitlements: (@Sendable () async throws -> Entitlements)? = nil,
        canViewAllLicenses: (@Sendable () async throws -> Bool)? = nil,
        deploymentURL: URL? = nil,
        fetchImage: (@Sendable (MarkdownImageFetch) async throws -> Data)? = nil,
        getChatModel: (@Sendable (String, String) async throws -> ChatModel)? = nil,
        getChatByID: (@Sendable (String) async throws -> Chat)? = nil,
        fetchNestedCalls: ChatNestedCallsFetch? = nil,
        watchNestedCalls: ChatNestedCallsWatch? = nil
    ) {
        self.watchNestedCalls = watchNestedCalls
        self.fetchNestedCalls = fetchNestedCalls
        self.getChatByID = getChatByID
        self.fetchImage = fetchImage
        self.getChatModel = getChatModel
        self.buildLogs = buildLogs
        self.entitlements = entitlements
        self.canViewAllLicenses = canViewAllLicenses
        self.deploymentURL = deploymentURL
        self.getChat = getChat
        self.fetchMessages = fetchMessages
        self.streamEvents = streamEvents
        self.fetchAttachments = fetchAttachments
    }

    /// A restored database can hold an older chat version than the app.
    /// The server then answers the stream handshake with 400.
    public static func rejectsResume(_ closed: SocketClosed) -> Bool {
        closed.httpStatus == 400
    }

    /// A server without the watch says so with one of these. The others can pass.
    public static func rejectsWatch(_ closed: SocketClosed) -> Bool {
        closed.httpStatus.map { (400..<500).contains($0) && ![401, 408, 429].contains($0) } ?? false
    }

    public static func live(client: APIClient, chatID: String) -> ConversationService {
        ConversationService(
            getChat: { try await client.send(API.getChat(chatID: chatID)) },
            fetchMessages: { beforeID, afterID, limit in
                try await client.send(API.getChatMessages(chatID: chatID, beforeID: beforeID, afterID: afterID, limit: limit))
            },
            streamEvents: { snapshotVersion, trigger in
                ReconnectingSocket(
                    client: client,
                    makeRequest: { API.streamChat(chatID: chatID, snapshotVersion: await snapshotVersion()) },
                    trigger: trigger,
                    stopsOn: ConversationService.rejectsResume
                ).events()
            },
            fetchAttachments: { try await client.send(API.getChatAttachments(chatID: chatID, beforeID: $0)) },
            buildLogs: .live(client: client),
            entitlements: { try await client.getEntitlements() },
            canViewAllLicenses: {
                let response = try await client.send(API.checkAuthorization(.viewAllLicenses))
                return response[AuthorizationRequest.viewAllLicensesKey] ?? false
            },
            deploymentURL: client.baseURL,
            fetchImage: { [fetcher = ImageFetcher.live(client: client)] request in
                switch request {
                case .deployment(let url): try await fetcher.fetchSameOrigin(url)
                case .external(let url): try await fetcher.fetchExternal(url)
                }
            },
            getChatModel: { try await client.send(API.getChatModel(organizationID: $0, modelID: $1)) },
            getChatByID: { try await client.send(API.getChat(chatID: $0)) },
            fetchNestedCalls: { messageID in
                try await allNestedCalls { try await client.send(API.getChatNestedCalls(chatID: chatID, messageID: messageID, page: $0)) }
            },
            watchNestedCalls: { cursor in
                ReconnectingSocket(
                    client: client,
                    makeRequest: { API.watchChatNestedCalls(chatID: chatID, after: await cursor()) },
                    stopsOn: ConversationService.rejectsWatch
                ).events()
            }
        )
    }
}

/// Keeps each chat's store while it is in use and for a while after, so
/// reopening a chat shows it as it was left and the stream resumes from the
/// store's snapshot version (`useChatStore.ts:76-91`). The web keeps the
/// store for the query cache's garbage-collection time, five minutes.
@MainActor
public final class ChatStoreRegistry {
    private struct Entry {
        var store: ChatStore
        var users = 0
        var releasedAt: Date?
    }

    private var entries: [String: Entry] = [:]
    private var running: [ObjectIdentifier: ConversationModel] = [:]
    private var isInFront = true
    private var saving: [String: Task<Void, Never>] = [:]
    private var savingNumbers: [String: Int] = [:]
    private var refused: Set<String> = []
    private let retention: TimeInterval
    private let now: () -> Date

    public init(retention: TimeInterval = 5 * 60, now: @escaping () -> Date = Date.init) {
        self.retention = retention
        self.now = now
    }

    func started(_ model: ConversationModel) {
        running[ObjectIdentifier(model)] = model
        model.setInFront(isInFront)
    }

    public func setInFront(_ value: Bool) {
        isInFront = value
        for model in running.values { model.setInFront(value) }
    }

    func ended(_ model: ConversationModel) {
        running.removeValue(forKey: ObjectIdentifier(model))
    }

    func isRefused(_ chatID: String) -> Bool {
        refused.contains(chatID)
    }

    func setRefused(_ chatID: String, _ value: Bool) {
        if value {
            refused.insert(chatID)
        } else {
            refused.remove(chatID)
        }
    }

    /// Writes and deletions of one chat's copy run in order, also across visits.
    @discardableResult
    func enqueue(_ chatID: String, _ work: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        let previous = saving[chatID]
        let number = (savingNumbers[chatID] ?? 0) + 1
        savingNumbers[chatID] = number
        let task = Task { @MainActor in
            await previous?.value
            await work()
            if savingNumbers[chatID] == number {
                saving.removeValue(forKey: chatID)
                savingNumbers.removeValue(forKey: chatID)
            }
        }
        saving[chatID] = task
        return task
    }

    /// Writes every open chat, and returns all writes and deletions that have not ended,
    /// also of chats that were just left.
    public func saveCopies() -> [Task<Void, Never>] {
        for model in running.values { _ = model.saveCopy() }
        return Array(saving.values)
    }

    func acquire(_ chatID: String) -> ChatStore? {
        prune()
        guard var entry = entries[chatID] else { return nil }
        entry.users += 1
        entry.releasedAt = nil
        entries[chatID] = entry
        return entry.store
    }

    func insert(_ store: ChatStore) {
        prune()
        entries[store.chatID] = Entry(store: store, users: 1)
    }

    /// Releases `store` only: a stale holder must not drop the count of a
    /// store that replaced its own.
    func release(_ store: ChatStore) {
        guard var entry = entries[store.chatID], entry.store === store else { return }
        entry.users = max(0, entry.users - 1)
        if entry.users == 0 { entry.releasedAt = now() }
        entries[store.chatID] = entry
    }

    private func prune() {
        let cutoff = now().addingTimeInterval(-retention)
        entries = entries.filter { _, entry in
            guard let releasedAt = entry.releasedAt else { return true }
            return releasedAt > cutoff
        }
    }
}

/// The open conversation page (docs/07 section 1): the chat record query,
/// the message store, the stream and older history.
@MainActor
@Observable
public final class ConversationModel {
    public enum LoadState {
        case loading
        case loaded
        case failed(any Error)
    }

    public enum PageState: Equatable {
        case loading
        case loaded
        /// "Chat not found" (`AgentChatPageView.tsx:1054-1068`).
        case notFound
        /// "Failed to load chat" (`AgentChatPageErrorView.tsx:25-42`); a nil
        /// message reads "The chat could not be loaded."
        case failed(message: String?, detail: String?)
    }

    public let chatID: String
    @ObservationIgnored private let service: ConversationService
    @ObservationIgnored private let cache: QueryCache
    @ObservationIgnored private let registry: ChatStoreRegistry
    @ObservationIgnored private let copies: @MainActor () -> SavedCopies?
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let connectionCheckLimit: Duration
    /// The chat's copy was written. The app adds the chat to the saved list.
    @ObservationIgnored public var onCopySaved: (@Sendable (Chat) async -> Void)?
    /// The chat stream opened (true) or closed (false). The server marks the
    /// chat read at both (`exp_chats.go:4076-4081`).
    @ObservationIgnored public var onStreamConnection: (@MainActor (Bool) -> Void)?
    /// The stream is about to connect: the server may accept it, and mark
    /// the chat read, before the app sees it open. While only a copy shows,
    /// the visit starts when the socket opens: the user has not seen the
    /// messages that a read mark would cover.
    @ObservationIgnored public var onStreamStart: (@MainActor () -> Void)?
    /// New messages the open stream delivered, without its catch-up.
    @ObservationIgnored public var onLiveMessages: (@MainActor ([ChatMessage]) -> Void)?
    /// Set by the app: the server cannot be reached (DECISIONS.md P82).
    @ObservationIgnored public var isServerUnreachable: @MainActor () -> Bool = { false }
    /// The persisted messages' spawn model IDs, rescanned only when the
    /// messages change, which unchanged storage answers at once; a 2,000 message scan takes
    /// about 1.5 ms in a debug build and the waiter rechecks on every chunk.
    @ObservationIgnored private var persistedSpawnModelIDs: (messages: [ChatMessage], ids: Set<String>)?
    private var nestedCalls: [ChatNestedCall] { store?.nestedCalls ?? [] }
    private var readNestedInputCalls: Set<NestedInputCall> { store?.readNestedInputCalls ?? [] }
    private var hasNestedCalls = true

    /// The cards of the tools that `bash` commands ran.
    @ObservationIgnored private(set) lazy var innerCalls: InnerCallReader? = service.fetchNestedCalls.map { fetch in
        InnerCallReader(entries: { [weak self] in self?.transcript?.parsedMessages ?? [] }, fetch: fetch)
    }

    /// The workspace tool cards' build logs.
    @ObservationIgnored public private(set) lazy var buildLogs = WorkspaceBuildLogStore(service: service.buildLogs) { [weak self] in
        self?.chat
    }
    public private(set) var store: ChatStore?
    public private(set) var loadState: LoadState = .loading
    /// The saved copy was looked for. Until then the page cannot say that there is none.
    public private(set) var hasLookedForCopy = false
    public private(set) var isFetchingOlderMessages = false
    public private(set) var hasFetchOlderError = false
    /// The visit's Markdown images and the reader's consent to load them
    /// (DECISIONS.md P3).
    @ObservationIgnored public private(set) lazy var markdownImages: MarkdownImageStore? = service.fetchImage.map {
        MarkdownImageStore(deployment: service.deploymentURL, fetch: $0)
    }
    /// The chat's workspace, which the app sets once it loads.
    @ObservationIgnored public let portForward = MarkdownPortForward()
    /// Nil until a queued chat has asked; a failed check reads as false.
    public private(set) var canViewAllLicenses: Bool?

    @ObservationIgnored private var olderFetch: Task<Void, Never>?
    @ObservationIgnored private var controller: ChatStreamController?
    @ObservationIgnored private var streamTrigger: ReconnectTrigger?
    /// The app came back and asked whether the open connection still answers. Until then nothing counts as caught up.
    @ObservationIgnored private var connectionCheck: Task<Void, Never>? { didSet { oldValue?.cancel() } }
    @ObservationIgnored private var framesHeard = 0
    @ObservationIgnored private var holdsStore = false
    /// The shown messages are the newest: a page was just loaded, or the open connection has sent all that was missed. Its first status comes after that.
    private(set) var hasCaughtUp = false
    /// The server has confirmed the shown messages during this visit. Before that
    /// a write would only make an old copy look new.
    @ObservationIgnored private var isConfirmed = false
    @ObservationIgnored private var isConnected = false {
        didSet {
            if oldValue && !isConnected { confirmedAt = leftFrontAt ?? clock() }
            if !isConnected {
                hasCaughtUp = false
                connectionCheck = nil
            }
        }
    }
    private var confirmedAt: Date?
    /// When the app left the front, until the server is heard after the return. A connection that is lost while the app sleeps is noticed only later.
    @ObservationIgnored private var leftFrontAt: Date?
    @ObservationIgnored private var returns = 0
    @ObservationIgnored private var isInFront = true
    @ObservationIgnored private var lastStatus: ChatStatus?
    @ObservationIgnored private var hasSaved = false
    /// False while another page covers the chat.
    public var isOnScreen = true
    /// The stream stopped after updates that do not decode (`streamFailure`).
    public private(set) var isStreamStopped = false
    /// Page state for collapsed steps (`ConversationTimeline.tsx:433-441`).
    private var expandedBlocks: [String: Bool] = [:]
    private var keptBlockKeys: Set<String> = []
    /// Reconciled on every derivation, as the web does on every render.
    @ObservationIgnored private var liveBlockKeys = LiveBlockKeys()
    #if DEBUG
    /// The design harness opens every working block.
    public var harnessExpandsBlocks = false
    #endif

    public init(
        chatID: String, service: ConversationService, cache: QueryCache, registry: ChatStoreRegistry,
        copies: @escaping @MainActor () -> SavedCopies? = { nil },
        clock: @escaping @MainActor () -> Date = Date.init,
        connectionCheckLimit: Duration = .seconds(3)
    ) {
        self.chatID = chatID
        self.service = service
        self.cache = cache
        self.registry = registry
        self.copies = copies
        self.clock = clock
        self.connectionCheckLimit = connectionCheckLimit
    }

    private var chatKey: QueryKey { .chatEntity(chatID: chatID) }
    private var copyName: String { "chat:\(chatID)" }

    /// Also the requests whose error the page swallows tell whether the server refuses the chat.
    private var fetchMessages: ChatMessagesFetch {
        let fetch = service.fetchMessages
        return { [weak self] beforeID, afterID, limit in
            do { return try await fetch(beforeID, afterID, limit) }
            catch {
                await self?.accessChecked(error)
                throw error
            }
        }
    }

    func setInFront(_ value: Bool) {
        innerCalls?.isInFront = value
        if !value && isInFront { leftFrontAt = clock() }
        if value && !isInFront {
            returns += 1
            if streamTrigger != nil && !isStreamStopped { hasCaughtUp = false }
        }
        if value && !isInFront && isConnected, let trigger = streamTrigger {
            connectionCheck = Task { [weak self] in await self?.checkConnection(trigger) }
        }
        if !value { connectionCheck = nil }
        isInFront = value
    }

    private func checkConnection(_ trigger: ReconnectTrigger) async {
        let alive = await trigger.isAlive(within: connectionCheckLimit)
        guard !Task.isCancelled else { return }
        if alive {
            // The answer can overtake messages that already wait on the phone; a chat that streams is never quiet, and after 3 seconds everything from before the answer is through.
            for _ in 0..<30 {
                let heard = framesHeard
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                if framesHeard == heard { break }
            }
            connectionCheck = nil
            hasCaughtUp = true
            heardServer()
        } else {
            trigger.reconnect()
        }
    }

    private func heardServer() {
        if leftFrontAt != nil { leftFrontAt = isInFront ? nil : clock() }
    }

    /// Writes the chat as it is now. The task is not part of the visit, whose end would cancel it.
    @discardableResult
    public func saveCopy() -> Task<Void, Never>? {
        guard let copies = copies(), let store, let chat, isConfirmed, !registry.isRefused(chatID),
              !store.isFromAnotherBuild else { return nil }
        let state = store.state
        let nestedCalls = store.nestedCalls
        var copiedChat = chat
        copiedChat.status = store.chatStatus ?? lastStatus ?? copiedChat.status
        let snapshot = copiedChat
        let at = isConnected ? leftFrontAt : confirmedAt
        hasSaved = true
        let name = copyName
        let copySaved = onCopySaved
        return registry.enqueue(chatID) {
            let data = await Task.detached {
                ChatCopy(state: state, chat: snapshot, nestedCalls: nestedCalls)?.encoded()
            }.value
            if let data {
                if await copies.write(name, data, confirmedAt: at) {
                    await copySaved?(snapshot)
                }
            } else {
                await copies.delete(name)
            }
        }
    }

    public var chat: Chat? { cache.data(chatKey, as: Chat.self) }
    public var chatQueryState: QueryState { cache.state(chatKey) }

    public var isOffline: Bool { isServerUnreachable() }

    /// The server has not confirmed what is on screen, so nothing in it may look live.
    public var isStale: Bool { isOffline || store?.savedAt != nil }

    /// When the server last confirmed the chat, for the line at the top.
    /// It is `store?.savedAt`, else `confirmedAt`.
    public var shownConfirmedAt: Date? { store?.savedAt ?? confirmedAt }

    public var wasWorking: Bool {
        let status = store?.chatStatus ?? chat?.status
        return isStale && (status == .running || status == .interrupting)
    }

    /// The header's status, the same as the chat's row shows. An idle chat shows none.
    var headerStatus: ChatStatus? {
        guard !wasWorking, var chat else { return nil }
        if let status = transcript?.chatStatus { chat.status = status }
        switch chat.shownStatus {
        case .waiting, .unknown: return nil
        case let status: return status
        }
    }

    /// `getParentChatID`: a chat never parents itself.
    var parentChatID: String? {
        guard let id = chat?.parentChatID, !id.isEmpty, id != chatID else { return nil }
        return id
    }

    /// The sub-agent's parent once it has loaded (`ChatTopBar.tsx:126-131`).
    /// Nil while it loads and after it fails, which hides the link.
    public var parentChat: Chat? {
        parentChatID.flatMap { cache.data(.chatEntity(chatID: $0), as: Chat.self) }
    }

    /// The attachments of the messages before `beforeID` (docs/04 section 9.3).
    func fetchAttachments(beforeID: Int64) async throws -> ChatAttachmentsResponse {
        try await service.fetchAttachments(beforeID)
    }

    /// A new chat's prompt, shown as its first row while the newest page
    /// loads. The web shows only the skeleton (DECISIONS P10).
    private var optimisticFirstMessage: ChatStoreState?

    /// Shows `content` as a pending user row until the newest page loads,
    /// or goes when the page fails.
    public func showOptimisticFirstMessage(_ content: [ChatMessagePart], modelConfigID: String?) {
        guard store == nil, !content.isEmpty else { return }
        var state = ChatStoreState()
        _ = state.beginPendingAction(.send(chatID: chatID, content: content, modelConfigID: modelConfigID, busyBehavior: .steer))
        optimisticFirstMessage = state
    }

    /// The transcript to draw: the loaded one, or the optimistic first row
    /// while the page loads.
    public var shownTranscript: ConversationTranscript? {
        switch pageState {
        case .loaded: transcript
        case .loading: optimisticFirstMessage.map { transcript(state: $0, view: $0.view) }
        case .notFound, .failed: nil
        }
    }

    /// The derived transcript, or nil until the newest page has loaded.
    /// Derived once per change of its inputs: the screen's body reads it
    /// more than once per pass, and runs again on every resize frame.
    public var transcript: ConversationTranscript? {
        guard let store else { return nil }
        // Read on a hit too, so the caller keeps observing them.
        let state = store.state
        let view = store.view
        let inputs = TranscriptInputs(
            revision: store.revision,
            isStale: isStale,
            cachedErrorReason: store.cachedErrorReason,
            chat: chat,
            displayPreferences: displayPreferences,
            spawnModels: spawnModels,
            nestedCalls: nestedCalls,
            keptBlockKeys: keptBlockKeys,
            expandedBlocks: expandedBlocks,
            expandsByDefault: expandsBlocksByDefault
        )
        if let derivedTranscript, derivedTranscript.store === store, derivedTranscript.inputs == inputs {
            return derivedTranscript.transcript
        }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        #endif
        let transcript = transcript(state: state, view: view, cachedErrorReason: inputs.cachedErrorReason)
        #if DEBUG
        StreamPerfSpans.end("transcript.derive", span)
        #endif
        derivedTranscript = (store, inputs, transcript)
        transcriptDerivations += 1
        return transcript
    }

    private var nextNestedMessageID: Int64? {
        guard service.fetchNestedCalls != nil, hasNestedCalls, let transcript else { return nil }
        return transcript.nestedInputCalls.first { !readNestedInputCalls.contains($0) }?.messageID
    }

    /// Whether the last turn can still turn out to ask for a secret.
    var isReadingLastTurn: Bool {
        guard let transcript else { return true }
        guard hasCaughtUp else { return true }
        guard service.fetchNestedCalls != nil, hasNestedCalls else { return false }
        let lastUserID = transcript.parsedMessages.last(where: { $0.message.role == .user })?.message.id ?? 0
        return transcript.nestedInputCalls.contains {
            !readNestedInputCalls.contains($0) && $0.messageID > lastUserID
        }
    }

    /// Everything `transcript(state:view:cachedErrorReason:)` reads besides
    /// the store, whose batches `revision` counts.
    private struct TranscriptInputs: Equatable {
        var revision: Int
        var isStale: Bool
        var cachedErrorReason: ChatDetailError?
        var chat: Chat?
        var displayPreferences: UserPreferenceSettings?
        var spawnModels: [String: ChatModel]
        var nestedCalls: [ChatNestedCall]
        var keptBlockKeys: Set<String>
        var expandedBlocks: [String: Bool]
        var expandsByDefault: Bool
    }

    /// Holds the store itself: the identifier of a freed store could match
    /// a new one.
    @ObservationIgnored private var derivedTranscript: (
        store: ChatStore, inputs: TranscriptInputs, transcript: ConversationTranscript
    )?
    @ObservationIgnored private(set) var transcriptDerivations = 0
    @ObservationIgnored private var durableTranscriptParse: (key: DurableTranscriptParse.Key, parse: DurableTranscriptParse)?
    @ObservationIgnored private(set) var durableParseBuilds = 0

    /// Parsing every durable message takes most of a derivation, and a
    /// streaming flush changes none of them.
    private func durableParse(state: ChatStoreState, view: ChatView, chat: Chat?) -> DurableTranscriptParse {
        let key = DurableTranscriptParse.Key(state: state, view: view, chat: chat, nestedCalls: nestedCalls)
        if let durableTranscriptParse, durableTranscriptParse.key == key { return durableTranscriptParse.parse }
        let parse = DurableTranscriptParse(key)
        durableTranscriptParse = (key, parse)
        durableParseBuilds += 1
        return parse
    }

    private var expandsBlocksByDefault: Bool {
        #if DEBUG
        harnessExpandsBlocks
        #else
        false
        #endif
    }

    /// The transcript's `streamTools` without deriving the transcript.
    var streamTools: [MergedTool] {
        guard let view = store?.view else { return [] }
        return buildStreamTools(view.streamState.flatMap { excludeDurableCallResults($0, messages: view.messagesByID.values) })
    }

    private func transcript(state: ChatStoreState, view: ChatView, cachedErrorReason: ChatDetailError? = nil) -> ConversationTranscript {
        var state = state
        var view = view
        var chat = chat
        if isStale {
            view.streamState = view.streamState?.settled
            if state.chatStatus == .running || state.chatStatus == .interrupting {
                state.chatStatus = .waiting
            }
            state.reconnectState = nil
            state.retryState = nil
            if chat?.status == .running || chat?.status == .interrupting {
                chat?.status = .waiting
            }
        }
        var transcript = ConversationTranscript(
            state: state,
            view: view,
            chat: chat,
            cachedErrorReason: cachedErrorReason,
            keptBlockKeys: keptBlockKeys,
            durable: durableParse(state: state, view: view, chat: chat),
            isStale: isStale
        )
        transcript.displayPreferences = displayPreferences
        transcript.spawnModels = spawnModels
        liveBlockKeys = liveBlockKeys.settled(with: transcript.layout.blocks, streamStartedAt: transcript.liveStream?.startedAt)
        #if DEBUG
        transcript.resolveItems(
            liveBlockKeys: liveBlockKeys, expandedBlocks: expandedBlocks, expandsByDefault: harnessExpandsBlocks
        )
        #else
        transcript.resolveItems(liveBlockKeys: liveBlockKeys, expandedBlocks: expandedBlocks)
        #endif
        return transcript
    }

    /// The composer observes the preferences query while the page is open,
    /// so a change in Settings reaches an open chat.
    public var displayPreferences: UserPreferenceSettings? {
        cache.data(.preferenceSettings, as: UserPreferenceSettings.self)
    }

    /// The model queries the spawn rows need, keyed by the chat's
    /// organization (`SubagentTool.tsx:170-175`, `AgentChatPageView.tsx:241`).
    /// An empty organization fetches nothing.
    private var spawnModelKeys: Set<QueryKey> {
        guard let store, let organizationID = chat?.organizationID, !organizationID.isEmpty else { return [] }
        let messages = store.messages
        let persisted: Set<String>
        if let cached = persistedSpawnModelIDs, cached.messages == messages {
            persisted = cached.ids
        } else {
            persisted = spawnModelIDs(messages: messages, streamToolCalls: [])
            persistedSpawnModelIDs = (messages, persisted)
        }
        let live = spawnModelIDs(messages: [], streamToolCalls: store.view.streamState.map { Array($0.toolCalls.values) } ?? [])
        return Set(persisted.union(live).map { QueryKey.chatModel(organizationID: organizationID, modelID: $0) })
    }

    private var spawnModels: [String: ChatModel] {
        var models: [String: ChatModel] = [:]
        for key in spawnModelKeys {
            guard case .chatModel(_, let modelID) = key, let model = cache.data(key, as: ChatModel.self) else { continue }
            models[modelID] = model
        }
        return models
    }

    /// Observes each spawn model query once while the page runs, so a cell
    /// reconfiguring or scrolling back never refetches. The web's query does
    /// not retry and is stale at once (`App.tsx:16-23`), so it refetches
    /// when its row mounts again; here a failure stays a row without a model
    /// until the chat opens again.
    private func observeSpawnModels() async {
        guard let fetch = service.getChatModel else { return }
        var observed = Set<QueryKey>()
        defer { for key in observed { cache.release(key) } }
        while !Task.isCancelled {
            for key in spawnModelKeys.subtracting(observed) {
                guard case .chatModel(let organizationID, let modelID) = key else { continue }
                cache.observe(QueryDefinition(key: key) { try await fetch(organizationID, modelID) })
                observed.insert(key)
            }
            let seen = observed
            await waitUntil { !self.spawnModelKeys.isSubset(of: seen) }
        }
    }

    private func observeNestedCalls() async {
        guard let fetch = service.fetchNestedCalls else { return }
        var delay = 1.0
        while !Task.isCancelled {
            if let store, let messageID = nextNestedMessageID {
                let asked = (transcript?.nestedInputCalls ?? []).filter { $0.messageID == messageID }
                do {
                    guard let calls = try await fetchNestedCalls(messageID, fetch) else {
                        hasNestedCalls = false
                        return
                    }
                    store.nestedCalls.removeAll { $0.key.assistantMessageID == messageID }
                    store.nestedCalls.append(contentsOf: calls)
                    store.readNestedInputCalls.formUnion(asked)
                    delay = 1
                } catch {
                    // The read of a new call does not wait.
                    for _ in 0..<Int(delay) where nextNestedMessageID == messageID { try? await Task.sleep(for: .seconds(1)) }
                    delay = nextNestedMessageID == messageID ? min(delay * 2, 30) : 1
                }
            } else {
                await waitUntil { self.nextNestedMessageID != nil }
            }
        }
    }

    private func observeInnerCalls() async {
        guard let watch = service.watchNestedCalls else { return }
        await innerCalls?.observe(watch)
    }

    private func observeParentChat() async {
        guard let fetch = service.getChatByID else { return }
        var observed: String?
        defer { if let observed { cache.release(.chatEntity(chatID: observed)) } }
        while !Task.isCancelled {
            let parentID = parentChatID
            if parentID != observed {
                if let observed { cache.release(.chatEntity(chatID: observed)) }
                if let parentID { cache.observe(QueryDefinition(key: .chatEntity(chatID: parentID)) { try await fetch(parentID) }) }
                observed = parentID
            }
            await waitUntil { self.parentChatID != parentID }
        }
    }

    /// Records the reader's toggle under every key the block may carry
    /// later, and keeps the block even if it loses its steps.
    func setBlockExpanded(_ block: TranscriptBlock, _ isExpanded: Bool) {
        if !keptBlockKeys.contains(block.block.liveKey) { keptBlockKeys.insert(block.block.liveKey) }
        for key in block.expansionKeys { expandedBlocks[key] = isExpanded }
    }

    /// Runs the page for as long as the calling task lives: the chat record
    /// query and its poll, the newest page, then the stream.
    public func run() async {
        hasCaughtUp = false
        innerCalls?.nextVisit()
        registry.started(self)
        let getChat = service.getChat
        cache.observe(QueryDefinition(key: chatKey) { [weak self] in
            do {
                let chat = try await getChat()
                await self?.accessChecked(nil)
                return chat
            } catch {
                await self?.accessChecked(error)
                throw error
            }
        })
        defer { cache.release(chatKey) }
        let entitlements = service.entitlements
        if let entitlements { cache.observe(QueryDefinition(key: .entitlements, fetch: entitlements)) }
        defer { if entitlements != nil { cache.release(.entitlements) } }
        async let poll: Void = pollChatRecord()
        async let licensePermission: Void = checkLicensePermissionOnceQueued()
        async let spawnModelQueries: Void = observeSpawnModels()
        async let nestedCallQueries: Void = observeNestedCalls()
        async let innerCallWatch: Void = observeInnerCalls()
        async let parentChatQuery: Void = observeParentChat()
        await loadNewestPage()
        // After a failed load the stream opens once Try again loads the page.
        await waitUntil { self.store != nil }
        if let store {
            if entitlements == nil {
                await streamWhileOnScreen(into: store)
            } else {
                await streamWhileAIGatewayEnabled(into: store)
            }
        }
        saveCopy()
        _ = await poll
        _ = await licensePermission
        _ = await spawnModelQueries
        _ = await nestedCallQueries
        _ = await innerCallWatch
        _ = await parentChatQuery
        if holdsStore, let store {
            registry.release(store)
            holdsStore = false
        }
        registry.ended(self)
    }

    private var chatLoadFailed: Bool {
        let chatState = chatQueryState
        return chatState.status == .error
            && (chat == nil || (chatState.error as? APIError)?.status == 403)
    }

    /// What the page shows, in the web's order (`AgentChatPage.tsx:813-851`).
    public var pageState: PageState {
        let chatState = chatQueryState
        let chat = chat
        if chat == nil && chatState.status == .pending { return .loading }
        if case .loading = loadState { return .loading }
        // The web reads a 404 only from the first load and keeps a page whose
        // record later 404s; here a record gone while open is not found too.
        if chatState.status == .error, (chatState.error as? APIError)?.status == 404 { return .notFound }
        var messagesError: (any Error)?
        if case .failed(let error) = loadState { messagesError = error }
        if chatLoadFailed || messagesError != nil {
            let error = (chatLoadFailed ? chatState.error : messagesError) as? APIError
            return .failed(message: error?.message.flatMap { $0.isEmpty ? nil : $0 }, detail: error?.detail)
        }
        return chat == nil ? .notFound : .loaded
    }

    /// "Try again" refetches the chat record only if its first load failed,
    /// and the newest page only if it failed (`AgentChatPage.tsx:839-847`).
    public func retry() async {
        async let record: Void = retryChatRecord()
        await retryLoad()
        await record
    }

    private func retryChatRecord() async {
        guard chatLoadFailed else { return }
        await cache.refetch(chatKey)
    }

    /// A refetch would replace a loaded store, so only a failed load retries
    /// (`useChatStore.ts:480-485`).
    func retryLoad() async {
        guard case .failed = loadState else { return }
        await loadNewestPage()
    }

    private func adopt(_ store: ChatStore) {
        if self.store == nil { holdsStore = true }
        self.store = store
        loadState = .loaded
        optimisticFirstMessage = nil
    }

    private func loadNewestPage() async {
        if let existing = store ?? registry.acquire(chatID) {
            adopt(existing)
            return
        }
        loadState = .loading
        let foundCopy = await openCopy()
        hasLookedForCopy = true
        if foundCopy { return }
        do {
            // A page that was asked for before the app slept can be old.
            let returnsBeforeFetch = returns
            let page = try await fetchMessagesPage(beforeID: nil, fetch: fetchMessages)
            // Another visit of the chat may have loaded it during the fetch.
            if let existing = registry.acquire(chatID) {
                adopt(existing)
                return
            }
            let next = ChatStore(chatID: chatID)
            next.batch { $0.seed(page) }
            isConfirmed = true
            hasCaughtUp = returns == returnsBeforeFetch
            connectionCheck = nil
            heardServer()
            confirmedAt = clock()
            registry.insert(next)
            adopt(next)
        } catch {
            loadState = .failed(error)
        }
        optimisticFirstMessage = nil
    }

    private func openCopy() async -> Bool {
        guard let copies = copies() else { return false }
        await copies.opened()
        guard let saved = await copies.read(copyName) else { return false }
        guard let copy = await Task.detached(operation: { ChatCopy.decode(saved.data) }).value else {
            await copies.delete(copyName)
            return false
        }
        if let existing = registry.acquire(chatID) {
            adopt(existing)
            return true
        }
        if chatQueryState.status == .error,
           let status = (chatQueryState.error as? APIError)?.status,
           status == 403 || status == 404 {
            return false
        }
        let next = ChatStore(chatID: chatID)
        next.batch { $0.seed(copy.page) }
        next.savedAt = saved.confirmedAt
        next.isFromAnotherBuild = saved.build != copies.build
        next.nestedCalls = copy.nestedCalls
        // Only completed calls are saved, which do not change. Another build can have dropped fields of them.
        if !next.isFromAnotherBuild {
            next.readNestedInputCalls = Set(copy.nestedCalls.map {
                NestedInputCall(messageID: $0.key.assistantMessageID, toolID: $0.key.providerCallID)
            })
        }
        registry.insert(next)
        let recordFailed = chatQueryState.status == .error
        if chat == nil {
            cache.setData(chatKey, as: Chat.self) { _ in copy.chat }
        }
        adopt(next)
        if recordFailed { Task { await cache.refetch(chatKey) } }
        return true
    }

    /// `aiGatewayDisabled` keeps the stream closed (`useChatStore.ts:150-153`).
    public var isAIGatewayDisabled: Bool {
        cache.data(.entitlements, as: Entitlements.self)?.isAIGatewayDisabled ?? false
    }

    /// The web reads the flag from the page's metadata, which is known before
    /// the stream would open. Here it comes from the entitlements, so the
    /// stream waits for them to settle, closes when they report the gateway
    /// disabled and opens again once they report it enabled.
    private func streamWhileAIGatewayEnabled(into store: ChatStore) async {
        let cache = cache
        await waitUntil { cache.areEntitlementsSettled }
        while !Task.isCancelled {
            if isAIGatewayDisabled {
                store.batch { $0.resetTransientState() }
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await waitUntil { !self.isAIGatewayDisabled } }
                    group.addTask { await self.recheckEntitlementsPeriodically() }
                    await group.next()
                    group.cancelAll()
                }
                continue
            }
            let closedForGateway = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    await self.streamWhileOnScreen(into: store)
                    return false
                }
                group.addTask {
                    await waitUntil { self.isAIGatewayDisabled }
                    return true
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if !closedForGateway { return }
        }
    }

    /// Nothing rereads the entitlements on a schedule, so a chat held back
    /// by the gateway checks again every 30 s.
    private func recheckEntitlementsPeriodically() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            await cache.refetch(.entitlements)
        }
    }

    /// The app returned to the foreground: a chat held back by the gateway
    /// rereads the entitlements at once.
    public func recheckAIGatewayOnForeground() async {
        guard service.entitlements != nil, isAIGatewayDisabled else { return }
        await cache.refetch(.entitlements)
    }

    /// The open and the close of a stream mark the chat read on the server, so a chat under another page has none.
    private func streamWhileOnScreen(into store: ChatStore) async {
        while !Task.isCancelled {
            await waitUntil { self.isOnScreen }
            guard !Task.isCancelled else { return }
            let left = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    await self.stream(into: store)
                    return false
                }
                group.addTask {
                    await waitUntil { !self.isOnScreen }
                    return true
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            if !left { return }
        }
    }

    private func stream(into store: ChatStore) async {
        // A flush on the display frame lands in the same render as the
        // reveal's tick, so a fast stream relays the live row once per frame
        // instead of once per WebSocket message.
        let controller = ChatStreamController(store: store, effects: self) { flush in
            SmoothTextDisplayLink.shared.requestFlush(flush)
        }
        self.controller = controller
        let trigger = ReconnectTrigger()
        streamTrigger = trigger
        controller.requestReconnect = { trigger.reconnect() }
        controller.requestStop = { [weak self] in self?.isStreamStopped = true }
        var reloadAttempted = false
        repeat {
            // While only a copy shows, the visit starts when the socket opens:
            // the user has not seen the messages that a read mark would cover.
            if store.savedAt == nil { onStreamStart?() }
            let end = await consume(service.streamEvents({ @MainActor [store] in
                Int64(store.state.syncedSnapshotVersion)
            }, trigger), into: controller)
            if Task.isCancelled { break }
            if end.opened {
                reloadAttempted = false
            }
            if end.isRejected {
                // Only once until a socket opens: a page just loaded that is rejected too would be again.
                if !reloadAttempted {
                    onStreamConnection?(false)
                    do {
                        let returnsBeforeFetch = returns
                        let page = try await fetchMessagesPage(beforeID: nil, fetch: fetchMessages)
                        if Task.isCancelled { break }
                        store.batch { $0.replaceHistory(with: page) }
                        isConfirmed = true
                        hasCaughtUp = returns == returnsBeforeFetch
                        connectionCheck = nil
                        heardServer()
                        confirmedAt = clock()
                        store.isFromAnotherBuild = false
                        store.savedAt = nil
                        historyWasReset(chatID: chatID)
                        reloadAttempted = true
                        continue
                    } catch {
                        if Task.isCancelled { break }
                    }
                }
                store.batch {
                    $0.streamFailure = ChatDetailError(message: L10n.string("conversation.stream.rejected"))
                    // An old retry must not hide this failure and its Retry button.
                    $0.retryState = nil
                }
                isStreamStopped = true
            }
            guard isStreamStopped, !Task.isCancelled else { break }
            onStreamConnection?(false)
            await waitUntil { !self.isStreamStopped }
            reloadAttempted = false
        } while !Task.isCancelled
        isStreamStopped = false
        onStreamConnection?(false)
        controller.dispose()
        self.controller = nil
        streamTrigger = nil
    }

    /// Returns whether the socket opened and whether its resume was rejected.
    /// Returning drops `events`, which closes its socket.
    private func consume(_ events: AsyncStream<RealtimeEvent>, into controller: ChatStreamController) async -> (opened: Bool, isRejected: Bool) {
        var opened = false
        defer { isConnected = false }
        for await event in events {
            switch event {
            case .open:
                heardServer()
                if controller.store.savedAt != nil { onStreamStart?() }
                opened = true
                // Only the newest page may replace a copy of another build, and an open socket shows that the server can be reached.
                if controller.store.isFromAnotherBuild { return (opened, true) }
                isConnected = true
                controller.handleOpen()
                onStreamConnection?(true)
                if controller.store.savedAt != nil { confirmCopy(controller.store) }
            case .frame(let frame):
                heardServer()
                controller.handleFrame(frame.data)
                framesHeard += 1
                if isStreamStopped { return (opened, false) }
            case .disconnected(let schedule):
                isConnected = false
                controller.handleDisconnect(schedule)
                onStreamConnection?(false)
            case .unauthorized:
                break
            case .closed:
                return (opened, true)
            }
        }
        return (opened, false)
    }

    private func accessChecked(_ error: (any Error)?) {
        if error == nil {
            registry.setRefused(chatID, false)
            return
        }
        guard let status = (error as? APIError)?.status, status == 403 || status == 404 else { return }
        registry.setRefused(chatID, true)
        guard let copies = copies() else { return }
        let name = copyName
        registry.enqueue(chatID) {
            await copies.delete(name)
        }
    }

    private func confirmCopy(_ store: ChatStore) {
        store.savedAt = nil
        if chatQueryState.status == .error {
            Task { await cache.refetch(chatKey) }
        }
        if let turnStartID = store.state.turnStartID,
           let oldestStoredMessageID = store.state.oldestStoredMessageID,
           turnStartID < oldestStoredMessageID {
            // The size limit can cut a copy inside its last turn.
            Task { await fetchOlderMessages() }
        }
    }

    /// The transcript's Retry after the stream stopped: one more attempt.
    public func retryStream() {
        isStreamStopped = false
    }

    /// The callout under the transcript while the server holds the chat for
    /// capacity (`AgentChatPageView.tsx:699-703`). It waits for the
    /// entitlements and the licence permission, which the web has before
    /// the page renders.
    public var queuedForCapacityNotice: QueuedForCapacityNotice? {
        guard chat?.queuedForCapacity == true, let canViewAllLicenses,
              let entitlements = cache.data(.entitlements, as: Entitlements.self)
        else { return nil }
        return QueuedForCapacityNotice(entitlements: entitlements, canManageLicenses: canViewAllLicenses)
    }

    public var deploymentURL: URL? { service.deploymentURL }

    private func checkLicensePermissionOnceQueued() async {
        await waitUntil { self.chat?.queuedForCapacity == true }
        guard !Task.isCancelled, canViewAllLicenses == nil else { return }
        guard let check = service.canViewAllLicenses else {
            canViewAllLicenses = false
            return
        }
        canViewAllLicenses = (try? await check()) ?? false
    }

    /// While the record says running and the chat is not archived, refetch
    /// it every 5 s (`queries/chats.ts:1444-1454`).
    private func pollChatRecord() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if let chat, chat.status == .running, !chat.archived {
                await cache.refetch(chatKey)
            }
        }
    }

    /// Requests the page before the oldest stored message
    /// (`chatStore.ts:457-479`, `ChatMessageScroller.tsx:36-68`).
    /// A caller that finds a request in flight waits for it.
    public func fetchOlderMessages() async {
        if let olderFetch { return await olderFetch.value }
        guard let store, store.state.hasMoreMessages, !hasFetchOlderError,
              let oldestID = store.state.oldestStoredMessageID
        else { return }
        isFetchingOlderMessages = true
        let position = store.state.historyPosition
        let fetch = fetchMessages
        let request = Task {
            do {
                let page = try await fetchMessagesPage(beforeID: oldestID, fetch: fetch)
                store.batch { $0.applyOlderPage(page, requestedAt: position) }
            } catch {
                // A reset or replacement makes this failure belong to the old request.
                if store.state.historyPosition == position {
                    hasFetchOlderError = true
                }
            }
            isFetchingOlderMessages = false
            olderFetch = nil
        }
        olderFetch = request
        await request.value
    }

    /// Pages older history in until the message is stored, so Show in Chat
    /// can reach an attachment the transcript has not loaded. False when the
    /// history ends, a page fails or the caller is cancelled first.
    public func loadHistory(through messageID: Int64) async -> Bool {
        while let store {
            if store.state.messagesByID[messageID] != nil { return true }
            guard !Task.isCancelled, store.state.hasMoreMessages, !hasFetchOlderError,
                  let oldestID = store.state.oldestStoredMessageID, messageID < oldestID
            else { return false }
            await fetchOlderMessages()
            // A page dropped by a history reset moves nothing; the caller
            // can ask again.
            if store.state.oldestStoredMessageID == oldestID, store.state.messagesByID[messageID] == nil { return false }
        }
        return false
    }

    /// "Retry loading earlier messages" resumes automatic loading.
    public func retryOlderMessages() async {
        hasFetchOlderError = false
        await fetchOlderMessages()
    }
}

extension ConversationModel: ChatStreamEffects {
    public func patchListStatus(chatID: String, status: ChatStatus) {
        let wasActive = isActiveChatStatus(lastStatus)
        lastStatus = status
        isConfirmed = true
        if chatID == self.chatID, connectionCheck == nil { hasCaughtUp = true }
        if !hasSaved || (wasActive && !isActiveChatStatus(status)) { saveCopy() }
        cache.patchListedChat(chatID) { $0.status = status }
    }

    /// A queued prompt joins the history only when it is promoted to a
    /// message, so a user message refreshes it (`useChatStore.ts:103-114`).
    public func durableMessagesArrived(chatID: String, messages: [ChatMessage]) {
        if messages.contains(where: { $0.role == .user }) {
            cache.invalidate(.key(.chatPrompts(chatID: chatID)))
        }
        cache.invalidateChatSearches()
    }

    public func liveMessagesArrived(_ messages: [ChatMessage]) {
        onLiveMessages?(messages)
    }

    public func historyWasReset(chatID: String) {
        cache.invalidateChatSearches()
    }
}
