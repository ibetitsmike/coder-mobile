import Foundation
import Observation

@MainActor
@Observable
final class FilesFolder: Identifiable, Hashable {
    private(set) var listing: FileListing?
    private(set) var isLoading = false
    private(set) var isStale = false
    private(set) var failure: (any Error)?
    var query = ""
    private(set) var results: FileListing?
    private(set) var isSearching = false
    private(set) var searchFailure: (any Error)?

    @ObservationIgnored private let initialPath: Data?
    @ObservationIgnored private let files: WorkspaceFiles
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var searchGeneration = 0

    init(path: Data?, files: WorkspaceFiles) {
        initialPath = path
        self.files = files
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    nonisolated static func == (lhs: FilesFolder, rhs: FilesFolder) -> Bool {
        lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }

    var path: Data? { listing?.folder ?? initialPath }

    func loadIfNeeded() {
        guard !isLoading || isStale else { return }
        if isStale, results != nil || searchFailure != nil || isSearching {
            search()
            return
        }
        guard listing == nil || isStale else { return }
        _ = beginLoad()
    }

    func markStale() {
        isStale = true
    }

    func reload() async {
        if results != nil || searchFailure != nil {
            search()
            if let task = searchTask {
                await task.value
            }
            return
        }
        let task = beginLoad()
        await task.value
    }

    func search() {
        guard let listing else { return }
        query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            clearSearch()
            return
        }
        _ = beginSearch(folder: listing.folder, text: query)
    }

    func clearSearch() {
        searchGeneration += 1
        searchTask?.cancel()
        query = ""
        results = nil
        searchFailure = nil
        isSearching = false
        if isStale { loadIfNeeded() }
    }

    func stop() {
        loadGeneration += 1
        searchGeneration += 1
        loadTask?.cancel()
        searchTask?.cancel()
        if isLoading { isStale = true }
        isLoading = false
        isSearching = false
        failure = nil
        searchFailure = nil
    }

    private func beginLoad() -> Task<Void, Never> {
        loadGeneration += 1
        let generation = loadGeneration
        let previous = loadTask
        previous?.cancel()
        isStale = false
        failure = nil
        isLoading = true
        let task = Task { [weak self] in
            guard let self else { return }
            // Canceling closes the session. Wait for a request already queued
            // there so it fails before this generation starts a new request.
            await previous?.value
            guard generation == self.loadGeneration else { return }
            do {
                let folder: Data
                if let initialPath = self.initialPath {
                    folder = initialPath
                } else {
                    folder = try await self.files.host().folder
                }
                let listing = try await self.files.list(folder)
                guard generation == self.loadGeneration else { return }
                self.listing = listing
            } catch {
                guard generation == self.loadGeneration else { return }
                self.isStale = true
                self.failure = error
            }
            self.isLoading = false
        }
        loadTask = task
        return task
    }

    private func beginSearch(folder: Data, text: String) -> Task<Void, Never> {
        searchGeneration += 1
        let generation = searchGeneration
        let previous = searchTask
        previous?.cancel()
        results = nil
        searchFailure = nil
        isSearching = true
        let task = Task { [weak self] in
            guard let self else { return }
            // Canceling closes the session. Wait for a request already queued
            // there so it fails before this generation starts a new request.
            await previous?.value
            guard generation == self.searchGeneration else { return }
            do {
                let results = try await self.files.find(folder, text)
                guard generation == self.searchGeneration else { return }
                self.results = results
            } catch {
                guard generation == self.searchGeneration else { return }
                self.searchFailure = error
            }
            self.isSearching = false
        }
        searchTask = task
        return task
    }
}
