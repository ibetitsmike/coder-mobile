import CoderModels

public struct AutomationRef: Hashable, Sendable, Identifiable {
    public let organizationID: String
    public let id: String

    public init(organizationID: String, id: String) {
        self.organizationID = organizationID
        self.id = id
    }
}

public extension Automation {
    var ref: AutomationRef {
        AutomationRef(organizationID: organizationID, id: id)
    }
}
