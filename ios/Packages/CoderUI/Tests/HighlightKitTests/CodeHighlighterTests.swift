import CoderTestSupport
import Foundation
@testable import HighlightKit
import Testing
#if canImport(UIKit)
import UIKit
#endif

/// Serialized: the notification test drops the shared context.
@Suite(.serialized) struct CodeHighlighterTests {
    private static let corpus = Fixture.sharedRoot.appending(path: "goldens/Corpus")
    private static let goldens = Fixture.sharedRoot.appending(path: "goldens/Goldens")
    private static let languages = try! FileManager.default.contentsOfDirectory(atPath: corpus.path())
        .filter { $0.hasSuffix(".txt") }.map { String($0.dropLast(4)) }.sorted()

    private static func sample(_ language: String) throws -> String {
        let text = try String(contentsOf: corpus.appending(path: "\(language).txt"), encoding: .utf8)
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    private struct Golden: Decodable {
        var fg: String
        var lines: [[Token]]

        struct Token: Decodable {
            var token: HighlightedCode.Token

            init(from decoder: any Decoder) throws {
                var container = try decoder.unkeyedContainer()
                let text = try container.decode(String.self)
                let color = try container.decodeNil() ? nil : try container.decode(String.self)
                let style = try container.decode(Int.self)
                token = .init(text: text, color: color.flatMap(CodeColor.init(hex:)), fontStyle: CodeFontStyle(rawValue: style))
            }
        }
    }

    private static func golden(_ language: String) throws -> [String: Golden] {
        try JSONDecoder().decode([String: Golden].self, from: Data(contentsOf: goldens.appending(path: "\(language).json")))
    }

    /// JavaScriptCore with shiki's JavaScript engine against node shiki with
    /// Oniguruma (`tools/shiki/goldens.mjs`).
    @Test func corpusMatchesNodeShikiWithOniguruma() async throws {
        #expect(Self.languages.count == 24)
        let highlighter = CodeHighlighter.shared
        var mismatches: [String] = []
        for language in Self.languages {
            let golden = try Self.golden(language)
            for theme in CodeTheme.allCases {
                let expected = try #require(golden[theme.rawValue]).lines.map { $0.map(\.token) }
                let result = await highlighter.highlight(try Self.sample(language), language: language, theme: theme)
                if result?.lines != expected { mismatches.append("\(language) \(theme.rawValue)") }
            }
        }
        #expect(mismatches == [])
    }

    @Test func themeForegroundsAreShikis() throws {
        let golden = try Self.golden("go")
        for theme in CodeTheme.allCases {
            #expect(CodeColor(hex: try #require(golden[theme.rawValue]).fg) == theme.foreground)
        }
    }

    @Test func themesColorTheSameCodeDifferently() async throws {
        let code = try Self.sample("go")
        let light = try #require(await CodeHighlighter.shared.highlight(code, language: "go", theme: .light))
        let dark = try #require(await CodeHighlighter.shared.highlight(code, language: "go", theme: .dark))
        #expect(light.lines.map { $0.map(\.text) } == dark.lines.map { $0.map(\.text) })
        #expect(light != dark)
    }

    @Test(arguments: [("sh", "shellscript"), ("zsh", "shellscript"), ("bash", "shellscript"), ("yml", "yaml"), ("ts", "typescript"), ("py", "python"), ("js", "javascript")])
    func aliasesHighlightAsTheirLanguage(alias: String, language: String) async throws {
        let code = try Self.sample(language)
        let viaAlias = await CodeHighlighter.shared.highlight(code, language: alias, theme: .dark)
        #expect(viaAlias != nil)
        #expect(viaAlias == (await CodeHighlighter.shared.highlight(code, language: language, theme: .dark)))
    }

    /// @pierre/diffs looks a language up by its exact name, so these stay
    /// plain there too. The excluded grammars (GPL or no license) and
    /// ahk2, which shiki's JavaScript engine cannot run, are not shipped.
    @Test(arguments: ["Python", "TS", "Go", "notalang", "", "text", "plaintext", "ansi", "ahk2", "ada", "glsl", "tcl", "dax", "dream-maker", "nginx", "org", "racket", "gnuplot"])
    func unknownAndExcludedLanguagesStayPlain(language: String) async {
        #expect(await CodeHighlighter.shared.highlight("x = 1", language: language, theme: .dark) == nil)
    }

    /// A block that changed while its run waited for the queue is not
    /// tokenized.
    @Test func cancelledCallerGetsNothing() async {
        let task = Task { () -> HighlightedCode? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await CodeHighlighter.shared.highlight("let a = 1", language: "swift", theme: .dark)
        }
        #expect(await task.value == nil)
    }

    @Test func codeOverTheLimitStaysPlain() async {
        let highlighter = CodeHighlighter(resources: CodeHighlighter.bundledResources)
        let line = "let a = 1\n"
        let long = String(repeating: line, count: CodeHighlighter.limit / line.count + 1)
        #expect(await highlighter.highlight(long, language: "swift", theme: .dark) == nil)
        #expect(await !highlighter.hasContext)
        #expect(await highlighter.highlight(String(long.prefix(CodeHighlighter.limit)), language: "swift", theme: .dark) != nil)
    }

    @Test func aLongLineStaysPlainAndWhole() async throws {
        let limit = String("let a = [".appending(String(repeating: "1, ", count: 700)).prefix(2000))
        let code = [limit, limit + "1", "let b = 2"].joined(separator: "\n")
        let lines = try #require(await CodeHighlighter.shared.highlight(code, language: "swift", theme: .light)).lines
        #expect(lines.map { $0.map(\.text).joined() }.joined(separator: "\n") == code)
        #expect(lines[0].count > 1)
        #expect(lines[1].count == 1 && lines[1][0].color == nil)
        #expect(lines[2].count > 1)
    }

    @Test func emptyCodeStaysPlain() async {
        #expect(await CodeHighlighter.shared.highlight("", language: "go", theme: .dark) == nil)
    }

    @Test(arguments: [
        ("main.go", "go"),
        ("a.swift", "swift"),
        ("Dockerfile", "dockerfile"),
        ("a.component.ts", "angular-ts"),
        ("home.test.ts", "typescript"),
        ("src/main.go", "go"),
        ("notes.unknownending", nil),
        ("README", nil),
        (".gitignore", nil),
    ] as [(String, String?)])
    func fileNamesChooseLanguages(name: String, language: String?) async {
        let actual = await CodeHighlighter.shared.fileLanguage(name)
        #expect(actual == language)
    }

    @Test func fileNameHighlightingMatchesLanguage() async {
        let expected = await CodeHighlighter.shared.highlight("package main", language: "go", theme: .dark)
        let actual = await CodeHighlighter.shared.highlight("package main", fileName: "main.go", theme: .dark)
        #expect(actual != nil)
        #expect(actual == expected)
    }

    @Test func droppedContextIsRebuiltOnNextUse() async throws {
        let fresh = CodeHighlighter(resources: CodeHighlighter.bundledResources)
        let code = try Self.sample("rust")
        let first = await fresh.highlight(code, language: "rust", theme: .dark)
        #expect(first != nil)
        #expect(await fresh.hasContext)
        await fresh.dropContext()
        #expect(await !fresh.hasContext)
        #expect(await fresh.highlight(code, language: "rust", theme: .dark) == first)
        #expect(await fresh.hasContext)
    }

    @Test func grammarThatThrowsStaysPlain() async throws {
        let copy = FileManager.default.temporaryDirectory.appending(path: "shiki-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: CodeHighlighter.bundledResources, to: copy)
        let broken = #"{"name":"json","scopeName":"source.json","patterns":[{"match":"(?<"}],"repository":{}}"#
        try broken.write(to: copy.appending(path: "grammars/json.json"), atomically: true, encoding: .utf8)
        let highlighter = CodeHighlighter(resources: copy)
        #expect(await highlighter.highlight(#"{"a": 1}"#, language: "json", theme: .dark) == nil)
        #expect(await highlighter.highlight(#"{"a": 1}"#, language: "json", theme: .dark) == nil)
        #expect(await highlighter.highlight("fn main() {}", language: "rust", theme: .dark) != nil)
    }

    /// The tokenizing runs on the highlighter's queue, so the main actor keeps
    /// running while a large block is highlighted.
    @MainActor @Test func largeBlockDoesNotBlockTheMainActor() async throws {
        let sample = try Self.sample("typescript")
        let code = Array(repeating: sample, count: CodeHighlighter.limit / (sample.utf16.count + 1)).joined(separator: "\n")
        let highlighter = CodeHighlighter(resources: CodeHighlighter.bundledResources)
        let work = Task.detached { await highlighter.highlight(code, language: "typescript", theme: .dark) }
        let progress = Ticker()
        Task { _ = await work.value; progress.finished = true }
        let clock = ContinuousClock()
        var last = clock.now
        var longestGap = Duration.zero
        while !progress.finished {
            try await Task.sleep(for: .milliseconds(5))
            longestGap = max(longestGap, clock.now - last)
            last = clock.now
            progress.ticks += 1
        }
        let highlighted = await work.value
        #expect(highlighted?.lines.count == code.split(separator: "\n", omittingEmptySubsequences: false).count)
        #expect(progress.ticks > 3)
        #expect(longestGap < .milliseconds(100))
    }

    @MainActor private final class Ticker {
        var finished = false
        var ticks = 0
    }

    #if canImport(UIKit)
    @MainActor @Test(arguments: [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification])
    func notificationDropsTheSharedContext(name: Notification.Name) async throws {
        _ = await CodeHighlighter.shared.highlight("let a = 1", language: "swift", theme: .dark)
        #expect(await CodeHighlighter.shared.hasContext)
        NotificationCenter.default.post(name: name, object: nil)
        for _ in 0..<100 {
            guard await CodeHighlighter.shared.hasContext else { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await !CodeHighlighter.shared.hasContext)
        #expect(await CodeHighlighter.shared.highlight("let a = 1", language: "swift", theme: .dark) != nil)
    }
    #endif
}
