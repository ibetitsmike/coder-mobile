import CoderAPI
import CoderModels
import Foundation

/// The chat routes (docs/04 sections 2 to 10). A write changes the state in
/// memory and says so on the sockets, as the server does.
extension DemoServer {
    func chatRoutes(_ request: DemoRequest) -> DemoResponse? {
        if request.match("GET", "/api/v2/chats") != nil { return chatList(request) }
        if request.match("POST", "/api/v2/chats") != nil { return createChat(request) }
        if request.match("GET", "/api/v2/chats/by-workspace") != nil { return chatsByWorkspace(request) }
        if request.match("POST", "/api/v2/chats/files") != nil { return uploadFile(request) }
        if let path = request.match("GET", "/api/v2/chats/files/*") { return file(path[0]) }
        if let path = request.match("GET", "/api/v2/chats/*") { return withChat(path[0]) { .json($0.chats[$1].chat) } }
        if let path = request.match("PATCH", "/api/v2/chats/*") { return updateChat(path[0], request) }
        if let path = request.match("GET", "/api/v2/chats/*/messages") { return messages(path[0], request) }
        if let path = request.match("POST", "/api/v2/chats/*/messages") { return createMessage(path[0], request) }
        if let path = request.match("PATCH", "/api/v2/chats/*/messages/*") { return editMessage(path[0], path[1], request) }
        if let path = request.match("POST", "/api/v2/chats/*/interrupt") { return interrupt(path[0]) }
        if let path = request.match("POST", "/api/v2/chats/*/compact") {
            return changeContext(path[0], action: .compact)
        }
        if let path = request.match("POST", "/api/v2/chats/*/clear") {
            return changeContext(path[0], action: .clear)
        }
        if let path = request.match("PUT", "/api/v2/chats/*/context") {
            return withChat(path[0]) { state, index in
                state.chats[index].chat.context?.dirty = false
                state.chats[index].chat.context?.dirtySince = nil
                return .json(state.chats[index].chat)
            }
        }
        if let path = request.match("DELETE", "/api/v2/chats/*/queue/*") { return deleteQueued(path[0], path[1]) }
        if let path = request.match("PATCH", "/api/v2/chats/*/queue/*") { return editQueued(path[0], path[1], request) }
        if let path = request.match("POST", "/api/v2/chats/*/queue/*/promote") { return promoteQueued(path[0], path[1]) }
        if let path = request.match("POST", "/api/v2/chats/*/title/propose") {
            return withChat(path[0]) { state, index in .json(["title": state.proposedTitle(index)]) }
        }
        if let path = request.match("GET", "/api/v2/chats/*/prompts") { return prompts(path[0], request) }
        if let path = request.match("GET", "/api/v2/chats/*/attachments") { return attachments(path[0], request) }
        if let path = request.match("GET", "/api/v2/chats/*/diff") { return diff(path[0], request) }
        if let path = request.match("GET", "/api/v2/chats/*/cost") { return cost(path[0]) }
        if let path = request.match("GET", "/api/v2/chats/*/acl") {
            return withChat(path[0]) { _, _ in .json(ChatACL(users: [], groups: [])) }
        }
        // Sharing is refused in `authorization`, so nothing sends this.
        if let path = request.match("PATCH", "/api/v2/chats/*/acl") { return withChat(path[0]) { _, _ in .forbidden } }
        if let path = request.match("POST", "/api/v2/chats/*/workspace-files") { return uploadWorkspaceFile(path[0], request) }
        return nil
    }

    private func withChat(_ id: String, _ body: (inout DemoState, Int) -> DemoResponse) -> DemoResponse {
        state.withLock { state in
            guard let index = state.chatIndex(id) else { return .resourceNotFound }
            return body(&state, index)
        }
    }

