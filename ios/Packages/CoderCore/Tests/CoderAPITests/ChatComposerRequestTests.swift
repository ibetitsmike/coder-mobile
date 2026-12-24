import Foundation
import Testing
@testable import CoderAPI
import CoderModels

let chatID = "5a3c1f9e-0000-4000-8000-000000000001"

@Suite("Chat composer request builders (docs/04 section 2)")
struct ChatComposerRequestTests {
    @Test("Plain send carries model config, reasoning effort and an empty mcp_server_ids array")
    func plainSend() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(
                    content: [.text("hi")],
                    modelConfigID: "m1",
                    mcpServerIDs: [],
                    reasoningEffort: "high"
                )
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"text","text":"hi"}],"model_config_id":"m1","reasoning_effort":"high","mcp_server_ids":[]}
            """
        )
    }

    @Test("Send after a turn queues with busy_behavior")
    func queueAfterTurn() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(
                    content: [.text("later")],
                    busyBehavior: .queue
                )
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"text","text":"later"}],"busy_behavior":"queue"}
            """
        )
    }

    @Test("Implement plan sends an empty plan_mode string to clear it")
    func implementPlan() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(
                    content: [.text("Implement the plan.")],
                    planMode: ""
                )
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"text","text":"Implement the plan."}],"plan_mode":""}
            """
        )
    }

    @Test("Skill invocation part carries skill_source and skill_name")
    func skillInvocation() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(content: [.skillInvocation(source: .personal, name: "review")])
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"skill-invocation","skill_source":"personal","skill_name":"review"}]}
            """
        )
    }

    @Test("File part carries only the file id")
    func filePart() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(content: [.file(fileID: "f1")])
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"file","file_id":"f1"}]}
            """
        )
    }

    @Test("Workspace file reference part carries all five workspace_file fields")
    func workspaceFileReference() {
        expectGolden(
            API.createChatMessage(
                chatID: chatID,
                request: CreateChatMessageRequest(content: [
                    .workspaceFileReference(
                        path: "/home/coder/report.pdf",
                        name: "report.pdf",
                        size: 2048,
                        mediaType: "application/pdf",
                        workspaceID: "11111111-1111-1111-1111-111111111111"
                    ),
                ])
            ),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages",
            body: """
            {"content":[{"type":"workspace-file-reference","workspace_file_path":"/home/coder/report.pdf","workspace_file_name":"report.pdf","workspace_file_size":2048,"workspace_file_media_type":"application/pdf","workspace_file_workspace_id":"11111111-1111-1111-1111-111111111111"}]}
            """
        )
    }

    @Test("History edit sends only content and mcp_server_ids")
    func historyEdit() {
        expectGolden(
            API.editChatMessage(
                chatID: chatID,
                messageID: 42,
                request: EditChatMessageRequest(content: [.text("edited")], mcpServerIDs: ["mcp1"])
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/messages/42",
            body: """
            {"content":[{"type":"text","text":"edited"}],"mcp_server_ids":["mcp1"]}
            """
        )
    }

    @Test("Queued edit begin, cancel and save")
    func queuedEdit() {
        expectGolden(
            API.editChatQueuedMessage(chatID: chatID, queuedMessageID: 9, request: EditChatQueuedMessageRequest(editing: true)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/queue/9",
            body: """
            {"editing":true}
            """
        )
        expectGolden(
            API.editChatQueuedMessage(chatID: chatID, queuedMessageID: 9, request: EditChatQueuedMessageRequest(editing: false)),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/queue/9",
            body: """
            {"editing":false}
            """
        )
        expectGolden(
            API.editChatQueuedMessage(
                chatID: chatID,
                queuedMessageID: 9,
                request: EditChatQueuedMessageRequest(content: [.text("saved")], editing: false)
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/queue/9",
            body: """
            {"content":[{"type":"text","text":"saved"}],"editing":false}
            """
        )
    }

    @Test("Plan mode on and clear through updateChat")
    func planModeUpdate() {
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(planMode: "plan")),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"plan_mode":"plan"}
            """
        )
        expectGolden(
            API.updateChat(chatID: chatID, request: UpdateChatRequest(planMode: "")),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"plan_mode":""}
            """
        )
    }

    @Test("Workspace detach sends the nil UUID as workspace_id")
    func workspaceDetach() {
        expectGolden(
            API.updateChat(
                chatID: chatID,
                request: UpdateChatRequest(workspaceID: "00000000-0000-0000-0000-000000000000")
            ),
            method: "PATCH",
            url: "https://coder.example.com/api/v2/chats/\(chatID)",
            body: """
            {"workspace_id":"00000000-0000-0000-0000-000000000000"}
            """
        )
    }

    @Test("Interrupt, compact, clear, refresh context, promote and delete send no body")
    func noBodyRoutes() {
        expectGolden(
            API.interruptChat(chatID: chatID),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/interrupt"
        )
        expectGolden(
            API.compactChat(chatID: chatID),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/compact"
        )
        expectGolden(
            API.clearChat(chatID: chatID),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/clear"
        )
        expectGolden(
            API.refreshChatContext(chatID: chatID),
            method: "PUT",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/context"
        )
        expectGolden(
            API.promoteChatQueuedMessage(chatID: chatID, queuedMessageID: 9),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/queue/9/promote"
        )
        expectGolden(
            API.deleteChatQueuedMessage(chatID: chatID, queuedMessageID: 9),
            method: "DELETE",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/queue/9"
        )
    }

    @Test("getChatPrompts sends limit as a query parameter")
    func prompts() {
        expectGolden(
            API.getChatPrompts(chatID: chatID, limit: 500),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/prompts?limit=500"
        )
    }

    /// Raw-body uploads cannot go through expectGolden, whose no-body branch
    /// rejects any body; these assertions mirror it for `Data` bodies.
    private func expectRawBodyGolden(
        _ request: APIRequest<some Sendable>,
        method: String,
        url: String,
        data: Data,
        contentType: String,
        contentDisposition: String
    ) {
        let urlRequest = request.urlRequest(baseURL: goldenBaseURL)
        #expect(urlRequest.httpMethod == method)
        #expect(urlRequest.url?.absoluteString == url)
        #expect(urlRequest.httpBody == data)
        #expect(urlRequest.value(forHTTPHeaderField: "Content-Type") == contentType)
        #expect(urlRequest.value(forHTTPHeaderField: "Content-Disposition") == contentDisposition)
    }

    @Test("Upload chat file streams the raw bytes with the RFC 5987 filename header")
    func uploadChatFile() {
        expectRawBodyGolden(
            API.uploadChatFile(organizationID: "org1", fileName: "résumé v2.pdf", contentType: "application/pdf", data: Data("pdf-bytes".utf8)),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/files?organization=org1",
            data: Data("pdf-bytes".utf8),
            contentType: "application/pdf",
            contentDisposition: "attachment; filename=\"file\"; filename*=UTF-8''r%C3%A9sum%C3%A9%20v2.pdf"
        )
    }

    @Test("Upload with an empty content type falls back to application/octet-stream")
    func uploadChatFileOctetStream() {
        expectRawBodyGolden(
            API.uploadChatFile(organizationID: "org1", fileName: "blob.bin", contentType: "", data: Data([0x00, 0x01])),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/files?organization=org1",
            data: Data([0x00, 0x01]),
            contentType: "application/octet-stream",
            contentDisposition: "attachment; filename=\"file\"; filename*=UTF-8''blob.bin"
        )
    }

    @Test("Workspace file upload posts to the chat's workspace-files path")
    func uploadChatWorkspaceFile() {
        expectRawBodyGolden(
            API.uploadChatWorkspaceFile(chatID: chatID, fileName: "a b.csv", contentType: "text/csv", data: Data("csv".utf8)),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/workspace-files",
            data: Data("csv".utf8),
            contentType: "text/csv",
            contentDisposition: "attachment; filename=\"file\"; filename*=UTF-8''a%20b.csv"
        )
    }

    @Test("A workspace file upload waits longer for its answer")
    func workspaceFileIdleTimeout() {
        let upload = API.uploadChatWorkspaceFile(chatID: chatID, fileName: "a.zip", contentType: "", data: Data())
        #expect(upload.urlRequest(baseURL: URL(string: "https://coder.example.com")!).timeoutInterval == 300)
        #expect(API.getChatFile(fileID: "f1").urlRequest(baseURL: URL(string: "https://coder.example.com")!).timeoutInterval == 60)
    }

    @Test("getChatFile decodes the raw body as data")
    func getChatFile() {
        let request = API.getChatFile(fileID: "f1")
        expectGolden(
            request,
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/files/f1"
        )
        #expect(request.decoding == .data)
    }

    @Test("A send keeps its raw reply for the caller to read; an edit ignores it, as the web does")
    func sendKeepsTheRawReplyAndEditIgnoresIt() {
        let send = API.createChatMessage(chatID: chatID, request: CreateChatMessageRequest(content: [.text("hi")]))
        let edit = API.editChatMessage(chatID: chatID, messageID: 7, request: EditChatMessageRequest(content: [.text("hi")]))
        #expect(send.decoding == .data)
        #expect(edit.decoding == .empty)
    }
}