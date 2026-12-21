import AgentsFeature
import Testing

@Suite("Chat search query (searchQuery.ts port)")
struct ChatSearchQueryTests {
    private func filter(_ key: String, _ value: String?) -> ChatSearchFilter {
        ChatSearchFilter(key: key, value: value)
    }

    private func extracted(
        _ filters: [ChatSearchFilter],
        _ remainingText: String,
        _ consumed: Bool
    ) -> (filters: [ChatSearchFilter], remainingText: String, consumed: Bool) {
        (filters: filters, remainingText: remainingText, consumed: consumed)
    }

    // MARK: buildChatSearchQuery

    @Test("Returns no query for empty input")
    func buildEmpty() {
        #expect(ChatSearchQuery.build(filters: [], freeText: "") == nil)
        #expect(ChatSearchQuery.build(filters: [], freeText: "   ") == nil)
    }

    @Test("Wraps free text in one FTS token")
    func buildFreeText() {
        #expect(ChatSearchQuery.build(filters: [], freeText: "Fix") == "search:\"Fix\"")
        #expect(ChatSearchQuery.build(filters: [], freeText: "fix auth middleware") == "search:\"fix auth middleware\"")
        #expect(ChatSearchQuery.build(filters: [], freeText: "fix:lint") == "search:\"fix:lint\"")
        #expect(ChatSearchQuery.build(filters: [], freeText: "http://example.com") == "search:\"http://example.com\"")
    }

