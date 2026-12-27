import CoderModels
import DesignKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The conversation composer (docs/10 screen 10, docs/07 section 3).
struct ComposerView: View {
    @Bindable var model: ComposerModel
    /// The bottom of the host's own top bar in global coordinates, which
    /// the "/" menu stays below.
    var hostBarBottom: CGFloat?
    /// The host's own views above the composer at the bottom of the
    /// screen, which share its room.
    var heightAbove: CGFloat = 0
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
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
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
            || (model.dictation.error != nil && !model.dictation.isRecording) || model.invisibleCharacterCount > 0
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
                    if model.invisibleCharacterCount > 0 {
                        InvisibleUnicodeWarning(count: model.invisibleCharacterCount)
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
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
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

// MARK: - Attaching

/// How a picker, paste or drop hands a composer a file.
struct AttachHandler {
    /// A file with its bytes in hand: its name, media type, byte size,
    /// optional thumbnail, a `text/plain` file's text, and the loader that
    /// reads (and may shrink) its bytes.
    var attach: (
        _ name: String,
        _ mediaType: String,
        _ size: Int,
        _ previewData: Data?,
        _ textContent: String?,
        _ load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes
    ) -> Void
    /// An image whose bytes, conversion or thumbnail are still being made
    /// off the main thread.
    var attachPreparing: (
        _ name: String,
        _ mediaType: String,
        _ prepare: @escaping @Sendable () async -> PreparedAttachment?
    ) -> Void
}

extension AttachHandler {
    @MainActor init(_ model: ComposerModel) {
        self.init(
            attach: { [model] name, mediaType, size, preview, text, load in
                model.attach(name: name, mediaType: mediaType, size: size, previewData: preview, textContent: text, load: load)
            },
            attachPreparing: { [model] name, mediaType, prepare in
                model.attach(name: name, mediaType: mediaType, preparing: prepare)
            }
        )
    }
}

/// Hands a file's bytes to a composer, with its thumbnail or text. An
/// image's thumbnail is drawn off the main thread: 15 to 86 ms for a
/// camera photo.
func handAttachment(_ data: Data, name: String, mediaType: String, to handler: AttachHandler) {
    guard isRasterImageMediaType(mediaType) else {
        handler.attach(name, mediaType, data.count, nil, composerTextContent(data, mediaType: mediaType), imageLoader(data, mediaType: mediaType))
        return
    }
    handler.attachPreparing(name, mediaType) { await preparedImage(data, mediaType: mediaType) }
}

/// Hands a pasted or dropped file over as the Photos picker does: an image
/// whose type is not on the attachment allowlist goes up as JPEG.
func handIncomingFile(_ data: Data, name: String, mediaType: String, to handler: AttachHandler) {
    guard uploadsAsJPEG(mediaType) else {
        handAttachment(data, name: name, mediaType: mediaType, to: handler)
        return
    }
    handler.attachPreparing(renamed(name, forMediaType: "image/jpeg"), "image/jpeg") { await preparedJPEG(data) }
}

/// HEIC and other camera formats are not on the attachment allowlist, so
/// they go up as JPEG.
func uploadsAsJPEG(_ mediaType: String) -> Bool {
    isRasterImageMediaType(mediaType) && !isChatAttachmentMediaType(mediaType)
}

/// An image converted to JPEG with its thumbnail, made off the main thread.
func preparedJPEG(_ data: Data) async -> PreparedAttachment? {
    guard let jpeg = await Task.detached(priority: .userInitiated, operation: { ImageResizer.jpeg(data) }).value
    else { return nil }
    return await preparedImage(jpeg, mediaType: "image/jpeg")
}

/// The thumbnail of an image and its loader, made off the main thread.
func preparedImage(_ data: Data, mediaType: String) async -> PreparedAttachment {
    await Task.detached(priority: .userInitiated) {
#if DEBUG
        let preview = StreamPerfSpans.measure("attach.thumbnail") { ImageResizer.thumbnail(data) }
#else
        let preview = ImageResizer.thumbnail(data)
#endif
        return PreparedAttachment(data: data, previewData: preview, load: imageLoader(data, mediaType: mediaType))
    }.value
}

/// Reads `data`, shrinking a raster image to the budget when one is given.
private func imageLoader(_ data: Data, mediaType: String) -> @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes {
    { budget in
        guard let budget else { return AttachmentBytes(data: data) }
        return ImageResizer.shrink(data, mediaType: mediaType, toFit: budget) ?? AttachmentBytes(data: data)
    }
}

/// A file's bytes without holding them in memory: workspace files have no
/// size cap. They map a private copy, since a mapped file another app
/// shortens would crash this one. The copy is free on the same volume, and
/// its bytes stay readable after the removal.
nonisolated func mappedCopy(of url: URL) throws -> Data {
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.copyItem(at: url, to: copy)
    defer { try? FileManager.default.removeItem(at: copy) }
    return try Data(contentsOf: copy, options: .alwaysMapped)
}

/// Access to a picked file for as long as something holds this, which a
/// composer that turns the file down never does.
private final class SecurityScopedAccess: Sendable {
    private let url: URL
    private let isScoped: Bool

    init(_ url: URL) {
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit { if isScoped { url.stopAccessingSecurityScopedResource() } }
}

/// The Files, Photos and Camera pickers of a composer.
private struct AttachmentPickers: ViewModifier {
    @Binding var showsFiles: Bool
    @Binding var showsPhotos: Bool
    @Binding var showsCamera: Bool
    let attach: AttachHandler
    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls { attachFile(at: url) }
            }
            .photosPicker(isPresented: $showsPhotos, selection: $photoItems, matching: .images)
            .onChange(of: photoItems) {
                let items = photoItems
                photoItems = []
                for item in items { attachPhoto(item) }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker { image in
                    showsCamera = false
                    guard let image else { return }
                    attach.attachPreparing("image.jpg", "image/jpeg") {
                        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { image.jpegData(compressionQuality: 0.9) }).value
                        else { return nil }
                        return await preparedImage(jpeg, mediaType: "image/jpeg")
                    }
                }
                .ignoresSafeArea()
            }
    }

