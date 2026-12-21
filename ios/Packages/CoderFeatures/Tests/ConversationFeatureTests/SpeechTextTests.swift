import Testing

@testable import ConversationFeature

@Suite struct SpeechTextTests {
    @Test func plainParagraphsSplitIntoTwoUtterances() {
        #expect(
            speechUtterances(fromMarkdown: "First paragraph.\n\nSecond paragraph.") == ["First paragraph.", "Second paragraph."]
        )
    }

    @Test func headingReadsWithoutHashes() {
        #expect(speechUtterances(fromMarkdown: "## Setup guide") == ["Setup guide"])
    }

    @Test func linkReadsTextNotURL() {
        #expect(speechUtterances(fromMarkdown: "See [the docs](https://example.com/docs).") == ["See the docs."])
    }

    @Test func inlineCodeReadsItsContent() {
        #expect(speechUtterances(fromMarkdown: "Run `coder login` first.") == ["Run coder login first."])
    }

    @Test func emphasisMarkersAreNotRead() {
        #expect(
            speechUtterances(fromMarkdown: "This is *important* and **bold** and ~~gone~~.") == ["This is important and bold and gone."]
        )
    }

    @Test func fencedCodeBlockLineCounts() {
        let threeLines = "```swift\nlet a = 1\nlet b = 2\nlet c = 3\n```"
        #expect(speechUtterances(fromMarkdown: threeLines) == ["Code block, 3 lines, shown on screen"])
        let oneLine = "```\nlet a = 1\n```"
        #expect(speechUtterances(fromMarkdown: oneLine) == ["Code block, 1 line, shown on screen"])
    }

    @Test func tableGivesTablePlaceholder() {
        let table = "| a | b |\n| - | - |\n| 1 | 2 |"
        #expect(speechUtterances(fromMarkdown: table) == ["Table shown on screen"])
    }

    @Test func imageGivesImagePlaceholder() {
        #expect(speechUtterances(fromMarkdown: "![Screenshot](shot.png)") == ["Image shown on screen"])
    }

    @Test func listOfTwoItemsGivesTwoUtterances() {
        let list = "- one\n- two"
        #expect(speechUtterances(fromMarkdown: list) == ["one", "two"])
    }

    @Test func thematicBreakAddsNothing() {
        #expect(speechUtterances(fromMarkdown: "Before\n\n---\n\nAfter") == ["Before", "After"])
    }
}