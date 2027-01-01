import DesignKit
import Foundation

/// The text files that the composer writes to preview a pasted text.
public enum ComposerTextPreview {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("composer-text", isDirectory: true)

    static func write(_ text: String, named name: String, id: UUID) throws -> URL {
        let folder = folder.appendingPathComponent(id.uuidString, isDirectory: true)
        let fileName = (name as NSString).pathExtension.isEmpty ? name + ".txt" : name
        let url = folder.appendingPathComponent(safeFileName(fileName))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return url
    }

    public static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}
