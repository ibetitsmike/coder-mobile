import CoderModels
import DesignKit
import MarkdownKit
import Observation
import os
import SwiftUI
import UIKit

/// What the transcript shows, rebuilt on every model change.
struct TranscriptContent {
    var transcript: ConversationTranscript
    var context: ToolPresentationContext
    var editedMessageID: Int64?
    var isFetchingOlder: Bool
    var hasFetchOlderError: Bool
    var offlineText: String? = nil
    var layout: ShellLayout = .compact
    var repository: URL?
}

/// A transcript as a row view's input. SwiftUI compares a view's inputs on
/// every update, and comparing transcripts walks every row of the history
/// in each view of the live cell. A reference compares in one step, and
/// each derivation is a new reference.
@dynamicMemberLookup
struct TranscriptRef {
    private final class Box {
        let transcript: ConversationTranscript
        init(_ transcript: ConversationTranscript) { self.transcript = transcript }
    }

    private let box: Box

    init(_ transcript: ConversationTranscript) {
        box = Box(transcript)
    }

    subscript<Value>(dynamicMember keyPath: KeyPath<ConversationTranscript, Value>) -> Value {
        box.transcript[keyPath: keyPath]
    }
}

/// The rows' hashes for the content keys. Hashing a row reads all of its
/// text, while comparing it with the row of the last update is quick when
/// the message is unchanged, as its storage is shared.
struct RowHashMemo {
    private var hashes: [String: (row: TimelineRow, hash: Int)] = [:]
    private var next: [String: (row: TimelineRow, hash: Int)] = [:]

    mutating func hash(_ row: TimelineRow) -> Int {
        if let cached = hashes[row.id], cached.row == row {
            next[row.id] = cached
            return cached.hash
        }
        let hash = row.hashValue
        next[row.id] = (row, hash)
        return hash
    }

    /// Keeps only the rows hashed since the last call.
    mutating func endUpdate() {
        hashes = next
        next = [:]
    }
}

/// The bridge between the SwiftUI screen and the collection view: commands
/// go down, the jump button's visibility comes up.
@MainActor
@Observable
final class TranscriptController {
    let rowStore = TranscriptRowStore()
    private(set) var showsJumpButton = false
    @ObservationIgnored fileprivate weak var viewController: TranscriptViewController?

    @ObservationIgnored private var jump: Task<Void, Never>?

    func scroll(_ direction: TranscriptScrollRequest.Direction) {
        cancelJump()
        viewController?.scroll(direction)
    }

    func scrollToEnd(animated: Bool) {
        cancelJump()
        viewController?.scrollToEnd(animated: animated)
    }

    func scrollToItem(_ id: String) { viewController?.scrollToItem(id) }

    /// Show in Chat: jumps to the item `find` returns. While it pages older
    /// history in, the older-messages row shows at the top. The next
    /// navigation command or drag cancels it.
    func jump(pagingHistory: Bool, to find: @escaping @MainActor () async -> String?) {
        cancelJump()
        if pagingHistory { viewController?.revealOlder() }
        jump = Task {
            guard let id = await find(), !Task.isCancelled else { return }
            viewController?.scrollToItem(id)
        }
    }

    fileprivate func cancelJump() {
        jump?.cancel()
        jump = nil
    }

    fileprivate func setShowsJumpButton(_ value: Bool) {
        if showsJumpButton != value { showsJumpButton = value }
    }
}

/// The transcript as a `UICollectionView`: one
/// full-width self-sizing cell per row hosting the SwiftUI row view, with
/// the scroll position kept by `TranscriptScroller` from real frames.
struct TranscriptCollection: UIViewControllerRepresentable {
    let content: TranscriptContent
    let controller: TranscriptController
    /// The SwiftUI safe area's top, the regular header bar included.
    let topSafeArea: CGFloat
    /// The SwiftUI safe area's bottom, the composer included; UIKit only
    /// sees the home indicator's part of it.
    let bottomSafeArea: CGFloat
    let composer: ComposerModel?
    let attachments: AttachmentPresenter?
    let buildLogs: WorkspaceBuildLogStore?
    var innerCalls: InnerCallReader?
    let markdownImages: MarkdownImageStore?
    let portForward: MarkdownPortForward
    let onNearTop: () -> Void
    let onRetryOlder: () -> Void
    var onRetryStream: () -> Void = {}
    let onSetBlockExpanded: (TranscriptBlock, Bool) -> Void

    func makeUIViewController(context: Context) -> TranscriptViewController {
        let viewController = TranscriptViewController()
        viewController.controller = controller
        controller.viewController = viewController
        return viewController
    }

