import CoderAPI
import CoderModels
import CoderRealtime
import Foundation

/// The demo deployment's sockets: the chat watch, a chat's stream and git
/// watch, a workspace's watch, build and agent logs, agent metadata and the
/// inbox watch. Any other route refuses the handshake as the server refuses
/// a route it does not have, and is recorded in `unservedRoutes`.
extension DemoServer: WebSocketConnecting {
    public func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request, outbox: SocketOutbox())
    }

    public func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        AsyncThrowingStream { continuation in
            let id = UUID()
            continuation.onTermination = { [state] _ in
                outbox.install(nil)
                outbox.installPing(nil)
                state.withLock { $0.sockets[id] = nil }
            }
            let now = now()
            // One lock holds the first frames and the registration together,
            // so no event of a running turn falls between them.
            let closed = state.withLock { state -> SocketClosed? in
                switch DemoRequest(request).map({ state.open($0, now: now) }) ?? .failure(SocketClosed(httpStatus: 404)) {
                case .success(let opened):
                    // The server reads nothing the client sends on these sockets.
                    outbox.install { _ in }
                    outbox.installPing { $0(true) }
                    continuation.yield(.open)
                    for frame in opened.frames { continuation.yield(.frame(.text(frame))) }
                    guard let channel = opened.channel else { return SocketClosed(closeCode: 1000) }
                    state.sockets[id] = DemoSocket(channel: channel, continuation: continuation)
                    return nil
                case .failure(let refused):
                    return refused
                }
            }
            // Outside the lock: finishing runs `onTermination`, which takes it.
            if let closed { continuation.finish(throwing: closed) }
        }
    }
}

struct DemoOpenedSocket {
    /// Nil when the server closes the socket after its first frames.
    var channel: DemoChannel?
    var frames: [String] = []
}

extension DemoState {
    /// The handshake of a socket route: its channel and first frames, or the
    /// status the server refuses it with.
    mutating func open(_ request: DemoRequest, now: Date) -> Result<DemoOpenedSocket, SocketClosed> {
        let notFound = Result<DemoOpenedSocket, SocketClosed>.failure(SocketClosed(httpStatus: 404))
        if request.match("GET", "/api/v2/chats/watch") != nil {
            return .success(DemoOpenedSocket(channel: .chatWatch))
        }
        if request.match("GET", "/api/v2/notifications/inbox/watch") != nil {
            return .success(DemoOpenedSocket(channel: .quiet))
        }
        if let path = request.match("GET", "/api/v2/chats/*/stream") {
            return openStream(chatID: path[0], snapshotVersion: request.query["snapshot_version"])
        }
        if let path = request.match("GET", "/api/v2/chats/*/stream/git") {
            guard let index = chatIndex(path[0]) else { return notFound }
            // "Chat has no workspace to watch.", "Chat workspace not found."
            // and "No eligible agent found for chat workspace." are all 400
            // (docs/05 section 4).
            guard let workspaceID = chats[index].chat.workspaceID, let workspace = workspaceIndex(workspaceID),
                  !Self.agentIDs(of: workspaces[workspace]).isEmpty
            else { return .failure(SocketClosed(httpStatus: 400)) }
            // The first message of a connection is the full state.
            let scan = JSONValue.object([
                "type": .string(WorkspaceAgentGitServerMessageType.changes.rawValue),
                "scanned_at": .string(Timestamp(date: now).rawValue),
                "repositories": json["git"]?[workspaceID] ?? .array([]),
            ])
            return .success(DemoOpenedSocket(channel: .quiet, frames: [Self.frame(scan)].compactMap { $0 }))
        }
        if let path = request.match("GET", "/api/v2/workspaces/*/watch-ws") {
            guard let index = workspaceIndex(path[0]) else { return notFound }
            let frames = [Self.frame(Self.serverSentEvent(workspaces[index]))].compactMap { $0 }
            return .success(DemoOpenedSocket(channel: .workspace(id: path[0]), frames: frames))
        }
        if let path = request.match("GET", "/api/v2/workspacebuilds/*/logs") {
            // One `ProvisionerJobLog` a frame, then the server closes: the
            // job is over (docs/08 section 4.4).
            guard let logs = json["build-logs"]?[path[0]]?.arrayValue else { return notFound }
            let after = request.query["after"].flatMap { Double($0) } ?? -1
            let frames = logs.filter { ($0["id"]?.doubleValue ?? 0) > after }.compactMap { Self.frame($0) }
            return .success(DemoOpenedSocket(channel: nil, frames: frames))
        }
        if let path = request.match("GET", "/api/v2/workspaceagents/*/logs") {
            // Each frame is an array of `WorkspaceAgentLog`.
            guard let logs = json["agent-logs"]?[path[0]]?.arrayValue else { return notFound }
            let after = request.query["after"].flatMap { Double($0) } ?? 0
            let unread = logs.filter { ($0["id"]?.doubleValue ?? 0) > after }
            let frames = unread.isEmpty ? [] : [Self.frame(unread)].compactMap { $0 }
            return .success(DemoOpenedSocket(channel: .quiet, frames: frames))
        }
        if let path = request.match("GET", "/api/v2/workspaceagents/*/watch-metadata-ws") {
            // The demo's agents report no metadata: an empty
            // `WorkspaceAgentMetadata` list.
            guard workspaces.contains(where: { Self.agentIDs(of: $0).contains(path[0]) }) else { return notFound }
            return .success(DemoOpenedSocket(channel: .quiet, frames: [Self.frame(Self.serverSentEvent(.array([])))].compactMap { $0 }))
        }
        let route = "GET /\(request.segments.joined(separator: "/"))"
        if !unserved.contains(route) { unserved.append(route) }
        return notFound
    }

