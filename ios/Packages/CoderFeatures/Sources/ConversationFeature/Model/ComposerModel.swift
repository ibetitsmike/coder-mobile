import CoderAPI
import CoderModels
import DesignKit
import CoderVoice
import Foundation
import Observation
import QueryCache

// Port of the conversation composer's logic: `AgentChatInput.tsx` (send
// rules), `submitChatTurn.ts` (request building), `useConversationEditingState.ts`
// (drafts, edit targets, rollback), `useQueuedMessageEdit.ts` and the queue,
// interrupt and plan mode handlers of `AgentChatPage.tsx`. docs/07 section 3.

/// What the composer edits instead of a new message (`EditingTarget`).
public enum ComposerTarget: Hashable, Sendable {
    case history(messageID: Int64)
    case queued(rowID: Int64)
}

/// `ComposerMode` (`useQueuedMessageEdit.ts`): follow the owner's row under
/// edit, write a new message, or edit a chosen message or row.
enum ComposerMode: Hashable, Sendable {
    case follow
    case draft
    case target(ComposerTarget)
}

/// A non-text part kept in the composer: a skill or file-reference chip.
public enum ComposerChip: Hashable, Sendable {
    case skill(source: ChatSkillSource, name: String)
    case fileReference(fileName: String, startLine: Int, endLine: Int, content: String)
    /// A diff line comment from the right panel: its file reference and the
    /// comment text after it, removed together (docs/10 screen 13).
    case lineComment(ComposerLineComment)
}

/// What "Add to Message" inserts (docs/07 section 7.4).
public struct ComposerLineComment: Hashable, Sendable {
    public var fileName: String
    public var startLine: Int
    public var endLine: Int
    public var content: String
    public var text: String

    public init(fileName: String, startLine: Int, endLine: Int, content: String, text: String) {
        self.fileName = fileName
        self.startLine = startLine
        self.endLine = endLine
        self.content = content
        self.text = text
    }
}

/// The send button's slot (`AgentChatInput.tsx:948-967`).
public enum ComposerPrimaryAction: Hashable, Sendable {
    case send
    case stop
}

@MainActor
@Observable
public final class ComposerModel {
    public let chatID: String
    @ObservationIgnored let conversation: ConversationModel
    @ObservationIgnored let service: ComposerService
    @ObservationIgnored let cache: QueryCache
    @ObservationIgnored let drafts: DraftStorage
    @ObservationIgnored let uploads: BackgroundUploads
    @ObservationIgnored let currentUserID: String?

    /// The model picker's "Recent", newest first.
    public private(set) var recentModelIDs: [String] = []

    /// The editor's text. Writes persist the compose draft.
    public var text: String {
        didSet {
            guard text != oldValue else { return }
#if DEBUG
            invisibleCharacterCount = StreamPerfSpans.measure("composer.invisible") { PromptText.countInvisibleCharacters(text) }
            StreamPerfSpans.measure("composer.draft") { textDidChange() }
#else
            invisibleCharacterCount = PromptText.countInvisibleCharacters(text)
            textDidChange()
#endif
        }
    }
    /// The web's `invisibleCharCount` (`AgentChatInput.tsx:720-741`),
    /// counted once per text change rather than on every redraw.
    public private(set) var invisibleCharacterCount = 0
    /// A file drag is over the composer.
    public var isFileDropTargeted = false
    /// The editor's chips. Writes persist the compose draft, as the text's do.
    public internal(set) var chips: [ComposerChip] = [] {
        didSet { if chips != oldValue { textDidChange() } }
    }
    /// The compose draft's attachments survive an edit; an edit has its own
    /// (`ChatPageContent.tsx:544-668`).
    var draftAttachments: [ComposerAttachment] = [] {
        didSet { cancelUploads(leaving: oldValue, for: draftAttachments) }
    }
    var editAttachments: [ComposerAttachment] = [] {
        didSet { cancelUploads(leaving: oldValue, for: editAttachments) }
    }
    public var notice: CoderToast?
    /// `refreshContextMutation.isPending` (`ChatPageContent.tsx:741`).
    public internal(set) var isRefreshingContext = false
    /// The context sheet's Compact request, and its failure shown there.
    public internal(set) var isCompacting = false
    public internal(set) var compactError: String?
    /// The context sheet's Clear context request, and its failure.
    public internal(set) var isClearing = false
    public internal(set) var clearError: String?
    /// The context sheet action waiting on its confirmation dialog.
    public var pendingContextAction: ContextSheetAction?
    /// The context sheet's threshold save or reset, and its failure.
    public internal(set) var isSavingCompactionThreshold = false
    public internal(set) var compactionThresholdError: String?
    public let dictation: DictationModel
    public let setup: AgentSetupModel
    /// Starts the chat's workspace for a file that waits on it.
    public let workspaceStart: WorkspaceStartModel

    /// A send, edit, queued save, interrupt, compact or clear is in flight
    /// (`isSubmissionPending`, `AgentChatPage.tsx:503-509`).
    public var isSubmissionPending: Bool { pendingRequests > 0 || isInterruptPending }
    public private(set) var isInterruptPending = false
    public private(set) var isPlanModePending = false
    /// The answer card's submit is in flight.
    public private(set) var isAnswerPending = false
    public private(set) var isImplementPending = false

    private var pendingRequests = 0
    private(set) var mode: ComposerMode = .follow
    /// The latest Edit's choice until its begin request settles.
    private var unappliedEdit: ComposerTarget?
    /// The target whose content the editor shows.
    public private(set) var loadedTarget: ComposerTarget?
    private var draftBeforeEdit: DraftBeforeEdit?
    /// What the editor held when it last loaded, to tell typing apart.
    private var loadedContent = EditorContent(text: "", chips: [])
    private var requestInFlight: RequestInFlight?
    /// Set by `endVisit`: this composer no longer owns the stored draft.
    @ObservationIgnored private var isVisitEnded = false
    /// What this composer last read from or wrote to the stored draft.
    @ObservationIgnored private var lastStoredDraft: String?
    /// The loaded queued row's `base` and `savedEdit`.
    private var loadedQueuedEdit: LoadedQueuedEdit?
    /// Set while `loadEditor` replaces the content, which is not typing.
    private var isLoadingEditor = false

