import DesignKit
import Foundation
import SwiftUI

struct FilesView: View {
    @Bindable var model: FilesModel
    let isSupported: Bool
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasBackgrounded = false

    init(model: FilesModel, isSupported: Bool, onClose: @escaping () -> Void) {
        self.model = model
        self.isSupported = isSupported
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            FilesFolderView(model: model, folder: model.root, isSupported: isSupported, onClose: onClose)
                .navigationDestination(for: FilesPage.self) { page in
                    switch page {
                    case .folder(let folder):
                        FilesFolderView(model: model, folder: folder, isSupported: isSupported, onClose: onClose)
                    case .file(let file):
                        FileView(file: file, onClose: onClose)
                    }
                }
        }
        .onChange(of: scenePhase) { _, new in
            if new == .background, isSupported {
                wasBackgrounded = true
                Task { await model.leave() }
            } else if new == .active, wasBackgrounded {
                wasBackgrounded = false
                model.comeBack()
            }
        }
    }
}

private struct FilesFolderView: View {
    @Bindable var model: FilesModel
    @Bindable var folder: FilesFolder
    let isSupported: Bool
    let onClose: () -> Void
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
            .refreshable { await folder.reload() }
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
                        Task { await folder.reload() }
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
                  folder.searchFailure == nil {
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
                Task { await folder.reload() }
            }
        }
        .listRowBackground(CoderColor.surfacePrimary)
    }

    @ViewBuilder
    private func fileRow(_ entry: FileEntry, folder: Data) -> some View {
        let label = HStack(spacing: CoderMetrics.space12) {
            Image(systemName: entry.kind == .folder ? "folder.fill" : entry.kind == .file ? "doc" : "questionmark.square.dashed")
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: 24)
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
