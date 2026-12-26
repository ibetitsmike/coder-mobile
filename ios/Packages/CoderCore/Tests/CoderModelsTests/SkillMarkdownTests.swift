import Foundation
import Testing
@testable import CoderModels

// Cases ported from site/src/pages/AgentsPage/utils/skills.test.ts.
@Suite("SKILL.md parse and build")
struct SkillMarkdownTests {
    @Test("Parses frontmatter and body")
    func parses() throws {
        let values = try SkillMarkdown.parse("---\nname: \"test-skill\"\ndescription: \"Does a thing\"\n---\n\nUse this skill.")
        #expect(values == SkillFormValues(name: "test-skill", description: "Does a thing", body: "Use this skill."))
    }

    @Test("Parses folded description values")
    func folded() throws {
        let content = [
            "---",
            "name: brainstorming",
            "description: >",
            "  Use before any creative work: features, components, functionality changes,",
            "  or behavior modifications. Turns ideas into approved designs through",
            "  collaborative dialog. Hard gate: no implementation action until the",
            "  design is presented and approved.",
            "---",
            "Use this skill.",
        ].joined(separator: "\n")
        let values = try SkillMarkdown.parse(content)
        #expect(values.description == [
            "Use before any creative work: features, components, functionality changes,",
            "or behavior modifications. Turns ideas into approved designs through",
            "collaborative dialog. Hard gate: no implementation action until the",
            "design is presented and approved.",
        ].joined(separator: " "))
        #expect(values.body == "Use this skill.")
    }

    @Test("Literal block keeps line breaks; plain values continue on indented lines")
    func blockForms() throws {
        let literal = try SkillMarkdown.parse("---\nname: a\ndescription: |\n  one\n  two\n---\nBody")
        #expect(literal.description == "one\ntwo")
        let plain = try SkillMarkdown.parse("---\nname: a\ndescription: one\n  two\n---\nBody")
        #expect(plain.description == "one two")
    }

    @Test("Comments end a plain value")
    func comments() throws {
        let values = try SkillMarkdown.parse("---\nname: test-skill\ndescription: Build # test\n---\nBody")
        #expect(values.description == "Build")
    }

    @Test("Rejects non-string fields")
    func nonString() {
        #expect(throws: SkillMarkdownError("Skill name must be a string.")) {
            try SkillMarkdown.parse("---\nname: null\n---\nBody")
        }
        #expect(throws: SkillMarkdownError("Skill description must be a string.")) {
            try SkillMarkdown.parse("---\nname: test-skill\ndescription: null\n---\nBody")
        }
        #expect(throws: SkillMarkdownError("Skill name must be a string.")) {
            try SkillMarkdown.parse("---\nname: 123\n---\nBody")
        }
    }

    @Test("Whitespace around delimiters, CRLF and a byte order mark are accepted")
    func delimiters() throws {
        #expect(try SkillMarkdown.parse("  ---  \nname: test-skill\n  ---  \nBody") == SkillFormValues(name: "test-skill", body: "Body"))
        #expect(try SkillMarkdown.parse("\u{FEFF}---\r\nname: test-skill\r\n---\r\nBody\r\n") == SkillFormValues(name: "test-skill", body: "Body"))
    }

    @Test("Errors: missing body, missing name, missing delimiters")
    func errors() {
        #expect(throws: SkillMarkdownError("Skill body is required.")) { try SkillMarkdown.parse("---\nname: test-skill\n---\n\n") }
        #expect(throws: SkillMarkdownError("Skill name is required.")) { try SkillMarkdown.parse("---\ndescription: Missing name\n---\nBody") }
        #expect(throws: SkillMarkdownError("Missing opening frontmatter delimiter.")) { try SkillMarkdown.parse("name: test-skill\n---\nBody") }
        #expect(throws: SkillMarkdownError("Missing closing frontmatter delimiter.")) { try SkillMarkdown.parse("---\nname: test-skill\nBody") }
    }

    @Test("disable-model-invocation booleans invert automatic use")
    func modelInvocation() throws {
        let values = try SkillMarkdown.parse("---\nname: a\ndisable-model-invocation: true\n---\nBody")
        #expect(values.modelInvocable == false)
        let enabled = try SkillMarkdown.parse("---\nname: a\ndisable-model-invocation: false\n---\nBody")
        #expect(enabled.modelInvocable == true)
        #expect(try SkillMarkdown.parse("---\nname: a\n---\nBody").modelInvocable == nil)
        let nonBoolean = try SkillMarkdown.parse("---\nname: a\ndisable-model-invocation: \"yes\"\n---\nBody")
        #expect(nonBoolean.modelInvocable == nil)
    }

    @Test("Builds backend-compatible markdown that parses back")
    func builds() throws {
        let content = SkillMarkdown.build(SkillFormValues(name: "test-skill", description: "Does a thing", body: "Use this skill."))
        #expect(content == "---\nname: test-skill\ndescription: \"Does a thing\"\n---\nUse this skill.\n")
        #expect(try SkillMarkdown.parse(content) == SkillFormValues(name: "test-skill", description: "Does a thing", body: "Use this skill."))
        #expect(SkillMarkdown.build(SkillFormValues(name: "test-skill", body: "Use this skill.")) == "---\nname: test-skill\n---\nUse this skill.\n")
    }

    @Test("Quotes names YAML would coerce and escapes descriptions")
    func quoting() throws {
        let trueName = SkillMarkdown.build(SkillFormValues(name: "true", body: "B"))
        #expect(trueName.contains("name: \"true\""))
        #expect(try SkillMarkdown.parse(trueName).name == "true")
        let numeric = SkillMarkdown.build(SkillFormValues(name: "123", body: "B"))
        #expect(numeric.contains("name: \"123\""))
        #expect(try SkillMarkdown.parse(numeric).name == "123")
        let escaped = SkillMarkdown.build(SkillFormValues(name: "test-skill", description: #"Review "critical" C:\paths."#, body: "B"))
        #expect(escaped.contains(#"description: "Review \"critical\" C:\\paths.""#))
        #expect(try SkillMarkdown.parse(escaped).description == #"Review "critical" C:\paths."#)
    }

    @Test("Name and description limits")
    func limits() {
        #expect(SkillMarkdown.isValidName("review-database-query"))
        #expect(!SkillMarkdown.isValidName("Review"))
        #expect(!SkillMarkdown.isValidName("a--b"))
        #expect(!SkillMarkdown.isValidName("-a"))
        #expect(!SkillMarkdown.isValidName(String(repeating: "a", count: 257)))
        #expect(SkillMarkdown.isValidDescription(String(repeating: "a", count: 4096)))
        #expect(!SkillMarkdown.isValidDescription(String(repeating: "a", count: 4097)))
        #expect(SkillMarkdown.sizeBytes("é") == 2)
    }
}
