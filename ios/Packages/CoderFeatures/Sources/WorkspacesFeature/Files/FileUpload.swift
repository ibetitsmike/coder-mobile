import Foundation
import Synchronization

private let uploadBlock = 192_000

struct SourceFailed: Error {}

actor FileUpload {
    private let session: FileSession
    private let partLimit: Duration

    init(session: FileSession, partLimit: Duration = .seconds(5)) {
        self.session = session
        self.partLimit = partLimit
    }

    func send(
        _ url: URL, size: Int64?, to folder: Data, name: Data,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        do {
            _ = try await ask("new", folder, [name.base64EncodedString()])
            var checksum = Cksum()
            var sent: Int64 = 0
            do {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let handle: FileHandle
                do {
                    handle = try FileHandle(forReadingFrom: url)
                } catch {
                    throw SourceFailed()
                }
                defer { try? handle.close() }

                while true {
                    try Task.checkCancellation()
                    let bytes = try readBlock(handle)
                    try Task.checkCancellation()
                    if bytes.isEmpty { break }
                    checksum.update(bytes)
                    let encoded = bytes.base64EncodedString()
                    _ = try await ask(
                        "part", Data("/".utf8), [String(encoded.utf8.count)], data: encoded
                    )
                    sent += Int64(bytes.count)
                    progress(sent)
                    if bytes.count < uploadBlock { break }
                }
            }
            try Task.checkCancellation()
            if let size, sent < size { throw SourceFailed() }
            let answer = try await ask("check", Data("/".utf8))
            guard answer.sum?.trimmingCharacters(in: .whitespacesAndNewlines) == checksum.result()
            else { throw WorkspaceFilesError.changed }
        } catch {
            await session.close()
            throw error
        }
    }

    func save(_ name: Data, replace: Bool) async throws {
        let sent = Mutex(false)
        do {
            _ = try await ask(
                "save", Data("/".utf8),
                [name.base64EncodedString(), replace ? "replace" : "new"],
                onSent: { sent.withLock { $0 = true } }
            )
            await session.close()
        } catch {
            if let sessionError = error as? FileSessionError,
               sessionError == .connectionLost, sent.withLock({ $0 }) {
                throw ChangeUnknown()
            }
            throw error
        }
    }

    func discard() async {
        await session.close()
    }

    private func readBlock(_ handle: FileHandle) throws -> Data {
        var result = Data()
        do {
            while result.count < uploadBlock {
                guard let bytes = try handle.read(upToCount: uploadBlock - result.count),
                      !bytes.isEmpty else { break }
                result.append(bytes)
            }
        } catch {
            throw SourceFailed()
        }
        return result
    }

    private func ask(
        _ operation: String, _ path: Data, _ arguments: [String] = [],
        data: String? = nil, onSent: @escaping @Sendable () -> Void = {}
    ) async throws -> FileAnswer {
        let session = self.session
        let answer = try await finish {
            try await session.ask(operation, path, arguments, data: data, onSent: onSent)
        }
        if answer.end != .ok { throw FileFailure(end: answer.end, detail: answer.detail) }
        return answer
    }

    // A request cannot be abandoned in the script. Let it finish without
    // inheriting cancellation, then quit the session before returning.
    private func finish<T: Sendable>(_ request: @escaping @Sendable () async throws -> T) async throws -> T {
        let pending = Task { try await request() }
        let waiting = Mutex<Task<Void, Never>?>(nil)
        let session = self.session
        let partLimit = self.partLimit
        let result: Result<T, any Error> = await withTaskCancellationHandler {
            do {
                return .success(try await pending.value)
            } catch {
                return .failure(error)
            }
        } onCancel: {
            let task = Task {
                try? await Task.sleep(for: partLimit)
                await session.close()
            }
            waiting.withLock { $0 = task }
        }
        waiting.withLock { $0?.cancel() }
        if Task.isCancelled {
            await session.close()
            throw CancellationError()
        }
        return try result.get()
    }
}
