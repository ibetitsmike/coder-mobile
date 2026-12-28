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
    @ObservationIgnored private let findBlock: @Sendable (FileHost) async throws -> TransferBlock?
    @ObservationIgnored private var transferTask: Task<Void, Never>?

    init(
        title: String,
        files: WorkspaceFiles,
        fileTransfers: FileTransfers? = nil,
        findBlock: @escaping @Sendable (FileHost) async throws -> TransferBlock?
    ) {
        self.title = title
        self.files = files
        self.fileTransfers = fileTransfers
        self.findBlock = findBlock
        root = FilesFolder(path: nil, files: files)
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

    func leave() async {
        root.stop()
        for page in path {
            if case .folder(let folder) = page { folder.stop() }
        }
        await files.close()
    }

    func comeBack() {
        if case .file(let file)? = path.last, file.preview == nil {
            Task { await file.load() }
        } else {
            current.loadIfNeeded()
        }
        Task { await checkTransfers() }
    }

    func close() async {
        fileTransfers?.pageClosed(owner: self)
        await leave()
    }
}
