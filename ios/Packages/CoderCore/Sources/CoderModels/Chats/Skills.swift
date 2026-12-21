import Foundation

// Mirrors codersdk/skills.go (`site/src/api/typesGenerated.ts`
// `SkillMetadata`, `Skill`, `CreateSkillRequest`, `UpdateSkillRequest`).
// Personal, organization and project skills share these types.

/// `SkillMetadata`: one row of a skill list.
public struct SkillMetadata: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var enabled: Bool
    public var displayName: String
    public var action: Bool
    public var modelInvocable: Bool
    public var createdAt: Timestamp
    public var updatedAt: Timestamp

    public init(
        id: String, name: String, description: String, enabled: Bool, displayName: String,
        action: Bool, modelInvocable: Bool, createdAt: Timestamp, updatedAt: Timestamp
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.enabled = enabled
        self.displayName = displayName
        self.action = action
        self.modelInvocable = modelInvocable
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, enabled
        case displayName = "display_name"
        case action
        case modelInvocable = "model_invocable"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// `Skill`: `SkillMetadata` plus the SKILL.md file in `content`.
public struct Skill: Codable, Hashable, Sendable, Identifiable {
    public var metadata: SkillMetadata
    public var content: String

    public var id: String { metadata.id }

    public init(metadata: SkillMetadata, content: String) {
        self.metadata = metadata
        self.content = content
    }

    enum CodingKeys: String, CodingKey { case content }

    public init(from decoder: any Decoder) throws {
        metadata = try SkillMetadata(from: decoder)
        content = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .content)
    }

    public func encode(to encoder: any Encoder) throws {
        try metadata.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(content, forKey: .content)
    }
}

/// `CreateSkillRequest`. Optional fields are omitted when nil.
public struct CreateSkillRequest: Codable, Hashable, Sendable {
    public var content: String
    public var action: Bool?
    public var displayName: String?
    public var modelInvocable: Bool?

    public init(content: String, action: Bool? = nil, displayName: String? = nil, modelInvocable: Bool? = nil) {
        self.content = content
        self.action = action
        self.displayName = displayName
        self.modelInvocable = modelInvocable
    }

    enum CodingKeys: String, CodingKey {
        case content, action
        case displayName = "display_name"
        case modelInvocable = "model_invocable"
    }
}

/// `UpdateSkillRequest`. Every field is optional and omitted when nil.
public struct UpdateSkillRequest: Codable, Hashable, Sendable {
    public var content: String?
    public var enabled: Bool?
    public var action: Bool?
    public var modelInvocable: Bool?
    public var displayName: String?

    public init(
        content: String? = nil, enabled: Bool? = nil, action: Bool? = nil,
        modelInvocable: Bool? = nil, displayName: String? = nil
    ) {
        self.content = content
        self.enabled = enabled
        self.action = action
        self.modelInvocable = modelInvocable
        self.displayName = displayName
    }

    enum CodingKeys: String, CodingKey {
        case content, enabled, action
        case modelInvocable = "model_invocable"
        case displayName = "display_name"
    }
}
