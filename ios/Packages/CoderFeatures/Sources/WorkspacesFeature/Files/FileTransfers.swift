import CoderModels
import Foundation
import Observation
import Synchronization

@MainActor
@Observable
public final class FileTransfers {
    enum Purpose { case save, share, upload }

    struct UploadPlace {
        let workspace: String
        let agent: String
        let workspaceName: String
        let agentName: String
    }

    struct Transfer: Identifiable {
        let id: UUID
        var name: String
        let purpose: Purpose
        let owner: ObjectIdentifier
        var place: UploadPlace?
        var done: Int64 = 0
        var total: Int64?
        var state: State = .running

        enum State {
            case running, ready(URL), asking(FileEnd), done, failed(any Error)
        }
    }

    private enum UploadAnswer: Sendable { case confirm, replace, keepBoth }

    private struct ChangeListener {
        let workspace: String
        let agent: String
        let action: @MainActor () -> Void
    }

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let backgroundTask: @MainActor (
        _ onExpire: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var endBackground: (@MainActor () -> Void)?
    @ObservationIgnored private var uploadAnswer: (
        id: UUID, end: FileEnd, continuation: CheckedContinuation<UploadAnswer, any Error>
    )?
    @ObservationIgnored private var uploadCancellations: Set<UUID> = []
    @ObservationIgnored private var savingUpload: UUID?
    @ObservationIgnored private var listeners: [UUID: ChangeListener] = [:]
    private(set) var current: Transfer?

    var isBusy: Bool {
        if case .running? = current?.state { return true }
        if case .asking? = current?.state { return true }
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
        current = Transfer(
            id: id, name: name, purpose: purpose, owner: ObjectIdentifier(owner), place: nil
        )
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

    func upload(
        _ url: URL, name: String, to folder: Data,
        place: UploadPlace, owner: AnyObject, changes: FileChanges
    ) {
        guard !isBusy else { return }
        drop()
        guard let nameData = fileName(name) else {
            current = Transfer(
                id: UUID(), name: name, purpose: .upload, owner: ObjectIdentifier(owner),
                place: place,
                done: 0, total: nil,
                state: .failed(FileFailure(end: .name, detail: ""))
            )
            return
        }
        // The picker's access ends when it is stopped, so it is held until the upload has ended.
        let accessing = url.startAccessingSecurityScopedResource()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .flatMap { $0.map(Int64.init) }
        let id = UUID()
        current = Transfer(
            id: id, name: name, purpose: .upload, owner: ObjectIdentifier(owner),
            place: place, total: size
        )
        task = Task {
            await self.runUpload(
                id: id, url: url, name: nameData, folder: folder, size: size,
                changes: changes, workspace: place.workspace, agent: place.agent
            )
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        endBackground = backgroundTask { [weak self] in self?.expire(id) }
    }

    func listen(
        workspace: String, agent: String, _ action: @escaping @MainActor () -> Void
    ) -> UUID {
        let id = UUID()
        listeners[id] = ChangeListener(workspace: workspace, agent: agent, action: action)
        return id
    }

    func stopListening(_ id: UUID) {
        listeners.removeValue(forKey: id)
    }

    func cancel() {
        guard isBusy else { return }
        if let current, current.purpose == .upload {
            uploadCancellations.insert(current.id)
            task?.cancel()
            cancelAnswer()
            return
        }
        drop()
    }

    /// Answers the question about an unusual name, asked as `.name`.
    func confirmName() {
        guard let current, case .asking(.name) = current.state,
              let answer = uploadAnswer, answer.id == current.id, answer.end == .name else { return }
        uploadAnswer = nil
        answer.continuation.resume(returning: .confirm)
    }

    func replace() {
        guard let current, case .asking(.exists) = current.state,
              let answer = uploadAnswer, answer.id == current.id, answer.end == .exists else { return }
        uploadAnswer = nil
        answer.continuation.resume(returning: .replace)
    }

    func keepBoth() {
        guard let current, case .asking(let end) = current.state, end != .name,
              let answer = uploadAnswer, answer.id == current.id, answer.end == end else { return }
        uploadAnswer = nil
        answer.continuation.resume(returning: .keepBoth)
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

    private func runUpload(
        id: UUID, url: URL, name: Data, folder: Data, size: Int64?,
        changes: FileChanges, workspace: String, agent: String
    ) async {
        let upload = changes.upload()
        let lastProgress = Mutex<ContinuousClock.Instant?>(nil)
        let progress: @Sendable (Int64) -> Void = { sent in
            let now = ContinuousClock.now
            let shouldReport = lastProgress.withLock { last in
                if let last, now - last < .milliseconds(100) { return false }
                last = now
                return true
            }
            if shouldReport { Task { @MainActor in self.report(id, sent, size) } }
        }
        var failure: (any Error)?
        var saved = false
        do {
            try Task.checkCancellation()
            // Before anything is sent (DECISIONS P100).
            let text = String(decoding: name, as: UTF8.self)
            if text.hasPrefix(".") || HiddenCharacters.count(in: text, isFile: false) > 0 {
                _ = try await waitForAnswer(id, .name)
            }
            try await upload.send(url, size: size, to: folder, name: name, progress: progress)
            var number = 0
            var replace = false
            while !saved {
                try Task.checkCancellation()
                guard var transfer = current, transfer.id == id else { throw CancellationError() }
                let target = number == 0 ? name : keepBothName(name, number)
                transfer.name = String(decoding: target, as: UTF8.self)
                current = transfer
                savingUpload = id
                do {
                    try await upload.save(target, replace: replace)
                    savingUpload = nil
                    saved = true
                } catch let error as FileFailure {
                    savingUpload = nil
                    if error.end == .gone && replace {
                        replace = false
                        continue
                    }
                    guard error.end == .exists || error.end == .link else { throw error }
                    if number == 0 || error.end == .link {
                        let answer = try await waitForAnswer(id, error.end)
                        replace = answer == .replace && error.end == .exists
                    } else {
                        replace = false
                    }
                    if !replace {
                        number += 1
                        if number > 99 { throw error }
                    }
                }
            }
        } catch {
            failure = error
        }
        if uploadCancellations.contains(id) { failure = CancellationError() }
        await upload.discard()
        finishUpload(id, failure)
        if saved || failure is ChangeUnknown || (failure is CancellationError && savingUpload == id) {
            notifyChanged(workspace: workspace, agent: agent)
        }
        if savingUpload == id { savingUpload = nil }
    }

    private func waitForAnswer(_ id: UUID, _ end: FileEnd) async throws -> UploadAnswer {
        try Task.checkCancellation()
        guard var transfer = current, transfer.id == id else { throw CancellationError() }
        transfer.state = .asking(end)
        current = transfer
        let answer = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<UploadAnswer, any Error>) in
            uploadAnswer = (id: id, end: end, continuation: continuation)
        }
        guard var running = current, running.id == id else { throw CancellationError() }
        running.state = .running
        current = running
        try Task.checkCancellation()
        return answer
    }

    private func finishUpload(_ id: UUID, _ failure: (any Error)?) {
        let canceled = uploadCancellations.remove(id) != nil
        guard let transfer = current, transfer.id == id else { return }
        if canceled {
            current = nil
            task = nil
            if let endBackground {
                self.endBackground = nil
                endBackground()
            }
            return
        }
        guard case .running = transfer.state else { return }
        var ended = transfer
        if let failure {
            ended.state = .failed(failure)
        } else {
            ended.done = ended.total ?? ended.done
            ended.state = .done
        }
        current = ended
        task = nil
        if let endBackground {
            self.endBackground = nil
            endBackground()
        }
    }

    private func notifyChanged(workspace: String, agent: String) {
        for listener in Array(listeners.values)
        where listener.workspace == workspace && listener.agent == agent {
            listener.action()
        }
    }

    private func report(_ id: UUID, _ done: Int64, _ total: Int64?) {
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
        if case .asking? = current?.state { return }
        let changeUnknown = savingUpload == id
        task?.cancel()
        if current?.purpose == .upload {
            finishUpload(id, changeUnknown ? ChangeUnknown() : FileSessionError.connectionLost)
        } else {
            ended(id, FileSessionError.connectionLost)
        }
    }

    private func cancelAnswer() {
        guard let current, current.purpose == .upload,
              let answer = uploadAnswer, answer.id == current.id else { return }
        uploadAnswer = nil
        answer.continuation.resume(throwing: CancellationError())
    }

    private func drop() {
        if let current, current.purpose == .upload, isBusy {
            uploadCancellations.insert(current.id)
        }
        task?.cancel()
        cancelAnswer()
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