    private func attachFile(at url: URL) {
        let access = SecurityScopedAccess(url)
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        let mediaType = values?.contentType?.preferredMIMEType ?? ""
        if !isChatAttachmentMediaType(mediaType), !isRasterImageMediaType(mediaType) {
            attach.attachPreparing(url.lastPathComponent, mediaType) {
                await Task.detached(priority: .userInitiated) {
                    guard let data = withExtendedLifetime(access, { try? mappedCopy(of: url) }) else { return nil }
                    return PreparedAttachment(data: data, previewData: nil) { _ in AttachmentBytes(data: data) }
                }.value
            }
            return
        }
        guard let data = withExtendedLifetime(access, { try? Data(contentsOf: url) }) else { return }
        hand(data, name: url.lastPathComponent, mediaType: mediaType)
    }

    /// The chip shows at once, so several photos keep the order picked,
    /// and the read, any conversion and the thumbnail run off the main
    /// thread.
    private func attachPhoto(_ item: PhotosPickerItem) {
        let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
        let pickedType = type?.preferredMIMEType ?? ""
        // Browsers name a pasted picture "image" too.
        let pickedName = "image.\(type?.preferredFilenameExtension ?? "jpg")"
        let converts = pickedType.isEmpty || uploadsAsJPEG(pickedType)
        let mediaType = converts ? "image/jpeg" : pickedType
        let name = converts ? renamed(pickedName, forMediaType: "image/jpeg") : pickedName
        attach.attachPreparing(name, mediaType) {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
            return converts ? await preparedJPEG(data) : await preparedImage(data, mediaType: mediaType)
        }
    }

    private func hand(_ data: Data, name: String, mediaType: String) {
        handAttachment(data, name: name, mediaType: mediaType, to: attach)
    }
}

extension View {
    func attachmentPickers(
        showsFiles: Binding<Bool>,
        showsPhotos: Binding<Bool>,
        showsCamera: Binding<Bool>,
        attach: AttachHandler
    ) -> some View {
        modifier(AttachmentPickers(showsFiles: showsFiles, showsPhotos: showsPhotos, showsCamera: showsCamera, attach: attach))
    }
}

