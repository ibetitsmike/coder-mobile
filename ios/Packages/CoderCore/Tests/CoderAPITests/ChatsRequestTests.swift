import Foundation
import Testing
@testable import CoderAPI
import CoderModels

@Suite("Chat request builders (docs/04 section 2)")
struct ChatsRequestTests {
    @Test("Sidebar first page: limit, offset 0, archived filter (queries/chats.ts:1343-1352)")
    func sidebarFirstPage() {
        expectGolden(
            API.getChats(limit: 50, offset: 0, q: "archived:false"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats?limit=50&offset=0&q=archived%3Afalse"
        )
    }

    @Test("Sidebar with filters and a project folder")
    func sidebarFiltered() {
        expectGolden(
            API.getChats(limit: 50, offset: 50, q: "archived:false has_unread:true status:running,interrupting", projectID: "5a3c1f9e-0000-4000-8000-000000000001"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats?limit=50&offset=50&q=archived%3Afalse+has_unread%3Atrue+status%3Arunning%2Cinterrupting&project_id=5a3c1f9e-0000-4000-8000-000000000001"
        )
    }

    @Test("Search sends limit and q only (queries/chats.ts:1428-1436)")
    func search() {
        expectGolden(
            API.getChats(limit: 50, q: "title:fix"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats?limit=50&q=title%3Afix"
        )
    }

    @Test("Search in a project adds project_id, without an offset")
    func searchInProject() {
        expectGolden(
            API.getChats(limit: 50, q: "archived:false search:\"auth\"", projectID: "5a3c1f9e-0000-4000-8000-000000000001"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats?limit=50&q=archived%3Afalse+search%3A%22auth%22&project_id=5a3c1f9e-0000-4000-8000-000000000001"
        )
    }

    @Test("Empty values are dropped like getURLWithSearchParams")
    func emptyDropped() {
        expectGolden(API.getChats(q: ""), method: "GET", url: "https://coder.example.com/api/v2/chats")
    }

    @Test("getChatProjects hits the experimental projects path (api.ts:3311-3316)")
    func chatProjects() {
        expectGolden(
            API.getChatProjects(),
            method: "GET",
            url: "https://coder.example.com/api/experimental/chats/projects"
        )
    }

    @Test("getChatModels percent-encodes the org id like encodeURIComponent (api.ts:4188-4204)")
    func chatModels() {
        expectGolden(
            API.getChatModels(organizationID: "5a3c1f9e-0000-4000-8000-000000000001"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/5a3c1f9e-0000-4000-8000-000000000001/chats/models"
        )
    }

    @Test("getChatModels escapes characters encodeURIComponent escapes")
    func chatModelsEncoding() {
        expectGolden(
            API.getChatModels(organizationID: "org a+b/c"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org%20a%2Bb%2Fc/chats/models"
        )
    }

    @Test("getChatModel fetches one model config, both ids encoded (api.ts:355-356, 4201-4209)")
    func chatModel() {
        expectGolden(
            API.getChatModel(organizationID: "org a+b", modelID: "5a3c1f9e-0000-4000-8000-000000000002"),
            method: "GET",
            url: "https://coder.example.com/api/v2/organizations/org%20a%2Bb/chats/models/5a3c1f9e-0000-4000-8000-000000000002"
        )
    }

    @Test("getChat fetches one chat (api.ts:3458-3468)")
    func getChat() {
        expectGolden(
            API.getChat(chatID: "5a3c1f9e-0000-4000-8000-000000000001"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001"
        )
    }

    @Test("getChatMessages sends before_id, after_id and limit in web order (api.ts:3478-3501)")
    func chatMessagesAllParams() {
        expectGolden(
            API.getChatMessages(chatID: "5a3c1f9e-0000-4000-8000-000000000001", beforeID: 40, afterID: 10, limit: 50),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001/messages?before_id=40&after_id=10&limit=50"
        )
    }

    @Test("getChatMessages omits a zero before_id like the web truthiness check")
    func chatMessagesZeroBefore() {
        expectGolden(
            API.getChatMessages(chatID: "5a3c1f9e-0000-4000-8000-000000000001", beforeID: 0, limit: 50),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001/messages?limit=50"
        )
    }

    @Test("getChatAttachments sends before_id (api.ts:3514-3532)")
    func chatAttachmentsBefore() {
        expectGolden(
            API.getChatAttachments(chatID: "5a3c1f9e-0000-4000-8000-000000000001", beforeID: 40),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001/attachments?before_id=40"
        )
    }

    @Test("getChatNestedCalls sends the message bounds and limit")
    func chatNestedCalls() {
        expectGolden(
            API.getChatNestedCalls(chatID: "chat a/b", messageID: 40),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/fork/chat%20a%2Fb/nested-calls?min_message_id=40&before_message_id=41&limit=200"
        )
        expectGolden(
            API.getChatNestedCalls(chatID: "c", messageID: 40, page: "a=b"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/fork/c/nested-calls?min_message_id=40&before_message_id=41&limit=200&page=a%3Db"
        )
    }

    @Test("The workspace request is read and answered at the fork's endpoints")
    func chatWorkspaceRequest() {
        expectGolden(
            API.getChatWorkspaceRequest(chatID: "a/b"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/fork/a%2Fb/workspace-request"
        )
        expectGolden(
            API.answerChatWorkspaceRequest(chatID: "c", request: AnswerChatWorkspaceRequest(toolCallID: "ask", approve: false)),
            method: "POST",
            url: "https://coder.example.com/api/v2/chats/fork/c/workspace-request/answer",
            body: #"{"approve":false,"tool_call_id":"ask"}"#
        )
    }

    @Test("getChatMessages with no params has no query")
    func chatMessagesNoParams() {
        expectGolden(
            API.getChatMessages(chatID: "5a3c1f9e-0000-4000-8000-000000000001"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001/messages"
        )
    }

    @Test("streamChat sends only snapshot_version and no session token (api.ts:71-84)")
    func streamChat() {
        let request = API.streamChat(chatID: "5a3c1f9e-0000-4000-8000-000000000001", snapshotVersion: 7)
        expectGolden(
            request,
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/5a3c1f9e-0000-4000-8000-000000000001/stream?snapshot_version=7"
        )
        #expect(request.decoding == .empty)
    }
}

@Suite("Form URL encoding matches URLSearchParams")
struct FormURLEncodingTests {
    @Test func reservedCharacters() {
        #expect(FormURLEncoding.encodeComponent("a b:c,d/e?f&g=h~i'j(k)l!m*n-o.p_q") == "a+b%3Ac%2Cd%2Fe%3Ff%26g%3Dh%7Ei%27j%28k%29l%21m*n-o.p_q")
        #expect(FormURLEncoding.encodeComponent("é") == "%C3%A9")
    }
}
