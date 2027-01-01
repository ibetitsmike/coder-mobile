@testable import ConversationFeature
import Foundation
import Testing

struct ComposerTextPreviewTests {
    @Test(arguments: [("../../notes", ".._.._notes.txt"), ("notes.md", "notes.md"), ("Pasted text", "Pasted text.txt")])
    func aPreviewStaysInItsFolder(name: String, fileName: String) throws {
        let id = UUID()
        let folder = ComposerTextPreview.folder.appendingPathComponent(id.uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try ComposerTextPreview.write("text", named: name, id: id)
        #expect(url.path == folder.appendingPathComponent(fileName).path)
        #expect(try String(contentsOf: url, encoding: .utf8) == "text")
    }
}