    func updateUIViewController(_ viewController: TranscriptViewController, context: Context) {
        viewController.composer = composer
        // Hosted cells do not inherit this view's environment.
        viewController.openToolLink = context.environment.openToolLink
        viewController.openToolPreview = context.environment.openToolPreview
        viewController.remoteIcons = context.environment.remoteIcons
        viewController.attachments = attachments
        viewController.buildLogs = buildLogs
        viewController.innerCalls = innerCalls
        viewController.markdownImages = markdownImages
        viewController.portForward = portForward
        viewController.onNearTop = onNearTop
        viewController.onRetryOlder = onRetryOlder
        viewController.onRetryStream = onRetryStream
        viewController.onSetBlockExpanded = onSetBlockExpanded
        viewController.topSafeArea = topSafeArea
        viewController.bottomSafeArea = bottomSafeArea
        viewController.apply(content)
    }
}

/// Reports every layout pass, so size, bounds and inset changes are
/// corrected before the frame renders.
final class TranscriptCollectionView: UICollectionView {
    var didLayout: (() -> Void)?
    /// Offsets reported during a layout pass come from the layout moving
    /// content, not from the reader.
    private(set) var isInLayout = false
    private var pendingQuietResize = false
    private var pendingOtherResize = false

    /// A cell's content changed size; the next layout pass resizes it.
    func noteResize(quiet: Bool) {
        if quiet { pendingQuietResize = true } else { pendingOtherResize = true }
    }

    override func layoutSubviews() {
        isInLayout = true
        let quiet = TranscriptResizeAnimation.isQuietPass(
            quietResize: pendingQuietResize,
            otherResize: pendingOtherResize,
            inheritedAnimationDuration: UIView.inheritedAnimationDuration
        )
        if pendingQuietResize || pendingOtherResize {
            // The resizes of one update can span more than one pass.
            DispatchQueue.main.async { [weak self] in
                self?.pendingQuietResize = false
                self?.pendingOtherResize = false
            }
        }
        #if DEBUG
        let probeStart = CACurrentMediaTime()
        #endif
        if quiet {
            UIView.performWithoutAnimation { super.layoutSubviews() }
        } else {
            super.layoutSubviews()
        }
        #if DEBUG
        TranscriptPerfProbe.shared.noteLayout(width: bounds.width, duration: CACurrentMediaTime() - probeStart)
        #endif
        isInLayout = false
        didLayout?()
    }
}

/// UIKit animates every self-sizing change of a cell, and the hosted
/// SwiftUI content is neither clipped to the animating frame nor laid out
/// at its height. On stream growth the animation moved the live row's text
/// half the growth and eased it back on every frame (D79); on a toggle the
/// opened text drew over the rows above and the closed text over the rows
/// below (D103). Stream growth and the resizes of a toggle or a discrete
/// change land at once, as the web's disclosures do; a size transition
/// keeps the animation.
enum TranscriptResizeAnimation {
    /// How long after a layout intent on a row its resizes stay quiet.
    static let intentWindow: TimeInterval = 0.6

    static func isQuietResize(isLive: Bool, inSizeTransition: Bool, lastIntent: Date?, now: Date) -> Bool {
        guard !inSizeTransition else { return false }
        if isLive { return true }
        guard let lastIntent else { return false }
        return now.timeIntervalSince(lastIntent) < intentWindow
    }

    /// Only a pass that resizes nothing but quiet resizes, outside any
    /// animation already running, skips the animation.
    static func isQuietPass(quietResize: Bool, otherResize: Bool, inheritedAnimationDuration: TimeInterval) -> Bool {
        quietResize && !otherResize && inheritedAnimationDuration == 0
    }
}

final class TranscriptCell: UICollectionViewCell {
    /// Asked when the content's size changes.
    var resizeIsQuiet: () -> Bool = { false }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        (superview as? TranscriptCollectionView)?.noteResize(quiet: resizeIsQuiet())
    }

    #if DEBUG
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let start = CACurrentMediaTime()
        let attributes = super.preferredLayoutAttributesFitting(layoutAttributes)
        TranscriptPerfProbe.shared.noteSizing(duration: CACurrentMediaTime() - start)
        return attributes
    }
    #endif
}

final class TranscriptViewController: UIViewController, UICollectionViewDelegate, UIGestureRecognizerDelegate, TranscriptViewport {
    static let olderID = "transcript.older"
    static let failureID = "transcript.failure"
    private static let log = Logger(subsystem: "com.coder.ios", category: "transcript")

