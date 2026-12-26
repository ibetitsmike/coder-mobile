import Foundation

/// The editor fields of a skill, as `SkillFormValues` in
/// `site/src/pages/AgentsPage/utils/skills.ts`. The last three are project
/// skills only.
public struct SkillFormValues: Hashable, Sendable {
    public var name: String
    public var description: String
    public var body: String
    public var action: Bool?
    public var displayName: String?
    public var modelInvocable: Bool?

    public init(
        name: String = "", description: String = "", body: String = "",
        action: Bool? = nil, displayName: String? = nil, modelInvocable: Bool? = nil
    ) {
        self.name = name
        self.description = description
        self.body = body
        self.action = action
        self.displayName = displayName
        self.modelInvocable = modelInvocable
    }

    /// `emptyProjectSkillFormValues`: the API defaults of a new project skill.
    public static let emptyProjectSkill = SkillFormValues(action: false, displayName: "", modelInvocable: true)
}

/// A SKILL.md that could not be read into editor fields. `message` is the
/// detail line the web shows under "Could not parse SKILL.md".
public struct SkillMarkdownError: Error, Hashable, Sendable {
    public let message: String

    public init(_ message: String) { self.message = message }
}

/// SKILL.md helpers and limits from `skills.ts`.
public enum SkillMarkdown {
    public static let maxSizeBytes = 64 * 1024
    public static let maxNameBytes = 256
    public static let maxDescriptionBytes = 4096
    public static let maxPerOwner = 100

    public static func sizeBytes(_ content: String) -> Int { content.utf8.count }