    private var pickedModelID: String?
    private var pickedReasoningEffort: String?
    var pickedMCPServerIDs: [String]?
    /// `isUpdateChatWorkspacePending` (`AgentChatPage.tsx:353-363`).
    public internal(set) var isWorkspacePending = false
    private var isEditModelDirty = false
    private var isEditReasoningEffortDirty = false
    @ObservationIgnored private var mutationTail: Task<Void, Never>?
    @ObservationIgnored var uploadTasks: [UUID: Task<Void, Never>] = [:]
    /// Starts a workspace file's upload again, by attachment.
    @ObservationIgnored var uploadRetries: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored var scrollToEnd: () -> Void = {}
    @ObservationIgnored private var promptCycle: PromptCycle?
    @ObservationIgnored private var dictationSnapshot: EditorContent?
    /// Voice mode's engine; nil leaves voice mode
    /// out.
    @ObservationIgnored public let voiceModeEngine: (any DictationEngine)?
    public var isVoiceModePresented = false

    /// The "/" menu's trigger and highlight (ComposerModel+SlashMenu.swift).
    var slashTrigger: SlashTrigger?
    var slashMenuSelectedIndex = 0
    /// A trigger closed by a pick, Escape or focus loss stays closed until
    /// the caret leaves it (`dismissedTriggerRef`, `SkillsTriggerPlugin.tsx`).
    @ObservationIgnored var dismissedSlashOffset: Int?
    @ObservationIgnored var skillsObservedSince: Date?
    /// Where the view should put the caret after the model edits the text.
    public internal(set) var caretRequest: ComposerCaretRequest?
    public internal(set) var undoableEdit: ComposerUndoableEdit?

    public init(
        conversation: ConversationModel,
        service: ComposerService,
        cache: QueryCache,
        currentUserID: String?,
        drafts: DraftStorage = .userDefaults,
        dictationEngine: (any DictationEngine)? = nil,
        voiceModeEngine: (any DictationEngine)? = nil,
        uploads: BackgroundUploads? = nil
    ) {
        self.uploads = uploads ?? BackgroundUploads(storage: .inMemory())
        chatID = conversation.chatID
        dictation = DictationModel(engine: dictationEngine)
        setup = AgentSetupModel(service: service.setup, cache: cache)
        workspaceStart = WorkspaceStartModel(
            cache: cache,
            workspace: { [weak conversation] in conversation?.buildLogs.watchedWorkspace() },
            startBuild: service.startWorkspace
        )
        self.voiceModeEngine = voiceModeEngine
        self.conversation = conversation
        self.service = service
        self.cache = cache
        self.currentUserID = currentUserID
        recentModelIDs = RecentModels.read(drafts, userID: currentUserID)
        self.drafts = drafts
        lastStoredDraft = drafts.read(Self.draftKey(conversation.chatID))
        let draft = EditorContent(storedDraft: lastStoredDraft)
        text = draft.text
        invisibleCharacterCount = PromptText.countInvisibleCharacters(draft.text)
        chips = draft.chips
        loadedContent = draft
    }

    static func draftKey(_ chatID: String) -> String { "agents.draft-input.\(chatID)" }

    // MARK: Chat state

    var chat: Chat? { conversation.chat }
    var store: ChatStore? { conversation.store }
    public var isOffline: Bool { conversation.isOffline }

    var chatStatus: ChatStatus? { store?.chatStatus ?? chat?.status }

    /// `ChatPageContent.tsx:691`.
    /// A copy that the server has not confirmed offers no Stop (DECISIONS.md P82).
    public var isBusy: Bool {
        guard !conversation.isStale else { return false }
        return store?.isStreaming == true || isActiveChatStatus(chatStatus)
    }

    public var isArchived: Bool { chat?.archived ?? false }

    public var isViewerNotOwner: Bool {
        guard let chat, let currentUserID else { return false }
        return chat.ownerID != currentUserID
    }

    public var isPlanModeEnabled: Bool { chat?.planMode == .plan }

    /// The queue as shown, pending actions applied.
    public var queuedMessages: [ChatQueuedMessage] { store?.queuedMessages ?? [] }

    /// The last `canUpdateChat` result and error, for one check.
    var queuePermission: QueuePermissionState?

    /// The owner's row under edit (`markedID`).
    var markedID: Int64? { queuedMessages.first { $0.editingSince != nil }?.id }

    /// `deriveComposerTarget` (`useQueuedMessageEdit.ts`).
    public var target: ComposerTarget? {
        if case .target(let choice) = mode, choice == unappliedEdit { return choice }
        switch mode {
        case .follow:
            guard !isViewerNotOwner, let markedID else { return nil }
            return .queued(rowID: markedID)
        case .draft:
            return nil
        case .target(.history(let id)):
            return .history(messageID: id)
        case .target(.queued(let id)):
            return markedID == id ? .queued(rowID: id) : nil
        }
    }

    public var isEditingMessage: Bool { loadedTarget != nil }

    // MARK: Models

    var organizationID: String? { chat?.organizationID }

    var modelCatalog: OrganizationChatModelsResponse? {
        organizationID.flatMap { cache.data(.organizationChatModels(organizationID: $0), as: OrganizationChatModelsResponse.self) }
    }

    public var isModelCatalogLoading: Bool {
        guard let organizationID else { return true }
        let state = cache.state(.organizationChatModels(organizationID: organizationID))
        return modelCatalog == nil && state.error == nil
    }

    public var modelOptions: [ModelSelectorOption] {
        guard let organizationID else { return [] }
        return CoderModels.modelOptions(from: modelCatalog, organizationID: organizationID)
    }

    public var hasModelOptions: Bool { !modelOptions.isEmpty }

    /// The notice above the composer; `modelCount` waits for the catalog
    /// (`AgentChatPage.tsx:234-247`).
    public var setupNotice: AgentSetupNotice? {
        guard !isOffline else { return nil }
        let catalog = modelCatalog
        return setup.notice(catalog: catalog, modelCount: catalog == nil ? nil : modelOptions.count)
    }

    /// The models page's `org` parameter: the chat organization's name.
    public var organizationName: String? {
        guard let organizationID else { return nil }
        return cache.data(.organizations, as: [Organization].self)?.first { $0.id == organizationID }?.name
    }

    /// `effectiveSelectedModel` (`AgentChatPage.tsx:432-460`).
    public var selectedModelID: String {
        let options = modelOptions
        let picked = resolveModelOptionID(pickedModelID, options: options)
        if !picked.isEmpty { return picked }
        let chatModel = resolveModelOptionID(chat?.lastModelConfigID, options: options)
        if !chatModel.isEmpty { return chatModel }
        let fallback = usableDefaultModelID(models: modelCatalog?.models ?? [], options: options, organizationID: organizationID ?? "")
        return fallback.isEmpty ? (options.first?.id ?? "") : fallback
    }

    public var selectedModel: ModelSelectorOption? {
        let id = selectedModelID
        return modelOptions.first { $0.id == id }
    }

