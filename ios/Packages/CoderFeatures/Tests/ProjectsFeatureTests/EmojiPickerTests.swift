import CoderModels
import Foundation
import Testing
@testable import ProjectsFeature

private let deployment = URL(string: "https://coder.example.com")!

@Suite("Icon picker data")
struct EmojiPickerDataTests {
    let data = EmojiPickerData.bundled

    private func entry(_ label: String) throws -> EmojiPickerData.Entry {
        try #require(data.entries.first { $0.label == label })
    }

    @Test func excludesComponentGroupAndNewerEmoji() throws {
        #expect(data.categories.map(\.index) == [0, 1, 3, 4, 5, 6, 7, 8, 9, 100])
        #expect(!data.entries.contains { $0.category == 2 })
        // Emoji 16.0 is past the web's Apple set; 15.1 is in it.
        #expect(!data.entries.contains { $0.label == "face with bags under eyes" })
        _ = try entry("head shaking horizontally")
        // The three the Apple set ships no PNG for (emojiData.ts:14-18).
        #expect(!data.entries.contains { ["\u{2640}\u{FE0F}", "\u{2642}\u{FE0F}", "\u{2695}\u{FE0F}"].contains($0.emoji) })
        #expect(data.entries.count { !$0.isIcon } == 1895)
    }

    @Test func skinTonesOnlyWhenAllFive() throws {
        #expect(data.entries.allSatisfy { $0.skins == nil || $0.skins?.count == 5 })
        #expect(data.entries.count { $0.skins != nil } == 323)
        #expect(try entry("waving hand").skins?[2] == "\u{1F44B}\u{1F3FD}")
        #expect(try entry("smiling face").skins == nil)
    }

    @Test func iconsExcludeDeprecated() throws {
        let icons = data.entries.filter(\.isIcon)
        #expect(icons.count == 147)
        #expect(icons.allSatisfy { $0.category == 100 })
        let paths = Set(icons.map(\.emoji))
        #expect(paths.contains("/icon/docker.svg"))
        #expect(!paths.contains("/icon/docker.png"))
        #expect(!paths.contains("/icon/node.svg"))
        let github = try #require(icons.first { $0.emoji == "/icon/github-copilot.svg" })
        #expect(github.label == "github-copilot")
        #expect(github.tags == ["github", "copilot"])
    }

    @Test func valueForEmojiDropsPresentationFE0F() throws {
        let item = try #require(data.sections(query: "smiling face", tone: .none).first?.items.first { $0.label == "smiling face" })
        #expect(item.emoji == "\u{263A}\u{FE0F}")
        #expect(item.value == "/emojis/263a-fe0f.png")
    }

    @Test func iconValueIsItsPath() throws {
        let item = try #require(data.sections(query: "docker", tone: .dark).first { $0.category.index == 100 }?.items.first)
        #expect(item.value == "/icon/docker.svg")
    }

    /// Pick, save, reopen: the tile drawn from the stored value is the
    /// emoji the grid showed, and it stores the same value again.
    @Test func emojiValueRoundTrips() throws {
        for (label, tone) in [("waving hand", EmojiPickerData.SkinTone.medium), ("woman technologist", .dark), ("head shaking horizontally", .none)] {
            let item = try #require(data.sections(query: label, tone: tone).flatMap(\.items).first { $0.label == label })
            let drawn = try #require(IconURL.emoji(item.value, deployment: deployment))
            #expect(drawn.filter { $0 != "\u{FE0F}" } == item.emoji.filter { $0 != "\u{FE0F}" })
            #expect(IconURL.value(forEmoji: drawn) == item.value)
        }
    }

