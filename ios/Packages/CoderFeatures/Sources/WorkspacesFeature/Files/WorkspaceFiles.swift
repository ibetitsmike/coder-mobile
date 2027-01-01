import Foundation

struct FileListing: Sendable, Equatable {
    let folder: Data
    let entries: [FileEntry]
    let hasMore: Bool
}

enum WorkspaceFilesError: Error, Equatable {
    case tooLarge, changed, damaged, notSaved
}

actor WorkspaceFiles {
    private static let listLimit = 5000
    private static let findLimit = 500
    private static let readBlock = 262_144

    nonisolated private let open: @Sendable () -> FileSession
    private var current: FileSession?
    private var answeredSession: FileSession?
    private var closeVersion = 0

    init(open: @escaping @Sendable () -> FileSession) {
        self.open = open
    }

    nonisolated func newSession() -> WorkspaceFiles {
        WorkspaceFiles(open: open)
    }

    func close() async {
        closeVersion += 1
        let session = current
        current = nil
        answeredSession = nil
        if let session { await session.close() }
    }

    func host() async throws -> FileHost {
        try await request { session in
            try await session.start()
        }
    }

    func list(_ folder: Data) async throws -> FileListing {
        try await listing("ls", folder, limit: Self.listLimit, sort: true)
    }

    func find(_ folder: Data, _ text: String) async throws -> FileListing {
        var escaped = ""
        for character in text {
            if "*?[\\".contains(character) {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return try await listing("find", folder, limit: Self.findLimit, pattern: "*\(escaped)*", sort: false)
    }

    func read(_ path: Data, limit: Int) async throws -> Data {
        let initial = try await ask("at", path)
        let size = try stat(initial).size
        let maximum = Int64(limit)
        if size > maximum { throw WorkspaceFilesError.tooLarge }

        var output = Data()
        var done: Int64 = 0
        var block: Int64 = 0
        while true {
            let answer = try await ask("read", path, [String(Self.readBlock), String(block)])
            guard let data = answer.data else { throw WorkspaceFilesError.damaged }
            if !data.isEmpty {
                done += Int64(data.count)
                if done > maximum { throw WorkspaceFilesError.tooLarge }
                output.append(data)
            }
            if data.count < Self.readBlock { break }
            block += 1
        }
        return output
    }

    func download(
        _ path: Data,
        to url: URL,
        progress: @escaping @Sendable (_ done: Int64, _ total: Int64) -> Void
    ) async throws {
        let initial = try await ask("at", path)
        let before = try stat(initial)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw WorkspaceFilesError.notSaved
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: url)
        } catch {
            throw WorkspaceFilesError.notSaved
        }
        defer { try? handle.close() }
        progress(0, before.size)

        var checksum = Cksum()
        var done: Int64 = 0
        var block: Int64 = 0
        while true {
            let firstBlock = block == 0
            let answer = try await ask(
                "read", path, [String(Self.readBlock), String(block)], resume: firstBlock
            )
            guard let data = answer.data else { throw WorkspaceFilesError.damaged }
            guard done + Int64(data.count) <= before.size else { throw WorkspaceFilesError.changed }
            do {
                try handle.write(contentsOf: data)
            } catch {
                throw WorkspaceFilesError.notSaved
            }
            checksum.update(data)
            done += Int64(data.count)
            progress(done, before.size)
            if data.count < Self.readBlock { break }
            block += 1
            try Task.checkCancellation()
        }

        let final = try await ask("at", path, resume: false)
        let sum = try await ask("sum", path, resume: false)
        let after = try stat(final)
        guard let value = sum.sum else { throw WorkspaceFilesError.damaged }
        if before != after || done != after.size ||
            value.trimmingCharacters(in: .whitespacesAndNewlines) != checksum.result() {
            throw WorkspaceFilesError.changed
        }
    }

    private func listing(
        _ operation: String,
        _ folder: Data,
        limit: Int,
        pattern: String? = nil,
        sort: Bool
    ) async throws -> FileListing {
        var arguments = [String(limit + 1)]
        if let pattern {
            arguments.append(Data(pattern.utf8).base64EncodedString())
        }
        var answer = try await ask(operation, folder, arguments)
        var entries = answer.entries
        if entries == nil {
            answer = try await ask(operation, folder, arguments)
            entries = answer.entries
        }
        guard let entries else { throw WorkspaceFilesError.damaged }

        let hasMore = entries.count > limit
        let selected = Array(entries.prefix(limit))
        let realFolder: Data
        if operation == "ls" {
            guard let path = answer.path else { throw WorkspaceFilesError.damaged }
            realFolder = path
        } else {
            realFolder = folder
        }

        let ordered: [FileEntry]
        if sort {
            ordered = selected.sorted { left, right in
                let leftFolder = left.kind == .folder ? 0 : 1
                let rightFolder = right.kind == .folder ? 0 : 1
                if leftFolder != rightFolder { return leftFolder < rightFolder }
                let leftText = left.text.lowercased()
                let rightText = right.text.lowercased()
                if leftText != rightText { return leftText < rightText }
                return left.name.lexicographicallyPrecedes(right.name)
            }
        } else {
            ordered = selected
        }
        return FileListing(folder: realFolder, entries: ordered, hasMore: hasMore)
    }

    private func ask(
        _ operation: String,
        _ path: Data,
        _ arguments: [String] = [],
        resume: Bool = true
    ) async throws -> FileAnswer {
        let answer = try await request(resume: resume) { session in
            try await session.ask(operation, path, arguments)
        }
        if answer.end != .ok { throw FileFailure(end: answer.end, detail: answer.detail) }
        return answer
    }

    private func stat(_ answer: FileAnswer) throws -> FileStat {
        guard let entries = answer.entries, entries.count == 1 else {
            throw WorkspaceFilesError.damaged
        }
        let entry = entries[0]
        if entry.isLink {
            guard let target = answer.target else { throw WorkspaceFilesError.damaged }
            return target
        }
        return FileStat(size: entry.size, modified: entry.modified)
    }

    private func request<T>(
        resume: Bool = true,
        block: (FileSession) async throws -> T
    ) async throws -> T {
        let version = closeVersion
        var retried = false
        while true {
            if version != closeVersion { throw FileSessionError.connectionLost }
            let session = try await self.session(resume: resume)
            if version != closeVersion { throw FileSessionError.connectionLost }
            let hadAnswer = answeredSession === session
            do {
                let result = try await block(session)
                if version != closeVersion { throw FileSessionError.connectionLost }
                if current === session { answeredSession = session }
                return result
            } catch {
                if version != closeVersion { throw error }
                guard let sessionError = error as? FileSessionError,
                      sessionError == .connectionLost else { throw error }
                if !resume || retried { throw error }
                if current !== session {
                    retried = true
                    continue
                }
                if !hadAnswer { throw error }
                await session.close()
                _ = try await self.session(resume: true)
                retried = true
            }
        }
    }

    private func session(resume: Bool) async throws -> FileSession {
        while let existing = current {
            if await !existing.isClosed { return existing }
            if current === existing { current = nil }
        }
        if !resume { throw FileSessionError.connectionLost }
        let created = open()
        current = created
        answeredSession = nil
        return created
    }
}
