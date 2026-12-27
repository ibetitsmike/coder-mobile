import CoderAPI
import CoderModels
import DiffKit

/// Reads files of a chat's workspace for the Working diff (DECISIONS P71).
public struct LocalFileReader: Sendable {
    public var isAvailable: @Sendable (_ workspaceID: String) async throws -> Bool
    public var read: @Sendable (_ repoRoot: String, _ path: String) async throws -> WorkspaceText

    public init(
        isAvailable: @escaping @Sendable (_ workspaceID: String) async throws -> Bool,
        read: @escaping @Sendable (_ repoRoot: String, _ path: String) async throws -> WorkspaceText
    ) {
        self.isAvailable = isAvailable
        self.read = read
    }

    public static func live(chatID: String, client: APIClient) -> LocalFileReader {
        LocalFileReader(
            isAvailable: { workspaceID in
                let response = try await client.send(API.checkAuthorization(.canReadFiles(workspaceID: workspaceID)))
                guard response[AuthorizationRequest.canReadFilesKey] == true else { return false }
                do {
                    _ = try await client.send(API.probeChatDiffLocalFile(chatID: chatID))
                    return true
                } catch let error as APIError where error.status == 400 {
                    return true
                } catch let error as APIError where error.status == 404 {
                    return false
                }
            },
            read: { repoRoot, path in
                let file = try await client.send(API.getChatDiffLocalFile(chatID: chatID, repoRoot: repoRoot, path: path))
                return WorkspaceText(file.contents)
            }
        )
    }
}