    weak var controller: TranscriptController?
    var composer: ComposerModel?
    var openToolLink: OpenToolLinkAction?
    var openToolPreview: OpenToolPreviewAction?
    var remoteIcons: RemoteIconStore?
    var attachments: AttachmentPresenter?
    var buildLogs: WorkspaceBuildLogStore?
    var innerCalls: InnerCallReader?
    var markdownImages: MarkdownImageStore?
    var portForward: MarkdownPortForward?
    var onNearTop: () -> Void = {}
    var onRetryOlder: () -> Void = {}
    var onRetryStream: () -> Void = {}
    var onSetBlockExpanded: (TranscriptBlock, Bool) -> Void = { _, _ in }
    var topSafeArea: CGFloat = 0 {
        didSet { if topSafeArea != oldValue { updateInsets() } }
    }
    var bottomSafeArea: CGFloat = 0 {
        didSet { if bottomSafeArea != oldValue { updateInsets() } }
    }

    private let scroller = TranscriptScroller()
    private lazy var rowStore = controller?.rowStore ?? TranscriptRowStore()
    /// The row-scoped environment values, made once per item: a fresh
    /// closure compares unequal, and a changed environment makes every text
    /// in the cell resolve again on each streaming update.
    private var cellEnvironments: [String: CellEnvironment] = [:]
    private var rowHashes = RowHashMemo()
    private var collectionView: TranscriptCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var content: TranscriptContent? {
        didSet {
            transcriptRef = content.map { TranscriptRef($0.transcript) }
            if content?.layout != oldValue?.layout { collectionView?.collectionViewLayout.invalidateLayout() }
        }
    }
    private var transcriptRef: TranscriptRef?
    private var itemsByID: [String: TranscriptItem] = [:]
    private var itemIDs: [String] = []
    private var keys: [String: Int] = [:]
    // Compute on cell configuration, never while laying out offscreen history.
    private var receipts: [String: ReceiptSummary] = [:]
    private var lastLayout: LayoutSignature?
    private var lastOffset: CGFloat = 0
    private var isRevealed = false
    private var isHandlingLayout = false
    private var isAnimatingToEnd = false
    /// When each row last had a toggle or a discrete change, so its resizes
    /// land at once for `TranscriptResizeAnimation.intentWindow`.
    private var layoutIntents: [String: Date] = [:]
    private var isInSizeTransition = false
    private var toggleMotion: TranscriptToggleMotion?
    private var awaitsCorrection = false
    private var isApplying = false
    private var isDeferringApply = false
    /// A jump target the next snapshot brings in.
    private var pendingItemID: String?

    private struct LayoutSignature: Equatable {
        var contentSize: CGSize
        var boundsSize: CGSize
        var insets: UIEdgeInsets
    }

