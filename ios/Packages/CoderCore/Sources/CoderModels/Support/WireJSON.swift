import Foundation

/// The JSON coders used for every wire payload. Shared, so never change
/// their settings.
public enum WireJSON {
    public static let decoder = JSONDecoder()

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}
