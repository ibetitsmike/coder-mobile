import Foundation

/// `SearchFilter` (`ChatSearchInput.tsx:4-7`).
public struct ChatSearchFilter: Hashable, Sendable {
    public var key: String
    public var value: String?

    public init(key: String, value: String?) {
        self.key = key
        self.value = value
    }
}

/// Port of `searchQuery.ts` from the pinned web source. All behavior,
/// including string constants and lowercase comparisons, mirrors the web.
public enum ChatSearchQuery {
    /// `CHAT_SEARCH_FILTER_KEYS` (`searchQuery.ts:7-13`).
    public static let filterKeys: [String] = [
        "has_unread",
        "archived",
        "status",
        "pr_status",
        "diff_url",
    ]

    /// `CHAT_STATUS_GROUP_ORDER` (`#/api/queries/chats`).
    private static let chatStatusGroupOrder: Set<String> = [
        "requires_action", "error", "running", "interrupting", "waiting", "paused",
    ]

    /// `CHAT_LIST_PR_STATUS_ORDER` (`#/api/queries/chats`).
    private static let chatListPRStatusOrder: Set<String> = [
        "draft", "open", "merged", "closed", "none",
    ]

    /// The JS `\s` character class (`searchQuery.ts:47,160`).
    private static let jsWhitespace: CharacterSet = {
        var scalars: [Unicode.Scalar] = ["\t", "\n", "\u{0B}", "\u{0C}", "\r", " "]
        for codePoint in 0x2000...0x200A { scalars.append(Unicode.Scalar(codePoint)!) }
        scalars.append(contentsOf: [
            Unicode.Scalar(0x00A0)!, Unicode.Scalar(0x1680)!,
            Unicode.Scalar(0x2028)!, Unicode.Scalar(0x2029)!,
            Unicode.Scalar(0x202F)!, Unicode.Scalar(0x205F)!,
            Unicode.Scalar(0x3000)!, Unicode.Scalar(0xFEFF)!,
        ])
        return CharacterSet(scalars)
    }()

