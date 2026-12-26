import CoderModels
import Foundation

/// The workspace list's `q` string as the web's `FilterCombobox` edits it
/// (`site/src/components/Filter/FilterCombobox/filterQuery.ts`,
/// `site/src/pages/WorkspacesPage/filter/WorkspacesFilter.tsx`): one chip per
/// key in first-seen order, the last value winning, then free text.
public struct WorkspaceFilterQuery: Equatable, Sendable {
    /// `fallbackFilter` (`WorkspacesPage.tsx`, coder/coder#33710): the
    /// viewer's own workspaces. "Include shared workspaces" widens it.
    public static let fallback = "owner:me"

    /// The chip keys of the workspace categories (`categoryChipKeys`): owner
    /// with its `user` scope toggle, status, the attributes, template and organization.
    public static let chipKeys = ["owner", "user", "status", "outdated", "dormant", "template", "organization"]

    /// The Status category's options (`categoryOptions.tsx:11-16`).
    public static let statusOptions: [WorkspaceStatus] = [.running, .stopped, .failed, .pending]

    public struct Chip: Equatable, Sendable {
        public var key: String
        public var value: String
    }

    public private(set) var chips: [Chip]
    public var freeText: String

    public init(_ query: String) {
        var chips: [Chip] = []
        for (key, value) in Self.tokens(query) where Self.chipKeys.contains(key.lowercased()) {
            Self.set(&chips, key: key.lowercased(), value: value)
        }
        self.chips = chips
        freeText = Self.extractFreeText(query)
    }

    /// `composeFilterQuery`.
    public var query: String {
        var parts = chips.map { chip in
            Self.needsQuotes(chip.value) ? "\(chip.key):\"\(chip.value)\"" : "\(chip.key):\(chip.value)"
        }
        let text = freeText.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { parts.append(text) }
        return parts.joined(separator: " ")
    }

    public func value(_ key: String) -> String? {
        chips.first { $0.key == key }?.value
    }

    public mutating func set(_ key: String, _ value: String?) {
        if let value, !value.isEmpty {
            Self.set(&chips, key: key, value: value)
        } else {
            chips.removeAll { $0.key == key }
        }
    }

    // MARK: Owner

    /// The Owner category: `owner:` or, with "Include shared workspaces",
    /// `user:` (`scopeToggle.widenedKey`). Nil means everyone.
    public var owner: String? {
        get { value("owner") ?? value("user") }
        set {
            let key = includeShared ? "user" : "owner"
            replaceOwner(key: key, value: newValue)
        }
    }

    public var includeShared: Bool {
        get { value("user") != nil }
        set {
            guard let owner else { return }
            replaceOwner(key: newValue ? "user" : "owner", value: owner)
        }
    }

    mutating func replaceOwner(key: String, value: String?) {
        guard let value, !value.isEmpty else {
            chips.removeAll { $0.key == "owner" || $0.key == "user" }
            return
        }
        if let index = chips.firstIndex(where: { $0.key == "owner" || $0.key == "user" }) {
            chips[index] = Chip(key: key, value: value)
            chips.removeAll { ($0.key == "owner" || $0.key == "user") && $0.key != key }
        } else {
            chips.append(Chip(key: key, value: value))
        }
    }

    // MARK: Status and attributes

    public var status: WorkspaceStatus? {
        get { value("status").map(WorkspaceStatus.wireValue) }
        set { set("status", newValue?.rawValue) }
    }

    /// The Attributes options are exclusive (`inlineOptionsExclusive`).
    public enum Attribute: String, Sendable, CaseIterable {
        case outdated
        case dormant
    }

    public var attribute: Attribute? {
        get { Attribute.allCases.first { value($0.rawValue) == "true" } }
        set {
            for attribute in Attribute.allCases where attribute != newValue {
                chips.removeAll { $0.key == attribute.rawValue }
            }
            if let newValue { set(newValue.rawValue, "true") }
        }
    }

    // MARK: Parsing

    /// `FILTER_TOKEN_RE`: `key:"quoted value"` or `key:bareValue`.
    private static var tokenPattern: Regex<(Substring, Substring?, Substring?, Substring?, Substring?)> {
        /([\w-]+):"([^"]+)"|([\w-]+):(\S+)/
    }

    static func tokens(_ query: String) -> [(String, String)] {
        query.matches(of: tokenPattern).compactMap { match in
            guard let key = match.output.1 ?? match.output.3, let value = match.output.2 ?? match.output.4 else { return nil }
            return (String(key), String(value))
        }
    }

    /// `extractFreeText`: everything that is not a chip token, verbatim.
    static func extractFreeText(_ query: String) -> String {
        var result = query
        for match in query.matches(of: tokenPattern).reversed() {
            let key = (match.output.1 ?? match.output.3).map { String($0).lowercased() }
            if let key, chipKeys.contains(key) {
                result.replaceSubrange(match.range, with: " ")
            }
        }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `needsQuotes`.
    static func needsQuotes(_ value: String) -> Bool {
        value.contains(" ") || value.contains(":")
    }

    private static func set(_ chips: inout [Chip], key: String, value: String) {
        if let index = chips.firstIndex(where: { $0.key == key }) {
            chips[index].value = value
        } else {
            chips.append(Chip(key: key, value: value))
        }
    }
}
