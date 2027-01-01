import Foundation

extension URL {
    /// Whether an address the app did not write itself may open: only http and
    /// https with a host. Every address from a deployment, a template, a
    /// repository or an agent goes through this.
    public var isWebLink: Bool {
        guard let scheme = scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return host()?.isEmpty == false
    }

    /// The address in `string`, nil when it may not open.
    public static func webLink(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), url.isWebLink else { return nil }
        return url
    }
}
