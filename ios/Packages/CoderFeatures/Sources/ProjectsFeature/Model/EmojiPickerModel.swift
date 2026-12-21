import Foundation
import Observation

/// The icon picker's state (`IconField/EmojiPicker.tsx`): the search, the
/// category in view and the skin tone, which is kept across launches as
/// frimousse keeps it in localStorage.
@MainActor
@Observable
public final class EmojiPickerModel {
    static let skinToneKey = "emojiPicker.skinTone"
    /// The skin-tone button's sample, as `useSkinTone("\u{270B}")`.
    static let skinToneSample = "\u{270B}\u{FE0F}"

    public let data: EmojiPickerData
    public var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    public private(set) var skinTone: EmojiPickerData.SkinTone
    public private(set) var sections: [EmojiPickerData.Section] = []
    /// The item at the top of the grid, which the grid moves to when a
    /// category is picked.
    public private(set) var topItem: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let categoryOfItem: [String: Int]
    @ObservationIgnored private let positionOfItem: [String: Int]

    public init(data: EmojiPickerData = .bundled, defaults: UserDefaults = .standard) {
        self.data = data
        self.defaults = defaults
        skinTone = defaults.string(forKey: Self.skinToneKey).flatMap(EmojiPickerData.SkinTone.init) ?? .none
        categoryOfItem = Dictionary(data.entries.map { ($0.emoji, $0.category) }, uniquingKeysWith: { first, _ in first })
        positionOfItem = Dictionary(data.entries.enumerated().map { ($1.emoji, $0) }, uniquingKeysWith: { first, _ in first })
        refresh()
    }

    private func refresh() {
        sections = data.sections(query: query, tone: skinTone)
    }

    /// The category marked in the bar: the one in view, and none while
    /// searching (`EmojiPicker.tsx:200`).
    public var currentCategory: Int? {
        guard query.isEmpty else { return nil }
        return topItem.flatMap { categoryOfItem[$0] } ?? data.categories.first?.index
    }

    /// Follows the grid's scrolling: the first of `ids` in the grid's
    /// order becomes the top item.
    public func showVisibleItems(_ ids: [String]) {
        guard let first = ids.min(by: { (positionOfItem[$0] ?? .max) < (positionOfItem[$1] ?? .max) }) else { return }
        topItem = first
    }

    /// Clears the search and moves the grid to `category` (`:178-187`).
    public func showCategory(_ category: Int) {
        query = ""
        topItem = sections.first { $0.category.index == category }?.items.first?.id
    }

    public var skinToneSample: String {
        data.entries.first { $0.emoji == Self.skinToneSample }?.emoji(for: skinTone) ?? Self.skinToneSample
    }

    /// The next tone, after dark back to none (`:119-136`).
    public func cycleSkinTone() {
        let tones = EmojiPickerData.SkinTone.allCases
        skinTone = tones[((tones.firstIndex(of: skinTone) ?? 0) + 1) % tones.count]
        defaults.set(skinTone.rawValue, forKey: Self.skinToneKey)
        refresh()
    }
}
