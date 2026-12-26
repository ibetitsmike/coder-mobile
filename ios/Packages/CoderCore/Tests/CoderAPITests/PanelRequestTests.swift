import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Right panel request builders")
struct PanelRequestTests {
    @Test("getChatDiffContents without a ref sends no query")
    func diffWithoutRef() {
        expectGolden(
            API.getChatDiffContents(chatID: chatID, ref: nil),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/diff"
        )
    }

    @Test("getChatDiffContents with a ref sends origin then branch")
    func diffWithRef() {
        expectGolden(
            API.getChatDiffContents(
                chatID: chatID,
                ref: DiffStatusRef(remoteOrigin: "https://github.com/coder/coder", gitBranch: "fix/heartbeat")
            ),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/diff?origin=https%3A%2F%2Fgithub.com%2Fcoder%2Fcoder&branch=fix%2Fheartbeat"
        )
    }

    @Test("getChatDiffContents keeps an empty origin like axios does")
    func diffWithEmptyOrigin() {
        expectGolden(
            API.getChatDiffContents(
                chatID: chatID,
                ref: DiffStatusRef(remoteOrigin: "", gitBranch: "fix/heartbeat")
            ),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/diff?origin=&branch=fix%2Fheartbeat"
        )
    }

    @Test("getChatDiffLocalFile encodes the repository root and path")
    func diffLocalFile() {
        expectGolden(
            API.getChatDiffLocalFile(chatID: chatID, repoRoot: "/home/coder/my repo", path: "src/a+b&c.txt"),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/diff/local-file?repo_root=%2Fhome%2Fcoder%2Fmy+repo&path=src%2Fa%2Bb%26c.txt"
        )
    }

    @Test("probeChatDiffLocalFile sends no query")
    func probeDiffLocalFile() {
        expectGolden(
            API.probeChatDiffLocalFile(chatID: chatID),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/diff/local-file"
        )
    }

    @Test("getChatCost gets the chat cost")
    func chatCost() {
        expectGolden(
            API.getChatCost(chatID: chatID),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/cost"
        )
    }

    @Test("watchChatGit handshakes the git stream")
    func watchGit() {
        expectGolden(
            API.watchChatGit(chatID: chatID),
            method: "GET",
            url: "https://coder.example.com/api/v2/chats/\(chatID)/stream/git"
        )
    }

    @Test("watchAppPreview names the agent and the preview in the query")
    func watchPreview() {
        expectGolden(
            API.watchAppPreview(workspaceID: "ws-1", agentName: "main", previewSlug: "preview--0123abcd"),
            method: "GET",
            url: "https://coder.example.com/api/experimental/workspaces/ws-1/app-previews/watch?agent_name=main&preview_slug=preview--0123abcd"
        )
    }

    @Test("getPreviewAddress posts the preview without a region, and signInToPreview posts the same body")
    func previewRequests() {
        let workspaceID = "7b1d2e3f-0000-4000-8000-000000000001"
        let request = AppPreviewSignInRequest(agentName: "main", previewSlug: "preview--8080", urlPath: "/docs?x=1")
        let body = #"{"agent_name":"main","preview_slug":"preview--8080","url_path":"/docs?x=1"}"#
        expectGolden(
            API.getPreviewAddress(workspaceID: workspaceID, request: request),
            method: "POST",
            url: "https://coder.example.com/api/experimental/workspaces/\(workspaceID)/app-previews/address",
            body: body
        )
        expectGolden(
            API.signInToPreview(workspaceID: workspaceID, request: request),
            method: "POST",
            url: "https://coder.example.com/api/experimental/workspaces/\(workspaceID)/app-previews/sign-in",
            body: body
        )
        expectGolden(
            API.getPreviewAddress(
                workspaceID: workspaceID,
                request: AppPreviewSignInRequest(agentName: "main", previewSlug: "preview--8080")
            ),
            method: "POST",
            url: "https://coder.example.com/api/experimental/workspaces/\(workspaceID)/app-previews/address",
            body: #"{"agent_name":"main","preview_slug":"preview--8080"}"#
        )
    }
}