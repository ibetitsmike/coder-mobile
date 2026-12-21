import Testing
@testable import MarkdownKit

/// streamdown's `isIncomplete`: the last block is a fenced code block whose
/// closing fence has not arrived.
struct MarkdownOpenFenceTests {
    @Test(arguments: [
        ("Intro\n\n```mermaid\nflowchart LR\n  A --> B", true),
        ("```mermaid\n", true),
        ("```mermaid", true),
        ("````mermaid\nA\n```", true),
        ("```mermaid\nA\n~~~", true),
        ("```mermaid\nA\n```js", true),
        ("```mermaid\nA\n```", false),
        ("```mermaid\nA\n```\n", false),
        ("```mermaid\nA\n`````", false),
        ("~~~mermaid\nA\n~~~", false),
        ("```mermaid\nA\n```\n\nAfter", false),
        ("Just text", false),
        ("    indented code", false),
        // A revealed prefix can be empty or blank.
        ("", false),
        (" \n", false),
    ] as [(String, Bool)])
    func detectsAnOpenLastFence(source: String, open: Bool) {
        #expect(parseMarkdownEndingInOpenFence(source).endsInOpenFence == open)
    }

    @Test func blocksMatchTheParser() {
        let source = "Intro\n\n```mermaid\nflowchart LR\n```"
        #expect(parseMarkdownEndingInOpenFence(source).blocks == parseMarkdown(source))
    }

    @Test func trimEndMatchesJavaScript() {
        #expect("a b \n\t ".trimmingTrailingWhitespace == "a b")
        #expect(" \n".trimmingTrailingWhitespace.isEmpty)
    }
}