    private func changeContext(_ id: String, action: DemoContextAction) -> DemoResponse {
        withChat(id) { state, index in
            let current = state.chats[index]
            let compact = action == .compact
            guard current.chat.ownerID == user.id else {
                return .error(403, compact ? "Only the chat owner may compact the chat." : "Only the chat owner may clear the chat context.")
            }
            guard !current.chat.archived else {
                return .error(400, compact ? "Cannot compact an archived chat." : "Cannot clear an archived chat.")
            }
            guard current.chat.status == .waiting || current.chat.status == .error,
                  compact || current.queue.isEmpty else {
                return .error(409, compact ? "Cannot compact the chat in its current state." : "Cannot clear the chat in its current state.")
            }
            guard current.hasContext(for: action) else {
                return .error(409, compact ? "Nothing to compact." : "Nothing to clear.")
            }
            switch action {
            case .clear:
                state.clearContext(index, now: now())
            case .compact:
                state.beginCompaction(index, now: now())
                state.chats[index].turn = Task { [weak self] in
                    guard let self else { return }
                    do { try await sleep(pacing.step) } catch { return }
                    let next = self.state.withLock { state -> DemoTurn? in
                        guard !Task.isCancelled, let index = state.chatIndex(id) else { return nil }
                        return state.finishCompaction(index, now: now())
                    }
                    if let next { await play(next, chatID: id) }
                }
            }
            return .json(state.chats[index].chat)
        }
    }

    // MARK: Chats

    private func chatList(_ request: DemoRequest) -> DemoResponse {
        .json(state.value.chatList(
            q: request.query["q"] ?? "", projectID: request.query["project_id"], offset: request.integer("offset") ?? 0,
            limit: request.integer("limit") ?? 50
        ))
    }

    private func createChat(_ request: DemoRequest) -> DemoResponse {
        guard let body = request.json else { return .invalidBody }
        let input = request.decoded(ContentBody.self)?.content ?? []
        let now = now()
        return state.withLock { state in
            var chat = state.newChat
            chat.id = DemoState.newID()
            chat.rootChatID = chat.id
            chat.diffStatus?.chatID = chat.id
            let stamp = Timestamp(date: now)
            (chat.createdAt, chat.updatedAt, chat.titleUpdatedAt) = (stamp, stamp, stamp)
            let content = state.messageParts(input)
            if let title = body["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                chat.title = title
                chat.titleSource = .user
            } else {
                chat.title = DemoState.fallbackTitle(DemoState.text(of: content))
                chat.titleSource = .fallback
            }
            if let model = body["model_config_id"]?.stringValue {
                guard state.hasModel(model) else { return .error(400, "Invalid model config ID.") }
                chat.lastModelConfigID = model
            }
            if let effort = body["reasoning_effort"]?.stringValue { chat.lastReasoningEffort = effort }
            if let project = body["project_id"]?.stringValue {
                guard state.projectIndex(project) != nil else { return .error(404, "Chat project not found.") }
                chat.projectID = project
            }
            if let workspace = body["workspace_id"]?.stringValue { state.bind(&chat, toWorkspace: workspace) }
            if body["plan_mode"]?.stringValue == ChatPlanMode.plan.rawValue { chat.planMode = .plan }
            state.chats.append(DemoChat(chat: chat, messages: []))
            let index = state.chats.count - 1
            state.publishWatch(.created, chat)
            if !content.isEmpty {
                // With content the chat starts in `running`.
                let turn = state.beginTurn(index, content: content, modelConfigID: nil, now: now).turn
                state.chats[index].turn = start(turn, chatID: chat.id)
            }
            return .json(state.chats[index].chat, status: 201)
        }
    }

    /// `PATCH /api/v2/chats/{chat}` (docs/04 section 2.4): every field is
    /// optional, and an omitted one changes nothing.
    private func updateChat(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let body = request.json else { return .invalidBody }
        let now = Timestamp(date: now())
        return withChat(id) { state, index in
            let active = state.chats[index].turn != nil
            if let title = body["title"]?.stringValue {
                state.chats[index].chat.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                state.chats[index].chat.titleSource = .user
                state.chats[index].chat.titleUpdatedAt = now
                state.publishWatch(.titleChange, state.chats[index].chat)
            }
            if let archived = body["archived"]?.boolValue {
                if archived, active {
                    return .error(409, "Cannot archive an active chat. Interrupt or wait for the chat to finish first.")
                }
                state.chats[index].chat.archived = archived
                if archived { state.pin(index, order: 0) }
            }
            if let workspace = body["workspace_id"]?.stringValue {
                state.bind(&state.chats[index].chat, toWorkspace: workspace)
            }
            if let project = body["project_id"]?.stringValue {
                if active {
                    return .error(409, "Cannot move an active chat. Interrupt or wait for the chat to finish first.")
                }
                if project == DemoState.nilUUID {
                    state.chats[index].chat.projectID = nil
                } else if state.projectIndex(project) != nil {
                    state.chats[index].chat.projectID = project
                } else {
                    return .error(404, "Chat project not found.")
                }
            }
            if let order = body["pin_order"]?.doubleValue { state.pin(index, order: Int(order)) }
            if let read = body["read"]?.boolValue { state.chats[index].chat.hasUnread = !read }
            if let mode = body["plan_mode"]?.stringValue {
                guard mode.isEmpty || mode == ChatPlanMode.plan.rawValue else { return .error(400, "Invalid plan_mode value.") }
                state.chats[index].chat.planMode = mode.isEmpty ? nil : .plan
            }
            return .noContent
        }
    }