    /// `isValidSkillName`: kebab case, at most 256 bytes.
    public static func isValidName(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-z0-9]+(?:-[a-z0-9]+)*/) != nil && sizeBytes(name) <= maxNameBytes
    }

    /// `isValidSkillDescription`.
    public static func isValidDescription(_ description: String) -> Bool {
        sizeBytes(description) <= maxDescriptionBytes
    }

    /// `buildSkillMarkdown`.
    public static func build(_ values: SkillFormValues) -> String {
        let name = nameValue(values.name)
        let description = lineValue(values.description)
        let body = values.body.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = ["---", "name: \(name)"]
        if !description.isEmpty {
            lines.append("description: \(quoted(description))")
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n" + body + "\n"
    }

    /// `parseSkillMarkdown`. The web parses the frontmatter with a YAML
    /// library; this reads the scalar forms a SKILL.md uses (plain, quoted
    /// and block scalars) and treats any other value as not a string.
    public static func parse(_ content: String) throws(SkillMarkdownError) -> SkillFormValues {
        var text = content
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        // NSString splitting keeps "\r" on CRLF lines, as JavaScript does;
        // Swift's Character split would treat "\r\n" as one character.
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            throw SkillMarkdownError("Missing opening frontmatter delimiter.")
        }
        guard let closing = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---" }) else {
            throw SkillMarkdownError("Missing closing frontmatter delimiter.")
        }
        let attributes = FrontmatterReader.read(Array(lines[1..<closing]).map { $0.trimmingSuffix("\r") })
        let name = try stringField(attributes["name"], key: "name")
        let description = try stringField(attributes["description"], key: "description")
        let body = lines[(closing + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { throw SkillMarkdownError("Skill name is required.") }
        if body.isEmpty { throw SkillMarkdownError("Skill body is required.") }
        var values = SkillFormValues(name: name, description: description, body: body)
        // The web's `parseSkillMarkdown` and this iOS parser invert any boolean;
        // other values leave `modelInvocable` unset.
        if case .bool(let disabled)? = attributes["disable-model-invocation"] {
            values.modelInvocable = !disabled
        }
        return values
    }

    /// `skillFormValuesFromSkill`: the stored name and description win over
    /// the frontmatter, which only supplies the body.
    public static func formValues(from skill: Skill) throws(SkillMarkdownError) -> SkillFormValues {
        let parsed = try parse(skill.content)
        let metadata = skill.metadata
        return SkillFormValues(
            name: metadata.name, description: metadata.description, body: parsed.body,
            action: metadata.action, displayName: metadata.displayName, modelInvocable: metadata.modelInvocable
        )
    }

    private static func stringField(_ value: FrontmatterValue?, key: String) throws(SkillMarkdownError) -> String {
        switch value {
        case nil: return ""
        case .string(let string):
            var result = string
            while let last = result.unicodeScalars.last, last == "\n" || last == "\r" {
                result.unicodeScalars.removeLast()
            }
            return result
        default: throw SkillMarkdownError("Skill \(key) must be a string.")
        }
    }

    private static func lineValue(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func quoted(_ value: String) -> String {
        let escaped = lineValue(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func nameValue(_ value: String) -> String {
        let line = lineValue(value)
        if ["true", "false", "null"].contains(line) || line.first?.isASCII == true && line.first?.isNumber == true {
            return quoted(line)
        }
        return line
    }
}

enum FrontmatterValue: Equatable {
    case string(String)
    case bool(Bool)
    /// Null, numbers, lists and maps: everything that is not a string.
    case other
}

/// Reads the top-level keys of a YAML frontmatter block.
enum FrontmatterReader {
    static func read(_ lines: [String]) -> [String: FrontmatterValue] {
        var result: [String: FrontmatterValue] = [:]
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard let first = line.first, !first.isWhitespace, first != "#",
                  let colon = keySeparator(in: line) else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let rest = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var continuation: [String] = []
            while index < lines.count, isContinuation(lines[index]) {
                continuation.append(lines[index])
                index += 1
            }
            result[unquotedKey(key)] = value(rest, continuation: continuation)
        }
        return result
    }

    private static func keySeparator(in line: String) -> String.Index? {
        var index = line.startIndex
        while index < line.endIndex {
            if line[index] == ":" {
                let next = line.index(after: index)
                if next == line.endIndex || line[next] == " " || line[next] == "\t" { return index }
            }
            index = line.index(after: index)
        }
        return nil
    }

    private static func isContinuation(_ line: String) -> Bool {
        guard let first = line.first else { return true }
        return first == " " || first == "\t"
    }

    private static func unquotedKey(_ key: String) -> String {
        if key.count >= 2, let first = key.first, first == "\"" || first == "'", key.last == first {
            return String(key.dropFirst().dropLast())
        }
        return key
    }

    private static func value(_ rest: String, continuation: [String]) -> FrontmatterValue {
        let trimmedLines = continuation.map { $0.trimmingCharacters(in: .whitespaces) }
        // An empty value is null, or a list or map on the indented lines.
        guard let first = rest.first else { return .other }
        switch first {
        case "\"":
            return .string(doubleQuoted(([rest] + trimmedLines).joined(separator: " ")))
        case "'":
            return .string(singleQuoted(([rest] + trimmedLines).joined(separator: " ")))
        case "|", ">":
            return .string(blockScalar(continuation, folded: first == ">"))
        case "[", "{", "&", "*", "!":
            return .other
        default:
            let plain = ([withoutComment(rest)] + trimmedLines.filter { !$0.isEmpty }).joined(separator: " ")
            return plainScalar(plain)
        }
    }

    private static func withoutComment(_ value: String) -> String {
        guard let range = value.range(of: " #") else { return value }
        return String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    private static func plainScalar(_ value: String) -> FrontmatterValue {
        switch value {
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        case "", "~", "null", "Null", "NULL": return .other
        default:
            if value.wholeMatch(of: /[-+]?(?:[0-9][0-9_]*(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?|0x[0-9a-fA-F]+|0o[0-7]+|[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN)/) != nil {
                return .other
            }
            return .string(value)
        }
    }

    private static func doubleQuoted(_ raw: String) -> String {
        var result = ""
        var iterator = raw.dropFirst().makeIterator()
        while let character = iterator.next() {
            switch character {
            case "\"": return result
            case "\\":
                guard let escaped = iterator.next() else { return result }
                switch escaped {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "r": result.append("\r")
                case "0": result.append("\0")
                case "u":
                    var hex = ""
                    for _ in 0..<4 { if let digit = iterator.next() { hex.append(digit) } }
                    if let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) { result.unicodeScalars.append(scalar) }
                default: result.append(escaped)
                }
            default: result.append(character)
            }
        }
        return result
    }

    private static func singleQuoted(_ raw: String) -> String {
        var result = ""
        let characters = Array(raw.dropFirst())
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "'" {
                if index + 1 < characters.count, characters[index + 1] == "'" {
                    result.append("'")
                    index += 2
                    continue
                }
                return result
            }
            result.append(character)
            index += 1
        }
        return result
    }

    private static func blockScalar(_ lines: [String], folded: Bool) -> String {
        let indent = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            .map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count } ?? 0
        let content = lines.map { line in
            line.count >= indent ? String(line.dropFirst(indent)) : line.trimmingCharacters(in: .whitespaces)
        }
        let joined = folded
            ? content.split(separator: "", omittingEmptySubsequences: false).map { $0.joined(separator: " ") }.joined(separator: "\n")
            : content.joined(separator: "\n")
        return joined.trimmingCharacters(in: .newlines) + "\n"
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