    override func loadView() {
        #if DEBUG
        TranscriptPerfProbe.shared.transcript = self
        #endif
        let layout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            let section = NSCollectionLayoutSection(group: .vertical(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(120)),
                subitems: [NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1), heightDimension: .estimated(120)
                ))]
            ))
            section.interGroupSpacing = 14
            let shell = MainActor.assumeIsolated { self?.content?.layout ?? .compact }
            let side = max(0, (environment.container.contentSize.width - shell.chatColumnWidth) / 2)
            // The bottom matches the web timeline's `py-6` above the input (`ChatMessageScroller.tsx:122`).
            section.contentInsets = NSDirectionalEdgeInsets(top: CoderMetrics.space8, leading: side, bottom: CoderMetrics.space24, trailing: side)
            return section
        }
        let collectionView = TranscriptCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.allowsSelection = false
        collectionView.contentInsetAdjustmentBehavior = .always
        Self.styleTopEdge(collectionView)
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self
        // Hidden until the first layout is pinned, so the open never shows
        // a jump.
        collectionView.alpha = 0
        collectionView.didLayout = { [weak self] in self?.handleLayout() }
        let tap = UITapGestureRecognizer(target: self, action: #selector(transcriptTapped))
        // Observes taps without taking them from the rows' controls.
        tap.cancelsTouchesInView = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        collectionView.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(transcriptPressed(_:)))
        press.cancelsTouchesInView = false
        press.delaysTouchesEnded = false
        press.delegate = self
        collectionView.addGestureRecognizer(press)
        // The tap recognizer also fires when a long press lifts, which would
        // end the hold the press just made.
        tap.require(toFail: press)
        NotificationCenter.default.addObserver(
            self, selector: #selector(pasteboardChanged), name: UIPasteboard.changedNotification, object: nil
        )
        self.collectionView = collectionView
        scroller.viewport = self

        let registration = UICollectionView.CellRegistration<TranscriptCell, String> { [weak self] cell, _, id in
            cell.resizeIsQuiet = { [weak self] in self?.resizeIsQuiet(id) ?? false }
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = self?.configuration(for: id)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        view = collectionView
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            Self.styleTopEdge(self.collectionView)
        }
    }

    /// The regular header bar sits on the screen background; a soft edge
    /// fades the rows under it without the hard style's divider. At
    /// accessibility sizes the soft edge left the large rows legible under
    /// the title and its subtitle, so the edge is hard there.
    private static func styleTopEdge(_ collectionView: UICollectionView) {
        let isAccessibility = collectionView.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        collectionView.topEdgeEffect.style = isAccessibility ? .hard : .soft
    }

    @objc private func transcriptTapped() {
        composer?.transcriptTapped()
        // After the tap's own action, so a disclosure toggled by this tap
        // reads from its row instead of jumping to the end.
        DispatchQueue.main.async { [weak self] in self?.endSelectionHold() }
    }

    @objc private func transcriptPressed(_ press: UILongPressGestureRecognizer) {
        switch press.state {
        case .began:
            isAnimatingToEnd = false
            scroller.longPressBegan()
        case .ended, .cancelled, .failed:
            // A context menu cancels the press; it leaves no text selection.
            scroller.longPressEnded(hasSelection: press.state == .ended && hasTranscriptSelection())
        default:
            return
        }
        updateJumpButton()
    }

    @objc private func pasteboardChanged() {
        endSelectionHold()
    }

    private func endSelectionHold() {
        guard scroller.selectionHold != nil else { return }
        isAnimatingToEnd = false
        scroller.endSelectionHold()
        updateJumpButton()
    }

    /// SwiftUI's text selection makes a `UITextInput` view inside the cell
    /// first responder; an empty range is a caret, not a selection.
    private func hasTranscriptSelection() -> Bool {
        guard let input = collectionView.firstResponderDescendant as? UITextInput,
              let range = input.selectedTextRange else { return false }
        return !range.isEmpty
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        isInSizeTransition = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.isInSizeTransition = false }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        Self.styleTopEdge(collectionView)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateInsets()
    }

    private func updateInsets() {
        guard let collectionView else { return }
        let bottom = max(0, bottomSafeArea - view.safeAreaInsets.bottom)
        if collectionView.contentInset.bottom != bottom { collectionView.contentInset.bottom = bottom }
        let top = max(0, topSafeArea - view.safeAreaInsets.top)
        if collectionView.contentInset.top != top { collectionView.contentInset.top = top }
    }

    // MARK: Content

    func apply(_ content: TranscriptContent) {
        self.content = content
        // While an apply waits, later ones only replace `content`; the wait
        // applies the latest.
        guard !isDeferringApply else { return }
        let ids = rowIDs(for: content)
        guard selectionInRemovedRow(ids) == nil else {
            // Removing the row makes the collection view resign the text
            // selection, and SwiftUI resigning it inside its own update
            // loops forever in AttributeGraph (the persisted answer
            // replacing the streaming one at turn end). Resign first,
            // outside the update.
            isDeferringApply = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isDeferringApply = false
                guard let content = self.content else { return }
                let ids = rowIDs(for: content)
                selectionInRemovedRow(ids)?.resignFirstResponder()
                applyNow(content, ids: ids)
            }
            return
        }
        applyNow(content, ids: ids)
    }

    private func rowIDs(for content: TranscriptContent) -> [String] {
        let transcript = content.transcript
        var ids: [String] = []
        if content.hasFetchOlderError || (transcript.hasMoreMessages && !transcript.rows.isEmpty) {
            ids.append(Self.olderID)
        }
        ids.append(contentsOf: transcript.items.map(\.id))
        if case .failed = transcript.liveStatus.phase { ids.append(Self.failureID) }
        // The data source aborts the app on a repeated ID. Losing a row is
        // the smaller fault.
        var seen: Set<String> = []
        let unique = ids.filter { seen.insert($0).inserted }
        if unique.count != ids.count { Self.log.fault("The transcript repeated an item ID") }
        return unique
    }

    /// The first responder, when it sits in a row `ids` no longer has.
    private func selectionInRemovedRow(_ ids: [String]) -> UIView? {
        let removed = Set(itemIDs).subtracting(ids)
        guard !removed.isEmpty, let responder = collectionView.firstResponderDescendant else { return nil }
        var view: UIView? = responder
        while let current = view, !(current is UICollectionViewCell) { view = current.superview }
        guard let cell = view as? UICollectionViewCell, let indexPath = collectionView.indexPath(for: cell),
              let id = dataSource.itemIdentifier(for: indexPath), removed.contains(id) else { return nil }
        return responder
    }

    private func applyNow(_ content: TranscriptContent, ids: [String]) {
        #if DEBUG
        let applySpan = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("transcript.apply", applySpan) }
        #endif
        let transcript = content.transcript
        itemsByID = Dictionary(transcript.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        #if DEBUG
        let keysSpan = StreamPerfSpans.begin()
        #endif
        let newKeys = contentKeys(content, ids: ids)
        #if DEBUG
        StreamPerfSpans.end("transcript.keys", keysSpan)
        #endif
        let changed = ids.filter { id in keys[id].map { $0 != newKeys[id] } ?? false }
        keys = newKeys
        guard ids != itemIDs || !changed.isEmpty else { return }
        if ids != itemIDs { receipts = receipts.filter { newKeys[$0.key] != nil } }
        for id in changed { receipts[id] = nil }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids)
        if !changed.isEmpty { snapshot.reconfigureItems(changed) }
        itemIDs = ids
        // Until the next layout pass corrects the offset, frames already
        // include the change while the offset does not.
        awaitsCorrection = true
        isApplying = true
        dataSource.apply(snapshot, animatingDifferences: false)
        isApplying = false
        if let pendingItemID {
            self.pendingItemID = nil
            if dataSource.indexPath(for: pendingItemID) != nil { scrollToItem(pendingItemID) }
        }
        checkNearTop()
    }

    /// A row's cell is reconfigured only when something it shows changed.
    private func contentKeys(_ content: TranscriptContent, ids: [String]) -> [String: Int] {
        let transcript = content.transcript
        var shared = Hasher()
        shared.combine(content.context)
        shared.combine(content.layout == .regular)
        shared.combine(content.repository)
        shared.combine(transcript.evictedFileIDs)
        shared.combine(transcript.subagentTitles)
        shared.combine(transcript.subagentVariants)
        shared.combine(transcript.subagentStatusOverrides)
        shared.combine(transcript.spawnModels)
        shared.combine(transcript.acpSessions)
        shared.combine(transcript.askUserQuestions)
        let sharedKey = shared.finalize()
        defer { rowHashes.endUpdate() }
        var keys: [String: Int] = [:]
        for id in ids {
            var hasher = Hasher()
            hasher.combine(sharedKey)
            switch id {
            case Self.olderID:
                hasher.combine(content.isFetchingOlder)
                hasher.combine(content.hasFetchOlderError)
                hasher.combine(content.offlineText)
            case Self.failureID:
                hasher.combine(transcript.liveStatus.phase)
                hasher.combine(transcript.isStreamStopped)
            default:
                switch itemsByID[id] {
                case .slice(let slice):
                    combine(slice, into: &hasher, transcript: transcript)
                    hasher.combine(isAfterEditedMessage(slice.row, editedID: content.editedMessageID))
                    hasher.combine(transcript.turnAttachments[slice.row.id])
                    hasher.combine(transcript.turnSources[slice.row.id])
                    hasher.combine(transcript.turnTimes.shown(under: slice.row.id))
                    hasher.combine(transcript.turnTimes.byRow[slice.row.id] ?? transcript.turnTimes.byPrompt[slice.row.id])
                case .block(let block):
                    hasher.combine(block.id)
                    hasher.combine(block.block.stepCount)
                    hasher.combine(block.block.isLive)
                    hasher.combine(block.block.isPartial)
                    hasher.combine(block.block.startedAt)
                    hasher.combine(block.block.endedAt)
                    hasher.combine(block.isExpanded)
                    hasher.combine(block.attachments)
                    hasher.combine(block.sources)
                    hasher.combine(block.completedAt)
                    hasher.combine(block.slices.first.map { isAfterEditedMessage($0.row, editedID: content.editedMessageID) })
                    for slice in block.slices { combine(slice, into: &hasher, transcript: transcript) }
                case nil:
                    continue
                }
            }
            keys[id] = hasher.finalize()
        }
        return keys
    }

    /// A slice's content, without its row index, which a prepend shifts.
    private func combine(_ slice: TranscriptSlice, into hasher: inout Hasher, transcript: ConversationTranscript) {
        hasher.combine(slice.slice.key)
        hasher.combine(slice.slice.pieceRange)
        hasher.combine(rowHashes.hash(slice.row))
        hasher.combine(transcript.userNeighbors[slice.row.id])
        hasher.combine(transcript.inlineAttachmentRows.contains(slice.row.id))
        hasher.combine(transcript.displayPreferences)
        if case .live = slice.row {
            hasher.combine(transcript.liveStream)
            hasher.combine(transcript.liveStatus)
            hasher.combine(transcript.isAwaitingFirstStreamChunk)
        }
    }

    private func configuration(for id: String) -> UIContentConfiguration? {
        guard let content, let transcriptRef else { return nil }
        var context = content.context
        let transcript = content.transcript
        context.apply(transcript.displayPreferences)
        context.subagentTitles = transcript.subagentTitles
        context.subagentVariants = transcript.subagentVariants
        context.subagentStatusOverrides = transcript.subagentStatusOverrides
        context.spawnModels = transcript.spawnModels
        context.acpSessions = transcript.acpSessions
        context.askUserQuestions = transcript.askUserQuestions
        let item: TranscriptCellContent.Item
        switch id {
        case Self.olderID:
            item = .older(
                isFetching: content.isFetchingOlder, hasError: content.hasFetchOlderError,
                offlineText: content.offlineText
            )
        case Self.failureID:
            guard case .failed(let error) = content.transcript.liveStatus.phase else { return nil }
            item = .failure(error, retriesStream: content.transcript.isStreamStopped)
        default:
            switch itemsByID[id] {
            case .slice(let slice):
                item = .slice(slice, isAfterEdit: isAfterEditedMessage(slice.row, editedID: content.editedMessageID))
            case .block(let block):
                let isAfterEdit = block.slices.first.map { isAfterEditedMessage($0.row, editedID: content.editedMessageID) } ?? false
                let receipt = receipts[id] ?? block.receipt(transcript: transcript, context: context)
                if !block.block.isLive { receipts[id] = receipt }
                item = .block(block, receipt, isAfterEdit: isAfterEdit)
            case nil:
                return nil
            }
        }
        let environment = cellEnvironment(for: id)
        return UIHostingConfiguration {
            TranscriptCellContent(
                item: item, transcript: transcriptRef, context: context,
                onRetryOlder: { [weak self] in self?.onRetryOlder() },
                onRetryStream: { [weak self] in self?.onRetryStream() },
                onSetBlockExpanded: { [weak self] in self?.onSetBlockExpanded($0, $1) }
            )
                // A reused cell must not carry another row's view state.
                .id(id)
                .environment(\.shellLayout, content.layout)
                .environment(\.markdownRepository, content.repository)
                .environment(\.rowStateScope, environment.scope)
                .environment(composer)
                .environment(\.openToolLink, openToolLink)
                .environment(\.openToolPreview, openToolPreview)
                .environment(\.remoteIcons, remoteIcons)
                .environment(attachments)
                .environment(attachments?.loader)
                .environment(buildLogs)
                .environment(innerCalls)
                .environment(\.markdownImages, markdownImages)
                .environment(\.markdownPortForward, portForward)
                .environment(\.transcriptLayoutIntent, environment.layoutIntent)
                .environment(\.stepsWindow, environment.stepsWindow)
                .environment(\.transcriptResizeIntent, environment.resizeIntent)
                .environment(\.userMessageJump, environment.jump)
        }
        .margins(.all, 0)
    }

    private struct CellEnvironment {
        let scope: RowStateScope
        let layoutIntent: TranscriptLayoutIntent
        let stepsWindow = StepsWindow()
        let resizeIntent: TranscriptResizeIntent
        let jump: UserMessageJump
    }

    private func cellEnvironment(for id: String) -> CellEnvironment {
        if let environment = cellEnvironments[id] { return environment }
        let environment = CellEnvironment(
            scope: RowStateScope(store: rowStore, path: id),
            layoutIntent: TranscriptLayoutIntent { [weak self] revealEnd in
                self?.userToggled(id, revealEnd: revealEnd)
            },
            resizeIntent: TranscriptResizeIntent { [weak self] in
                self?.noteLayoutIntent(id)
            },
            jump: UserMessageJump { [weak self] rowID in
                self?.jumpToUserRow(rowID)
            }
        )
        cellEnvironments[id] = environment
        return environment
    }

    private func isAfterEditedMessage(_ row: TimelineRow, editedID: Int64?) -> Bool {
        guard let editedID else { return false }
        if case .message(let entry, _, _) = row { return entry.message.id > editedID }
        return true
    }

    // MARK: Commands

    func scroll(_ direction: TranscriptScrollRequest.Direction) {
        pendingItemID = nil
        isAnimatingToEnd = false
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        scroller.scroll(direction)
        updateJumpButton()
    }

    func scrollToEnd(animated: Bool) {
        pendingItemID = nil
        isAnimatingToEnd = false
        // Stops a fling, so the jump does not race the deceleration.
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        scroller.scrollToEnd(animated: animated)
        updateJumpButton()
    }

    func scrollToItem(_ id: String, animated: Bool = false) {
        isAnimatingToEnd = false
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        // A page just stored reaches the collection with the next update.
        guard let indexPath = dataSource.indexPath(for: id) else {
            pendingItemID = id
            return
        }
        let start = collectionView.contentOffset.y
        // Lays out the row's neighborhood so its frame is real.
        collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
        collectionView.layoutIfNeeded()
        scroller.scrollToItem(id, animatingFrom: animated ? start : nil)
        updateJumpButton()
    }

    private func jumpToUserRow(_ rowID: String) {
        guard let id = content?.transcript.itemID(forRow: rowID) else { return }
        controller?.cancelJump()
        scrollToItem(id, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func userToggled(_ id: String, revealEnd: Bool) {
        noteLayoutIntent(id)
        if isAnimatingToEnd {
            isAnimatingToEnd = false
            collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        }
        toggleMotion?.finish()
        toggleMotion = UIAccessibility.isReduceMotionEnabled || isInSizeTransition ? nil : TranscriptToggleMotion(
            id: id, opens: revealEnd ? cellEnvironment(for: id).stepsWindow : nil, in: collectionView, itemID: { indexPath in
                self.dataSource.itemIdentifier(for: indexPath)
            }
        )
        scroller.userToggled(id, revealEnd: revealEnd)
        updateJumpButton()
    }

    func revealOlder() {
        guard dataSource.indexPath(for: Self.olderID) != nil else { return }
        isAnimatingToEnd = false
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        scroller.holdAtTop(Self.olderID)
        updateJumpButton()
    }

    // MARK: Layout

    private func handleLayout() {
        guard !isHandlingLayout else { return }
        defer { awaitsCorrection = false }
        let signature = LayoutSignature(
            contentSize: collectionView.contentSize,
            boundsSize: collectionView.bounds.size,
            insets: collectionView.adjustedContentInset
        )
        guard signature != lastLayout else { return }
        lastLayout = signature
        isHandlingLayout = true
        defer { isHandlingLayout = false }
        if !isRevealed {
            guard collectionView.bounds.height > 0, !itemIDs.isEmpty else { return }
            isRevealed = true
            scroller.settle()
            collectionView.alpha = 1
        } else if isAnimatingToEnd {
            return
        } else if case .following = scroller.mode, collectionView.isTracking || collectionView.isDragging {
            return
        } else if scroller.selectionHold == .selected, !hasTranscriptSelection() {
            // Asked only while held, so following pays nothing per pass.
            endSelectionHold()
        } else {
            scroller.layoutDidChange()
        }
        toggleMotion?.run(in: collectionView, itemID: { indexPath in
            self.dataSource.itemIdentifier(for: indexPath)
        })
        lastOffset = collectionView.contentOffset.y
        updateJumpButton()
    }

    // MARK: TranscriptViewport

    var geometry: TranscriptScrollGeometry {
        TranscriptScrollGeometry(
            offset: collectionView.contentOffset.y,
            contentHeight: collectionView.contentSize.height,
            viewportHeight: collectionView.bounds.height,
            insetTop: collectionView.adjustedContentInset.top,
            insetBottom: collectionView.adjustedContentInset.bottom
        )
    }

    func setOffset(_ offset: CGFloat, animated: Bool) {
        let animates = animated && abs(offset - collectionView.contentOffset.y) > 0.5
        if animates { isAnimatingToEnd = true }
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: offset), animated: animates)
    }

    func layoutNow() {
        collectionView.layoutIfNeeded()
    }

    func frame(ofItem id: String) -> CGRect? {
        guard let indexPath = dataSource.indexPath(for: id) else { return nil }
        return collectionView.layoutAttributesForItem(at: indexPath)?.frame
    }

    var lastItemID: String? { dataSource.snapshot().itemIdentifiers.last }

    func isLiveItem(_ id: String) -> Bool {
        guard case .slice(let slice)? = itemsByID[id], case .live = slice.row else { return false }
        return true
    }

    private func resizeIsQuiet(_ id: String) -> Bool {
        var isLive = isLiveItem(id)
        if case .block(let block)? = itemsByID[id] {
            // A working block still receiving steps grows with the stream.
            isLive = block.slices.contains { if case .live = $0.row { true } else { false } }
        }
        return TranscriptResizeAnimation.isQuietResize(
            isLive: isLive,
            inSizeTransition: isInSizeTransition,
            lastIntent: layoutIntents[id],
            now: Date()
        )
    }

    private func noteLayoutIntent(_ id: String) {
        let now = Date()
        layoutIntents = layoutIntents.filter { now.timeIntervalSince($0.value) < TranscriptResizeAnimation.intentWindow }
        layoutIntents[id] = now
    }

    /// The older-messages slot stays first through a prepend, so it never
    /// anchors the reader's place.
    func laidOutItems() -> [(id: String, frame: CGRect)] {
        collectionView.indexPathsForVisibleItems
            .compactMap { indexPath -> (id: String, frame: CGRect)? in
                guard let id = dataSource.itemIdentifier(for: indexPath), id != Self.olderID,
                      let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
                return (id, frame)
            }
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    // MARK: UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let dragging = scrollView.isTracking || scrollView.isDragging
        let isReader = !isApplying && !isHandlingLayout && !collectionView.isInLayout && (dragging || scrollView.isDecelerating)
        if awaitsCorrection {
            // Frames already include the change, so the reader's movement
            // until the correction goes into the anchor directly. The apply
            // and the layout move the offset too; that is not the reader.
            if isReader {
                scroller.readerMoved(by: scrollView.contentOffset.y - lastOffset)
            }
        } else if isReader {
            scroller.userDidScroll(from: lastOffset, isDragging: dragging)
        }
        lastOffset = scrollView.contentOffset.y
        checkNearTop()
        updateJumpButton()
    }

    /// An inset change does not always lay out again; the correction for
    /// the composer and the keyboard runs in the layout pass.
    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        scrollView.setNeedsLayout()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isAnimatingToEnd = false
        pendingItemID = nil
        controller?.cancelJump()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard isAnimatingToEnd else { return }
        isAnimatingToEnd = false
        scroller.settle()
        updateJumpButton()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        // The status bar tap is the reader leaving the end.
        scroller.userDidScroll(from: .greatestFiniteMagnitude, isDragging: true)
        return true
    }

    private func checkNearTop() {
        guard let content, content.transcript.hasMoreMessages, !content.isFetchingOlder, !content.hasFetchOlderError,
              isRevealed else { return }
        let geometry = geometry
        if geometry.offset - geometry.minOffset < geometry.visibleHeight { onNearTop() }
    }

    private func updateJumpButton() {
        controller?.setShowsJumpButton(scroller.showsJumpButton(regular: content?.layout == .regular))
    }
}

