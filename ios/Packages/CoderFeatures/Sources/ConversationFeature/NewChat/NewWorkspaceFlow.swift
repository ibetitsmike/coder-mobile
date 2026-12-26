import CoderModels
import SwiftUI

/// Creating a workspace from New chat's workspace picker. The app fills it
/// in, as the form lives in the Workspaces feature.
public struct NewWorkspaceFlow {
    /// The user can create one. Nil means every organization.
    var isAvailable: @MainActor (_ organizationID: String?) -> Bool
    var prepare: @MainActor () async -> Void
    /// The sheet for an organization. Nil means every organization; it closes
    /// itself before it hands on the new workspace.
    var content: @MainActor (_ organizationID: String?, _ onCreated: @escaping (Workspace) -> Void) -> AnyView

    public init(
        isAvailable: @escaping @MainActor (_ organizationID: String?) -> Bool,
        prepare: @escaping @MainActor () async -> Void,
        content: @escaping @MainActor (_ organizationID: String?, _ onCreated: @escaping (Workspace) -> Void) -> AnyView
    ) {
        self.isAvailable = isAvailable
        self.prepare = prepare
        self.content = content
    }
}

extension EnvironmentValues {
    @Entry public var newWorkspaceFlow: NewWorkspaceFlow?
}
