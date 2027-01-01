import CoderModels
import DesignKit
import SwiftUI

/// The groups of the Summary tab's attachments (`ChatAttachments.tsx`).
struct SummaryAttachmentSections: Equatable {
    var fromAgent: [MessageAttachment]
    var fromUser: [MessageAttachment]
    var expired: [MessageAttachment]
    /// Once the list is complete: the kept files, less the text files a
    /// fetch found deleted.
    var count: Int?
    var isEmpty: Bool

    init(
        attachments: [MessageAttachment],
        evictedFileIDs: Set<String>,
        isComplete: Bool,
        isDeletedTextFile: (ChatFilePart) -> Bool
    ) {
        let isEvicted = { (attachment: MessageAttachment) in attachment.file.fileID.map(evictedFileIDs.contains) ?? false }
        let kept = attachments.filter { !isEvicted($0) }
        fromAgent = kept.filter { $0.role != .user }
        fromUser = kept.filter { $0.role == .user }
        expired = attachments.filter(isEvicted)
        count = isComplete ? kept.count - kept.count { isDeletedTextFile($0.file) } : nil
        isEmpty = isComplete && attachments.isEmpty
    }
}

/// `getStoredTextFileId`: a text-preview file's stored ID.
func storedTextFileID(_ file: ChatFilePart) -> String? {
    isTextPreviewAttachmentMediaType(file.mediaType) ? nonEmpty(file.fileID) : nil
}

extension AttachmentsBrowserModel {
    public var overviewFiles: (kept: [MessageAttachment], hasRemoved: Bool) {
        let all = attachments
        let evicted = summaryEvictedFileIDs
        let kept = all.filter { !($0.file.fileID.map(evicted.contains) ?? false) }
        return (kept, kept.count != all.count)
    }

    /// `ChatSummaryPanel.tsx:52-56`: the server's earlier files predate the
    /// chat record too, so one the record lacks has been evicted.
    var summaryEvictedFileIDs: Set<String> {
        guard let chatFiles = conversation.chat?.files else { return [] }
        let linked = Set(chatFiles.map(\.id))
        let earlierIDs = shownEarlier.compactMap { nonEmpty($0.file.fileID) }.filter { !linked.contains($0) }
        return evictedFileIDs.union(earlierIDs)
    }
}

struct OverviewAttachmentList {
    enum Source: String, CaseIterable {
        case all, you, team, agent

        var label: String { L10n.string("attachment.overview.\(rawValue)") }
    }

    let options: [Source]
    let active: Source
    let counts: [Source: Int]
    let attachments: [MessageAttachment]

    static func source(_ item: MessageAttachment, ownerID: String, viewerID: String) -> Source {
        guard item.role == .user else { return .agent }
        // Messages predating authorship could only have been sent by the owner.
        return (item.createdBy ?? ownerID) == viewerID ? .you : .team
    }

    init(items: [MessageAttachment], ownerID: String, viewerID: String, selected: Source) {
        let groups = Dictionary(grouping: items) { Self.source($0, ownerID: ownerID, viewerID: viewerID) }
        var counts = groups.mapValues(\.count)
        counts[.all] = items.count
        self.counts = counts
        options = Source.allCases.filter { counts[$0] != nil }
        active = groups.count > 1 && groups[selected] != nil ? selected : .all
        attachments = groups[active] ?? items
    }
}

public struct ChatSummaryAttachments: View {
    let model: AttachmentsBrowserModel
    let inOverview: Bool
    @Environment(\.agentPreferences) private var preferences
    @State private var selected: OverviewAttachmentList.Source = .all
    @State private var showAll = false
    @State private var failedImageIDs: Set<String> = []
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @State private var isExpanded = true
    @State private var showsExpired = false

