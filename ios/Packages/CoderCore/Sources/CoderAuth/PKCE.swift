import CryptoKit
import Foundation

/// RFC 7636 proof key. The server accepts S256 only and requires 43 to 128
/// unreserved characters (docs/03 section 2.3, `pkce.go:9-59`).
public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// 32 random bytes as unpadded base64url: 43 characters.
    public static func generate() -> PKCE {
        PKCE(verifier: randomToken(byteCount: 32))
    }

    public static func randomToken(byteCount: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
