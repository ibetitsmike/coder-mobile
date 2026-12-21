import Foundation

/// The new chat page's deep link parameters, read from the query string as
/// the web's `URLSearchParams.get` does (`AgentCreatePage.tsx:184-197`).
public struct NewChatLink: Equatable, Sendable {
    /// `debug_workspace_build` (`workspaceBuildDebugLink.ts`).
    public var debugWorkspaceBuildID: String?
    /// `prompt`, verbatim.
    public var prompt: String?

    public init(debugWorkspaceBuildID: String? = nil, prompt: String? = nil) {
        self.debugWorkspaceBuildID = debugWorkspaceBuildID
        self.prompt = prompt
    }

    /// `query` is the percent-encoded query string, without the `?`.
    public init(query: String?) {
        let pairs = Self.searchParams(query ?? "")
        debugWorkspaceBuildID = pairs.first { $0.name == "debug_workspace_build" }?.value
        prompt = pairs.first { $0.name == "prompt" }?.value
    }

    public enum Prefill: Equatable, Sendable {
        case debugBuild(String)
        case prompt(String)
    }

    /// The debug link wins when it names a UUID and the experiment is on;
    /// a prompt counts only with non-whitespace text.
    public func prefill(debugEnabled: Bool) -> Prefill? {
        if let id = debugWorkspaceBuildID, debugEnabled, Self.isUUID(id) { return .debugBuild(id) }
        if let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .prompt(prompt) }
        return nil
    }

    /// Whether the prefill depends on the deployment's experiments.
    public var needsExperiments: Bool {
        debugWorkspaceBuildID.map(Self.isUUID) ?? false
    }

    /// `isUUID` (`site/src/utils/uuid.ts`).
    static func isUUID(_ text: String) -> Bool {
        text.wholeMatch(of: /(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/) != nil
    }

    /// The `application/x-www-form-urlencoded` parser: `+` is a space, and
    /// a `%` not followed by two hex digits stays literal.
    static func searchParams(_ query: String) -> [(name: String, value: String)] {
        query.split(separator: "&", omittingEmptySubsequences: true).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return (decode(parts[0]), parts.count > 1 ? decode(parts[1]) : "")
        }
    }

    private static func decode(_ text: Substring) -> String {
        let bytes = Array(text.utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "+") {
                output.append(UInt8(ascii: " "))
            } else if byte == UInt8(ascii: "%"), index + 2 < bytes.count,
                      let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]) {
                output.append(high << 4 | low)
                index += 2
            } else {
                output.append(byte)
            }
            index += 1
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}
