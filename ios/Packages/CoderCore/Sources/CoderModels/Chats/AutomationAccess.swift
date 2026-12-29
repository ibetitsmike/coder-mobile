import Foundation

public struct AutomationAccess: Hashable, Sendable {
    public var run: Bool
    public var update: Bool
    public var delete: Bool

    public init(run: Bool, update: Bool, delete: Bool) {
        self.run = run
        self.update = update
        self.delete = delete
    }

    public init(_ response: AuthorizationResponse, ownerID: String, organizationID: String) {
        let prefix = "\(ownerID):\(organizationID)"
        run = response["\(prefix):run"] ?? false
        update = response["\(prefix):update"] ?? false
        delete = response["\(prefix):delete"] ?? false
    }
}

public enum AutomationRunBlock: Hashable, Sendable {
    case unknown
    case notOwner
    case event
    case paused
}

public struct AutomationActions: Hashable, Sendable {
    public var runBlock: AutomationRunBlock?
    public var canToggle: Bool
    public var canEdit: Bool
    public var canDelete: Bool

    public init(automation: Automation, access: AutomationAccess?, userID: String) {
        guard let access else {
            runBlock = .unknown
            canToggle = false
            canEdit = false
            canDelete = false
            return
        }
        let isOwner = automation.ownerID == userID
        let isKnown = automation.kind == .schedule || automation.kind == .event
        if !isOwner || !access.run {
            runBlock = .notOwner
        } else if automation.kind != .schedule {
            runBlock = .event
        } else if !automation.isEnabled {
            runBlock = .paused
        } else {
            runBlock = nil
        }
        canToggle = access.update && (automation.isEnabled || isKnown)
        canEdit = isOwner && access.update && isKnown
        canDelete = access.delete
    }
}
