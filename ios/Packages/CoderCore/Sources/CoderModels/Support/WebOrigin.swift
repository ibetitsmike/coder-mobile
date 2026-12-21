import Foundation

/// A URL's web origin: scheme, host and effective port, as `URL.origin`
/// compares them in the browser.
public struct WebOrigin: Hashable, Sendable {
    public var scheme: String
    public var host: String
    public var port: Int?

    /// Nil for a URL without a scheme or host, which has an opaque origin.
    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return nil }
        self.scheme = scheme
        self.host = host
        let defaultPort: Int? = switch scheme {
        case "http", "ws": 80
        case "https", "wss": 443
        default: nil
        }
        port = url.port == defaultPort ? nil : url.port
    }
}
