import CoderModels
import Foundation

/// Fetches one `GET /api/v2/chats/{chat}/messages` page.
public typealias ChatMessagesFetch = @Sendable (
    _ beforeID: Int64?, _ afterID: Int64?, _ limit: Int
) async throws -> ChatMessagesResponse

/// History paging constants (`site/src/api/queries/chats.ts:1464-1468`).
enum MessagePaging {
    static let pageSize = 50
    static let maxPerRequest = 200
    /// Past the cap a page can end mid-turn; the next page continues it.
    static let maxPerPage = 1000
}

/// Fetches a page and extends it back to the prompt that starts the turn
/// holding its oldest message. Pages are newest first. The first response's
/// `has_more` is kept, because a fill's covers only this turn
/// (`site/src/api/queries/chats.ts:1470-1522`).
func fetchMessagesPage(beforeID: Int64?, fetch: ChatMessagesFetch) async throws -> ChatMessagesResponse {
    var page = try await fetch(beforeID, nil, MessagePaging.pageSize)
    guard let turnStartID = page.turnStartID else { return page }

    var messages = page.messages
    while messages.count < MessagePaging.maxPerPage {
        guard let oldestID = messages.last?.id, oldestID > turnStartID else { break }
        do {
            // after_id is exclusive, so this keeps the prompt itself.
            let older = try await fetch(
                oldestID,
                turnStartID - 1,
                min(MessagePaging.maxPerRequest, MessagePaging.maxPerPage - messages.count)
            )
            messages += older.messages
            // An empty page cannot move the cursor, whatever has_more says.
            if !older.hasMore || older.messages.isEmpty { break }
        } catch {
            // A failed fill keeps what loaded; the next page resumes from
            // its oldest message.
            break
        }
    }
    page.messages = messages
    return page
}