/// The system camera. Devices without one (the simulator) leave the menu
/// item out.
struct CameraPicker: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Nil when the user cancels.
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onFinish(nil)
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
        } else if isReadOnly && !(isOffline && options.isEmpty) {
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

/// Where a composer control sits in `ComposerRowLayout`.
enum ComposerSlot: LayoutValueKey {
    case leading, text, trailing
    static let defaultValue = ComposerSlot.trailing
}

/// How far a control gives up width when the row is short of it, as the
/// model chip does for a long model name.
struct ComposerShrinkLimits: Equatable {
    /// What it keeps while the text field can still give way.
    var floor: CGFloat
    /// What it keeps when nothing else can.
    var minimum: CGFloat
    /// The most it takes on one row.
    var maximum: CGFloat = ComposerRowWidths.maxShrinkingWidth
}

/// The limits of the part that truncates. The layout adds what the control
/// keeps at no width (padding, the effort, the chevron).
enum ComposerShrinks: LayoutValueKey {
    static let defaultValue: ComposerShrinkLimits? = nil
}

/// A leading control that moves under the row when the controls do not
/// fit even with the model chip at its minimum, last first, at
/// accessibility sizes (composer brief SPEC 10).
enum ComposerWraps: LayoutValueKey {
    static let defaultValue = false
}

/// A control that shows only while every control that shrinks keeps its
/// natural width; otherwise it is left off the row, proposed no width.
/// It neither shrinks nor wraps (DECISIONS D92).
enum ComposerDrops: LayoutValueKey {
    static let defaultValue = false
}

/// A control whose `ViewThatFits` offers narrower forms. They are taken
/// once the controls that shrink are at their minimum and before any
/// control wraps.
enum ComposerNarrows: LayoutValueKey {
    static let defaultValue = false
}

/// The widths of the composer row's controls and text field (pure, so the
/// rules are tested without a view). Only the model chip shrinks (composer
/// brief SPEC 3). On one row it never grows past `maxShrinkingWidth`, and
/// when the row is short it narrows to its floor, then the text field gets
/// less than `preferredTextWidth`, and only then does the chip go below its
/// floor, down to its minimum. On two rows the controls that wrap move,
/// last first, to rows under it while the chip at its minimum still does
/// not fit, after the controls that narrow have taken their narrower forms.
/// Before any of that, the controls that drop leave.
struct ComposerRowWidths: Equatable {
    struct Item: Equatable {
        var width: CGFloat
        var shrinks: ComposerShrinkLimits?
        var wraps = false
        var drops = false
        /// The narrower forms the control offers, widest first.
        var narrowerWidths: [CGFloat] = []
    }

    var leading: [CGFloat]
    var trailing: [CGFloat]
    /// Leading controls moved under the row, in order, packed into rows
    /// of their own.
    var wrapped: [[CGFloat]] = []
    var text: CGFloat
    /// The controls that drop are off the row, and absent from `leading`
    /// and `trailing`.
    var drops = false

    var trailingBelow = false
    var wraps: Bool { trailingBelow || !wrapped.isEmpty }

    static let spacing: CGFloat = ComposerMetrics.spacing
    static let preferredTextWidth: CGFloat = 200
    static let maxShrinkingWidth: CGFloat = 220

    static func span(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0))
    }

    static func resolve(
        total: CGFloat, isOneRow: Bool, hasText: Bool, leading: [Item], trailing: [Item], wrapsTrailing: Bool = false
    ) -> ComposerRowWidths {
        // The controls that drop give way before the shrinking ones go below
        // their natural width.
        if (leading + trailing).contains(where: \.drops) {
            let all = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: leading, trailing: trailing)
            let natural = (leading + trailing).map { naturalWidth($0, isOneRow: isOneRow) }
            let keepsNatural = zip(natural, all.widths.leading + all.widths.trailing).allSatisfy { $0 - $1 < 0.5 }
            if !all.overflows, keepsNatural { return all.widths }
            var widths = resolve(
                total: total, isOneRow: isOneRow, hasText: hasText,
                leading: leading.filter { !$0.drops }, trailing: trailing.filter { !$0.drops }, wrapsTrailing: wrapsTrailing
            )
            widths.drops = true
            return widths
        }
        var (widths, overflows) = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: leading, trailing: trailing)
        let forms = (leading + trailing).map(\.narrowerWidths.count).max() ?? 0
        for form in 0..<forms where overflows {
            func narrowed(_ items: [Item]) -> [Item] {
                items.map { item in
                    guard let width = item.narrowerWidths.prefix(form + 1).last else { return item }
                    var item = item
                    item.width = width
                    return item
                }
            }
            let narrow = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: narrowed(leading), trailing: narrowed(trailing))
            if !narrow.overflows { return narrow.widths }
        }
        guard !isOneRow else { return widths }
        // In New chat, keep MCPs beside the model and move the actions as a group.
        if overflows, wrapsTrailing, !trailing.isEmpty {
            var stacked = resolve(total: total, isOneRow: false, hasText: hasText, leading: leading, trailing: [])
            stacked.trailing = widths.trailing
            stacked.trailingBelow = true
            return stacked
        }
        // Wrap the last wrapping control first, until the row fits.
        var kept = leading
        var moved: [Item] = []
        while overflows, let index = kept.lastIndex(where: \.wraps) {
            moved.insert(kept.remove(at: index), at: 0)
            (widths, overflows) = fit(total: total, isOneRow: false, hasText: hasText, leading: kept, trailing: trailing)
        }
        widths.wrapped = pack(moved, total: total)
        return widths
    }

    /// Fills rows in order; a control alone on a row narrower than itself
    /// gets the row's width, which only the model chip ever needs.
    private static func pack(_ items: [Item], total: CGFloat) -> [[CGFloat]] {
        var rows: [[CGFloat]] = []
        for item in items {
            let width = min(item.width, total)
            if let last = rows.last, span(last + [width]) <= total + 0.5 {
                rows[rows.count - 1].append(width)
            } else {
                rows.append([width])
            }
        }
        return rows
    }

    /// The width before the row is short of any: on one row a shrinking
    /// control is capped at its maximum.
    private static func naturalWidth(_ item: Item, isOneRow: Bool) -> CGFloat {
        guard let shrinks = item.shrinks, isOneRow else { return item.width }
        return min(item.width, shrinks.maximum)
    }

    private static func fit(total: CGFloat, isOneRow: Bool, hasText: Bool, leading: [Item], trailing: [Item]) -> (widths: ComposerRowWidths, overflows: Bool) {
        let items = [leading, trailing]
        var widths = items.map { group in group.map { naturalWidth($0, isOneRow: isOneRow) } }
        func needed(text: CGFloat) -> CGFloat {
            let groups = widths.filter { !$0.isEmpty }
            let controls = groups.reduce(0) { $0 + span($1) }
            if isOneRow { return controls + spacing * CGFloat(groups.count) + text }
            return controls + (groups.count == 2 ? spacing : 0)
        }
        func shrink(to limit: KeyPath<ComposerShrinkLimits, CGFloat>, text: CGFloat) {
            for group in widths.indices {
                for index in widths[group].indices {
                    guard let limits = items[group][index].shrinks else { continue }
                    let overflow = needed(text: text) - total
                    guard overflow > 0 else { return }
                    widths[group][index] -= min(overflow, max(widths[group][index] - limits[keyPath: limit], 0))
                }
            }
        }
        shrink(to: \.floor, text: hasText ? preferredTextWidth : 0)
        shrink(to: \.minimum, text: 0)
        let groups = widths.filter { !$0.isEmpty }
        let text = isOneRow ? max(total - groups.reduce(0) { $0 + span($1) } - spacing * CGFloat(groups.count), 0) : total
        return (ComposerRowWidths(leading: widths[0], trailing: widths[1], text: text), needed(text: 0) > total + 0.5)
    }
}

