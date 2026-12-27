import CoderTestSupport
import FileScripts
import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("File answers")
struct FileAnswerTests {
    private func contract() throws -> [[String: Any]] {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/workspace-files.json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(fixture["cases"] as? [[String: Any]])
    }

    private func parts(_ item: [String: Any]) throws -> (end: FileEnd, detail: String, values: [String: String]) {
        var values: [String: String] = [:]
        var end: FileEnd?
        var detail = ""
        for line in try #require(item["answer"] as? [String]) {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            let key = fields[1]
            let value = fields.count == 3 ? String(fields[2]) : ""
            if key == "end" {
                let ending = value.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                end = FileEnd(String(ending[0]))
                let encoded = ending.count == 2 ? String(ending[1]) : ""
                detail = String(decoding: try #require(Data(base64Encoded: encoded)), as: UTF8.self)
            } else {
                values[String(key)] = value
            }
        }
        return (try #require(end), detail, values)
    }

    private func answer(_ item: [String: Any]) throws -> FileAnswer {
        let parts = try parts(item)
        return FileAnswer(end: parts.end, detail: parts.detail, values: parts.values)
    }

    private func kind(_ value: String) -> FileKind {
        switch value {
        case "folder": return .folder
        case "file": return .file
        default: return .other
        }
    }

    @Test func fixtureAnswersPreserveValuesAndBytes() throws {
        let cases = try contract()
        #expect(!cases.isEmpty)
        for item in cases where item["answer"] != nil {
            let name = item["case"] as? String ?? ""
            let result = try #require(item["result"] as? [String: Any])
            let actual = try answer(item)
            let expectedEnd = try #require(result["end"] as? String)
            #expect(actual.end.rawValue == expectedEnd, Comment(rawValue: name))
            #expect(actual.detail == (result["detail"] as? String ?? ""), Comment(rawValue: name))

            if let path = result["path"] as? String {
                #expect(actual.path == Data(path.utf8), Comment(rawValue: name))
            }
            if let text = result["text"] as? String {
                #expect(actual.data == Data(text.utf8), Comment(rawValue: name))
            }
            if let sum = result["sum"] as? String {
                #expect(actual.sum == sum, Comment(rawValue: name))
            }
            if let target = result["target"] as? [String: Any] {
                let size = try #require(target["size"] as? Int64)
                let modified = try #require(target["modified"] as? Int64)
                let expected = FileStat(size: size, modified: Date(timeIntervalSince1970: TimeInterval(modified)))
                #expect(actual.target == expected, Comment(rawValue: name))
            }

            if let expectedEntries = result["entries"] as? [[String: Any]] {
                let entries = try #require(actual.entries)
                #expect(entries.count == expectedEntries.count, Comment(rawValue: name))
                for (entry, wanted) in zip(entries, expectedEntries) {
                    let encodedName = try #require(wanted["bytes"] as? String)
                    let expectedName = try #require(Data(base64Encoded: encodedName))
                    let expectedKind = try #require(wanted["kind"] as? String)
                    let expectedLink = try #require(wanted["link"] as? Bool)
                    let size = try #require(wanted["size"] as? Int64)
                    let modified = try #require(wanted["modified"] as? Int64)
                    #expect(entry.name == expectedName, Comment(rawValue: name))
                    #expect(entry.text == wanted["name"] as? String, Comment(rawValue: name))
                    #expect(entry.kind == kind(expectedKind), Comment(rawValue: name))
                    #expect(entry.isLink == expectedLink, Comment(rawValue: name))
                    #expect(entry.size == size, Comment(rawValue: name))
                    #expect(entry.modified == Date(timeIntervalSince1970: TimeInterval(modified)), Comment(rawValue: name))
                }
            } else {
                #expect(actual.entries == nil, Comment(rawValue: name))
            }
        }
    }

    @Test func inconsistentListingsHaveNoEntries() throws {
        let cases = try contract()
        var values = try parts(cases[0]).values
        values["kinds"] = "f"
        #expect(FileAnswer(end: .ok, detail: "", values: values).entries == nil)

        values = try parts(cases[0]).values
        values["names"] = "Li9h"
        values["kinds"] = "f"
        values["stats"] = "ODFhNCAwIDE3NjczMjMwNDUK"
        #expect(FileAnswer(end: .ok, detail: "", values: values).entries == nil)
    }

    @Test func checksumMatchesPOSIX() {
        let empty = Cksum()
        #expect(empty.result() == "4294967295 0")

        var whole = Cksum()
        whole.update(Data("123456789".utf8))
        #expect(whole.result() == "930766865 9")

        var parts = Cksum()
        parts.update(Data("1234".utf8))
        parts.update(Data("56789".utf8))
        #expect(parts.result() == "930766865 9")
    }

    @Test func pathsUseByteSlices() {
        let root = Data("/".utf8)
        let a = Data("/a".utf8)
        let ab = Data("/a/b".utf8)
        let name = Data("c".utf8)
        #expect(root.parentPath() == nil)
        #expect(root.child(name) == Data("/c".utf8))
        #expect(a.parentPath() == root)
        #expect(a.child(name) == Data("/a/c".utf8))
        #expect(ab.parentPath() == a)
        #expect(ab.child(name) == Data("/a/b/c".utf8))

        let slice = Data("xx/a/b".utf8).dropFirst(2)
        #expect(slice.parentPath() == a)
        #expect(slice.child(name) == Data("/a/b/c".utf8))
    }

    @Test func browseScriptsAreBundled() throws {
        let data = try FileScripts.browse()
        #expect(!data.isEmpty)
        #expect(!String(decoding: data, as: UTF8.self).contains("op_save()"))
    }
}