    /// `GET /api/v2/chats/by-workspace` (section 2.5): each workspace's
    /// latest chat that is not archived.
    private func chatsByWorkspace(_ request: DemoRequest) -> DemoResponse {
        let ids = (request.query["workspace_ids"] ?? "").split(separator: ",").map(String.init)
        let chats = state.value.chats.map(\.chat).filter { !$0.archived }.sorted { $0.updatedAt > $1.updatedAt }
        var latest: [String: String] = [:]
        for id in ids {
            latest[id] = chats.first { $0.workspaceID == id }?.id
        }
        return .json(latest)
    }

    // MARK: Messages

    private func messages(_ id: String, _ request: DemoRequest) -> DemoResponse {
        let limit = request.integer("limit") ?? 50
        guard (1...200).contains(limit) else { return .error(400, "Invalid limit parameter (1-200).") }
        return withChat(id) { state, index in
            .json(state.messagesPage(
                index, beforeID: request.query["before_id"].flatMap { Int64($0) },
                afterID: request.query["after_id"].flatMap { Int64($0) }, limit: limit
            ))
        }
    }

    private func createMessage(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let body = request.decoded(ContentBody.self) else { return .invalidBody }
        let now = now()
        return withChat(id) { state, index in
            guard !state.chats[index].chat.archived else { return .error(400, "Cannot send messages to an archived chat.") }
            let content = state.messageParts(body.content)
            guard state.chats[index].turn == nil else {
                let queued = state.enqueue(index, content: content, modelConfigID: body.modelConfigID, now: now)
                return .json(CreatedMessage(queuedMessage: queued, queued: true))
            }
            let turn = state.beginTurn(index, content: content, modelConfigID: body.modelConfigID, now: now)
            state.chats[index].turn = start(turn.turn, chatID: id)
            return .json(CreatedMessage(message: turn.message, queued: false))
        }
    }

    /// `PATCH /api/v2/chats/{chat}/messages/{message}` (section 3.4): the
    /// edit deletes the message and every later one, clears the queue and
    /// starts a new turn.
    private func editMessage(_ id: String, _ message: String, _ request: DemoRequest) -> DemoResponse {
        guard let messageID = Int64(message) else { return .error(400, "Invalid chat message ID.") }
        guard let body = request.decoded(ContentBody.self) else { return .invalidBody }
        let now = now()
        return withChat(id) { state, index in
            guard let position = state.chats[index].messages.firstIndex(where: { $0.message.id == messageID }) else {
                return .error(404, "Chat message not found.")
            }
            guard state.chats[index].messages[position].message.role == .user else {
                return .error(400, "Only user messages can be edited.")
            }
            guard state.chats[index].turn == nil else {
                return .error(409, "Chat is not in a state that accepts message edits.")
            }
            let deleted = state.chats[index].messages[position...].map(\.message.id)
            state.chats[index].messages.removeSubrange(position...)
            let version = state.bump(index)
            state.chats[index].resets.append(DemoHistoryReset(fromMessageID: messageID, version: version))
            var events = [ChatStreamEvent(
                type: .historyReset, chatID: id, historyReset: ChatStreamHistoryReset(fromMessageID: messageID),
                snapshotVersion: version
            )]
            if !state.chats[index].queue.isEmpty {
                state.chats[index].queue = []
                events.append(state.queueUpdate(index))
            }
            state.publish(events, chatID: id)
            let turn = state.beginTurn(index, content: state.messageParts(body.content), modelConfigID: body.modelConfigID, now: now)
            state.chats[index].turn = start(turn.turn, chatID: id)
            return .json(EditedMessage(message: turn.message, deletedMessageIDs: deleted))
        }
    }

    private func interrupt(_ id: String) -> DemoResponse {
        let now = now()
        return withChat(id) { state, index in
            // With nothing to interrupt the chat comes back unchanged.
            if let running = state.chats[index].turn {
                running.cancel()
                let next = state.interruptTurn(index, now: now)
                state.chats[index].turn = next.map { start($0, chatID: id) }
            }
            return .json(state.chats[index].chat)
        }
    }

