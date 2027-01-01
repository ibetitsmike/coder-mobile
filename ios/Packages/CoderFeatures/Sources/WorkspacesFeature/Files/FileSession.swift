import CoderRealtime
import Foundation
import TerminalKit

struct FileHost: Sendable, Equatable {
    let home: Data
    let folder: Data
    let isBlocked: Bool
}

enum FileSessionError: Error, Equatable {
    case unavailable(tool: String?)
    case connectionLost
}

func fileCommand(nonce: String, length: Int) -> String {
    "exec /bin/sh -c 'stty raw -echo && printf \"%s load\\n\" \"$1\" && eval \"$(head -c \"$2\")\"' coder-mobile-files \(nonce) \(length)"
}

func newFileNonce() -> String {
    var generator = SystemRandomNumberGenerator()
    return (0..<8).map { _ in
        String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator))
    }.joined()
}

private struct FileInput: Encodable {
    let data: String
}

actor FileSession {
    // As on Android. The longest answer is a folder's names, far below these.
    static let lineLimit = 4 * 1024 * 1024
    static let answerLimit = 8 * 1024 * 1024
    static let answerKeyLimit = 100

    private let connector: FileConnector
    private let agentID: String
    private let script: Data
    private let nonce: String
    private let startLimit: Duration
    private let quitLimit: Duration

    private(set) var isClosed = false
    private var connection: Task<Void, Never>?
    private var startLimitTask: Task<Void, Never>?
    private var outbox: SocketOutbox?
    private var host: FileHost?
    private var ready = false
    private var scriptSent = false
    private var lines = LineBuffer()
    private var startWaiters: [UUID: CheckedContinuation<FileHost, any Error>] = [:]
    private var active: (id: String, values: [String: String], data: String?, dataSent: Bool, continuation: CheckedContinuation<FileAnswer, any Error>)?
    private var queue: [CheckedContinuation<Void, Never>] = []
    private var counter = 0

    init(
        connector: FileConnector,
        agentID: String,
        script: Data,
        nonce: String = newFileNonce(),
        startLimit: Duration = .seconds(30),
        quitLimit: Duration = .seconds(2)
    ) {
        self.connector = connector
        self.agentID = agentID
        self.script = script
        self.nonce = nonce
        self.startLimit = startLimit
        self.quitLimit = quitLimit
    }

    func start() async throws -> FileHost {
        if isClosed { throw FileSessionError.connectionLost }
        if let host { return host }
        if connection == nil {
            connection = Task { await self.runConnection() }
            startLimitTask = Task {
                try? await Task.sleep(for: startLimit)
                if !self.ready { self.end() }
            }
        }

        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FileHost, any Error>) in
                startWaiters[id] = continuation
            }
        } onCancel: { Task { await self.cancelStart(id) } }
    }

    func ask(
        _ operation: String, _ path: Data, _ arguments: [String] = [],
        data: String? = nil, onSent: @Sendable () -> Void = {}
    ) async throws -> FileAnswer {
        _ = try await start()
        while active != nil { await withCheckedContinuation { queue.append($0) } }
        defer { if active == nil, !queue.isEmpty { queue.removeFirst().resume() } }
        try Task.checkCancellation()
        if isClosed { throw FileSessionError.connectionLost }
        counter += 1
        let id = "\(nonce)-\(counter)"
        let line = ([id, operation, path.base64EncodedString()] + arguments).joined(separator: " ") + "\n"
        // The continuation is stored before the actor can run cancelAsk. The defer
        // passes the turn on even if this caller is canceled or the session closes,
        // so the queue always empties.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FileAnswer, any Error>) in
                active = (id, [:], data, false, continuation)
                if !sendInput(line, onSent: onSent) { end() }
            }
        } onCancel: { Task { await self.cancelAsk(id) } }
    }

    func close() {
        guard !isClosed else { return }
        if ready && active == nil {
            isClosed = true
            _ = sendInput("q quit\n")
            outbox?.install(nil)
            outbox = nil
            let task = connection
            Task {
                try? await Task.sleep(for: quitLimit)
                task?.cancel()
            }
        } else {
            end()
        }
    }

    private func cancelAsk(_ id: String) {
        guard active?.id == id else { return }
        end(canceled: true)
    }

    private func cancelStart(_ id: UUID) {
        guard let waiter = startWaiters.removeValue(forKey: id) else { return }
        waiter.resume(throwing: CancellationError())
        end()
    }

    private func runConnection() async {
        guard !isClosed else { return }
        let outbox = SocketOutbox()
        self.outbox = outbox
        let events = connector.connect(agentID, fileCommand(nonce: nonce, length: script.count), outbox)
        for await event in events {
            guard !isClosed else { return }
            switch event {
            case .open, .disconnected: continue
            case .frame(.binary(let data)):
                consume(data)
            case .frame(.text): continue
            case .unauthorized:
                end()
                return
            case .closed(let closed):
                if !ready && closed.closeCode == PTYSession.exitedCloseCode {
                    end(.unavailable(tool: nil))
                } else {
                    end()
                }
                return
            }
        }
        if !isClosed { end() }
    }

    private func consume(_ data: Data) {
        guard !isClosed else { return }
        lines.add(data)
        while !isClosed {
            guard let line = lines.next() else { break }
            handleLine(line)
        }
        if lines.isTooLong { end() }
    }

    private func handleLine(_ line: String) {
        if !ready {
            if line == "\(nonce) load" {
                if !scriptSent {
                    scriptSent = true
                    if !sendInput(String(decoding: script, as: UTF8.self)) { end() }
                }
                return
            }
            let missing = "\(nonce) missing "
            if line.hasPrefix(missing) {
                end(.unavailable(tool: String(line.dropFirst(missing.count))))
                return
            }
            let readyPrefix = "\(nonce) ready "
            if line.hasPrefix(readyPrefix) {
                readReady(String(line.dropFirst(readyPrefix.count)))
            }
            return
        }

        guard let current = active else { return }
        let prefix = "\(current.id) "
        guard line.hasPrefix(prefix) else { return }
        let body = String(line.dropFirst(prefix.count))
        let fields = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard !fields.isEmpty else { return }
        let key = String(fields[0])
        let value = fields.count == 2 ? String(fields[1]) : ""
        if key == "go" {
            guard let data = current.data, !current.dataSent else { return }
            active?.dataSent = true
            if !sendInput(data) { end() }
            return
        }
        if key != "end" {
            active?.values[key] = value
            if let values = active?.values, values.count > Self.answerKeyLimit
                || values.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) > Self.answerLimit { end() }
            return
        }

        let ending = value.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let word = ending.isEmpty ? "" : String(ending[0])
        let encoded = ending.count == 2 ? String(ending[1]) : ""
        let detail = Data(base64Encoded: encoded).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let answer = FileAnswer(end: FileEnd(word), detail: detail, values: current.values)
        active = nil
        current.continuation.resume(returning: answer)
    }

    private func readReady(_ line: String) {
        let fields = line.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3,
              let home = Data(base64Encoded: String(fields[0])),
              let folder = Data(base64Encoded: String(fields[1])),
              let blocked = Data(base64Encoded: String(fields[2])) else { return }
        let blockedValue = String(decoding: blocked, as: UTF8.self).lowercased()
        let readyHost = FileHost(
            home: home, folder: folder, isBlocked: blockedValue == "1" || blockedValue == "t" || blockedValue == "true"
        )
        host = readyHost
        ready = true
        startLimitTask?.cancel()
        let waiters = Array(startWaiters.values)
        startWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: readyHost) }
    }

    private func sendInput(_ text: String, onSent: @Sendable () -> Void = {}) -> Bool {
        guard let outbox else { return false }
        let characters = Array(text)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for start in stride(from: 0, to: characters.count, by: 4096) {
            let end = min(start + 4096, characters.count)
            let chunk = String(characters[start..<end])
            guard let data = try? encoder.encode(FileInput(data: chunk)),
                  outbox.send(frame: .binary(data)) else { return false }
            onSent()
        }
        return true
    }

    private func end(_ error: FileSessionError = .connectionLost, canceled: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        connection?.cancel()
        startLimitTask?.cancel()
        outbox?.install(nil)
        outbox = nil
        let waiters = Array(startWaiters.values)
        startWaiters.removeAll()
        for waiter in waiters { waiter.resume(throwing: error) }
        if let active {
            self.active = nil
            let failure: any Error = canceled ? CancellationError() : error
            active.continuation.resume(throwing: failure)
        }
    }
}

/// The search starts at the unsearched suffix, so a long line is scanned once.
private struct LineBuffer {
    private var bytes: [UInt8] = []
    private var searched = 0
    /// Once the line being read is longer than `FileSession.lineLimit`. It is never returned.
    private(set) var isTooLong = false

    mutating func add(_ data: Data) {
        bytes.append(contentsOf: data)
    }

    mutating func next() -> String? {
        guard let newline = bytes[searched...].firstIndex(of: 10) else {
            searched = bytes.count
            isTooLong = bytes.count > FileSession.lineLimit
            return nil
        }
        guard newline <= FileSession.lineLimit else {
            isTooLong = true
            return nil
        }
        let line = String(decoding: bytes[..<newline], as: UTF8.self)
        bytes.removeSubrange(bytes.startIndex...newline)
        searched = 0
        return line.hasSuffix("\r") ? String(line.dropLast()) : line
    }
}