    @Test("Combines structured filters with free text")
    func buildCombined() {
        #expect(
            ChatSearchQuery.build(filters: [filter("has_unread", "true")], freeText: "fix auth")
                == "has_unread:true search:\"fix auth\""
        )
    }

    @Test("Normalizes structured filter values")
    func buildNormalizedValues() {
        #expect(
            ChatSearchQuery.build(filters: [filter("pr_status", "open merged")], freeText: "")
                == "pr_status:open,merged"
        )
        for value in [
            "open, merged",
            "open merged",
            "open,merged",
            "  open  ,  merged  ",
            ",,open,,,   merged,,",
        ] {
            #expect(
                ChatSearchQuery.build(filters: [filter("pr_status", value)], freeText: "")
                    == "pr_status:open,merged"
            )
        }
        #expect(ChatSearchQuery.build(filters: [filter("pr_status", ",,  ,")], freeText: "") == nil)
        #expect(
            ChatSearchQuery.build(filters: [filter("status", "error running")], freeText: "")
                == "status:error,running"
        )
        #expect(
            ChatSearchQuery.build(filters: [filter("diff_url", "github.com/coder/coder/pull/26016")], freeText: "")
                == "diff_url:\"https://github.com/coder/coder/pull/26016\""
        )
    }

    @Test("Emits no-lexeme text without marking it searchable")
    func buildNoLexemes() {
        for input in ["???", "___", ":-)", "!!!"] {
            #expect(ChatSearchQuery.build(filters: [], freeText: input) == "search:\"\(input)\"")
        }
        #expect(ChatSearchQuery.build(filters: [], freeText: "\"") == "search:\" \"")
        for input in ["or", "OR", "Or", "AND", "NOT"] {
            #expect(ChatSearchQuery.build(filters: [], freeText: input) == "search:\"\(input)\"")
        }
        #expect(
            ChatSearchQuery.build(filters: [filter("has_unread", "true")], freeText: "???")
                == "has_unread:true search:\"???\""
        )
    }

    @Test("Emits Unicode letters as searchable text")
    func buildUnicode() {
        #expect(ChatSearchQuery.build(filters: [], freeText: "日本語") == "search:\"日本語\"")
    }

    @Test("Does not emit invalid structured filters")
    func buildInvalidFilters() {
        for invalid in [
            filter("pr_status", "banana"),
            filter("status", "working"),
            filter("has_unread", "maybe"),
            filter("archived", "no"),
            filter("diff_url", "ftp://example.com/x"),
        ] {
            #expect(ChatSearchQuery.build(filters: [invalid], freeText: "") == nil)
        }
    }

    @Test("Skips filters whose sanitized value is empty")
    func buildEmptySanitizedValues() {
        for key in ["pr_status", "status", "diff_url"] {
            for value in ["\"", "\"\""] {
                #expect(ChatSearchQuery.build(filters: [filter(key, value)], freeText: "") == nil)
            }
        }
    }

    @Test("Strips embedded quotes and trims before wrapping")
    func buildStripQuotes() {
        #expect(
            ChatSearchQuery.build(filters: [], freeText: "  Fix \"auth\" middleware  ")
                == "search:\"Fix auth middleware\""
        )
    }

    @Test("Preserves OR and negation while flattening quoted phrases")
    func buildPreservesOperators() {
        #expect(
            ChatSearchQuery.build(filters: [], freeText: "\"fix race\" OR deadlock -timeout")
                == "search:\"fix race OR deadlock -timeout\""
        )
    }

    @Test("Never parses free text as structured filters")
    func buildFreeTextNotParsed() {
        for text in ["title:auth", "search:fix", "pr:12", "foo:bar"] {
            #expect(ChatSearchQuery.build(filters: [], freeText: text) == "search:\"\(text)\"")
        }
    }

    // MARK: extractTypedFilters

    @Test("Extracts leading, middle, and trailing filters")
    func extractPositions() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "has_unread:true fix", activeFilters: []) == extracted([filter("has_unread", "true")], "fix", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "fix has_unread:true auth", activeFilters: []) == extracted([filter("has_unread", "true")], "fix auth", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "fix has_unread:true", activeFilters: []) == extracted([filter("has_unread", "true")], "fix", true))
    }

    @Test("Returns multiple recognized filters")
    func extractMultiple() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "has_unread:true archived:false", activeFilters: [])
                == extracted([filter("has_unread", "true"), filter("archived", "false")], "", true)
        )
    }

    @Test("Extracts complete quoted multi-word values")
    func extractQuotedMultiWord() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "pr_status:\"open merged\"", activeFilters: [])
                == extracted([filter("pr_status", "open,merged")], "", true)
        )
    }

    @Test("Extracts a chat status list")
    func extractStatusList() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:running", activeFilters: []) == extracted([filter("status", "running")], "", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:error, running", activeFilters: []) == extracted([filter("status", "error,running")], "", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:requires_action, error", activeFilters: []) == extracted([filter("status", "requires_action,error")], "", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:waiting,paused", activeFilters: []) == extracted([filter("status", "waiting,paused")], "", true))
    }

    @Test("Leaves invalid chat status text unchanged")
    func extractInvalidStatus() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:working", activeFilters: []) == extracted([], "status:working", false))
        #expect(ChatSearchQuery.extractTypedFilters(text: "status:error,", activeFilters: []) == extracted([], "status:error,", false))
    }

    @Test("Accepts chats with no pull request")
    func extractNoPR() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:none", activeFilters: []) == extracted([filter("pr_status", "none")], "", true))
    }

    @Test("Merges whitespace-separated PR status continuations")
    func extractPRContinuations() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:open, merged", activeFilters: []) == extracted([filter("pr_status", "open,merged")], "", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:open,merged", activeFilters: []) == extracted([filter("pr_status", "open,merged")], "", true))
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:open, merged, closed", activeFilters: []) == extracted([filter("pr_status", "open,merged,closed")], "", true))
    }

    @Test("Leaves invalid or incomplete PR status continuations as text")
    func extractInvalidPRContinuations() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:open, bogus", activeFilters: []) == extracted([], "pr_status:open, bogus", false))
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:open,", activeFilters: []) == extracted([], "pr_status:open,", false))
    }

    @Test("Does not consume an unbalanced quoted value")
    func extractUnbalancedQuote() {
        #expect(ChatSearchQuery.extractTypedFilters(text: "pr_status:\"open", activeFilters: []) == extracted([], "pr_status:\"open", false))
    }

    @Test("Returns active key replacements")
    func extractActiveReplacement() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "has_unread:false", activeFilters: [filter("has_unread", "true")])
                == extracted([filter("has_unread", "false")], "", true)
        )
    }

    @Test("Can consume an unchanged active value without returning a replacement")
    func extractUnchangedActiveValue() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "has_unread:true", activeFilters: [filter("has_unread", "true")])
                == extracted([], "", true)
        )
    }

    @Test("Uses the last value for duplicate keys in the same input")
    func extractDuplicateKeys() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "has_unread:true has_unread:false", activeFilters: [])
                == extracted([filter("has_unread", "false")], "", true)
        )
    }

    @Test("Leaves unknown, incomplete, empty, and invalid filter-like text unchanged")
    func extractUnknownTokens() {
        for text in [
            "foo:bar",
            "title:",
            "title:auth",
            "search:fix",
            "pr:12",
            "has_unread:",
            "has_unread:maybe",
            "archived:no",
            "pr_status:banana",
            "status:working",
            "pr_status:,,",
            "diff_url:\"ftp://example.com/x\"",
            "pr_status:\"\"",
            "http://example.com",
            "fix:lint",
        ] {
            #expect(ChatSearchQuery.extractTypedFilters(text: text, activeFilters: []) == extracted([], text, false))
        }
    }

    @Test("Keeps invalid recognized filters as literal search text")
    func extractInvalidKeptAsText() {
        let extractedResult = ChatSearchQuery.extractTypedFilters(text: "pr_status:banana", activeFilters: [])
        #expect(ChatSearchQuery.build(filters: [], freeText: extractedResult.remainingText) == "search:\"pr_status:banana\"")
    }

    @Test("Keeps everything after the first colon in diff URLs")
    func extractDiffURL() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "diff_url:https://github.com/coder/coder/pull/1", activeFilters: [])
                == extracted([filter("diff_url", "https://github.com/coder/coder/pull/1")], "", true)
        )
    }

    @Test("Normalizes recognized key casing")
    func extractKeyCasing() {
        #expect(
            ChatSearchQuery.extractTypedFilters(text: "Has_Unread:true", activeFilters: [])
                == extracted([filter("has_unread", "true")], "", true)
        )
    }
}