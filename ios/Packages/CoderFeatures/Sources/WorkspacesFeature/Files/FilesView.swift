import DesignKit
import Foundation
import SwiftUI
import UIKit

struct FilesView: View {
    @Bindable var model: FilesModel
    let isSupported: Bool
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasBackgrounded = false
    @State private var isVisible = false
    @State private var exportFile: ExportedFile?
    @State private var exportIsShare = false
    @State private var showsFileImporter = false
    @State private var showsUploadQuestion = false

    init(model: FilesModel, isSupported: Bool, onClose: @escaping () -> Void) {
        self.model = model
        self.isSupported = isSupported
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            FilesFolderView(model: model, folder: model.root, isSupported: isSupported, onClose: onClose, onNewFolder: { newFolder(in: $0) }, onUpload: { showsFileImporter = true })
                .safeAreaInset(edge: .bottom) { transferBar }
                .navigationDestination(for: FilesPage.self) { page in
                    switch page {
                    case .folder(let folder):
                        FilesFolderView(model: model, folder: folder, isSupported: isSupported, onClose: onClose, onNewFolder: { newFolder(in: $0) }, onUpload: { showsFileImporter = true })
                            .safeAreaInset(edge: .bottom) { transferBar }
                    case .file(let file):
                        FileView(model: model, file: file, onClose: onClose)
                            .safeAreaInset(edge: .bottom) { transferBar }
                    }
                }
        }
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            model.upload(url)
        }
        .sheet(item: $exportFile, onDismiss: { finish() }) { file in
            if exportIsShare {
                ActivitySheet(items: [file.url])
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            } else {
                FileExportPicker(url: file.url) { finish() }
            }
        }
        .sheet(
            item: Binding(
                get: { model.editing.question },
                set: { if $0 == nil { dismissDeleteQuestion() } }
            ),
            onDismiss: { dismissDeleteQuestion() }
        ) { _ in
            FileDeleteSheet(model: model)
        }
        .sheet(
            item: Binding(
                get: { model.editing.newFolder },
                set: { if $0 == nil { model.editing.dismissFolder() } }
            ),
            onDismiss: { model.editing.dismissFolder() }
        ) { _ in
            FileNewFolderSheet(model: model)
        }
        .alert(uploadAlertTitle, isPresented: $showsUploadQuestion) {
            if let transfer = askingUpload, case .asking(let end) = transfer.state {
                if end == .exists {
                    Button(L10n.string("files.replace"), role: .destructive) {
                        showsUploadQuestion = false
                        model.fileTransfers?.replace()
                    }
                }
                if end == .name {
                    Button(L10n.string("files.uploadConfirm")) {
                        showsUploadQuestion = false
                        model.fileTransfers?.confirmName()
                    }
                } else {
                    Button(L10n.string("files.keepBoth")) {
                        showsUploadQuestion = false
                        model.fileTransfers?.keepBoth()
                    }
                }
                Button(L10n.string("files.cancel"), role: .cancel) {
                    showsUploadQuestion = false
                    model.fileTransfers?.cancel()
                }
            }
        } message: {
            if let transfer = askingUpload, case .asking(let end) = transfer.state {
                let text = switch end {
                case .name: L10n.string("files.uploadNameText")
                case .exists: L10n.string("files.uploadExistsText")
                default: L10n.string("files.uploadLinkText")
                }
                if let name = model.otherPlaceName(transfer) {
                    Text(verbatim: L10n.format(
                        "files.deleteWorkspace", fileNameText(name)
                    ) + "\n" + text)
                } else {
                    Text(verbatim: text)
                }
            }
        }
        .onChange(of: uploadQuestion, initial: true) { _, question in
            showsUploadQuestion = isVisible && question != nil
        }
        .onChange(of: model.editing.notice?.question.id, initial: true) { _, _ in
            if let notice = model.editing.notice {
                AccessibilityNotification.Announcement(noticeMessage(notice)).post()
            }
        }
        .onAppear {
            model.appear()
            isVisible = true
            presentReady()
            showsUploadQuestion = uploadQuestion != nil
        }
        .onDisappear {
            isVisible = false
            showsUploadQuestion = false
            // Runs up to its first wait now, so that it cannot undo an appear() that follows.
            Task.immediate { await model.close() }
        }
        .onChange(of: scenePhase) { _, new in
            if new == .active { presentReady() }
            if new == .background, isSupported {
                wasBackgrounded = true
                Task { await model.leave() }
            } else if new == .active, wasBackgrounded {
                wasBackgrounded = false
                model.comeBack()
            }
        }
        .onChange(of: readyTransfer?.url, initial: true) { _, _ in
            presentReady()
        }
    }

    @ViewBuilder
    private var transferBar: some View {
        if let transfers = model.fileTransfers {
            FilesTransferBar(transfers: transfers)
        } else {
            EmptyView()
        }
    }

    private var askingUpload: FileTransfers.Transfer? {
        guard let transfer = model.fileTransfers?.current,
              transfer.purpose == .upload,
              case .asking = transfer.state else { return nil }
        return transfer
    }

    private var uploadQuestion: UploadQuestionKey? {
        guard let transfer = askingUpload, case .asking(let end) = transfer.state else { return nil }
        return UploadQuestionKey(id: transfer.id, name: transfer.name, end: end)
    }

    private var uploadAlertTitle: String {
        guard let transfer = askingUpload, case .asking(let end) = transfer.state else { return "" }
        let name = fileNameText(transfer.name)
        return switch end {
        case .name: L10n.format("files.uploadNameTitle", name)
        case .exists: L10n.format("files.uploadExistsTitle", name)
        default: L10n.format("files.uploadLinkTitle", name)
        }
    }

    private var readyTransfer: (url: URL, purpose: FileTransfers.Purpose)? {
        guard isVisible, scenePhase == .active,
              let transfer = model.fileTransfers?.current,
              case .ready(let url) = transfer.state else { return nil }
        if transfer.purpose == .share, transfer.owner != ObjectIdentifier(model) {
            return nil
        }
        return (url, transfer.purpose)
    }

    private func presentReady() {
        guard exportFile == nil, let transfer = readyTransfer else { return }
        exportIsShare = transfer.purpose == .share
        exportFile = ExportedFile(url: transfer.url)
    }

    private func finish() {
        exportFile = nil
        model.fileTransfers?.finish()
    }

    private func dismissDeleteQuestion() {
        if model.editing.question != nil {
            model.editing.dismiss()
        }
    }

    private func newFolder(in folder: Data) {
        model.editing.askFolder(folder)
    }
}

