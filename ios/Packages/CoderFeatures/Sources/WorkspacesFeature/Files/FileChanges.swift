import Foundation
import Synchronization

struct ChangeUnknown: Error {}

struct FileCount: Equatable, Sendable {
    let value: Int
    let hasMore: Bool
}

func fileName(_ text: String) -> Data? {
    guard !text.isEmpty, text != ".", text != "..",
          !text.contains("/"), !text.contains("\0") else { return nil }
    return Data(text.utf8)
}

actor FileChanges {
    nonisolated private let open: @Sendable () -> FileSession
    private var current: FileSession?

    init(open: @escaping @Sendable () -> FileSession) {
        self.open = open
    }

    func close() async {
        let session = current
        current = nil
        if let session { await session.close() }
    }

    func count(_ folder: Data, _ name: Data, limit: Int) async throws -> FileCount {
        // change.sh counts the folder line too, so two extra lines reveal one entry over the limit.
        let probe = limit + 2
        let answer = try await ask(
            "count", folder, [name.base64EncodedString(), String(probe)], unknown: false
        )
        guard let count = answer.count, count >= 0 else { throw WorkspaceFilesError.damaged }
        return FileCount(value: min(count, limit), hasMore: count > limit)
    }

    func delete(_ folder: Data, _ name: Data, all: Bool) async throws {
        var arguments = [name.base64EncodedString()]
        if all { arguments.append("folder") }
        _ = try await ask("rm", folder, arguments)
    }

    func newFolder(_ folder: Data, _ name: Data) async throws {
        _ = try await ask("mkdir", folder, [name.base64EncodedString()])
    }

    nonisolated func upload() -> FileUpload {
        FileUpload(session: open())
    }

    private func ask(
        _ operation: String, _ path: Data, _ arguments: [String] = [], unknown: Bool = true
    ) async throws -> FileAnswer {
        let session = await session()
        let sent = Mutex(false)
        do {
            let answer = try await session.ask(operation, path, arguments, onSent: {
                sent.withLock { $0 = true }
            })
            if answer.end != .ok { throw FileFailure(end: answer.end, detail: answer.detail) }
            return answer
        } catch {
            if unknown, let sessionError = error as? FileSessionError,
               sessionError == .connectionLost, sent.withLock({ $0 }) {
                throw ChangeUnknown()
            }
            throw error
        }
    }

    private func session() async -> FileSession {
        while let existing = current {
            if await !existing.isClosed { return existing }
            if current === existing { current = nil }
        }
        let created = open()
        current = created
        return created
    }
}
