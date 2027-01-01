import Foundation

/// A deployment base URL as the user entered it on screen 02 (docs/10).
///
/// The user types a host. A pasted full URL is accepted and reduced to scheme,
/// host and port: path, query, fragment and trailing slash are stripped.
/// `http` is used only when the user typed `http://` explicitly.
public struct DeploymentAddress: Hashable, Sendable, Codable {
    public var isInsecure: Bool
    /// Host, plus `:port` when one was given.
    public var hostAndPort: String

    public init?(_ input: String) {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var insecure = false
        if let range = text.range(of: "://") {
            let scheme = text[..<range.lowerBound].lowercased()
            switch scheme {
            case "https": insecure = false
            case "http": insecure = true
            default: return nil
            }
            text = String(text[range.upperBound...])
        }
        if let cut = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            text = String(text[..<cut])
        }
        if let at = text.lastIndex(of: "@") {
            text = String(text[text.index(after: at)...])
        }
        guard let components = URLComponents(string: "https://\(text)") else { return nil }
        // Decoded first: `encodedHost` leaves a percent-encoded name as it was typed.
        var name = URLComponents()
        name.host = components.host
        // A name in another script shows as `xn--…`, as in Safari: it can look like a name that it is not.
        guard let host = name.encodedHost, !host.isEmpty,
              host.contains(".") || host == "localhost" || host.contains(":"),
              !host.hasPrefix("."), !host.hasSuffix("."),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "." || $0 == "-" || $0 == ":" || $0 == "[" || $0 == "]" })
        else { return nil }
        let lowerHost = host.lowercased()
        let bracketed = lowerHost.contains(":") && !lowerHost.hasPrefix("[") ? "[\(lowerHost)]" : lowerHost
        hostAndPort = components.port.map { "\(bracketed):\($0)" } ?? bracketed
        isInsecure = insecure
    }

    public var scheme: String { isInsecure ? "http" : "https" }

    public var baseURL: URL { URL(string: "\(scheme)://\(hostAndPort)")! }

    /// What the field shows after the fixed scheme prefix.
    public var displayHost: String { hostAndPort }

    /// The field text that parses back to this address: the host alone,
    /// or the full URL when the user chose `http`.
    public var fieldText: String { isInsecure ? baseURL.absoluteString : hostAndPort }
}