private struct FilesTransferBar: View {
    @Bindable var transfers: FileTransfers
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        Group {
            if let transfer = transfers.current {
                switch transfer.state {
                case .running:
                    runningBar(transfer)
                case .failed(let error):
                    failedBar(transfer, error: error)
                case .done:
                    if transfer.purpose == .upload {
                        doneBar(transfer)
                    } else {
                        EmptyView()
                    }
                case .ready, .asking:
                    EmptyView()
                }
            }
        }
    }

    private func runningBar(_ transfer: FileTransfers.Transfer) -> some View {
        let title: String
        switch transfer.purpose {
        case .save:
            title = L10n.format("files.transferDownloading", transfer.name)
        case .share:
            title = L10n.format("files.transferPreparing", transfer.name)
        case .upload:
            title = L10n.format("files.uploading", fileNameText(transfer.name))
        }
        let progress = transfer.total.map { total in
            L10n.format("files.transferProgress", fileSizeText(transfer.done), fileSizeText(total))
        }
        let fraction: Double?
        if let total = transfer.total {
            fraction = total == 0 ? 0.0 : min(1, Double(transfer.done) / Double(total))
        } else {
            fraction = nil
        }
        return HStack(alignment: .center, spacing: CoderMetrics.space12) {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                Text(verbatim: title)
                if let progress {
                    Text(verbatim: progress)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityHidden(true)
                }
                if let fraction {
                    ProgressView(value: fraction)
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(progress ?? "")
            Spacer(minLength: 0)
            Button(L10n.string("files.cancel")) {
                transfers.cancel()
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfacePrimary)
    }

    private func failedBar(_ transfer: FileTransfers.Transfer, error: any Error) -> some View {
        let message = transfer.purpose == .upload
            ? uploadFailureMessage(error, name: transfer.name)
            : transferFailureMessage(error)
        return HStack(spacing: CoderMetrics.space12) {
            Text(verbatim: message)
                .foregroundStyle(CoderColor.destructive)
            Spacer(minLength: 0)
            Button(L10n.string("files.dismiss")) {
                transfers.finish()
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfacePrimary)
    }

    private func doneBar(_ transfer: FileTransfers.Transfer) -> some View {
        let id = transfer.id
        return HStack(spacing: CoderMetrics.space12) {
            Text(verbatim: L10n.format("files.uploaded", fileNameText(transfer.name)))
            Spacer(minLength: 0)
            Button(L10n.string("files.dismiss")) {
                transfers.finish()
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfacePrimary)
        .task(id: "\(id)-\(voiceOver)") {
            guard !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard transfers.current?.id == id else { return }
            transfers.finish()
        }
    }
}

private struct FileExportPicker: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish()
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish()
        }
    }
}

