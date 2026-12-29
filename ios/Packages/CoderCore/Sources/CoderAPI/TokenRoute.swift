import Foundation

/// Which addresses may get the session token. The deployment serves workspace
/// apps on its own origin and passes the `Authorization` header on to them,
/// so being on the deployment is not enough (DECISIONS P120).
enum TokenRoute {
    /// A route of the API. A dot segment, also an encoded one, could leave it
    /// on the way to the server.
    static func isAPI(_ url: URL) -> Bool {
        guard url.path(percentEncoded: true).hasPrefix("/api/") else { return false }
        return !url.path(percentEncoded: false).split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    /// The content of a chat file, the one image route that needs the token.
    static func isChatFile(_ url: URL) -> Bool {
        let prefix = "/api/v2/chats/files/"
        let path = url.path(percentEncoded: true)
        return path.hasPrefix(prefix) && UUID(uuidString: String(path.dropFirst(prefix.count))) != nil
    }
}
