import Foundation

// What the create workspace form reads and sends
// (`site/src/pages/CreateWorkspacePage`).

/// `Preset`: a named set of parameter values of a template version. The
/// server writes its Go field names.
public struct TemplateVersionPreset: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var parameters: [Parameter]
    public var isDefault: Bool
    public var description: String?
    public var icon: String?

    /// `PresetParameter`.
    public struct Parameter: Codable, Hashable, Sendable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }

        enum CodingKeys: String, CodingKey {
            case name = "Name"
            case value = "Value"
        }
    }

    public init(
        id: String, name: String, parameters: [Parameter], isDefault: Bool = false, description: String? = nil, icon: String? = nil
    ) {
        self.id = id
        self.name = name
        self.parameters = parameters
        self.isDefault = isDefault
        self.description = description
        self.icon = icon
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        // A Go slice without elements is null.
        parameters = try container.decodeIfPresent([Parameter].self, forKey: .parameters) ?? []
        isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        description = try container.decodeIfPresent(String.self, forKey: .description)
        icon = try container.decodeIfPresent(String.self, forKey: .icon)
    }

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case name = "Name"
        case parameters = "Parameters"
        case isDefault = "Default"
        case description = "Description"
        case icon = "Icon"
    }
}

/// `TemplateVersionExternalAuth`: a sign-in the template version uses.
public struct TemplateVersionExternalAuth: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var displayName: String
    public var displayIcon: String
    public var authenticateURL: String
    public var authenticated: Bool
    public var optional: Bool?

    public init(
        id: String, type: String = "", displayName: String, displayIcon: String = "",
        authenticateURL: String, authenticated: Bool, optional: Bool? = nil
    ) {
        self.id = id
        self.type = type
        self.displayName = displayName
        self.displayIcon = displayIcon
        self.authenticateURL = authenticateURL
        self.authenticated = authenticated
        self.optional = optional
    }

    enum CodingKeys: String, CodingKey {
        case id, type
        case displayName = "display_name"
        case displayIcon = "display_icon"
        case authenticateURL = "authenticate_url"
        case authenticated, optional
    }
}

/// `CreateWorkspaceRequest`, the fields the form sends.
public struct CreateWorkspaceRequest: Codable, Hashable, Sendable {
    public var templateVersionID: String
    public var name: String
    public var richParameterValues: [WorkspaceBuildParameter]
    public var templateVersionPresetID: String?

    public init(
        templateVersionID: String, name: String, richParameterValues: [WorkspaceBuildParameter], templateVersionPresetID: String? = nil
    ) {
        self.templateVersionID = templateVersionID
        self.name = name
        self.richParameterValues = richParameterValues
        self.templateVersionPresetID = templateVersionPresetID
    }

    enum CodingKeys: String, CodingKey {
        case templateVersionID = "template_version_id"
        case name
        case richParameterValues = "rich_parameter_values"
        case templateVersionPresetID = "template_version_preset_id"
    }
}
