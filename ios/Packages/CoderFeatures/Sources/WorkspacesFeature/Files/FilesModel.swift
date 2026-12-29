import Foundation
import Observation

enum FilesPage: Hashable {
    case folder(FilesFolder)
    case file(FileViewModel)
}

@MainActor
@Observable
final class FilesModel: Identifiable {
    enum Transfers: Equatable {
        case unknown, allowed, blocked(TransferBlock)
    }

    let title: String
    let root: FilesFolder
    var path: [FilesPage] = []
    private(set) var transfers = Transfers.unknown

    var current: FilesFolder {
        for page in path.reversed() {
            if case .folder(let folder) = page { return folder }
        }
        return root
    }

    @ObservationIgnored let files: WorkspaceFiles
    @ObservationIgnored let fileTransfers: FileTransfers?
    @ObservationIgnored let changes: FileChanges
    @ObservationIgnored private let backgroundTask: @MainActor () -> @MainActor () -> Void
    @ObservationIgnored lazy var editing: FileEditing = FileEditing(
        changes: changes, backgroundTask: backgroundTask
    ) { [weak self] in self?.filesChanged() }
    let otherWorkspaceName: String?
    @ObservationIgnored private let workspaceID: String
    @ObservationIgnored private let agentID: String
    @ObservationIgnored private let agentName: String
    @ObservationIgnored private let findBlock: @Sendable (FileHost) async throws -> TransferBlock?
    @ObservationIgnored private var transferTask: Task<Void, Never>?
    @ObservationIgnored private var changeListenerID: UUID?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var isAway = false

    init(
        title: String,
        files: WorkspaceFiles,
        changes: FileChanges,
        workspaceID: String,
        agentID: String,
        agentName: String,
        otherWorkspaceName: String?,
        backgroundTask: @escaping @MainActor () -> @MainActor () -> Void = { {} },
        fileTransfers: FileTransfers? = nil,
        findBlock: @escaping @Sendable (FileHost) async throws -> TransferBlock?
    ) {
        self.title = title
        self.files = files
        self.fileTransfers = fileTransfers
        self.changes = changes
        self.backgroundTask = backgroundTask
        self.workspaceID = workspaceID
        self.agentID = agentID
        self.agentName = agentName
        self.otherWorkspaceName = otherWorkspaceName
        self.findBlock = findBlock
        root = FilesFolder(path: nil, files: files)
        listen()
    }

    private func listen() {
        changeListenerID = fileTransfers?.listen(workspace: workspaceID, agent: agentID) { [weak self] in
            self?.filesChanged()
        }
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    func open(_ entry: FileEntry, in folder: Data) {
        let destination = folder.child(entry.name)
        switch entry.kind {
        case .folder:
            path.append(.folder(FilesFolder(path: destination, files: files)))
        case .file:
            path.append(.file(FileViewModel(path: destination, entry: entry, files: files)))
        case .other:
            return
        }
    }

    func open(folder: Data) {
        if root.path == folder {
            path.removeAll()
            return
        }
        if let index = path.firstIndex(where: { page in
            guard case .folder(let candidate) = page else { return false }
            return candidate.path == folder
        }) {
            path.removeSubrange((index + 1)...)
            return
        }
        path.append(.folder(FilesFolder(path: folder, files: files)))
    }

    func parents(of folder: Data) -> [Data] {
        var result: [Data] = []
        var current = folder
        while let parent = current.parentPath() {
            result.append(parent)
            current = parent
        }
        return result
    }

    func checkTransfers() async {
        guard transfers == .unknown else { return }
        if let task = transferTask {
            await task.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let host = try await self.files.host()
                let block = try await self.findBlock(host)
                self.transfers = block.map { Transfers.blocked($0) } ?? .allowed
            } catch {
            }
            self.transferTask = nil
        }
        transferTask = task
        await task.value
    }

    private func markStale() {
        root.markStale()
        for page in path {
            if case .folder(let folder) = page { folder.markStale() }
        }
    }

    private func filesChanged() {
        markStale()
        if !isAway { current.loadIfNeeded() }
    }

    func upload(_ url: URL) {
        guard let folder = current.listing?.folder else { return }
        fileTransfers?.upload(
            url, name: url.lastPathComponent, to: folder,
            place: FileTransfers.UploadPlace(
                workspace: workspaceID, agent: agentID,
                workspaceName: otherWorkspaceName ?? title, agentName: agentName
            ),
            owner: self, changes: changes
        )
    }

    func otherPlaceName(_ transfer: FileTransfers.Transfer) -> String? {
        guard let place = transfer.place,
              place.workspace != workspaceID || place.agent != agentID else { return nil }
        if place.workspace == workspaceID {
            return "\(place.workspaceName).\(place.agentName)"
        }
        return place.workspaceName
    }

    func leave() async {
        isAway = true
        editing.leave()
        root.stop()
        for page in path {
            if case .folder(let folder) = page { folder.stop() }
        }
        await files.close()
    }

    func comeBack() {
        isAway = false
        editing.comeBack()
        if case .file(let file)? = path.last, file.preview == nil {
            Task { await file.load() }
        } else {
            current.loadIfNeeded()
        }
        Task { await checkTransfers() }
    }

    func appear() {
        guard isClosed else { return }
        isClosed = false
        listen()
        markStale()
        comeBack()
    }

    func close() async {
        isClosed = true
        fileTransfers?.pageClosed(owner: self)
        if let changeListenerID {
            fileTransfers?.stopListening(changeListenerID)
            self.changeListenerID = nil
        }
        editing.close()
        await leave()
    }
}