/// The composer's controls around one text field, either on one row or with
/// the text above them. One layout for both keeps the field, and its focus,
/// when a fold changes the width.
struct ComposerRowLayout: Layout {
    let isOneRow: Bool
    var spacing: CGFloat = ComposerRowWidths.spacing
    var rowSpacing: CGFloat = ComposerMetrics.rowSpacing
    /// Under the text the controls start this far left of it, so the plus
    /// button sits as close to the card's edge as on one row.
    var controlsOutset: CGFloat = 8
    var wrapsTrailing = false

    private struct Parts {
        var leading: [LayoutSubview] = []
        var text: LayoutSubview?
        var trailing: [LayoutSubview] = []

        /// The parts without the controls that drop, and those controls.
        func dropping(_ drops: Bool) -> (shown: Parts, dropped: [LayoutSubview]) {
            guard drops else { return (self, []) }
            var shown = self
            shown.leading = leading.filter { !$0[ComposerDrops.self] }
            shown.trailing = trailing.filter { !$0[ComposerDrops.self] }
            return (shown, (leading + trailing).filter { $0[ComposerDrops.self] })
        }
    }

    private func parts(_ subviews: Subviews) -> Parts {
        var parts = Parts()
        for subview in subviews {
            switch subview[ComposerSlot.self] {
            case .leading: parts.leading.append(subview)
            case .text: parts.text = subview
            case .trailing: parts.trailing.append(subview)
            }
        }
        return parts
    }

