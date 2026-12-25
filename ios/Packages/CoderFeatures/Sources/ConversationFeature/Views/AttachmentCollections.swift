import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// Every attachment as a full-width card, with the expiry explanation
/// when one has expired (`TurnAttachments.tsx:106-124`).
struct AttachmentList: View {
    let attachments: [MessageAttachment]
    var evictedFileIDs: Set<String> = []
    var onShowInChat: ((MessageAttachment) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(attachments) { attachment in
                AttachmentRow(
                    attachment: attachment,
                    isEvicted: attachment.file.fileID.map(evictedFileIDs.contains) ?? false,
                    onShowInChat: onShowInChat.map { show in { show(attachment) } }
                )
            }
            if attachments.contains(where: { $0.file.fileID.map(evictedFileIDs.contains) ?? false }) {
                Text(L10n.string("attachment.expiredExplanation"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }
}

/// One attachment in a list: images as a card with their thumbnail.
private struct AttachmentRow: View {
    let attachment: MessageAttachment
    let isEvicted: Bool
    let onShowInChat: (() -> Void)?

    var body: some View {
        FileAttachmentCard(file: attachment.file, isEvicted: isEvicted, fullWidth: true, showInChat: onShowInChat)
    }
}

// MARK: - Browser

/// A chat's attachments, newest first: the files of the loaded messages,
/// then the server's list for the messages before them
/// (`useChatAttachments.ts`).
@MainActor
@Observable
public final class AttachmentsBrowserModel: Identifiable {
    @ObservationIgnored let conversation: ConversationModel
    private(set) var earlier: [MessageAttachment] = []
    private(set) var earlierBeforeID: Int64?
    public private(set) var isLoadingEarlier = false
    public private(set) var earlierFailed = false
    @ObservationIgnored private var load: (beforeID: Int64, task: Task<Void, Never>)?

    public init(conversation: ConversationModel) {
        self.conversation = conversation
    }

    public var oldestLoadedMessageID: Int64? { conversation.store?.state.oldestStoredMessageID }

    var hasMoreMessages: Bool { conversation.store?.state.hasMoreMessages ?? false }

    var loaded: [MessageAttachment] {
        messageAttachments(conversation.store?.view.messages ?? [])
    }

    /// The server's list, while it answers for the oldest stored message.
    var shownEarlier: [MessageAttachment] {
        hasMoreMessages && earlierBeforeID == conversation.store?.state.oldestStoredMessageID ? earlier : []
    }

    public var attachments: [MessageAttachment] { loaded + shownEarlier }

    var evictedFileIDs: Set<String> {
        conversation.transcript?.evictedFileIDs ?? []
    }

    public var isComplete: Bool { !hasMoreMessages || (earlierBeforeID == conversation.store?.state.oldestStoredMessageID && !isLoadingEarlier && !earlierFailed) }

    /// Loads the attachments before the oldest stored message. The sheet's
    /// view task restarts while it presents and whenever an older page
    /// arrives, and cancelling the request mid query used to show as a
    /// failure, so one load runs at a time in its own task. A caller that
    /// finds it running waits for it, and a load that ends after the oldest
    /// message moved runs again for the new one.
    public func loadEarlier() async {
        if let load {
            await load.task.value
            if oldestLoadedMessageID != load.beforeID { await loadEarlier() }
            return
        }
        guard hasMoreMessages, let beforeID = oldestLoadedMessageID, earlierBeforeID != beforeID || earlierFailed
        else { return }
        isLoadingEarlier = true
        earlierFailed = false
        let task = Task {
            for attempt in 1...2 {
                do {
                    let response = try await conversation.fetchAttachments(beforeID: beforeID)
                    earlier = earlierMessageAttachments(response.attachments)
                    earlierBeforeID = beforeID
                    break
                } catch where attempt == 1 && isCancellation(error) {
                    continue
                } catch {
                    earlierFailed = true
                    break
                }
            }
            isLoadingEarlier = false
            load = nil
        }
        load = (beforeID, task)
        await task.value
        if oldestLoadedMessageID != beforeID { await loadEarlier() }
    }
}

/// The attachments browser: Photos and Files, like a Messages
/// conversation's info page.
public struct AttachmentsBrowserView: View {
    public enum Segment: Hashable, Sendable { case photos, files }

    let model: AttachmentsBrowserModel
    let onShowInChat: (Int64) -> Void
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.dismiss) private var dismiss
    @State private var segment: Segment
    @State private var browserPresenter: AttachmentPresenter?

    public init(model: AttachmentsBrowserModel, segment: Segment = .photos, onShowInChat: @escaping (Int64) -> Void) {
        self.model = model
        _segment = State(initialValue: segment)
        self.onShowInChat = onShowInChat
    }

    public var body: some View {
        let all = model.attachments
        let photos = all.filter { isRasterImageMediaType($0.file.mediaType) }
        let files = all.filter { !isRasterImageMediaType($0.file.mediaType) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(L10n.string("attachment.browser.title"), selection: $segment) {
                    Text(L10n.string("attachment.browser.photos")).tag(Segment.photos)
                    Text(L10n.string("attachment.browser.files")).tag(Segment.files)
                }
                .pickerStyle(.segmented)
                switch segment {
                case .photos: photoGrid(photos)
                case .files:
                    AttachmentList(attachments: files, evictedFileIDs: model.evictedFileIDs, onShowInChat: showInChatAction)
                }
                footer(isEmpty: segment == .photos ? photos.isEmpty : files.isEmpty)
            }
            .padding(CoderMetrics.space16)
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("attachment.browser.title"))
        .navigationBarTitleDisplayMode(.inline)
        // The loaded page can still be on its way when the sheet opens.
        .task(id: model.oldestLoadedMessageID) { await model.loadEarlier() }
        .onAppear {
            guard browserPresenter == nil, let presenter else { return }
            browserPresenter = AttachmentPresenter(loader: presenter.loader)
        }
        .onChange(of: photos.map(\.id), initial: true) {
            browserPresenter?.chatImages = photos.map(\.file).reversed()
        }
        .attachmentPresentation(browserPresenter)
    }

    private var showInChatAction: (MessageAttachment) -> Void {
        { attachment in
            dismiss()
            onShowInChat(attachment.messageID)
        }
    }

    private func photoGrid(_ photos: [MessageAttachment]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 4)], spacing: 4) {
            ForEach(photos) { photo in
                PhotoCell(
                    file: photo.file,
                    isEvicted: photo.file.fileID.map(model.evictedFileIDs.contains) ?? false,
                    showInChat: { showInChatAction(photo) }
                )
            }
        }
    }

    @ViewBuilder
    private func footer(isEmpty: Bool) -> some View {
        if model.isLoadingEarlier {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.string("attachment.browser.loading"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(maxWidth: .infinity)
        } else if model.earlierFailed {
            VStack(spacing: 8) {
                Text(L10n.string("attachment.browser.loadFailed"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                Button(L10n.string("conversation.loadRetry")) { Task { await model.loadEarlier() } }
                    .outlineActionStyle()
            }
            .frame(maxWidth: .infinity)
        } else if model.isComplete, isEmpty {
            Text(L10n.string("attachment.browser.empty"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, CoderMetrics.space24)
        }
    }
}

/// A square photo cell that fills its grid slot.
private struct PhotoCell: View {
    let file: ChatFilePart
    let isEvicted: Bool
    let showInChat: (() -> Void)?
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        let state: AttachmentLoader.State = isEvicted ? .expired : (loader?.state(file) ?? .idle)
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                switch state {
                case .expired, .failed:
                    ZStack {
                        CoderColor.surfaceTertiary
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(CoderColor.warning)
                    }
                case .loaded:
                    if let image {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        CoderColor.surfaceTertiary
                    }
                case .idle, .loading:
                    CoderColor.surfaceTertiary
                }
            }
            .clipShape(Rectangle())
            .contentShape(Rectangle())
            .onTapGesture { Task { await presenter?.open(file) } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L10n.format("attachment.a11y.image", attachmentDisplayName(mediaType: file.mediaType, name: file.name)))
            .accessibilityHint(L10n.string("attachment.a11y.openHint"))
            .attachmentActions(file: file, showInChat: showInChat)
            .task(id: loader?.loadedURL(file)) {
                guard !isEvicted else { return }
                loader?.load(file)
                if let url = loader?.loadedURL(file) {
                    image = await AttachmentThumbnails.image(at: url, maxPixelSize: 200 * displayScale)
                }
            }
    }
}
