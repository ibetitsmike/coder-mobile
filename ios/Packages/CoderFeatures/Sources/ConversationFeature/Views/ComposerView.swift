import CoderModels
import DesignKit
import SwiftUI

/// The conversation composer (docs/10 screen 10, docs/07 section 3).
struct ComposerView: View {
    @Bindable var model: ComposerModel
    /// The bottom of the host's own top bar in global coordinates, which
    /// the "/" menu stays below.
    var hostBarBottom: CGFloat?
    /// The host's own views above the composer at the bottom of the
    /// screen, which share its room.
    var heightAbove: CGFloat = 0
    /// While the message field has the focus, the least height that shows a line of it with the controls.
    var typingHeight: Binding<CGFloat?> = .constant(nil)
    @State private var isFocused = false
    @State private var selection: Range<Int>?
    @State private var showsFileImporter = false
    @State private var showsPhotoPicker = false
    @State private var showsCamera = false
    @State private var showsWorkspacePicker = false
    @State private var mcpManageTarget: MCPManageTarget?
    @Environment(\.mcpConnectionsPage) private var mcpConnectionsPage
    @State private var composerWidth: CGFloat = 0
    @State private var composerHeight: CGFloat = 0
    @State private var textHeight: CGFloat = 0
    @State private var screenRoom: ScreenRoom?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.shellLayout) private var layout

    nonisolated static let oneRowWidth: CGFloat = 600
    /// The web tucks the setup notice behind the composer's top edge.
    static let setupNoticeOverlap: CGFloat = 26
    private static let textID = "composer-text"
    /// Kept clear below the top bars, as the "/" menu keeps.
    nonisolated static let roomMargin: CGFloat = 8

    /// The limits come from these heights and change them again. Without the rounding, the last
    /// bits of a height never settle, and the screen lays out forever.
    nonisolated static func settled(_ height: CGFloat) -> CGFloat { (height * 64).rounded() / 64 }

    /// How tall the composer may be between `top` and `bottom`, and its
    /// text: what is left once the rest of the composer, its strips and
    /// controls, has its height. The rest is the measured composer minus
    /// its text, so the limit holds still as the text grows into it.
    nonisolated static func roomLimits(
        top: CGFloat, bottom: CGFloat, composerHeight: CGFloat, textHeight: CGFloat
    ) -> (composer: CGFloat, text: CGFloat) {
        let composer = bottom - top - roomMargin
        return (composer, composer - (composerHeight - textHeight))
    }

    /// The same for a text of any length, or a card that gives way to it would come and go.
    /// On one row the controls are taller than a line.
    nonisolated static func typingHeight(
        composerHeight: CGFloat, textHeight: CGFloat, line: CGFloat, isOneRow: Bool
    ) -> CGFloat {
        min(composerHeight, composerHeight - textHeight + (isOneRow ? max(line, CoderMetrics.touchTarget) : line))
    }

    /// Whether a card above the composer leaves the message field `typingHeight`.
    nonisolated static func fitsCard(_ card: CGFloat, room: CGFloat, typingHeight: CGFloat?) -> Bool {
        guard let typingHeight else { return true }
        return card + typingHeight + roomMargin <= room
    }

    private var focusedTypingHeight: CGFloat? {
        guard isFocused else { return nil }
        return bottomPadding + Self.typingHeight(
            composerHeight: composerHeight, textHeight: textHeight,
            line: ceil(ComposerUITextView.bodyFont().lineHeight), isOneRow: isOneRow
        )
    }

    private var isRegular: Bool { layout == .regular }

    private var barInset: CGFloat? {
        isRegular && isFocused ? screenRoom?.shortcutsBarInset : nil
    }

    /// Count the home indicator toward the resting gap, not in addition to it.
    nonisolated static func bottomPadding(homeIndicatorInset: CGFloat, keyboardUp: Bool) -> CGFloat {
        keyboardUp ? 8 : min(8, 16 - homeIndicatorInset)
    }

    private var bottomPadding: CGFloat {
        guard isRegular else { return 4 }
        return Self.bottomPadding(
            homeIndicatorInset: screenRoom?.homeIndicatorInset ?? 0,
            keyboardUp: screenRoom?.shortcutsBarInset != nil || SoftwareKeyboard.shared.isShown
        )
    }

    private var isOneRow: Bool {
        !isRegular && composerWidth >= Self.oneRowWidth && !typeSize.isAccessibilitySize
    }

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.Composer")
#endif
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.queuePermissionError {
                ErrorAlertView(content: error, retry: .init(isFetching: model.isQueuePermissionFetching) {
                    Task { await model.loadQueuePermission() }
                })
            }
            ProjectSkillActions(actions: model.projectActions, onInvoke: model.invokeProjectAction)
                .padding(.horizontal, 4)
            VStack(spacing: -Self.setupNoticeOverlap) {
                if let notice = model.setupNotice {
                    AgentSetupNoticeView(notice: notice, setup: model.setup, organizationName: model.organizationName, overlap: Self.setupNoticeOverlap)
                }
                card
            }
            if model.isOffline {
                Text(L10n.string("composer.offline"))
                    .font(CoderTextStyle.body.font(size: 12))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            if model.showsAPIKeysHelp {
                APIKeysHelpLine()
                    .padding(.horizontal, 12)
            }
        }
        .padding(.horizontal, isRegular ? 16 : 10)
        .preference(key: ComposerBarInset.self, value: barInset)
        .background {
            // Keep Command-period available even when a draft replaces Stop with Send.
            if isRegular, model.isBusy {
                Button(L10n.string("composer.stop")) { Task { await model.interrupt() } }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(model.isInterruptPending || model.isViewerNotOwner || model.isArchived)
                    .opacity(0)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { Self.settled($0.size.height) } action: { composerHeight = $0 }
        // With too little room even for one line of text, as in landscape
        // with the keyboard up, the composer scrolls instead of pushing the
        // screen up under the bars, its text and the controls below first.
        .scrollsPast(limits?.composer, keepingInView: Self.textID)
        .padding(.bottom, bottomPadding)
        // The scroll view draws outside its bounds but cannot receive
        // taps there. Keep the menu outside it, as in NewChatView.
        .slashMenu(model.slashMenu, hostBarBottom: hostBarBottom, horizontalPadding: 10, onSelect: model.selectSlashItem)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { composerWidth = $0 }
        .background { ScreenRoomProbe { screenRoom = $0 } }
        // The design's thread ends above the composer; nothing scrolls
        // beneath it.
        .background(CoderColor.surfacePrimary.ignoresSafeArea(edges: .bottom))
        .attachmentPickers(showsFiles: $showsFileImporter, showsPhotos: $showsPhotoPicker, showsCamera: $showsCamera, attach: attachHandler)
        .sheet(isPresented: $showsWorkspacePicker) {
            ComposerWorkspacePicker(model: model)
        }
        .mcpConnectionsSheet($mcpManageTarget, page: mcpConnectionsPage)
        .task { await model.dictation.checkSupport() }
        .task { await model.setup.observe() }
        .task(id: model.queuePermissionRequest) { await model.loadQueuePermission() }
        .onChange(of: model.target, initial: true) { model.reconcileTarget() }
        .onChange(of: model.loadedTarget) {
            if model.loadedTarget != nil { isFocused = true }
        }
        .onChange(of: model.focusRequest) { isFocused = true }
        .onChange(of: model.blurRequest) { isFocused = false }
        .onAppear { _ = SoftwareKeyboard.shared }
        .onChange(of: model.keyboardDismissRequest) {
            if SoftwareKeyboard.shared.isShown { isFocused = false }
        }
        .onChange(of: isFocused) {
            if !isFocused { model.dismissSlashMenu() }
        }
        .onChange(of: focusedTypingHeight, initial: true) { typingHeight.wrappedValue = focusedTypingHeight }
        .onDisappear { typingHeight.wrappedValue = nil }
        .modifier(SlashTriggerTracking(model: model, selection: selection))
        .modifier(ProjectActionsForegroundRefetch(host: model))
    }

    private var keyboardHint: String {
        guard isRegular, !SoftwareKeyboard.shared.isShown else { return "" }
        let send = L10n.string(model.sendShortcut == .modifierEnter ? "composer.keys.shiftSend" : "composer.keys.returnSend")
        return model.isBusy ? send + ". " + L10n.string("composer.keys.stop") : send
    }

    private var attachHandler: AttachHandler { AttachHandler(model) }

    private var hasBanners: Bool {
        !model.queuedMessages.isEmpty || model.isEditingMessage || !model.attachments.isEmpty || !model.chips.isEmpty
            || (model.dictation.error != nil && !model.dictation.isRecording) || model.hiddenCharactersNotice != nil
    }

    /// A capsule on one row, as the brief draws it; banners above the row
    /// need the rounded card.
    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isRegular ? 18 : (isOneRow && !hasBanners ? 29 : 26), style: .continuous)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasBanners {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.queuedMessages.isEmpty {
                        QueuedMessagesView(
                            model: model,
                            showsReturnHint: isRegular && !SoftwareKeyboard.shared.isShown && model.sendShortcut != .modifierEnter
                        )
                    }
                    if model.isEditingMessage {
                        editBanner
                    }
                    if !model.attachments.isEmpty || !model.chips.isEmpty {
                        AttachmentStrip(model: model) { selection }
                    }
                    if let error = model.dictation.error, !model.dictation.isRecording {
                        DictationErrorView(error: error)
                    }
                    if let notice = model.hiddenCharactersNotice {
                        InvisibleUnicodeWarning(text: notice)
                    }
                }
                .padding(.leading, isOneRow ? 8 : 0)
            }
            let mcpMenu = ComposerMCPMenu(model: model, manageTarget: mcpConnectionsPage == nil ? nil : $mcpManageTarget)
            ComposerRowLayout(isOneRow: isOneRow) {
                ComposerPlusMenu(mcp: mcpMenu) { plusActions }
                    .layoutValue(key: ComposerSlot.self, value: .leading)
                ComposerTextView(
                    text: $model.text,
                    selection: $selection,
                    caretRequest: model.caretRequest,
                    undoableEdit: model.undoableEdit,
                    onUndoChips: { model.chips = $0 },
                    isFocused: $isFocused,
                    placeholder: placeholder,
                    isDisabled: model.isTextDisabled,
                    accessibilityLabel: L10n.string("composer.accessibilityLabel"),
                    accessibilityHint: keyboardHint,
                    maximumLines: isRegular ? 8 : 6,
                    maximumHeight: limits?.text,
                    minimumHeight: isRegular ? 72 : 0,
                    paste: model.isInputDisabled ? nil : ComposerPasteTarget(acceptsFile: model.acceptsAttachment(mediaType:), attach: attachHandler),
                    sendShortcut: model.sendShortcut,
                    recallsPrompts: true,
                    onKey: handleKey
                )
                    .onGeometryChange(for: CGFloat.self) { Self.settled($0.size.height) } action: { textHeight = $0 }
                    .id(Self.textID)
                    .overlay(alignment: .topLeading) {
                        if model.text.isEmpty {
                            Text(placeholder)
                                .font(CoderTextStyle.body.font)
                                .foregroundStyle(Color(uiColor: .placeholderText))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(CoderColor.contentPrimary)
                    .padding(.leading, isOneRow ? 4 : 0)
                    .layoutValue(key: ComposerSlot.self, value: .text)
                if model.isPlanModeEnabled {
                    PlanFirstChip(isPending: model.isPlanModePending) {
                        Task { await model.setPlanMode(false) }
                    }
                    .disabled(model.isOffline)
                    .layoutValue(key: ComposerSlot.self, value: chipSlot)
                    .layoutValue(key: ComposerWraps.self, value: isRegular)
                }
                ComposerModelChip(
                    options: model.modelOptions,
                    recentIDs: model.recentModelIDs,
                    selectedID: model.selectedModelID,
                    reasoningEffort: model.reasoningEffort,
                    placeholder: model.modelPlaceholder,
                    isLoading: model.isModelCatalogLoading,
                    isDisabled: model.isInputDisabled,
                    onSelect: model.selectModel,
                    onSelectEffort: model.selectReasoningEffort,
                    isOffline: model.isOffline
                )
                .layoutValue(key: ComposerSlot.self, value: chipSlot)
                .layoutValue(key: ComposerWraps.self, value: true)
                if let mcpMenu, !isRegular || mcpMenu.activeCount > 0 {
                    mcpMenu.chip
                        .layoutValue(key: ComposerSlot.self, value: chipSlot)
                        // The servers that are on always show; "Add MCPs" only with room.
                        .layoutValue(key: ComposerDrops.self, value: mcpMenu.activeCount == 0)
                        .layoutValue(key: ComposerNarrows.self, value: mcpMenu.activeCount > 0)
                        .layoutValue(key: ComposerWraps.self, value: mcpMenu.activeCount > 0)
                }
                Group {
                    if model.dictation.isRecording {
                        DictationLevelView(dictation: model.dictation)
                    } else {
                        ContextUsageButton(model: model)
                    }
                }
                .layoutValue(key: ComposerSlot.self, value: .trailing)
                if model.dictation.isSupported {
                    DictationButton(
                        dictation: model.dictation,
                        isDisabled: model.isInputDisabled,
                        start: model.startDictation,
                        accept: model.acceptDictation,
                        cancel: model.cancelDictation,
                        openVoiceMode: openVoiceMode
                    )
                    .layoutValue(key: ComposerSlot.self, value: .trailing)
                }
                PrimaryActionButton(model: model)
                    .layoutValue(key: ComposerSlot.self, value: .trailing)
            }
        }
        .padding(isOneRow && !hasBanners
            ? EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8)
            : EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 10))
        .composerSurface(shape: cardShape, isFocused: isFocused, isDropTarget: model.isFileDropTargeted)
        .composerDropDestination(isEnabled: !model.isInputDisabled, isTargeted: $model.isFileDropTargeted, attach: attachHandler)
    }

    /// Below the host's own top bar as well as the system bars, and below
    /// what the host shows above the composer.
    private var limits: (composer: CGFloat, text: CGFloat)? {
        guard let screenRoom else { return nil }
        return Self.roomLimits(
            top: max(screenRoom.top, hostBarBottom ?? screenRoom.top) + heightAbove, bottom: screenRoom.bottom - bottomPadding,
            composerHeight: composerHeight, textHeight: textHeight
        )
    }

    /// The chips sit before the text on one row's trailing side, and
    /// lead the controls under the text on two rows.
    private var chipSlot: ComposerSlot { isOneRow ? .trailing : .leading }

    private var placeholder: String {
        L10n.string(model.lineCommentCount > 0 ? "composer.placeholder.lineComment" : "composer.placeholder")
    }

    private var openVoiceMode: (() -> Void)? {
        guard model.offersVoiceMode else { return nil }
        return { model.openVoiceMode() }
    }

    // MARK: Hardware keyboard

    private func handleKey(_ key: ComposerKey, _ modifiers: ComposerKeyModifiers, insertLineBreak: () -> Void) -> Bool {
        if isRegular, key == .escape, !model.isSlashMenuOpen, !model.isEditingMessage, !model.keyContext.isCycling {
            return false
        }
        return model.handleKey(key, modifiers: modifiers, insertNewline: insertLineBreak)
    }

    // MARK: Banners

    private var editBanner: some View {
        let isQueued: Bool = if case .queued? = model.loadedTarget { true } else { false }
        return HStack(spacing: 6) {
            Image(systemName: "pencil")
                .font(.system(size: 12, weight: .medium))
            Text(L10n.string(isQueued ? "composer.editingQueued" : "composer.editingHistory"))
                .coderTextStyle(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.cancelEdit()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: CoderMetrics.touchTarget, height: 32)
            }
            .disabled(model.isSubmissionPending)
            .accessibilityLabel(L10n.string(isQueued && model.isChatPaused ? "queue.cancelEditPaused" : "composer.cancelEditing"))
        }
        .foregroundStyle(CoderColor.warning)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.border).frame(height: 1) }
    }

    // MARK: Bottom row

    @ViewBuilder private var plusActions: some View {
        ComposerAttachmentActions(showsFiles: $showsFileImporter, showsPhotos: $showsPhotoPicker, showsCamera: $showsCamera)
            .disabled(model.isInputDisabled)
        Toggle(isOn: Binding(
            get: { model.isPlanModeEnabled },
            set: { enabled in Task { await model.setPlanMode(enabled) } }
        )) {
            Label(L10n.string("composer.planFirst"), systemImage: "list.bullet.clipboard")
        }
        .disabled(model.isOffline || model.isArchived || model.isViewerNotOwner || model.isPlanModePending)
        if model.canAttachWorkspace {
            Button(L10n.string("composer.attachWorkspace"), systemImage: "desktopcomputer") { showsWorkspacePicker = true }
                .disabled(model.isOffline || model.isWorkspacePending || model.isWorkspaceOptionsLoading)
        }
        if model.offersVoiceMode {
            Button(L10n.string("voice.mode.open"), systemImage: "waveform") { model.openVoiceMode() }
                .disabled(model.isInputDisabled)
        }
    }
}

