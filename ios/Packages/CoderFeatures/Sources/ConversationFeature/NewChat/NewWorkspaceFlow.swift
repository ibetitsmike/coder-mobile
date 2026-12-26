import CoderModels
import SwiftUI

/// Creating a workspace from New chat's workspace picker. The app fills it
/// in, as the form lives in the Workspaces feature.
public struct NewWorkspaceFlow {
    /// The user can create one.
    var isAvailable: @MainActor () -> Bool
    var prepare: @MainActor () async -> Void
    /// The sheet; it closes itself before it hands on the new workspace.
    var content: @MainActor (_ onCreated: @escaping (Workspace) -> Void) -> AnyView

    public init(
        isAvailable: @escaping @MainActor () -> Bool,
        prepare: @escaping @MainActor () async -> Void,
        content: @escaping @MainActor (_ onCreated: @escaping (Workspace) -> Void) -> AnyView
    ) {
        self.isAvailable = isAvailable
        self.prepare = prepare
        self.content = content
    }
}

extension EnvironmentValues {
    @Entry public var newWorkspaceFlow: NewWorkspaceFlow?
}