    /// `sanitizeChatSearchValue` (`searchQuery.ts:26-28`).
    private static func sanitize(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "")
    }

    /// JS `String.prototype.trim` over the `\s` class (`searchQuery.ts:38,133,192`).
    private static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: jsWhitespace)
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (65...90).contains(ascii) || (97...122).contains(ascii)
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (48...57).contains(ascii)
    }

    /// The `/^[a-z][a-z\d+\-.]*:\/\//i` test in `addDefaultURLScheme`
    /// (`searchQuery.ts:30-32`).
    private static func hasURLSchemePrefix(_ value: String) -> Bool {
        guard let first = value.first, isASCIILetter(first) else { return false }
        var index = value.index(after: value.startIndex)
        while index < value.endIndex, value[index] != ":" {
            let character = value[index]
            guard isASCIILetter(character) || isASCIIDigit(character)
                || character == "+" || character == "-" || character == "."
            else { return false }
            index = value.index(after: index)
        }
        guard index < value.endIndex else { return false }
        let slash1 = value.index(after: index)
        guard slash1 < value.endIndex, value[slash1] == "/" else { return false }
        let slash2 = value.index(after: slash1)
        return slash2 < value.endIndex && value[slash2] == "/"
    }

    /// `addDefaultURLScheme` (`searchQuery.ts:30-32`).
    private static func addDefaultURLScheme(_ value: String) -> String {
        hasURLSchemePrefix(value) ? value : "https://\(value)"
    }

    /// `normalizeChatSearchFilterValue` (`searchQuery.ts:34-52`).
    public static func normalizeFilterValue(key: String, value: String) -> String {
        let sanitized = trim(sanitize(value))
        if sanitized.isEmpty {
            return ""
        }
        if key == "diff_url" {
            return addDefaultURLScheme(sanitized)
        }
        if isCommaSeparated(key: key) {
            return sanitized
                .components(separatedBy: jsWhitespace.union(CharacterSet(charactersIn: ",")))
                .filter { !$0.isEmpty }
                .joined(separator: ",")
        }
        return sanitized
    }

    /// `isCommaSeparatedChatSearchFilter` (`searchQuery.ts:59-61`).
    public static func isCommaSeparated(key: String) -> Bool {
        key == "pr_status" || key == "status"
    }

    /// `isValidDiffURL` (`searchQuery.ts:65-75`). The web uses WHATWG
    /// `new URL`; Foundation `URL(string:)` agrees on every case in
    /// `searchQuery.test.ts`, so no known-issue workaround is needed.
    private static func isValidDiffURL(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else {
            return false
        }
        return (scheme == "http" || scheme == "https") && !(url.host ?? "").isEmpty
    }

    /// `CHAT_SEARCH_FILTER_VALIDATORS` (`searchQuery.ts:77-105`).
    public static func isValidFilterValue(key: String, value: String) -> Bool {
        guard filterKeys.contains(key) else { return false }
        let normalized = normalizeFilterValue(key: key, value: value)
        if normalized.isEmpty {
            return false
        }
        switch key {
        case "has_unread", "archived":
            return ["true", "false"].contains(normalized.lowercased())
        case "pr_status":
            return normalized
                .split(separator: ",", omittingEmptySubsequences: false)
                .allSatisfy { chatListPRStatusOrder.contains(String($0).lowercased()) }
        case "status":
            return normalized
                .split(separator: ",", omittingEmptySubsequences: false)
                .allSatisfy { chatStatusGroupOrder.contains(String($0).lowercased()) }
        case "diff_url":
            return isValidDiffURL(normalized)
        default:
            return false
        }
    }

    /// `formatChatSearchFilterToken` (`searchQuery.ts:107-114`).
    private static func formatFilterToken(key: String, value: String) -> String {
        let formatted = normalizeFilterValue(key: key, value: value)
        if formatted.contains(":") || formatted.contains(" ") {
            return "\(key):\"\(formatted)\""
        }
        return "\(key):\(formatted)"
    }

    /// `buildChatSearchQuery` (`searchQuery.ts:118-143`).
    public static func build(filters: [ChatSearchFilter], freeText: String) -> String? {
        var parts: [String] = []

        for filter in filters {
            if let value = filter.value, isValidFilterValue(key: filter.key, value: value) {
                parts.append(formatFilterToken(key: filter.key, value: value))
            }
        }

        let text = trim(sanitize(freeText))
        if !trim(freeText).isEmpty {
            parts.append("search:\"\(text.isEmpty ? " " : text)\"")
        }

        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private struct Token {
        let value: String
        let quotesBalanced: Bool
    }

    /// `splitSearchInput` (`searchQuery.ts:150-176`).
    private static func splitSearchInput(_ input: String) -> [Token] {
        var tokens: [Token] = []
        var token = ""
        var quoted = false

        for character in input {
            if character == "\"" {
                quoted.toggle()
            }

            if character.unicodeScalars.allSatisfy({ jsWhitespace.contains($0) }) && !quoted {
                if !token.isEmpty {
                    tokens.append(Token(value: token, quotesBalanced: true))
                    token = ""
                }
                continue
            }

            token.append(character)
        }

        if !token.isEmpty {
            tokens.append(Token(value: token, quotesBalanced: !quoted))
        }

        return tokens
    }

    /// Removes one leading and one trailing quote, the JS
    /// `.replace(/^"|"$/g, "")` in `extractTypedFilters`
    /// (`searchQuery.ts:222-225`).
    private static func stripEdgeQuotes(_ value: String) -> String {
        var result = value
        if result.hasPrefix("\"") {
            result.removeFirst()
        }
        if result.hasSuffix("\"") {
            result.removeLast()
        }
        return result
    }

    /// `extractTypedFilters` (`searchQuery.ts:184-265`).
    public static func extractTypedFilters(
        text: String,
        activeFilters: [ChatSearchFilter]
    ) -> (filters: [ChatSearchFilter], remainingText: String, consumed: Bool) {
        let tokens = splitSearchInput(trim(text))

        // JS Map keyed by lowercase active filter key; a null value stays null
        // (`searchQuery.ts:193-200`).
        var activeValues: [String: String?] = [:]
        for filter in activeFilters {
            activeValues[filter.key.lowercased()] = filter.value.map {
                normalizeFilterValue(key: filter.key, value: $0)
            }
        }

        // Emulates the JS Map insertion ordering in `filtersByKey`
        // (`searchQuery.ts:201`): re-setting an existing key keeps its
        // original position, delete then later set appends at the end.
        var keyOrder: [String] = []
        var filtersByKey: [String: ChatSearchFilter] = [:]
        var remainingTokens: [String] = []
        var consumed = false

        var tokenIndex = 0
        while tokenIndex < tokens.count {
            let token = tokens[tokenIndex]
            if !token.quotesBalanced {
                remainingTokens.append(token.value)
                tokenIndex += 1
                continue
            }

            guard let colonIndex = token.value.firstIndex(of: ":") else {
                remainingTokens.append(token.value)
                tokenIndex += 1
                continue
            }
            let colonOffset = token.value.distance(
                from: token.value.startIndex, to: colonIndex
            )
            if colonOffset <= 0 || colonOffset == token.value.count - 1 {
                remainingTokens.append(token.value)
                tokenIndex += 1
                continue
            }

            let key = String(token.value[..<colonIndex]).lowercased()
            var value = trim(stripEdgeQuotes(String(token.value[token.value.index(after: colonIndex)...])))
            var candidateTokens = [token.value]
            var nextTokenIndex = tokenIndex + 1
            if isCommaSeparated(key: key), value.hasSuffix(",") {
                while value.hasSuffix(","), nextTokenIndex < tokens.count {
                    value += " \(tokens[nextTokenIndex].value)"
                    candidateTokens.append(tokens[nextTokenIndex].value)
                    nextTokenIndex += 1
                }
            }

            if !filterKeys.contains(key) || value.hasSuffix(",")
                || !isValidFilterValue(key: key, value: value)
            {
                remainingTokens.append(contentsOf: candidateTokens)
                tokenIndex = nextTokenIndex
                continue
            }

            consumed = true
            let normalizedValue = normalizeFilterValue(key: key, value: value)
            // A null active value never equals a normalized string, matching
            // the JS `activeValues.get(key) === normalizedValue` check.
            let matchesActive = activeValues[key].flatMap { $0 } == normalizedValue
            if matchesActive {
                if filtersByKey.removeValue(forKey: key) != nil {
                    keyOrder.removeAll { $0 == key }
                }
            } else {
                if filtersByKey[key] == nil {
                    keyOrder.append(key)
                }
                filtersByKey[key] = ChatSearchFilter(
                    key: key,
                    value: isCommaSeparated(key: key) ? normalizedValue : value
                )
            }
            tokenIndex = nextTokenIndex
        }

        return (
            filters: keyOrder.compactMap { filtersByKey[$0] },
            remainingText: remainingTokens.joined(separator: " "),
            consumed: consumed
        )
    }
}