struct ComposerAttachmentActions: View {
    @Binding var showsFiles: Bool
    @Binding var showsPhotos: Bool
    @Binding var showsCamera: Bool

    var body: some View {
        Section {
            Button(L10n.string("composer.attach.files"), systemImage: "paperclip") { showsFiles = true }
            Button(L10n.string("composer.attach.photos"), systemImage: "photo.on.rectangle") { showsPhotos = true }
            if CameraPicker.isAvailable {
                Button(L10n.string("composer.attach.camera"), systemImage: "camera") { showsCamera = true }
            }
        }
    }
}

/// How full the context is, as the web's bar shows it, with a marker at the
/// compaction point.
private struct ContextMeter: View {
    let percent: Double?
    let compactionPercent: Double?
    let color: Color
    /// Keeps some fill to carry the color when little or nothing is used.
    let needsAttention: Bool
    @ScaledMetric(relativeTo: .body) private var scaledWidth = ComposerMetrics.contextMeter

    var body: some View {
        let width = min(scaledWidth, ComposerMetrics.contextMeter * ComposerMetrics.maxGlyphScale)
        let scale = width / ComposerMetrics.contextMeter
        let track = RoundedRectangle(cornerRadius: 2 * scale)
        let used = min(max(percent ?? 0, 0), 100)
        ZStack(alignment: .leading) {
            track.fill(CoderColor.borderSecondary)
            if used > 0 || needsAttention {
                track.fill(color).frame(width: max(4 * scale, width * used / 100))
            }
        }
        .frame(width: width, height: 8 * scale)
        .overlay(alignment: .leading) {
            if let compactionPercent {
                Rectangle().fill(CoderColor.contentPrimary)
                    .frame(width: 2, height: 12 * scale)
                    .offset(x: width * min(max(compactionPercent, 0), 100) / 100 - 1)
            }
        }
    }
}

