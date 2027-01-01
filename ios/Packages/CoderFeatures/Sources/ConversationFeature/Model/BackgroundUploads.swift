import Foundation

/// Keeps the app running while one account's files upload, so an upload goes
/// on after the user leaves the app (DECISIONS P54). The app supplies the
/// system's part.
@MainActor
public final class BackgroundUploads {
    /// What the system shows while the app is away. It names no file, because
    /// it also shows on the Lock Screen.
    public struct Status: Equatable, Sendable {
        public var fileCount: Int
        /// 0 to 1. The last tenth is the wait for the server's answer.
        public var fraction: Double
        /// Every byte is sent, and the server has not answered yet.
        public var isFinishing: Bool

        public var title: String {
            L10n.format(fileCount == 1 ? "upload.background.title.one" : "upload.background.title.other", fileCount)
        }
        public var subtitle: String {
            L10n.string(isFinishing ? "upload.background.finishing" : "upload.background.sending")
        }
    }

    /// The system's permission to keep running, for one run of uploads.
    public struct Activity {
        public var update: @MainActor (Status) -> Void
        public var end: @MainActor (_ success: Bool) -> Void

        public init(update: @escaping @MainActor (Status) -> Void, end: @escaping @MainActor (_ success: Bool) -> Void) {
            self.update = update
            self.end = end
        }
    }

    private static var accounts: [String: BackgroundUploads] = [:]

    /// The uploads of one deployment and user. A session that signs in again
    /// gets the same ones, as an upload can outlive the session before.
    public static func account(_ scope: String, storage: DraftStorage) -> BackgroundUploads {
        if let uploads = accounts[scope] { return uploads }
        let uploads = BackgroundUploads(storage: storage, account: scope)
        accounts[scope] = uploads
        return uploads
    }

    /// The session ended: its uploads stop, and the next sign-in starts without them.
    public static func end(_ scope: String) {
        accounts.removeValue(forKey: scope)?.stop()
    }

    /// Asks the system to keep the app running. `stop` ends the uploads when
    /// the system takes that back.
    public static var start: (@MainActor (Status, _ stop: @escaping @MainActor () -> Void) -> Activity)?

    private struct Upload {
        var name: String
        var bytes: Int
        var scope: String
        var fraction = 0.0
        var stop: () -> Void
    }

    private struct Hold {
        var names: [String]
        var scope: String
        var prompt: String?
    }

    /// What was on its way in one composer when the app closed.
    struct Interrupted: Codable {
        var names: [String] = []
        /// The stored draft that waited for the files.
        var prompt: String?

        var notice: String { L10n.format("upload.interrupted", names.formatted(.list(type: .and))) }
    }

    private static let sendingShare = 0.9

    private let storage: DraftStorage
    private let storageKey: String
    private let start: @MainActor (Status, _ stop: @escaping @MainActor () -> Void) -> Activity?
    private let interval: Duration
    private var uploads: [UUID: Upload] = [:]
    private var holds: [UUID: Hold] = [:]
    /// By scope, from a run of the app that ended while files uploaded.
    private var interrupted: [String: Interrupted]

    // One run of uploads, from the first file to the last.
    private var activity: Activity?
    private var ticker: Task<Void, Never>?
    private var fraction = 0.0
    private var doneBytes = 0
    private var expectedBytes = 0
    private var fileCount = 0
    private var expectedFiles = 0
    private var wasStopped = false
    private var hasFailure = false

    public convenience init(storage: DraftStorage, account: String = "") {
        self.init(storage: storage, account: account, interval: .seconds(1)) { Self.start?($0, $1) }
    }

    init(
        storage: DraftStorage,
        account: String = "",
        interval: Duration,
        start: @escaping @MainActor (Status, _ stop: @escaping @MainActor () -> Void) -> Activity?
    ) {
        self.storage = storage
        self.start = start
        storageKey = "agents.running-uploads.\(account)"
        self.interval = interval
        interrupted = storage.read(storageKey)
            .flatMap { try? JSONDecoder().decode([String: Interrupted].self, from: Data($0.utf8)) } ?? [:]
    }