    /// `effectiveReasoningEffort` (`AgentChatPage.tsx:483-489`).
    public var reasoningEffort: String? {
        guard let option = selectedModel else { return nil }
        return pickReasoningEffort(
            nonEmpty(pickedReasoningEffort) ?? chat?.lastReasoningEffort,
            efforts: option.reasoningEfforts ?? [],
            defaultValue: option.reasoningEffortDefault
        )
    }

    public func selectModel(_ id: String) {
        pickedModelID = id
        if isEditingMessage { isEditModelDirty = true }
    }

    public func selectReasoningEffort(_ effort: String) {
        pickedReasoningEffort = effort
        if isEditingMessage { isEditReasoningEffortDirty = true }
    }

    /// The visit's choice, else the chat record's, which the web always has
    /// once the chat loads (`AgentChatPage.tsx:262-284`).
    var mcpServerIDs: [String] { pickedMCPServerIDs ?? chat?.mcpServerIDs ?? [] }

    /// Keeps the organization's model catalog and the compaction thresholds
    /// observed while the page shows (`ChatPageContent.tsx:429-441`).
    public func observeModels() async {
        guard let organizationID else { return }
        let key = QueryKey.organizationChatModels(organizationID: organizationID)
        let overridesKey = QueryKey.organizationChatModelOverrides(organizationID: organizationID)
        let service = service
        cache.observe(QueryDefinition(key: key) { try await service.getModels(organizationID) })
        cache.observe(QueryDefinition(key: .userCompactionThresholds, fetch: service.getCompactionThresholds))
        cache.observe(QueryDefinition(key: overridesKey) { try await service.getModelOverrides(organizationID) })
        defer {
            cache.release(key)
            cache.release(.userCompactionThresholds)
            cache.release(overridesKey)
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    // MARK: Hardware keyboard

    /// Keeps the send key preference observed while the page shows
    /// (`ChatPageContent.tsx:447-450`).
    public func observeKeyboardQueries() async {
        let service = service
        cache.observe(QueryDefinition(key: .preferenceSettings, fetch: service.getPreferences))
        defer {
            cache.release(.preferenceSettings)
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// Only the up arrow of a hardware keyboard uses the prompt history.
    public func observePromptHistory() async {
        let service = service
        let promptsKey = QueryKey.chatPrompts(chatID: chatID)
        // PROMPTS_STALE_MS (`queries/chats.ts:1538`).
        cache.observe(QueryDefinition(key: promptsKey, options: QueryOptions(staleTime: .seconds(30)), fetch: service.getPrompts))
        defer {
            cache.release(promptsKey)
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// `agent_chat_send_shortcut`, `modifier_enter` until it loads.
    public var sendShortcut: AgentChatSendShortcut {
        effectiveSendShortcut(
            stored: cache.data(.preferenceSettings, as: UserPreferenceSettings.self)?.agentChatSendShortcut,
            isLoading: cache.state(.preferenceSettings).status == .pending
        )
    }

    private var promptHistory: [String] {
        cache.data(.chatPrompts(chatID: chatID), as: ChatPromptsResponse.self)?.prompts.map(\.text) ?? []
    }

    var keyContext: ComposerKeyContext {
        ComposerKeyContext(
            sendShortcut: sendShortcut,
            offersSendAfterTurn: offersSendAfterTurn,
            isEditingMessage: isEditingMessage,
            isBusy: isBusy,
            isInterruptPending: isInterruptPending,
            isCycling: promptCycle != nil,
            isCyclingSuppressed: isEditingMessage || isInputDisabled || isSubmissionPending,
            isEmpty: text.isEmpty && chips.isEmpty && attachments.isEmpty,
            hasPromptHistory: !promptHistory.isEmpty
        )
    }

    /// Runs a hardware key press. False leaves the key to the text view.
    /// `insertNewline` inserts at the caret, which only the view knows.
    public func handleKey(_ key: ComposerKey, modifiers: ComposerKeyModifiers, insertNewline: () -> Void) -> Bool {
        if let handled = handleSlashMenuKey(key) { return handled }
        switch ComposerKeyAction.resolve(key, modifiers, in: keyContext) {
        case .passThrough:
            return false
        case .insertNewline:
            insertNewline()
        case .send:
            submit(busyBehavior: nil)
        case .sendAfterTurn:
            submit(busyBehavior: .queue)
        case .cancelEdit:
            cancelEdit()
        case .interrupt:
            Task { await interrupt() }
        case .cycleOlder:
            if var cycle = promptCycle {
                cycle.older()
                applyCycle(cycle)
            } else if let cycle = PromptCycle(history: promptHistory, draft: text) {
                applyCycle(cycle)
            }
        case .cycleNewer:
            if var cycle = promptCycle, cycle.newer() {
                applyCycle(cycle)
            } else {
                restoreCycleDraft()
            }
        case .restoreCycleDraft:
            restoreCycleDraft()
        }
        return true
    }

    /// Says which files were uploading when the app closed. The draft keeps
    /// no files, so they have to be added again.
    func showInterruptedUploads() {
        if let interrupted = uploads.takeInterrupted(scope: chatID) { showNotice(interrupted.notice, style: .warning) }
    }

    /// The send key and the Send button: a send while uploads run only
    /// warns (`ChatPageContent.tsx:764-771`).
    public func submit(busyBehavior: ChatBusyBehavior?) {
        if hasActiveUploads {
            showNotice(L10n.string("composer.waitForUploads"), style: .warning)
            return
        }
        Task { await send(busyBehavior: busyBehavior) }
    }

    private func applyCycle(_ cycle: PromptCycle) {
        promptCycle = cycle
        text = cycle.value
    }

    private func restoreCycleDraft() {
        let draft = promptCycle?.savedDraft ?? ""
        promptCycle = nil
        text = draft
    }

    // MARK: Editor

    public var attachments: [ComposerAttachment] {
        if isEditingMessage { return editAttachments }
        return draftAttachments.filter { !(requestInFlight?.submittedAttachmentIDs.contains($0.id) ?? false) }
    }

    private var editorContent: EditorContent { EditorContent(text: text, chips: chips) }
    private var isEditorChanged: Bool { editorContent != loadedContent }

    private func loadEditor(_ content: EditorContent) {
        isLoadingEditor = true
        defer { isLoadingEditor = false }
        chips = content.chips
        loadedContent = content
        text = content.text
    }

    public var lineCommentCount: Int {
        chips.count { if case .lineComment = $0 { true } else { false } }
    }

    /// Bumped to ask the composer view to take focus.
    public private(set) var focusRequest = 0

    public func requestFocus() {
        focusRequest += 1
    }

    /// Bumped to ask the composer view to give up focus.
    public private(set) var blurRequest = 0

    /// Bumped to hide the software keyboard. The view blurs only while one
    /// shows, so a hardware keyboard keeps typing.
    public private(set) var keyboardDismissRequest = 0

    /// A tap on the transcript closes the "/" menu, as an outside click
    /// closes the web's popover (`SkillsTriggerMenu.tsx:262-268`), and
    /// blurs the editor as that click does. Without the menu it hides the
    /// software keyboard, so the transcript has room to read. The web keeps
    /// focus there; a phone keyboard covers half the screen.
    public func transcriptTapped() {
        guard isSlashMenuOpen else {
            keyboardDismissRequest += 1
            return
        }
        dismissSlashMenu()
        blurRequest += 1
    }

    public func addLineComment(_ comment: ComposerLineComment) {
        chips.append(.lineComment(comment))
    }

    /// The chat is loaded and takes text and files. During a send it refuses
    /// files for the workspace.
    public var canTakeShare: Bool { canSubmitChatTurn && store != nil && !isEditingMessage }

    /// Adds what another app shared to the draft: text on a new line, files
    /// as attachments.
    public func addShared(text shared: String, files: [URL]) {
        if !shared.allSatisfy(\.isWhitespace) { text += (text.isEmpty ? "" : "\n") + shared }
        for url in files {
            guard let file = try? ComposerIncomingFile(contentsOf: url) else { continue }
            file.hand(to: AttachHandler(self))
        }
    }

    /// Appends text, as the web's `insertText` does at the caret.
    public func insertText(_ inserted: String) {
        text += inserted
    }

    // MARK: Voice input

    /// `handleStartRecording` (`AgentChatInput.tsx:824-828`): each update
    /// shows the editor as it was, chips included, plus the transcript.
    public func startDictation() {
        promptCycle = nil
        let snapshot = editorContent
        dictationSnapshot = snapshot
        dictation.start { [weak self] transcript in
            guard let self, dictation.isRecording else { return }
            restoreEditor(EditorContent(text: appendingDictation(transcript, to: snapshot.text), chips: snapshot.chips))
        }
    }

    /// `handleAcceptRecording`: keeps the text.
    public func acceptDictation() {
        dictation.stop()
        dictationSnapshot = nil
    }

    /// `handleCancelRecording`: back to the editor as it was.
    public var offersVoiceMode: Bool { voiceModeEngine != nil && dictation.isSupported }

    public func openVoiceMode() {
        if dictation.isRecording { acceptDictation() }
        isVoiceModePresented = true
    }

    public func cancelDictation() {
        dictation.cancel()
        if let dictationSnapshot { restoreEditor(dictationSnapshot) }
        dictationSnapshot = nil
    }

    private func restoreEditor(_ content: EditorContent) {
        guard content != editorContent else { return }
        chips = content.chips
        text = content.text
    }

    public func removeChip(at index: Int) {
        guard chips.indices.contains(index) else { return }
        chips.remove(at: index)
    }

    /// `handleContentChange` (`useConversationEditingState.ts`): only the
    /// compose draft persists, and while a send is in flight the stored
    /// draft keeps the sent text until the request settles.
    private func textDidChange() {
        // Typing exits the prompt cycle (`AgentChatInput.tsx:730-737`).
        if let promptCycle, text != promptCycle.value { self.promptCycle = nil }
        if !isLoadingEditor { saveQueuedEdit() }
        guard target == nil else { return }
        if let requestInFlight, requestInFlight.target == nil {
            writeDraft(restoredDraft(failed: requestInFlight.content, typed: editorContent))
            return
        }
        writeDraft(editorContent)
    }

    private func writeDraft(_ content: EditorContent) {
        let key = Self.draftKey(chatID)
        // A request that settles after its visit ended must not replace a
        // draft another visit of the chat wrote meanwhile.
        if isVisitEnded, drafts.read(key) != lastStoredDraft { return }
        lastStoredDraft = content.storedDraft
        drafts.write(key, lastStoredDraft)
    }

    private func persistDraft() { writeDraft(editorContent) }

    static func queuedEditKey(_ chatID: String, rowID: Int64) -> String { "\(draftKey(chatID)).queued.\(rowID)" }

    /// Keeps text typed in a queued edit until the edit ends
    /// (`useConversationEditingState.ts:509-527`).
    private func saveQueuedEdit() {
        guard case .queued(let id)? = loadedTarget, let loadedQueuedEdit else { return }
        let state = isEditorChanged ? editorContent.storedDraft : nil
        drafts.write(Self.queuedEditKey(chatID, rowID: id), state.flatMap { SavedQueuedEdit(base: loadedQueuedEdit.base, state: $0).stored })
    }

    private func removeQueuedEdit(_ target: ComposerTarget?) {
        guard case .queued(let id)? = target else { return }
        drafts.write(Self.queuedEditKey(chatID, rowID: id), nil)
    }

    private func resetEditDirtyFlags() {
        isEditModelDirty = false
        isEditReasoningEffortDirty = false
    }

    private func restoreDraftBeforeEdit() {
        removeQueuedEdit(loadedTarget)
        loadedTarget = nil
        loadedQueuedEdit = nil
        editAttachments = []
        loadEditor(draftBeforeEdit?.content ?? EditorContent(text: "", chips: []))
        draftBeforeEdit = nil
    }

    func targetContent(_ target: ComposerTarget) -> [ChatMessagePart]? {
        switch target {
        case .queued(let id): queuedMessages.first { $0.id == id }?.content
        case .history(let id): store?.view.messagesByID[id]?.content
        }
    }

    /// `loadTargetIntoEditor` (`useConversationEditingState.ts`). The view
    /// calls it whenever `target` changes.
    public func reconcileTarget() {
        let target = self.target
        guard target != loadedTarget else { return }
        // Saved text loaded with the row counts as unchanged once the edit ends.
        if let savedEdit = loadedQueuedEdit?.savedEdit { loadedContent = savedEdit }
        removeQueuedEdit(loadedTarget)
        if (isEditorChanged || requestInFlight != nil) && (target == nil || mode == .follow) {
            if loadedTarget != nil {
                resetEditDirtyFlags()
                loadedTarget = nil
                loadedQueuedEdit = nil
                editAttachments = []
                if let typed = draftBeforeEdit?.typedDuringRequest, hasContent(typed) {
                    loadEditor(restoredDraft(failed: editorContent, typed: typed))
                }
                draftBeforeEdit = nil
                persistDraft()
            }
            mode = .draft
            return
        }
        resetEditDirtyFlags()
        guard let target else {
            restoreDraftBeforeEdit()
            if mode != .draft { mode = .follow }
            return
        }
        let content = targetContent(target)
        let payload = editableContentPayload(content)
        if draftBeforeEdit == nil {
            draftBeforeEdit = DraftBeforeEdit(content: editorContent)
        }
        loadedTarget = target
        loadEditor(payload.content)
        loadedQueuedEdit = nil
        if case .queued(let id) = target, let base = SavedQueuedEdit.base(content) {
            // Saved text loads only while the row has the content it was
            // typed against (`useConversationEditingState.ts:365-379`).
            let key = Self.queuedEditKey(chatID, rowID: id)
            var savedEdit: EditorContent?
            if let saved = SavedQueuedEdit(stored: drafts.read(key)), saved.base == base {
                let restored = EditorContent(storedDraft: saved.state)
                loadEditor(restored)
                loadedContent = payload.content
                savedEdit = restored
            } else {
                drafts.write(key, nil)
            }
            loadedQueuedEdit = LoadedQueuedEdit(base: base, savedEdit: savedEdit)
        }
        editAttachments = payload.fileParts.enumerated().compactMap { index, part in
            ComposerAttachment(existing: part, index: index, workspaceID: chat?.workspaceID)
        }
    }

    // MARK: Send rules

    private var hasUploadedAttachments: Bool { attachments.contains { $0.isUploaded } }
    public var hasActiveUploads: Bool { attachments.contains { $0.isInProgress } }

    private var hasSendableContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasUploadedAttachments || !chips.isEmpty
    }

    /// `isInputDisabled` (`AgentChatPage.tsx:512-517`).
    public var isInputDisabled: Bool {
        isOffline || !hasModelOptions || isArchived || isPlanModePending || isWorkspacePending || isViewerNotOwner
            || setup.isAIGatewayDisabled
    }

    /// The text stays a draft that can be typed offline, though nothing can be sent.
    public var isTextDisabled: Bool { isOffline ? isArchived || isViewerNotOwner : isInputDisabled }

    /// The question and plan cards may send (`canSubmitChatTurn`,
    /// `AgentChatPageView.tsx:268`).
    public var canSubmitChatTurn: Bool { !isInputDisabled && !isSubmissionPending }

    func queuedAnswer(to form: QuestionForm) -> String? {
        guard form.isAsync else { return nil }
        return ConversationFeature.queuedAnswer(to: form.toolID, in: queuedMessages)
    }

    func canEditAnswer(to form: QuestionForm) -> Bool {
        form.status == .completed && form.isOpen && form.previousResponseText == nil && !isInputDisabled && !form.isSecret
            && queuedAnswer(to: form) == nil
    }

    /// `canSend` (`AgentChatInput.tsx:778-784`).
    /// The loading page drops sends (`AgentChatPage.tsx:821-823`), so Send
    /// waits for the newest page.
    public var canSend: Bool {
        !isInputDisabled && !isSubmissionPending && hasSendableContent && !hasActiveUploads && store != nil
    }

    /// `enterSendsHead` (`AgentChatInput.tsx:376-381`): an empty composer's
    /// send delivers the queue's head now, only with the promote handler
    /// (`AgentChatInput.tsx:798`).
    public var sendsQueueHead: Bool {
        guard canUpdateQueue, !isEditingMessage, let head = queuedMessages.first else { return false }
        return head.id != markedID && head.busyBehavior != .steer && !isPendingRowID(head.id)
    }

    /// `AgentChatInput.tsx:952-967`.
    public var primaryAction: ComposerPrimaryAction {
        let draftOccupiesSlot = hasSendableContent || hasActiveUploads || dictation.isRecording
        let editingHoldsStop: Bool
        if case .history? = loadedTarget { editingHoldsStop = !dictation.isRecording } else { editingHoldsStop = false }
        return isBusy && (!draftOccupiesSlot || editingHoldsStop) ? .stop : .send
    }

    /// `offersSendAfterTurn` (`AgentChatInput.tsx:822`).
    public var offersSendAfterTurn: Bool { isBusy && !isEditingMessage }

    public var isPrimaryActionEnabled: Bool {
        switch primaryAction {
        case .stop: return !isInterruptPending
        case .send: return canSend || (sendsQueueHead && !isInputDisabled && !isSubmissionPending && !hasActiveUploads)
        }
    }

    // MARK: Send

    /// `submit` (`AgentChatInput.tsx:785-820`).
    public func send(busyBehavior: ChatBusyBehavior? = nil) async {
        // Later transcripts would refill the editor the send clears.
        if dictation.isRecording { acceptDictation() }
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if busyBehavior == nil, message.isEmpty, !hasUploadedAttachments, chips.isEmpty,
           !isInputDisabled, !isSubmissionPending, !hasActiveUploads, sendsQueueHead, let head = queuedMessages.first {
            await promoteQueued(head.id)
            return
        }
        guard canSend else { return }
        // On a phone the reader watches the agent work after a send.
        keyboardDismissRequest += 1
        await sendFromInput(message: message, busyBehavior: busyBehavior)
    }

    /// `handleSendFromInput` with `removeSubmittedContent`
    /// (`useConversationEditingState.ts`) and the attachment handling of
    /// `ChatPageContent.tsx:780-847`.
    private func sendFromInput(message: String, busyBehavior: ChatBusyBehavior?) async {
        let requestTarget = target
        let isEditing = isEditingMessage
        let shown = attachments
        let failedUploads = shown.filter { $0.isFailed }
        let chatFiles = failedUploads.filter { $0.route == .chatFile }.count
        let workspaceFiles = failedUploads.filter { $0.route == .workspace }.count
        if chatFiles > 0 {
            showNotice(L10n.format(chatFiles == 1 ? "composer.attachmentsSkipped.one" : "composer.attachmentsSkipped.other", chatFiles), style: .warning)
        }
        if workspaceFiles > 0 {
            showNotice(L10n.format(workspaceFiles == 1 ? "composer.workspaceFilesSkipped.one" : "composer.workspaceFilesSkipped.other", workspaceFiles), style: .warning)
        }
        let uploaded = shown.filter { $0.isUploaded }
        let turn = ComposerTurn(message: message, chips: chips, attachments: uploaded, target: requestTarget, busyBehavior: busyBehavior)

        let snapshot = RequestInFlight(
            content: EditorContent(text: message, chips: chips),
            target: requestTarget,
            loadedTarget: loadedTarget,
            loadedQueuedEdit: loadedQueuedEdit,
            loadedContent: loadedContent,
            editAttachments: editAttachments,
            submittedAttachmentIDs: isEditing ? [] : Set(shown.map(\.id))
        )
        let submission = submitTurn(turn)
        requestInFlight = snapshot
        if requestTarget == nil {
            chips = []
            loadedContent = EditorContent(text: "", chips: [])
            text = ""
        } else {
            loadedTarget = nil
            loadedQueuedEdit = nil
            loadEditor(draftBeforeEdit?.content ?? EditorContent(text: "", chips: []))
            mode = .draft
        }

        do {
            try await submission.value
        } catch {
            rollBack(snapshot)
            requestInFlight = nil
            return
        }
        let visitEnded = requestInFlight == nil
        requestInFlight = nil
        if visitEnded {
            // The stored draft still holds the sent text; keep only what was typed.
            if requestTarget == nil { persistDraft() }
            return
        }
        if isEditing {
            editAttachments = []
        } else {
            draftAttachments.removeAll { snapshot.submittedAttachmentIDs.contains($0.id) }
        }
        persistDraft()
        if requestTarget != nil {
            removeQueuedEdit(requestTarget)
            draftBeforeEdit = nil
        }
    }

    private func rollBack(_ snapshot: RequestInFlight) {
        let shown = editorContent
        if snapshot.target == nil {
            let restored = restoredDraft(failed: snapshot.content, typed: shown)
            requestInFlight = nil
            loadEditor(restored)
        } else {
            let modeDuringRequest = mode
            // Edit mode first, so loading the edit's text is not a compose draft.
            if let loaded = snapshot.loadedTarget { mode = .target(loaded) }
            // A queued row whose edit ended meanwhile (another device) cannot
            // take the failed text back; the editor keeps the compose draft.
            guard target == snapshot.target else {
                mode = modeDuringRequest
                draftBeforeEdit = nil
                editAttachments = []
                return
            }
            draftBeforeEdit = DraftBeforeEdit(content: shown, typedDuringRequest: isEditorChanged ? shown : nil)
            loadedTarget = snapshot.loadedTarget
            loadedQueuedEdit = snapshot.loadedQueuedEdit
            loadEditor(snapshot.content)
            editAttachments = snapshot.editAttachments
        }
        loadedContent = snapshot.loadedContent
    }

    /// Ends the visit's view of an in-flight request, so its settling does
    /// not rewrite the editor (`useConversationEditingState.ts` unmount).
    public func endVisit() {
        requestInFlight = nil
        isVisitEnded = true
        cancelUploads(Array(uploadTasks.keys))
    }

    /// Sends the answer to an `ask_user_question` card
    /// (`AgentChatPage.tsx:788-793`).
    public func submitAnswer(_ message: String) async throws {
        isAnswerPending = true
        defer { isAnswerPending = false }
        try await submitTurn(ComposerTurn(message: message)).value
    }

    /// Sends what voice mode heard as its own turn, with the request the
    /// Send button makes, and leaves the editor alone. A send while a turn
    /// runs waits for it, as "Send after turn" does.
    public func sendSpoken(_ message: String) async throws {
        try await submitTurn(ComposerTurn(message: message, busyBehavior: isBusy ? .queue : nil)).value
    }

    /// `handleImplementPlan` (`AgentChatPage.tsx:795-801`).
    public func implementPlan() async throws {
        isImplementPending = true
        defer { isImplementPending = false }
        try await submitTurn(ComposerTurn(message: "Implement the plan.", clearPlanMode: true)).value
    }

    /// `submitChatTurn` (`submitChatTurn.ts`). It starts synchronously, so
    /// the pending action shows before the caller clears the editor. A turn
    /// it cannot start fails, so a caller that checked `canSubmitChatTurn`
    /// before another submission started does not read it as sent.
    private func submitTurn(_ turn: ComposerTurn) -> Task<Void, any Error> {
        let content = buildChatInputContent(turn)
        guard !content.isEmpty, !isSubmissionPending, !isOffline, hasModelOptions, let store else {
            return Task { throw SubmissionNotStartedError() }
        }
        let mediaTypes = Dictionary(
            turn.attachments.compactMap { attachment in attachment.fileID.map { ($0, attachment.mediaType) } },
            uniquingKeysWith: { first, _ in first }
        )
        let service = service
        let selectedModelID = nonEmpty(self.selectedModelID)
        let reasoningEffort = self.reasoningEffort
        let options = modelOptions
        let mcpServerIDs = self.mcpServerIDs

        if let command = builtInChatCommand(content, target: turn.target) {
            switch chatSlashCommandAvailability(command, skillLists: skillLists) {
            case .pending:
                showNotice(L10n.format("composer.slash.commandPending", command.triggerText), style: .info)
                return Task { throw BuiltInCommandPendingError() }
            case .available:
                return runBuiltInChatCommand(command, on: store)
            case .unavailable:
                break
            }
        }

        switch turn.target {
        case .queued(let rowID)?:
            let row = queuedMessages.first { $0.id == rowID }
            let request = EditChatQueuedMessageRequest(
                content: content,
                modelConfigID: isEditModelDirty || isUnavailableHistoricalModelID(row?.modelConfigID, options: options)
                    ? selectedModelID : nil,
                reasoningEffort: isEditReasoningEffortDirty ? reasoningEffort : nil,
                editing: false
            )
            let pending = PendingAction.editQueued(
                queuedMessageID: rowID,
                editing: false,
                content: buildPendingContent(content, original: row?.content, mediaTypes: mediaTypes)
            )
            return trackSubmission {
                try await self.runPendingAction(pending, on: store) {
                    try await self.reportQueuedEditError(L10n.string("composer.error.saveQueued")) {
                        try await service.editQueued(rowID, request)
                    }
                }
                self.cache.invalidateChatEntity(self.chatID)
            } onError: {
                self.cache.invalidateChatEntity(self.chatID)
            }
        case .history(let messageID)?:
            let original = store.view.messagesByID[messageID]
            let request = EditChatMessageRequest(
                content: content,
                modelConfigID: resolveEditModelConfigID(
                    picker: selectedModelID,
                    original: original?.modelConfigID,
                    options: options
                ),
                reasoningEffort: isEditReasoningEffortDirty ? reasoningEffort : nil,
                mcpServerIDs: mcpServerIDs
            )
            let pending = PendingAction.edit(
                editedMessageID: messageID,
                content: buildPendingContent(content, original: original?.content, mediaTypes: mediaTypes)
            )
            return trackSubmission {
                try await self.runTurnRequest(pending, on: store) {
                    try await service.editMessage(messageID, request)
                }
                self.cache.invalidateChatEntity(self.chatID)
                self.cache.invalidateChatSearches()
                self.cache.invalidate(.key(.chatPrompts(chatID: self.chatID)))
            } onError: {
                self.cache.invalidateChatSearches()
                self.cache.invalidate(.key(.chatPrompts(chatID: self.chatID)))
            }
        case nil:
            let request = CreateChatMessageRequest(
                content: content,
                modelConfigID: selectedModelID,
                mcpServerIDs: mcpServerIDs,
                busyBehavior: turn.busyBehavior,
                planMode: turn.clearPlanMode ? "" : nil,
                reasoningEffort: reasoningEffort
            )
            let pending = PendingAction.send(
                chatID: chatID,
                content: buildPendingContent(content, original: nil, mediaTypes: mediaTypes),
                modelConfigID: selectedModelID,
                // The server steers a send that names no lane.
                busyBehavior: turn.busyBehavior ?? .steer
            )
            return trackSubmission {
                try await self.runTurnRequest(pending, on: store) {
                    try await service.sendMessage(request)
                }
                self.recordRecentModel(request.modelConfigID)
                self.cache.invalidateChatEntity(self.chatID)
                self.cache.invalidate(.key(.chatPrompts(chatID: self.chatID)))
                if turn.clearPlanMode { self.setCachedPlanMode(nil) }
            } onError: {}
        }
    }

    private func recordRecentModel(_ modelID: String?) {
        guard let modelID else { return }
        RecentModels.record(modelID, in: drafts, userID: currentUserID)
        recentModelIDs = RecentModels.read(drafts, userID: currentUserID)
    }

    /// Counts the request toward `isSubmissionPending` until it settles.
    func trackSubmission(
        _ body: @escaping @MainActor () async throws -> Void,
        onError: @escaping @MainActor () -> Void
    ) -> Task<Void, any Error> {
        pendingRequests += 1
        return Task { @MainActor in
            defer { self.pendingRequests -= 1 }
            do {
                try await body()
            } catch {
                onError()
                throw error
            }
        }
    }

    /// `runTurnRequest` (`submitChatTurn.ts`): a failed send or edit removes
    /// what its pending action showed, so the transcript scrolls to the end.
    private func runTurnRequest<Reply: Sendable>(
        _ action: PendingAction,
        on store: ChatStore,
        _ request: @escaping @Sendable () async throws -> Reply
    ) async throws {
        store.cachedErrorReason = nil
        store.batch { $0.clientError = nil }
        do {
            try await runPendingAction(action, on: store, request)
        } catch {
            scrollToEnd()
            reportRequestError(error, on: store)
            cache.invalidateChatEntity(chatID)
            throw error
        }
    }

    /// `runPendingAction` (`chatStore.ts:500-541`) with the shared mutation
    /// scope (`queries/chats.ts:2414-2419`): the requests run one at a time
    /// in tap order, and a waiting request is pending. A send's reply names
    /// its result, which ends exactly that send's entry.
    private func runPendingAction<Reply: Sendable>(
        _ action: PendingAction,
        on store: ChatStore,
        _ request: @escaping @Sendable () async throws -> Reply
    ) async throws {
        var actionID = 0
        store.batch { actionID = $0.beginPendingAction(action) }
        let reply: Reply
        do {
            reply = try await serialized(request)
        } catch {
            store.batch { $0.removePending(actionID: actionID) }
            throw error
        }
        if let created = reply as? CreateChatMessageResponse? {
            store.batch { $0.acceptPendingSend(actionID: actionID, reply: created) }
        }
    }

    private func serialized<Reply: Sendable>(_ request: @escaping @Sendable () async throws -> Reply) async throws -> Reply {
        let previous = mutationTail
        let task = Task {
            await previous?.value
            return try await request()
        }
        mutationTail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// `handleRequestError` (`AgentChatPage.tsx:530-553`).
    private func reportRequestError(_ error: any Error, on store: ChatStore) {
        guard let apiError = error as? APIError, case .http(_, let response?, _) = apiError else { return }
        // The request may have invoked a project skill removed elsewhere.
        if let projectID = chat?.projectID { cache.invalidate(.key(.chatProjectSkills(projectID: projectID))) }
        let kind: ChatErrorKind = switch response.kind {
        case "hook_denied": .hookDenied
        case "hook_dispatch_failed": .hookDispatchFailed
        default: .generic
        }
        let reason = ChatDetailError(
            message: errorMessage(error, fallback: L10n.string("composer.error.unexpected")),
            detail: nonEmpty(response.detail?.trimmingCharacters(in: .whitespacesAndNewlines)),
            kind: kind
        )
        store.batch { $0.clientError = reason }
        store.cachedErrorReason = reason
    }

    /// `reportQueuedEditError` (`AgentChatPage.tsx:116-130`).
    private func reportQueuedEditError(_ failureMessage: String, _ request: () async throws -> Void) async throws {
        do {
            try await request()
        } catch {
            let status = (error as? APIError)?.status
            showNotice(
                status == 404 ? L10n.string("composer.error.queuedGone") : errorMessage(error, fallback: failureMessage),
                style: .error
            )
            throw error
        }
    }

    func showNotice(_ text: String, style: CoderToast.Style) {
        notice = CoderToast(style: style, text: text)
    }

    // MARK: Queue

    /// `handleEditQueuedMessage` (`useQueuedMessageEdit.ts`).
    public func editQueued(_ id: Int64) {
        guard let store, queuedMessages.contains(where: { $0.id == id }), target != .queued(rowID: id) else { return }
        let previousMode = mode
        let choice = ComposerTarget.queued(rowID: id)
        mode = .target(choice)
        unappliedEdit = choice
        reconcileTarget()
        Task {
            do {
                try await setQueuedEditing(id, editing: true, on: store)
            } catch {
                if self.mode == .target(choice) { self.mode = previousMode }
            }
            if self.unappliedEdit == choice { self.unappliedEdit = nil }
            self.reconcileTarget()
        }
    }

    private func setQueuedEditing(_ id: Int64, editing: Bool, on store: ChatStore) async throws {
        let service = service
        defer { cache.invalidateChatEntity(chatID) }
        try await runPendingAction(.editQueued(queuedMessageID: id, editing: editing, content: nil), on: store) {
            try await self.reportQueuedEditError(
                L10n.string(editing ? "composer.error.beginQueuedEdit" : "composer.error.cancelEdit")
            ) {
                try await service.editQueued(id, EditChatQueuedMessageRequest(editing: editing))
            }
        }
    }

    /// Closes the composer's edit of the row and discards its typed text
    /// (`AgentChatPage.tsx:663-669`).
    private func closeQueuedEdit(of id: Int64) {
        if target == .queued(rowID: id) { cancelEditInEditor(next: .draft) }
    }

    private func cancelEditInEditor(next: ComposerMode) {
        restoreDraftBeforeEdit()
        mode = next
        reconcileTarget()
    }

    /// `handleCancelEdit` (`AgentChatPage.tsx:685-695`).
    public func cancelEdit() {
        switch target {
        case .queued(let id)?:
            endQueuedEdit(id)
        case .history?:
            if !isViewerNotOwner, let markedID {
                cancelEditInEditor(next: .target(.queued(rowID: markedID)))
            } else {
                cancelEditInEditor(next: .draft)
            }
        case nil:
            cancelEditInEditor(next: .draft)
        }
    }

    public func endQueuedEdit(_ id: Int64) {
        guard let store else { return }
        closeQueuedEdit(of: id)
        Task { try? await setQueuedEditing(id, editing: false, on: store) }
    }

    /// `requestDeleteQueuedMessage` (`AgentChatPage.tsx:572-583`).
    public func deleteQueued(_ id: Int64) async {
        guard let store else { return }
        closeQueuedEdit(of: id)
        let service = service
        do {
            try await runPendingAction(.deleteQueued(queuedMessageID: id), on: store) {
                do {
                    try await service.deleteQueued(id)
                } catch let error as APIError where error.status == 404 {
                    // Delivery or deletion can race this request.
                }
            }
            cache.invalidateChatEntity(chatID)
        } catch {
            showNotice(errorMessage(error, fallback: L10n.string("composer.error.deleteQueued")), style: .error)
        }
    }

    /// `requestPromoteQueuedMessage` (`AgentChatPage.tsx:585-596`).
    public func promoteQueued(_ id: Int64) async {
        guard let store else { return }
        keyboardDismissRequest += 1
        closeQueuedEdit(of: id)
        store.batch { $0.clientError = nil }
        store.cachedErrorReason = nil
        let service = service
        do {
            try await runPendingAction(.promoteQueued(queuedMessageID: id), on: store) {
                try await service.promoteQueued(id)
            }
        } catch {
            reportRequestError(error, on: store)
        }
    }

    /// `handleBeginHistoryEdit` (`AgentChatPage.tsx:697-699`).
    public func editHistoryMessage(_ id: Int64) {
        guard !isPendingRowID(id) else { return }
        mode = .target(.history(messageID: id))
        reconcileTarget()
    }

    // MARK: Interrupt and plan mode

    /// `handleInterrupt` (`AgentChatPage.tsx:555-560`).
    public func interrupt() async {
        guard !isInterruptPending else { return }
        isInterruptPending = true
        defer { isInterruptPending = false }
        _ = try? await service.interrupt()
    }

    /// `handlePlanModeToggle` with `updateChatPlanMode`
    /// (`queries/chats.ts:1811-1861`).
    public func setPlanMode(_ enabled: Bool) async {
        guard enabled != isPlanModeEnabled, !isPlanModePending else { return }
        isPlanModePending = true
        defer { isPlanModePending = false }
        cache.cancelChatListRefetches()
        cache.cancelLoadedChatEntityRefetch(chatID)
        let previous = chat
        setCachedPlanMode(enabled ? .plan : nil)
        do {
            try await service.updateChat(UpdateChatRequest(planMode: enabled ? "plan" : ""))
        } catch {
            cache.invalidateChatListQueries()
            if let previous {
                cache.updateInfiniteChatsCache { chats in
                    chats.map { chat in
                        guard chat.id == previous.id else { return chat }
                        var restored = chat
                        restored.planMode = previous.planMode
                        return restored
                    }
                }
                cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { _ in previous }
            }
            showNotice(errorMessage(error, fallback: L10n.string("composer.error.planMode")), style: .error)
        }
    }

    /// `setCachedChatPlanMode` (`AgentChatPage.tsx:376-388`).
    private func setCachedPlanMode(_ planMode: ChatPlanMode?) {
        let chatID = chatID
        cache.updateInfiniteChatsCache { chats in
            chats.map { chat in
                guard chat.id == chatID else { return chat }
                var updated = chat
                updated.planMode = planMode
                return updated
            }
        }
        cache.setData(.chatEntity(chatID: chatID), as: Chat.self) { chat in
            chat.map { var updated = $0; updated.planMode = planMode; return updated }
        }
    }
}

// MARK: - Supporting types

struct EditorContent: Hashable, Sendable {
    var text: String
    var chips: [ComposerChip]
}

/// `LoadedTarget.base` and `.savedEdit` of a queued row
/// (`useConversationEditingState.ts:29-38`).
private struct LoadedQueuedEdit {
    var base: String
    var savedEdit: EditorContent?
}

private struct DraftBeforeEdit {
    var content: EditorContent
    var typedDuringRequest: EditorContent?
}

private struct RequestInFlight {
    var content: EditorContent
    var target: ComposerTarget?
    var loadedTarget: ComposerTarget?
    var loadedQueuedEdit: LoadedQueuedEdit?
    var loadedContent: EditorContent
    var editAttachments: [ComposerAttachment]
    var submittedAttachmentIDs: Set<UUID>
}

struct ComposerTurn {
    var message: String
    var chips: [ComposerChip] = []
    var attachments: [ComposerAttachment] = []
    var target: ComposerTarget?
    var busyBehavior: ChatBusyBehavior?
    var clearPlanMode = false
}

/// `submitTurn` started no request: another submission was in flight, the
/// chat's models or messages had not loaded, or the turn was empty.
struct SubmissionNotStartedError: Error {}

private func hasContent(_ content: EditorContent) -> Bool {
    !content.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !content.chips.isEmpty
}

/// `restoredDraft` (`useConversationEditingState.ts`): a failed request's
/// text comes back above what was typed meanwhile.
func restoredDraft(failed: EditorContent, typed: EditorContent) -> EditorContent {
    guard hasContent(typed) else { return failed }
    return EditorContent(text: "\(failed.text)\n\n\(typed.text)", chips: failed.chips + typed.chips)
}

/// `resolveEditModelConfigID` (`submitChatTurn.ts:106-136`).
func resolveEditModelConfigID(picker: String?, original: String?, options: [ModelSelectorOption]) -> String? {
    guard let picker else { return nil }
    let originalIsSelectable = original.map { id in options.contains { $0.id == id } } ?? false
    let originalIsUnavailable = isUnavailableHistoricalModelID(original, options: options)
    // Use the picker fallback for an unavailable historical model. Override
    // a selectable model only after the user changes it.
    if originalIsUnavailable || (originalIsSelectable && picker != original) { return picker }
    return nil
}
