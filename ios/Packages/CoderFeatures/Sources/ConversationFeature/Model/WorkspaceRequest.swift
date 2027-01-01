import CoderAPI
import CoderModels
import DesignKit
import Foundation

let requestWorkspaceTool = "request_workspace"

/// The last call after the last user message that waits for the user to allow a workspace.
func askedForWorkspace(_ entries: [ParsedMessageEntry]) -> String? {
    let start = (entries.lastIndex { $0.message.role == .user }).map { $0 + 1 } ?? entries.startIndex
    let tool = entries[start...].flatMap(\.parsed.tools).last { $0.name == requestWorkspaceTool && $0.status == .completed }
    guard let tool, !tool.isError, asString(tool.result?.objectValue?["outcome"]) == "waiting" else { return nil }
    return tool.id
}

/// The server answers with an empty body when the chat does not wait.
func decodeWorkspaceRequest(_ body: Data) throws -> ChatWorkspaceRequest? {
    body.isEmpty ? nil : try WireJSON.decoder.decode(ChatWorkspaceRequest?.self, from: body)
}

/// What makes the app read the request: another call, the connection, or an answer that the server refused.
struct WorkspaceAsk: Hashable {
    var toolID: String?
    var isOffline: Bool
    var refusal: CoderToast.ID?
}

extension ComposerModel {
    var workspaceAsk: WorkspaceAsk {
        WorkspaceAsk(toolID: askedWorkspaceToolID, isOffline: isOffline, refusal: workspaceRefusal)
    }

    private var askedWorkspaceToolID: String? {
        guard let chat, chat.parentChatID == nil, chat.ownerID == currentUserID, !isArchived, chatStatus == .waiting else { return nil }
        return conversation.shownTranscript?.askedForWorkspace
    }

    public var workspaceRequest: ChatWorkspaceRequest? {
        guard let readWorkspaceRequest, readWorkspaceRequest.toolID == askedWorkspaceToolID else { return nil }
        return readWorkspaceRequest.request
    }

    /// An answer during a history edit would be deleted with the messages after the edited one.
    public var canAnswerWorkspace: Bool {
        if case .history? = target { return false }
        return !isOffline && !isSubmissionPending && !isWorkspacePending
    }

    func observeWorkspaceRequest() async {
        let ask = workspaceAsk
        guard let toolID = ask.toolID, !ask.isOffline else { return }
        while !Task.isCancelled {
            do {
                let request = try await service.getWorkspaceRequest()
                guard !Task.isCancelled else { return }
                readWorkspaceRequest = request.map { (toolID, $0) }
                return
            } catch {
                guard !Task.isCancelled else { return }
                // The server does not have these requests, or not for this user.
                if let status = (error as? APIError)?.status, status == 403 || status == 404 {
                    readWorkspaceRequest = nil
                    return
                }
            }
            try? await Task.sleep(for: workspaceRequestRetry)
        }
    }

    public func answerWorkspaceRequest(approve: Bool) async {
        guard canAnswerWorkspace, let request = workspaceRequest else { return }
        if let workspaceRefusal, notice?.id == workspaceRefusal { notice = nil }
        let service = service
        do {
            try await trackSubmission {
                try await service.answerWorkspaceRequest(AnswerChatWorkspaceRequest(toolCallID: request.toolCallID, approve: approve))
            } onError: {}.value
            readWorkspaceRequest = nil
            cache.invalidateChatEntity(chatID)
        } catch {
            showNotice(errorMessage(error, fallback: L10n.string("workspaceRequest.failed")), style: .error)
            workspaceRefusal = notice?.id
        }
    }
}
