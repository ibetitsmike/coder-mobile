import CoderAPI
import CoderModels
import Foundation
import Observation

/// Fetches chat files into the account's attachment cache and remembers
/// each file's state for the session, so a file shown twice loads once and
/// a file found expired stays expired (`FileProbeContext`). Bytes come
/// from `GET /api/v2/chats/files/{file}` with the session's bearer token,
/// or from the part's inline base64 `data` (`chatAttachments.ts:14-28`).
@MainActor
@Observable
public final class AttachmentLoader {
    public enum State: Hashable, Sendable {
        case idle
        case loading
        case loaded(URL)
        /// A 404: the file was evicted or purged (`chatAttachments.ts:43-48`).
        case expired
        /// Any other failure, with the API's message when it sent one.
        case failed(String?)
    }

    @ObservationIgnored private let cache: AttachmentCache
    @ObservationIgnored private let fetchFile: @Sendable (String) async throws -> Data
    private var states: [String: State] = [:]
    @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
    /// Views that want a file only while they show it (`hold`).
    @ObservationIgnored private var holds: [String: Int] = [:]
    /// Downloads that somebody else asked for, which a `release` leaves alone.
    @ObservationIgnored private var kept: Set<String> = []

    public init(cache: AttachmentCache, fetchFile: @escaping @Sendable (String) async throws -> Data) {
        self.cache = cache
        self.fetchFile = fetchFile
    }

    public static func live(client: APIClient, cache: AttachmentCache) -> AttachmentLoader {
        AttachmentLoader(cache: cache) { try await client.send(API.getChatFile(fileID: $0)) }
    }

    public func state(_ file: ChatFilePart) -> State {
        guard let key = cacheKey(file) else { return .failed(nil) }
        return states[key] ?? .idle
    }

    /// The local file when it has loaded.
    public func loadedURL(_ file: ChatFilePart) -> URL? {
        if case .loaded(let url) = state(file) { return url }
        return nil
    }

    /// Starts loading unless the file is here, loading or expired.
    public func load(_ file: ChatFilePart) {
        guard let key = cacheKey(file) else { return }
        start(file, key)
        if inFlight[key] != nil { kept.insert(key) }
    }

    /// Loads the file for as long as the caller holds it. A failed one waits for `retry`.
    func hold(_ file: ChatFilePart) {
        guard let key = cacheKey(file) else { return }
        holds[key, default: 0] += 1
        if case .failed = states[key] { return }
        start(file, key)
    }

    /// Ends a download that nobody holds any more and nobody else asked for.
    func release(_ file: ChatFilePart) {
        guard let key = cacheKey(file), let count = holds[key] else { return }
        holds[key] = count > 1 ? count - 1 : nil
        guard count == 1, !kept.contains(key), let task = inFlight[key] else { return }
        task.cancel()
        inFlight[key] = nil
        states[key] = .idle
    }

    private func start(_ file: ChatFilePart, _ key: String) {
        guard inFlight[key] == nil else { return }
        switch states[key] ?? .idle {
        case .idle, .failed: break
        // The cache drops its oldest files once it is full.
        case .loaded(let url): if FileManager.default.fileExists(atPath: url.path) { return }
        case .loading, .expired: return
        }
        states[key] = .loading
        let source = source(file)
        let name = attachmentDownloadName(mediaType: file.mediaType, name: file.name)
        let cache = cache
        let fetchFile = fetchFile
        inFlight[key] = Task {
            let next: State
            do {
                if let cached = await cache.file(for: key) {
                    next = .loaded(cached)
                } else {
                    let data: Data
                    switch source {
                    case .fileID(let id): data = try await fetchFile(id)
                    case .inline(let base64):
                        guard let decoded = Data(base64Encoded: base64) else { throw AttachmentDecodeError() }
                        data = decoded
                    }
                    next = .loaded(try await cache.store(data, key: key, fileName: name))
                }
            } catch let error as APIError where error.status == 404 {
                next = .expired
            } catch {
                next = .failed((error as? APIError)?.message)
            }
            // A later download can have this key by now.
            guard !Task.isCancelled else { return }
            self.states[key] = next
            self.inFlight[key] = nil
            self.kept.remove(key)
        }
    }

    /// Loads the file and waits for it; nil when it did not load.
    public func url(_ file: ChatFilePart) async -> URL? {
        load(file)
        if let key = cacheKey(file), let task = inFlight[key] { await task.value }
        return loadedURL(file)
    }

    /// A failure other than expiry can be retried.
    public func retry(_ file: ChatFilePart) {
        guard let key = cacheKey(file), case .failed = states[key] else { return }
        states[key] = .idle
        load(file)
    }

    /// The chat record no longer lists the file (`deriveEvictedFileIds`).
    public func markExpired(fileID: String) {
        guard states[fileID] != .expired else { return }
        states[fileID] = .expired
    }

    private func source(_ file: ChatFilePart) -> ChatFilePartKey {
        if let id = nonEmpty(file.fileID) { return .fileID(id) }
        return .inline(file.data ?? "")
    }

    func cacheKey(_ file: ChatFilePart) -> String? {
        if nonEmpty(file.fileID) == nil, nonEmpty(file.data) == nil { return nil }
        return attachmentCacheKey(source(file))
    }
}

private struct AttachmentDecodeError: Error {}