    @Test func rowsDecodeWithAndWithoutSkins() throws {
        let data = try EmojiPickerData(json: Data(#"""
            {"generated": "x", "categories": [{"index": 1, "label": "People"}],
             "emojis": [["a", 1, "one", ["t"]], ["b", 1, "two", [], ["1", "2", "3", "4", "5"]]]}
            """#.utf8))
        #expect(data.entries.map(\.skins) == [nil, ["1", "2", "3", "4", "5"]])
        #expect(data.entries[1].emoji(for: .mediumDark) == "4")
        #expect(data.entries[0].emoji(for: .mediumDark) == "a")
    }
}

@Suite("Icon picker search")
struct EmojiSearchTests {
    let data = try! EmojiPickerData(json: Data(#"""
        {"categories": [{"index": 0, "label": "Smileys"}, {"index": 3, "label": "Animals"}, {"index": 100, "label": "Icons"}],
         "emojis": [
           ["d", 3, "dog", ["Cat", "catlike"]],
           ["c", 3, "Cat face", []],
           ["s", 0, "smile", ["cat"]],
           ["k", 3, "kitten", ["cat"]],
           ["/icon/cat.svg", 100, "cat", ["cat"]]
         ]}
        """#.utf8))

    private func result(_ query: String) -> [[String]] {
        data.sections(query: query, tone: .none).map { $0.items.map(\.id) }
    }

    @Test func labelOutranksTags() {
        // "Cat face" scores 10, "dog" 2 for two tags, "kitten" 1.
        #expect(result("CAT").contains(["c", "d", "k"]))
    }

    @Test func groupsResultsByCategory() {
        #expect(data.sections(query: "cat", tone: .none).map(\.category.label) == ["Smileys", "Animals", "Icons"])
        #expect(result("cat") == [["s"], ["c", "d", "k"], ["/icon/cat.svg"]])
    }

    @Test func emptyQueryShowsAll() {
        #expect(result("") == [["s"], ["d", "c", "k"], ["/icon/cat.svg"]])
        #expect(result("   ") == result(""))
    }

    @Test func noResultsShowsEmpty() {
        #expect(result("zebra").isEmpty)
    }
}

@MainActor
@Suite("Icon picker")
struct EmojiPickerModelTests {
    let defaults: UserDefaults

    init() {
        let suite = "EmojiPickerModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func categoryTapClearsSearch() {
        let model = EmojiPickerModel(defaults: defaults)
        #expect(model.currentCategory == 0)
        model.query = "docker"
        #expect(model.currentCategory == nil)
        model.showCategory(100)
        #expect(model.query.isEmpty)
        #expect(model.topItem == model.sections.last?.items.first?.id)
        #expect(model.currentCategory == 100)
    }

    @Test func visibleItemsMarkTheirCategory() throws {
        let model = EmojiPickerModel(defaults: defaults)
        let icons = try #require(model.sections.last?.items)
        let flag = try #require(model.sections.first { $0.category.index == 9 }?.items.last)
        // The grid reports what it shows in no particular order.
        model.showVisibleItems([icons[1].id, icons[0].id, flag.id])
        #expect(model.topItem == flag.id)
        #expect(model.currentCategory == 9)
        model.showVisibleItems([icons[2].id, icons[1].id])
        #expect(model.currentCategory == 100)
    }

    @Test func skinToneCyclesAndPersists() {
        let model = EmojiPickerModel(defaults: defaults)
        #expect(model.skinTone == .none)
        #expect(model.skinToneSample == "\u{270B}\u{FE0F}")
        model.cycleSkinTone()
        #expect(model.skinTone == .light)
        #expect(model.skinToneSample == "\u{270B}\u{1F3FB}")
        #expect(EmojiPickerModel(defaults: defaults).skinTone == .light)
        for _ in 0..<5 { model.cycleSkinTone() }
        #expect(model.skinTone == .none)
        #expect(EmojiPickerModel(defaults: defaults).skinTone == .none)
    }

    @Test func pickAppliesSkinTone() throws {
        defaults.set("medium", forKey: EmojiPickerModel.skinToneKey)
        let model = EmojiPickerModel(defaults: defaults)
        model.query = "waving hand"
        let wave = try #require(model.sections.flatMap(\.items).first { $0.label == "waving hand" })
        #expect(wave.emoji == "\u{1F44B}\u{1F3FD}")
        #expect(wave.value == "/emojis/1f44b-1f3fd.png")
        model.query = "smiling face"
        let smile = try #require(model.sections.flatMap(\.items).first { $0.label == "smiling face" })
        #expect(smile.value == "/emojis/263a-fe0f.png")
    }

    @Test func gridDropsColumnsAtLargeDynamicType() {
        // A phone sheet at the default size keeps the web's nine.
        #expect(EmojiPickerView.columns(width: 370, minimumCell: 36) == 9)
        // Accessibility sizes scale the cell, so fewer, larger cells fit.
        #expect(EmojiPickerView.columns(width: 370, minimumCell: 36 * 2.4) == 4)
        #expect(EmojiPickerView.columns(width: 370, minimumCell: 36 * 4) == 3)
    }
}
