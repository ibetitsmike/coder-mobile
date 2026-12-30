import CoderAPI
import CoderModels
import Foundation

/// Where an action starts. The list and the workspace page differ in
/// confirmations, retry and error handling (docs/08 section 3.3).
public enum WorkspaceActionSurface: String, Codable, Sendable {
    case list
    case detail
}

/// The mutations a menu item or button runs.
public enum WorkspaceCommand: String, Codable, Sendable {
    case start
    case stop
    case restart
    case update
    case cancel
    case retry
    case activate
    /// Opens `WorkspaceDeleteSheet`, never a confirmation dialog.
    case delete
}

/// One button or menu item for the actions matrix (docs/08 sections 3.1 and 3.2).
public struct WorkspaceActionItem: Identifiable, Equatable, Sendable {
    /// Nil for the disabled placeholders that only name the running transition.
    public var command: WorkspaceCommand?
    public var label: String
    public var subtitle: String?
    public var destructive: Bool

    public var id: String { command?.rawValue ?? "placeholder.\(label)" }
    public var disabled: Bool { command == nil }
}

/// A `.confirmationDialog` with the web's copy (docs/08 section 3.3).
public struct WorkspaceConfirmation: Identifiable, Equatable, Sendable {
    public var command: WorkspaceCommand
    public var workspace: Workspace
    public var surface: WorkspaceActionSurface
    public var title: String
    public var message: String
    public var confirmLabel: String
    public var destructive: Bool
    /// The update dialog appends the new version's `message` as markdown.
    public var versionMessage: String?
    /// The message at accessibility sizes, where the dialog is a narrow
    /// column and the web's copy ran past Cancel.
    public var shortMessage: String?

    public var id: String { "\(command.rawValue).\(workspace.id)" }
}

/// The open `WorkspaceDeleteDialog` (`WorkspaceDeleteDialog.tsx`).
public struct WorkspaceDeletePrompt: Identifiable, Equatable, Sendable {
    public var workspace: Workspace
    public var surface: WorkspaceActionSurface

    public var id: String { workspace.id }
}

/// A workspace's parameters form on a template version, as the web's
/// `settings/parameters?templateVersionId=` link opens it.
public struct WorkspaceParametersRequest: Identifiable, Hashable, Sendable {
    public var workspaceID: String
    public var ownerName: String
    public var workspaceName: String
    public var templateVersionID: String

    public var id: String { workspaceID + "/" + templateVersionID }
}

/// The dialogs that open the parameters form: `UpdateBuildParametersDialog`
/// and `WorkspaceErrorDialog` (`WorkspaceUpdateDialogs.tsx:152-190`,
/// `WorkspaceErrorDialog.tsx:43-82`).
public struct WorkspaceBuildErrorPrompt: Identifiable, Equatable, Sendable {
    public var title: String
    public var lines: [String]
    public var buttonLabel: String
    public var parameters: WorkspaceParametersRequest

    public var id: String { parameters.id + title }
}

/// `EphemeralParametersDialog` (`EphemeralParametersDialog.tsx:44-88`).
public struct EphemeralParametersPrompt: Identifiable, Equatable, Sendable {
    /// What Continue does (`WorkspaceReadyPage.tsx:419-430`).
    public enum Action: Sendable {
        case start
        case restart
    }

    public let id = UUID()
    public var action: Action
    public var workspace: Workspace
    public var parameters: [PreviewParameter]
}

/// A gathered logs zip waiting for the share sheet.
public struct WorkspaceLogsArchive: Identifiable, Equatable, Sendable {
    public var url: URL
    public var id: URL { url }
}

/// A restart or update in progress, persisted so the start step survives
/// suspension (docs/10 screen 21).
public struct PendingWorkspaceSequence: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case restart
        case update
    }

    public var kind: Kind
    public var surface: WorkspaceActionSurface
    public var workspaceID: String
    public var ownerName: String
    public var workspaceName: String
    /// The version the start build uses.
    public var templateVersionID: String
    /// The stop build to wait for; nil when an update starts a workspace
    /// that was not running, or while the stop request has no reply yet.
    public var stopBuildNumber: Int?
    /// The latest build number when the stop was requested. Set until the
    /// stop's reply is handled, so a resume after a kill or a lost reply can
    /// tell whether the stop reached the server.
    public var afterBuildNumber: Int?
}

/// Where pending sequences live between launches.
public struct WorkspaceSequenceStore: Sendable {
    public var load: @Sendable () -> [PendingWorkspaceSequence]
    public var save: @Sendable ([PendingWorkspaceSequence]) -> Void

    public init(
        load: @escaping @Sendable () -> [PendingWorkspaceSequence],
        save: @escaping @Sendable ([PendingWorkspaceSequence]) -> Void
    ) {
        self.load = load
        self.save = save
    }

    public static func userDefaults(_ key: String = "workspaces.pendingSequences") -> WorkspaceSequenceStore {
        WorkspaceSequenceStore(
            load: {
                guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
                return (try? JSONDecoder().decode([PendingWorkspaceSequence].self, from: data)) ?? []
            },
            save: { sequences in
                if sequences.isEmpty {
                    UserDefaults.standard.removeObject(forKey: key)
                } else if let data = try? JSONEncoder().encode(sequences) {
                    UserDefaults.standard.set(data, forKey: key)
                }
            }
        )
    }

    public static func memory() -> WorkspaceSequenceStore {
        let storage = LockedValue<[PendingWorkspaceSequence]>([])
        return WorkspaceSequenceStore(load: { storage.value }, save: { value in storage.withLock { $0 = value } })
    }
}