    // MARK: Queue (section 5)

    private func withQueued(
        _ id: String, _ queued: String, _ body: (inout DemoState, Int, Int) -> DemoResponse
    ) -> DemoResponse {
        withChat(id) { state, index in
            guard let position = state.chats[index].queue.firstIndex(where: { String($0.id) == queued }) else {
                return .error(404, "Queued message not found.")
            }
            return body(&state, index, position)
        }
    }

    private func deleteQueued(_ id: String, _ queued: String) -> DemoResponse {
        withQueued(id, queued) { state, index, position in
            state.chats[index].queue.remove(at: position)
            state.publish([state.queueUpdate(index)], chatID: id)
            return .noContent
        }
    }

    /// "Send now". The demo has no steer lane: the message moves to the
    /// front of the queue and starts the next turn.
    private func promoteQueued(_ id: String, _ queued: String) -> DemoResponse {
        withQueued(id, queued) { state, index, position in
            let message = state.chats[index].queue.remove(at: position)
            state.chats[index].queue.insert(message, at: 0)
            state.publish([state.queueUpdate(index)], chatID: id)
            return .error(202, "Queued message promotion accepted.")
        }
    }

    /// Begins an edit with `{"editing": true}`, saves it with content and
    /// `editing: false`, cancels it with `{"editing": false}`. A message
    /// being edited is not delivered.
    private func editQueued(_ id: String, _ queued: String, _ request: DemoRequest) -> DemoResponse {
        guard let body = request.json else { return .invalidBody }
        let content = request.decoded(ContentBody.self)?.content
        guard content != nil || body["editing"] != nil else { return .error(400, "Nothing to edit.") }
        let now = now()
        return withQueued(id, queued) { state, index, position in
            if let content {
                state.chats[index].queue[position].content = state.messageParts(content)
                if let model = body["model_config_id"]?.stringValue {
                    state.chats[index].queue[position].modelConfigID = model
                }
            }
            let editing = body["editing"]?.boolValue ?? false
            state.chats[index].queue[position].editingSince = editing ? Timestamp(date: now) : nil
            state.publish([state.queueUpdate(index)], chatID: id)
            if state.chats[index].turn == nil, let turn = state.startQueued(index, now: now) {
                state.chats[index].turn = start(turn, chatID: id)
            }
            return .noContent
        }
    }

    // MARK: Reads of one chat

    /// The chat's user prompts, newest first (section 3.2).
    private func prompts(_ id: String, _ request: DemoRequest) -> DemoResponse {
        let limit = request.integer("limit") ?? 0
        guard (0...2000).contains(limit) else { return .error(400, "Invalid limit parameter (0-2000).") }
        return withChat(id) { state, index in
            let prompts = state.chats[index].messages.map(\.message).filter { $0.role == .user }.reversed()
                .map { Prompt(id: $0.id, text: DemoState.text(of: $0.content ?? [])) }
                .filter { !$0.text.isEmpty }
            return .json(Prompts(prompts: Array(prompts.prefix(limit == 0 ? 500 : limit))))
        }
    }

    /// The files of the messages before `before_id`, newest first (section 9.3).
    private func attachments(_ id: String, _ request: DemoRequest) -> DemoResponse {
        let before = request.query["before_id"].flatMap { Int64($0) }
        return withChat(id) { state, index in
            var attachments: [ChatAttachment] = []
            for message in state.chats[index].messages.map(\.message).reversed() where before.map({ message.id < $0 }) ?? true {
                for (position, part) in (message.content ?? []).enumerated() {
                    if case .file(let file) = part {
                        attachments.append(ChatAttachment(messageID: message.id, partIndex: position, role: message.role, file: file, createdBy: message.createdBy))
                    }
                }
            }
            return .json(ChatAttachmentsResponse(attachments: attachments))
        }
    }

    /// `GET /api/v2/chats/{chat}/diff` (section 7), for the chat's own ref
    /// or the ref the query names.
    private func diff(_ id: String, _ request: DemoRequest) -> DemoResponse {
        let origin = request.query["origin"], branch = request.query["branch"]
        guard (origin == nil) == (branch == nil) else {
            return .error(400, "Set the origin and branch query parameters together, or omit both.")
        }
        return withChat(id) { state, _ in
            guard let contents = state.json["chat-diffs"]?[id] else {
                // A chat with no ref has no diff: `ChatDiffContents` with its ID only.
                return origin == nil ? .json(["chat_id": id]) : .error(404, "The chat does not track that ref.")
            }
            if let origin, contents["remote_origin"]?.stringValue != origin || contents["branch"]?.stringValue != branch {
                return .error(404, "The chat does not track that ref.")
            }
            return .json(contents)
        }
    }