private struct FilesFolderView: View {
    @Bindable var model: FilesModel
    @Bindable var folder: FilesFolder
    let isSupported: Bool
    let onClose: () -> Void
    let onNewFolder: (Data) -> Void
    let onUpload: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if isSupported {
                supportedContent
            } else {
                ContentUnavailableView {
                    Text(L10n.string("files.unsupported"))
                }
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(Text(verbatim: title))
        .navigationSubtitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .close, action: onClose)
            }
            if isSupported, folder.listing != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(L10n.string("files.upload"), systemImage: "arrow.up.doc") {
                            onUpload()
                        }
                        .disabled(model.transfers != .allowed || model.fileTransfers?.isBusy == true)
                        // Menus drop the subtitles of disabled items.
                        if case .blocked(let block) = model.transfers {
                            Text(verbatim: transferBlockMessage(block))
                        }
                        Button(L10n.string("files.newFolder"), systemImage: "folder.badge.plus") {
                            if let listing = folder.listing {
                                onNewFolder(listing.folder)
                            }
                        }
                    } label: {
                        Label(L10n.string("files.add"), systemImage: "plus")
                    }
                }
            }
        }
        .modifier(FilesTitleMenuModifier(
            parents: isSupported ? (folder.path.map { model.parents(of: $0) } ?? []) : [],
            open: { model.open(folder: $0) }
        ))
    }

    private var title: String {
        guard let path = folder.path else { return L10n.string("files.title") }
        let text = String(decoding: path, as: UTF8.self)
        if text == "/" { return "/" }
        return fileNameText(text.split(separator: "/").last.map(String.init) ?? text)
    }

    private func reload() async {
        await folder.reload()
        await model.checkTransfers()
    }

    private var supportedContent: some View {
        content
            .task {
                folder.loadIfNeeded()
                await model.checkTransfers()
            }
            .searchable(text: $folder.query, prompt: L10n.string("files.searchPlaceholder"))
            .onSubmit(of: .search) { folder.search() }
            .onChange(of: folder.query) { _, query in
                if query.isEmpty, folder.results != nil || folder.searchFailure != nil || folder.isSearching {
                    folder.clearSearch()
                }
            }
            .refreshable { await reload() }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    @ViewBuilder
    private var content: some View {
        if folder.listing == nil {
            if let error = folder.failure ?? folder.searchFailure {
                ContentUnavailableView {
                    Text(verbatim: filesMessage(error))
                } actions: {
                    Button(L10n.string("error.retry")) {
                        Task { await reload() }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let shown = folder.results ?? folder.listing,
                  shown.entries.isEmpty,
                  !folder.isSearching,
                  folder.failure == nil,
                  folder.searchFailure == nil,
                  model.editing.notice == nil {
            list
                .overlay {
                    ContentUnavailableView {
                        Text(verbatim: folder.results != nil
                            ? L10n.string("files.emptySearch")
                            : L10n.string("files.emptyFolder"))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let notice = model.editing.notice {
                noticeRow(notice)
            }
            if let error = folder.failure ?? folder.searchFailure {
                errorRow(error)
            }
            if folder.isSearching {
                HStack(spacing: CoderMetrics.space8) {
                    ProgressView()
                    Text(L10n.string("files.searching"))
                }
                .listRowBackground(CoderColor.surfacePrimary)
            }
            if let shown = folder.results ?? folder.listing {
                ForEach(shown.entries, id: \.name) { entry in
                    fileRow(entry, folder: shown.folder)
                        .listRowBackground(CoderColor.surfacePrimary)
                }
                if shown.hasMore {
                    Text(L10n.string(folder.results != nil ? "files.moreResults" : "files.moreEntries"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(CoderColor.surfacePrimary)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func errorRow(_ error: any Error) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            Text(verbatim: filesMessage(error))
                .foregroundStyle(CoderColor.destructive)
            Spacer(minLength: 0)
            Button(L10n.string("error.retry")) {
                Task { await reload() }
            }
        }
        .listRowBackground(CoderColor.surfacePrimary)
    }

    private func noticeRow(_ notice: FileEditing.Notice) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            Text(verbatim: noticeMessage(notice))
                .foregroundStyle(CoderColor.destructive)
            Spacer(minLength: 0)
            Button(L10n.string("files.dismiss")) {
                model.editing.dismissNotice()
            }
        }
        .listRowBackground(CoderColor.surfacePrimary)
    }

    @ViewBuilder
    private func fileRow(_ entry: FileEntry, folder: Data) -> some View {
        let label = HStack(spacing: CoderMetrics.space12) {
            Image(systemName: entry.kind == .folder ? "folder.fill" : entry.kind == .file ? "doc" : "questionmark.square.dashed")
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(verbatim: fileNameText(entry.text))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .truncationMode(.middle)
                    if entry.isLink {
                        Image(systemName: "arrow.up.right.square")
                            .imageScale(.small)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .accessibilityLabel(L10n.string("files.link"))
                    }
                }
                Text(verbatim: details(for: entry))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if entry.kind == .folder {
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        let row = Group {
            if entry.kind == .folder || entry.kind == .file {
                Button {
                    model.open(entry, in: folder)
                } label: {
                    label
                }
                .buttonStyle(.plain)
            } else {
                label
            }
        }
        row
            .contextMenu {
                deleteButton(entry, folder: folder)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                deleteButton(entry, folder: folder)
            }
    }

    private func deleteButton(_ entry: FileEntry, folder: Data) -> some View {
        Button(L10n.string("files.delete"), systemImage: "trash", role: .destructive) {
            model.editing.ask(folder: folder, entry: entry)
        }
        .tint(CoderColor.destructive)
    }

    private func details(for entry: FileEntry) -> String {
        let date = entry.modified.formatted(date: .numeric, time: .shortened)
        switch entry.kind {
        case .folder:
            return date
        case .file:
            let size = fileSizeText(entry.size)
            return String(format: "%1$@ · %2$@", size, date)
        case .other:
            return L10n.string("files.cannotOpen")
        }
    }
}

private func noticeMessage(_ notice: FileEditing.Notice) -> String {
    changeFailureMessage(
        notice.error,
        name: fileNameText(String(decoding: notice.question.name, as: UTF8.self)),
        all: notice.question.all
    )
}

private struct UploadQuestionKey: Equatable {
    let id: UUID
    let name: String
    let end: FileEnd
}

private struct FilesTitleMenuModifier: ViewModifier {
    let parents: [Data]
    let open: (Data) -> Void

    func body(content: Content) -> some View {
        if parents.isEmpty {
            content
        } else {
            content.toolbarTitleMenu {
                ForEach(parents, id: \.self) { parent in
                    Button {
                        open(parent)
                    } label: {
                        Text(verbatim: fileNameText(String(decoding: parent, as: UTF8.self)))
                    }
                }
            }
        }
    }
}
