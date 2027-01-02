import AgentsFeature
import AutomationsFeature
import ConversationFeature
import Observation
import PanelFeature

extension SignedInSession {
    func previewAccess(_ panel: ChatPanelModel) -> ToolPreviewAccess? {
        ToolPreviewAccess(
            experiments: experiments,
            workspace: panel.workspace.workspace,
            agentName: panel.agent?.name,
            currentUserID: account.userID
        )
    }
}

/// The models of one open conversation, kept above the layout so a fold or
/// unfold rebuilds only views: the stream, the composer's text, a pending
/// answer, line comments and the panel survive (docs/11 "Fold and unfold
/// transitions").
@MainActor
@Observable
final class ChatScreenModels {
    let chatID: String
    let conversation: ConversationModel
    let composer: ComposerModel
    let panel: ChatPanelModel
    let bridge: ComposerPanelBridge
    let panelAttachments: PanelAttachments
    let overview: ConversationOverviewBridge
    let linkedAutomations: LinkedAutomations
    /// The compact panel sheet, which a fold opens when the sidebar was open.
    var showsPanelSheet = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private weak var agentsList: AgentsListModel?

    init(session: SignedInSession, chatID: String) {
        self.chatID = chatID
        conversation = ConversationModel(
            chatID: chatID,
            service: .live(client: session.client, chatID: chatID),
            cache: session.cache,
            registry: session.chatStores,
            copies: { [weak session] in session?.chatCopies }
        )
        conversation.onCopySaved = { [weak session] chat in
            await session?.savedChatList?.opened(chat)
        }
        conversation.isServerUnreachable = { [weak agentsList = session.agentsList] in
            agentsList?.isOffline ?? false
        }
        composer = ComposerModel(
            conversation: conversation,
            service: .live(client: session.client, chatID: chatID),
            cache: session.cache,
            currentUserID: session.account.userID,
            drafts: session.drafts,
            dictationEngine: Voice.dictationEngine,
            voiceModeEngine: Voice.conversationEngine,
            uploads: session.uploads
        )
        panel = ChatPanelModel.live(
            chatID: chatID, cache: session.cache, client: session.client, hasTerminal: !session.isDemo,
            preferences: session.panelPreferences, portPreferences: session.portPreferences, proxies: session.proxies
        )
        bridge = ComposerPanelBridge(composer: composer)
        panelAttachments = PanelAttachments(conversation: conversation, loader: session.attachments)
        overview = ConversationOverviewBridge(conversation: conversation, browser: panelAttachments.model)
        linkedAutomations = LinkedAutomations(service: session.automations.service)
        panel.git.composer = bridge
        panel.git.currentUserID = session.account.userID
        panel.previewSupport = PanelPreviewSupport(
            isEnabled: { [weak session] in session?.experiments.contains(.openPreview) == true },
            makeModel: { [weak session] target in session?.makePreview(target) }
        )
        conversation.onLiveMessages = { [weak session, weak panel] messages in
            guard let panel, let access = session?.previewAccess(panel) else { return }
            panel.openLivePreviews(access.livePreviews(in: messages))
        }
        let watch = panel.workspace
        conversation.buildLogs.watchedWorkspace = { [weak watch] in watch?.workspace }
        agentsList = session.agentsList
        conversation.onStreamConnection = { [weak agentsList = session.agentsList] isOpen in
            agentsList?.chatStream(chatID, isOpen: isOpen)
        }
        conversation.onStreamStart = { [weak agentsList = session.agentsList] in
            agentsList?.chatStreamStarted(chatID)
        }
    }

    /// Starts the conversation and the panel's sockets for as long as the
    /// chat stays on a navigation path or its composer has a request in
    /// flight (`ChatScreenStore.retain(only:)`).
    func start() {
        guard task == nil else { return }
        let conversation = conversation
        let panel = panel
        task = Task {
            async let page: Void = conversation.run()
            async let workspace: Void = runKeyed({ panel.workspaceID }) { _ in await panel.runWorkspaceWatch() }
            async let git: Void = runKeyed({ panel.isAgentConnected }) { _ in await panel.runGitWatcher() }
            async let links: Void = runKeyed({ panel.portForwardHost }) { conversation.portForward.host = $0 }
            _ = await (page, workspace, git, links)
        }
    }

    /// The stream runs only for the chat on screen. The composer and the panel stay as they are.
    func setOnScreen(_ value: Bool) {
        guard conversation.isOnScreen != value else { return }
        conversation.isOnScreen = value
        // Ends the visit, so that a later stop does not mark read what came in since.
        if !value { agentsList?.chatScreenStopped(chatID) }
    }

    func stop() {
        guard task != nil else { return }
        task?.cancel()
        task = nil
        composer.endVisit()
        // The cancelled stream closes after this; report it now, once.
        conversation.onStreamConnection = nil
        conversation.onStreamStart = nil
        agentsList?.chatScreenStopped(chatID)
    }

