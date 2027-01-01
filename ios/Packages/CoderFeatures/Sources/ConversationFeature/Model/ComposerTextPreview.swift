import Foundation

/// The text files that the composer writes to preview a pasted text.
public enum ComposerTextPreview {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("composer-text", isDirectory: true)

    public static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}
