import CoderModels
import Testing
@testable import DesignKit

@Suite("Model picker")
struct ModelPickerTests {
    private let options = [
        ModelSelectorOption(id: "h", provider: "anthropic", providerID: "p1", providerLabel: "Anthropic", model: "claude-haiku", displayName: "Haiku 5.5"),
        ModelSelectorOption(id: "a", provider: "anthropic", providerID: "p1", providerLabel: "Anthropic", model: "claude-opus", displayName: "Opus 5.5", contextLimit: 1_000_000),
        ModelSelectorOption(id: "s", provider: "anthropic", providerID: "p1", providerLabel: "Anthropic", model: "claude-sonnet", displayName: "Sonnet 5.5", contextLimit: 256_000),
        ModelSelectorOption(id: "o", provider: "openai", providerID: "p2", model: "gpt-6", displayName: "GPT-6"),
    ]

    @Test("Providers group in option order with their counts, rows show the name only")
    func sections() {
        let content = ModelPickerContent.make(options: options, query: "")
        #expect(content.sections.map(\.title) == ["Anthropic", "openai"])
        #expect(content.sections.map(\.count) == ["3", "1"])
        #expect(content.sections[0].rows.map(\.title) == ["Haiku 5.5", "Opus 5.5", "Sonnet 5.5"])
        #expect(content.sections.flatMap(\.rows).allSatisfy { $0.detail == nil })
        #expect(content.searchPrompt == "Search 4 models")
        #expect(content.matchSummary == nil)
    }

    @Test("Favorite rows retain catalog order, provider detail, and distinct identities across sections")
    func favorites() throws {
        let content = ModelPickerContent.make(
            options: options, recentIDs: ["o"], favoriteIDs: ["o", "gone", "a", "o"], query: ""
        )
        #expect(content.sections.map(\.title) == ["Favorites", "Recent", "Anthropic", "openai"])
        let favorites = try #require(content.sections.first)
        #expect(favorites.rows.map(\.optionID) == ["a", "o"])
        #expect(favorites.rows.map(\.detail) == ["Anthropic", "openai"])
        let rows = content.sections.flatMap(\.rows)
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(rows.filter { $0.isFavorite == true }.map(\.optionID) == ["a", "o", "o", "a", "o"])
        #expect(rows.filter { $0.isFavorite == false }.map(\.optionID) == ["h", "s"])
    }

    @Test("Favorites follow the search filter without inflating result counts")
    func searchFavorites() {
        let content = ModelPickerContent.make(options: options, favoriteIDs: ["a", "s"], query: "256k")
        #expect(content.sections.map(\.title) == ["Favorites", "Anthropic"])
        #expect(content.sections.flatMap(\.rows).map(\.optionID) == ["s", "s"])
        #expect(content.matchSummary == "1 of 4 models")
        let noMatch = ModelPickerContent.make(options: options, favoriteIDs: ["a", "s"], query: "openai")
        #expect(noMatch.sections.map(\.title) == ["openai"])
    }

    @Test("Unavailable preferences hide stars and an empty list enables stars")
    func favoriteAvailability() {
        let unsupported = ModelPickerContent.make(options: options, recentIDs: ["a"], query: "")
        #expect(unsupported.sections.flatMap(\.rows).allSatisfy { $0.isFavorite == nil })
        let enabled = ModelPickerContent.make(options: options, favoriteIDs: [], query: "")
        #expect(enabled.sections.flatMap(\.rows).allSatisfy { $0.isFavorite == false })
    }

    @Test("Recent leads with up to three listed models, newest first, each with its provider")
    func recent() {
        let content = ModelPickerContent.make(options: options, recentIDs: ["o", "gone", "a", "o", "h", "s"], query: "")
        let recent = content.sections[0]
        #expect(recent.title == "Recent")
        #expect(recent.count == nil)
        #expect(recent.rows.map(\.optionID) == ["o", "a", "h"])
        #expect(recent.rows.map(\.detail) == ["openai", "Anthropic", "Anthropic"])
        // The same model also stays under its provider, with a distinct row ID.
        #expect(content.sections[1].rows.map(\.optionID).contains("a"))
        #expect(Set(content.sections.flatMap(\.rows).map(\.id)).count == content.sections.flatMap(\.rows).count)
    }

    @Test("Recent hides while searching and when empty")
    func recentHidden() {
        #expect(ModelPickerContent.make(options: options, recentIDs: ["a"], query: "op").sections.allSatisfy { $0.title != "Recent" })
        #expect(ModelPickerContent.make(options: options, recentIDs: ["gone"], query: "").sections.map(\.title) == ["Anthropic", "openai"])
    }

    @Test("Search uses the web's search text and counts matches per provider and in total")
    func search() {
        let content = ModelPickerContent.make(options: options, query: " CLAUDE-S ")
        #expect(content.sections.map(\.title) == ["Anthropic"])
        #expect(content.sections[0].rows.map(\.optionID) == ["s"])
        #expect(content.sections[0].count == "1 of 3")
        #expect(content.matchSummary == "1 of 4 models")
        // The context limit and provider match, as in getSearchText.
        #expect(ModelPickerContent.make(options: options, query: "256k").sections.flatMap(\.rows).map(\.optionID) == ["s"])
        #expect(ModelPickerContent.make(options: options, query: "openai").sections.flatMap(\.rows).map(\.optionID) == ["o"])
        #expect(ModelPickerContent.make(options: options, query: "zzz").isEmpty)
    }

    @Test("Fixed options lead without a heading and stay out of the counts")
    func fixed() {
        let fixed = [ModelSelectorOption(id: "chat_default", provider: "defaults", providerID: "defaults", providerLabel: "Defaults", model: "chat_default", displayName: "Chat default")]
        let content = ModelPickerContent.make(options: options, fixed: fixed, recentIDs: ["a"], query: "")
        #expect(content.sections.map(\.title) == [nil, "Recent", "Anthropic", "openai"])
        #expect(content.sections.flatMap(\.rows).allSatisfy { $0.isFavorite == nil })
        #expect(content.searchPrompt == "Search 4 models")
        #expect(ModelPickerContent.make(options: options, fixed: fixed, query: "chat").sections.flatMap(\.rows).map(\.optionID) == ["chat_default"])
    }

    @Test("Three letters reach any of forty models")
    func manyModels() {
        let many = (0..<40).map { index in
            ModelSelectorOption(id: "m\(index)", provider: "p\(index % 4)", providerID: "p\(index % 4)", model: "model-\(index)", displayName: "Model \(String(UnicodeScalar(UInt8(65 + index % 26))))\(index)x")
        }
        for option in many {
            let query = String(option.displayName.suffix(3))
            #expect(ModelPickerContent.make(options: many, query: query).sections.flatMap(\.rows).contains { $0.optionID == option.id })
        }
    }

    @Test("Four or fewer efforts are segments, five or more a slider")
    func effortControl() {
        #expect(!EffortBlock.usesSlider(count: 4))
        #expect(EffortBlock.usesSlider(count: 5))
        #expect(EffortBlock.usesSlider(count: 7))
        #expect(EffortBlock.index(of: "bogus", in: ["low", "high"]) == 0)
        #expect(EffortBlock.index(of: "high", in: ["low", "high"]) == 1)
    }
}