struct ContextUsageButton: View {
    @Bindable var model: ComposerModel
    /// False in the read-only composer.
    var allowsManagingServers = true
    @State private var showsDetails = false
    @State private var page: ContextSheetPage = .context
    @State private var detent: PresentationDetent = .medium
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let usage = model.contextUsage
        let percent = usage.flatMap(contextUsagePercent)
        let label = contextUsagePercentLabel(percent)
        let compaction = model.contextCompactionPercent
        let level = contextUsageLevel(percentUsed: percent, compactionPercent: compaction)
        let description = contextUsageAccessibilityLabel(usage, percentLabel: label, notes: model.pinnedContextNotes)
        return Button {
            page = .context
            showsDetails = true
        } label: {
            // The fill's color also stands for the web's attention glyph; the
            // button's label carries the note.
            let tone = model.pinnedContextTone
            ContextMeter(
                percent: percent, compactionPercent: compaction,
                color: max(level, tone?.level ?? .normal).color, needsAttention: tone != nil
            )
            .frame(minHeight: ComposerMetrics.roundButton)
            .contentShape(Rectangle().inset(by: -(CoderMetrics.touchTarget - ComposerMetrics.roundButton) / 2))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityValue(level == .destructive ? L10n.string("composer.context.nearlyFull") : "")
        .fixedSize()
        .onChange(of: showsDetails) {
            if showsDetails { detent = typeSize.isAccessibilitySize ? .large : .medium }
        }
        .popover(isPresented: $showsDetails) {
            ContextSheet(model: model, allowsManagingServers: allowsManagingServers, page: page)
                .modifier(ContextSheetPresentation(isRegular: sizeClass == .regular, detent: $detent))
#if DEBUG
                .onAppear { Self.didOpenForHarness = true }
#endif
        }
#if DEBUG
        .task {
            // Presented before the iPad's split view settles, the sheet
            // never shows.
            try? await Task.sleep(for: .milliseconds(600))
            openForHarness()
        }
#endif
    }

#if DEBUG
    /// `-CoderContextSheet <page>` opens the sheet on that page once.
    private func openForHarness() {
        guard !Self.didOpenForHarness,
              let raw = UserDefaults.standard.string(forKey: "CoderContextSheet"),
              let page = ContextSheetPage(rawValue: raw) else { return }
        self.page = page
        showsDetails = true
    }

