import CoderModels
import Foundation

/// The icon picker's emoji and icons (`IconField/emojiData.ts`), read from
/// `EmojiPickerData.json`, which `tools/emoji/build_emoji_data.py` writes.
public struct EmojiPickerData: Sendable {
    public struct Category: Sendable, Hashable, Decodable {
        /// The Emojibase group, or 100 for Coder's icons.
        public let index: Int
        public let label: String
    }

    public struct Entry: Sendable, Hashable, Decodable {
        /// The emoji, or an icon's `/icon/<file>` path.
        public let emoji: String
        public let category: Int
        public let label: String
        public let tags: [String]
        /// Light to dark; only when all five ship.
        public let skins: [String]?

        public var isIcon: Bool { emoji.hasPrefix("/") }

        /// The emoji shown for `tone`, as frimousse's list picks it.
        public func emoji(for tone: SkinTone) -> String {
            guard let skins, let index = SkinTone.tones.firstIndex(of: tone) else { return emoji }
            return skins[index]
        }

        public init(from decoder: any Decoder) throws {
            var row = try decoder.unkeyedContainer()
            emoji = try row.decode(String.self)
            category = try row.decode(Int.self)
            label = try row.decode(String.self)
            tags = try row.decode([String].self)
            skins = row.isAtEnd ? nil : try row.decode([String].self)
        }
    }

    public enum SkinTone: String, Sendable, CaseIterable {
        case none, light, mediumLight = "medium-light", medium, mediumDark = "medium-dark", dark

        static let tones: [SkinTone] = [.light, .mediumLight, .medium, .mediumDark, .dark]
    }

    /// One category's results, in the data's order.
    public struct Section: Sendable, Hashable, Identifiable {
        public let category: Category
        public let items: [Item]
        public var id: Int { category.index }
    }

    public struct Item: Sendable, Hashable, Identifiable {
        /// The entry's own emoji or path, whatever the skin tone.
        public let id: String
        /// What the cell draws: the emoji in the chosen tone, or the path.
        public let emoji: String
        public let label: String
        public var isIcon: Bool { emoji.hasPrefix("/") }

        /// The `icon` value a pick stores (`emojiToValue`).
        public var value: String { isIcon ? emoji : IconURL.value(forEmoji: emoji) }
    }

    public let categories: [Category]
    public let entries: [Entry]

    private struct File: Decodable {
        let categories: [Category]
        let emojis: [Entry]
    }

    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        categories = file.categories
        entries = file.emojis
    }

    public static let bundled: EmojiPickerData = {
        guard let url = Bundle.module.url(forResource: "EmojiPickerData", withExtension: "json"),
              let data = try? Data(contentsOf: url), let decoded = try? EmojiPickerData(json: data)
        else { preconditionFailure("EmojiPickerData.json is missing from the bundle") }
        return decoded
    }()

    /// frimousse's search and grouping (`@coder/frimousse` 0.4.1): a label
    /// containing the query scores 10 and each tag containing it 1, the
    /// results sort by score, and they group by category in category order.
    public func sections(query: String, tone: SkinTone) -> [Section] {
        var matches = entries
        let needle = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty {
            let scored = entries.compactMap { entry -> (Entry, Int)? in
                var score = entry.label.lowercased().contains(needle) ? 10 : 0
                score += entry.tags.count { $0.lowercased().contains(needle) }
                return score > 0 ? (entry, score) : nil
            }
            // A stable sort, as Array.prototype.sort is.
            matches = scored.enumerated()
                .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
                .map(\.element.0)
        }
        let grouped = Dictionary(grouping: matches, by: \.category)
        return categories.compactMap { category in
            guard let group = grouped[category.index], !group.isEmpty else { return nil }
            return Section(category: category, items: group.map {
                Item(id: $0.emoji, emoji: $0.emoji(for: tone), label: $0.label)
            })
        }
    }
}
