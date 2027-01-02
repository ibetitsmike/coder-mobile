import Foundation

public enum OverviewSection: String, CaseIterable, Codable, Sendable {
    case automations
    case repositories
    case branches = "pull_requests"
    case subagents
    case attachments

    static func resolve(_ stored: [String]) -> [Self] {
        var order: [Self] = []
        for section in stored.compactMap(Self.init(rawValue:)) + allCases where !order.contains(section) {
            order.append(section)
        }
        return order
    }

    // A live update can change the visible sections between pickup and drop.
    // Only replace visible slots so hidden sections keep their positions.
    static func moving(
        _ section: Self, to target: Self, order: [Self], shown: [Self], atPickup: [Self]
    ) -> [String]? {
        guard shown == atPickup, section != target,
              let from = shown.firstIndex(of: section), let to = shown.firstIndex(of: target) else { return nil }
        var moved = shown
        moved.remove(at: from)
        moved.insert(section, at: to)
        var result = order
        for (index, replacement) in zip(order.indices.filter({ shown.contains(order[$0]) }), moved) {
            result[index] = replacement
        }
        return result.map(\.rawValue)
    }
}

struct OverviewCollapseStore {
    let preferences: PanelPreferences
    private let key = "agents.overview-card-collapsed-sections"
    private let expandedBranches = "expanded:pull_requests"

    private struct Entry: Codable {
        let chatID: String
        let sections: Set<String>
    }

    private var entries: [Entry] {
        guard let value = preferences.read(key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: Data(value.utf8))) ?? []
    }

    func collapsed(for chatID: String) -> Set<OverviewSection> {
        let stored = entries.last { $0.chatID == chatID }?.sections ?? []
        var result = Set(stored.compactMap(OverviewSection.init(rawValue:))).subtracting([.branches])
        if !stored.contains(expandedBranches) { result.insert(.branches) }
        return result
    }

    // Re-read to include other windows' already-saved changes.
    func set(_ section: OverviewSection, collapsed: Bool, chatID: String) {
        var chats = entries
        var stored = chats.last { $0.chatID == chatID }?.sections ?? []
        chats.removeAll { $0.chatID == chatID }
        if section == .branches {
            stored.remove(section.rawValue)
            if collapsed { stored.remove(expandedBranches) } else { stored.insert(expandedBranches) }
        } else if collapsed {
            stored.insert(section.rawValue)
        } else {
            stored.remove(section.rawValue)
        }
        if !stored.isEmpty { chats.append(Entry(chatID: chatID, sections: stored)) }
        guard let data = try? JSONEncoder().encode(chats.suffix(100)) else { return }
        preferences.write(key, String(decoding: data, as: UTF8.self))
    }
}