    /// Stops for good, once the composer has no request in flight. The wait
    /// holds the models, because their store can be gone by then.
    func stopOnceSettled() {
        guard composer.isSubmissionPending else { return stop() }
        Task {
            for await pending in Observations({ self.composer.isSubmissionPending }) where !pending { break }
            stop()
        }
    }
}

/// The open conversations, one per chat on the Agents path. A chat that
/// leaves the path with a request in flight keeps its models, running,
/// until the request settles, so a reopen gets the same composer: one
/// request queue per chat, and the left visit never writes its draft late.
@MainActor
final class ChatScreenStore {
    private let session: SignedInSession
    private var models: [String: ChatScreenModels] = [:]
    private var pathChatIDs: Set<String> = []
    private var settling: [String: Task<Void, Never>] = [:]
    /// The chat on screen, once the shell has told it.
    private var shown: String??
    /// Chats to open in voice mode once they reach the path.
    private var pendingVoiceMode: Set<String> = []
    /// New chats' prompts to show until their messages load.
    private var pendingFirstMessages: [String: CreatedFirstMessage] = [:]

    init(session: SignedInSession) {
        self.session = session
    }

    /// The chat's models. A chat no longer on the path (a destination still
    /// rendering during a pop) gets models that are neither kept nor run.
    func models(for chatID: String, isOnPath: Bool) -> ChatScreenModels {
        if let existing = models[chatID] { return existing }
        let created = ChatScreenModels(session: session, chatID: chatID)
        guard isOnPath else { return created }
        models[chatID] = created
        if let shown { created.conversation.isOnScreen = shown == chatID }
        if pendingVoiceMode.remove(chatID) != nil { created.composer.isVoiceModePresented = true }
        if let first = pendingFirstMessages.removeValue(forKey: chatID) {
            created.conversation.showOptimisticFirstMessage(first.content, modelConfigID: first.modelConfigID)
        }
        if !session.hasEndedChats {
            session.keepChats(self)
            created.start()
        }
        return created
    }

    /// Opens voice mode on the chat now, or when it is next pushed.
    func presentVoiceMode(_ chatID: String) {
        if let existing = models[chatID] {
            existing.composer.isVoiceModePresented = true
        } else {
            pendingVoiceMode.insert(chatID)
        }
    }

    /// Shows a new chat's prompt as its first row when it is next pushed.
    func showFirstMessage(_ message: CreatedFirstMessage) {
        guard models[message.chatID] == nil else { return }
        pendingFirstMessages[message.chatID] = message
    }

    /// The chat on screen, if any.
    func show(_ chatID: String?) {
        shown = .some(chatID)
        for (id, model) in models { model.setOnScreen(id == chatID) }
    }

    func existing(_ chatID: String) -> ChatScreenModels? { models[chatID] }

    /// Stops every conversation that left the path, once its composer has
    /// no request in flight.
    func retain(only chatIDs: Set<String>) {
        pathChatIDs = chatIDs
        for (chatID, model) in models where !chatIDs.contains(chatID) {
            if model.composer.isSubmissionPending {
                retainUntilSettled(chatID, model)
            } else {
                model.stop()
                models[chatID] = nil
            }
        }
    }

    /// The session is over. What the shell still shows stays.
    func end() {
        for model in models.values { model.stopOnceSettled() }
    }

    /// A closed window takes its store with it, and so does the shell of a session that ended.
    isolated deinit { end() }

    private func retainUntilSettled(_ chatID: String, _ model: ChatScreenModels) {
        guard settling[chatID] == nil else { return }
        let composer = model.composer
        settling[chatID] = Task { [weak self] in
            for await pending in Observations({ composer.isSubmissionPending }) where !pending { break }
            guard let self else { return }
            settling[chatID] = nil
            retain(only: pathChatIDs)
        }
    }
}

/// Runs `body` with the current value of `key`, restarting it whenever the
/// value changes, like `.task(id:)` without a view.
@MainActor
func runKeyed<Key: Equatable & Sendable>(
    _ key: @escaping @MainActor @Sendable () -> Key,
    _ body: @escaping @MainActor @Sendable (Key) async -> Void
) async {
    let running = RunningTask()
    var last: Key?
    await withTaskCancellationHandler {
        for await value in Observations(key) {
            if Task.isCancelled { break }
            if let last, last == value { continue }
            last = value
            running.replace(with: Task { await body(value) })
        }
    } onCancel: {
        Task { @MainActor in running.replace(with: nil) }
    }
    running.replace(with: nil)
}

@MainActor
private final class RunningTask {
    private var task: Task<Void, Never>?

    func replace(with next: Task<Void, Never>?) {
        task?.cancel()
        task = next
    }
}
