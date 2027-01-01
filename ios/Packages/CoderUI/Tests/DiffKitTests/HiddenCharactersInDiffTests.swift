import DiffKit
import Testing

@Suite struct HiddenCharactersInDiffTests {
    @Test func aFileSaysThatItHidesCharacters() throws {
        let diff = { (path: String, line: String) in "diff --git a/\(path) b/\(path)\n--- a/\(path)\n+++ b/\(path)\n@@ -1 +1 @@\n-old\n+\(line)\n" }
        let plain = try #require(parseGitDiff(diff("src/a.swift", "new")).first)
        #expect(!plain.hasHiddenCharacters)
        #expect(try #require(parseGitDiff(diff("src/a.swift", "ne\u{202E}w")).first).hasHiddenCharacters)
        let named = try #require(parseGitDiff(diff("src/a\u{200B}b.swift", "new")).first)
        #expect(named.hasHiddenCharacters)
        #expect(named.name == "src/a\u{200B}b.swift")
        #expect(named.fileName == "a\u{FFFD}b.swift")
        #expect(named.directory == "src/")
    }
}