    private func cost(_ id: String) -> DemoResponse {
        withChat(id) { state, _ in
            // A chat made in the demo has spent nothing.
            state.json["chat-costs"]?[id].map { .json($0) } ?? .json(Cost(chatID: id))
        }
    }

    // MARK: Files (section 9)

    private func uploadFile(_ request: DemoRequest) -> DemoResponse {
        guard request.query["organization"] != nil else { return .error(400, "Missing organization query parameter.") }
        guard let name = request.uploadedFileName else { return .error(400, "Filename is required.") }
        let id = DemoState.newID()
        let type = request.headers["Content-Type"] ?? "application/octet-stream"
        state.withLock { $0.files[id] = DemoFile(name: name, mediaType: type, data: request.body) }
        return .json(["id": id], status: 201)
    }

    private func file(_ id: String) -> DemoResponse {
        guard let file = state.value.files[id] else { return .resourceNotFound }
        return DemoResponse(status: 200, body: file.data, contentType: file.mediaType)
    }

    /// The file would land in the chat's workspace. The demo has no agent
    /// to write it, so only the reference the message carries is real.
    private func uploadWorkspaceFile(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let name = request.uploadedFileName else { return .error(400, "Filename is required.") }
        return withChat(id) { state, index in
            guard let workspaceID = state.chats[index].chat.workspaceID, let workspace = state.workspaceIndex(workspaceID) else {
                return .error(409, "Chat has no workspace to upload to.")
            }
            let status = state.workspaces[workspace]["latest_build"]?["status"]?.stringValue ?? ""
            guard status == "running" else {
                return .error(409, "Workspace is \(status). Start the workspace before uploading files.")
            }
            return .json(WorkspaceFile(
                path: "/home/coder/uploads/" + name, name: name, size: Int64(request.body.count),
                mediaType: request.headers["Content-Type"] ?? "application/octet-stream", workspaceID: workspaceID
            ), status: 201)
        }
    }
}

extension DemoRequest {
    /// The name in `Content-Disposition: attachment; filename="file";
    /// filename*=UTF-8''<percent-encoded name>` (section 9.1).
    var uploadedFileName: String? {
        guard let disposition = headers["Content-Disposition"], let marker = disposition.range(of: "filename*=UTF-8''") else {
            return nil
        }
        let name = disposition[marker.upperBound...].removingPercentEncoding ?? ""
        return name.isEmpty ? nil : name
    }
}

extension DemoState {
    static let nilUUID = "00000000-0000-0000-0000-000000000000"

    /// `chatprompt.FallbackTitle`: the first 80 characters of the message
    /// on one line.
    static func fallbackTitle(_ message: String) -> String {
        let title = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if title.isEmpty { return "New Chat" }
        return title.count > 80 ? title.prefix(79) + "…" : title
    }

    static func text(of content: [ChatMessagePart]) -> String {
        content.compactMap { part in
            if case .text(let text) = part { text.text } else { nil }
        }.joined(separator: " ")
    }

    func hasModel(_ id: String) -> Bool {
        (json["chat-models"]?["models"]?.arrayValue ?? []).contains { $0["id"]?.stringValue == id }
    }

    /// The parts stored for what the user sent.
    func messageParts(_ input: [ChatInputPart]) -> [ChatMessagePart] {
        input.compactMap { part -> ChatMessagePart? in
            switch part.type {
            case .text:
                return part.text.map { .text(ChatTextPart(text: $0)) }
            case .file:
                guard let id = part.fileID, let file = files[id] else { return nil }
                return .file(ChatFilePart(mediaType: file.mediaType, name: file.name, fileID: id))
            case .fileReference:
                guard let name = part.fileName else { return nil }
                return .fileReference(ChatFileReferencePart(
                    fileName: name, startLine: part.startLine ?? 0, endLine: part.endLine ?? 0, content: part.content ?? ""
                ))
            case .workspaceFileReference:
                guard let path = part.workspaceFilePath, let workspace = part.workspaceFileWorkspaceID else { return nil }
                return .workspaceFileReference(ChatWorkspaceFileReferencePart(
                    workspaceFilePath: path, workspaceFileName: part.workspaceFileName ?? "",
                    workspaceFileSize: Int(part.workspaceFileSize ?? 0), workspaceFileWorkspaceID: workspace,
                    workspaceFileMediaType: part.workspaceFileMediaType
                ))
            case .skillInvocation:
                guard let name = part.skillName, let source = part.skillSource else { return nil }
                return .skillInvocation(ChatSkillInvocationPart(skillName: name, skillSource: source))
            case .unknown:
                return nil
            }
        }
    }

