import Foundation
import Observation

@MainActor
@Observable
final class FileEditing {
    struct DeleteQuestion: Identifiable {
        let id = UUID()
        let folder: Data
        let name: Data
        let kind: FileKind
        let isLink: Bool
        var content: Content = .none

        enum Content {
            case none, counting, counted(FileCount), failed(any Error)
        }

        var all: Bool { kind == .folder && !isLink }

        init(folder: Data, name: Data, kind: FileKind, isLink: Bool) {
            self.folder = folder
            self.name = name
            self.kind = kind
            self.isLink = isLink
        }
    }

    struct NewFolder: Identifiable {
        let id = UUID()
        let folder: Data
        var error: (any Error)?
        var isRunning = false

        init(folder: Data) {
            self.folder = folder
        }
    }

    struct Notice {
        let error: any Error
        let question: DeleteQuestion
    }

    @ObservationIgnored private let changes: FileChanges
    @ObservationIgnored private let backgroundTask: @MainActor () -> @MainActor () -> Void
    @ObservationIgnored private let changed: @MainActor () -> Void
    @ObservationIgnored private var countTask: Task<Void, Never>?
    @ObservationIgnored private var countGeneration = 0
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private var closeGeneration = 0
    @ObservationIgnored private var closeRequested = false

    private(set) var question: DeleteQuestion?
    private(set) var newFolder: NewFolder?
    private(set) var notice: Notice?
    private(set) var isDeleting = false

    init(
        changes: FileChanges,
        backgroundTask: @escaping @MainActor () -> @MainActor () -> Void = { {} },
        changed: @escaping @MainActor () -> Void
    ) {
        self.changes = changes
        self.backgroundTask = backgroundTask
        self.changed = changed
    }

    func ask(folder: Data, entry: FileEntry) {
        guard !isDeleting else { return }
        clearNotice()
        cancelCount()
        let location = fileLocation(folder, entry.name)
        let asked = DeleteQuestion(
            folder: location.folder, name: location.name,
            kind: entry.kind, isLink: entry.isLink
        )
        question = asked
        if asked.all {
            var counting = asked
            counting.content = .counting
            question = counting
            count(counting)
        }
    }

    private func count(_ asked: DeleteQuestion) {
        countGeneration += 1
        let generation = countGeneration
        let closing = closeTask
        let task = Task { @MainActor in
            if let closing { await closing.value }
            do {
                let result = try await changes.count(asked.folder, asked.name, limit: 1_000)
                if generation == countGeneration,
                   let current = question, current.id == asked.id,
                   case .counting = current.content {
                    var updated = current
                    updated.content = .counted(result)
                    question = updated
                }
            } catch {
                if !Task.isCancelled, !(error is CancellationError),
                   generation == countGeneration,
                   let current = question, current.id == asked.id,
                   case .counting = current.content {
                    var updated = current
                    updated.content = .failed(error)
                    question = updated
                }
            }
            if generation == countGeneration { countTask = nil }
            closeIfIdle()
        }
        countTask = task
    }

    func delete() {
        clearNotice()
        guard let asked = question, !isDeleting else { return }
        switch asked.content {
        case .none, .counted(_): break
        case .counting, .failed: return
        }
        isDeleting = true
        let endBackground = backgroundTask()
        let closing = closeTask
        Task { @MainActor in
            if let closing { await closing.value }
            var refresh = false
            do {
                try await changes.delete(asked.folder, asked.name, all: asked.all)
                if question?.id == asked.id { question = nil }
                refresh = true
            } catch {
                if question?.id == asked.id { question = nil }
                notice = Notice(error: error, question: asked)
                refresh = refreshesAfterDelete(error)
            }
            endBackground()
            isDeleting = false
            closeIfIdle()
            if refresh { changed() }
        }
    }

    func dismiss() {
        guard !isDeleting else { return }
        cancelCount()
        question = nil
        clearNotice()
        closeIfIdle()
    }

    func dismissNotice() {
        clearNotice()
    }

    func askFolder(_ folder: Data) {
        guard newFolder?.isRunning != true else { return }
        clearNotice()
        newFolder = NewFolder(folder: folder)
    }

    func dismissFolder() {
        guard newFolder?.isRunning != true else { return }
        newFolder = nil
    }

    func createFolder(_ text: String) {
        guard var state = newFolder, !state.isRunning else { return }
        clearNotice()
        guard let name = fileName(text) else {
            state.error = FileFailure(end: .name, detail: "")
            newFolder = state
            return
        }
        state.error = nil
        state.isRunning = true
        newFolder = state
        let endBackground = backgroundTask()
        let closing = closeTask
        Task { @MainActor in
            if let closing { await closing.value }
            var refresh = false
            do {
                try await changes.newFolder(state.folder, name)
                if newFolder?.id == state.id { newFolder = nil }
                refresh = true
            } catch {
                if newFolder?.id == state.id { state.error = error }
                refresh = refreshesFolder(error)
            }
            endBackground()
            state.isRunning = false
            if newFolder?.id == state.id { newFolder = state }
            closeIfIdle()
            if refresh { changed() }
        }
    }

    func leave() {
        closeRequested = true
        cancelCount()
        if !isDeleting, var asked = question, asked.all {
            asked.content = .counting
            question = asked
        }
        closeIfIdle()
    }

    func comeBack() {
        closeRequested = false
        guard let asked = question, case .counting = asked.content, countTask == nil else { return }
        count(asked)
    }

    func close() {
        leave()
    }

    private func cancelCount() {
        countGeneration += 1
        countTask?.cancel()
        countTask = nil
    }

    private func closeIfIdle() {
        guard closeRequested, !isDeleting, newFolder?.isRunning != true else { return }
        closeRequested = false
        closeGeneration += 1
        let generation = closeGeneration
        let task = Task { @MainActor in
            await changes.close()
            if generation == closeGeneration { closeTask = nil }
        }
        closeTask = task
    }

    private func clearNotice() {
        notice = nil
    }

    private func refreshesAfterDelete(_ error: any Error) -> Bool {
        if error is ChangeUnknown { return true }
        guard let failure = error as? FileFailure else { return false }
        switch failure.end {
        case .home, .mount, .name, .denied: return false
        default: return true
        }
    }

    private func refreshesFolder(_ error: any Error) -> Bool {
        if error is ChangeUnknown { return true }
        guard let failure = error as? FileFailure else { return false }
        return failure.end == .gone || failure.end == .moved
    }
}