    public init(model: AttachmentsBrowserModel, inOverview: Bool = false) {
        self.inOverview = inOverview
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if inOverview, let chat = model.conversation.chat, let viewer = preferences?.userID {
                let files = model.overviewFiles
                let list = OverviewAttachmentList(items: files.kept, ownerID: chat.ownerID, viewerID: viewer, selected: selected)
                overview(list, chat: chat, viewer: viewer, hasRemoved: files.hasRemoved)
                    .onChange(of: list.active, initial: true) { selected = list.active }
            } else {
                let all = model.attachments
                let evicted = model.summaryEvictedFileIDs
                summary(all, evicted: evicted)
                    .onChange(of: all.map(\.id), initial: true) {
                        for attachment in all where storedTextFileID(attachment.file) != nil
                            && !(attachment.file.fileID.map(evicted.contains) ?? false) {
                            loader?.load(attachment.file)
                        }
                        presenter?.files = all.filter { !($0.file.fileID.map(evicted.contains) ?? false) }.map { AttachmentViewerFile($0.file) }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The inspector loads earlier files even when its section is hidden.
        .task(id: model.oldestLoadedMessageID) {
            if !inOverview { await model.loadEarlier() }
        }
    }

    @ViewBuilder
    private func summary(_ all: [MessageAttachment], evicted: Set<String>) -> some View {
        let sections = SummaryAttachmentSections(
            attachments: all,
            evictedFileIDs: evicted,
            isComplete: model.isComplete,
            isDeletedTextFile: { storedTextFileID($0) != nil && loader?.state($0) == .expired }
        )
        if !inOverview { header(count: sections.count) }
        if inOverview || isExpanded {
            group(L10n.string("attachment.summary.fromAgent"), sections.fromAgent)
            group(L10n.string("attachment.summary.fromYou"), sections.fromUser)
            if !sections.expired.isEmpty { expired(sections.expired) }
            footer(isEmpty: sections.isEmpty)
        }
    }

    @ViewBuilder
    private func overview(_ list: OverviewAttachmentList, chat: Chat, viewer: String, hasRemoved: Bool) -> some View {
        let groups = Dictionary(grouping: list.attachments) {
            isRasterImageMediaType($0.file.mediaType) && !failedImageIDs.contains($0.id)
        }
        let images = groups[true] ?? []
        let files = groups[false] ?? []
        let imageLimit = 6, fileLimit = 3
        let hidden = max(images.count - imageLimit, 0) + max(files.count - fileLimit, 0)
        let shownImages = showAll ? images : Array(images.prefix(imageLimit))
        if list.options.count > 2 { filter(list) }
        if !images.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(shownImages) { item in
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay {
                            ImageAttachmentView(file: item.file, fillsTile: true) { failedImageIDs.insert(item.id) }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if list.options.count > 2 {
                                Text(verbatim: OverviewAttachmentList.source(item, ownerID: chat.ownerID, viewerID: viewer).label)
                                    .coderTextStyle(.caption, size: 11)
                                    .foregroundStyle(CoderColor.contentPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 4))
                                    .padding(4)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
                        .accessibilityHint(sourceLabel(item, chat: chat, viewer: viewer))
                }
            }
        }
        ForEach(showAll ? files : Array(files.prefix(fileLimit))) { item in
            VStack(alignment: .leading, spacing: 2) {
                FileAttachmentCard(file: item.file, fullWidth: true)
                if list.options.count > 2 {
                    Text(verbatim: sourceLabel(item, chat: chat, viewer: viewer))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
        }
        if hidden > 0 {
            Button(showAll ? L10n.string("attachment.overview.fewer") : L10n.format("attachment.overview.more", String(hidden))) {
                showAll.toggle()
            }
            .outlineActionStyle()
        }
        if hasRemoved {
            Text(L10n.string("attachment.overview.removed"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        footer(isEmpty: false)
            // Previous and next also reach the files behind "Show more".
            .onChange(of: images + files, initial: true) { _, shown in
                presenter?.files = shown.map {
                    AttachmentViewerFile($0.file, sender: OverviewAttachmentList.source($0, ownerID: chat.ownerID, viewerID: viewer).label)
                }
            }
    }

    private func filter(_ list: OverviewAttachmentList) -> some View {
        Menu {
            Picker(L10n.format("attachment.overview.filter", list.active.label), selection: Binding(
                get: { list.active }, set: { selected = $0 }
            )) {
                ForEach(list.options, id: \.self) { source in
                    let count = model.isComplete ? " (\(list.counts[source] ?? 0))" : ""
                    Text(verbatim: source.label + count).tag(source)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                    .symbolVariant(list.active == .all ? .none : .circle.fill)
                Text(verbatim: list.active.label)
            }
            .coderTextStyle(.callout)
            .foregroundStyle(list.active == .all ? CoderColor.contentSecondary : CoderColor.contentPrimary)
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.format("attachment.overview.filter", list.active.label))
    }

    private func sourceLabel(_ item: MessageAttachment, chat: Chat, viewer: String) -> String {
        let source = OverviewAttachmentList.source(item, ownerID: chat.ownerID, viewerID: viewer)
        if source == .agent { return L10n.string("attachment.overview.created") }
        if source == .you { return L10n.string("attachment.overview.addedByYou") }
        if (item.createdBy ?? chat.ownerID) == chat.ownerID,
           let name = nonEmpty(chat.ownerName) ?? nonEmpty(chat.ownerUsername) {
            return L10n.format("attachment.overview.addedBy", name)
        }
        return L10n.string("attachment.overview.addedByTeam")
    }

    private func header(count: Int?) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(count.map { L10n.format("attachment.summary.count", Self.number($0)) } ?? L10n.string("attachment.browser.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func group(_ label: String, _ attachments: [MessageAttachment]) -> some View {
        if !attachments.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(label)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(attachments) { attachment in
                    FileAttachmentCard(file: attachment.file, fullWidth: true)
                }
            }
        }
    }

    private func expired(_ attachments: [MessageAttachment]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showsExpired.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(L10n.format(
                        attachments.count == 1 ? "attachment.summary.expired.one" : "attachment.summary.expired.other",
                        Self.number(attachments.count)
                    ))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(showsExpired ? 0 : -90))
                }
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsExpired {
                Text(L10n.string("attachment.expiredExplanation"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(attachments) { attachment in
                    Label {
                        Text(verbatim: attachmentDisplayName(mediaType: attachment.file.mediaType, name: attachment.file.name))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "doc")
                    }
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                }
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
        } else if model.earlierFailed {
            HStack(spacing: 12) {
                Label(L10n.string("attachment.browser.loadFailed"), systemImage: "exclamationmark.circle")
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                Spacer(minLength: 0)
                Button(L10n.string("conversation.loadRetry")) { Task { await model.loadEarlier() } }
                    .outlineActionStyle()
            }
        } else if isEmpty {
            Text(L10n.string("attachment.browser.empty"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    /// `toLocaleString("en-US")`.
    private static func number(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