    /// `ServerSentEvent` with `data`.
    static func serverSentEvent(_ data: JSONValue) -> JSONValue {
        .object(["type": .string("data"), "data": data])
    }

    /// Tells a workspace's watchers what it is now.
    func publishWorkspace(_ index: Int) {
        guard let id = workspaces[index]["id"]?.stringValue else { return }
        send(Self.frame(Self.serverSentEvent(workspaces[index])), to: .workspace(id: id))
    }

    /// What a new stream connection sends (docs/05 section 2.5): the
    /// messages and the queue changed at `snapshot_version` or later, the
    /// status, then the parts of the message being written.
    private func openStream(chatID: String, snapshotVersion: String?) -> Result<DemoOpenedSocket, SocketClosed> {
        guard let index = chatIndex(chatID) else { return .failure(SocketClosed(httpStatus: 404)) }
        let chat = chats[index]
        let since: Int64
        if let snapshotVersion {
            // 400 "Invalid snapshot_version parameter." (section 2.1).
            guard let value = Int64(snapshotVersion), value >= 1, value <= chat.snapshotVersion else {
                return .failure(SocketClosed(httpStatus: 400))
            }
            since = value
        } else {
            since = 0
        }
        let versioned = snapshotVersion != nil
        // In order of version, and within one version the reset first, then
        // the messages, then the queue (section 2.4).
        var changes: [(version: Int64, rank: Int, event: ChatStreamEvent)] = []
        if versioned {
            changes += chat.resets.filter { $0.version >= since }.map { reset in
                (reset.version, 0, ChatStreamEvent(
                    type: .historyReset, chatID: chatID, historyReset: ChatStreamHistoryReset(fromMessageID: reset.fromMessageID),
                    snapshotVersion: reset.version
                ))
            }
        }
        changes += chat.messages.filter { $0.version >= since }.map {
            ($0.version, 1, ChatStreamEvent(
                type: .message, chatID: chatID, message: $0.message, snapshotVersion: versioned ? $0.version : nil
            ))
        }
        if chat.queueVersion >= max(since, 1) {
            changes.append((chat.queueVersion, 2, ChatStreamEvent(
                type: .queueUpdate, chatID: chatID, queuedMessages: chat.queue, snapshotVersion: versioned ? chat.queueVersion : nil
            )))
        }
        var events = changes.enumerated()
            .sorted { ($0.element.version, $0.element.rank, $0.offset) < ($1.element.version, $1.element.rank, $1.offset) }
            .map(\.element.event)
        events.append(ChatStreamEvent(type: .status, chatID: chatID, status: ChatStreamStatus(status: chat.chat.status)))
        events.append(ChatStreamEvent(type: .previewReset, chatID: chatID))
        let frames = [Self.frame(events)] + chat.preview.map { Self.frame([$0]) }
        return .success(DemoOpenedSocket(channel: .chatStream(chatID: chatID), frames: frames.compactMap { $0 }))
    }

    static func frame(_ value: some Encodable) -> String? {
        (try? WireJSON.encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// One frame on a chat's stream: a JSON array of events (section 2.2).
    func publish(_ events: [ChatStreamEvent], chatID: String) {
        send(Self.frame(events), to: .chatStream(chatID: chatID))
    }

    /// One `ChatWatchEvent` frame on the chat watch (section 3).
    func publishWatch(_ kind: ChatWatchEventKind, _ chat: Chat) {
        send(Self.frame(WatchFrame(kind: kind, chat: chat)), to: .chatWatch)
    }

    func send(_ frame: String?, to channel: DemoChannel) {
        guard let frame else { return }
        for socket in sockets.values where socket.channel == channel {
            socket.continuation.yield(.frame(.text(frame)))
        }
    }

    func hasStream(chatID: String) -> Bool {
        sockets.values.contains { $0.channel == .chatStream(chatID: chatID) }
    }
}

/// `ChatWatchEvent` with the fields every kind carries.
private struct WatchFrame: Encodable {
    var kind: ChatWatchEventKind
    var chat: Chat
}