    /// Runs one upload. It throws `UploadStopped` when the system ends it.
    func run<Response: Sendable>(
        name: String,
        bytes: Int,
        scope: String,
        onProgress: @escaping @MainActor (Double) -> Void = { _ in },
        operation: @escaping @Sendable (_ report: @escaping @Sendable (Double) -> Void) async throws -> Response
    ) async throws -> Response {
        if wasStopped, !holds.isEmpty { throw UploadStopped() }
        let id = UUID()
        let task = Task {
            try await operation { sent in
                Task { @MainActor in
                    self.uploads[id]?.fraction = sent
                    onProgress(sent)
                }
            }
        }
        uploads[id] = Upload(name: name, bytes: bytes, scope: scope, stop: { task.cancel() })
        fileCount += 1
        // A file that joins moves the whole run back.
        fraction = sentFraction * Self.sendingShare
        changed()
        defer {
            uploads[id] = nil
            doneBytes += bytes
            changed()
        }
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if !Task.isCancelled { hasFailure = true }
            throw wasStopped ? UploadStopped() : error
        }
    }

    /// Counts files that upload one after the other as one run, which goes on
    /// until the returned closure is called. `prompt` is the draft that waits
    /// for them.
    func hold(_ files: [(name: String, bytes: Int)], scope: String, prompt: String? = nil) -> @MainActor () -> Void {
        let id = UUID()
        holds[id] = Hold(names: files.map(\.name), scope: scope, prompt: prompt)
        expectedFiles = fileCount + files.count
        expectedBytes = doneBytes + uploads.values.reduce(0) { $0 + $1.bytes } + files.reduce(0) { $0 + $1.bytes }
        changed()
        return {
            self.holds[id] = nil
            self.changed()
        }
    }

    /// What was uploading when the app closed, once.
    func takeInterrupted(scope: String) -> Interrupted? {
        guard let taken = interrupted.removeValue(forKey: scope) else { return nil }
        record()
        return taken
    }

    private var sentFraction: Double {
        let sent = uploads.values.reduce(Double(doneBytes)) { $0 + Double($1.bytes) * $1.fraction }
        let total = max(expectedBytes, uploads.values.reduce(doneBytes) { $0 + $1.bytes })
        return total > 0 ? min(1, sent / Double(total)) : 0
    }

    private var status: Status {
        Status(fileCount: max(fileCount, expectedFiles), fraction: fraction, isFinishing: sentFraction > 0.9999)
    }

    private func changed() {
        record()
        guard uploads.isEmpty, holds.isEmpty else {
            if ticker == nil {
                activity = start(status) { [weak self] in self?.stop() }
                ticker = Task { [weak self, interval] in
                    while (try? await Task.sleep(for: interval)) != nil { self?.tick() }
                }
            }
            return
        }
        ticker?.cancel()
        activity?.end(!wasStopped && !hasFailure)
        (activity, ticker) = (nil, nil)
        (fraction, doneBytes, expectedBytes, fileCount, expectedFiles) = (0, 0, 0, 0, 0)
        (wasStopped, hasFailure) = (false, false)
    }

    /// The system ends a task that looks stalled. The server answers only once
    /// the workspace has the whole file, and one percent of a large file can
    /// take minutes, so the progress creeps on until the next known step.
    private func tick() {
        let sent = sentFraction
        fraction = max(fraction, sent * Self.sendingShare)
        let next = sent > 0.9999 ? 0.99 : (sent + 0.01) * Self.sendingShare
        if next > fraction { fraction += (next - fraction) * 0.01 }
        activity?.update(status)
    }

    private func stop() {
        wasStopped = true
        for upload in uploads.values { upload.stop() }
    }

    /// Saves which files are on their way, for the next launch.
    private func record() {
        var running = interrupted
        for hold in holds.values {
            running[hold.scope, default: Interrupted()].names += hold.names
            running[hold.scope]?.prompt = hold.prompt
        }
        for upload in uploads.values where !(running[upload.scope]?.names.contains(upload.name) ?? false) {
            running[upload.scope, default: Interrupted()].names.append(upload.name)
        }
        let value = running.isEmpty ? nil : (try? JSONEncoder().encode(running)).map { String(decoding: $0, as: UTF8.self) }
        storage.write(storageKey, value)
    }
}

/// The system or the user ended an upload while the app was away.
struct UploadStopped: Error {}
