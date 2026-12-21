import CoderModels
import Foundation

/// Loads `shared/fixtures/<endpoint-id>/<case>.json` from the repository root for
/// every test target.
///
/// Paths resolve from this source file so the same tests run under
/// `swift test` on macOS and in the iOS simulator, which shares the host
/// file system.
public enum Fixture {
    public static let sharedRoot: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // CoderTestSupport
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // CoderCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("shared")

    public static let root = sharedRoot.appendingPathComponent("fixtures")

    public static func data(_ endpoint: String, _ name: String = "captured-local") throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(endpoint).appendingPathComponent("\(name).json"))
    }

    public static func decode<T: Decodable>(_ type: T.Type, _ endpoint: String, _ name: String = "captured-local") throws -> T {
        try WireJSON.decoder.decode(T.self, from: data(endpoint, name))
    }

    /// Captured HTTP responses are stored as `{"status": 200, "body": ...}`.
    public struct CapturedResponse<T: Decodable>: Decodable {
        public let status: Int
        public let body: T
    }

    public static func decodeBody<T: Decodable>(_ type: T.Type, _ endpoint: String, _ name: String = "captured-local") throws -> T {
        try decode(CapturedResponse<T>.self, endpoint, name).body
    }
}