    /// Points a chat at a workspace and its latest build and agent. The nil
    /// UUID, or a workspace the demo does not have, clears it.
    func bind(_ chat: inout Chat, toWorkspace id: String) {
        let workspace = workspaceIndex(id).map { workspaces[$0] }
        chat.workspaceID = workspace == nil ? nil : id
        chat.buildID = workspace?["latest_build"]?["id"]?.stringValue
        chat.agentID = workspace.flatMap(Self.agentIDs)?.first
    }

    static func agentIDs(of workspace: JSONValue) -> [String] {
        (workspace["latest_build"]?["resources"]?.arrayValue ?? [])
            .flatMap { $0["agents"]?.arrayValue ?? [] }
            .compactMap { $0["id"]?.stringValue }
    }

    /// `pin_order` (section 2.4): 0 unpins, a positive value pins a chat at
    /// the end or moves a pinned one to that position. The pinned chats
    /// keep the orders 1 to n.
    mutating func pin(_ index: Int, order: Int) {
        var pinned = chats.indices.filter { $0 != index && chats[$0].chat.pinOrder > 0 }
            .sorted { chats[$0].chat.pinOrder < chats[$1].chat.pinOrder }
        let wasPinned = chats[index].chat.pinOrder > 0
        chats[index].chat.pinOrder = 0
        if order > 0 {
            pinned.insert(index, at: wasPinned ? min(order - 1, pinned.count) : pinned.count)
        }
        for (position, chat) in pinned.enumerated() {
            chats[chat].chat.pinOrder = Int32(position + 1)
        }
    }

    /// The demo has no model to write a title, so the proposal is the
    /// fallback title of the chat's first prompt.
    func proposedTitle(_ index: Int) -> String {
        let first = chats[index].messages.first { $0.message.role == .user }?.message.content ?? []
        return Self.fallbackTitle(Self.text(of: first))
    }
}

/// The `content` and model of `CreateChatRequest`, `CreateChatMessageRequest`,
/// `EditChatMessageRequest` and `EditChatQueuedMessageRequest`.
private struct ContentBody: Decodable {
    var content: [ChatInputPart]
    var modelConfigID: String?

    enum CodingKeys: String, CodingKey {
        case content
        case modelConfigID = "model_config_id"
    }
}

/// `CreateChatMessageResponse`.
private struct CreatedMessage: Encodable {
    var message: ChatMessage?
    var queuedMessage: ChatQueuedMessage?
    var queued: Bool

    enum CodingKeys: String, CodingKey {
        case message
        case queuedMessage = "queued_message"
        case queued
    }
}

/// `EditChatMessageResponse`.
private struct EditedMessage: Encodable {
    var message: ChatMessage
    var deletedMessageIDs: [Int64]

    enum CodingKeys: String, CodingKey {
        case message
        case deletedMessageIDs = "deleted_message_ids"
    }
}

/// `ChatPrompt`.
private struct Prompt: Encodable {
    var id: Int64
    var text: String
}

/// `ChatPromptsResponse`.
private struct Prompts: Encodable {
    var prompts: [Prompt]
}

/// `ChatCost` of a chat that has made no request.
private struct Cost: Encodable {
    var chatID: String
    var totalCostMicros = 0
    var requestCount = 0
    var unpricedRequestCount = 0

    enum CodingKeys: String, CodingKey {
        case chatID = "chat_id"
        case totalCostMicros = "total_cost_micros"
        case requestCount = "request_count"
        case unpricedRequestCount = "unpriced_request_count"
    }
}

/// `UploadChatWorkspaceFileResponse`.
private struct WorkspaceFile: Encodable {
    var path: String
    var name: String
    var size: Int64
    var mediaType: String
    var workspaceID: String

    enum CodingKeys: String, CodingKey {
        case path, name, size
        case mediaType = "media_type"
        case workspaceID = "workspace_id"
    }
}
