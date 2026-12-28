import Foundation
import Observation
import Synchronization

@MainActor
@Observable
public final class FileTransfers {
    enum Purpose { case save, share }

    struct Transfer: Identifiable {
        let id: UUID
        let name: String
        let purpose: Purpose
        let owner: ObjectIdentifier
        var done: Int64 = 0
        var total: Int64?
        var state: State = .running

        enum State {
            case running, ready(URL), failed(any Error)
        }
    }

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let backgroundTask: @MainActor (
        _ onExpire: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var endBackground: (@MainActor () -> Void)?
    private(set) var current: Transfer?

    var isBusy: Bool {
        if case .running? = current?.state { return true }
        return false
    }

    public init(
        folder: URL = FileManager.default.temporaryDirectory.appending(path: "workspace-files"),
        backgroundTask: @escaping @MainActor (
            _ onExpire: @escaping @MainActor () -> Void
        ) -> @MainActor () -> Void = { _ in {} }
    ) {
        self.folder = folder
        self.backgroundTask = backgroundTask
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]
        )
    }

    func start(_ path: Data, name: String, purpose: Purpose, owner: AnyObject, files: WorkspaceFiles) {
        guard !isBusy else { return }
        drop()
        let id = UUID()
        current = Transfer(id: id, name: name, purpose: purpose, owner: ObjectIdentifier(owner))
        let session = files.newSession()
        let lastProgress = Mutex<ContinuousClock.Instant?>(nil)
        let progress: @Sendable (Int64, Int64) -> Void = { done, total in
            let now = ContinuousClock.now
            let shouldReport = lastProgress.withLock { last in
                if let last, now - last < .milliseconds(100) { return false }
                last = now
                return true
            }
            if shouldReport { Task { @MainActor in self.report(id, done, total) } }
        }
        task = Task {
            await self.run(id: id, path: path, name: name, session: session, progress: progress)
        }
        endBackground = backgroundTask { [weak self] in self?.expire(id) }
    }

    func cancel() {
        guard isBusy else { return }
        drop()
    }

    func finish() {
        guard !isBusy else { return }
        drop()
    }

    func pageClosed(owner: AnyObject) {
        guard let transfer = current,
              transfer.owner == ObjectIdentifier(owner),
              transfer.purpose == .share else { return }
        drop()
    }

    public func close() {
        drop()
        try? FileManager.default.removeItem(at: folder)
    }

    private func directory(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }
    private func run(
        id: UUID, path: Data, name: String, session: WorkspaceFiles,
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async {
        var failure: (any Error)?
        do {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(
                at: directory(id), withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]
            )
            let target = directory(id).appending(path: safeFileName(name))
            try await session.download(path, to: target, progress: progress)
        } catch {
            failure = error
        }
        await session.close()
        ended(id, failure)
    }

    private func report(_ id: UUID, _ done: Int64, _ total: Int64) {
        guard var transfer = current, transfer.id == id, case .running = transfer.state else { return }
        transfer.done = max(transfer.done, done)
        transfer.total = total
        current = transfer
    }

    private func ended(_ id: UUID, _ failure: (any Error)?) {
        guard let transfer = current, transfer.id == id, case .running = transfer.state else {
            try? FileManager.default.removeItem(at: directory(id))
            return
        }
        if let failure {
            var failed = transfer
            failed.state = .failed(failure)
            current = failed
            try? FileManager.default.removeItem(at: directory(id))
        } else {
            var ready = transfer
            ready.done = ready.total ?? ready.done
            ready.state = .ready(directory(id).appending(path: safeFileName(ready.name)))
            current = ready
        }
        task = nil
        if let endBackground {
            self.endBackground = nil
            endBackground()
        }
    }

    private func expire(_ id: UUID) {
        guard current?.id == id, isBusy else { return }
        task?.cancel()
        ended(id, FileSessionError.connectionLost)
    }

    private func drop() {
        task?.cancel()
        task = nil
        if let endBackground {
            self.endBackground = nil
            endBackground()
        }
        if let current {
            try? FileManager.default.removeItem(at: directory(current.id))
        }
        current = nil
    }
}

func safeFileName(_ name: String) -> String {
    var safe = ""
    for character in name {
        if character == "/" || character.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0)
        }) {
            safe.append("_")
        } else {
            safe.append(character)
        }
    }
    if safe.isEmpty || safe == "." || safe == ".." { safe = "file" }

    if let dot = safe.lastIndex(of: "."), dot > safe.startIndex {
        let ending = String(safe[dot...])
        if ending.utf8.count <= 200 {
            let base = String(safe[..<dot])
            let result = truncateUTF8(base, to: 200 - ending.utf8.count) + ending
            if !result.isEmpty { return result }
        }
    }
    let result = truncateUTF8(safe, to: 200)
    return result.isEmpty || result == "." || result == ".." ? "file" : result
}

private func truncateUTF8(_ text: String, to limit: Int) -> String {
    var result = ""
    var count = 0
    for character in text {
        let size = character.utf8.count
        if count + size > limit { break }
        result.append(character)
        count += size
    }
    return result
}