    @MainActor private static var didOpenForHarness = false
#endif
}

private struct ContextSheetPresentation: ViewModifier {
    let isRegular: Bool
    @Binding var detent: PresentationDetent

    func body(content: Content) -> some View {
        if isRegular {
            content.frame(idealWidth: 440, idealHeight: 540)
        } else {
            content
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Send and stop

/// The 34 pt white circle: send arrow or stop square (`AgentChatInput.tsx:948-967`).
private struct PrimaryActionButton: View {
    @Bindable var model: ComposerModel

    var body: some View {
        switch model.primaryAction {
        case .send where model.dictation.isRecording:
            DictationAcceptButton(accept: model.acceptDictation)
        case .stop:
            Button {
                Task { await model.interrupt() }
            } label: {
                Image(systemName: "stop.fill").font(.system(size: 12, weight: .bold))
                    .composerRoundButton(prominent: true)
            }
            .buttonStyle(.plain)
            .disabled(!model.isPrimaryActionEnabled)
            .opacity(model.isPrimaryActionEnabled ? 1 : 0.4)
            .accessibilityLabel(L10n.string(isInterrupting ? "composer.interrupting" : "composer.stop"))
        case .send:
            if model.offersSendAfterTurn && model.canSend {
                Menu {
                    Button(L10n.string("composer.sendDuringTurn")) { send(nil) }
                    Button(L10n.string("composer.sendAfterTurn")) { send(.queue) }
                } label: {
                    sendLabel
                } primaryAction: {
                    send(nil)
                }
                .accessibilityLabel(L10n.string("composer.sendDuringTurn"))
            } else {
                Button {
                    send(nil)
                } label: {
                    sendLabel
                }
                .buttonStyle(.plain)
                .disabled(!model.isPrimaryActionEnabled)
                .accessibilityLabel(L10n.string(model.isEditingMessage ? "composer.saveEdit" : "composer.send"))
            }
        }
    }

    private var isInterrupting: Bool {
        model.isInterruptPending || model.store?.chatStatus == .interrupting
    }

    private var sendLabel: some View {
        Group {
            if model.isSubmissionPending {
                ProgressView().tint(CoderColor.contentInvert)
            } else {
                Image(systemName: model.isEditingMessage ? "checkmark" : "arrow.up")
            }
        }
        .composerRoundButton(prominent: true)
        .opacity(model.isPrimaryActionEnabled ? 1 : 0.32)
        .hoverEffect(.highlight)
    }

    private func send(_ busyBehavior: ChatBusyBehavior?) {
        model.submit(busyBehavior: busyBehavior)
    }
}

// MARK: - Model and effort

/// The model chip: the selected model's name and effort bars, and the
/// searchable model picker with the Effort block (composer brief SPEC 4
/// and 6, DECISIONS D91). While the catalog loads it is a placeholder of
/// fixed width.
struct ComposerModelChip: View {
    let options: [ModelSelectorOption]
    var recentIDs: [String] = []
    let selectedID: String
    let reasoningEffort: String?
    let placeholder: ModelSelectorPlaceholder
    let isLoading: Bool
    let isDisabled: Bool
    let onSelect: (String) -> Void
    let onSelectEffort: (String) -> Void
    /// A static chip with no picker (`ReadOnlyChatComposer.tsx:145-159`).
    var isReadOnly = false
    var isOffline = false
    /// The most lines the name takes at accessibility sizes.
    var accessibilityNameLines = 2

    /// Keep about five characters of the name beside the effort before
    /// moving controls to another row (DECISIONS P13).
    static let minimumNameWidth: CGFloat = 60
    /// The most the name takes on one row: the brief's 220 pt chip cap less
    /// the padding and the chevron.
    static let maximumNameWidth: CGFloat = 185
    private static let loadingWidth: CGFloat = 96

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var nameMinimum = Self.minimumNameWidth
    @ScaledMetric(relativeTo: .subheadline) private var nameMaximum = Self.maximumNameWidth

    private var selected: ModelSelectorOption? { options.first { $0.id == selectedID } }
    private var title: String { selected?.displayName ?? placeholderText }
    private var effort: ModelChipEffort? { ModelChipEffort(option: selected, reasoningEffort: reasoningEffort) }

    /// At accessibility sizes the conversation chip wraps under the
    /// controls to give its two-line name room. New chat keeps one name
    /// line and can shrink beside the controls without growing taller.
    private var nameLimits: ComposerShrinkLimits {
        let floor = typeSize.isAccessibilitySize && accessibilityNameLines > 1 ? nameMaximum : nameMinimum
        return ComposerShrinkLimits(floor: floor, minimum: floor, maximum: nameMaximum)
    }

    var body: some View {
        chip.layoutValue(key: ComposerShrinks.self, value: nameLimits)
    }

    @ViewBuilder private var chip: some View {
        if isLoading && options.isEmpty && !isOffline {
            Capsule()
                .fill(CoderColor.contentPrimary.opacity(0.08))
                .frame(width: Self.loadingWidth, height: ComposerMetrics.chipHeight)
                .accessibilityElement()
                .accessibilityLabel(L10n.string("model.loading"))
        } else if isReadOnly {
            ModelChipLabel(title: title, effort: effort, showsChevron: false, accessibilityNameLines: accessibilityNameLines)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.string("model.chip"))
                .accessibilityValue(ModelChipLabel.accessibilityValue(title: title, effort: effort))
        } else {
            ModelPicker(
                options: options,
                recentIDs: recentIDs,
                selectedID: selectedID,
                efforts: selected?.reasoningEfforts ?? [],
                reasoningEffort: reasoningEffort,
                isDisabled: isDisabled || options.isEmpty,
                onSelect: onSelect,
                onSelectEffort: onSelectEffort
            ) {
                ModelChipLabel(title: title, effort: effort, accessibilityNameLines: accessibilityNameLines)
                    .opacity(isDisabled || options.isEmpty ? 0.5 : 1)
            }
            .accessibilityLabel(L10n.string("model.chip"))
            .accessibilityValue(ModelChipLabel.accessibilityValue(title: title, effort: effort))
        }
    }

    private var placeholderText: String {
        if isOffline && options.isEmpty { return L10n.string("model.notLoaded") }
        return switch placeholder {
        case .selectModel: L10n.string("model.select")
        case .loadingModels: L10n.string("model.loading")
        case .configureAPIKeys: L10n.string("model.configureKeys")
        case .noModelsAvailable: L10n.string("model.noneAvailable")
        case .noModelsConfigured: L10n.string("model.noneConfigured")
        }
    }
}

/// Shown only while "Plan first" is on: an icon chip that turns it off
/// (composer brief SPEC 4). Turning it on stays in the plus menu.
struct PlanFirstChip: View {
    var isPending = false
    let turnOff: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var scaledSize = ComposerMetrics.chipHeight

    /// An icon chip, so it stops growing with the other glyphs.
    private var size: CGFloat { min(scaledSize, ComposerMetrics.chipHeight * ComposerMetrics.maxGlyphScale) }

    var body: some View {
        Button(action: turnOff) {
            Image(systemName: "list.bullet")
                .font(.system(size: 14 * size / ComposerMetrics.chipHeight, weight: .semibold))
                .foregroundStyle(CoderColor.contentInvert)
                .frame(width: size, height: size)
                .background(CoderColor.surfaceInvertPrimary, in: Circle())
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .disabled(isPending)
        .accessibilityLabel(L10n.string("composer.planFirst"))
        .accessibilityValue(L10n.string("composer.planFirst.on"))
        .accessibilityHint(L10n.string("composer.disablePlanMode"))
    }
}

// MARK: - Context usage

/// The indicator's accessible name with the pinned context's notes
/// appended (`ContextUsageIndicator.tsx:426-438`).
func contextUsageAccessibilityLabel(_ usage: ContextUsage?, percentLabel: String, notes: [String]) -> String {
    let status = notes.isEmpty ? "" : " " + notes.joined(separator: " ")
    guard let usage, usage.usedTokens != nil, usage.contextLimitTokens != nil else {
        return notes.isEmpty ? L10n.string("composer.context.title") : L10n.string("composer.context.accessibilityStatus") + status
    }
    return L10n.format(
        usage.estimated == true ? "composer.context.accessibilityEstimated" : "composer.context.accessibility",
        percentLabel,
        formatTokenCountCompact(usage.usedTokens),
        formatTokenCountCompact(usage.contextLimitTokens)
    ) + status
}

extension PinnedContextTone {
    var level: ContextUsageLevel {
        switch self {
        case .warning: .warning
        case .error: .destructive
        }
    }
}

extension ContextUsageLevel {
    /// `getIndicatorToneClassName` (`ContextUsageIndicator.tsx:122-136`).
    var color: Color {
        switch self {
        case .normal: CoderColor.contentSecondary
        case .warning: CoderColor.warning
        case .destructive: CoderColor.destructive
        }
    }
}
