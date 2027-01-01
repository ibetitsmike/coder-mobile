import DesignKit
import Foundation
import Testing

struct FileExportTests {
    /// Only an export folder: a file that got out of it must not take its place's other files along.
    private func remove(_ folder: URL) {
        if folder.lastPathComponent.hasPrefix("export-") { try? FileManager.default.removeItem(at: folder) }
    }

    @Test func safeNamesReplaceControlsAndKeepEnding() {
        #expect(safeFileName("") == "file")
        #expect(safeFileName(".") == "file")
        #expect(safeFileName("..") == "file")
        #expect(safeFileName("a/b\u{0}c") == "a_b_c")
        #expect(safeFileName("a/\u{308}b") == "a_b")
        let long = safeFileName(String(repeating: "a", count: 250) + ".txt")
        #expect(long.utf8.count == 200)
        #expect(long.hasSuffix(".txt"))
        #expect(safeFileName(String(repeating: "☃", count: 100)).utf8.count <= 200)
    }

    @Test(arguments: ["../../x.md", "../\u{308}x.md", "/x.md", "a/b.md"])
    func aFileStaysInItsFolder(name: String) throws {
        let url = try FileExport.file(named: name, text: "text").url
        defer { remove(url.deletingLastPathComponent()) }
        #expect(url.deletingLastPathComponent().lastPathComponent.hasPrefix("export-"))
        #expect(url.standardizedFileURL.path == url.path)
        #expect(try String(contentsOf: url, encoding: .utf8) == "text")
    }

    @Test func anArchiveStaysInItsFolder() throws {
        let url = try FileExport.zip(named: "../n", files: [("../../a/SKILL.md", "one"), ("b/SKILL.md", "two")]).url
        let root = url.deletingLastPathComponent()
        defer { remove(root) }
        #expect(root.lastPathComponent.hasPrefix("export-"))
        #expect(url.lastPathComponent == ".._n.zip")
        #expect(try String(contentsOf: root.appendingPathComponent(".._n/file/file/a/SKILL.md"), encoding: .utf8) == "one")
        #expect(try String(contentsOf: root.appendingPathComponent(".._n/b/SKILL.md"), encoding: .utf8) == "two")
    }

    @Test func namesThatBecomeTheSameKeepTheirOwnFiles() throws {
        let url = try FileExport.zip(named: "n", files: [("a\u{0}.txt", "one"), ("a_.txt", "two"), ("A_.txt", "three")]).url
        let folder = url.deletingPathExtension()
        defer { remove(url.deletingLastPathComponent()) }
        for (name, text) in ["a_.txt": "one", "2 a_.txt": "two", "3 A_.txt": "three"] {
            #expect(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) == text)
        }
    }

    @Test func anOrdinaryNameIsKept() throws {
        let url = try FileExport.file(named: "my skill.md", text: "").url
        defer { remove(url.deletingLastPathComponent()) }
        #expect(url.lastPathComponent == "my skill.md")
    }
}