/// One cell's SwiftUI content, in the thread column.
struct TranscriptCellContent: View {
    enum Item {
        case older(isFetching: Bool, hasError: Bool, offlineText: String?)
        case slice(TranscriptSlice, isAfterEdit: Bool)
        case block(TranscriptBlock, ReceiptSummary, isAfterEdit: Bool)
        case failure(ChatDetailError, retriesStream: Bool)
    }

    let item: Item
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    let onRetryOlder: () -> Void
    let onRetryStream: () -> Void
    let onSetBlockExpanded: (TranscriptBlock, Bool) -> Void

    var body: some View {
        Group {
            switch item {
            case .older(let isFetching, let hasError, let offlineText):
                // Older history loads near the top; the progress and the
                // retry button sit there (`ChatMessageScroller.tsx:36-101`).
                if let offlineText {
                    Text(verbatim: offlineText)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                } else if hasError {
                    Button(L10n.string("conversation.olderRetry"), action: onRetryOlder)
                        .coderTextStyle(.callout)
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 8) {
                        if isFetching {
                            ProgressView().controlSize(.small)
                            Text(L10n.string("conversation.olderLoading"))
                                .coderTextStyle(.caption)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                }
            case .slice(let slice, let isAfterEdit):
                TimelineRowView(row: slice.row, pieceRange: slice.slice.pieceRange, transcript: transcript, context: context)
                    .afterEdit(isAfterEdit)
            case .block(let block, let receipt, let isAfterEdit):
                WorkingBlockView(item: block, receipt: receipt, transcript: transcript, context: context) { onSetBlockExpanded(block, $0) }
                    .afterEdit(isAfterEdit)
            case .failure(let error, let retriesStream):
                StatusCallout(content: .failure(error), onRetry: retriesStream ? onRetryStream : nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, CoderMetrics.space16)
    }
}

private extension View {
    /// Messages after the one under edit are dimmed and inert
    /// (`ConversationTimeline.tsx:506-520`).
    func afterEdit(_ isAfterEdit: Bool) -> some View {
        opacity(isAfterEdit ? 0.4 : 1)
            .allowsHitTesting(!isAfterEdit)
            .accessibilityHidden(isAfterEdit)
    }
}

private extension UIView {
    var firstResponderDescendant: UIView? {
        if isFirstResponder { return self }
        for subview in subviews {
            if let found = subview.firstResponderDescendant { return found }
        }
        return nil
    }
}

#if DEBUG
extension TranscriptViewController {
    /// For `TranscriptPerfProbe`.
    var probeItemIDs: [String] { itemIDs }
}
#endif