    private func controlsHeight(_ views: [LayoutSubview]) -> CGFloat {
        views.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    }

    /// A wrapped row's height at the widths it gets: a model name that
    /// takes two lines there is taller than at its own width.
    private func controlsHeight(_ views: [LayoutSubview], widths: [CGFloat]) -> CGFloat {
        zip(views, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
    }

    private func items(_ views: [LayoutSubview]) -> [ComposerRowWidths.Item] {
        views.map { view in
            let shrinks = view[ComposerShrinks.self].map { name in
                let kept = view.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width
                return ComposerShrinkLimits(floor: kept + name.floor, minimum: kept + name.minimum, maximum: kept + name.maximum)
            }
            let width = view.sizeThatFits(.unspecified).width
            return ComposerRowWidths.Item(
                width: width, shrinks: shrinks, wraps: view[ComposerWraps.self], drops: view[ComposerDrops.self],
                narrowerWidths: view[ComposerNarrows.self] ? narrowerWidths(view, than: width) : []
            )
        }
    }

    /// The widths a `ViewThatFits` takes as it is offered less and less.
    private func narrowerWidths(_ view: LayoutSubview, than width: CGFloat) -> [CGFloat] {
        var widths: [CGFloat] = []
        var last = width
        while last > 1 {
            let next = view.sizeThatFits(ProposedViewSize(width: last - 1, height: nil)).width
            guard next < last, next > 0 else { break }
            widths.append(next)
            last = next
        }
        return widths
    }

    private var outset: CGFloat { isOneRow ? 0 : controlsOutset }

    private func widths(_ parts: Parts, total: CGFloat) -> ComposerRowWidths {
        ComposerRowWidths.resolve(
            total: total + outset, isOneRow: isOneRow, hasText: parts.text != nil,
            leading: items(parts.leading), trailing: items(parts.trailing), wrapsTrailing: wrapsTrailing
        )
    }

    /// The leading controls on the row and the `count` wrapped under it,
    /// the last wrapping ones, as `ComposerRowWidths` moves them.
    private func split(_ leading: [LayoutSubview], count: Int) -> (row: [LayoutSubview], wrapped: [LayoutSubview]) {
        let wrapping = leading.indices.filter { leading[$0][ComposerWraps.self] }.suffix(count)
        return (
            leading.indices.filter { !wrapping.contains($0) }.map { leading[$0] },
            wrapping.map { leading[$0] }
        )
    }

    /// The wrapped views grouped as `ComposerRowWidths` packed them.
    private func wrappedRows(_ views: [LayoutSubview], widths: [[CGFloat]]) -> [[LayoutSubview]] {
        var rest = views[...]
        return widths.map { row in
            let views = Array(rest.prefix(row.count))
            rest = rest.dropFirst(row.count)
            return views
        }
    }

    /// A wrapped workspace can share the last row with the actions.
    private func trailingSpace(_ widths: ComposerRowWidths, parts: Parts, rows: [[LayoutSubview]], total: CGFloat) -> CGFloat {
        guard widths.trailingBelow else { return 0 }
        let height = controlsHeight(parts.trailing)
        if let last = widths.wrapped.last, let views = rows.last,
           ComposerRowWidths.span(last + widths.trailing) <= total + outset {
            return max(0, height - controlsHeight(views, widths: last))
        }
        return rowSpacing + height
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 360
        let widths = widths(parts(subviews), total: total)
        let parts = parts(subviews).dropping(widths.drops).shown
        let (row, wrapped) = split(parts.leading, count: widths.wrapped.joined().count)
        let textHeight = parts.text?.sizeThatFits(ProposedViewSize(width: isOneRow ? widths.text : total, height: nil)).height ?? 0
        let controls = controlsHeight(widths.trailingBelow ? row : row + parts.trailing)
        let rows = wrappedRows(wrapped, widths: widths.wrapped)
        let wrappedHeight = zip(rows, widths.wrapped)
            .reduce(0) { $0 + rowSpacing + controlsHeight($1.0, widths: $1.1) }
        let textRow = parts.text == nil ? 0 : textHeight + rowSpacing
        let height = isOneRow ? max(textHeight, controls) : textRow + controls + wrappedHeight
        return CGSize(width: total, height: height + trailingSpace(widths, parts: parts, rows: rows, total: total))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = widths(parts(subviews), total: bounds.width)
        let (parts, dropped) = parts(subviews).dropping(widths.drops)
        // With no width the control shows nothing (`ComposerDrops`).
        for view in dropped {
            view.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
        }
        let (row, wrapped) = split(parts.leading, count: widths.wrapped.joined().count)
        let textSize = parts.text?.sizeThatFits(ProposedViewSize(width: isOneRow ? widths.text : bounds.width, height: nil)) ?? .zero
        let controls = controlsHeight(widths.trailingBelow ? row : row + parts.trailing)
        let rows = wrappedRows(wrapped, widths: widths.wrapped)
        let wrappedHeight = zip(rows, widths.wrapped).reduce(0) { $0 + rowSpacing + controlsHeight($1.0, widths: $1.1) }

        // Controls share one row under the text, or around it centred while
        // it is a single line; wrapped controls go on a row below.
        let rowMinY = bounds.maxY - controls - wrappedHeight - trailingSpace(widths, parts: parts, rows: rows, total: bounds.width)
        func placeRow(_ views: [LayoutSubview], widths: [CGFloat], from startX: CGFloat, minY: CGFloat, height rowHeight: CGFloat) {
            var x = startX
            for (view, width) in zip(views, widths) {
                let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                view.place(at: CGPoint(x: x, y: minY + (rowHeight - size.height) / 2), proposal: ProposedViewSize(width: width, height: size.height))
                // A truncated name can come out narrower than offered.
                x += min(size.width, width) + spacing
            }
        }
        let leadingX = bounds.minX - outset
        placeRow(row, widths: widths.leading, from: leadingX, minY: rowMinY, height: controls)
        let actionsHeight = widths.trailingBelow ? controlsHeight(parts.trailing) : controls
        placeRow(parts.trailing, widths: widths.trailing, from: bounds.maxX - ComposerRowWidths.span(widths.trailing),
                 minY: widths.trailingBelow ? bounds.maxY - actionsHeight : rowMinY, height: actionsHeight)
        var wrappedY = rowMinY + controls
        for (views, rowWidths) in zip(rows, widths.wrapped) {
            let height = controlsHeight(views, widths: rowWidths)
            placeRow(views, widths: rowWidths, from: leadingX, minY: wrappedY + rowSpacing, height: height)
            wrappedY += rowSpacing + height
        }

        guard let text = parts.text else { return }
        if isOneRow {
            let leadingSpan = ComposerRowWidths.span(widths.leading)
            let leadingWidth = leadingSpan > 0 ? leadingSpan + spacing : 0
            let y = textSize.height < controls ? rowMinY + (controls - textSize.height) / 2 : bounds.minY
            text.place(at: CGPoint(x: bounds.minX + leadingWidth, y: y), proposal: ProposedViewSize(width: widths.text, height: textSize.height))
        } else {
            text.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: textSize.height))
        }
    }
}
